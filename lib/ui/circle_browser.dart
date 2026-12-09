import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../circle_server.dart';
import '../wallet.dart';
import 'brand.dart';

/// Circle browser (v1.4.2): opens a circle as a running app, the
/// way the official web client does — the circle's resources are
/// served by a local server (see [CircleServer]) and rendered in a
/// webview with the `window.OctraCircle` bridge. Read bridge
/// methods are answered from the node only after the user's
/// per-circle consent grant for the read's scope (W2-5, mirroring
/// webcli's ensureBridgeGrant); anything that would sign
/// (program calls) asks the user natively first — a circle page
/// never sees a PIN or key material. The webview is locked to the
/// local server origin and the bridge JS handlers are registered
/// only while a circle page is loaded (W2-2).
class CircleBrowserPage extends StatefulWidget {
  const CircleBrowserPage({
    super.key,
    required this.controller,
    required this.circleId,
    this.initialPath = '/index.html',
    this.sealedMode = false,
    this.passphrase = '',
  });

  final WalletController controller;
  final String circleId;
  final String initialPath;
  final bool sealedMode;
  final String passphrase;

  @override
  State<CircleBrowserPage> createState() => _CircleBrowserPageState();
}

class _CircleBrowserPageState extends State<CircleBrowserPage> {
  CircleServer? _server;
  InAppWebViewController? _web;
  String? _error;
  bool _loading = true;
  late String _uri;
  Future<void> _confirmChain = Future.value();

  // W2-2: the octraBridge / octraNavigate JS handlers are only
  // registered while the webview shows a page from the local
  // circle server; they are removed as soon as it navigates
  // anywhere else, so a foreign page can never inherit them.
  bool _handlersActive = false;
  bool _externalPromptOpen = false;

  // W2-5: per-circle, per-scope read grants for this browser
  // session (mirrors webcli's ensureBridgeGrant). Keys are
  // '<circleId>:<scope>'; a grant is asked once, then reused until
  // this page is closed. Denied reads fail with webcli's refusal.
  final Set<String> _readGrants = <String>{};

  // Windows WebView2 only: the shared environment with a writable
  // per-user data folder (see _webViewEnvironment).
  static Future<WebViewEnvironment?>? _envFuture;
  WebViewEnvironment? _env;
  bool _envReady = false;

  WalletController get _ctrl => widget.controller;

  /// WebView2's default profile folder sits next to the executable
  /// — inside Program Files for installed builds, which is
  /// read-only, so Edge dies with "couldn't create the data
  /// directory" the first time a circle opens on Windows. Create
  /// the environment once with a data folder under LOCALAPPDATA.
  /// Other platforms manage their own profile location and get
  /// no explicit environment.
  static Future<WebViewEnvironment?> _webViewEnvironment() {
    if (!Platform.isWindows) return Future.value(null);
    return _envFuture ??= () async {
      try {
        final local = Platform.environment['LOCALAPPDATA'];
        final base = (local != null && local.isNotEmpty)
            ? local
            : (Platform.environment['APPDATA'] ??
                Directory.systemTemp.path);
        final dir = Directory('$base\\OctraWallet\\WebView2');
        await dir.create(recursive: true);
        return await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(userDataFolder: dir.path),
        );
      } catch (_) {
        return null; // fall back to the plugin default
      }
    }();
  }

  @override
  void initState() {
    super.initState();
    _uri = 'oct://${widget.circleId}${widget.initialPath}';
    _webViewEnvironment().then((env) {
      if (mounted) {
        setState(() {
          _env = env;
          _envReady = true;
        });
      }
    });
    // W2-2: never serve (or build a host page for) an invalid id.
    if (!isValidCircleId(widget.circleId)) {
      _error = 'Invalid circle id.';
      _loading = false;
      return;
    }
    _start();
  }

  @override
  void dispose() {
    final web = _web;
    if (web != null) _unregisterBridgeHandlers(web);
    _server?.close();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final server = await CircleServer.start(
        fetchAsset: (circleId, path) => _ctrl.openCircleResource(
          circleId,
          path: path,
          sealedMode: widget.sealedMode,
          passphrase: widget.passphrase,
        ),
        onAction: _onAction,
      );
      if (!mounted) {
        await server.close();
        return;
      }
      setState(() => _server = server);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  // --- Bridge + local API actions -----------------------------------

  // --- Read consent (W2-5) -------------------------------------------

  /// The webcli grant scope a bridge method needs before it is
  /// answered, or null when the method needs no grant:
  /// `circle.context` and `circle.asset` are grant-free in webcli
  /// (ensureBridgeGrant returns early for them), and `program.call`
  /// keeps its own per-call native confirmation instead of a grant.
  static String? _readScopeOf(String method) {
    switch (method) {
      case 'wallet.info':
      case 'wallet.address':
        return 'wallet.info';
      case 'wallet.balance':
        return 'wallet.balance';
      case 'circle.info':
        return 'circle.info';
      case 'program.info':
      case 'program.view':
      case 'program.storage':
        return 'program.read';
      case 'object.list.read':
      case 'object.refs.read':
        return 'circle.read';
      default:
        return null;
    }
  }

  /// The consent text for a scope — webcli's bridgeGrantTextOf
  /// wording (static/circles.js), naming the circle by its URI.
  static String _readGrantText(String cid, String scope) {
    final uri = 'oct://$cid/';
    switch (scope) {
      case 'wallet.info':
        return 'allow this circle to read the active wallet address '
            'for this session?\n\n$uri';
      case 'wallet.balance':
        return 'allow this circle to read wallet balances for this '
            'session?\n\n$uri';
      case 'program.read':
        return 'allow this circle to read onchain program state for '
            'this session?\n\n$uri';
      case 'circle.read':
        return 'allow this circle to read low-level circle runtime '
            'state for this session?\n\n$uri';
      default:
        return 'allow this circle to use runtime access method '
            '$scope for this session?\n\n$uri';
    }
  }

  /// Mirrors webcli's ensureBridgeGrant: the first read of a scope
  /// for a circle asks the user once (serialized on the same chain
  /// as program-call confirmations, so dialogs never stack); the
  /// grant then covers that circle + scope for the rest of this
  /// browser session. A denial fails the read with webcli's
  /// refusal error — the bridge returns nothing for that circle.
  Future<void> _ensureReadGrant(String cid, String method) {
    final scope = _readScopeOf(method);
    if (scope == null) return Future.value();
    final key = '$cid:$scope';
    if (_readGrants.contains(key)) return Future.value();
    final completer = Completer<void>();
    _confirmChain = _confirmChain.then((_) async {
      try {
        if (!_readGrants.contains(key)) {
          if (!mounted) throw StateError('Circle browser is closed.');
          final allowed = await showCupertinoDialog<bool>(
            context: context,
            builder: (ctx) => CupertinoAlertDialog(
              title: const Text('Runtime access'),
              content: Text(_readGrantText(cid, scope)),
              actions: [
                CupertinoDialogAction(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Deny'),
                ),
                CupertinoDialogAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Allow'),
                ),
              ],
            ),
          );
          if (allowed != true) {
            throw StateError('runtime access denied: $method');
          }
          _readGrants.add(key);
        }
        completer.complete();
      } catch (e) {
        completer.completeError(e);
      }
    });
    return completer.future;
  }

  Future<Map<String, dynamic>> _onAction(
      String method, Map<String, dynamic> payload, String circleId) async {
    final cid = circleId.isNotEmpty ? circleId : widget.circleId;
    // W2-5: reads are answered only after the per-circle consent
    // grant for their scope; everything else (context, the
    // circle's own assets, program.call's own confirmation, the
    // unsupported publishing methods) flows as before.
    await _ensureReadGrant(cid, method);
    switch (method) {
      case 'circle.context':
        return Future.value({
          'circle_id': cid,
          'uri': 'oct://$cid/',
          'network': _ctrl.activeNetworkLabelSync,
        });
      case 'circle.asset':
        return _bridgeAsset(cid, payload);
      case 'circle.info':
        return _bridgeCircleInfo(cid);
      case 'program.info':
        return _bridgeProgramInfo(cid);
      case 'program.view':
        return _bridgeProgramView(cid, payload);
      case 'program.storage':
        return _bridgeProgramView(cid, {...payload, 'include_storage': true});
      case 'program.call':
        return _enqueueConfirm(() => _confirmProgramCall(cid, payload));
      case 'wallet.info':
      case 'wallet.address':
        return Future.value({
          'address': _ctrl.currentWallet?.address ?? '',
          'network': _ctrl.activeNetworkLabelSync,
        });
      case 'wallet.balance':
        return Future.value({
          'address': _ctrl.currentWallet?.address ?? '',
          'balance_oct': _ctrl.publicBalance,
        });
      case 'object.list.read':
      case 'object.refs.read':
        return _bridgeObjectRefs(cid);
      case 'circle.deploy':
      case 'circle.asset_plain':
        throw StateError('Publishing from inside a circle page is not '
            'supported yet — Circle Studio will handle creating and '
            'publishing circles.');
      default:
        throw StateError('This circle asked for "$method", which this '
            'build does not support yet.');
    }
  }

  Future<Map<String, dynamic>> _bridgeAsset(
      String cid, Map<String, dynamic> payload) async {
    final path = (payload['path'] ?? '/index.html').toString();
    final result = await _ctrl.openCircleResource(
      cid,
      path: path,
      sealedMode: widget.sealedMode,
      passphrase: widget.passphrase,
    );
    return {
      'content_type': result.contentType,
      'body_b64': base64Encode(result.bytes),
      'size_bytes': result.bytes.length.toString(),
      'sealed': result.sealed,
    };
  }

  Future<Map<String, dynamic>> _bridgeCircleInfo(String cid) async {
    return _ctrl.fetchCircleInfo(cid);
  }

  Future<Map<String, dynamic>> _bridgeProgramInfo(String cid) async {
    final info = await _ctrl.fetchCircleProgramInfo(cid);
    if (info == null) {
      throw StateError('This circle has no program info on the node.');
    }
    return info;
  }

  Future<Map<String, dynamic>> _bridgeProgramView(
      String cid, Map<String, dynamic> payload) {
    final method = (payload['method'] ?? '').toString();
    if (method.isEmpty) throw StateError('program.view needs a method.');
    final paramsJson = payload['params_raw']?.toString() ??
        jsonEncode(payload['params'] ?? const []);
    return _ctrl.viewCircleProgram(cid, method, paramsJson,
        includeStorage: payload['include_storage'] == true);
  }

  Future<Map<String, dynamic>> _bridgeObjectRefs(String cid) async {
    final (refs, error) = await _ctrl.fetchCircleObjectRefs(cid);
    if (error != null) throw StateError(error);
    return {'refs': refs};
  }

  /// Serializes confirmation dialogs so two calls can't stack.
  Future<Map<String, dynamic>> _enqueueConfirm(
      Future<Map<String, dynamic>> Function() task) {
    final completer = Completer<Map<String, dynamic>>();
    _confirmChain = _confirmChain.then((_) async {
      try {
        completer.complete(await task());
      } catch (e) {
        completer.completeError(e);
      }
    });
    return completer.future;
  }

  Future<Map<String, dynamic>> _confirmProgramCall(
      String cid, Map<String, dynamic> payload) async {
    final method = (payload['method'] ?? '').toString();
    if (method.isEmpty) throw StateError('program.call needs a method.');
    final params = payload['params'] is List
        ? (payload['params'] as List).cast<dynamic>()
        : const <dynamic>[];
    final paramsRaw = payload['params_raw']?.toString();
    final amountRaw = (payload['amount'] ?? '0').toString();
    final feeOu = payload['ou']?.toString();
    if (!mounted) throw StateError('Circle browser is closed.');
    final approved = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Circle program call'),
        content: Text(
          'This circle app wants to run "$method" on its program.\n\n'
          'Params: ${paramsRaw ?? jsonEncode(params)}\n'
          'Amount: $amountRaw ou'
          '${feeOu != null ? '\nFee: $feeOu ou' : ''}\n\n'
          'This submits a real transaction on '
          '${_ctrl.activeNetworkLabelSync} signed by your wallet.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Reject'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Approve & sign'),
          ),
        ],
      ),
    );
    if (approved != true) throw StateError('Program call rejected.');
    final res = await _ctrl.callCircleProgram(
      circleId: cid,
      method: method,
      params: params,
      paramsRaw: paramsRaw,
      amountRaw: amountRaw,
      feeOu: feeOu,
    );
    final err = _ctrl.rpc.rpcError(res);
    if (err != null) throw StateError(err);
    final result = _ctrl.rpc.rpcResult(res);
    return {
      'tx_hash': _ctrl.txHashOf(res) ?? '',
      if (result is Map) ...Map<String, dynamic>.from(result),
    };
  }

  // --- Webview plumbing ----------------------------------------------

  bool _isLocalServerUrl(WebUri? url) {
    final server = _server;
    if (url == null || server == null) return false;
    return url.scheme == 'http' &&
        url.host == '127.0.0.1' &&
        url.port == server.port;
  }

  void _registerBridgeHandlers(InAppWebViewController controller) {
    if (_handlersActive) return;
    controller.addJavaScriptHandler(
      handlerName: 'octraBridge',
      callback: (args) async {
        final method = args.isNotEmpty ? args[0].toString() : '';
        final payload = args.length > 1 && args[1] is Map
            ? Map<String, dynamic>.from(args[1] as Map)
            : <String, dynamic>{};
        return _onAction(method, payload, widget.circleId);
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'octraNavigate',
      callback: (args) async {
        if (args.isNotEmpty) _onNavigate(args[0].toString());
        return null;
      },
    );
    _handlersActive = true;
  }

  void _unregisterBridgeHandlers(InAppWebViewController controller) {
    if (!_handlersActive) return;
    _handlersActive = false;
    for (final name in const ['octraBridge', 'octraNavigate']) {
      try {
        controller.removeJavaScriptHandler(handlerName: name);
      } catch (_) {
        // Not implemented on every platform; the navigation policy
        // below still keeps foreign pages from loading at all.
      }
    }
  }

  /// Keeps the bridge handlers registered exactly while a circle
  /// page (served by the local server) is loaded — W2-2.
  void _syncBridgeHandlers(
      InAppWebViewController controller, WebUri? url) {
    if (_isLocalServerUrl(url)) {
      _registerBridgeHandlers(controller);
    } else if (url != null) {
      _unregisterBridgeHandlers(controller);
    }
  }

  /// Navigation lockdown (W2-2): only the local circle server
  /// origin may load in the webview — host page, circle frame and
  /// same-circle frame navigations all live there. Anything else
  /// is cancelled; an external http(s) main-frame attempt is
  /// offered to the system browser instead, after a native
  /// confirmation, so it can never inherit the bridge handlers.
  Future<NavigationActionPolicy?> _shouldOverrideUrlLoading(
      InAppWebViewController controller, NavigationAction action) async {
    final url = action.request.url;
    if (_isLocalServerUrl(url)) return NavigationActionPolicy.ALLOW;
    if (url != null && url.toString() == 'about:blank') {
      return NavigationActionPolicy.ALLOW;
    }
    if (url != null &&
        action.isForMainFrame &&
        (url.scheme == 'http' || url.scheme == 'https')) {
      _offerExternal(url);
    }
    return NavigationActionPolicy.CANCEL;
  }

  void _offerExternal(WebUri url) {
    if (!mounted || _externalPromptOpen) return;
    _externalPromptOpen = true;
    showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Leave this circle?'),
        content: Text(
          'This circle tried to open an external page:\n\n$url\n\n'
          'External pages never get access to the wallet bridge. '
          'Open it in your browser instead?',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Open in browser'),
          ),
        ],
      ),
    ).then((open) async {
      _externalPromptOpen = false;
      if (open == true) {
        await launchUrl(
          Uri.parse(url.toString()),
          mode: LaunchMode.externalApplication,
        );
      }
    });
  }

  void _onNavigate(String uri) {
    if (!mounted) return;
    setState(() => _uri = uri);
    // Cross-circle navigation opens a fresh browser page.
    final rest = uri.startsWith('oct://') ? uri.substring(6) : '';
    final slash = rest.indexOf('/');
    final cid = slash < 0 ? rest : rest.substring(0, slash);
    // W2-2: an oct:// link inside a circle is untrusted input — a
    // malformed target id never opens a browser page (it used to
    // be substituted unescaped into the host page).
    if (cid.isNotEmpty && !isValidCircleId(cid)) return;
    if (cid.isNotEmpty && cid != widget.circleId) {
      Navigator.of(context).push(
        CupertinoPageRoute(
          builder: (_) => CircleBrowserPage(
            controller: _ctrl,
            circleId: cid,
            initialPath: slash < 0 ? '/index.html' : rest.substring(slash),
          ),
        ),
      );
    }
  }

  Future<void> _openExternal() async {
    final server = _server;
    if (server == null) return;
    await launchUrl(
      Uri.parse(server.viewUrl(widget.circleId, path: widget.initialPath)),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: Brand.surface,
        middle: Text(
          _uri,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.outfit(color: Brand.textSecondary, fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => _web?.reload(),
              child: const Icon(CupertinoIcons.refresh, size: 20),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: _openExternal,
              child: const Icon(CupertinoIcons.square_arrow_up, size: 20),
            ),
          ],
        ),
      ),
      child: SafeArea(child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: Brand.body(color: Brand.red)),
        ),
      );
    }
    final server = _server;
    if (server == null) {
      return const Center(child: CupertinoActivityIndicator(radius: 14));
    }
    if (Platform.isLinux) {
      // flutter_inappwebview has no Linux implementation; the local
      // server still runs, so the circle opens in the system browser
      // (the same way the official client presents circles).
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'This circle runs in your browser, served locally by '
                'the wallet — nothing leaves this device except node '
                'RPC reads.',
                textAlign: TextAlign.center,
                style: Brand.body(color: Brand.textSecondary),
              ),
              const SizedBox(height: 16),
              CupertinoButton.filled(
                onPressed: _openExternal,
                child: const Text('Open circle app'),
              ),
            ],
          ),
        ),
      );
    }
    if (!_envReady) {
      return const Center(child: CupertinoActivityIndicator(radius: 12));
    }
    return Stack(
      children: [
        InAppWebView(
          webViewEnvironment: _env,
          initialUrlRequest: URLRequest(
            url: WebUri(
                server.viewUrl(widget.circleId, path: widget.initialPath)),
          ),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true,
            mediaPlaybackRequiresUserGesture: false,
          ),
          onWebViewCreated: (controller) {
            _web = controller;
            // The initial page is the local host page, so the
            // bridge handlers go live with it (W2-2) and are then
            // kept in sync with navigation by _syncBridgeHandlers.
            _registerBridgeHandlers(controller);
          },
          shouldOverrideUrlLoading: _shouldOverrideUrlLoading,
          onLoadStart: (controller, url) {
            _syncBridgeHandlers(controller, url);
            if (mounted) setState(() => _loading = true);
          },
          onLoadStop: (controller, url) {
            _syncBridgeHandlers(controller, url);
            if (mounted) setState(() => _loading = false);
          },
        ),
        if (_loading)
          const Positioned(
            top: 12,
            right: 12,
            child: CupertinoActivityIndicator(radius: 10),
          ),
      ],
    );
  }
}
