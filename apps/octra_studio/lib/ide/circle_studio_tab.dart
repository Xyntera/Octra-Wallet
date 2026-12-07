import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/ui/circle_browser.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'ide_theme.dart';

/// One file in the publish list: either an in-app text file
/// (path + content fields) or a file picked from disk (raw
/// bytes, published as-is — the core chunks it over 2 MiB for
/// public circles).
class _StudioEntry {
  _StudioEntry.text(String path, String content)
      : path = TextEditingController(text: path),
        content = TextEditingController(text: content),
        bytes = null,
        pickedName = null;

  _StudioEntry.picked(String name, this.bytes)
      : path = TextEditingController(text: '/$name'),
        content = TextEditingController(),
        pickedName = name;

  final TextEditingController path;
  final TextEditingController content;

  /// Raw payload for picked files; null for text entries.
  final Uint8List? bytes;
  final String? pickedName;

  bool get isPicked => bytes != null;

  int get size =>
      bytes?.length ?? utf8.encode(content.text).length;

  Uint8List payload() =>
      bytes ?? Uint8List.fromList(utf8.encode(content.text));

  void dispose() {
    path.dispose();
    content.dispose();
  }
}

/// Circle Studio, OctraStudio-native: create and publish a
/// circle from the workbench. Same feature set as the wallet's
/// CircleStudioPage, rebuilt in the IDE design language, plus
/// picking files from disk. Deploying is a signed
/// `deploy_circle` transaction (0.2 OCT); each file is then
/// uploaded with a signed asset-put transaction — chunked
/// automatically over 2 MiB for public circles, or encrypted
/// on-device into an OCRS1 envelope for sealed ones. The circle
/// id is derived locally before the deploy lands, exactly as
/// the official client derives it.
class CircleStudioTab extends StatefulWidget {
  const CircleStudioTab({super.key});

  @override
  State<CircleStudioTab> createState() => _CircleStudioTabState();
}

class _CircleStudioTabState extends State<CircleStudioTab> {
  bool _sealed = false;
  final TextEditingController _passphrase = TextEditingController();
  final List<_StudioEntry> _files = [
    _StudioEntry.text('/index.html', _starterHtml),
  ];
  bool _publishing = false;
  final List<String> _log = [];
  String? _error;
  String? _publishedCircleId;

  WalletController get _ctrl => context.read<WalletController>();

  @override
  void dispose() {
    _passphrase.dispose();
    for (final f in _files) {
      f.dispose();
    }
    super.dispose();
  }

  static String _oct(int ou) {
    final text = (ou / 1000000).toStringAsFixed(6);
    return text.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }

  String _contentTypeFor(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html') || p.endsWith('.htm')) {
      return 'text/html; charset=utf-8';
    }
    if (p.endsWith('.css')) return 'text/css';
    if (p.endsWith('.js') || p.endsWith('.mjs')) return 'text/javascript';
    if (p.endsWith('.json')) return 'application/json';
    if (p.endsWith('.svg')) return 'image/svg+xml';
    if (p.endsWith('.png')) return 'image/png';
    if (p.endsWith('.jpg') || p.endsWith('.jpeg')) return 'image/jpeg';
    if (p.endsWith('.gif')) return 'image/gif';
    if (p.endsWith('.webp')) return 'image/webp';
    if (p.endsWith('.ico')) return 'image/x-icon';
    if (p.endsWith('.wasm')) return 'application/wasm';
    if (p.endsWith('.pdf')) return 'application/pdf';
    if (p.endsWith('.txt') || p.endsWith('.md')) {
      return 'text/plain; charset=utf-8';
    }
    return 'text/plain; charset=utf-8';
  }

  int get _estimatedFeeOu {
    var total = WalletController.circleDeployFeeOu;
    for (final f in _files) {
      total += WalletController.circleAssetFeeOu(f.size);
    }
    return total;
  }

  void _addLog(String line) {
    if (!mounted) return;
    setState(() => _log.add(line));
  }

  Future<void> _pickFiles() async {
    final picked =
        await FilePicker.platform.pickFiles(allowMultiple: true, withData: true);
    if (picked == null || picked.files.isEmpty || !mounted) return;
    setState(() {
      for (final file in picked.files) {
        if (file.bytes == null) continue;
        _files.add(_StudioEntry.picked(file.name, file.bytes!));
      }
    });
  }

  Future<void> _publish() async {
    FocusScope.of(context).unfocus();
    final files = _files
        .where((f) => f.path.text.trim().isNotEmpty)
        .toList(growable: false);
    if (files.isEmpty) {
      setState(() => _error = 'Add at least one file.');
      return;
    }
    if (!files.any((f) => f.path.text.trim() == '/index.html')) {
      setState(() => _error =
          'Your circle needs an /index.html — that is the page the '
          'circle browser opens.');
      return;
    }
    if (_sealed && _passphrase.text.isEmpty) {
      setState(() => _error =
          'Sealed circles need a read passphrase — readers will '
          'enter it to open your files.');
      return;
    }
    // Dry-run checks against the circle caps before anything signs.
    for (final f in files) {
      final size = f.size;
      if (size > WalletController.circleAssetMaxBytes) {
        setState(() => _error =
            '${f.path.text.trim()} is $size bytes — over the '
            '32 MiB circle limit.');
        return;
      }
      if (_sealed && size > WalletController.circleAssetDirectMaxBytes) {
        setState(() => _error =
            '${f.path.text.trim()} is $size bytes — sealed uploads '
            'are capped at 2 MiB in this build.');
        return;
      }
    }
    final itemized = files.map((f) {
      final size = f.size;
      final fee = WalletController.circleAssetFeeOu(size);
      final chunked =
          !_sealed && size > WalletController.circleAssetDirectMaxBytes
              ? ', chunked'
              : '';
      return '${f.path.text.trim()} — $size B$chunked — ${_oct(fee)} OCT';
    }).join('\n');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.side,
        title: Text('Publish circle — dry run',
            style:
                Ide.uiSize(16, color: Colors.white, weight: FontWeight.w600)),
        content: Text(
          'Network: ${_ctrl.activeNetworkLabelSync}\n'
          'Owner: ${_ctrl.currentWallet?.address ?? ''}\n'
          'Profile: ${_sealed ? 'Sealed (encrypted files)' : 'Public'}\n\n'
          'Deploy — 0.2 OCT\n'
          '$itemized\n\n'
          'Estimated total fees: ${_oct(_estimatedFeeOu)} OCT\n\n'
          'Publishing submits real transactions signed by your '
          'wallet.',
          style: Ide.monoSize(12.5, color: Ide.muted),
        ),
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
    setState(() {
      _publishing = true;
      _error = null;
      _publishedCircleId = null;
      _log.clear();
    });
    try {
      _addLog('Deploying circle (0.2 OCT)…');
      final deployed = await _ctrl.deployCircle(sealed: _sealed);
      final deployError = _ctrl.rpc.rpcError(deployed.res);
      if (deployError != null) throw StateError(deployError);
      final circleId = deployed.circleId;
      if (circleId.isEmpty) throw StateError('Deploy failed.');
      _addLog('Circle id: $circleId');
      _addLog('Waiting for the node to register the circle…');
      var registered = false;
      for (var i = 0; i < 40 && !registered; i++) {
        try {
          await _ctrl.fetchCircleInfo(circleId);
          registered = true;
        } catch (_) {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
      if (!registered) {
        throw StateError('The deploy was submitted but the node has '
            'not registered the circle yet. Your circle id is '
            '$circleId — try uploading again in a minute.');
      }
      for (final f in files) {
        final path = f.path.text.trim();
        final bytes = f.payload();
        if (_sealed) {
          _addLog('Encrypting + uploading $path…');
          await _ctrl.putCircleAssetSealed(
            circleId: circleId,
            path: path,
            bytes: bytes,
            contentType: _contentTypeFor(path),
            passphrase: _passphrase.text,
          );
        } else {
          await _ctrl.putCircleAsset(
            circleId: circleId,
            path: path,
            bytes: bytes,
            contentType: _contentTypeFor(path),
            onStep: _addLog,
          );
        }
        _addLog('Uploaded $path');
      }
      _addLog('Published.');
      if (!mounted) return;
      setState(() => _publishedCircleId = circleId);
    } catch (e) {
      if (!mounted) return;
      setState(
          () => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  void _openPublished() {
    final circleId = _publishedCircleId;
    if (circleId == null) return;
    Navigator.of(context).push(
      CupertinoPageRoute(
        builder: (_) => CircleBrowserPage(
          controller: _ctrl,
          circleId: circleId,
          sealedMode: _sealed,
          passphrase: _sealed ? _passphrase.text : '',
        ),
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Circle Studio',
                style: Ide.uiSize(26,
                    color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Build a circle and publish it to '
              '${ctrl.activeNetworkLabelSync} from your wallet. '
              'It gets its own oct:// address, owned by '
              '${ctrl.currentWallet?.address ?? 'your active wallet'}.',
              style: Ide.uiSize(13.5, color: Ide.muted),
            ),
            const SizedBox(height: 24),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Public')),
                ButtonSegment(value: true, label: Text('Sealed')),
              ],
              selected: {_sealed},
              onSelectionChanged:
                  _publishing ? null : (s) => setState(() => _sealed = s.first),
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected)
                        ? Ide.accent
                        : const Color(0xFF23232F)),
                foregroundColor: WidgetStateProperty.all(Colors.white),
                textStyle: WidgetStateProperty.all(Ide.uiSize(13)),
              ),
            ),
            if (_sealed) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _passphrase,
                obscureText: true,
                style: Ide.uiSize(13.5),
                decoration: _field('Sealed read passphrase'),
              ),
              const SizedBox(height: 8),
              Text(
                'Files are encrypted on this device before upload. '
                'Anyone opening the circle needs this passphrase — '
                'share it only with your readers.',
                style: Ide.uiSize(12.5, color: Ide.faint),
              ),
            ],
            const SizedBox(height: 20),
            for (var i = 0; i < _files.length; i++) ...[
              _fileCard(i),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _publishing
                      ? null
                      : () => setState(() => _files.add(_StudioEntry.text(
                          '/file${_files.length}.html', ''))),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Add a file'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: _publishing ? null : _pickFiles,
                  icon: const Icon(Icons.folder_open_outlined, size: 15),
                  label: const Text('Pick files from disk…'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Estimated fees: ${_oct(_estimatedFeeOu)} OCT '
              '(deploy 0.2 + per-file upload fees). Public files can '
              'be up to 32 MB and are chunked automatically over '
              '2 MiB; sealed files up to 2 MiB.',
              style: Ide.uiSize(12.5, color: Ide.faint),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _publishing ? null : _publish,
              style: FilledButton.styleFrom(
                  backgroundColor: Ide.accent,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 22, vertical: 13)),
              child: _publishing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text('Publish circle',
                      style: Ide.uiSize(14,
                          color: Colors.white, weight: FontWeight.w600)),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, style: Ide.uiSize(13.5, color: Ide.red)),
            ],
            if (_log.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF14141B),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Ide.lineSoft),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in _log)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(line,
                            style: Ide.monoSize(12, color: Ide.muted)),
                      ),
                  ],
                ),
              ),
            ],
            if (_publishedCircleId != null) ...[
              const SizedBox(height: 20),
              _publishedCard(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _publishedCard() {
    final url = 'oct://$_publishedCircleId/index.html';
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: Ide.side,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Ide.green.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_outline,
                  size: 20, color: Ide.green),
              const SizedBox(width: 10),
              Text('Your circle is live',
                  style: Ide.uiSize(17,
                      color: Colors.white, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          SelectableText(url, style: Ide.monoSize(12.5)),
          const SizedBox(height: 14),
          Row(
            children: [
              FilledButton(
                onPressed: _openPublished,
                style: FilledButton.styleFrom(backgroundColor: Ide.accent),
                child: const Text('Open in circle browser'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: url));
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Address copied')));
                },
                icon: const Icon(Icons.copy, size: 14),
                label: const Text('Copy address'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fileCard(int index) {
    final file = _files[index];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Ide.side,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Ide.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: file.path,
                  style: Ide.monoSize(12.5),
                  decoration: _field('/index.html'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                file.isPicked
                    ? '${file.size} B · from disk'
                    : '${file.size} B · ${_oct(WalletController.circleAssetFeeOu(file.size))} OCT',
                style: Ide.uiSize(12, color: Ide.faint),
              ),
              if (_files.length > 1)
                IconButton(
                  tooltip: 'Remove file',
                  icon: const Icon(Icons.delete_outline,
                      size: 18, color: Ide.muted),
                  onPressed: _publishing
                      ? null
                      : () => setState(() {
                            _files[index].dispose();
                            _files.removeAt(index);
                          }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (file.isPicked)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFF14141B),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: Ide.lineSoft),
              ),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file_outlined,
                      size: 16, color: Ide.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${file.pickedName} — binary payload, published as-is'
                      '${file.size > WalletController.circleAssetDirectMaxBytes && !_sealed ? ' (chunked)' : ''}',
                      style: Ide.uiSize(12.5, color: Ide.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            )
          else
            TextField(
              controller: file.content,
              style: Ide.monoSize(12.5),
              decoration: _field('File contents'),
              maxLines: 12,
              minLines: 4,
              onChanged: (_) => setState(() {}),
            ),
        ],
      ),
    );
  }
}

const String _starterHtml = r'''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<title>My Circle</title>
<style>
  body { font-family: system-ui; background: #0b0e13; color: #e8ecf1;
         display: grid; place-items: center; height: 100vh; margin: 0; }
  main { text-align: center; padding: 24px; }
</style>
</head>
<body>
<main>
  <h1>Hello from my circle</h1>
  <p id="who">Loading...</p>
</main>
<script>
  var el = document.getElementById('who');
  if (window.OctraCircle) {
    OctraCircle.request('wallet.info', {})
      .then(function (w) { el.textContent = 'Opened by ' + (w.address || 'a wallet'); })
      .catch(function () { el.textContent = 'Opened in Octra Wallet'; });
  } else {
    el.textContent = 'Open me in Octra Wallet';
  }
</script>
</body>
</html>
''';
