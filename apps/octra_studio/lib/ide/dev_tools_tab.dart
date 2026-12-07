import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/rpc.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'ide_theme.dart';

/// Developer Tools, OctraStudio-native: a program console (view /
/// call any circle program or standalone program), a transaction
/// inspector, a PVAC migration checker, and a node panel with
/// endpoint health checks. Same feature set as the wallet's
/// DevToolsPage, rebuilt in the workbench design language —
/// everything talks to the node through the wallet's own RPC
/// layer, no extra trust surface.
class DevToolsTab extends StatefulWidget {
  const DevToolsTab({super.key});

  @override
  State<DevToolsTab> createState() => _DevToolsTabState();
}

class _DevToolsTabState extends State<DevToolsTab> {
  int _section = 0; // 0 console, 1 inspector, 2 migration, 3 node

  // Console state
  int _consoleMode = 0; // 0 = circle, 1 = program
  final _target = TextEditingController();
  final _method = TextEditingController();
  final _params = TextEditingController(text: '[]');

  // Inspector / migration state
  final _txHash = TextEditingController();
  final _migAddress = TextEditingController();

  bool _busy = false;
  String _output = '';

  @override
  void dispose() {
    _target.dispose();
    _method.dispose();
    _params.dispose();
    _txHash.dispose();
    _migAddress.dispose();
    super.dispose();
  }

  WalletController get _ctrl => context.read<WalletController>();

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

  Widget _card({
    required IconData icon,
    required Color iconBg,
    required String title,
    required String sub,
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: Ide.uiSize(17,
                            color: Colors.white, weight: FontWeight.w700)),
                    Text(sub, style: Ide.uiSize(12.5, color: Ide.faint)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Future<void> _run(Future<dynamic> Function() task) async {
    setState(() {
      _busy = true;
      _output = '';
    });
    try {
      final result = await task();
      if (!mounted) return;
      setState(() => _output = _pretty(result));
    } catch (e) {
      if (!mounted) return;
      setState(() => _output = 'Error: ${e.toString()}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _pretty(dynamic value) {
    if (value == null) return 'null';
    if (value is RpcResponse) {
      final err = _ctrl.rpc.rpcError(value);
      if (err != null) return 'Error: $err';
      return _pretty(_ctrl.rpc.rpcResult(value));
    }
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } catch (_) {
      return value.toString();
    }
  }

  List<dynamic> _paramsList() {
    final decoded =
        jsonDecode(_params.text.trim().isEmpty ? '[]' : _params.text.trim());
    if (decoded is List) return decoded;
    throw StateError('Params must be a JSON array');
  }

  // ── console ──────────────────────────────────────────────────

  Future<void> _consoleView() async {
    final target = _target.text.trim();
    final method = _method.text.trim();
    if (target.isEmpty || method.isEmpty) {
      setState(() => _output = 'Enter a target and a method');
      return;
    }
    await _run(() async {
      if (_consoleMode == 0) {
        return _ctrl.viewCircleProgram(target, method, _params.text.trim());
      }
      return _ctrl.viewProgram(target, method, _paramsList());
    });
  }

  Future<void> _consoleCall() async {
    final target = _target.text.trim();
    final method = _method.text.trim();
    if (target.isEmpty || method.isEmpty) {
      setState(() => _output = 'Enter a target and a method');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.side,
        title: Text('Submit program call?',
            style:
                Ide.uiSize(16, color: Colors.white, weight: FontWeight.w600)),
        content: Text(
            'Method "$method" on $target will be signed and '
            'submitted on ${_ctrl.isDevnetSync ? 'devnet' : 'mainnet'} '
            'as a real transaction.',
            style: Ide.uiSize(13.5, color: Ide.muted)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Ide.accent),
            child: const Text('Call'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      if (_consoleMode == 0) {
        return _ctrl.callCircleProgram(
          circleId: target,
          method: method,
          params: _paramsList(),
          paramsRaw: _params.text.trim(),
        );
      }
      return _ctrl.callProgram(
        address: target,
        method: method,
        params: _paramsList(),
        paramsRaw: _params.text.trim(),
      );
    });
  }

  Widget _outputBox() {
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
            child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (_output.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF14141B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Ide.lineSoft),
          ),
          child: SelectableText(_output,
              style: Ide.monoSize(12, color: Ide.muted)),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: _output)),
            icon: const Icon(Icons.copy, size: 13),
            label: Text('Copy result', style: Ide.uiSize(12.5)),
          ),
        ),
      ],
    );
  }

  Widget _consoleCard() {
    return _card(
      icon: Icons.terminal,
      iconBg: Ide.accent,
      title: 'Program console',
      sub: 'View (read-only) or call (signed transaction) any program.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Circle program')),
              ButtonSegment(value: 1, label: Text('Standalone program')),
            ],
            selected: {_consoleMode},
            onSelectionChanged: (s) => setState(() => _consoleMode = s.first),
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? Ide.accent
                      : const Color(0xFF23232F)),
              foregroundColor: WidgetStateProperty.all(Colors.white),
              textStyle: WidgetStateProperty.all(Ide.uiSize(13)),
            ),
          ),
          _label(_consoleMode == 0 ? 'Circle id' : 'Program address'),
          TextField(
            controller: _target,
            style: Ide.monoSize(12.5),
            decoration:
                _field(_consoleMode == 0 ? 'oct… (circle id)' : 'oct…'),
          ),
          _label('Method name'),
          TextField(
            controller: _method,
            style: Ide.uiSize(13.5),
            decoration: _field('Method name'),
          ),
          _label('Params (JSON array)'),
          TextField(
            controller: _params,
            style: Ide.monoSize(12.5),
            decoration: _field('[]'),
            maxLines: 3,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              FilledButton(
                onPressed: _busy ? null : _consoleView,
                style: FilledButton.styleFrom(
                    backgroundColor: Ide.accent,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12)),
                child: const Text('View (read)'),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _busy ? null : _consoleCall,
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12)),
                child: const Text('Call (submit tx)'),
              ),
            ],
          ),
          _outputBox(),
        ],
      ),
    );
  }

  Widget _inspectorCard() {
    return _card(
      icon: Icons.receipt_long_outlined,
      iconBg: Ide.violet,
      title: 'Transaction inspector',
      sub: 'The confirmed transaction for a hash, straight from the node.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label('Transaction hash'),
          TextField(
            controller: _txHash,
            style: Ide.monoSize(12.5),
            decoration: _field('Transaction hash'),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _busy
                  ? null
                  : () {
                      final hash = _txHash.text.trim();
                      if (hash.isEmpty) {
                        setState(() => _output = 'Enter a transaction hash');
                        return;
                      }
                      _run(() => _ctrl.inspectTransaction(hash));
                    },
              style: FilledButton.styleFrom(
                  backgroundColor: Ide.accent,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              child: const Text('Inspect'),
            ),
          ),
          _outputBox(),
        ],
      ),
    );
  }

  Widget _migrationCard() {
    return _card(
      icon: Icons.key_outlined,
      iconBg: const Color(0xFF3A3A6E),
      title: 'PVAC migration checker',
      sub: 'Which key class an address is on, and which migration '
          'route is open to it.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label('Address'),
          TextField(
            controller: _migAddress,
            style: Ide.monoSize(12.5),
            decoration: _field('Address (defaults to the active wallet)'),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _busy
                  ? null
                  : () {
                      final address = _migAddress.text.trim().isEmpty
                          ? (_ctrl.currentWallet?.address ?? '')
                          : _migAddress.text.trim();
                      if (address.isEmpty) {
                        setState(() => _output = 'Enter an address');
                        return;
                      }
                      _run(() async {
                        final status =
                            await _ctrl.pvacMigrationStatus(address);
                        return <String, dynamic>{
                          'route': status['migration_route'],
                          'key_class': status['key_class'],
                          'target_key_class': status['target_key_class'],
                          'cipher_class': status['cipher_class'],
                          'can_key_switch': status['can_key_switch'],
                          'can_cipher_proof_migrate':
                              status['can_cipher_proof_migrate'],
                          'reason': status['reason'],
                          'full_status': status,
                        };
                      });
                    },
              style: FilledButton.styleFrom(
                  backgroundColor: Ide.accent,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
              child: const Text('Check migration status'),
            ),
          ),
          _outputBox(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<WalletController>();
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Developer Tools',
                style: Ide.uiSize(26,
                    color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                'Program console, transaction inspector, PVAC migration '
                'checker and the node panel — through the wallet\'s own '
                'RPC layer.',
                style: Ide.uiSize(13.5, color: Ide.muted)),
            const SizedBox(height: 24),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Console')),
                ButtonSegment(value: 1, label: Text('Tx Inspector')),
                ButtonSegment(value: 2, label: Text('Migration')),
                ButtonSegment(value: 3, label: Text('Node')),
              ],
              selected: {_section},
              onSelectionChanged: (s) => setState(() {
                _section = s.first;
                _output = '';
              }),
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected)
                        ? Ide.accent
                        : const Color(0xFF23232F)),
                foregroundColor: WidgetStateProperty.all(Colors.white),
                textStyle: WidgetStateProperty.all(Ide.uiSize(13)),
              ),
            ),
            const SizedBox(height: 20),
            if (_section == 0) _consoleCard(),
            if (_section == 1) _inspectorCard(),
            if (_section == 2) _migrationCard(),
            if (_section == 3) const _NodePanel(),
          ],
        ),
      ),
    );
  }
}

/// Node panel: current endpoint status plus health checks for
/// known endpoints, with one-tap switching. Checking builds a
/// throwaway client per candidate; switching goes through the
/// wallet's normal network-profile setter.
class _NodePanel extends StatefulWidget {
  const _NodePanel();

  @override
  State<_NodePanel> createState() => _NodePanelState();
}

class _NodePanelState extends State<_NodePanel> {
  final Map<String, String> _health = {};
  bool _checking = false;

  List<String> _candidates(WalletController ctrl) {
    if (ctrl.isDevnetSync) {
      return [
        'https://devnet.octrascan.io',
        'http://178.63.189.154:8080',
        'http://78.47.214.204:8080',
      ];
    }
    return ['https://octra.network'];
  }

  Future<void> _check(String url) async {
    setState(() {
      _checking = true;
      _health[url] = 'checking…';
    });
    final client = RpcClient(baseUrl: url);
    final sw = Stopwatch()..start();
    try {
      final res = await client.rpcCall('node_status', []);
      sw.stop();
      final err = client.rpcError(res);
      if (!mounted) return;
      setState(() => _health[url] =
          err != null ? 'unreachable' : 'ok · ${sw.elapsedMilliseconds} ms');
    } catch (_) {
      if (!mounted) return;
      setState(() => _health[url] = 'unreachable');
    } finally {
      client.close();
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _use(String url) async {
    final ctrl = context.read<WalletController>();
    await ctrl.setNetworkProfile(
      ctrl.isDevnetSync ? 'devnet' : 'mainnet',
      rpcUrl: url,
      explorerUrl: ctrl.isDevnetSync
          ? ctrl.devnetExplorerBaseUrlSync
          : ctrl.mainnetExplorerBaseUrlSync,
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    final current = ctrl.rpcBaseUrlSync;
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
                    color: Ide.green.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.dns_outlined,
                    size: 19, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Text('Node endpoint',
                  style: Ide.uiSize(17,
                      color: Colors.white, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Network: ${ctrl.isDevnetSync ? 'Devnet' : 'Mainnet'}\n'
            'Current endpoint: $current',
            style: Ide.uiSize(13.5, color: Ide.muted),
          ),
          const SizedBox(height: 14),
          for (final url in _candidates(ctrl))
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF14141B),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: url == current ? Ide.accent : Ide.lineSoft,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(url, style: Ide.monoSize(12.5)),
                        const SizedBox(height: 2),
                        Text(_health[url] ?? 'not checked',
                            style:
                                Ide.uiSize(12, color: _healthColor(url))),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _checking ? null : () => _check(url),
                    child: Text('Check', style: Ide.uiSize(12.5)),
                  ),
                  TextButton(
                    onPressed: url == current ? null : () => _use(url),
                    child: Text(url == current ? 'In use' : 'Use',
                        style: Ide.uiSize(12.5,
                            color: url == current ? Ide.faint : Ide.accent)),
                  ),
                ],
              ),
            ),
          Text(
            'Any Octra node can serve as the endpoint — a node '
            'address (http://host:8080) or a gateway URL both work. '
            'Custom endpoints can be set in Settings → Network.',
            style: Ide.uiSize(12.5, color: Ide.faint),
          ),
        ],
      ),
    );
  }

  Color _healthColor(String url) {
    final h = _health[url] ?? '';
    if (h.startsWith('ok')) return Ide.green;
    if (h == 'unreachable') return Ide.red;
    if (h == 'checking…') return Ide.amber;
    return Ide.faint;
  }
}
