import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/ui/brand.dart';
import 'package:ouqro_wallet/ui/pin_screen.dart';
import 'package:ouqro_wallet/ui/wallet_setup.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'studio_shell.dart';

final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final walletController = WalletController();
  await walletController.init();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => walletController),
      ],
      child: const OctraStudioApp(),
    ),
  );
}

class OctraStudioApp extends StatefulWidget {
  const OctraStudioApp({super.key});

  @override
  State<OctraStudioApp> createState() => _OctraStudioAppState();
}

class _OctraStudioAppState extends State<OctraStudioApp>
    with WidgetsBindingObserver {
  DateTime? _backgroundedAt;
  bool _relockShowing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wallet = context.read<WalletController>();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (wallet.vaultUnlockedSync &&
          wallet.hasPinSync &&
          wallet.autoLockSecondsSync >= 0) {
        _backgroundedAt ??= DateTime.now();
      }
    } else if (state == AppLifecycleState.resumed) {
      final backgroundedAt = _backgroundedAt;
      _backgroundedAt = null;
      final timeout = wallet.autoLockSecondsSync;
      if (backgroundedAt != null &&
          timeout >= 0 &&
          DateTime.now().difference(backgroundedAt) >=
              Duration(seconds: timeout) &&
          wallet.vaultUnlockedSync &&
          wallet.hasPinSync &&
          !_relockShowing) {
        _relock(wallet);
      }
    }
  }

  Future<void> _relock(WalletController wallet) async {
    _relockShowing = true;
    await wallet.lockVault();
    final navigator = _navigatorKey.currentState;
    if (navigator == null) {
      _relockShowing = false;
      return;
    }
    final success = await navigator.push<bool>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => const PinScreen(isChecking: true, allowRecovery: true),
      ),
    );
    if (success == true && !wallet.hasWallet) {
      await wallet.loadWallets();
    }
    _relockShowing = false;
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoApp(
      navigatorKey: _navigatorKey,
      title: 'OctraStudio',
      // The IDE half of the app is built with Material widgets
      // (TextField, DropdownButton, Switch, SnackBar…). Without
      // MaterialLocalizations those widgets throw while building
      // and render as grey boxes in release builds — this delegate
      // set is what keeps the editor and every form field alive.
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      theme: CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: Brand.accent,
        scaffoldBackgroundColor: Brand.bg,
        barBackgroundColor: Brand.glass,
        textTheme: CupertinoTextThemeData(
          textStyle: GoogleFonts.outfit(),
        ),
      ),
      home: const StudioStartupCheck(),
      debugShowCheckedModeBanner: false,
    );
  }
}

/// Same vault gate as the wallet app: a stored vault must be
/// unlocked (never fall through to setup), then the studio shell
/// replaces the splash. First run goes through wallet setup, and
/// the studio works with the wallet created there.
class StudioStartupCheck extends StatefulWidget {
  const StudioStartupCheck({super.key});

  @override
  State<StudioStartupCheck> createState() => _StudioStartupCheckState();
}

class _StudioStartupCheckState extends State<StudioStartupCheck> {
  bool _needsRetry = false;
  Completer<void>? _retryCompleter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkSecurity());
  }

  Future<void> _waitForRetry() async {
    if (!mounted) return;
    setState(() => _needsRetry = true);
    _retryCompleter = Completer<void>();
    await _retryCompleter!.future;
    if (mounted) setState(() => _needsRetry = false);
  }

  void _onRetry() {
    if (_retryCompleter != null && !_retryCompleter!.isCompleted) {
      _retryCompleter!.complete();
    }
  }

  Future<void> _checkSecurity() async {
    final wallet = context.read<WalletController>();
    final navigator = Navigator.of(context);

    final hasStoredWallet = wallet.hasStoredVaultSync || wallet.hasWallet;

    if (hasStoredWallet) {
      while (mounted && !wallet.hasPinSync) {
        final String? pin = await navigator.push<String>(
          CupertinoPageRoute(
            fullscreenDialog: true,
            builder: (_) => const PinScreen(isSettingPin: true),
          ),
        );
        if (pin != null && pin.length >= 4) {
          await wallet.setPin(pin);
          break;
        }
        await _waitForRetry();
      }

      while (mounted && !wallet.vaultUnlockedSync) {
        final bool? success = await navigator.push<bool>(
          CupertinoPageRoute(
              fullscreenDialog: true,
              builder: (_) =>
                  const PinScreen(isChecking: true, allowRecovery: true)),
        );
        if (success == true) break;
        await _waitForRetry();
      }

      if (!mounted) return;
      if (!wallet.hasWallet) {
        await wallet.loadWallets();
      }
    }

    if (!mounted) return;
    if (wallet.hasWallet) {
      navigator.pushReplacement(
          CupertinoPageRoute(builder: (_) => const StudioShell()));
    } else {
      navigator.pushReplacement(
          CupertinoPageRoute(builder: (_) => const WalletSetupPage()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
        backgroundColor: Colors.black,
        child: Container(
            decoration: const BoxDecoration(
                gradient: LinearGradient(
                    colors: [Color(0xFF1B1B3A), Colors.black],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter)),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.hammer_fill,
                      size: 80, color: Color(0xFF0A84FF)),
                  const SizedBox(height: 14),
                  Text(
                    'OCTRA STUDIO',
                    style: GoogleFonts.outfit(
                      color: CupertinoColors.systemBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3,
                    ),
                  ),
                  const SizedBox(height: 28),
                  if (_needsRetry) ...[
                    Text(
                      'OctraStudio is locked',
                      style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    CupertinoButton.filled(
                      onPressed: _onRetry,
                      child: const Text('Unlock'),
                    ),
                  ] else
                    const CupertinoActivityIndicator(
                        color: Colors.white, radius: 14)
                ],
              ),
            )));
  }
}
