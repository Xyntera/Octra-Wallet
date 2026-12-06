import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../wallet.dart';
import 'brand.dart';
import 'scanner.dart';

/// Circles viewer (v1.4, read-only): look up any Octra circle by id
/// or `oct://` URI and inspect its public metadata, program info and
/// object references — the same unauthenticated reads the official
/// web client uses. Object browsing itself requires an authenticated
/// member read on the node today; when the node asks for that, the
/// page says so instead of failing. Recently viewed circles are kept
/// per network for quick re-opening.
class CirclesPage extends StatefulWidget {
  const CirclesPage({super.key});

  @override
  State<CirclesPage> createState() => _CirclesPageState();
}

class _CirclesPageState extends State<CirclesPage> {
  final TextEditingController _input = TextEditingController();
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _info;
  Map<String, dynamic>? _program;
  List<String> _objectRefs = const [];
  String? _objectsError;
  List<String> _recents = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRecents());
  }

  @override
  void dispose() {
    _input.dispose();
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
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
      _program = null;
      _objectRefs = const [];
      _objectsError = null;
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
              'id or oct:// URI to inspect its public metadata.',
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
            if (_info != null) ...[
              const SizedBox(height: 24),
              _infoCard(),
              if (_program != null) ...[
                const SizedBox(height: 16),
                _programCard(),
              ],
              const SizedBox(height: 16),
              _objectsCard(),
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
                  ? 'Object browsing needs an authenticated member read '
                      'on the node — that arrives in a later update. '
                      'Identity and program info above are public.'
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
}
