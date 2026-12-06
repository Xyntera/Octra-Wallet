import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../wallet.dart';
import 'brand.dart';

/// Encrypted backup: export every wallet in the vault as a
/// passphrase-encrypted text blob, and restore from one. The blob
/// is a file the user can keep anywhere — it is useless without
/// the passphrase (PBKDF2-HMAC-SHA256 + AES-256-GCM, the vault's
/// own primitives).
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _exportPass = TextEditingController();
  final _importPass = TextEditingController();
  final _importBlob = TextEditingController();
  String? _exported;
  String _message = '';
  bool _busy = false;

  @override
  void dispose() {
    _exportPass.dispose();
    _importPass.dispose();
    _importBlob.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final pass = _exportPass.text;
    if (pass.length < 8) {
      setState(() => _message = 'Backup passphrase needs 8+ characters');
      return;
    }
    setState(() => _busy = true);
    try {
      final blob =
          await context.read<WalletController>().exportEncryptedBackup(pass);
      if (!mounted) return;
      setState(() {
        _exported = blob;
        _message = 'Backup created — copy it and keep it somewhere safe.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_importBlob.text.trim().isEmpty || _importPass.text.isEmpty) {
      setState(() => _message = 'Paste the backup and its passphrase');
      return;
    }
    setState(() => _busy = true);
    try {
      final added = await context
          .read<WalletController>()
          .importEncryptedBackup(_importBlob.text, _importPass.text);
      if (!mounted) return;
      setState(() => _message = added == 0
          ? 'Nothing new — those wallets are already here.'
          : 'Restored $added wallet${added == 1 ? '' : 's'}.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _message =
          'Could not open that backup — wrong passphrase or damaged text.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(TextEditingController controller, String placeholder,
      {bool obscure = false, int maxLines = 1}) {
    return CupertinoTextField(
      controller: controller,
      obscureText: obscure,
      maxLines: maxLines,
      placeholder: placeholder,
      placeholderStyle: GoogleFonts.outfit(color: Colors.white30),
      style: GoogleFonts.outfit(color: Colors.white, fontSize: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
    );
  }

  Widget _sectionTitle(String text) => Align(
        alignment: Alignment.centerLeft,
        child: Text(text,
            style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: const CupertinoNavigationBar(
        backgroundColor: Brand.bg,
        middle: Text('Encrypted Backup',
            style: TextStyle(color: Colors.white)),
        previousPageTitle: 'Menu',
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            Text(
              'Back up every wallet in this vault as one encrypted '
              'file (shown as text). Anyone with the file still '
              'needs your backup passphrase to open it.',
              style: GoogleFonts.outfit(color: Colors.white60, fontSize: 13.5),
            ),
            const SizedBox(height: 22),
            _sectionTitle('Export'),
            const SizedBox(height: 10),
            _field(_exportPass, 'Backup passphrase (8+ characters)',
                obscure: true),
            const SizedBox(height: 12),
            CupertinoButton(
              color: CupertinoColors.systemBlue,
              borderRadius: BorderRadius.circular(12),
              onPressed: _busy ? null : _export,
              child: const Text('Create backup'),
            ),
            if (_exported != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(_exported!,
                    style: GoogleFonts.robotoMono(
                        color: Colors.white70, fontSize: 10.5)),
              ),
              CupertinoButton(
                padding: const EdgeInsets.only(top: 6),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: _exported!)),
                child: const Text('Copy backup'),
              ),
            ],
            const SizedBox(height: 26),
            _sectionTitle('Restore'),
            const SizedBox(height: 10),
            _field(_importBlob, 'Paste a backup here', maxLines: 5),
            const SizedBox(height: 10),
            _field(_importPass, 'Its passphrase', obscure: true),
            const SizedBox(height: 12),
            CupertinoButton(
              color: CupertinoColors.systemBlue,
              borderRadius: BorderRadius.circular(12),
              onPressed: _busy ? null : _import,
              child: const Text('Restore wallets'),
            ),
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(_message,
                  style: GoogleFonts.outfit(
                      color: Colors.white70, fontSize: 13.5)),
            ],
          ],
        ),
      ),
    );
  }
}
