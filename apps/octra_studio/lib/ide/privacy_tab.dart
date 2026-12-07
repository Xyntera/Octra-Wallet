import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'ide_theme.dart';

/// Privacy — the simple three-card surface from the design:
/// encrypt, decrypt, stealth inbox. All operations run through
/// the wallet core's native PVAC stack, on the profile the
/// network requires (the status bar shows which).
class PrivacyTab extends StatefulWidget {
  const PrivacyTab({super.key});

  @override
  State<PrivacyTab> createState() => _PrivacyTabState();
}

class _PrivacyTabState extends State<PrivacyTab> {
  final _encAmount = TextEditingController();
  final _decAmount = TextEditingController();
  String? _encMsg;
  String? _decMsg;
  String? _stealthMsg;
  bool _busy = false;
  bool _scanning = false;
  List<Map<String, dynamic>> _claims = const [];

  @override
  void dispose() {
    _encAmount.dispose();
    _decAmount.dispose();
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
                width: 38, height: 38,
                decoration: BoxDecoration(
                    color: iconBg, borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Text(title,
                  style: Ide.uiSize(17, color: Colors.white, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Future<void> _runPvac(
      WalletController ctrl, bool encrypt, TextEditingController field,
      void Function(String?) setMsg) async {
    final amount = double.tryParse(field.text.trim());
    if (amount == null || amount <= 0) {
      setMsg('Enter an amount first.');
      return;
    }
    setState(() => _busy = true);
    try {
      final res =
          encrypt ? await ctrl.encryptMoney(amount) : await ctrl.decryptMoney(amount);
      final err = ctrl.rpc.rpcError(res);
      setMsg(err ??
          (encrypt
              ? 'Encrypted. Your private balance updates shortly.'
              : 'Decrypted back to your public balance.'));
      if (err == null) field.clear();
    } catch (e) {
      setMsg('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final watchOnly = ctrl.currentWallet?.watchOnly ?? false;
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Privacy tools',
                style: Ide.uiSize(26, color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                'Encrypt, decrypt and claim stealth transfers — PVAC runs '
                'natively on this device (${ctrl.activePvacProfile} profile on '
                '${ctrl.activeNetworkLabelSync.toLowerCase()}).',
                style: Ide.uiSize(13.5, color: Ide.muted)),
            if (watchOnly) ...[
              const SizedBox(height: 12),
              Text('The active wallet is watch-only — privacy operations are disabled.',
                  style: Ide.uiSize(13, color: Ide.amber)),
            ],
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _card(
                    icon: Icons.lock_outline,
                    iconBg: Ide.accent,
                    title: 'Encrypt balance',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _encAmount,
                          style: Ide.uiSize(13.5),
                          decoration: _field('Amount to encrypt (OCT)'),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: (_busy || watchOnly)
                              ? null
                              : () => _runPvac(ctrl, true, _encAmount,
                                  (m) => setState(() => _encMsg = m)),
                          style: FilledButton.styleFrom(
                              backgroundColor: Ide.accent,
                              padding: const EdgeInsets.symmetric(vertical: 12)),
                          child: const Text('Encrypt now'),
                        ),
                        if (_encMsg != null) ...[
                          const SizedBox(height: 10),
                          Text(_encMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: _card(
                    icon: Icons.lock_open_outlined,
                    iconBg: Ide.violet,
                    title: 'Private balance',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                            'Encrypted ${ctrl.encryptedBalance.toStringAsFixed(2)} OCT',
                            style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _decAmount,
                          style: Ide.uiSize(13.5),
                          decoration: _field('Amount to decrypt (OCT)'),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: (_busy || watchOnly)
                              ? null
                              : () => _runPvac(ctrl, false, _decAmount,
                                  (m) => setState(() => _decMsg = m)),
                          style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12)),
                          child: const Text('Decrypt'),
                        ),
                        if (_decMsg != null) ...[
                          const SizedBox(height: 10),
                          Text(_decMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _card(
              icon: Icons.send_outlined,
              iconBg: const Color(0xFF3A3A6E),
              title: 'Stealth inbox',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      'Scan the chain for stealth transfers addressed to you, '
                      'then claim them into your private balance. Sending a '
                      'stealth transfer lives in the Wallet tab.',
                      style: Ide.uiSize(12.5, color: Ide.faint)),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: (_scanning || watchOnly)
                          ? null
                          : () async {
                              setState(() => _scanning = true);
                              try {
                                final found = await ctrl.scanStealthTransfers();
                                if (!mounted) return;
                                setState(() {
                                  _claims = found;
                                  _stealthMsg = found.isEmpty
                                      ? 'Nothing waiting — the scan found no unclaimed transfers.'
                                      : '${found.length} transfer(s) waiting to claim.';
                                });
                              } catch (e) {
                                if (mounted) setState(() => _stealthMsg = '$e');
                              } finally {
                                if (mounted) setState(() => _scanning = false);
                              }
                            },
                      icon: const Icon(Icons.radar, size: 15),
                      label: Text(_scanning ? 'Scanning…' : 'Scan for transfers'),
                      style: FilledButton.styleFrom(backgroundColor: Ide.accent),
                    ),
                  ),
                  if (_stealthMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(_stealthMsg!, style: Ide.uiSize(12.5, color: Ide.muted)),
                  ],
                  for (final claim in _claims)
                    Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF14141B),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: Ide.lineSoft),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${((int.tryParse(claim['amount_raw']?.toString() ?? '0') ?? 0) / 1000000)} OCT · ${claim['id']?.toString() ?? ''}',
                              style: Ide.monoSize(11.5, color: Ide.muted),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: watchOnly
                                ? null
                                : () async {
                                    final res = await ctrl.claimStealthTransfer(claim);
                                    final err = ctrl.rpc.rpcError(res);
                                    if (!mounted) return;
                                    setState(() {
                                      _stealthMsg = err ?? 'Claimed into your private balance.';
                                      if (err == null) {
                                        _claims = _claims
                                            .where((c) => c['id'] != claim['id'])
                                            .toList();
                                      }
                                    });
                                  },
                            child: const Text('Claim'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
