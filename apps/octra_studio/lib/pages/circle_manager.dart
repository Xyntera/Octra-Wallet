import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/ui/circle_browser.dart';
import 'package:ouqro_wallet/wallet.dart';

/// Circle Manager: work with circles that already exist — load
/// their identity and object refs, fetch and preview assets, and
/// replace assets (text or binary files) with an itemized
/// dry-run before anything is signed. This is the management
/// half that Circle Studio (create + publish) doesn't cover.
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
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Replace asset? (dry run)'),
        content: Text(
            'Circle: $id\n'
            'Path: $path\n'
            'Size: ${bytes.length} bytes'
            '${chunks > 1 ? ' ($chunks chunks + manifest)' : ''}\n'
            'Mode: ${_sealed ? 'sealed (encrypted on-device)' : 'public'}\n'
            'Estimated fees: ~$fee ou\n'
            'Network: ${_ctrl.isDevnetSync ? 'devnet' : 'mainnet'}'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Publish'),
            onPressed: () => Navigator.pop(ctx, true),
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

  Widget _field(TextEditingController controller, String placeholder,
      {int maxLines = 1, bool mono = false, bool obscure = false}) {
    return CupertinoTextField(
      controller: controller,
      maxLines: maxLines,
      obscureText: obscure,
      placeholder: placeholder,
      placeholderStyle: GoogleFonts.outfit(color: Colors.white30, fontSize: 13),
      style: mono
          ? GoogleFonts.robotoMono(color: Colors.white, fontSize: 12.5)
          : GoogleFonts.outfit(color: Colors.white, fontSize: 13.5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
    );
  }

  Widget _button(String label, VoidCallback? onPressed,
      {bool primary = false}) {
    return CupertinoButton(
      color: primary ? CupertinoColors.systemBlue : null,
      borderRadius: BorderRadius.circular(10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      onPressed: onPressed,
      child: Text(label,
          style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
      children: [
        Text('Circle Manager',
            style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          'Open circles that already exist, inspect their assets, '
          'and replace them — with the fees itemized before you sign.',
          style: GoogleFonts.outfit(color: Colors.white38, fontSize: 13),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _field(_circleId, 'Circle id (oct…)')),
            const SizedBox(width: 10),
            _button('Load', _busy ? null : _load, primary: true),
          ],
        ),
        if (info != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(info),
              style: GoogleFonts.robotoMono(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 11.5),
            ),
          ),
          if (_refs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Object refs: ${_refs.join(', ')}',
                style: GoogleFonts.outfit(
                    color: Colors.white38, fontSize: 12)),
          ],
        ],
        const SizedBox(height: 18),
        _field(_path, 'Asset path (e.g. /index.html)'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _field(_contentType, 'Content type')),
            const SizedBox(width: 10),
            Expanded(
                child: _field(_passphrase, 'Sealed passphrase (if sealed)',
                    obscure: true)),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _button('Fetch asset', _busy ? null : _fetchAsset),
            _button('Pick a file…', _busy ? null : _pickFile),
            _button('Replace asset', _busy ? null : _replace,
                primary: true),
            _button('Open in Circle Browser', () {
              final id = _circleId.text.trim();
              if (id.isEmpty) {
                _say('Enter a circle id first');
                return;
              }
              Navigator.of(context).push(
                CupertinoPageRoute(
                  builder: (_) => CircleBrowserPage(
                    controller: _ctrl,
                    circleId: id,
                    initialPath: _path.text.trim(),
                    sealedMode: _sealed,
                    passphrase: _passphrase.text,
                  ),
                ),
              );
            }),
          ],
        ),
        if (_pickedName != null) ...[
          const SizedBox(height: 10),
          Text('Binary payload ready: $_pickedName',
              style: GoogleFonts.outfit(
                  color: Colors.white70, fontSize: 13)),
        ],
        const SizedBox(height: 12),
        _field(_editor, 'Asset content (text)', maxLines: 12, mono: true),
        if (_log.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_log,
              style:
                  GoogleFonts.outfit(color: Colors.white70, fontSize: 13)),
        ],
      ],
    );
  }
}
