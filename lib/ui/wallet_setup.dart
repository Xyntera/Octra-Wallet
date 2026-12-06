import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../wallet.dart';
import 'home.dart';
import 'success_animation.dart';
import 'brand.dart';
import 'pin_screen.dart';

class WalletSetupPage extends StatefulWidget {
  const WalletSetupPage({super.key});

  @override
  State<WalletSetupPage> createState() => _WalletSetupPageState();
}

class _WalletSetupPageState extends State<WalletSetupPage> {
  final TextEditingController _importController = TextEditingController();
  bool _isImporting = false;
  bool _isLoading = false;
  Map<String, String>? _generatedData;
  String? _copiedLabel;
  Timer? _clipboardTimer;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _clipboardTimer?.cancel();
    _copiedTimer?.cancel();
    _importController.dispose();
    super.dispose();
  }

  /// Copies a secret, confirms with haptics + a transient "Copied" label,
  /// and wipes the clipboard after 45 seconds so the seed or key does not
  /// linger for other apps to read.
  void _copySecret(String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    HapticFeedback.mediumImpact();
    setState(() => _copiedLabel = label);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedLabel = null);
    });
    _clipboardTimer?.cancel();
    _clipboardTimer = Timer(const Duration(seconds: 45), () {
      Clipboard.setData(const ClipboardData(text: ''));
    });
  }

  /// Asks for a PIN if needed, plays the success animation, then enters the app.
  Future<void> _finishSetup(WalletController wallet) async {
    if (!wallet.hasPinSync) {
      if (!mounted) return;
      final pin = await Navigator.of(context).push<String>(
        CupertinoPageRoute(
          fullscreenDialog: true,
          builder: (_) => const PinScreen(isSettingPin: true),
        ),
      );
      if (pin == null || pin.length < 4) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }
      await wallet.setPin(pin);
    }

    if (!mounted) return;
    await Navigator.of(context).push(PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, __, ___) =>
            SuccessAnimation(onComplete: () => Navigator.pop(context))));

    if (!mounted) return;
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      Navigator.of(context).pushReplacement(
          CupertinoPageRoute(builder: (_) => const HomeTabScaffold()));
    }
  }

  Future<void> _handleImport() async {
    setState(() => _isLoading = true);
    final wallet = context.read<WalletController>();
    try {
      final data = await wallet.processInput(_importController.text);

      if (data != null) {
        await wallet.addWallet(
            data['address']!, data['privateKeyBase64']!, data['mnemonic']);
        // Importing means the user already holds the secret — no
        // backup reminder for this wallet.
        final added = wallet.currentWallet;
        if (added != null) await wallet.markBackupConfirmed(added.address);
        await _finishSetup(wallet);
        return;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      showCupertinoDialog(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
                title: const Text("Import Failed"),
                content: Text("Could not import wallet. $e"),
                actions: [
                  CupertinoDialogAction(
                      child: const Text("OK"),
                      onPressed: () => Navigator.pop(ctx))
                ],
              ));
      return;
    }
    if (!mounted) return;
    setState(() => _isLoading = false);
    showCupertinoDialog(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
              title: const Text("Invalid Input"),
              content:
                  const Text("Could not import wallet. Check your seed or key."),
              actions: [
                CupertinoDialogAction(
                    child: const Text("OK"),
                    onPressed: () => Navigator.pop(ctx))
              ],
            ));
  }

  Future<void> _handleCreate() async {
    setState(() => _isLoading = true);
    final wallet = context.read<WalletController>();
    await Future.delayed(600.ms);
    final data = await wallet.generateNewWalletData();
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _generatedData = data;
    });
  }

  Future<void> _handleBackupConfirmed() async {
    final mnemonic = _generatedData!['mnemonic']!;
    final privKey = _generatedData!['privateKeyBase64']!;
    final address = _generatedData!['address']!;
    setState(() => _isLoading = true);
    final wallet = context.read<WalletController>();
    try {
      await Future.delayed(500.ms);
      await wallet.addWallet(address, privKey, mnemonic);
      // The backup screen's "I have saved it" is the confirmation.
      final added = wallet.currentWallet;
      if (added != null) await wallet.markBackupConfirmed(added.address);
      await _finishSetup(wallet);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      showCupertinoDialog(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
                title: const Text("Could Not Save Wallet"),
                content: Text("Your wallet was not saved. $e"),
                actions: [
                  CupertinoDialogAction(
                      child: const Text("OK"),
                      onPressed: () => Navigator.pop(ctx))
                ],
              ));
    }
  }

  @override
  Widget build(BuildContext context) {
    // If we have generated data, show the backup screen
    if (_generatedData != null) {
      return _buildBackupScreen(context);
    }

    return CupertinoPageScaffold(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Brand.card, Brand.bg],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(),
                const Icon(
                  CupertinoIcons.circle_grid_hex,
                  size: 80,
                  color: CupertinoColors.systemBlue,
                )
                    .animate()
                    .scale(duration: 600.ms, curve: Curves.easeOutBack)
                    .shimmer(delay: 1000.ms, duration: 1500.ms),
                const SizedBox(height: 24),
                Text(
                  'Octra Wallet',
                  style: GoogleFonts.outfit(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: CupertinoColors.white,
                  ),
                )
                    .animate()
                    .fadeIn()
                    .moveY(begin: 10, end: 0)
                    .shimmer(delay: 1200.ms, color: const Color(0x3DFFFFFF)),
                const SizedBox(height: 8),
                Text(
                  'Secure, Private, Fast.',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    color: CupertinoColors.systemGrey,
                  ),
                ).animate().fadeIn(delay: 200.ms).slideY(begin: 0.2, end: 0),
                const Spacer(),
                if (_isImporting) ...[
                  CupertinoTextField(
                    controller: _importController,
                    placeholder: 'Seed Phrase or Private Key',
                    maxLines: 3,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: CupertinoColors.systemGrey6.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    style: const TextStyle(color: CupertinoColors.white),
                  ).animate().fadeIn(),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoButton(
                          child: const Text('Cancel'),
                          onPressed: () => setState(() => _isImporting = false),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: CupertinoButton.filled(
                          onPressed: _isLoading ? null : _handleImport,
                          child: _isLoading
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white)
                              : const Text('Import'),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoButton.filled(
                      onPressed: _isLoading ? null : _handleCreate,
                      child: _isLoading
                          ? const CupertinoActivityIndicator(
                              color: CupertinoColors.white)
                          : const Text('Create New Wallet'),
                    ),
                  ).animate().fadeIn(delay: 400.ms).moveY(begin: 20, end: 0),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoButton(
                      child: const Text('I have a wallet'),
                      onPressed: () => setState(() => _isImporting = true),
                    ),
                  ).animate().fadeIn(delay: 500.ms).moveY(begin: 20, end: 0),
                ],
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 16.0),
                  child: Text(
                    "octrawallet.com • By Glaqz",
                    style: GoogleFonts.outfit(
                        color: CupertinoColors.systemGrey2,
                        fontSize: 12,
                        letterSpacing: 1.2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBackupScreen(BuildContext context) {
    final mnemonic = _generatedData!['mnemonic']!;
    final privKey = _generatedData!['privateKeyBase64']!;

    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: Brand.glass,
        middle: Text('Backup Wallet',
            style: GoogleFonts.outfit(color: CupertinoColors.white)),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildWarningBox(),
              const SizedBox(height: 24),
              Text("Secret Phrase",
                  style: GoogleFonts.outfit(
                      color: CupertinoColors.systemGrey, fontSize: 14)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Brand.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: CupertinoColors.systemGrey.withValues(alpha: 0.2)),
                ),
                child: Text(mnemonic,
                    style: GoogleFonts.sourceCodePro(
                        color: CupertinoColors.white,
                        fontSize: 16,
                        height: 1.5)),
              ),
              const SizedBox(height: 8),
              CupertinoButton(
                padding: EdgeInsets.zero,
                child: Row(children: [
                  Icon(_copiedLabel == 'phrase'
                      ? CupertinoIcons.check_mark
                      : CupertinoIcons.doc_on_doc),
                  const SizedBox(width: 8),
                  Text(_copiedLabel == 'phrase'
                      ? "Copied — clipboard clears in 45s"
                      : "Copy Phrase")
                ]),
                onPressed: () => _copySecret(mnemonic, 'phrase'),
              ),
              const SizedBox(height: 24),
              Text("Private Key",
                  style: GoogleFonts.outfit(
                      color: CupertinoColors.systemGrey, fontSize: 14)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Brand.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: CupertinoColors.systemGrey.withValues(alpha: 0.2)),
                ),
                child: Text(privKey,
                    style: GoogleFonts.sourceCodePro(
                        color: CupertinoColors.white, fontSize: 12),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(height: 8),
              CupertinoButton(
                padding: EdgeInsets.zero,
                child: Row(children: [
                  Icon(_copiedLabel == 'key'
                      ? CupertinoIcons.check_mark
                      : CupertinoIcons.doc_on_doc),
                  const SizedBox(width: 8),
                  Text(_copiedLabel == 'key'
                      ? "Copied — clipboard clears in 45s"
                      : "Copy Private Key")
                ]),
                onPressed: () => _copySecret(privKey, 'key'),
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton.filled(
                  onPressed: _isLoading ? null : _handleBackupConfirmed,
                  child: _isLoading
                      ? const CupertinoActivityIndicator(
                          color: CupertinoColors.white)
                      : const Text("I have saved it"),
                ),
              ),
              Center(
                child: CupertinoButton(
                  child: const Text("Back"),
                  onPressed: () => setState(() => _generatedData = null),
                ),
              )
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWarningBox() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CupertinoColors.destructiveRed.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: CupertinoColors.destructiveRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(CupertinoIcons.exclamationmark_triangle_fill,
              color: CupertinoColors.destructiveRed),
          const SizedBox(width: 16),
          Expanded(
              child: Text(
                  "Your secret phrase is the only way to recover your funds. Write it down and keep it safe.",
                  style: GoogleFonts.outfit(
                      color: CupertinoColors.destructiveRed)))
        ],
      ),
    );
  }
}
