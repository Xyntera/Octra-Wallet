import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart'; // For Colors
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';

import 'wallet.dart';
import 'ui/wallet_setup.dart';
import 'ui/home.dart';
import 'ui/pin_screen.dart';
import 'ui/brand.dart';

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
      child: const OctraWalletApp(),
    ),
  );
}

class OctraWalletApp extends StatefulWidget {
  const OctraWalletApp({super.key});

  @override
  State<OctraWalletApp> createState() => _OctraWalletAppState();
}

class _OctraWalletAppState extends State<OctraWalletApp>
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

  /// Locks the vault and presents the lock screen over whatever is on
  /// screen. The PinScreen cannot be dismissed without unlocking, and a
  /// successful unlock reloads the wallets before returning.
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
      title: 'Octra Wallet',
      theme: CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: Brand.accent,
        scaffoldBackgroundColor: Brand.bg,
        barBackgroundColor: Brand.glass,
        textTheme: CupertinoTextThemeData(
          textStyle: GoogleFonts.outfit(),
        ),
      ),
      home: const StartupCheck(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class StartupCheck extends StatefulWidget {
  const StartupCheck({super.key});

  @override
  State<StartupCheck> createState() => _StartupCheckState();
}

class _StartupCheckState extends State<StartupCheck> {
  bool _needsRetry = false;
  Completer<void>? _retryCompleter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkSecurity());
  }

  /// Parks the splash on a "Try again" button instead of a dead spinner
  /// whenever a security step returns without completing. A stored, locked
  /// vault must never fall through to wallet setup.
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
      // First run with an existing vault but no PIN yet: a PIN is mandatory,
      // so keep asking until one is set.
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

      // Locked vault: stay on the lock screen until the PIN (or an enabled
      // fingerprint) unlocks it. Never continue to setup from here.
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
          CupertinoPageRoute(builder: (_) => const HomeTabScaffold()));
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
                    colors: [Color(0xFF03057C), Colors.black],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter)),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.circle_grid_hex,
                      size: 80, color: Color(0xFF0A84FF)),
                  const SizedBox(height: 32),
                  if (_needsRetry) ...[
                    Text(
                      'Octra Wallet is locked',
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
