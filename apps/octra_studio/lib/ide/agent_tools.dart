import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:ouqro_wallet/rpc.dart';
import 'package:ouqro_wallet/utils/circle_bridge_policy.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'fhe_inspect.dart';
import 'ide_settings.dart';
import 'ide_state.dart';
import 'tx_queue.dart';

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

  /// Workbench preferences + the shell's apply/persist callback,
  /// for settings_get / settings_set. Null in contexts without a
  /// shell (tests); the tools then report unavailable.
  final IdeSettings? settings;
  final void Function()? onSettingsChanged;

  TrustMode trustMode = TrustMode.askSigning;
  final List<AgentApproval> pending = [];
  int _seq = 0;
  List<Map<String, dynamic>> _lastClaims = const [];

  AgentEngine(
      {required this.ide,
      required this.ctrlOf,
      this.settings,
      this.onSettingsChanged});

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

  void resolveApproval(AgentApproval approval, bool ok) => approval.resolve(ok);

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
      'circle_create' =>
        'Create a new ${a['sealed'] == true ? 'sealed' : 'public'} circle (0.2 OCT deploy fee)',
      'circle_publish' =>
        'Publish ${(a['files'] as Map?)?.length ?? 0} file(s) to circle ${s(a['circle_id'])}',
      'circle_publish_sealed' =>
        'Publish ${(a['files'] as Map?)?.length ?? 0} sealed file(s) to circle ${s(a['circle_id'])} (uses the passphrase given)',
      'circle_program_call' =>
        'Call ${s(a['method'])} on circle ${s(a['circle_id'])} (a signed transaction)',
      'tx_queue_retry' => 'Retry saved transaction ${s(a['id'])} '
          '(re-signs and broadcasts the queued deploy)',
      'tx_queue_remove' =>
        'Remove saved transaction ${s(a['id'])} from the queue',
      'tx_queue_clear_sent' => 'Clear sent entries from the transaction queue',
      'settings_set' => 'Change studio settings: '
          '${a.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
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
  static Map<String, dynamic> _bool(String desc) =>
      {'type': 'boolean', 'description': desc};
  static Map<String, dynamic> _map(String desc) =>
      {'type': 'object', 'description': desc};
  static Map<String, dynamic> _arr(String desc) =>
      {'type': 'array', 'description': desc, 'items': {}};

  /// Content type by file extension — the agent publishes text
  /// assets; binary files go through the Circle Studio UI.
  static String _contentType(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html') || p.endsWith('.htm')) return 'text/html';
    if (p.endsWith('.css')) return 'text/css';
    if (p.endsWith('.js') || p.endsWith('.mjs')) return 'text/javascript';
    if (p.endsWith('.json')) return 'application/json';
    if (p.endsWith('.svg')) return 'image/svg+xml';
    if (p.endsWith('.md')) return 'text/markdown';
    if (p.endsWith('.txt')) return 'text/plain';
    if (p.endsWith('.xml')) return 'application/xml';
    if (p.endsWith('.wasm')) return 'application/wasm';
    return 'application/octet-stream';
  }

  /// The publish dry-run math, shared by circle_publish_plan and
  /// the publish summary: deploy fee is separate; per-file fees
  /// follow the node's size table via the wallet core.
  static Map<String, dynamic> _publishPlan(Map<dynamic, dynamic> files) {
    var total = 0;
    final perFile = <Map<String, dynamic>>[];
    for (final e in files.entries) {
      final bytes = utf8.encode(e.value.toString()).length;
      final fee = WalletController.circleAssetFeeOu(bytes);
      total += fee;
      perFile.add({
        'path': e.key.toString(),
        'bytes': bytes,
        'fee_ou': fee,
        'chunked': bytes > 2 * 1024 * 1024,
      });
    }
    return {
      'files': perFile,
      'total_fee_ou': total,
      'total_fee_oct': total / 1000000,
      'over_cap': files.entries
          .any((e) => utf8.encode(e.value.toString()).length > 33554432),
    };
  }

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
      _obj({
        'path': _str('File path, e.g. main.aml'),
        'content': _str('Complete file content')
      }, [
        'path',
        'content'
      ]),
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
      'Open a studio view: welcome, circle-studio, circle-manager, dev-tools, chain-tools, privacy, docs, ai, wallet, settings, fhe-playground.',
      _obj({'view': _str('View id')}, ['view']),
      AgentPermission.auto,
      (a) async {
        const known = {
          'welcome',
          'circle-studio',
          'circle-manager',
          'dev-tools',
          'chain-tools',
          'privacy',
          'docs',
          'ai',
          'wallet',
          'settings',
          'fhe-playground',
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
      }, [
        'to',
        'amount'
      ]),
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
      }, [
        'eth_recipient',
        'amount'
      ]),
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
      }, [
        'octra_recipient',
        'amount'
      ]),
      AgentPermission.auto,
      (a) async => jsonEncode({
        'approve_to': kBridgeWoctAddress,
        'approve_calldata':
            _ctrl.bridgeBackApproveCalldata(a['amount'].toString()),
        'burn_to': kBridgeEthContract,
        'burn_calldata': _ctrl.bridgeBackBurnCalldata(
            a['octra_recipient'].toString(), a['amount'].toString()),
        'note':
            'The user sends both transactions from their Ethereum wallet, then bridge_back_record tracks the unlock.',
      }),
    ),
    AgentToolDef(
      'bridge_back_record',
      'Record a submitted wOCT burn tx hash so the studio tracks the OCT unlock.',
      _obj({
        'burn_tx_hash': _str('Ethereum tx hash 0x…'),
        'recipient': _str('Octra recipient'),
        'amount': _str('Amount in wOCT, as text'),
      }, [
        'burn_tx_hash',
        'recipient',
        'amount'
      ]),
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
      }, [
        'direction',
        'amount'
      ]),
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
                    (int.tryParse(c['amount_raw']?.toString() ?? '0') ?? 0) /
                        1000000,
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
    AgentToolDef(
      'circle_info',
      'Read a circle: descriptor/public identity, program info and object references. Also adds it to recents.',
      _obj({'circle_id': _str('Circle id (oct…)')}, ['circle_id']),
      AgentPermission.auto,
      (a) async {
        final id = a['circle_id'].toString();
        final info = await _ctrl.fetchCircleInfo(id);
        final program = await _ctrl.fetchCircleProgramInfo(id);
        final (refs, refErr) = await _ctrl.fetchCircleObjectRefs(id);
        await _ctrl.rememberRecentCircle(id);
        final out = jsonEncode({
          'info': info,
          'program': program,
          'object_refs': refs,
          'refs_error': refErr,
        });
        return out.length > 3500 ? '${out.substring(0, 3500)}…' : out;
      },
    ),
    AgentToolDef(
      'circle_recents',
      'List the circles recently opened on this network.',
      _obj({}),
      AgentPermission.auto,
      (_) async => jsonEncode(await _ctrl.loadRecentCircles()),
    ),
    AgentToolDef(
      'circle_open',
      'Open a circle in the Circle Manager view and add it to recents.',
      _obj({'circle_id': _str('Circle id (oct…)')}, ['circle_id']),
      AgentPermission.auto,
      (a) async {
        await _ctrl.rememberRecentCircle(a['circle_id'].toString());
        ide.openTab(const IdeTab.special('circle-manager'));
        return 'circle manager opened; ${a['circle_id']} is in recents';
      },
    ),
    AgentToolDef(
      'circle_create',
      'Create a NEW circle owned by the active wallet (deploy fee 0.2 OCT). Returns the circle id. Approval-gated.',
      _obj({'sealed': _bool('true for a sealed circle, false for public')},
          ['sealed']),
      AgentPermission.ask,
      (a) async {
        final r = await _ctrl.deployCircle(sealed: a['sealed'] == true);
        final err = _ctrl.rpc.rpcError(r.res);
        if (err != null) return 'error: $err';
        await _ctrl.rememberRecentCircle(r.circleId);
        return 'circle created: ${r.circleId}';
      },
    ),
    AgentToolDef(
      'circle_publish_plan',
      'Dry-run a publish: per-file fees and chunking for a map of path → text content, plus the total. Nothing is signed.',
      _obj({'files': _map('Map of path → text content')}, ['files']),
      AgentPermission.auto,
      (a) async => jsonEncode(
          _publishPlan((a['files'] as Map).cast<dynamic, dynamic>())),
    ),
    AgentToolDef(
      'circle_publish',
      'Publish text files to a circle (public). Large files are chunked automatically. Each file is a signed transaction with its size-based fee. Approval-gated.',
      _obj({
        'circle_id': _str('Circle id (oct…)'),
        'files': _map('Map of path → text content'),
      }, [
        'circle_id',
        'files'
      ]),
      AgentPermission.ask,
      (a) async {
        final id = a['circle_id'].toString();
        final files = (a['files'] as Map).cast<dynamic, dynamic>();
        final done = <String>[];
        for (final e in files.entries) {
          final path = e.key.toString();
          await _ctrl.putCircleAsset(
            circleId: id,
            path: path,
            bytes: Uint8List.fromList(utf8.encode(e.value.toString())),
            contentType: _contentType(path),
          );
          done.add(path);
        }
        return 'published ${done.length} file(s) to $id: ${done.join(', ')}';
      },
    ),
    AgentToolDef(
      'circle_publish_sealed',
      'Publish text files to a circle SEALED (encrypted with the passphrase, OCRS1) — readers need the passphrase. Max 2 MiB per file. Approval-gated.',
      _obj({
        'circle_id': _str('Circle id (oct…)'),
        'files': _map('Map of path → text content'),
        'passphrase': _str('Sealing passphrase'),
      }, [
        'circle_id',
        'files',
        'passphrase'
      ]),
      AgentPermission.ask,
      (a) async {
        final id = a['circle_id'].toString();
        final files = (a['files'] as Map).cast<dynamic, dynamic>();
        final done = <String>[];
        for (final e in files.entries) {
          final path = e.key.toString();
          await _ctrl.putCircleAssetSealed(
            circleId: id,
            path: path,
            bytes: Uint8List.fromList(utf8.encode(e.value.toString())),
            contentType: _contentType(path),
            passphrase: a['passphrase'].toString(),
          );
          done.add(path);
        }
        return 'sealed-published ${done.length} file(s) to $id: ${done.join(', ')}';
      },
    ),
    AgentToolDef(
      'circle_program_view',
      'Read-only view call into a circle program (no transaction).',
      _obj({
        'circle_id': _str('Circle id (oct…)'),
        'method': _str('Method name'),
        'params_json': _str('Params as a JSON string, e.g. "[]"'),
      }, [
        'circle_id',
        'method'
      ]),
      AgentPermission.auto,
      (a) async {
        final r = await _ctrl.viewCircleProgram(
          a['circle_id'].toString(),
          a['method'].toString(),
          a['params_json']?.toString() ?? '[]',
        );
        final s = jsonEncode(r);
        return s.length > 3000 ? '${s.substring(0, 3000)}…' : s;
      },
    ),
    AgentToolDef(
      'circle_program_call',
      'Call a circle program method as a signed circle_call transaction. Approval-gated.',
      _obj({
        'circle_id': _str('Circle id (oct…)'),
        'method': _str('Method name'),
        'params': _arr('JSON params array'),
        'amount_raw': _str('Optional amount in raw units (default 0)'),
      }, [
        'circle_id',
        'method',
        'params'
      ]),
      AgentPermission.ask,
      (a) async {
        final res = await _ctrl.callCircleProgram(
          circleId: a['circle_id'].toString(),
          method: a['method'].toString(),
          params: (a['params'] as List?) ?? const [],
          amountRaw: a['amount_raw']?.toString() ?? '0',
        );
        return _res(res, 'circle call submitted');
      },
    ),
    AgentToolDef(
      'tx_queue_list',
      'List the saved transaction queue: queued/failed/sent deploy intents that survive restarts (public material only — retry re-signs fresh).',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        await ide.loadTxQueue();
        return jsonEncode({
          'waiting':
              ide.txQueue.where((e) => e.status != SavedTxStatus.sent).length,
          'entries': [
            for (final e in ide.txQueue)
              {
                'id': e.id,
                'kind': e.kind,
                'label': e.label,
                'status': e.status.name,
                'network': e.network,
                'wallet': e.walletAddress,
                'attempts': e.attempts,
                'project': e.payload['project'],
                'fee_ou': e.payload['feeOu'],
                'last_error': e.lastError,
                'result_address': e.resultAddress,
                'created_at': e.createdAt.toIso8601String(),
              },
          ],
        });
      },
    ),
    AgentToolDef(
      'tx_queue_retry',
      'Retry a saved transaction by id: re-signs fresh and broadcasts. Refuses when the active network or wallet differs from queue time. Approval-gated.',
      _obj({'id': _str('Queue entry id from tx_queue_list')}, ['id']),
      AgentPermission.ask,
      (a) async {
        await ide.loadTxQueue();
        final entry =
            ide.txQueue.where((e) => e.id == a['id'].toString()).firstOrNull;
        if (entry == null) {
          return 'error: no queue entry with that id — run tx_queue_list first';
        }
        if (!entry.retryable) return 'error: entry already sent';
        if (ide.deploying) return 'error: a deploy is already in progress';
        await ide.retryQueuedTx(_ctrl, entry);
        return switch (entry.status) {
          SavedTxStatus.sent =>
            'deployed at ${entry.resultAddress} (attempt ${entry.attempts})',
          SavedTxStatus.failed => 'error: retry failed — ${entry.lastError}',
          SavedTxStatus.queued => 'error: retry refused — ${entry.lastError}',
        };
      },
    ),
    AgentToolDef(
      'tx_queue_remove',
      'Remove one saved transaction from the queue by id (does not affect anything on-chain). Approval-gated.',
      _obj({'id': _str('Queue entry id from tx_queue_list')}, ['id']),
      AgentPermission.ask,
      (a) async {
        await ide.loadTxQueue();
        final id = a['id'].toString();
        if (!ide.txQueue.any((e) => e.id == id)) {
          return 'error: no queue entry with that id — run tx_queue_list first';
        }
        await ide.removeQueuedTx(id);
        return 'removed $id from the queue';
      },
    ),
    AgentToolDef(
      'tx_queue_clear_sent',
      'Clear all sent entries from the saved transaction queue. Approval-gated.',
      _obj({}),
      AgentPermission.ask,
      (_) async {
        await ide.loadTxQueue();
        final sent =
            ide.txQueue.where((e) => e.status == SavedTxStatus.sent).length;
        await ide.clearSentTxs();
        return 'cleared $sent sent entr${sent == 1 ? 'y' : 'ies'}';
      },
    ),
    AgentToolDef(
      'diagnostics_status',
      'Live compile diagnostics for the open project: current AML problems with locations, plus whether diagnostics are running, offline (node unreachable) or stale.',
      _obj({}),
      AgentPermission.auto,
      (_) async => jsonEncode({
        'running': ide.diagnosticsRunning,
        'offline': ide.diagnosticsOffline,
        'stale': ide.diagnosticsStale,
        'problem_count': ide.problemCount,
        'diagnostics': [
          for (final d in ide.diagnostics)
            {
              'message': d.message,
              'file': d.file,
              'line': d.line,
              'column': d.column,
            },
        ],
        'compile_problems': ide.problems,
      }),
    ),
    AgentToolDef(
      'fhe_inspect',
      'Read-only PVAC/FHE inspection (same data as the FHE Playground): wallet profile vs node runtime, an account\'s key/cipher class, key_switch admission, registered PVAC key and encrypted-cipher presence, live encrypt/decrypt/key_switch fees. Nothing signs; the cipher is never decrypted.',
      _obj({
        'address': _str('Account to inspect (default: active wallet)'),
      }),
      AgentPermission.auto,
      (a) async {
        Map<String, dynamic>? status;
        Map<String, dynamic>? runtime;
        try {
          status = await _ctrl.nodeStatus();
        } catch (_) {}
        try {
          final res = await _ctrl.rpc.rpcCall('octra_runtimeVersion', []);
          final result = _ctrl.rpc.rpcResult(res);
          if (_ctrl.rpc.rpcError(res) == null && result is Map) {
            runtime = Map<String, dynamic>.from(result);
          }
        } catch (_) {}
        final fees = <String, String>{};
        for (final op in ['encrypt', 'decrypt', 'key_switch']) {
          try {
            fees[op] = feeLabel(await _ctrl.recommendedFee(op));
          } catch (_) {
            fees[op] = 'not reported';
          }
        }
        final address = (a['address']?.toString().trim().isNotEmpty ?? false)
            ? a['address'].toString().trim()
            : (_ctrl.currentWallet?.address ?? '');
        final account = <Map<String, String>>[];
        if (address.isNotEmpty) {
          account.add({'label': 'Address', 'value': address});
          try {
            final bn = await _ctrl.rpc.getBalanceAndNonce(address);
            account.add(
                {'label': 'Public balance', 'value': '${bn['balance']} OCT'});
            account.add({'label': 'Nonce', 'value': '${bn['nonce']}'});
          } catch (e) {
            account
                .add({'label': 'Public balance', 'value': 'unavailable ($e)'});
          }
          try {
            for (final (label, value)
                in migrationRows(await _ctrl.pvacMigrationStatus(address))) {
              account.add({'label': label, 'value': value});
            }
          } catch (e) {
            account.add(
                {'label': 'Migration status', 'value': 'unavailable ($e)'});
          }
          try {
            for (final (label, value)
                in pubkeyRows(await _ctrl.rpc.getPvacPubkeyRpc(address))) {
              account.add({'label': label, 'value': value});
            }
          } catch (e) {
            account
                .add({'label': 'PVAC public key', 'value': 'unavailable ($e)'});
          }
          try {
            for (final (label, value)
                in cipherRows(await _ctrl.rpc.getEncryptedCipherRpc(address))) {
              account.add({'label': label, 'value': value});
            }
          } catch (e) {
            account.add(
                {'label': 'Encrypted cipher', 'value': 'unavailable ($e)'});
          }
        }
        return jsonEncode({
          'network': _ctrl.activeNetworkLabelSync,
          'node': [
            for (final (label, value) in nodeRows(
                status: status,
                runtime: runtime,
                walletProfile: _ctrl.activePvacProfile))
              {'label': label, 'value': value},
          ],
          'account': account,
          'fees': fees,
        });
      },
    ),
    AgentToolDef(
      'bridge_status',
      'Circle bridge surface this build answers to circle pages: grant-free reads, consent reads with their scopes, per-call-confirmed signed writes, and the deferred methods. Read grants themselves live in the circle browser session (per circle + scope + wallet, 5-minute expiry) and are not exposed here.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        final consentReads = <String, String?>{
          for (final m in circleBridgeLocalReadMethods)
            m: circleBridgeReadScopeOf(m),
          for (final e in circleBridgeReadSpecs.entries) e.key: e.value.scope,
        };
        return jsonEncode({
          'answered_count': circleBridgeAnsweredMethods.length,
          'grant_free_reads': circleBridgeGrantFreeMethods.toList()..sort(),
          'consent_reads': consentReads,
          'confirmed_writes': circleBridgeWriteMethods.toList()..sort(),
          'deferred_count': circleBridgeDeferredMethods.length,
          'deferred': circleBridgeDeferredMethods.toList()..sort(),
          'grant_model':
              'Reads need a per-circle consent grant (scope + active wallet, expires after 5 minutes). Signed writes are never grant-cached: each one needs its own native confirmation showing the exact values signed. Watch-only wallets cannot write.',
        });
      },
    ),
    AgentToolDef(
      'settings_get',
      'Current studio workbench settings: theme (dark/navy/light), editor font size, tab size, word wrap, auto-save.',
      _obj({}),
      AgentPermission.auto,
      (_) async {
        final s = settings;
        if (s == null) return 'error: settings unavailable in this context';
        return jsonEncode(s.toJson());
      },
    ),
    AgentToolDef(
      'settings_set',
      'Change studio workbench settings (any subset): theme dark/navy/light, editor_font_size 10–22, tab_size 2/4/8, word_wrap, auto_save. Persists like the Settings tab. Approval-gated: these are the user\'s persistent preferences.',
      _obj({
        'theme': _str('dark, navy or light'),
        'editor_font_size': _num('Editor font size, 10–22'),
        'tab_size': _num('Spaces per tab: 2, 4 or 8'),
        'word_wrap': _bool('Wrap long editor lines'),
        'auto_save': _bool('Auto-save the project after edits'),
      }),
      AgentPermission.ask,
      (a) async {
        final s = settings;
        if (s == null) return 'error: settings unavailable in this context';
        // Validate everything before mutating anything, so a
        // rejected call never half-applies.
        final applied = <String, dynamic>{};
        if (a['theme'] != null) {
          final theme = a['theme'].toString();
          if (!['dark', 'navy', 'light'].contains(theme)) {
            return 'error: theme must be dark, navy or light';
          }
          applied['theme'] = theme;
        }
        if (a['editor_font_size'] != null) {
          final font = (a['editor_font_size'] as num?)?.toDouble();
          if (font == null || font < 10 || font > 22) {
            return 'error: editor_font_size must be between 10 and 22';
          }
          applied['editorFontSize'] = font;
        }
        if (a['tab_size'] != null) {
          final tab = (a['tab_size'] as num?)?.toInt();
          if (tab == null || ![2, 4, 8].contains(tab)) {
            return 'error: tab_size must be 2, 4 or 8';
          }
          applied['tabSize'] = tab;
        }
        if (a['word_wrap'] != null) {
          if (a['word_wrap'] is! bool) {
            return 'error: word_wrap must be true or false';
          }
          applied['wordWrap'] = a['word_wrap'];
        }
        if (a['auto_save'] != null) {
          if (a['auto_save'] is! bool) {
            return 'error: auto_save must be true or false';
          }
          applied['autoSave'] = a['auto_save'];
        }
        if (applied.isEmpty) {
          return 'error: no settings given — pass at least one of theme, editor_font_size, tab_size, word_wrap, auto_save';
        }
        if (applied['theme'] != null) s.theme = applied['theme'] as String;
        if (applied['editorFontSize'] != null) {
          s.editorFontSize = applied['editorFontSize'] as double;
        }
        if (applied['tabSize'] != null) s.tabSize = applied['tabSize'] as int;
        if (applied['wordWrap'] != null) {
          s.wordWrap = applied['wordWrap'] as bool;
        }
        if (applied['autoSave'] != null) {
          s.autoSave = applied['autoSave'] as bool;
        }
        onSettingsChanged?.call();
        ide.log('AI', 'Settings changed: $applied');
        return jsonEncode({'applied': applied, 'settings': s.toJson()});
      },
    ),
  ];
}
