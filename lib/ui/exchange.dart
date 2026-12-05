import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart'
    show Alignment, BorderRadius, BoxDecoration, Colors, LinearGradient;
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../rpc.dart';
import '../wallet.dart';
import 'pin_screen.dart';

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
            backgroundColor: const Color(0xCC1C1C1E),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: (ctrl.isDevnetSync
                        ? const Color(0xFFFF9F0A)
                        : const Color(0xFF32D74B))
                    .withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                ctrl.activeNetworkLabelSync,
                style: GoogleFonts.outfit(
                  color: ctrl.isDevnetSync
                      ? const Color(0xFFFF9F0A)
                      : const Color(0xFF32D74B),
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
                  const SizedBox(height: 40),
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

Future<bool> _confirmWithPin(BuildContext context, String title) async {
  final wallet = context.read<WalletController>();
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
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
        colors: [
          const Color(0xFF0A84FF).withValues(alpha: 0.14),
          Colors.transparent
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white12),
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

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final inputRaw = _parseRaw(_amount.text);
    final quote = ctrl.swapQuoteRaw(inputRaw, _octToToken);
    final inSymbol = _octToToken ? 'OCT' : kSwapTokenSymbol;
    final outSymbol = _octToToken ? kSwapTokenSymbol : 'OCT';

    return _card(children: [
      Row(
        children: [
          Text('Swap OCT / $kSwapTokenSymbol',
              style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const Spacer(),
          CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: ctrl.isSwapLoading ? null : () => ctrl.loadSwapData(),
            child: ctrl.isSwapLoading
                ? const CupertinoActivityIndicator()
                : const Icon(CupertinoIcons.refresh, size: 20),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Pool: ${_fmtRaw(ctrl.swapReserveOctRaw, 6)} OCT / '
        '${_fmtRaw(ctrl.swapReserveTokenRaw, 6)} $kSwapTokenSymbol',
        style: _labelStyle,
      ),
      Text(
        'Your $kSwapTokenSymbol: ${_fmtRaw(ctrl.swapTokenBalanceRaw, 6)} · '
        'Your OCT: ${ctrl.publicBalance.toStringAsFixed(6)}',
        style: _labelStyle,
      ),
      if (!ctrl.isDevnetSync) ...[
        const SizedBox(height: 12),
        Text(
          'The swap pool from the official client lives on devnet. Switch '
          'to devnet in Settings to trade — mainnet funds are never used here.',
          style:
              GoogleFonts.outfit(color: const Color(0xFFFF9F0A), fontSize: 13),
        ),
      ],
      const SizedBox(height: 16),
      CupertinoTextField(
        controller: _amount,
        placeholder: 'Amount in $inSymbol',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 17),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: BoxDecoration(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 10),
      Center(
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => setState(() => _octToToken = !_octToToken),
          child: AnimatedRotation(
            turns: _octToToken ? 0 : 0.5,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            child: const Icon(CupertinoIcons.arrow_up_arrow_down, size: 22),
          ),
        ),
      ),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, animation) =>
            FadeTransition(opacity: animation, child: child),
        child: Text(
          'You receive ≈ ${_fmtRaw(quote.toString(), 6)} $outSymbol',
          key: ValueKey('${quote}_$outSymbol'),
          style: _valueStyle,
          textAlign: TextAlign.center,
        ),
      ),
      const SizedBox(height: 16),
      CupertinoButton.filled(
        onPressed: (_busy || !ctrl.isDevnetSync || inputRaw <= BigInt.zero)
            ? null
            : () async {
                if (!await _confirmWithPin(context,
                    'Swap ${_amount.text} $inSymbol for $outSymbol?')) {
                  return;
                }
                HapticFeedback.mediumImpact();
                setState(() => _busy = true);
                final res = _octToToken
                    ? await ctrl.swapOctToToken(_amount.text.trim())
                    : await ctrl.swapTokenToOct(_amount.text.trim());
                setState(() => _busy = false);
                if (!context.mounted) return;
                final err = ctrl.rpc.rpcError(res);
                _showMessage(
                  context,
                  err != null
                      ? 'Swap failed: $err'
                      : 'Swap submitted: ${ctrl.txHashOf(res) ?? ''}',
                );
                if (err == null) _amount.clear();
              },
        child: _busy
            ? const CupertinoActivityIndicator()
            : Text('Swap $inSymbol → $outSymbol'),
      ),
    ]);
  }

  BigInt _parseRaw(String human) {
    final parts = human.trim().split('.');
    if (parts.isEmpty || parts[0].isEmpty && (parts.length < 2)) {
      return BigInt.zero;
    }
    try {
      final whole = parts[0].isEmpty ? BigInt.zero : BigInt.parse(parts[0]);
      var frac = parts.length > 1 ? parts[1] : '';
      if (frac.length > 6) frac = frac.substring(0, 6);
      frac = frac.padRight(6, '0');
      return whole * BigInt.from(1000000) + BigInt.parse(frac);
    } catch (_) {
      return BigInt.zero;
    }
  }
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
        decoration: BoxDecoration(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      const SizedBox(height: 12),
      CupertinoTextField(
        controller: _amount,
        placeholder: 'Amount in OCT',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 17),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: BoxDecoration(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      const SizedBox(height: 16),
      CupertinoButton.filled(
        onPressed: (_busy || ctrl.isDevnetSync)
            ? null
            : () async {
                if (!await _confirmWithPin(context,
                    'Lock ${_amount.text} OCT for ${_recipient.text.trim()} on Ethereum?')) {
                  return;
                }
                HapticFeedback.mediumImpact();
                setState(() => _busy = true);
                final res = await ctrl.bridgeLockToEth(
                    _recipient.text.trim(), _amount.text.trim());
                setState(() => _busy = false);
                if (!context.mounted) return;
                final err = ctrl.rpc.rpcError(res);
                _showMessage(
                  context,
                  err != null
                      ? 'Bridge failed: $err'
                      : 'OCT locked. Track the claim below — it becomes '
                          'claimable once the bridge header lands on Ethereum.',
                );
                if (err == null) _amount.clear();
              },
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
          decoration: BoxDecoration(
            color: const Color(0xFF2C2C2E),
            borderRadius: BorderRadius.circular(12),
          ),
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
        decoration: BoxDecoration(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      const SizedBox(height: 12),
      CupertinoTextField(
        controller: _address,
        placeholder: 'Octra address (oct…)',
        padding: const EdgeInsets.all(14),
        style: GoogleFonts.outfit(color: Colors.white, fontSize: 15),
        placeholderStyle: GoogleFonts.outfit(color: CupertinoColors.systemGrey),
        decoration: BoxDecoration(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      const SizedBox(height: 12),
      CupertinoButton.filled(
        onPressed: () async {
          await ctrl.addContact(_name.text, _address.text);
          _name.clear();
          _address.clear();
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
