import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';

import '../wallet.dart';
import 'wallet_setup.dart';
import 'brand.dart';

class PinScreen extends StatefulWidget {
  final bool isSettingPin;
  final bool isChecking;

  /// Shows the "Forgot PIN? Restore with seed phrase" recovery action.
  /// Only for true lock-screen contexts (startup, auto-lock, Lock Now) —
  /// never for sensitive-action confirmations inside the app.
  final bool allowRecovery;

  const PinScreen({
    super.key,
    this.isSettingPin = false,
    this.isChecking = false,
    this.allowRecovery = false,
  });

  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  static const int _pinLength = 4;

  String _enteredPin = '';
  String _firstPin = '';
  String? _errorText;
  bool _awaitingConfirmation = false;
  bool _isBusy = false;
  UniqueKey _shakeKey = UniqueKey();

  // Biometric unlock + brute-force lockout state (checking mode only).
  final LocalAuthentication _auth = LocalAuthentication();
  bool _bioUsable = false;
  bool _bioPromptShown = false;
  int _lockoutSeconds = 0;
  Timer? _lockoutTimer;

  // Passcode (passphrase) mode: new passcodes follow the upstream
  // rules and are typed, not tapped. Legacy 4-digit PINs keep the
  // keypad; the user can switch modes on the lock screen.
  bool _usePassphrase = false;
  final TextEditingController _passController = TextEditingController();
  final TextEditingController _passConfirmController =
      TextEditingController();
  bool _passObscure = true;

  @override
  void initState() {
    super.initState();
    if (widget.isSettingPin) {
      _usePassphrase = true;
    }
    if (widget.isChecking) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _initUnlockExtras());
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final kind =
            await context.read<WalletController>().pinKind();
        if (mounted && kind == 'passphrase') {
          setState(() => _usePassphrase = true);
        }
      });
    }
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _passController.dispose();
    _passConfirmController.dispose();
    super.dispose();
  }

  Future<void> _initUnlockExtras() async {
    final wallet = context.read<WalletController>();
    await _refreshLockout(wallet);
    if (!mounted) return;
    if (!wallet.biometricEnabledSync) return;
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      if (!mounted) return;
      setState(() => _bioUsable = supported && canCheck);
      if (_bioUsable && !_bioPromptShown) {
        _bioPromptShown = true;
        // Small delay so the screen's entrance animation lands first.
        await Future.delayed(450.ms);
        if (mounted) _tryBiometric();
      }
    } catch (_) {
      // Biometrics unavailable — PIN remains the only path, as before.
    }
  }

  Future<void> _refreshLockout(WalletController wallet) async {
    final remaining = await wallet.pinLockoutSecondsRemaining();
    if (!mounted) return;
    _lockoutTimer?.cancel();
    setState(() => _lockoutSeconds = remaining);
    if (remaining > 0) {
      _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _lockoutSeconds -= 1;
          if (_lockoutSeconds <= 0) {
            _lockoutSeconds = 0;
            _lockoutTimer?.cancel();
          }
        });
      });
    }
  }

  String get _lockoutLabel {
    final m = _lockoutSeconds ~/ 60;
    final s = _lockoutSeconds % 60;
    return m > 0
        ? 'Too many attempts — try again in $m:${s.toString().padLeft(2, '0')}'
        : 'Too many attempts — try again in ${s}s';
  }

  Future<void> _tryBiometric() async {
    if (_isBusy || _lockoutSeconds > 0) return;
    final wallet = context.read<WalletController>();
    bool authenticated = false;
    try {
      authenticated = await _auth.authenticate(
        localizedReason: 'Unlock Octra Wallet',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      authenticated = false;
    }
    if (!mounted) return;
    if (!authenticated) return;
    setState(() => _isBusy = true);
    bool ok = false;
    try {
      ok = await wallet.unlockWithBiometricKey();
    } catch (_) {
      ok = false;
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
    if (!mounted) return;
    if (ok) {
      HapticFeedback.mediumImpact();
      Navigator.pop(context, true);
    } else {
      setState(() => _bioUsable = false);
      _setError('Fingerprint key no longer valid — enter your PIN');
    }
  }

  /// One-time opt-in shown right after a successful PIN unlock when the
  /// device supports biometrics but they are not enabled yet.
  Future<void> _maybeOfferBiometric(WalletController wallet) async {
    if (wallet.biometricEnabledSync) return;
    if (await wallet.biometricOffered) return;
    bool usable = false;
    try {
      usable =
          await _auth.isDeviceSupported() && await _auth.canCheckBiometrics;
    } catch (_) {
      usable = false;
    }
    if (!usable || !mounted) return;
    await wallet.markBiometricOffered();
    if (!mounted) return;
    final enable = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Enable fingerprint unlock?'),
        content: const Text(
            'Unlock Octra Wallet with your fingerprint or face next time. '
            'Your PIN always works as a fallback.'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Not now'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Enable'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (enable != true || !mounted) return;
    bool authenticated = false;
    try {
      authenticated = await _auth.authenticate(
        localizedReason: 'Confirm biometrics to enable quick unlock',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      authenticated = false;
    }
    if (authenticated && mounted) {
      await wallet.setBiometricEnabled(true);
    }
  }

  /// Recovery path for a forgotten PIN: after a destructive-action
  /// confirmation, wipe all local wallet data and restart at wallet setup,
  /// where the seed phrase restores the funds. On-chain funds are never
  /// affected — only this device's copy is erased.
  Future<void> _startRecovery() async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Restore with seed phrase?'),
        content: const Text(
            'This erases the wallet from this device. You can restore it '
            'only with your seed phrase or private key — without them, '
            'access to the funds is lost.'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Erase & Restore'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final wallet = context.read<WalletController>();
    await wallet.wipeAllData();
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      CupertinoPageRoute(builder: (_) => const WalletSetupPage()),
      (_) => false,
    );
  }

  String _shortAddress(String address) => address.length <= 14
      ? address
      : '${address.substring(0, 7)}…${address.substring(address.length - 5)}';

  String get _titleText {
    if (_usePassphrase) {
      return widget.isSettingPin ? 'Set a passcode' : 'Enter passcode';
    }
    if (widget.isSettingPin) {
      return _awaitingConfirmation ? 'Confirm PIN' : 'Set PIN';
    }
    return 'Enter PIN';
  }

  String get _subtitleText {
    if (_usePassphrase) {
      return widget.isSettingPin
          ? 'Create a passcode to unlock the vault and approve sensitive actions.'
          : 'Enter your passcode to unlock the wallet.';
    }
    if (widget.isSettingPin) {
      return _awaitingConfirmation
          ? 'Re-enter the same 4 digits to confirm.'
          : 'Create a 4-digit PIN to unlock the vault and approve sensitive actions.';
    }
    return 'Enter your PIN to unlock the wallet.';
  }

  void _setError(String message) {
    HapticFeedback.heavyImpact();
    setState(() {
      _errorText = message;
      _enteredPin = '';
      _firstPin = '';
      _awaitingConfirmation = false;
      _passController.clear();
      _passConfirmController.clear();
      _shakeKey = UniqueKey();
    });
  }

  void _onKeyPress(String value) {
    if (_isBusy || _lockoutSeconds > 0 || _enteredPin.length >= _pinLength) {
      return;
    }
    HapticFeedback.lightImpact();
    setState(() {
      _enteredPin += value;
      _errorText = null;
    });
    if (_enteredPin.length == _pinLength) {
      _submitPin();
    }
  }

  void _onDelete() {
    if (_isBusy || _lockoutSeconds > 0 || _enteredPin.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _errorText = null;
    });
  }

  Future<void> _submitPin() async {
    if (_isBusy) return;
    if (widget.isSettingPin) {
      if (!_awaitingConfirmation) {
        setState(() {
          _firstPin = _enteredPin;
          _awaitingConfirmation = true;
          _enteredPin = '';
          _errorText = null;
          _shakeKey = UniqueKey();
        });
        HapticFeedback.selectionClick();
        return;
      }

      if (_enteredPin.length != _pinLength) return;
      if (_firstPin.isEmpty) {
        _setError('Enter a valid PIN');
        return;
      }

      final confirmPin = _enteredPin;
      if (_firstPin == confirmPin) {
        HapticFeedback.mediumImpact();
        if (!mounted) return;
        Navigator.pop(context, confirmPin);
      } else {
        _setError('PINs do not match');
      }
      return;
    }

    await _submitCheck(_enteredPin);
  }

  Future<void> _submitCheck(String value) async {
    if (_isBusy || value.isEmpty) return;
    final label = _usePassphrase ? 'passcode' : 'PIN';
    setState(() => _isBusy = true);
    try {
      final wallet = context.read<WalletController>();
      final ok = await wallet.checkPin(value);
      if (!mounted) return;
      if (ok) {
        HapticFeedback.mediumImpact();
        await _maybeOfferBiometric(wallet);
        if (!mounted) return;
        Navigator.pop(context, true);
        return;
      }
      final attempts = await wallet.pinFailedAttempts();
      if (!mounted) return;
      await _refreshLockout(wallet);
      if (!mounted) return;
      if (_lockoutSeconds > 0) {
        _setError('Wrong $label');
      } else if (attempts >= 3) {
        _setError(
            'Wrong $label — ${5 - attempts} attempt${5 - attempts == 1 ? '' : 's'} left before a short lockout');
      } else {
        _setError('Wrong $label');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  /// Setting-mode passphrase submit: validate against the upstream
  /// rules, require the confirmation to match, and return the
  /// passcode to the caller exactly like the keypad flow does.
  void _submitNewPasscode() {
    final value = _passController.text;
    final error = WalletController.passcodeError(value);
    if (error != null) {
      _setError(error);
      return;
    }
    if (_passConfirmController.text != value) {
      _setError('Passcodes do not match');
      return;
    }
    HapticFeedback.mediumImpact();
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: CupertinoPageScaffold(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Brand.accentDeep, Brand.bg],
              ),
            ),
            child: Stack(
              children: [
                // Soft brand-blue ambience at the top, matching Home.
                Positioned(
                  top: -140,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Container(
                      height: 320,
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          colors: [
                            Brand.accent.withValues(alpha: 0.20),
                            Brand.accent.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight - 48,
                        ),
                        child: Column(
                          children: [
                            _buildHeaderCard()
                                .animate()
                                .fadeIn(duration: 350.ms)
                                .moveY(
                                    begin: 14,
                                    end: 0,
                                    duration: 350.ms,
                                    curve: Curves.easeOutCubic),
                            const SizedBox(height: 16),
                            _buildPinCard()
                                .animate(delay: 120.ms)
                                .fadeIn(duration: 380.ms)
                                .moveY(
                                    begin: 18,
                                    end: 0,
                                    duration: 380.ms,
                                    curve: Curves.easeOutCubic),
                            const SizedBox(height: 20),
                            Text(
                              'Secured by PVAC • Octra Network',
                              style: GoogleFonts.outfit(
                                color: Colors.white24,
                                fontSize: 11,
                                letterSpacing: 1.4,
                              ),
                            ).animate(delay: 260.ms).fadeIn(duration: 400.ms),
                            if (widget.isChecking && widget.allowRecovery) ...[
                              const SizedBox(height: 6),
                              CupertinoButton(
                                padding: EdgeInsets.zero,
                                onPressed: _startRecovery,
                                child: Text(
                                  'Forgot PIN? Restore with seed phrase',
                                  style: GoogleFonts.outfit(
                                    color: CupertinoColors.systemGrey,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ).animate(delay: 320.ms).fadeIn(duration: 400.ms),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderCard() {
    final wallet = context.watch<WalletController>();
    final lastAddress = wallet.lastWalletAddressSync;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: Brand.glassCard(),
      child: Column(
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.06),
              border: Border.all(
                color: CupertinoColors.systemBlue.withValues(alpha: 0.32),
              ),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.systemBlue.withValues(alpha: 0.16),
                  blurRadius: 24,
                  spreadRadius: 3,
                ),
              ],
            ),
            child: const Icon(
              CupertinoIcons.circle_grid_hex,
              size: 42,
              color: CupertinoColors.systemBlue,
            )
                .animate(
                    onPlay: (controller) => controller.repeat(reverse: true))
                .scale(
                  begin: const Offset(0.92, 0.92),
                  end: const Offset(1.0, 1.0),
                  duration: 1400.ms,
                  curve: Curves.easeInOut,
                ),
          ),
          const SizedBox(height: 18),
          Text(
            'OCTRA WALLET',
            style: GoogleFonts.outfit(
              color: CupertinoColors.systemBlue,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _titleText,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _subtitleText,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              color: Colors.white70,
              fontSize: 15,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _buildStatusChip(
                icon: CupertinoIcons.lock_fill,
                label: 'PIN locked',
              ),
              _buildStatusChip(
                icon: CupertinoIcons.shield_fill,
                label: widget.isSettingPin ? 'Setup mode' : 'Unlock mode',
              ),
              if (widget.isChecking && lastAddress != null)
                _buildStatusChip(
                  icon: CupertinoIcons.person_crop_circle_fill,
                  label: _shortAddress(lastAddress),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPassphraseCard() {
    final value = _passController.text;
    final longEnough = value.length >= 8;
    final strongMix = value.length >= 15 ||
        (value.contains(RegExp(r'[A-Za-z]')) &&
            value.contains(RegExp(r'[0-9]')) &&
            value.contains(RegExp(r'[^A-Za-z0-9]')));
    Widget ruleRow(bool ok, String label) => Row(
          children: [
            Icon(
              ok
                  ? CupertinoIcons.check_mark_circled_solid
                  : CupertinoIcons.circle,
              size: 14,
              color: ok
                  ? CupertinoColors.systemGreen
                  : CupertinoColors.systemGrey,
            ),
            const SizedBox(width: 8),
            Text(label,
                style: GoogleFonts.outfit(
                    color: ok ? Colors.white70 : Colors.white38,
                    fontSize: 12.5)),
          ],
        );
    Widget field(TextEditingController controller, String placeholder,
            {bool autofocus = false, VoidCallback? onSubmitted}) =>
        CupertinoTextField(
          controller: controller,
          autofocus: autofocus,
          obscureText: _passObscure,
          enabled: !_isBusy && _lockoutSeconds == 0,
          placeholder: placeholder,
          placeholderStyle:
              GoogleFonts.outfit(color: Colors.white30, fontSize: 15),
          style: GoogleFonts.outfit(color: Colors.white, fontSize: 15),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          suffix: CupertinoButton(
            padding: const EdgeInsets.only(right: 8),
            minimumSize: Size.zero,
            onPressed: () => setState(() => _passObscure = !_passObscure),
            child: Icon(
              _passObscure ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              size: 18,
              color: Colors.white38,
            ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => onSubmitted?.call(),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      decoration: Brand.glassCard(color: Brand.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field(_passController,
              widget.isSettingPin ? 'New passcode' : 'Passcode',
              autofocus: true,
              onSubmitted: widget.isSettingPin
                  ? null
                  : () => _submitCheck(_passController.text)),
          if (widget.isSettingPin) ...[
            const SizedBox(height: 12),
            field(_passConfirmController, 'Confirm passcode',
                onSubmitted: _submitNewPasscode),
            const SizedBox(height: 14),
            ruleRow(longEnough, 'At least 8 characters'),
            const SizedBox(height: 6),
            ruleRow(strongMix,
                '15+ characters, or a letter + digit + symbol'),
          ],
          const SizedBox(height: 16),
          AnimatedSwitcher(
            duration: 220.ms,
            child: _lockoutSeconds > 0
                ? Text(_lockoutLabel,
                    key: const ValueKey('lockout'),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                        color: CupertinoColors.systemRed,
                        fontSize: 13,
                        fontWeight: FontWeight.w600))
                : _errorText == null
                    ? const Text(' ',
                        key: ValueKey('hint'), style: TextStyle(fontSize: 13))
                    : Text(_errorText!,
                        key: const ValueKey('error'),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.outfit(
                            color: CupertinoColors.systemRed,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 14),
          CupertinoButton(
            color: CupertinoColors.systemBlue,
            borderRadius: BorderRadius.circular(14),
            onPressed: _isBusy || _lockoutSeconds > 0
                ? null
                : (widget.isSettingPin
                    ? _submitNewPasscode
                    : () => _submitCheck(_passController.text)),
            child: Text(
              widget.isSettingPin ? 'Set passcode' : 'Unlock',
              style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
          ),
          if (widget.isChecking) ...[
            const SizedBox(height: 8),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => setState(() {
                _usePassphrase = false;
                _errorText = null;
              }),
              child: Text('Use PIN keypad',
                  style: GoogleFonts.outfit(
                      color: CupertinoColors.systemGrey, fontSize: 13)),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            widget.isChecking && _bioUsable
                ? 'Enter your passcode or use the fingerprint icon.'
                : 'Passcode lock is mandatory on this wallet.',
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(color: Colors.white38, fontSize: 12),
          ),
        ],
      ),
    )
        .animate(key: _shakeKey)
        .shake(duration: 420.ms, hz: 4, offset: const Offset(6, 0));
  }

  Widget _buildPinCard() {
    if (_usePassphrase) return _buildPassphraseCard();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      decoration: Brand.glassCard(color: Brand.surface),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_pinLength, (index) {
              final filled = index < _enteredPin.length;
              return AnimatedScale(
                scale: filled ? 1.0 : 0.68,
                duration: 180.ms,
                curve: Curves.easeOutBack,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled
                        ? CupertinoColors.systemBlue
                        : CupertinoColors.systemGrey.withValues(alpha: 0.22),
                    boxShadow: filled
                        ? [
                            BoxShadow(
                              color: CupertinoColors.systemBlue
                                  .withValues(alpha: 0.35),
                              blurRadius: 12,
                            ),
                          ]
                        : null,
                  ),
                ),
              );
            }),
          )
              .animate(key: _shakeKey)
              .shake(duration: 420.ms, hz: 4, offset: const Offset(6, 0)),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: 220.ms,
            child: _lockoutSeconds > 0
                ? Text(
                    _lockoutLabel,
                    key: const ValueKey('lockout'),
                    style: GoogleFonts.outfit(
                      color: CupertinoColors.systemRed,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : _errorText == null
                    ? Text(
                        widget.isSettingPin && _awaitingConfirmation
                            ? 'Re-enter the same PIN'
                            : ' ',
                        key: const ValueKey('hint'),
                        style: GoogleFonts.outfit(
                          color: Colors.white54,
                          fontSize: 13,
                        ),
                      )
                    : Text(
                        _errorText!,
                        key: const ValueKey('error'),
                        style: GoogleFonts.outfit(
                          color: CupertinoColors.systemRed,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
          ),
          const SizedBox(height: 20),
          _buildNumpad(),
          const SizedBox(height: 14),
          Text(
            widget.isChecking && _bioUsable
                ? 'Enter your PIN or tap the fingerprint icon.'
                : 'PIN lock is mandatory on this wallet.',
            style: GoogleFonts.outfit(
              color: Colors.white38,
              fontSize: 12,
            ),
          ),
          if (widget.isChecking)
            CupertinoButton(
              padding: const EdgeInsets.only(top: 8),
              minimumSize: Size.zero,
              onPressed: () => setState(() {
                _usePassphrase = true;
                _errorText = null;
              }),
              child: Text('Use a passcode instead',
                  style: GoogleFonts.outfit(
                      color: CupertinoColors.systemGrey, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _buildNumpad() {
    final keyStyle = GoogleFonts.outfit(
      color: Colors.white,
      fontSize: 27,
      fontWeight: FontWeight.w600,
    );

    Widget key(String value) {
      return _PressableKey(
        onTap: () => _onKeyPress(value),
        child: Text(value, style: keyStyle),
      );
    }

    Widget blank() {
      return const SizedBox(width: 74, height: 74);
    }

    Widget biometric() {
      return GestureDetector(
        onTap: _tryBiometric,
        child: Container(
          width: 74,
          height: 74,
          color: Colors.transparent,
          child: const Center(
            child: Icon(
              Icons.fingerprint,
              color: CupertinoColors.systemBlue,
              size: 36,
            ),
          ),
        )
            .animate(onPlay: (controller) => controller.repeat(reverse: true))
            .scale(
              begin: const Offset(0.94, 0.94),
              end: const Offset(1.0, 1.0),
              duration: 1200.ms,
              curve: Curves.easeInOut,
            ),
      );
    }

    Widget delete() {
      return GestureDetector(
        onTap: _onDelete,
        child: Container(
          width: 74,
          height: 74,
          color: Colors.transparent,
          child: const Center(
            child: Icon(CupertinoIcons.delete_left, color: Colors.white),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [key('1'), key('2'), key('3')],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [key('4'), key('5'), key('6')],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [key('7'), key('8'), key('9')],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (widget.isChecking && _bioUsable) biometric() else blank(),
              key('0'),
              delete(),
            ],
          ),
        ],
      ),
    );
  }
}

class SecuritySettingsPage extends StatefulWidget {
  const SecuritySettingsPage({super.key});

  @override
  State<SecuritySettingsPage> createState() => _SecuritySettingsPageState();
}

class _SecuritySettingsPageState extends State<SecuritySettingsPage> {
  final TextEditingController _rpcController = TextEditingController();
  final TextEditingController _explorerController = TextEditingController();

  String _selectedProfile = 'mainnet';
  String _mainnetRpcUrl = '';
  String _mainnetExplorerUrl = '';
  String _devnetRpcUrl = '';
  String _devnetExplorerUrl = '';
  bool _initialized = false;
  bool _savingNetwork = false;
  String? _networkMessage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _syncFromWallet(context.read<WalletController>());
    _initialized = true;
  }

  @override
  void dispose() {
    _rpcController.dispose();
    _explorerController.dispose();
    super.dispose();
  }

  void _syncFromWallet(WalletController wallet) {
    _selectedProfile = wallet.networkProfileSync;
    _autoLockSeconds = wallet.autoLockSecondsSync;
    _mainnetRpcUrl = wallet.mainnetRpcBaseUrlSync;
    _mainnetExplorerUrl = wallet.mainnetExplorerBaseUrlSync;
    _devnetRpcUrl = wallet.devnetRpcBaseUrlSync;
    _devnetExplorerUrl = wallet.devnetExplorerBaseUrlSync;
    _syncControllersForProfile();
  }

  void _syncControllersForProfile() {
    final isDevnet = _selectedProfile == 'devnet';
    _rpcController.text = isDevnet ? _devnetRpcUrl : _mainnetRpcUrl;
    _explorerController.text =
        isDevnet ? _devnetExplorerUrl : _mainnetExplorerUrl;
  }

  void _stashCurrentFields() {
    final rpcValue = _rpcController.text.trim();
    final explorerValue = _explorerController.text.trim();
    if (_selectedProfile == 'devnet') {
      _devnetRpcUrl = rpcValue;
      _devnetExplorerUrl = explorerValue;
    } else {
      _mainnetRpcUrl = rpcValue;
      _mainnetExplorerUrl = explorerValue;
    }
  }

  void _onProfileChanged(String profile) {
    if (_selectedProfile == profile) return;
    setState(() {
      _stashCurrentFields();
      _selectedProfile = profile;
      _syncControllersForProfile();
      _networkMessage = profile == 'devnet'
          ? 'Devnet uses its own RPC and explorer settings.'
          : 'Mainnet uses the production RPC and explorer settings.';
    });
  }

  Future<void> _changePin(BuildContext context, WalletController wallet) async {
    final verified =
        await Navigator.of(context, rootNavigator: true).push<bool>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => const PinScreen(isChecking: true),
      ),
    );
    if (verified != true || !context.mounted) return;

    final newPin =
        await Navigator.of(context, rootNavigator: true).push<String>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => const PinScreen(isSettingPin: true),
      ),
    );
    if (newPin == null || newPin.length < 4 || !context.mounted) return;
    await wallet.setPin(newPin);
    if (context.mounted) {
      setState(() {});
    }
  }

  String get _autoLockLabel {
    switch (_autoLockSeconds) {
      case 0:
        return 'Instant';
      case 60:
        return 'After 1 minute';
      case 300:
        return 'After 5 minutes';
      default:
        return 'Never';
    }
  }

  int _autoLockSeconds = 60;

  Future<void> _cycleAutoLock(WalletController wallet) async {
    const options = [0, 60, 300, -1];
    final current = options.indexOf(_autoLockSeconds);
    final next = options[(current + 1) % options.length];
    HapticFeedback.selectionClick();
    await wallet.setAutoLockSeconds(next);
    if (mounted) setState(() => _autoLockSeconds = next);
  }

  Future<void> _toggleBiometric(WalletController wallet, bool enable) async {
    if (!enable) {
      await wallet.setBiometricEnabled(false);
      if (mounted) setState(() {});
      return;
    }
    bool authenticated = false;
    try {
      authenticated = await LocalAuthentication().authenticate(
        localizedReason: 'Confirm biometrics to enable quick unlock',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      authenticated = false;
    }
    if (!authenticated) {
      if (!mounted) return;
      await showCupertinoDialog(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Fingerprint not enabled'),
          content: const Text(
              'Biometrics were not confirmed, or none are enrolled on this device. Enroll a fingerprint or face in system settings first.'),
          actions: [
            CupertinoDialogAction(
              child: const Text('OK'),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      );
      return;
    }
    await wallet.setBiometricEnabled(true);
    if (mounted) setState(() {});
  }

  Future<void> _lockNow(WalletController wallet) async {
    await wallet.lockVault();
    if (!mounted) return;
    // Immediately re-engage the PIN gate; PinScreen cannot be dismissed
    // without the correct PIN, so this acts as the lock screen.
    await Navigator.of(context, rootNavigator: true).push<bool>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => const PinScreen(isChecking: true, allowRecovery: true),
      ),
    );
    if (!wallet.hasWallet) {
      await wallet.loadWallets();
    }
    if (mounted) setState(() {});
  }

  Future<void> _applyNetwork(WalletController wallet) async {
    final rpcUrl = _rpcController.text.trim();
    final explorerUrl = _explorerController.text.trim();

    if (_selectedProfile == 'devnet' && rpcUrl.isEmpty) {
      setState(() {
        _networkMessage = 'Enter a devnet RPC URL before applying devnet.';
      });
      return;
    }

    // A malformed URL saved here breaks every RPC call in the app, so
    // reject anything that is not an absolute http(s) URL up front.
    bool isValidHttpUrl(String value) {
      final uri = Uri.tryParse(value);
      return uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty;
    }

    if (rpcUrl.isNotEmpty && !isValidHttpUrl(rpcUrl)) {
      setState(() {
        _networkMessage =
            'RPC URL must be a full http(s) address, e.g. https://octra.network';
      });
      return;
    }
    if (explorerUrl.isNotEmpty && !isValidHttpUrl(explorerUrl)) {
      setState(() {
        _networkMessage =
            'Explorer URL must be a full http(s) address, e.g. https://octrascan.io';
      });
      return;
    }

    setState(() {
      _savingNetwork = true;
      _networkMessage = null;
      _stashCurrentFields();
    });

    try {
      await wallet.setNetworkProfile(
        _selectedProfile,
        rpcUrl: rpcUrl,
        explorerUrl: explorerUrl,
      );

      if (wallet.hasWallet) {
        await wallet.refresh();
      }

      if (!mounted) return;
      setState(() {
        _syncFromWallet(wallet);
        _networkMessage =
            'Saved ${wallet.activeNetworkLabelSync.toLowerCase()} settings.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _networkMessage = 'Unable to save network settings: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _savingNetwork = false;
        });
      }
    }
  }

  Widget _buildSectionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration:
          Brand.glassCard(radius: Brand.radiusPanel, color: Brand.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: CupertinoColors.systemBlue.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: CupertinoColors.systemBlue, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.outfit(
                        color: Colors.white54,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _buildField({
    required String label,
    required String placeholder,
    required TextEditingController controller,
    required String helper,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.outfit(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        CupertinoTextField(
          controller: controller,
          placeholder: placeholder,
          placeholderStyle: const TextStyle(color: Colors.white38),
          style: const TextStyle(color: Colors.white),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white12),
          ),
          onChanged: (_) => setState(() => _networkMessage = null),
        ),
        const SizedBox(height: 6),
        Text(
          helper,
          style: GoogleFonts.outfit(
            color: Colors.white38,
            fontSize: 12,
            height: 1.35,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallet = context.watch<WalletController>();

    return CupertinoPageScaffold(
      backgroundColor: Colors.black,
      navigationBar: const CupertinoNavigationBar(
        middle: Text("Settings", style: TextStyle(color: Colors.white)),
        backgroundColor: Brand.glass,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0C1730), Color(0xFF111114)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Security and network control',
                    style: GoogleFonts.outfit(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'PIN is mandatory, and the active RPC / explorer profile is stored locally on device.',
                    style: GoogleFonts.outfit(
                      color: Colors.white60,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildStatusChip(
                        icon: CupertinoIcons.lock_fill,
                        label: 'PIN required',
                      ),
                      _buildStatusChip(
                        icon: CupertinoIcons.globe,
                        label: wallet.activeNetworkLabelSync,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildSectionCard(
              icon: CupertinoIcons.shield_fill,
              title: 'Security',
              subtitle:
                  'Unlock the vault and approve sensitive actions with a PIN.',
              children: [
                _buildMenuTile(
                  title: 'PIN Lock',
                  subtitle:
                      'Always enabled for wallet unlock and protected actions',
                  trailing: const Icon(
                    CupertinoIcons.lock_fill,
                    color: CupertinoColors.systemBlue,
                  ),
                ),
                const SizedBox(height: 10),
                _buildActionTile(
                  title: 'Change PIN',
                  icon: CupertinoIcons.lock_fill,
                  onTap: () => _changePin(context, wallet),
                ),
                const SizedBox(height: 10),
                _buildMenuTile(
                  title: 'Fingerprint Unlock',
                  subtitle: wallet.biometricEnabledSync
                      ? 'On — unlock with fingerprint or face, PIN as fallback'
                      : 'Off — unlock with PIN only',
                  trailing: CupertinoSwitch(
                    value: wallet.biometricEnabledSync,
                    activeTrackColor: CupertinoColors.systemBlue,
                    onChanged: (value) => _toggleBiometric(wallet, value),
                  ),
                ),
                const SizedBox(height: 10),
                _buildMenuTile(
                  title: 'Hide Balances',
                  subtitle: wallet.hideBalancesSync
                      ? 'On — amounts show as bullets on Home and Portfolio'
                      : 'Off — amounts are visible',
                  trailing: CupertinoSwitch(
                    value: wallet.hideBalancesSync,
                    activeTrackColor: CupertinoColors.systemBlue,
                    onChanged: (value) async {
                      HapticFeedback.selectionClick();
                      await wallet.setHideBalances(value);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                const SizedBox(height: 10),
                _buildActionTile(
                  title: 'Auto-Lock: $_autoLockLabel',
                  icon: CupertinoIcons.timer,
                  onTap: () => _cycleAutoLock(wallet),
                ),
                const SizedBox(height: 10),
                _buildActionTile(
                  title: 'Lock Now',
                  icon: CupertinoIcons.lock_rotation,
                  onTap: () => _lockNow(wallet),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildSectionCard(
              icon: Icons.language,
              title: 'Network',
              subtitle:
                  'Switch between mainnet and devnet, then refresh balances and history.',
              children: [
                CupertinoSlidingSegmentedControl<String>(
                  groupValue: _selectedProfile,
                  backgroundColor: Colors.white.withValues(alpha: 0.06),
                  thumbColor: CupertinoColors.systemBlue,
                  children: const {
                    'mainnet': Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Text(
                        'Mainnet',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                    'devnet': Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Text(
                        'Devnet',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  },
                  onValueChanged: (value) {
                    if (value == null) return;
                    _onProfileChanged(value);
                  },
                ),
                const SizedBox(height: 14),
                _buildField(
                  label: 'RPC URL',
                  placeholder: _selectedProfile == 'devnet'
                      ? 'https://devnet.octrascan.io'
                      : 'https://octra.network',
                  controller: _rpcController,
                  helper:
                      'Transactions, balances, history, and contract calls use this endpoint. '
                      'A gateway origin (https://octra.network) or any node address works — '
                      'enter a node as http://IP:8080 or a full …/rpc URL to broadcast through that node directly.',
                ),
                const SizedBox(height: 14),
                _buildField(
                  label: 'Explorer URL',
                  placeholder: _selectedProfile == 'devnet'
                      ? 'https://devnet.octrascan.io'
                      : 'https://octrascan.io',
                  controller: _explorerController,
                  helper:
                      'History links and transaction receipts open here from the app.',
                ),
                if (_networkMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: CupertinoColors.systemBlue.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color:
                            CupertinoColors.systemBlue.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Text(
                      _networkMessage!,
                      style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton.filled(
                    onPressed:
                        _savingNetwork ? null : () => _applyNetwork(wallet),
                    child: _savingNetwork
                        ? const CupertinoActivityIndicator(color: Colors.white)
                        : const Text('Apply Network'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildMenuTile({
  required String title,
  required String subtitle,
  required Widget trailing,
}) {
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white10),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: GoogleFonts.outfit(
                  color: Colors.white54,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        trailing,
      ],
    ),
  );
}

Widget _buildActionTile({
  required String title,
  required IconData icon,
  required VoidCallback onTap,
}) {
  return CupertinoButton(
    padding: EdgeInsets.zero,
    onPressed: onTap,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: Brand.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Brand.accent.withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: Brand.accent, size: 18),
          const SizedBox(width: 10),
          Text(
            title,
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          const Icon(CupertinoIcons.chevron_right,
              color: Colors.white38, size: 18),
        ],
      ),
    ),
  );
}

Widget _buildStatusChip({
  required IconData icon,
  required String label,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: Colors.white10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: CupertinoColors.systemBlue),
        const SizedBox(width: 8),
        Text(
          label,
          style: GoogleFonts.outfit(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// Keypad key with tactile press feedback: scales down and brightens while
/// pressed, matching the press language used across the app.
class _PressableKey extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const _PressableKey({required this.child, required this.onTap});

  @override
  State<_PressableKey> createState() => _PressableKeyState();
}

class _PressableKeyState extends State<_PressableKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.88 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            color: _pressed ? Brand.fillStrong : Brand.fill,
            shape: BoxShape.circle,
            border: Border.all(color: Brand.stroke),
          ),
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}
