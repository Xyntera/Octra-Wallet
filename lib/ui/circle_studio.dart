import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors, SelectableText;
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../wallet.dart';
import 'brand.dart';
import 'circle_browser.dart';

class _StudioFile {
  _StudioFile(String path, String content)
      : path = TextEditingController(text: path),
        content = TextEditingController(text: content);

  final TextEditingController path;
  final TextEditingController content;
}

/// Circle Studio (v1.4.2): create and publish a circle from the
/// wallet. Deploying is a signed `deploy_circle` transaction
/// (0.2 OCT); each file is then uploaded with a signed asset-put
/// transaction — chunked automatically over 2 MiB for public
/// circles, or encrypted on-device into an OCRS1 envelope for
/// sealed ones. The circle id is derived locally before the
/// deploy lands, exactly as the official client derives it.
class CircleStudioPage extends StatefulWidget {
  const CircleStudioPage({super.key, required this.controller});

  final WalletController controller;

  @override
  State<CircleStudioPage> createState() => _CircleStudioPageState();
}

class _CircleStudioPageState extends State<CircleStudioPage> {
  bool _sealed = false;
  final TextEditingController _passphrase = TextEditingController();
  final List<_StudioFile> _files = [_StudioFile('/index.html', _starterHtml)];
  bool _publishing = false;
  final List<String> _log = [];
  String? _error;
  String? _publishedCircleId;

  WalletController get _ctrl => widget.controller;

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
    if (p.endsWith('.txt') || p.endsWith('.md')) {
      return 'text/plain; charset=utf-8';
    }
    return 'text/plain; charset=utf-8';
  }

  int get _estimatedFeeOu {
    var total = WalletController.circleDeployFeeOu;
    for (final f in _files) {
      total += WalletController.circleAssetFeeOu(
          utf8.encode(f.content.text).length);
    }
    return total;
  }

  void _addLog(String line) {
    if (!mounted) return;
    setState(() => _log.add(line));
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
      final size = utf8.encode(f.content.text).length;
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
      final size = utf8.encode(f.content.text).length;
      final fee = WalletController.circleAssetFeeOu(size);
      final chunked = size > WalletController.circleAssetDirectMaxBytes
          ? ', chunked'
          : '';
      return '${f.path.text.trim()} — $size B$chunked — ${_oct(fee)} OCT';
    }).join('\n');
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Publish circle — dry run'),
        content: Text(
          'Network: ${_ctrl.activeNetworkLabelSync}\n'
          'Owner: ${_ctrl.currentWallet?.address ?? ''}\n'
          'Profile: ${_sealed ? 'Sealed (encrypted files)' : 'Public'}\n\n'
          'Deploy — 0.2 OCT\n'
          '$itemized\n\n'
          'Estimated total fees: ${_oct(_estimatedFeeOu)} OCT\n\n'
          'Publishing submits real transactions signed by your '
          'wallet.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, true),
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
        final bytes = utf8.encode(f.content.text);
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
      setState(() => _error =
          e.toString().replaceFirst('Bad state: ', ''));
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

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: CupertinoNavigationBar(
        middle: Text('Circle Studio', style: Brand.headline()),
        backgroundColor: Brand.glass,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          children: [
            Text('CREATE · PUBLISH', style: Brand.eyebrow()),
            const SizedBox(height: 10),
            Text(
              'Build a circle and publish it to '
              '${_ctrl.activeNetworkLabelSync} from your wallet. '
              'It gets its own oct:// address, owned by '
              '${_ctrl.currentWallet?.address ?? 'your active wallet'}.',
              style: Brand.body(color: Brand.textSecondary),
            ),
            const SizedBox(height: 20),
            CupertinoSlidingSegmentedControl<bool>(
              groupValue: _sealed,
              onValueChanged: (v) =>
                  setState(() => _sealed = v ?? false),
              children: const {
                false: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Text('Public'),
                ),
                true: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Text('Sealed'),
                ),
              },
            ),
            if (_sealed) ...[
              const SizedBox(height: 14),
              CupertinoTextField(
                controller: _passphrase,
                placeholder: 'Sealed read passphrase',
                placeholderStyle:
                    GoogleFonts.outfit(color: Brand.textTertiary),
                style: GoogleFonts.outfit(color: Colors.white, fontSize: 14),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                decoration: Brand.input(),
                obscureText: true,
              ),
              const SizedBox(height: 8),
              Text(
                'Files are encrypted on this device before upload. '
                'Anyone opening the circle needs this passphrase — '
                'share it only with your readers.',
                style: Brand.caption(),
              ),
            ],
            const SizedBox(height: 20),
            for (var i = 0; i < _files.length; i++) ...[
              _fileCard(i),
              const SizedBox(height: 12),
            ],
            CupertinoButton(
              onPressed: _publishing
                  ? null
                  : () => setState(
                      () => _files.add(_StudioFile('/file${_files.length}.html', ''))),
              child: const Text('Add a file'),
            ),
            const SizedBox(height: 8),
            Text(
              'Estimated fees: ${_oct(_estimatedFeeOu)} OCT '
              '(deploy 0.2 + per-file upload fees). Text files only '
              'in this build; public files can be up to 32 MB.',
              style: Brand.caption(),
            ),
            const SizedBox(height: 16),
            CupertinoButton.filled(
              onPressed: _publishing ? null : _publish,
              child: _publishing
                  ? const CupertinoActivityIndicator(color: Colors.white)
                  : const Text('Publish circle'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, style: Brand.body(color: Brand.red)),
            ],
            if (_log.isNotEmpty) ...[
              const SizedBox(height: 16),
              for (final line in _log)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(line, style: Brand.caption()),
                ),
            ],
            if (_publishedCircleId != null) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: Brand.glassCard(radius: Brand.radiusPanel),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Your circle is live', style: Brand.headline()),
                    const SizedBox(height: 8),
                    SelectableText(
                      'oct://$_publishedCircleId/index.html',
                      style: GoogleFonts.outfit(
                          color: Colors.white, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    CupertinoButton.filled(
                      onPressed: _openPublished,
                      child: const Text('Open in circle browser'),
                    ),
                    CupertinoButton(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(
                            text: 'oct://$_publishedCircleId/index.html'));
                        HapticFeedback.selectionClick();
                      },
                      child: const Text('Copy address'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fileCard(int index) {
    final file = _files[index];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Brand.glassCard(radius: Brand.radiusPanel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: CupertinoTextField(
                  controller: file.path,
                  placeholder: '/index.html',
                  placeholderStyle:
                      GoogleFonts.outfit(color: Brand.textTertiary),
                  style:
                      GoogleFonts.outfit(color: Colors.white, fontSize: 14),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 11),
                  decoration: Brand.input(),
                ),
              ),
              if (_files.length > 1)
                CupertinoButton(
                  padding: const EdgeInsets.only(left: 8),
                  onPressed: _publishing
                      ? null
                      : () => setState(() => _files.removeAt(index)),
                  child: const Icon(CupertinoIcons.trash, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoTextField(
            controller: file.content,
            placeholder: 'File contents',
            placeholderStyle: GoogleFonts.outfit(color: Brand.textTertiary),
            style: GoogleFonts.outfit(
                color: Colors.white, fontSize: 13, height: 1.35),
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: Brand.input(),
            maxLines: 12,
            minLines: 4,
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
