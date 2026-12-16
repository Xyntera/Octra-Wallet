import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:flutter/cupertino.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../circle_server.dart';
import '../utils/circle_bridge_policy.dart';
import '../wallet.dart';
import 'brand.dart';

/// Circle browser (v1.4.2): opens a circle as a running app, the
/// way the official web client does — the circle's resources are
/// served by a local server (see [CircleServer]) and rendered in a
/// webview with the `window.OctraCircle` bridge. Read bridge
/// methods are answered from the node only after the user's
/// per-circle consent grant for the read's scope (W2-5, mirroring
/// webcli's ensureBridgeGrant); anything that would sign
/// (program calls, asset uploads, circle deploys, wallet sends,
/// low-level runtime writes)
/// asks the user natively first, per call, with the exact values
/// that will be signed — never from a cached grant, and a circle
/// page never sees a PIN or key material. The webview is locked to the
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
  final Map<String, DateTime> _readGrants = {};

  // Signed writes: bounded prompt queue (a spamming page queues
  // behind the one dialog on screen, then fails fast) and the
  // circles this browser session created via circle.deploy —
  // the only non-opened circles asset uploads may target
  // (upstream's bridgeCreatedCircleIds rule; ours resets with
  // the page, which is stricter).
  final CircleBridgeWriteGate _writeGate = CircleBridgeWriteGate();
  final Set<String> _createdCircleIds = {};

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
            : (Platform.environment['APPDATA'] ?? Directory.systemTemp.path);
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
  static String? _readScopeOf(String method) => circleBridgeReadScopeOf(method);

  /// The consent text for a scope — webcli's bridgeGrantTextOf
  /// wording (static/circles.js), naming the circle by its URI.
  static String _readGrantText(String cid, String scope) =>
      circleBridgeGrantText(cid, scope);

  /// Mirrors webcli's ensureBridgeGrant: the first read of a scope
  /// for a circle asks the user once (serialized on the same chain
  /// as program-call confirmations, so dialogs never stack); the
  /// grant then covers that circle + scope for the rest of this
  /// browser session. A denial fails the read with webcli's
  /// refusal error — the bridge returns nothing for that circle.
  Future<void> _ensureReadGrant(String cid, String method) {
    final scope = _readScopeOf(method);
    if (scope == null) return Future.value();
    // Bind the grant to the active wallet and expire it after
    // five minutes, mirroring webcli's grant key + TTL: switching
    // wallets mid-session must re-ask, never inherit consent.
    final key = '$cid:$scope:${_ctrl.currentWallet?.address ?? ''}';
    final until = _readGrants[key];
    if (until != null && until.isAfter(DateTime.now())) {
      return Future.value();
    }
    final completer = Completer<void>();
    _confirmChain = _confirmChain.then((_) async {
      try {
        final grantedUntil = _readGrants[key];
        if (grantedUntil == null || !grantedUntil.isAfter(DateTime.now())) {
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
          _readGrants[key] = DateTime.now().add(const Duration(minutes: 5));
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
    // Reject malformed / target-overriding read payloads before
    // bothering the user with a consent prompt.
    circleBridgeReadSpecs[method]?.validate(payload);
    // Signed writes never touch the read-grant system: each one
    // is validated, frozen, and confirmed natively per call.
    if (circleBridgeConfirmationRequired(method) && method != 'program.call') {
      return _bridgeWrite(cid, method, payload);
    }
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
        return _confirmProgramCall(cid, payload);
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
      case 'wallet.keys':
        return _ctrl.fetchBridgeWalletKeys();
      default:
        final spec = circleBridgeReadSpecs[method];
        if (spec != null) {
          return _ctrl.fetchCircleBridgeRead(cid, spec, payload);
        }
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

  // --- Signed writes (per-call native confirmation) ------------------
  //
  // Every write follows the same shape: refuse watch-only/no
  // wallet before any prompt, validate + freeze the payload into
  // a prepared value, show that exact value in a native dialog,
  // re-check the signing wallet is still the one shown, then
  // execute the prepared value. Denial throws upstream's
  // cancellation error and is final for the call. Nothing here
  // reads or writes the read-grant cache.

  String _requireSigningWalletAddress() {
    final wallet = _ctrl.currentWallet;
    if (wallet == null || wallet.watchOnly) {
      throw StateError('Watch-only wallet cannot sign circle bridge writes.');
    }
    return wallet.address;
  }

  void _assertSigningWalletUnchanged(String address) {
    final wallet = _ctrl.currentWallet;
    if (wallet == null || wallet.watchOnly || wallet.address != address) {
      throw StateError('wallet session changed');
    }
    if (!mounted) throw StateError('Circle browser is closed.');
  }

  /// Shows one write confirmation on the serialized dialog chain,
  /// bounded by the write gate. Returns true only on explicit
  /// approval; denial/cancel returns false.
  Future<bool> _confirmBridgeWrite(String title, String body) {
    if (!_writeGate.tryAcquire()) {
      throw StateError('wallet approval queue full');
    }
    final completer = Completer<bool>();
    _confirmChain = _confirmChain.then((_) async {
      try {
        if (!mounted) throw StateError('Circle browser is closed.');
        final approved = await showCupertinoDialog<bool>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: Text(title),
            content: SingleChildScrollView(child: Text(body)),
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
        completer.complete(approved == true);
      } catch (e) {
        completer.completeError(e);
      } finally {
        _writeGate.release();
      }
    });
    return completer.future;
  }

  Future<Map<String, dynamic>> _bridgeWrite(
      String cid, String method, Map<String, dynamic> payload) {
    switch (method) {
      case 'circle.asset_plain':
        return _bridgeAssetPlain(cid, payload);
      case 'circle.deploy':
        return _bridgeDeploy(cid, payload);
      case 'wallet.send':
        return _bridgeWalletSend(cid, payload);
      default:
        if (circleBridgeRuntimeWriteMethods.contains(method)) {
          return _bridgeRuntimeWrite(cid, method, payload);
        }
        throw StateError('This circle asked for "$method", which this '
            'build does not support yet.');
    }
  }

  /// One low-level runtime write (*.put, object.* writes,
  /// key.grant/extend/revoke/erase, outbox.open, ingress.commit,
  /// relay.claim/cancel): validated and frozen by
  /// prepareBridgeRuntimeWrite before the prompt, confirmed with
  /// the full signed message/params, then submitted as prepared.
  Future<Map<String, dynamic>> _bridgeRuntimeWrite(
      String cid, String method, Map<String, dynamic> payload) async {
    final from = _requireSigningWalletAddress();
    final write = prepareBridgeRuntimeWrite(
      method: method,
      activeCircleId: cid,
      signingAddress: from,
      payload: payload,
      feeOfRawBytes: WalletController.circleAssetFeeOu,
    );
    final approved = await _confirmBridgeWrite(
      'Circle runtime write',
      circleBridgeWriteConfirmationText(
        requestingCircleId: cid,
        action: write.action,
        detailLines: write.detailLines,
        fromAddress: from,
        networkLabel: _ctrl.activeNetworkLabelSync,
        feeOu: write.feeOu,
        feeExceedsReference: write.feeExceedsReference,
        referenceFeeOu: write.referenceFeeOu,
      ),
    );
    if (!approved) {
      throw StateError(circleBridgeWriteCancelledError(method));
    }
    _assertSigningWalletUnchanged(from);
    final res = await _ctrl.submitCircleRuntimeWrite(write);
    final err = _ctrl.rpc.rpcError(res);
    if (err != null) throw StateError(err);
    return {'tx_hash': _ctrl.txHashOf(res) ?? ''};
  }

  Future<Map<String, dynamic>> _bridgeAssetPlain(
      String cid, Map<String, dynamic> payload) async {
    final from = _requireSigningWalletAddress();
    final write = prepareBridgeAssetPlain(
      activeCircleId: cid,
      createdCircleIds: _createdCircleIds,
      payload: payload,
      maxBytes: WalletController.circleAssetMaxBytes,
    );
    // Owner check for the opened circle (session-created circles
    // are ours by construction and may not be indexed yet). A
    // sealed target refuses plain uploads up front instead of
    // letting the node reject a signed put.
    if (write.circleId == cid) {
      final info = await _ctrl.fetchCircleInfo(cid);
      final owner = info['owner']?.toString() ?? '';
      if (owner != from) {
        throw StateError('circle.asset_plain target denied: active '
            'wallet does not own this circle');
      }
      if (info['resource_mode']?.toString() == 'sealed_read' ||
          info['privacy_class']?.toString() == 'sealed') {
        throw StateError('circle.asset_plain refused: this is a '
            'sealed circle — plain assets would be public');
      }
    }
    final fee = bridgeAssetPlainFee(
      write,
      feeOf: WalletController.circleAssetFeeOu,
      directMaxBytes: WalletController.circleAssetDirectMaxBytes,
      chunkBytes: WalletController.circleAssetChunkBytes,
    );
    final digest = crypto_hash.sha256.convert(write.bytes).toString();
    final approved = await _confirmBridgeWrite(
      'Circle asset upload',
      circleBridgeWriteConfirmationText(
        requestingCircleId: cid,
        action: 'upload a public asset',
        detailLines: [
          'Target circle: ${write.circleId}',
          'Path: ${write.path}',
          'Content type: ${write.contentType}',
          'Size: ${write.bytes.length} bytes',
          'SHA-256: $digest',
          'Transactions: ${fee.txCount}'
              '${fee.chunked ? ' (chunked upload + manifest)' : ''}',
        ],
        fromAddress: from,
        networkLabel: _ctrl.activeNetworkLabelSync,
        feeOu: fee.totalFeeOu,
      ),
    );
    if (!approved) {
      throw StateError(circleBridgeWriteCancelledError('circle.asset_plain'));
    }
    _assertSigningWalletUnchanged(from);
    final txHashes = await _ctrl.putCircleAsset(
      circleId: write.circleId,
      path: write.path,
      bytes: write.bytes,
      contentType: write.contentType,
    );
    return {
      'circle_id': write.circleId,
      'path': write.path,
      'size_bytes': write.bytes.length.toString(),
      'chunked': fee.chunked,
      if (fee.chunked) 'chunks': fee.txCount - 1,
      if (fee.chunked)
        'chunk_tx_hashes': txHashes.sublist(0, txHashes.length - 1),
      'tx_hash': txHashes.isEmpty ? '' : txHashes.last,
    };
  }

  Future<Map<String, dynamic>> _bridgeDeploy(
      String cid, Map<String, dynamic> payload) async {
    final from = _requireSigningWalletAddress();
    final write = prepareBridgeDeploy(payload);
    final approved = await _confirmBridgeWrite(
      'Create circle',
      circleBridgeWriteConfirmationText(
        requestingCircleId: cid,
        action: 'create a new ${write.profile} circle',
        detailLines: [
          'Profile: ${write.profile}',
          'Owner: $from',
        ],
        fromAddress: from,
        networkLabel: _ctrl.activeNetworkLabelSync,
        feeOu: WalletController.circleDeployFeeOu,
      ),
    );
    if (!approved) {
      throw StateError(circleBridgeWriteCancelledError('circle.deploy'));
    }
    _assertSigningWalletUnchanged(from);
    final deployed = await _ctrl.deployCircle(sealed: write.sealed);
    final err = _ctrl.rpc.rpcError(deployed.res);
    if (err != null) throw StateError(err);
    if (!isValidCircleId(deployed.circleId)) {
      throw StateError('circle deploy returned invalid id');
    }
    _createdCircleIds.add(deployed.circleId);
    return {
      'circle_id': deployed.circleId,
      'tx_hash': _ctrl.txHashOf(deployed.res) ?? '',
      'profile': write.profile,
    };
  }

  Future<Map<String, dynamic>> _bridgeWalletSend(
      String cid, Map<String, dynamic> payload) async {
    final from = _requireSigningWalletAddress();
    final write = prepareBridgeWalletSend(payload);
    final referenceFeeOu =
        int.tryParse(await _ctrl.recommendedFeeRaw('standard')) ?? 1000;
    final fee = circleBridgeFeeOu(payload, referenceFeeOu: referenceFeeOu);
    final approved = await _confirmBridgeWrite(
      'Wallet transfer',
      circleBridgeWriteConfirmationText(
        requestingCircleId: cid,
        action: 'send OCT from your wallet',
        detailLines: [
          'To: ${write.to}',
        ],
        fromAddress: from,
        networkLabel: _ctrl.activeNetworkLabelSync,
        feeOu: fee.feeOu,
        amountRawOu: write.amountRawOu,
        feeExceedsReference: fee.exceedsReference,
        referenceFeeOu: referenceFeeOu,
      ),
    );
    if (!approved) {
      throw StateError(circleBridgeWriteCancelledError('wallet.send'));
    }
    _assertSigningWalletUnchanged(from);
    final res = await _ctrl.sendTransactionExact(
      to: write.to,
      amountRawOu: write.amountRawOu,
      feeOu: fee.feeOu,
    );
    final err = _ctrl.rpc.rpcError(res);
    if (err != null) throw StateError(err);
    return {
      'tx_hash': _ctrl.txHashOf(res) ?? '',
      'to': write.to,
      'amount': write.amountText,
      'amount_raw': write.amountRawOu.toString(),
    };
  }

  Future<Map<String, dynamic>> _confirmProgramCall(
      String cid, Map<String, dynamic> payload) async {
    final from = _requireSigningWalletAddress();
    final method = (payload['method'] ?? '').toString();
    if (method.isEmpty) throw StateError('program.call needs a method.');
    if (payload.containsKey('address') ||
        (payload.containsKey('circle_id') &&
            payload['circle_id'].toString() != cid)) {
      throw StateError('bridge target override denied');
    }
    final params = payload['params'] is List
        ? (payload['params'] as List).cast<dynamic>()
        : const <dynamic>[];
    final paramsRaw = payload['params_raw']?.toString();
    final paramsText = paramsRaw ?? jsonEncode(params);
    if (paramsText.length > 65536) {
      throw StateError('program parameters exceed display limit');
    }
    final amountRaw = (payload['amount'] ?? '0').toString();
    if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(amountRaw)) {
      throw StateError('program.call amount invalid');
    }
    final referenceFeeOu =
        int.tryParse(await _ctrl.recommendedFeeRaw('call')) ?? 1000;
    final fee = circleBridgeFeeOu(payload, referenceFeeOu: referenceFeeOu);
    final approved = await _confirmBridgeWrite(
      'Circle program call',
      circleBridgeWriteConfirmationText(
        requestingCircleId: cid,
        action: 'run "$method" on its program',
        detailLines: [
          'Program circle: $cid',
          'Method: $method',
          'Params: $paramsText',
        ],
        fromAddress: from,
        networkLabel: _ctrl.activeNetworkLabelSync,
        feeOu: fee.feeOu,
        amountRawOu: BigInt.parse(amountRaw),
        feeExceedsReference: fee.exceedsReference,
        referenceFeeOu: referenceFeeOu,
      ),
    );
    if (!approved) throw StateError('program call cancelled');
    _assertSigningWalletUnchanged(from);
    final res = await _ctrl.callCircleProgram(
      circleId: cid,
      method: method,
      params: params,
      paramsRaw: paramsRaw,
      amountRaw: amountRaw,
      feeOu: fee.feeOu.toString(),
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
  void _syncBridgeHandlers(InAppWebViewController controller, WebUri? url) {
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
              textAlign: TextAlign.center, style: Brand.body(color: Brand.red)),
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
