import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'ide_theme.dart';

/// Chain Tools — the simple two-card surface from the design:
/// Bridge (both directions) and the devnet Swap. The bridge's
/// forward leg locks OCT on Octra; the claim happens in an EVM
/// wallet. Bridge back burns wOCT on Ethereum (calldata prepared
/// here, signed in the user's EVM wallet) and the OCT unlock is
/// tracked automatically.
class ChainToolsTab extends StatefulWidget {
  const ChainToolsTab({super.key});

  @override
  State<ChainToolsTab> createState() => _ChainToolsTabState();
}

class _ChainToolsTabState extends State<ChainToolsTab> {
  bool _back = false; // false: OCT -> wOCT, true: wOCT -> OCT
  final _ethRecipient = TextEditingController();
  final _fwdAmount = TextEditingController();
  final _backRecipient = TextEditingController();
  final _backAmount = TextEditingController();
  final _burnHash = TextEditingController();
  final _swapAmount = TextEditingController();
  String? _fwdMsg;
  String? _backMsg;
  String? _swapMsg;
  bool _busy = false;
  bool _recipientSeeded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<WalletController>().loadBridgeHistory();
    });
  }

  @override
  void dispose() {
    _ethRecipient.dispose();
    _fwdAmount.dispose();
    _backRecipient.dispose();
    _backAmount.dispose();
    _burnHash.dispose();
    _swapAmount.dispose();
    super.dispose();
  }

  static String _fmtRaw(dynamic raw) {
    final v = int.tryParse(raw?.toString() ?? '');
    if (v == null) return '?';
    final whole = v ~/ 1000000;
    final frac = (v % 1000000).toString().padLeft(6, '0').replaceAll(RegExp(r'0+$'), '');
    return frac.isEmpty ? '$whole' : '$whole.$frac';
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

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 12),
        child: Text(t, style: Ide.uiSize(12, color: Ide.muted)),
      );

  Widget _card({required String title, required String sub, required Widget child}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: Ide.side,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Ide.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Ide.uiSize(19, color: Colors.white, weight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(sub, style: Ide.uiSize(12.5, color: Ide.faint)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    if (!_recipientSeeded && ctrl.currentWallet != null) {
      _backRecipient.text = ctrl.currentWallet!.address;
      _recipientSeeded = true;
    }
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Chain Tools',
                style: Ide.uiSize(26, color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Bridge and swap on Octra — simple cards, everything tracked below.',
                style: Ide.uiSize(13.5, color: Ide.muted)),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _bridgeCard(ctrl)),
                const SizedBox(width: 20),
                Expanded(child: _swapCard(ctrl)),
              ],
            ),
            const SizedBox(height: 22),
            _history(ctrl),
          ],
        ),
      ),
    );
  }

  Widget _bridgeCard(WalletController ctrl) {
    return _card(
      title: 'Bridge',
      sub: _back
          ? 'wOCT on Ethereum → OCT on Octra'
          : 'OCT on Octra → wOCT on Ethereum',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Bridge →')),
              ButtonSegment(value: true, label: Text('← Bridge back')),
            ],
            selected: {_back},
            onSelectionChanged: (s) => setState(() => _back = s.first),
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? Ide.accent
                      : const Color(0xFF23232F)),
              foregroundColor: WidgetStateProperty.all(Colors.white),
              textStyle: WidgetStateProperty.all(Ide.uiSize(13)),
            ),
          ),
          if (!_back) ..._forwardForm(ctrl) else ..._backForm(ctrl),
        ],
      ),
    );
  }

  List<Widget> _forwardForm(WalletController ctrl) {
    return [
      _label('Ethereum recipient'),
      TextField(controller: _ethRecipient, style: Ide.monoSize(12.5), decoration: _field('0x…')),
      _label('Amount (OCT)'),
      TextField(controller: _fwdAmount, style: Ide.uiSize(13.5), decoration: _field('0.0')),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _busy
            ? null
            : () async {
                setState(() => _busy = true);
                final res = await ctrl.bridgeLockToEth(
                    _ethRecipient.text, _fwdAmount.text);
                if (!mounted) return;
                setState(() {
                  _busy = false;
                  _fwdMsg = res.statusCode == 0
                      ? res.text
                      : 'Locked. When the entry below shows "claimable", claim the wOCT in your Ethereum wallet.';
                });
              },
        style: FilledButton.styleFrom(backgroundColor: Ide.accent, padding: const EdgeInsets.symmetric(vertical: 13)),
        child: Text(_busy ? 'Locking…' : 'Bridge OCT → wOCT', style: Ide.uiSize(14, color: Colors.white, weight: FontWeight.w600)),
      ),
      if (_fwdMsg != null) ...[
        const SizedBox(height: 10),
        Text(_fwdMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
      ],
    ];
  }

  List<Widget> _backForm(WalletController ctrl) {
    final approve = ctrl.bridgeBackApproveCalldata(_backAmount.text);
    final burn = ctrl.bridgeBackBurnCalldata(_backRecipient.text, _backAmount.text);
    Widget calldata(String title, String data) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: Ide.uiSize(12, color: Ide.muted))),
                if (data.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => Clipboard.setData(ClipboardData(text: data)),
                    icon: const Icon(Icons.copy, size: 13),
                    label: Text('Copy', style: Ide.uiSize(12)),
                  ),
              ],
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF14141B),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Ide.lineSoft),
              ),
              child: SelectableText(
                data.isEmpty ? 'Enter an amount to generate…' : data,
                style: Ide.monoSize(10.5, color: data.isEmpty ? Ide.faint : Ide.muted),
              ),
            ),
          ],
        ),
      );
    }

    return [
      _label('Octra recipient (gets the unlocked OCT)'),
      TextField(
        controller: _backRecipient,
        style: Ide.monoSize(12.5),
        decoration: _field('oct…'),
        onChanged: (_) => setState(() {}),
      ),
      _label('Amount (wOCT)'),
      TextField(
        controller: _backAmount,
        style: Ide.uiSize(13.5),
        decoration: _field('0.0'),
        onChanged: (_) => setState(() {}),
      ),
      calldata('Step 1 — approve: send to the wOCT contract 0x4647…6E80', approve),
      calldata('Step 2 — burn: send to the bridge 0xE7eD…4caE', burn),
      _label('Step 3 — after burning, paste the Ethereum tx hash to track the unlock'),
      Row(
        children: [
          Expanded(
            child: TextField(controller: _burnHash, style: Ide.monoSize(12), decoration: _field('0x…')),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    final err = await ctrl.bridgeBackRecord(
                      burnTxHash: _burnHash.text,
                      recipient: _backRecipient.text,
                      humanAmount: _backAmount.text,
                    );
                    if (!mounted) return;
                    setState(() {
                      _busy = false;
                      _backMsg = err ??
                          'Tracking your burn — the OCT unlock lands automatically (about 2 minutes). Watch it below.';
                      if (err == null) _burnHash.clear();
                    });
                  },
            style: FilledButton.styleFrom(backgroundColor: Ide.accent),
            child: const Text('Track burn'),
          ),
        ],
      ),
      if (_backMsg != null) ...[
        const SizedBox(height: 10),
        Text(_backMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
      ],
      const SizedBox(height: 8),
      Text(
          'The two transactions run in your Ethereum wallet (MetaMask and friends) — '
          'OctraStudio prepares the exact calldata and watches both chains for you.',
          style: Ide.uiSize(12, color: Ide.faint)),
    ];
  }

  Widget _swapCard(WalletController ctrl) {
    final devnet = ctrl.isDevnetSync;
    return _card(
      title: 'Swap',
      sub: devnet ? 'Devnet demo pool · OCT ⇄ tUSD' : 'The demo pool lives on devnet',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label('Amount'),
          TextField(controller: _swapAmount, style: Ide.uiSize(13.5), decoration: _field('0.0')),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: (!devnet || _busy)
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          final res = await ctrl.swapOctToToken(_swapAmount.text);
                          if (!mounted) return;
                          setState(() {
                            _busy = false;
                            _swapMsg = res.statusCode == 0 ? res.text : 'Swap submitted.';
                          });
                        },
                  style: FilledButton.styleFrom(backgroundColor: Ide.accent, padding: const EdgeInsets.symmetric(vertical: 12)),
                  child: const Text('OCT → tUSD'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: (!devnet || _busy)
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          final res = await ctrl.swapTokenToOct(_swapAmount.text);
                          if (!mounted) return;
                          setState(() {
                            _busy = false;
                            _swapMsg = res.statusCode == 0 ? res.text : 'Swap submitted.';
                          });
                        },
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                  child: const Text('tUSD → OCT'),
                ),
              ),
            ],
          ),
          if (!devnet) ...[
            const SizedBox(height: 10),
            Text('Switch to devnet in the status bar to use the swap.',
                style: Ide.uiSize(12.5, color: Ide.amber)),
          ],
          if (_swapMsg != null) ...[
            const SizedBox(height: 10),
            Text(_swapMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
          ],
        ],
      ),
    );
  }

  Widget _history(WalletController ctrl) {
    final entries = ctrl.bridgeHistory;
    if (entries.isEmpty) {
      return Text('No bridge activity yet.', style: Ide.uiSize(12.5, color: Ide.faint));
    }
    Color statusColor(String s) => switch (s) {
          'claimable' || 'unlocked' => Ide.green,
          'failed' => Ide.red,
          _ => Ide.amber,
        };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Bridge activity', style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
        const SizedBox(height: 10),
        for (final e in entries)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Ide.side,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Ide.lineSoft),
            ),
            child: Row(
              children: [
                Icon(
                  e['direction'] == 'e2o' ? Icons.arrow_downward : Icons.arrow_upward,
                  size: 15,
                  color: Ide.accent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${_fmtRaw(e['amount_raw'])} ${e['direction'] == 'e2o' ? 'wOCT → OCT' : 'OCT → wOCT'}'
                    '${e['last_error'] != null ? ' · ${e['last_error']}' : ''}',
                    style: Ide.uiSize(12.5),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(e['status']?.toString() ?? '',
                    style: Ide.uiSize(12, color: statusColor(e['status']?.toString() ?? ''), weight: FontWeight.w600)),
                IconButton(
                  tooltip: 'Refresh status',
                  icon: const Icon(Icons.refresh, size: 15, color: Ide.muted),
                  onPressed: () => e['direction'] == 'e2o'
                      ? ctrl.refreshBridgeBackEntry(e)
                      : ctrl.refreshBridgeEntry(e),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
