import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../rpc.dart';
import '../wallet.dart';
import 'brand.dart';

/// Developer tools shared by the desktop wallet and OctraStudio:
/// a program console (view/call any circle program or standalone
/// program), a transaction inspector, a PVAC migration checker,
/// and a node panel with endpoint health checks. Everything talks
/// to the node through the wallet's own RPC layer — no extra
/// trust surface.
class DevToolsPage extends StatefulWidget {
  const DevToolsPage({super.key});

  @override
  State<DevToolsPage> createState() => _DevToolsPageState();
}

class _DevToolsPageState extends State<DevToolsPage> {
  int _tab = 0;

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
    final decoded = jsonDecode(_params.text.trim().isEmpty
        ? '[]'
        : _params.text.trim());
    if (decoded is List) return decoded;
    throw StateError('Params must be a JSON array');
  }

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
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Submit program call?'),
        content: Text(
            'Method "$method" on $target will be signed and '
            'submitted on ${_ctrl.isDevnetSync ? 'devnet' : 'mainnet'} '
            'as a real transaction.'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Call'),
            onPressed: () => Navigator.pop(ctx, true),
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

  Widget _field(TextEditingController controller, String placeholder,
      {int maxLines = 1}) {
    return CupertinoTextField(
      controller: controller,
      maxLines: maxLines,
      placeholder: placeholder,
      placeholderStyle: GoogleFonts.outfit(color: Colors.white30, fontSize: 14),
      style: GoogleFonts.outfit(color: Colors.white, fontSize: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
    );
  }

  Widget _primaryButton(String label, VoidCallback? onPressed) {
    return CupertinoButton(
      color: CupertinoColors.systemBlue,
      borderRadius: BorderRadius.circular(12),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      onPressed: onPressed,
      child: Text(label,
          style: GoogleFonts.outfit(
              color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600)),
    );
  }

  Widget _outputBox() {
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CupertinoActivityIndicator(radius: 14)),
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
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: SelectableText(_output,
              style: GoogleFonts.robotoMono(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 12)),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: CupertinoButton(
            padding: const EdgeInsets.only(top: 4),
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: _output)),
            child: const Text('Copy result'),
          ),
        ),
      ],
    );
  }

  Widget _consoleTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSegmentedControl<int>(
          groupValue: _consoleMode,
          onValueChanged: (v) => setState(() => _consoleMode = v),
          children: const {
            0: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text('Circle program')),
            1: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text('Standalone program')),
          },
        ),
        const SizedBox(height: 14),
        _field(_target,
            _consoleMode == 0 ? 'Circle id (oct…)' : 'Program address (oct…)'),
        const SizedBox(height: 10),
        _field(_method, 'Method name'),
        const SizedBox(height: 10),
        _field(_params, 'Params (JSON array)', maxLines: 3),
        const SizedBox(height: 14),
        Row(
          children: [
            _primaryButton('View (read)', _busy ? null : _consoleView),
            const SizedBox(width: 10),
            _primaryButton('Call (submit tx)', _busy ? null : _consoleCall),
          ],
        ),
        _outputBox(),
      ],
    );
  }

  Widget _inspectorTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(_txHash, 'Transaction hash'),
        const SizedBox(height: 14),
        _primaryButton(
            'Inspect',
            _busy
                ? null
                : () {
                    final hash = _txHash.text.trim();
                    if (hash.isEmpty) {
                      setState(() => _output = 'Enter a transaction hash');
                      return;
                    }
                    _run(() => _ctrl.inspectTransaction(hash));
                  }),
        _outputBox(),
      ],
    );
  }

  Widget _migrationTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(_migAddress, 'Address (defaults to the active wallet)'),
        const SizedBox(height: 14),
        _primaryButton(
            'Check migration status',
            _busy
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
                      final plain = <String, dynamic>{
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
                      return plain;
                    });
                  }),
        _outputBox(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      navigationBar: const CupertinoNavigationBar(
        backgroundColor: Brand.bg,
        middle:
            Text('Developer Tools', style: TextStyle(color: Colors.white)),
        previousPageTitle: 'Back',
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            CupertinoSegmentedControl<int>(
              groupValue: _tab,
              onValueChanged: (v) => setState(() {
                _tab = v;
                _output = '';
              }),
              children: const {
                0: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text('Console')),
                1: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text('Tx Inspector')),
                2: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text('Migration')),
                3: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text('Node')),
              },
            ),
            const SizedBox(height: 18),
            if (_tab == 0) _consoleTab(),
            if (_tab == 1) _inspectorTab(),
            if (_tab == 2) _migrationTab(),
            if (_tab == 3) const _NodePanel(),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Network: ${ctrl.isDevnetSync ? 'Devnet' : 'Mainnet'}\n'
          'Current endpoint: $current',
          style: GoogleFonts.outfit(color: Colors.white70, fontSize: 13.5),
        ),
        const SizedBox(height: 14),
        for (final url in _candidates(ctrl))
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: url == current
                    ? CupertinoColors.systemBlue.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(url,
                          style: GoogleFonts.outfit(
                              color: Colors.white, fontSize: 13.5)),
                      Text(_health[url] ?? 'not checked',
                          style: GoogleFonts.outfit(
                              color: Colors.white38, fontSize: 12)),
                    ],
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: _checking ? null : () => _check(url),
                  child: const Text('Check'),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: url == current ? null : () => _use(url),
                  child: Text(url == current ? 'In use' : 'Use'),
                ),
              ],
            ),
          ),
        Text(
          'Any Octra node can serve as the endpoint — a node '
          'address (http://host:8080) or a gateway URL both work. '
          'Custom endpoints can be set in Settings → Network.',
          style: GoogleFonts.outfit(color: Colors.white38, fontSize: 12.5),
        ),
      ],
    );
  }
}
