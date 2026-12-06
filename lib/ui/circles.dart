import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors, SelectableText;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../utils/circle_sealed.dart';
import '../wallet.dart';
import 'brand.dart';
import 'circle_browser.dart';
import 'circle_studio.dart';
import 'scanner.dart';

/// Circles viewer (v1.4; signed + sealed reads v1.4.2): look up any
/// Octra circle by id or `oct://` URI, inspect its public metadata,
/// program info and object references, and open its resources.
/// Reads mirror the official web client: public reads first, then
/// the wallet-signed `...Auth` variants when the node requires an
/// authenticated read. Circles in `sealed_read` mode serve only
/// ciphertext — opening a resource then needs the sealed read
/// passphrase, which derives the decryption key locally and never
/// leaves the device. Recently viewed circles are kept per network
/// for quick re-opening.
class CirclesPage extends StatefulWidget {
  const CirclesPage({super.key});

  @override
  State<CirclesPage> createState() => _CirclesPageState();
}

class _CirclesPageState extends State<CirclesPage> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _path =
      TextEditingController(text: '/index.html');
  final TextEditingController _passphrase = TextEditingController();
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _info;
  Map<String, dynamic>? _program;
  List<String> _objectRefs = const [];
  String? _objectsError;
  List<String> _recents = const [];
  bool _resourceLoading = false;
  String? _resourceError;
  Uint8List? _resourceBytes;
  String _resourceContentType = '';
  bool _resourceSealed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRecents());
  }

  @override
  void dispose() {
    _input.dispose();
    _path.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    final ctrl = context.read<WalletController>();
    final recents = await ctrl.loadRecentCircles();
    if (mounted) setState(() => _recents = recents);
  }

  /// Accepts a raw circle id or an `oct://<id>/...` URI (the form the
  /// web client uses) and returns the id, or null when the input
  /// cannot be one.
  static String? parseCircleId(String raw) {
    var value = raw.trim();
    if (value.startsWith('oct://')) {
      value = value.substring('oct://'.length);
      final slash = value.indexOf('/');
      if (slash >= 0) value = value.substring(0, slash);
    }
    if (value.startsWith('oct') && value.length >= 40 && value.length <= 64) {
      return value;
    }
    return null;
  }

  /// The resource path of an `oct://<id>/path` URI, or null when the
  /// input carries no path.
  static String? parseCirclePath(String raw) {
    var value = raw.trim();
    if (!value.startsWith('oct://')) return null;
    value = value.substring('oct://'.length);
    final slash = value.indexOf('/');
    if (slash < 0) return null;
    final path = value.substring(slash);
    return path.isEmpty ? null : path;
  }

  Future<void> _open(String rawInput) async {
    final ctrl = context.read<WalletController>();
    final id = parseCircleId(rawInput);
    if (id == null) {
      setState(() {
        _error = 'That does not look like a circle id. Paste an oct… id '
            'or an oct:// circle URI.';
        _info = null;
      });
      return;
    }
    final uriPath = parseCirclePath(rawInput);
    if (uriPath != null) _path.text = uriPath;
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
      _program = null;
      _objectRefs = const [];
      _objectsError = null;
      _resourceError = null;
      _resourceBytes = null;
      _resourceContentType = '';
      _resourceSealed = false;
    });
    try {
      final info = await ctrl.fetchCircleInfo(id);
      await ctrl.rememberRecentCircle(id);
      final programFuture = ctrl.fetchCircleProgramInfo(id);
      final objectsFuture = ctrl.fetchCircleObjectRefs(id);
      final program = await programFuture;
      final objects = await objectsFuture;
      if (!mounted) return;
      setState(() {
        _info = info;
        _program = program;
        _objectRefs = objects.$1;
        _objectsError = objects.$2;
        _loading = false;
      });
      _loadRecents();
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Bad state: ', '');
      setState(() {
        _loading = false;
        _error = message.contains('not found')
            ? 'Circle not found on ${ctrl.activeNetworkLabelSync}. '
                'Check the id, or switch networks.'
            : message.toLowerCase().contains('method')
                ? 'Circles are not supported on this network yet.'
                : message;
      });
    }
  }

  Future<void> _openResource() async {
    final ctrl = context.read<WalletController>();
    final info = _info;
    if (info == null) return;
    final circleId = (info['circle_id'] ?? '').toString();
    if (circleId.isEmpty) return;
    setState(() {
      _resourceLoading = true;
      _resourceError = null;
      _resourceBytes = null;
    });
    try {
      final result = await ctrl.openCircleResource(
        circleId,
        path: _path.text,
        sealedMode: info['resource_mode']?.toString() == 'sealed_read',
        passphrase: _passphrase.text,
      );
      if (!mounted) return;
      setState(() {
        _resourceLoading = false;
        _resourceBytes = result.bytes;
        _resourceContentType = result.contentType;
        _resourceSealed = result.sealed;
      });
    } catch (e) {
      if (!mounted) return;
      final message = e
          .toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('FormatException: ', '');
      setState(() {
        _resourceLoading = false;
        _resourceError = message.contains('not found')
            ? 'No resource at that path in this circle.'
            : message;
      });
    }
  }

  /// Opens the circle as a running app in the circle browser
  /// (local server + webview; see CircleBrowserPage).
  void _openApp() {
    final ctrl = context.read<WalletController>();
    final info = _info;
    if (info == null) return;
    final circleId = (info['circle_id'] ?? '').toString();
    if (circleId.isEmpty) return;
    final path = _path.text.trim();
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => CircleBrowserPage(
          controller: ctrl,
          circleId: circleId,
          initialPath: path.isEmpty ? '/index.html' : path,
          sealedMode: info['resource_mode']?.toString() == 'sealed_read',
          passphrase: _passphrase.text,
        ),
      ),
    );
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(
      CupertinoPageRoute(builder: (_) => const ScannerPage()),
    );
    if (raw != null && raw.isNotEmpty && mounted) {
      _input.text = raw;
      _open(raw);
    }
  }

  void _copy(String value) {
    Clipboard.setData(ClipboardData(text: value));
    HapticFeedback.selectionClick();
    _toast('Copied');
  }

  void _toast(String message) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: CupertinoNavigationBar(
        middle: Text('Circles', style: Brand.headline()),
        backgroundColor: Brand.glass,
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: (ctrl.isDevnetSync ? Brand.amber : Brand.greenBright)
                .withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: (ctrl.isDevnetSync ? Brand.amber : Brand.greenBright)
                  .withValues(alpha: 0.35),
              width: 0.5,
            ),
          ),
          child: Text(
            ctrl.activeNetworkLabelSync,
            style: GoogleFonts.outfit(
              color: ctrl.isDevnetSync ? Brand.amber : Brand.greenBright,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          children: [
            Text('EXPLORE · READ-ONLY', style: Brand.eyebrow()),
            const SizedBox(height: 10),
            Text(
              'Circles are Octra\'s private app spaces. Paste a circle '
              'id or oct:// URI to inspect it and open its resources. '
              'Sealed circles ask for their read passphrase — it never '
              'leaves your device.',
              style: Brand.body(color: Brand.textSecondary),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: Brand.glassCard(radius: Brand.radiusPanel),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CupertinoTextField(
                    controller: _input,
                    placeholder: 'oct… circle id or oct:// URI',
                    placeholderStyle:
                        GoogleFonts.outfit(color: Brand.textTertiary),
                    style: GoogleFonts.outfit(
                        color: Colors.white, fontSize: 14),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 13),
                    decoration: Brand.input(),
                    suffix: CupertinoButton(
                      padding: const EdgeInsets.only(right: 10),
                      onPressed: _scan,
                      child: const Icon(CupertinoIcons.qrcode_viewfinder,
                          color: Brand.accent, size: 20),
                    ),
                    onSubmitted: _open,
                  ),
                  const SizedBox(height: 12),
                  CupertinoButton.filled(
                    onPressed: _loading ? null : () => _open(_input.text),
                    child: _loading
                        ? const CupertinoActivityIndicator(
                            color: Colors.white)
                        : const Text('View Circle'),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Brand.red.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(Brand.radiusRow),
                  border: Border.all(
                      color: Brand.red.withValues(alpha: 0.3), width: 0.5),
                ),
                child: Text(_error!,
                    style: Brand.body(color: Brand.red)),
              ),
            ],
            const SizedBox(height: 24),
            _studioCard(),
            if (_info != null) ...[
              const SizedBox(height: 24),
              _infoCard(),
              if (_program != null) ...[
                const SizedBox(height: 16),
                _programCard(),
              ],
              const SizedBox(height: 16),
              _objectsCard(),
              const SizedBox(height: 16),
              _resourceCard(),
            ] else if (!_loading && _recents.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('RECENTLY VIEWED', style: Brand.eyebrow()),
              const SizedBox(height: 10),
              for (final id in _recents)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: () {
                      _input.text = id;
                      _open(id);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: Brand.fill,
                        borderRadius:
                            BorderRadius.circular(Brand.radiusRow),
                        border: Border.all(color: Brand.stroke),
                      ),
                      child: Row(
                        children: [
                          const Icon(CupertinoIcons.circle_grid_hex,
                              color: Brand.accent, size: 18),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              id,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(
                                color: Colors.white,
                                fontSize: 13,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          ),
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () async {
                              await ctrl.removeRecentCircle(id);
                              _loadRecents();
                            },
                            child: const Icon(CupertinoIcons.clear_circled,
                                color: Brand.textTertiary, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value, {bool copyable = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(label, style: Brand.caption()),
          ),
          Expanded(
            child: GestureDetector(
              onTap: copyable ? () => _copy(value) : null,
              child: Text(
                value,
                style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 13.5,
                  height: 1.35,
                ),
              ),
            ),
          ),
          if (copyable)
            const Padding(
              padding: EdgeInsets.only(left: 6, top: 1),
              child: Icon(CupertinoIcons.doc_on_doc,
                  color: Brand.textTertiary, size: 13),
            ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    final info = _info!;
    String v(String key) => (info[key] ?? '—').toString();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Brand.accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(CupertinoIcons.circle_grid_hex,
                    color: Brand.accent, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Circle', style: Brand.headline()),
              ),
              if (v('privacy_class') != '—')
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: Brand.green.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    v('privacy_class'),
                    style: GoogleFonts.outfit(
                      color: Brand.greenBright,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _metaRow('circle_id', v('circle_id'), copyable: true),
          _metaRow('owner', v('owner'), copyable: true),
          _metaRow('runtime', v('runtime')),
          _metaRow('browser_mode', v('browser_mode')),
          _metaRow('resource_mode', v('resource_mode')),
          _metaRow('version', v('version')),
          _metaRow('code_hash', v('code_hash'), copyable: true),
          _metaRow('stable_root', v('stable_root'), copyable: true),
          _metaRow('assets_root', v('assets_root'), copyable: true),
        ],
      ),
    ).animate().fadeIn(duration: 280.ms).slideY(begin: 0.04);
  }

  Widget _programCard() {
    final program = _program!;
    final scalarKeys = program.entries
        .where((e) => e.value is String || e.value is num || e.value is bool)
        .toList();
    final countedKeys = program.entries
        .where((e) => e.value is List || e.value is Map)
        .toList();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Program', style: Brand.headline()),
          const SizedBox(height: 10),
          for (final e in scalarKeys)
            _metaRow(e.key, e.value.toString(),
                copyable: e.value.toString().length > 24),
          for (final e in countedKeys)
            _metaRow(
              e.key,
              e.value is List
                  ? '${(e.value as List).length} entries'
                  : '${(e.value as Map).length} fields',
            ),
          if (scalarKeys.isEmpty && countedKeys.isEmpty)
            Text('No program details served.',
                style: Brand.caption()),
        ],
      ),
    ).animate().fadeIn(duration: 280.ms).slideY(begin: 0.04);
  }

  Widget _objectsCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Objects', style: Brand.headline()),
          const SizedBox(height: 10),
          if (_objectsError != null)
            Text(
              _objectsError!.toLowerCase().contains('auth')
                  ? 'The node refused both the public and the '
                      'wallet-signed object read for this circle.'
                  : _objectsError!,
              style: Brand.body(color: Brand.textSecondary),
            )
          else if (_objectRefs.isEmpty)
            Text('This circle exposes no public objects.',
                style: Brand.caption())
          else
            for (final ref in _objectRefs)
              _metaRow('ref', ref, copyable: true),
        ],
      ),
    ).animate().fadeIn(duration: 280.ms).slideY(begin: 0.04);
  }

  Widget _studioCard() {
    // Developer features (Circle Studio, and the dev tooling that
    // follows it) are desktop-only; mobile keeps the circle
    // browser and the viewer.
    final isDesktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    if (!isDesktop) return const SizedBox.shrink();
    final ctrl = context.read<WalletController>();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Circle Studio', style: Brand.headline()),
          const SizedBox(height: 6),
          Text(
            'Create your own circle and publish it to '
            '${ctrl.activeNetworkLabelSync} — it gets an oct:// '
            'address owned by your wallet. Deploy costs 0.2 OCT '
            'plus per-file upload fees.',
            style: Brand.body(color: Brand.textSecondary),
          ),
          const SizedBox(height: 14),
          CupertinoButton.filled(
            onPressed: () => Navigator.of(context).push(
              CupertinoPageRoute(
                builder: (_) => CircleStudioPage(controller: ctrl),
              ),
            ),
            child: const Text('Create a circle'),
          ),
        ],
      ),
    ).animate().fadeIn(duration: 280.ms).slideY(begin: 0.04);
  }

  Widget _resourceCard() {
    final sealedMode = _info?['resource_mode']?.toString() == 'sealed_read';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Open resource', style: Brand.headline()),
          const SizedBox(height: 6),
          Text(
            sealedMode
                ? 'This circle is sealed: resources are served as '
                    'ciphertext and decrypted here with the read '
                    'passphrase.'
                : 'Fetch a file from this circle, e.g. its index page.',
            style: Brand.body(color: Brand.textSecondary),
          ),
          const SizedBox(height: 14),
          CupertinoTextField(
            controller: _path,
            placeholder: '/index.html',
            placeholderStyle: GoogleFonts.outfit(color: Brand.textTertiary),
            style: GoogleFonts.outfit(color: Colors.white, fontSize: 14),
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: Brand.input(),
            onSubmitted: (_) => _openResource(),
          ),
          const SizedBox(height: 10),
          CupertinoTextField(
            controller: _passphrase,
            placeholder: 'Sealed read passphrase (sealed circles only)',
            placeholderStyle: GoogleFonts.outfit(color: Brand.textTertiary),
            style: GoogleFonts.outfit(color: Colors.white, fontSize: 14),
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: Brand.input(),
            obscureText: true,
            onSubmitted: (_) => _openResource(),
          ),
          const SizedBox(height: 12),
          CupertinoButton.filled(
            onPressed: _resourceLoading ? null : _openResource,
            child: _resourceLoading
                ? const CupertinoActivityIndicator(color: Colors.white)
                : const Text('Open'),
          ),
          const SizedBox(height: 10),
          CupertinoButton(
            onPressed: _openApp,
            child: const Text('Open as app — full circle GUI'),
          ),
          if (_resourceError != null) ...[
            const SizedBox(height: 12),
            Text(_resourceError!,
                style: Brand.body(color: Brand.red)),
          ],
          if (_resourceBytes != null) ...[
            const SizedBox(height: 14),
            Text(
              '${_resourceContentType.isEmpty ? 'application/octet-stream' : _resourceContentType}'
              ' · ${_resourceBytes!.length} bytes'
              '${_resourceSealed ? ' · sealed — decrypted on this device' : ''}',
              style: Brand.caption(),
            ),
            const SizedBox(height: 10),
            _resourceBody(),
          ],
        ],
      ),
    ).animate().fadeIn(duration: 280.ms).slideY(begin: 0.04);
  }

  Widget _resourceBody() {
    final bytes = _resourceBytes!;
    if (isTextContentType(_resourceContentType)) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: SingleChildScrollView(
          child: SelectableText(
            utf8.decode(bytes, allowMalformed: true),
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ),
      );
    }
    if (_resourceContentType.toLowerCase().startsWith('image/')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(Brand.radiusRow),
        child: Image.memory(bytes, fit: BoxFit.contain),
      );
    }
    return Text(
      'Loaded ${_resourceBytes!.length} bytes of binary content.',
      style: Brand.body(color: Brand.textSecondary),
    );
  }
}
