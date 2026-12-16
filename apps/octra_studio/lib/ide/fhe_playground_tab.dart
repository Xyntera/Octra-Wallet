import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'fhe_inspect.dart';
import 'ide_state.dart';
import 'ide_theme.dart';

/// FHE playground — read-only exploration of Octra's private
/// (PVAC/FHE) layer: node + profile status, any account's key
/// class / registered PVAC key / encrypted cipher presence, and
/// live recommended fees. Nothing here signs or submits: the
/// operations that move value (encrypt, decrypt, private send,
/// key_switch) live in the Privacy tab behind the wallet's
/// existing flows, and this panel links there instead of
/// duplicating them.
class FhePlaygroundTab extends StatefulWidget {
  final IdeController ide;
  const FhePlaygroundTab({super.key, required this.ide});

  @override
  State<FhePlaygroundTab> createState() => _FhePlaygroundTabState();
}

class _FhePlaygroundTabState extends State<FhePlaygroundTab> {
  final _address = TextEditingController();
  bool _busy = false;
  String? _error;
  List<FheRow> _nodeRows = const [];
  List<FheRow> _accountRows = const [];
  Map<String, String> _fees = const {};

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _refresh(WalletController ctrl) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      Map<String, dynamic>? status;
      Map<String, dynamic>? runtime;
      try {
        status = await ctrl.nodeStatus();
      } catch (_) {}
      try {
        final res = await ctrl.rpc.rpcCall('octra_runtimeVersion', []);
        final err = ctrl.rpc.rpcError(res);
        final result = ctrl.rpc.rpcResult(res);
        if (err == null && result is Map) {
          runtime = Map<String, dynamic>.from(result);
        }
      } catch (_) {}

      final fees = <String, String>{};
      for (final op in ['encrypt', 'decrypt', 'key_switch']) {
        try {
          fees[op] = feeLabel(await ctrl.recommendedFee(op));
        } catch (_) {
          fees[op] = 'not reported';
        }
      }

      final address = _address.text.trim().isEmpty
          ? (ctrl.currentWallet?.address ?? '')
          : _address.text.trim();
      final account = <FheRow>[];
      if (address.isNotEmpty) {
        account.add(('Address', address));
        try {
          final bn = await ctrl.rpc.getBalanceAndNonce(address);
          account.add(('Public balance', '${bn['balance']} OCT'));
          account.add(('Nonce', '${bn['nonce']}'));
        } catch (e) {
          account.add(('Public balance', 'unavailable ($e)'));
        }
        try {
          account.addAll(migrationRows(await ctrl.pvacMigrationStatus(address)));
        } catch (e) {
          account.add(('Migration status', 'unavailable ($e)'));
        }
        try {
          account.addAll(pubkeyRows(await ctrl.rpc.getPvacPubkeyRpc(address)));
        } catch (e) {
          account.add(('PVAC public key', 'unavailable ($e)'));
        }
        try {
          account.addAll(
              cipherRows(await ctrl.rpc.getEncryptedCipherRpc(address)));
        } catch (e) {
          account.add(('Encrypted cipher', 'unavailable ($e)'));
        }
      }

      if (!mounted) return;
      setState(() {
        _nodeRows = nodeRows(
          status: status,
          runtime: runtime,
          walletProfile: ctrl.activePvacProfile,
        );
        _accountRows = account;
        _fees = fees;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(String title, IconData icon, List<Widget> children) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      margin: const EdgeInsets.only(bottom: 18),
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
              Icon(icon, size: 19, color: Ide.accent),
              const SizedBox(width: 10),
              Text(title,
                  style: Ide.uiSize(16,
                      color: Ide.bright, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }

  Widget _rows(List<FheRow> rows) {
    if (rows.isEmpty) {
      return Text('Press Refresh to read from the node.',
          style: Ide.uiSize(12.5, color: Ide.faint));
    }
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 210,
                  child: Text(label,
                      style: Ide.uiSize(12.5, color: Ide.muted)),
                ),
                Expanded(
                  child: SelectableText(value,
                      style: Ide.monoSize(12.5, color: Ide.text)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final wallet = ctrl.currentWallet;
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('FHE Playground',
                  style: Ide.uiSize(26,
                      color: Ide.bright, weight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                  'Explore Octra\'s private layer (PVAC) read-only: '
                  'which profile the node expects, what key class an '
                  'account is on, whether its encrypted cipher exists, '
                  'and what private operations cost right now. '
                  'Nothing on this page signs or submits a transaction.',
                  style: Ide.uiSize(13, color: Ide.muted)),
              const SizedBox(height: 20),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _refresh(ctrl),
                    icon: _busy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 15),
                    label: Text(_busy ? 'Reading…' : 'Refresh from node'),
                  ),
                  const SizedBox(width: 12),
                  Text(
                      '${ctrl.activeNetworkLabelSync} · ${ctrl.rpcBaseUrlSync}',
                      style: Ide.monoSize(11.5, color: Ide.faint)),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: Ide.uiSize(12.5, color: Ide.red)),
              ],
              const SizedBox(height: 22),
              _card('Node & PVAC profile', Icons.dns_outlined, [
                _rows(_nodeRows),
                const SizedBox(height: 8),
                Text(
                    'The wallet picks its PVAC profile by network '
                    '(legacy on mainnet, extended on devnet). If the '
                    'node reports a newer runtime than the profile '
                    'expects, private setup can fail until routing '
                    'catches up — this card is where you see that.',
                    style: Ide.uiSize(12, color: Ide.faint)),
              ]),
              _card('Account inspector', Icons.person_search_outlined, [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _address,
                        style: Ide.monoSize(12.5),
                        decoration: InputDecoration(
                          hintText: wallet == null
                              ? 'oct… address to inspect'
                              : 'oct… (empty = your wallet ${wallet.address.substring(0, 12)}…)',
                          hintStyle: Ide.monoSize(12.5, color: Ide.faint),
                        ),
                        onSubmitted: (_) => _refresh(ctrl),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _refresh(ctrl),
                      child: const Text('Inspect'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _rows(_accountRows),
              ]),
              _card('Your private balance', Icons.lock_outline, [
                if (wallet == null)
                  Text('No wallet loaded.',
                      style: Ide.uiSize(12.5, color: Ide.faint))
                else ...[
                  _rows([
                    ('Wallet', wallet.address),
                    ('PVAC key state',
                        ctrl.pvacKeyStateIsCurrent
                            ? ctrl.pvacKeyState
                            : 'unknown (not probed yet)'),
                    (
                      'Encrypted balance',
                      ctrl.hideBalancesSync
                          ? '•••••• OCT (hidden)'
                          : '${ctrl.encryptedBalance} OCT'
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Text(
                      'Decrypted locally by the wallet core for the '
                      'unlocked owner only; the chain stores a cipher.',
                      style: Ide.uiSize(12, color: Ide.faint)),
                ],
              ]),
              _card('Private operation fees', Icons.toll_outlined, [
                _rows([
                  for (final e in _fees.entries) (e.key, e.value),
                ]),
              ]),
              _card('What needs signing', Icons.draw_outlined, [
                Text(
                    'Encrypt, decrypt, private send and key_switch '
                    'registration are real transactions. They are not '
                    'duplicated here — they run through the Privacy '
                    'tab\'s existing wallet flows. Cipher-proof '
                    'migration for legacy accounts is not implemented '
                    'in the wallet yet; the account inspector above '
                    'shows whether an account needs it.',
                    style: Ide.uiSize(12.5, color: Ide.muted)),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () =>
                      widget.ide.openTab(const IdeTab.special('privacy')),
                  icon: const Icon(Icons.shield_outlined, size: 15),
                  label: const Text('Open Privacy tools'),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
