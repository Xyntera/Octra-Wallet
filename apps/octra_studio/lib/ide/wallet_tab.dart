import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/models.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'ide_theme.dart';

/// Wallet — the IDE-native wallet view. The workbench used to embed
/// the wallet app's Cupertino home scaffold here, which clashed
/// with the studio's design; this tab speaks the IDE's own language
/// (Ide palette, cards, mono addresses) and drives the same wallet
/// core through WalletController.
class WalletTab extends StatefulWidget {
  const WalletTab({super.key});

  @override
  State<WalletTab> createState() => _WalletTabState();
}

class _WalletTabState extends State<WalletTab> {
  final _to = TextEditingController();
  final _amount = TextEditingController();
  final _message = TextEditingController();
  String? _sendMsg;
  bool _sendError = false;
  bool _sending = false;
  bool _refreshing = false;
  String? _copied;

  @override
  void dispose() {
    _to.dispose();
    _amount.dispose();
    _message.dispose();
    super.dispose();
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

  Widget _card({
    required IconData icon,
    required Color iconBg,
    required String title,
    Widget? trailing,
    required Widget child,
  }) {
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
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                    color: iconBg, borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title,
                    style: Ide.uiSize(17,
                        color: Colors.white, weight: FontWeight.w700)),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: Ide.uiSize(11, color: color, weight: FontWeight.w600)),
        ],
      ),
    );
  }

  static String _short(String address) => address.length <= 20
      ? address
      : '${address.substring(0, 12)}…${address.substring(address.length - 6)}';

  static String _fmt(double v) => v.toStringAsFixed(4);

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _copied = what);
  }

  Future<void> _refresh(WalletController ctrl) async {
    setState(() => _refreshing = true);
    try {
      await ctrl.refresh();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _send(WalletController ctrl) async {
    final to = _to.text.trim();
    final amount = double.tryParse(_amount.text.trim());
    if (to.isEmpty) {
      setState(() {
        _sendMsg = 'Enter a recipient address first.';
        _sendError = true;
      });
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() {
        _sendMsg = 'Enter an amount greater than zero.';
        _sendError = true;
      });
      return;
    }
    setState(() {
      _sending = true;
      _sendMsg = null;
    });
    try {
      final msg = _message.text.trim();
      final res =
          await ctrl.sendTransaction(to, amount, msg.isEmpty ? null : msg);
      final err = ctrl.rpc.rpcError(res);
      if (!mounted) return;
      setState(() {
        _sendError = err != null;
        _sendMsg = err ?? 'Sent $amount OCT to ${_short(to)}.';
      });
      if (err == null) {
        _to.clear();
        _amount.clear();
        _message.clear();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sendError = true;
          _sendMsg = '$e';
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final wallet = ctrl.currentWallet;
    final watchOnly = wallet?.watchOnly ?? false;
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Wallet',
                          style: Ide.uiSize(26,
                              color: Colors.white, weight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(
                          'Accounts, balances and transfers — the wallet core, '
                          'in the studio\u2019s own design.',
                          style: Ide.uiSize(13.5, color: Ide.muted)),
                    ],
                  ),
                ),
                _chip(ctrl.activeNetworkLabelSync,
                    ctrl.isDevnetSync ? Ide.amber : Ide.green),
                const SizedBox(width: 8),
                _chip('PVAC · ${ctrl.activePvacProfile}', Ide.violet),
              ],
            ),
            const SizedBox(height: 24),
            if (wallet == null)
              _card(
                icon: Icons.account_balance_wallet_outlined,
                iconBg: Ide.faint,
                title: 'No wallet yet',
                child: Text(
                    'Create or import a wallet from the startup screen — '
                    'once a wallet exists in the vault it appears here with '
                    'its accounts and balances.',
                    style: Ide.uiSize(13, color: Ide.muted)),
              )
            else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: _accountCard(ctrl, wallet, watchOnly),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 2,
                    child: _receiveCard(ctrl, wallet.address),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: _sendCard(ctrl, watchOnly),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 2,
                    child: _accountsCard(ctrl),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _accountCard(WalletController ctrl, Wallet wallet, bool watchOnly) {
    return _card(
      icon: Icons.account_balance_wallet_outlined,
      iconBg: Ide.accent,
      title: wallet.name,
      trailing: IconButton(
        tooltip: 'Refresh balances',
        onPressed: _refreshing ? null : () => _refresh(ctrl),
        icon: Icon(
          _refreshing ? Icons.hourglass_top : Icons.refresh,
          size: 17,
          color: Ide.muted,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(wallet.address,
                    style: Ide.monoSize(12, color: Ide.muted),
                    overflow: TextOverflow.ellipsis),
              ),
              IconButton(
                tooltip: 'Copy address',
                onPressed: () => _copy(wallet.address, 'Address copied'),
                icon: const Icon(Icons.copy, size: 15, color: Ide.muted),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              if (watchOnly) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Ide.amber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border:
                        Border.all(color: Ide.amber.withValues(alpha: 0.45)),
                  ),
                  child: Text('WATCH-ONLY',
                      style: Ide.uiSize(9.5,
                          color: Ide.amber, weight: FontWeight.w700)),
                ),
              ],
            ],
          ),
          if (_copied == 'Address copied') ...[
            const SizedBox(height: 6),
            Text('Address copied to clipboard.',
                style: Ide.uiSize(11.5, color: Ide.green)),
          ],
          const SizedBox(height: 18),
          Text(_fmt(ctrl.publicBalance),
              style: Ide.uiSize(30, color: Colors.white, weight: FontWeight.w700)),
          Text('OCT · public balance',
              style: Ide.uiSize(12, color: Ide.faint)),
          const SizedBox(height: 14),
          Container(height: 1, color: Ide.lineSoft),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.lock_outline, size: 15, color: Ide.violet),
              const SizedBox(width: 8),
              Text('${_fmt(ctrl.encryptedBalance)} OCT',
                  style: Ide.uiSize(14,
                      color: Colors.white, weight: FontWeight.w600)),
              const SizedBox(width: 8),
              Text('private (encrypted) balance',
                  style: Ide.uiSize(12, color: Ide.faint)),
            ],
          ),
          const SizedBox(height: 6),
          Text('Encrypt, decrypt and stealth tools live in the Privacy tab.',
              style: Ide.uiSize(11.5, color: Ide.faint)),
        ],
      ),
    );
  }

  Widget _receiveCard(WalletController ctrl, String address) {
    return _card(
      icon: Icons.qr_code_2_outlined,
      iconBg: const Color(0xFF3A3A6E),
      title: 'Receive',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Share this address to receive OCT on '
              '${ctrl.activeNetworkLabelSync.toLowerCase()}.',
              style: Ide.uiSize(12.5, color: Ide.faint)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF14141B),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Ide.lineSoft),
            ),
            child: SelectableText(address, style: Ide.monoSize(11.5, color: Ide.muted)),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _copy(address, 'Receive address copied'),
            icon: const Icon(Icons.copy, size: 14),
            label: Text(
                _copied == 'Receive address copied' ? 'Copied ✓' : 'Copy address'),
            style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 11)),
          ),
          const SizedBox(height: 10),
          Text('Explorer: ${ctrl.explorerBaseUrlSync}',
              style: Ide.monoSize(10.5, color: Ide.faint)),
        ],
      ),
    );
  }

  Widget _sendCard(WalletController ctrl, bool watchOnly) {
    return _card(
      icon: Icons.send_outlined,
      iconBg: Ide.violet,
      title: 'Send OCT',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (watchOnly) ...[
            Text('The active wallet is watch-only — sending is disabled.',
                style: Ide.uiSize(12.5, color: Ide.amber)),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _to,
            style: Ide.monoSize(12.5),
            decoration: _field('Recipient address (oct…)'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amount,
            style: Ide.uiSize(13.5),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: _field('Amount (OCT)'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _message,
            style: Ide.uiSize(13.5),
            decoration: _field('Message (optional)'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                (_sending || watchOnly) ? null : () => _send(ctrl),
            style: FilledButton.styleFrom(
                backgroundColor: Ide.accent,
                padding: const EdgeInsets.symmetric(vertical: 12)),
            child: Text(_sending ? 'Sending…' : 'Send'),
          ),
          if (_sendMsg != null) ...[
            const SizedBox(height: 10),
            Text(_sendMsg!,
                style: Ide.uiSize(12.5,
                    color: _sendError ? Ide.red : Ide.green)),
          ],
        ],
      ),
    );
  }

  Widget _accountsCard(WalletController ctrl) {
    return _card(
      icon: Icons.people_outline,
      iconBg: Ide.accent,
      title: 'Accounts',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final w in ctrl.wallets)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: ctrl.currentWallet?.address == w.address
                    ? Ide.selection
                    : const Color(0xFF14141B),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: Ide.lineSoft),
              ),
              child: ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 13,
                  backgroundColor: Ide.violet.withValues(alpha: 0.35),
                  child: Text(
                      (w.name.isNotEmpty ? w.name[0] : 'W').toUpperCase(),
                      style: Ide.uiSize(11, color: Colors.white)),
                ),
                title: Text(w.name, style: Ide.uiSize(13)),
                subtitle: Text(_short(w.address),
                    style: Ide.monoSize(10.5, color: Ide.faint)),
                trailing: w.watchOnly
                    ? Text('WATCH',
                        style: Ide.uiSize(9.5, color: Ide.amber))
                    : (ctrl.currentWallet?.address == w.address
                        ? const Icon(Icons.check, size: 15, color: Ide.green)
                        : null),
                onTap: () => ctrl.selectWallet(w),
              ),
            ),
          if (ctrl.wallets.isEmpty)
            Text('No accounts in the vault yet.',
                style: Ide.uiSize(12.5, color: Ide.faint)),
        ],
      ),
    );
  }
}
