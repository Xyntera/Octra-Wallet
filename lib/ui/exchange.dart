import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart'
    show Alignment, BorderRadius, BoxDecoration, Colors, LinearGradient;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../rpc.dart';
import '../utils/eth_address.dart';
import '../wallet.dart';
import 'pin_screen.dart';
import 'brand.dart';

/// Exchange tab: Swap (devnet OCT <-> tUSD AMM), Bridge (OCT -> wOCT on
/// Ethereum) and the address book. Ported from the official webcli surfaces
/// (static/swap.js, static/bridge.js) to native Flutter for v1.3.0.
class ExchangeTab extends StatefulWidget {
  const ExchangeTab({super.key});

  @override
  State<ExchangeTab> createState() => _ExchangeTabState();
}

class _ExchangeTabState extends State<ExchangeTab> {
  int _segment = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctrl = context.read<WalletController>();
      ctrl.loadSwapData();
      ctrl.loadBridgeHistory();
      ctrl.refreshBridgeStatus();
      ctrl.loadContacts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return CupertinoPageScaffold(
      backgroundColor: Colors.black,
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: Text('Exchange',
                style: GoogleFonts.outfit(color: Colors.white)),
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
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoSegmentedControl<int>(
                      groupValue: _segment,
                      onValueChanged: (v) => setState(() => _segment = v),
                      children: const {
                        0: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('Swap'),
                        ),
                        1: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('Bridge'),
                        ),
                        2: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text('Contacts'),
                        ),
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.03),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey(_segment),
                      child: _segment == 0
                          ? const _SwapCard()
                          : _segment == 1
                              ? const _BridgeCard()
                              : const _ContactsCard(),
                    ),
                  )
                      .animate()
                      .fadeIn(duration: 300.ms)
                      .slideY(begin: 0.03, curve: Curves.easeOut),
                  const SizedBox(height: 118),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── shared helpers ───────────────────────────────────────────────────────────

Future<bool> _confirmWithPin(BuildContext context, String title,
    {String? details}) async {
  final wallet = context.read<WalletController>();
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: details == null ? null : Text(details),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Continue'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  if (!wallet.hasPinSync) {
    final String? pin =
        await Navigator.of(context, rootNavigator: true).push<String>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => const PinScreen(isSettingPin: true),
      ),
    );
    if (pin == null || pin.length < 4) return false;
    await wallet.setPin(pin);
    return true;
  }
  final result = await Navigator.of(context, rootNavigator: true).push<bool>(
    CupertinoPageRoute(
      fullscreenDialog: true,
      builder: (_) => const PinScreen(isChecking: true),
    ),
  );
  return result == true;
}

void _showMessage(BuildContext context, String message) {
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

String _fmtRaw(String raw, int decimals) {
  var value = BigInt.tryParse(raw) ?? BigInt.zero;
  final negative = value < BigInt.zero;
  if (negative) value = -value;
  final divisor = BigInt.from(10).pow(decimals);
  final whole = value ~/ divisor;
  var fraction = (value % divisor).toString().padLeft(decimals, '0');
  fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  final wholeText = whole
      .toString()
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  final text = fraction.isEmpty ? wholeText : '$wholeText.$fraction';
  return negative ? '-$text' : text;
}

Widget _card({required List<Widget> children}) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [Brand.accent.withValues(alpha: 0.14), Colors.transparent],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(Brand.radiusPanel),
      border: Border.all(color: Brand.stroke),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

TextStyle get _labelStyle =>
    GoogleFonts.outfit(color: CupertinoColors.systemGrey, fontSize: 13);

TextStyle get _valueStyle => GoogleFonts.outfit(
    color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600);

// ── Swap ─────────────────────────────────────────────────────────────────────

class _SwapCard extends StatefulWidget {
  const _SwapCard();

  @override
  State<_SwapCard> createState() => _SwapCardState();
}

class _SwapCardState extends State<_SwapCard> {
  final _amount = TextEditingController();
  bool _octToToken = true;
  bool _busy = false;

  static final BigInt _swapFeeRaw = BigInt.from(100000); // 0.1 OCT
  static final BigInt _grantFeeRaw = BigInt.from(1000); // 0.001 OCT

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  BigInt get _octBalanceRaw =>
      BigInt.from((context.read<WalletController>().publicBalance * 1000000)
          .floor());

  BigInt get _tokenBalanceRaw =>
      BigInt.tryParse(context.read<WalletController>().swapTokenBalanceRaw) ??
      BigInt.zero;

  /// Total OCT the network charges for this direction, in raw units.
  BigInt get _feeRaw => _octToToken ? _swapFeeRaw : _swapFeeRaw + _grantFeeRaw;

  String? _validationError(WalletController ctrl, BigInt inputRaw) {
    if (!ctrl.isDevnetSync) return null; // handled by the notice + button
    final reserveIn = BigInt.tryParse(
            _octToToken ? ctrl.swapReserveOctRaw : ctrl.swapReserveTokenRaw) ??
        BigInt.zero;
    if (reserveIn <= BigInt.zero) return 'Pool unavailable — pull to retry';
    if (inputRaw <= BigInt.zero) return null;
    if (_octToToken) {
      if (inputRaw + _feeRaw > _octBalanceRaw) {
        return 'Insufficient OCT (amount + 0.1 OCT fee)';
      }
    } else {
      if (inputRaw > _tokenBalanceRaw) return 'Insufficient $kSwapTokenSymbol';
      if (_feeRaw > _octBalanceRaw) {
        return 'Insufficient OCT for fees (0.101 OCT)';
      }
    }
    return null;
  }

  double _priceImpact(WalletController ctrl, BigInt inputRaw) {
    final reserveIn = BigInt.tryParse(
            _octToToken ? ctrl.swapReserveOctRaw : ctrl.swapReserveTokenRaw) ??
        BigInt.zero;
    if (reserveIn <= BigInt.zero || inputRaw <= BigInt.zero) return 0;
    final total = inputRaw + reserveIn;
    return inputRaw.toDouble() / total.toDouble() * 100;
  }

  void _setMax() {
    final raw = _octToToken
        ? (_octBalanceRaw - _feeRaw)
        : _tokenBalanceRaw;
    final clamped = raw < BigInt.zero ? BigInt.zero : raw;
    _amount.text = _fmtRaw(clamped.toString(), 6);
    setState(() {});
  }

  void _flip() {
    HapticFeedback.selectionClick();
    setState(() => _octToToken = !_octToToken);
  }

  Future<void> _submit() async {
    final ctrl = context.read<WalletController>();
    setState(() => _busy = true);
    try {
      // Always price the swap off fresh reserves before asking for the PIN.
      final fresh = await ctrl.loadSwapData();
      if (!mounted) return;
      final inputRaw = _parseUnits6(_amount.text) ?? BigInt.zero;
      final quote = ctrl.swapQuoteRaw(inputRaw, _octToToken);
      if (!fresh && quote <= BigInt.zero) {
        _showMessage(context,
            'Could not load the pool. Check your connection and try again.');
        return;
      }
      final validation = _validationError(ctrl, inputRaw);
      if (validation != null) {
        _showMessage(context, validation);
        return;
      }
      final inSymbol = _octToToken ? 'OCT' : kSwapTokenSymbol;
      final outSymbol = _octToToken ? kSwapTokenSymbol : 'OCT';
      final impact = _priceImpact(ctrl, inputRaw);
      final totalDebit = _octToToken ? inputRaw + _feeRaw : _feeRaw;
      final details = StringBuffer()
        ..writeln('You pay: ${_fmtRaw(inputRaw.toString(), 6)} $inSymbol')
        ..writeln('You receive: ≈ ${_fmtRaw(quote.toString(), 6)} $outSymbol')
        ..writeln('Price impact: ${impact.toStringAsFixed(2)}%')
        ..write('Network fee: ${_fmtRaw(_feeRaw.toString(), 6)} OCT');
      if (_octToToken) {
        details.write(
            '\nTotal OCT debit: ${_fmtRaw(totalDebit.toString(), 6)} OCT');
      }
      if (!await _confirmWithPin(context, 'Confirm swap',
          details: details.toString())) {
        return;
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      final res = _octToToken
          ? await ctrl.swapOctToToken(_amount.text.trim())
          : await ctrl.swapTokenToOct(_amount.text.trim());
      if (!mounted) return;
      final err = ctrl.rpc.rpcError(res);
      if (err == null) {
        HapticFeedback.mediumImpact();
        _amount.clear();
        setState(() {});
      }
      _showMessage(
        context,
        err != null
            ? 'Swap failed: $err'
            : 'Swap submitted: ${ctrl.txHashOf(res) ?? ''}',
      );
    } catch (e) {
      if (mounted) _showMessage(context, 'Swap failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _amountPanel({
    required String label,
    required String symbol,
    required String balanceText,
    required bool editable,
    String? valueText,
    VoidCallback? onMax,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Brand.card,
        borderRadius: BorderRadius.circular(Brand.radiusPanel),
        border: Border.all(color: Brand.stroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: _labelStyle),
              const Spacer(),
              Text(balanceText, style: _labelStyle),
              if (onMax != null) ...[
                const SizedBox(width: 8),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 0),
                  onPressed: onMax,
                  child: Text('MAX',
                      style: GoogleFonts.outfit(
                          color: const Color(0xFF0A84FF),
                          fontSize: 12,
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: editable
                    ? CupertinoTextField(
                        controller: _amount,
                        placeholder: '0.0',
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        padding: EdgeInsets.zero,
                        style: GoogleFonts.outfit(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w600),
                        placeholderStyle: GoogleFonts.outfit(
                            color: CupertinoColors.systemGrey, fontSize: 26),
                        decoration: null,
                        onChanged: (_) => setState(() {}),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        transitionBuilder: (child, animation) =>
                            FadeTransition(opacity: animation, child: child),
                        child: Text(
                          valueText ?? '0.0',
                          key: ValueKey(valueText),
                          style: GoogleFonts.outfit(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Brand.cardElevated,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(symbol,
                    style: GoogleFonts.outfit(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(label, style: _labelStyle),
          const Spacer(),
          Text(value,
              style: GoogleFonts.outfit(
                  color: valueColor ?? Colors.white70, fontSize: 13)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final inputRaw = _parseUnits6(_amount.text) ?? BigInt.zero;
    final quote = ctrl.swapQuoteRaw(inputRaw, _octToToken);
    final inSymbol = _octToToken ? 'OCT' : kSwapTokenSymbol;
    final outSymbol = _octToToken ? kSwapTokenSymbol : 'OCT';
    final impact = _priceImpact(ctrl, inputRaw);
    final validation = _validationError(ctrl, inputRaw);
    final rate = inputRaw > BigInt.zero && quote > BigInt.zero
        ? quote.toDouble() / inputRaw.toDouble()
        : null;

    final String buttonLabel;
    if (_busy) {
      buttonLabel = 'Swap';
    } else if (!ctrl.isDevnetSync) {
      buttonLabel = 'Switch to devnet to swap';
    } else if (inputRaw <= BigInt.zero) {
      buttonLabel = 'Enter an amount';
    } else if (validation != null) {
      buttonLabel = validation;
    } else {
      buttonLabel = 'Swap $inSymbol → $outSymbol';
    }
    final canSubmit = !_busy &&
        ctrl.isDevnetSync &&
        inputRaw > BigInt.zero &&
        validation == null;

    return _card(children: [
      Row(
        children: [
          Text('Swap OCT / $kSwapTokenSymbol',
              style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const Spacer(),
          if (ctrl.swapReservesStale && !ctrl.isSwapLoading)
            Text('stale', style: GoogleFonts.outfit(color: const Color(0xFFFF9F0A), fontSize: 12)),
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: ctrl.isSwapLoading ? null : () => ctrl.loadSwapData(),
            child: ctrl.isSwapLoading
                ? const CupertinoActivityIndicator()
                : const Icon(CupertinoIcons.refresh, size: 20),
          ),
        ],
      ),
      if (!ctrl.isDevnetSync) ...[
        const SizedBox(height: 8),
        Text(
          'The swap pool from the official client lives on devnet. Switch '
          'to devnet in Settings to trade — mainnet funds are never used here.',
          style:
              GoogleFonts.outfit(color: const Color(0xFFFF9F0A), fontSize: 13),
        ),
      ],
      const SizedBox(height: 16),
      _amountPanel(
        label: 'You pay',
        symbol: inSymbol,
        balanceText:
            'Balance: ${_fmtRaw((_octToToken ? _octBalanceRaw : _tokenBalanceRaw).toString(), 6)}',
        editable: true,
        onMax: _setMax,
      ),
      Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: _flip,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Brand.card,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF0A84FF), width: 1.5),
              ),
              child: AnimatedRotation(
                turns: _octToToken ? 0 : 0.5,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
                child: const Icon(CupertinoIcons.arrow_up_arrow_down,
                    size: 18, color: Color(0xFF0A84FF)),
              ),
            ),
          ),
        ),
      ),
      _amountPanel(
        label: 'You receive (estimated)',
        symbol: outSymbol,
        balanceText:
            'Balance: ${_fmtRaw((_octToToken ? _tokenBalanceRaw : _octBalanceRaw).toString(), 6)}',
        editable: false,
        valueText: _fmtRaw(quote.toString(), 6),
      ),
      if (inputRaw > BigInt.zero) ...[
        const SizedBox(height: 14),
        if (rate != null)
          _detailRow('Rate',
              '1 $inSymbol ≈ ${rate.toStringAsFixed(6)} $outSymbol'),
        _detailRow(
          'Price impact',
          '${impact.toStringAsFixed(2)}%',
          valueColor: impact >= 10
              ? const Color(0xFFFF453A)
              : impact >= 3
                  ? const Color(0xFFFF9F0A)
                  : const Color(0xFF32D74B),
        ),
        _detailRow('Network fee', '${_fmtRaw(_feeRaw.toString(), 6)} OCT'),
        _detailRow(
            'Pool',
            '${_fmtRaw(ctrl.swapReserveOctRaw, 6)} OCT / '
            '${_fmtRaw(ctrl.swapReserveTokenRaw, 6)} $kSwapTokenSymbol'),
        if (impact >= 10)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'High price impact — this trade moves the pool price a lot. '
              'Consider a smaller amount.',
              style: GoogleFonts.outfit(
                  color: const Color(0xFFFF453A), fontSize: 13),
            ),
          ),
        if (validation != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(validation,
                style: GoogleFonts.outfit(
                    color: const Color(0xFFFF453A), fontSize: 13)),
          ),
      ],
      const SizedBox(height: 16),
      CupertinoButton.filled(
        onPressed: canSubmit ? _submit : null,
        child: _busy
            ? const CupertinoActivityIndicator(color: CupertinoColors.white)
            : Text(buttonLabel),
      ),
    ]);
  }

}

/// Parses a human amount (up to 6 decimals) into raw micro-units.
/// Returns null for malformed input ("1.2.3", letters, 7+ decimals) —
/// one shared parser for the Swap and Bridge cards.
BigInt? _parseUnits6(String human) {
  final text = human.trim();
  if (!RegExp(r'^\d*\.?\d{0,6}$').hasMatch(text)) return null;
  if (text.isEmpty || text == '.') return null;
  final parts = text.split('.');
  final whole = parts[0].isEmpty ? BigInt.zero : BigInt.parse(parts[0]);
  var frac = parts.length > 1 ? parts[1] : '';
  frac = frac.padRight(6, '0');
  return whole * BigInt.from(1000000) +
      (frac.isEmpty ? BigInt.zero : BigInt.parse(frac));
}


// ── Bridge ───────────────────────────────────────────────────────────────────

class _BridgeCard extends StatefulWidget {
  const _BridgeCard();

  @override
  State<_BridgeCard> createState() => _BridgeCardState();
}

class _BridgeCardState extends State<_BridgeCard> {
  final _recipient = TextEditingController();
  final _amount = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _recipient.dispose();
    _amount.dispose();
    super.dispose();
  }

  /// One-time warning for an un-checksummed recipient (R-1): the
  /// typed spelling is all-lowercase or all-uppercase, so it carries
  /// no EIP-55 checksum and a typo in it is undetectable. Returns
  /// the address to lock to — the checksummed spelling (same
  /// address, typo-proof) or the address exactly as typed — or
  /// null when the user cancels.
  Future<String?> _confirmUnchecksummedRecipient(String recipient) async {
    final checksummed = toChecksumAddress(recipient);
    return showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Address has no checksum'),
        content: Text(
          'This address is typed in a single case, so it carries no '
          'checksum and a typo in it cannot be detected:\n\n'
          '$recipient\n\n'
          'If a character is wrong, the locked OCT could only ever '
          'be claimed by the mistyped address and would be locked '
          'permanently. The checksummed spelling of the same '
          'address is:\n\n$checksummed',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, recipient),
            child: const Text('Proceed as typed'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, checksummed),
            child: const Text('Use checksummed address'),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final ctrl = context.read<WalletController>();
    var recipient = _recipient.text.trim();
    final amountText = _amount.text.trim();
    // Validate before the PIN prompt so mistakes never cost a PIN entry
    // or an on-chain failure.
    if (!RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(recipient)) {
      _showMessage(context, 'Enter a valid Ethereum address (0x…).');
      return;
    }
    // R-1 hardening (wave-3 audit): EIP-55 checksum enforcement.
    final recipientCheck = checkEthRecipient(recipient);
    if (recipientCheck == EthRecipientCheck.invalidChecksum) {
      _showMessage(context,
          'This address has an invalid checksum — a character is '
          'likely wrong. Sending here could lock your OCT permanently.');
      return;
    }
    if (recipientCheck == EthRecipientCheck.unchecksummed) {
      final chosen = await _confirmUnchecksummedRecipient(recipient);
      if (chosen == null || !mounted) return;
      recipient = chosen;
      _recipient.text = chosen;
    }
    final amountRaw = _parseUnits6(amountText);
    if (amountRaw == null || amountRaw <= BigInt.zero) {
      _showMessage(context, 'Enter a valid amount.');
      return;
    }
    final feeRaw = BigInt.parse(kBridgeFeeOu);
    final balanceRaw =
        BigInt.from((ctrl.publicBalance * 1000000).floor());
    if (amountRaw + feeRaw > balanceRaw) {
      _showMessage(context,
          'Insufficient OCT (amount + ${_fmtRaw(feeRaw.toString(), 6)} OCT fee).');
      return;
    }
    final details = 'Lock: ${_fmtRaw(amountRaw.toString(), 6)} OCT\n'
        'To: $recipient\n'
        'Network fee: ${_fmtRaw(feeRaw.toString(), 6)} OCT\n'
        'Total debit: ${_fmtRaw((amountRaw + feeRaw).toString(), 6)} OCT';
    if (!await _confirmWithPin(context, 'Bridge OCT → wOCT',
        details: details)) {
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      final res = await ctrl.bridgeLockToEth(recipient, amountText);
      if (!mounted) return;
      final err = ctrl.rpc.rpcError(res);
      if (err == null) {
        HapticFeedback.mediumImpact();
        _amount.clear();
      }
      _showMessage(
        context,
        err != null
            ? 'Bridge failed: $err'
            : 'OCT locked. Track the claim below — it becomes '
                'claimable once the bridge header lands on Ethereum.',
      );
    } catch (e) {
      if (mounted) _showMessage(context, 'Bridge failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return _card(children: [
      Text('Bridge OCT → wOCT',
          style: GoogleFonts.outfit(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      Text(
        'Lock OCT in the bridge vault and claim wOCT on Ethereum mainnet. '
        'The claim step runs in your Ethereum wallet once the bridge header '
        'lands — entries below track it for you.',
        style: _labelStyle,
      ),
      if (ctrl.isDevnetSync) ...[
        const SizedBox(height: 12),
        Text(
          'The bridge vault lives on mainnet. Switch to mainnet in Settings '
          'to bridge — devnet OCT has no Ethereum value.',
          style:
              GoogleFonts.outfit(color: const Color(0xFFFF9F0A), fontSize: 13),
        ),
      ],
      const SizedBox(height: 16),
      CupertinoTextField(
        controller: _recipient,
        placeholder: 'Ethereum address (0x…)',
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 15),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: Brand.input(),
      ),
      const SizedBox(height: 12),
      CupertinoTextField(
        controller: _amount,
        placeholder: 'Amount in OCT',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 17),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: Brand.input(),
      ),
      const SizedBox(height: 16),
      CupertinoButton.filled(
        onPressed: (_busy || ctrl.isDevnetSync) ? null : _submit,
        child: _busy
            ? const CupertinoActivityIndicator()
            : const Text('Lock & Bridge'),
      ),
      const SizedBox(height: 20),
      Row(
        children: [
          Text('Bridge history', style: _valueStyle),
          const Spacer(),
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () {
              ctrl.loadBridgeHistory();
              ctrl.refreshBridgeStatus();
            },
            child: const Icon(CupertinoIcons.refresh, size: 20),
          ),
        ],
      ),
      if (ctrl.bridgeHistory.isEmpty)
        Text('No bridge activity yet.', style: _labelStyle),
      for (final (i, entry) in ctrl.bridgeHistory.indexed) ...[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: Brand.input(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                      '${_fmtRaw(entry['amount_raw']?.toString() ?? '0', 6)} OCT',
                      style: _valueStyle),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: (entry['status'] == 'claimable'
                              ? const Color(0xFF32D74B)
                              : const Color(0xFFFF9F0A))
                          .withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: entry['status'] == 'claimable'
                        ? Text(
                            entry['status']?.toString() ?? 'locked',
                            style: GoogleFonts.outfit(
                              color: const Color(0xFF32D74B),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : Text(
                            entry['status']?.toString() ?? 'locked',
                            style: GoogleFonts.outfit(
                              color: const Color(0xFFFF9F0A),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                            .animate(onPlay: (c) => c.repeat(reverse: true))
                            .fadeIn(begin: 0.45, duration: 900.ms),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('To ${entry['recipient']}',
                  style: _labelStyle, overflow: TextOverflow.ellipsis),
              if (entry['last_error'] != null)
                Text(entry['last_error'].toString(),
                    style: GoogleFonts.outfit(
                        color: CupertinoColors.systemGrey, fontSize: 12)),
              Align(
                alignment: Alignment.centerRight,
                child: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => ctrl.refreshBridgeEntry(entry),
                  child: const Text('Refresh status',
                      style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
        )
            .animate(delay: (i * 60).ms)
            .fadeIn(duration: 300.ms)
            .slideY(begin: 0.05, curve: Curves.easeOut),
      ],
    ]);
  }
}

// ── Contacts ─────────────────────────────────────────────────────────────────

class _ContactsCard extends StatefulWidget {
  const _ContactsCard();

  @override
  State<_ContactsCard> createState() => _ContactsCardState();
}

class _ContactsCardState extends State<_ContactsCard> {
  final _name = TextEditingController();
  final _address = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return _card(children: [
      Text('Address book',
          style: GoogleFonts.outfit(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      Text('Saved addresses appear as quick picks in Public Send.',
          style: _labelStyle),
      const SizedBox(height: 16),
      CupertinoTextField(
        controller: _name,
        placeholder: 'Name',
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 16),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: Brand.input(),
      ),
      const SizedBox(height: 12),
      CupertinoTextField(
        controller: _address,
        placeholder: 'Octra address (oct…)',
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 15),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: BoxDecoration(
          color: Brand.cardElevated,
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      const SizedBox(height: 12),
      CupertinoButton.filled(
        onPressed: () async {
          final saved = await ctrl.addContact(_name.text, _address.text);
          if (!context.mounted) return;
          if (saved) {
            HapticFeedback.lightImpact();
            _name.clear();
            _address.clear();
          } else {
            _showMessage(context,
                'Enter a name and a valid Octra address (starts with "oct").');
          }
        },
        child: const Text('Save contact'),
      ),
      const SizedBox(height: 16),
      if (ctrl.contacts.isEmpty) Text('No contacts yet.', style: _labelStyle),
      for (final contact in ctrl.contacts) ...[
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(CupertinoIcons.person_crop_circle,
                color: CupertinoColors.systemGrey),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(contact['name'] ?? '', style: _valueStyle),
                  Text(contact['address'] ?? '',
                      style: _labelStyle, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () {
                Clipboard.setData(
                    ClipboardData(text: contact['address'] ?? ''));
                HapticFeedback.lightImpact();
              },
              child: const Icon(CupertinoIcons.doc_on_doc, size: 20),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => ctrl.removeContact(contact['address'] ?? ''),
              child: const Icon(CupertinoIcons.trash,
                  size: 20, color: CupertinoColors.systemRed),
            ),
          ],
        ),
      ],
    ]);
  }
}
