import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/ui/circle_browser.dart';
import 'package:ouqro_wallet/wallet.dart';

import '../ide/ide_theme.dart';

/// Circle Manager: work with circles that already exist — load
/// their identity and object refs, fetch and preview assets, and
/// replace assets (text or binary files) with an itemized
/// dry-run before anything is signed. This is the management
/// half that Circle Studio (create + publish) doesn't cover.
///
/// Presentation speaks the workbench's IDE language (Ide palette,
/// cards, filled Material fields) like the Wallet and Privacy
/// tabs; the controller calls are the wallet core's.
class CircleManagerPage extends StatefulWidget {
  const CircleManagerPage({super.key});

  @override
  State<CircleManagerPage> createState() => _CircleManagerPageState();
}

class _CircleManagerPageState extends State<CircleManagerPage> {
  final _circleId = TextEditingController();
  final _path = TextEditingController(text: '/index.html');
  final _contentType = TextEditingController(text: 'text/html');
  final _passphrase = TextEditingController();
  final _editor = TextEditingController();

  Map<String, dynamic>? _info;
  List<String> _refs = const [];
  Uint8List? _pickedBytes;
  String? _pickedName;
  String _log = '';
  bool _busy = false;

  @override
  void dispose() {
    _circleId.dispose();
    _path.dispose();
    _contentType.dispose();
    _passphrase.dispose();
    _editor.dispose();
    super.dispose();
  }

  WalletController get _ctrl => context.read<WalletController>();

  bool get _sealed => (_info?['resource_mode'] ?? '') == 'sealed_read';

  void _say(String message) => setState(() => _log = message);

  Future<void> _load() async {
    final id = _circleId.text.trim();
    if (id.isEmpty) {
      _say('Enter a circle id');
      return;
    }
    setState(() => _busy = true);
    try {
      final info = await _ctrl.fetchCircleInfo(id);
      final (refs, error) = await _ctrl.fetchCircleObjectRefs(id);
      if (!mounted) return;
      setState(() {
        _info = info;
        _refs = refs;
        _log = error ?? 'Loaded — ${_refs.length} object refs';
      });
    } catch (e) {
      if (mounted) _say('Load failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fetchAsset() async {
    final id = _circleId.text.trim();
    setState(() => _busy = true);
    try {
      final result = await _ctrl.openCircleResource(
        id,
        path: _path.text.trim(),
        sealedMode: _sealed,
        passphrase: _passphrase.text,
      );
      if (!mounted) return;
      setState(() {
        _contentType.text = result.contentType;
        _pickedBytes = null;
        _pickedName = null;
        try {
          _editor.text = utf8.decode(result.bytes);
          _log = 'Fetched ${result.bytes.length} bytes'
              '${result.sealed ? ' (sealed, decrypted locally)' : ''}';
        } catch (_) {
          _editor.text = '';
          _pickedBytes = result.bytes;
          _pickedName = 'fetched (${result.bytes.length} bytes, binary)';
          _log = 'Fetched ${result.bytes.length} bytes (binary)';
        }
      });
    } catch (e) {
      if (mounted) _say('Fetch failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFile() async {
    final picked = await FilePicker.platform.pickFiles(withData: true);
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    if (file.bytes == null) return;
    setState(() {
      _pickedBytes = file.bytes;
      _pickedName = file.name;
      _path.text = '/${file.name}';
      _editor.text = '';
      _log = 'Picked ${file.name} (${file.size} bytes)';
    });
  }

  Uint8List get _payloadBytes =>
      _pickedBytes ?? Uint8List.fromList(utf8.encode(_editor.text));

  /// Dry-run summary + confirmation, then the replace publish.
  Future<void> _replace() async {
    final id = _circleId.text.trim();
    final bytes = _payloadBytes;
    final path = _path.text.trim();
    if (id.isEmpty || path.isEmpty) {
      _say('Enter a circle id and a path');
      return;
    }
    if (bytes.length > WalletController.circleAssetMaxBytes) {
      _say('Too large: ${bytes.length} bytes (32 MiB circle cap)');
      return;
    }
    if (_sealed && bytes.length > WalletController.circleAssetDirectMaxBytes) {
      _say('Sealed uploads are capped at 2 MiB in this build');
      return;
    }
    if (_sealed && _passphrase.text.isEmpty) {
      _say('Sealed circle — enter the passphrase first');
      return;
    }
    final chunks = bytes.length > WalletController.circleAssetDirectMaxBytes
        ? (bytes.length / WalletController.circleAssetDirectMaxBytes).ceil()
        : 1;
    final fee = WalletController.circleAssetFeeOu(bytes.length) +
        (chunks > 1
            ? WalletController.circleAssetFeeOu(200) * chunks
            : 0);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.side,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Ide.lineSoft),
        ),
        title: Text('Replace asset? (dry run)',
            style: Ide.uiSize(16,
                color: Colors.white, weight: FontWeight.w700)),
        content: Text(
            'Circle: $id\n'
            'Path: $path\n'
            'Size: ${bytes.length} bytes'
            '${chunks > 1 ? ' ($chunks chunks + manifest)' : ''}\n'
            'Mode: ${_sealed ? 'sealed (encrypted on-device)' : 'public'}\n'
            'Estimated fees: ~$fee ou\n'
            'Network: ${_ctrl.isDevnetSync ? 'devnet' : 'mainnet'}',
            style: Ide.monoSize(12, color: Ide.muted)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Ide.accent),
            child: const Text('Publish'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (_sealed) {
        await _ctrl.putCircleAssetSealed(
          circleId: id,
          path: path,
          bytes: bytes,
          contentType: _contentType.text.trim(),
          passphrase: _passphrase.text,
        );
      } else {
        await _ctrl.putCircleAsset(
          circleId: id,
          path: path,
          bytes: bytes,
          contentType: _contentType.text.trim(),
          onStep: (step) {
            if (mounted) _say(step);
          },
        );
      }
      if (mounted) _say('Published $path');
    } catch (e) {
      if (mounted) _say('Publish failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: Ide.uiSize(13, color: Ide.faint),
        filled: true,
        fillColor: const Color(0xFF23232F),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: BorderSide.none),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        isCollapsed: true,
      );

  Widget _fieldWidget(TextEditingController controller, String hint,
      {int maxLines = 1, bool mono = false, bool obscure = false}) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      obscureText: obscure,
      style: mono ? Ide.monoSize(12.5) : Ide.uiSize(13.5),
      decoration: _field(hint),
    );
  }

  Widget _card({
    required IconData icon,
    required Color iconBg,
    required String title,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: Ide.side,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Ide.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                    color: iconBg, borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Text(title,
                  style: Ide.uiSize(17,
                      color: Colors.white, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Circle Manager',
                style: Ide.uiSize(26,
                    color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Open circles that already exist, inspect their assets, '
              'and replace them — with the fees itemized before you sign.',
              style: Ide.uiSize(13.5, color: Ide.muted),
            ),
            const SizedBox(height: 24),
            _card(
              icon: Icons.circle_outlined,
              iconBg: Ide.accent,
              title: 'Open a circle',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: _fieldWidget(_circleId, 'Circle id (oct…)',
                              mono: true)),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: _busy ? null : _load,
                        style: FilledButton.styleFrom(
                            backgroundColor: Ide.accent,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 11)),
                        child: const Text('Load'),
                      ),
                    ],
                  ),
                  if (info != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14141B),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: Ide.lineSoft),
                      ),
                      child: SelectableText(
                        const JsonEncoder.withIndent('  ').convert(info),
                        style: Ide.monoSize(11.5),
                      ),
                    ),
                    if (_refs.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text('Object refs: ${_refs.join(', ')}',
                          style: Ide.uiSize(12, color: Ide.faint)),
                    ],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            _card(
              icon: Icons.description_outlined,
              iconBg: Ide.violet,
              title: 'Asset',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _fieldWidget(_path, 'Asset path (e.g. /index.html)'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _fieldWidget(_contentType, 'Content type')),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _fieldWidget(
                              _passphrase, 'Sealed passphrase (if sealed)',
                              obscure: true)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _busy ? null : _fetchAsset,
                        style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11)),
                        child: const Text('Fetch asset'),
                      ),
                      OutlinedButton(
                        onPressed: _busy ? null : _pickFile,
                        style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11)),
                        child: const Text('Pick a file…'),
                      ),
                      FilledButton(
                        onPressed: _busy ? null : _replace,
                        style: FilledButton.styleFrom(
                            backgroundColor: Ide.accent,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11)),
                        child: const Text('Replace asset'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          final id = _circleId.text.trim();
                          if (id.isEmpty) {
                            _say('Enter a circle id first');
                            return;
                          }
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CircleBrowserPage(
                                controller: _ctrl,
                                circleId: id,
                                initialPath: _path.text.trim(),
                                sealedMode: _sealed,
                                passphrase: _passphrase.text,
                              ),
                            ),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11)),
                        child: const Text('Open in Circle Browser'),
                      ),
                    ],
                  ),
                  if (_pickedName != null) ...[
                    const SizedBox(height: 10),
                    Text('Binary payload ready: $_pickedName',
                        style: Ide.uiSize(13, color: Ide.muted)),
                  ],
                  const SizedBox(height: 12),
                  _fieldWidget(_editor, 'Asset content (text)',
                      maxLines: 12, mono: true),
                ],
              ),
            ),
            if (_log.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(_log, style: Ide.uiSize(13, color: Ide.muted)),
            ],
          ],
        ),
      ),
    );
  }
}
