import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:ouqro_wallet/rpc.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'ide_state.dart';

/// The agentic layer of OctraStudio — exactly how agent tools
/// work in tools like Claude Code:
///
/// - The AI (built-in chat, or an external agent over the Studio
///   Bridge) calls named **tools** with structured arguments.
/// - Every tool is classified: reads and project edits run
///   automatically; anything that signs, spends, deploys,
///   publishes or moves funds is **approval-gated** — an approval
///   card appears in the AI view and the agent waits for the
///   human's Approve / Deny. A denial comes back to the agent as
///   the tool result, so it can adapt.
/// - The trust mode sets the default: ask for signing actions
///   (default), ask for everything, or full auto.
enum AgentPermission { auto, ask }

enum TrustMode { askSigning, askAll, fullAuto }

class AgentApproval {
  final String id;
  final String tool;
  final String summary;
  final bool external;
  final Completer<bool> _completer = Completer<bool>();
  AgentApproval(
      {required this.id,
      required this.tool,
      required this.summary,
      required this.external});

  Future<bool> get decision => _completer.future;
  void resolve(bool ok) {
    if (!_completer.isCompleted) _completer.complete(ok);
  }
}

class AgentToolDef {
  final String name;
  final String description;
  final Map<String, dynamic> schema;
  final AgentPermission permission;
  final Future<String> Function(Map<String, dynamic> args) run;
  const AgentToolDef(
      this.name, this.description, this.schema, this.permission, this.run);
}

class AgentEngine extends ChangeNotifier {
  final IdeController ide;
  final WalletController Function() ctrlOf;

  TrustMode trustMode = TrustMode.askSigning;
  final List<AgentApproval> pending = [];
  int _seq = 0;
  List<Map<String, dynamic>> _lastClaims = const [];

  AgentEngine({required this.ide, required this.ctrlOf});

  WalletController get _ctrl => ctrlOf();

  bool _needsAsk(AgentToolDef t) => switch (trustMode) {
        TrustMode.fullAuto => false,
        TrustMode.askAll => true,
        TrustMode.askSigning => t.permission == AgentPermission.ask,
      };

  /// Invoke a tool by name — the single entry point for the
  /// built-in chat and the Studio Bridge alike.
  Future<String> invoke(String name, Map<String, dynamic> args,
      {bool external = false}) async {
    final tool = tools.where((t) => t.name == name).firstOrNull;
    if (tool == null) return 'error: unknown tool "$name"';
    if (_needsAsk(tool)) {
      final approval = AgentApproval(
        id: '${++_seq}',
        tool: name,
        summary: summarize(name, args),
        external: external,
      );
      pending.add(approval);
      notifyListeners();
      ide.log('AI',
          'Approval requested: ${approval.summary}${external ? ' (external agent)' : ''}');
      final ok = await approval.decision;
      pending.remove(approval);
      notifyListeners();
      if (!ok) {
        ide.log('AI', 'Denied by user: ${approval.summary}');
        return 'denied: the user declined this action in OctraStudio. '
            'Do not retry it unchanged — ask what they want instead.';
      }
    }
    try {
      final out = await tool.run(args);
      ide.log('AI',
          'Tool $name → ${out.length > 160 ? '${out.substring(0, 160)}…' : out}');
      return out;
    } catch (e) {
      return 'error: $e';
    }
  }

  void resolveApproval(AgentApproval approval, bool ok) =>
      approval.resolve(ok);

  void setTrustMode(TrustMode mode) {
    trustMode = mode;
    notifyListeners();
  }

  /// Human-readable one-liner for approval cards and logs.
  String summarize(String name, Map<String, dynamic> a) {
    String s(Object? v) => v?.toString() ?? '?';
    return switch (name) {
      'deploy_program' => 'Deploy the compiled program'
          '${a['params'] != null ? ' with params ${s(a['params'])}' : ''} '
          'on ${_ctrl.activeNetworkLabelSync}',
      'send_oct' => 'Send ${s(a['amount'])} OCT to ${s(a['to'])}',
      'network_switch' => 'Switch the studio to ${s(a['network'])}',
      'bridge_lock' =>
        'Bridge ${s(a['amount'])} OCT → wOCT for ${s(a['eth_recipient'])}',
      'swap' =>
        'Swap ${s(a['amount'])} ${a['direction'] == 'token_to_oct' ? 'tUSD → OCT' : 'OCT → tUSD'} (devnet)',
      'privacy_encrypt' => 'Encrypt ${s(a['amount'])} OCT (PVAC)',
      'privacy_decrypt' => 'Decrypt ${s(a['amount'])} OCT (PVAC)',
      'stealth_claim' => 'Claim stealth transfer ${s(a['id'])}',
      'project_delete_file' => 'Delete project file ${s(a['path'])}',
      _ => name,
    };
  }

  static Map<String, dynamic> _obj(Map<String, dynamic> props,
          [List<String> required = const []]) =>
      {
        'type': 'object',
        'properties': props,
        'required': required,
      };
  static Map<String, dynamic> _str(String desc) =>
      {'type': 'string', 'description': desc};
  static Map<String, dynamic> _num(String desc) =>
      {'type': 'number', 'description': desc};

  String _res(RpcResponse r, String okText) {
    final err = _ctrl.rpc.rpcError(r);
    return err ?? okText;
  }

  late final List<AgentToolDef> tools = [
    AgentToolDef(
      'project_read',
      'Read the open project: name, main file and every source file.',
      _obj({}),
      AgentPermission.auto,
      (_) async => jsonEncode({
        'name': ide.projectName,
        'main': ide.mainPath,
        'files': ide.compilableFiles(),
      }),
    ),
    AgentToolDef(
      'project_write_file',
      'Create or replace a project file with the given complete content, and open it.',
      _obj({'path': _str('File path, e.g. main.aml'), 'content': _str('Complete file content')},
          ['path', 'content']),
      AgentPermission.auto,
      (a) async {
        ide.applyAiFile(a['path'].toString(), a['content'].toString());
        return 'written ${a['path']}';
      },
    ),
    AgentToolDef(
      'project_delete_file',
      'Delete a file from the project.',
      _obj({'path': _str('File path')}, ['path']),
      AgentPermission.ask,
      (a) async {
        ide.deleteFile(a['path'].toString());
        return 'deleted ${a['path']}';
      },
    ),
    AgentToolDef(
      'project_load_template',
      'Replace the project with a bundled template: token, vault, escrow, multisig, amm, empty.',
      _obj({'name': _str('Template name')}, ['name']),
      AgentPermission.auto,
      (a) async {
        await ide.loadTemplate(a['name'].toString());
        return 'template ${a['name']} loaded';
      },
    ),
    AgentToolDef(
      'project_save',
      'Save the project to ~/OctraStudioProjects.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        ide.saveProject();
        return 'saved';
      },
    ),
    AgentToolDef(
      'compile',
      'Compile the project through the Octra node. Returns size/instructions or the problems.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        await ide.compile(_ctrl);
        if (ide.compileResult != null && ide.problems.isEmpty) {
          return 'compiled OK: ${ide.compileResult!['size']} bytes, '
              '${ide.compileResult!['instructions']} instructions';
        }
        return 'compile problems:\n${ide.problems.join('\n')}';
      },
    ),
    AgentToolDef(
      'deploy_program',
      'Deploy the last compiled program (compiles first if needed). Costs the deploy fee. Approval-gated.',
      _obj({'params': _str('Optional constructor params as JSON')}),
      AgentPermission.ask,
      (a) async {
        if (ide.compileResult == null) await ide.compile(_ctrl);
        if (ide.compileResult == null) {
          return 'cannot deploy: compile failed — ${ide.problems.join('; ')}';
        }
        await ide.deploy(_ctrl, params: a['params']?.toString());
        return ide.deployedAddress != null
            ? 'deployed at ${ide.deployedAddress}'
            : 'deploy submitted; see the Deploy output channel for the result';
      },
    ),
    AgentToolDef(
      'program_load',
      'Load a deployed program (info + storage) into the Inspector.',
      _obj({'address': _str('Program address (oct…)')}, ['address']),
      AgentPermission.auto,
      (a) async {
        await ide.loadProgram(_ctrl, a['address'].toString());
        final p = ide.loadedProgram;
        if (p == null) return 'no result';
        final s = jsonEncode(p);
        return s.length > 3000 ? '${s.substring(0, 3000)}…' : s;
      },
    ),
    AgentToolDef(
      'program_verify',
      'Verify the current project source against a deployed program (compiles, then compares code/hash).',
      _obj({'address': _str('Program address (oct…)')}, ['address']),
      AgentPermission.auto,
      (a) async {
        await ide.verifyProgram(_ctrl, a['address'].toString());
        return ide.verifyVerdict ?? 'no verdict';
      },
    ),
    AgentToolDef(
      'node_status',
      'Current node status (epoch, version, peers) for the active network.',
      _obj({}),
      AgentPermission.auto,
      (_) async => jsonEncode(await _ctrl.nodeStatus()),
    ),
    AgentToolDef(
      'wallet_info',
      'The active wallet: address, network, public + encrypted balances, PVAC profile, watch-only state.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        final w = _ctrl.currentWallet;
        if (w == null) return 'no wallet unlocked';
        final bn = await _ctrl.rpc.getBalanceAndNonce(w.address);
        return jsonEncode({
          'address': w.address,
          'network': _ctrl.activeNetworkLabelSync,
          'public_balance_oct': bn['balance'],
          'encrypted_balance_oct': _ctrl.encryptedBalance,
          'pvac_profile': _ctrl.activePvacProfile,
          'watch_only': w.watchOnly,
        });
      },
    ),
    AgentToolDef(
      'network_switch',
      'Switch the whole studio between devnet and mainnet. Approval-gated.',
      _obj({'network': _str('devnet or mainnet')}, ['network']),
      AgentPermission.ask,
      (a) async {
        final devnet = a['network'].toString() == 'devnet';
        if (devnet) {
          await _ctrl.setNetworkProfile('devnet',
              rpcUrl: _ctrl.devnetRpcBaseUrlSync,
              explorerUrl: _ctrl.devnetExplorerBaseUrlSync);
        } else {
          await _ctrl.setNetworkProfile('mainnet',
              rpcUrl: _ctrl.mainnetRpcBaseUrlSync,
              explorerUrl: _ctrl.mainnetExplorerBaseUrlSync);
        }
        return 'now on ${_ctrl.activeNetworkLabelSync}';
      },
    ),
    AgentToolDef(
      'open_view',
      'Open a studio view: welcome, circle-studio, circle-manager, dev-tools, chain-tools, privacy, docs, ai, wallet.',
      _obj({'view': _str('View id')}, ['view']),
      AgentPermission.auto,
      (a) async {
        const known = {
          'welcome', 'circle-studio', 'circle-manager', 'dev-tools',
          'chain-tools', 'privacy', 'docs', 'ai', 'wallet',
        };
        final v = a['view'].toString();
        if (!known.contains(v)) return 'error: unknown view "$v"';
        ide.openTab(IdeTab.special(v));
        return 'opened $v';
      },
    ),
    AgentToolDef(
      'send_oct',
      'Send a public OCT transfer from the active wallet. Approval-gated.',
      _obj({
        'to': _str('Recipient Octra address'),
        'amount': _num('Amount in OCT'),
        'message': _str('Optional message'),
      }, ['to', 'amount']),
      AgentPermission.ask,
      (a) async {
        final res = await _ctrl.sendTransaction(a['to'].toString(),
            (a['amount'] as num).toDouble(), a['message']?.toString());
        return _res(res, 'sent ${a['amount']} OCT to ${a['to']}');
      },
    ),
    AgentToolDef(
      'bridge_lock',
      'Bridge OCT → wOCT: lock OCT on Octra for the given Ethereum recipient. Approval-gated.',
      _obj({
        'eth_recipient': _str('Ethereum address 0x…'),
        'amount': _str('Amount in OCT, as text'),
      }, ['eth_recipient', 'amount']),
      AgentPermission.ask,
      (a) async {
        final res = await _ctrl.bridgeLockToEth(
            a['eth_recipient'].toString(), a['amount'].toString());
        return res.statusCode == 0
            ? res.text
            : 'locked — the wOCT becomes claimable in the Ethereum wallet once the entry shows claimable';
      },
    ),
    AgentToolDef(
      'bridge_back_calldata',
      'Bridge back (wOCT → OCT): build the Ethereum approve + burn calldata for the user to send from their EVM wallet.',
      _obj({
        'octra_recipient': _str('Octra address that receives the unlocked OCT'),
        'amount': _str('Amount in wOCT, as text'),
      }, ['octra_recipient', 'amount']),
      AgentPermission.auto,
      (a) async => jsonEncode({
        'approve_to': kBridgeWoctAddress,
        'approve_calldata': _ctrl.bridgeBackApproveCalldata(a['amount'].toString()),
        'burn_to': kBridgeEthContract,
        'burn_calldata': _ctrl.bridgeBackBurnCalldata(
            a['octra_recipient'].toString(), a['amount'].toString()),
        'note': 'The user sends both transactions from their Ethereum wallet, then bridge_back_record tracks the unlock.',
      }),
    ),
    AgentToolDef(
      'bridge_back_record',
      'Record a submitted wOCT burn tx hash so the studio tracks the OCT unlock.',
      _obj({
        'burn_tx_hash': _str('Ethereum tx hash 0x…'),
        'recipient': _str('Octra recipient'),
        'amount': _str('Amount in wOCT, as text'),
      }, ['burn_tx_hash', 'recipient', 'amount']),
      AgentPermission.auto,
      (a) async {
        final err = await _ctrl.bridgeBackRecord(
          burnTxHash: a['burn_tx_hash'].toString(),
          recipient: a['recipient'].toString(),
          humanAmount: a['amount'].toString(),
        );
        return err ?? 'tracking the burn — unlock lands automatically (~2 min)';
      },
    ),
    AgentToolDef(
      'swap',
      'Swap on the devnet demo pool (OCT ⇄ tUSD). Approval-gated.',
      _obj({
        'direction': _str('oct_to_token or token_to_oct'),
        'amount': _str('Amount as text'),
      }, ['direction', 'amount']),
      AgentPermission.ask,
      (a) async {
        final res = a['direction'].toString() == 'token_to_oct'
            ? await _ctrl.swapTokenToOct(a['amount'].toString())
            : await _ctrl.swapOctToToken(a['amount'].toString());
        return res.statusCode == 0 ? res.text : 'swap submitted';
      },
    ),
    AgentToolDef(
      'privacy_encrypt',
      'Encrypt public OCT into the private PVAC balance. Approval-gated.',
      _obj({'amount': _num('Amount in OCT')}, ['amount']),
      AgentPermission.ask,
      (a) async => _res(
          await _ctrl.encryptMoney((a['amount'] as num).toDouble()),
          'encrypted ${a['amount']} OCT'),
    ),
    AgentToolDef(
      'privacy_decrypt',
      'Decrypt private OCT back to the public balance. Approval-gated.',
      _obj({'amount': _num('Amount in OCT')}, ['amount']),
      AgentPermission.ask,
      (a) async => _res(
          await _ctrl.decryptMoney((a['amount'] as num).toDouble()),
          'decrypted ${a['amount']} OCT'),
    ),
    AgentToolDef(
      'stealth_scan',
      'Scan for unclaimed stealth transfers to the active wallet.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        _lastClaims = await _ctrl.scanStealthTransfers();
        return jsonEncode({
          'count': _lastClaims.length,
          'claims': [
            for (final c in _lastClaims)
              {
                'id': c['id'],
                'amount_oct':
                    (int.tryParse(c['amount_raw']?.toString() ?? '0') ?? 0) / 1000000,
              },
          ],
        });
      },
    ),
    AgentToolDef(
      'stealth_claim',
      'Claim a stealth transfer found by stealth_scan, by its id. Approval-gated.',
      _obj({'id': _str('Claim id from stealth_scan')}, ['id']),
      AgentPermission.ask,
      (a) async {
        final claim = _lastClaims
            .where((c) => c['id']?.toString() == a['id'].toString())
            .firstOrNull;
        if (claim == null) {
          return 'error: no scanned claim with that id — run stealth_scan first';
        }
        final res = await _ctrl.claimStealthTransfer(claim);
        return _res(res, 'claimed into the private balance');
      },
    ),
  ];
}
