import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/agent_tools.dart';
import 'package:octra_studio/ide/diagnostics.dart';
import 'package:octra_studio/ide/ide_settings.dart';
import 'package:octra_studio/ide/ide_state.dart';
import 'package:octra_studio/ide/tx_queue.dart';
import 'package:ouqro_wallet/wallet.dart';

SavedTx entry(String id,
        {SavedTxStatus status = SavedTxStatus.queued,
        String network = 'devnet'}) =>
    SavedTx(
      id: id,
      kind: 'program_deploy',
      label: 'Deploy "demo"',
      createdAt: DateTime.utc(2026, 12, 16),
      network: network,
      walletAddress: 'octWallet',
      payload: const {
        'project': 'demo',
        'bytecodeB64': 'AA==',
        'deployPayload': 'payload',
        'params': null,
        'feeOu': 200000,
      },
      status: status,
    );

void main() {
  late Directory dir;
  late IdeController ide;
  late IdeSettings settings;
  late int settingsApplied;
  late AgentEngine engine;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agent-tools');
    ide = IdeController(
        txQueueStore: TxQueueStore(file: File('${dir.path}/queue.json')));
    await ide.loadTxQueue();
    settings = IdeSettings();
    settingsApplied = 0;
    engine = AgentEngine(
      ide: ide,
      ctrlOf: () => WalletController(),
      settings: settings,
      onSettingsChanged: () => settingsApplied++,
    );
  });
  tearDown(() => dir.delete(recursive: true));

  test('catalog: 40 tools, unique names, new tools classified', () {
    final names = engine.tools.map((t) => t.name).toList();
    expect(names.length, 40);
    expect(names.toSet().length, 40);
    AgentPermission perm(String n) =>
        engine.tools.firstWhere((t) => t.name == n).permission;
    for (final n in [
      'tx_queue_list',
      'diagnostics_status',
      'fhe_inspect',
      'bridge_status',
      'settings_get',
    ]) {
      expect(perm(n), AgentPermission.auto, reason: n);
    }
    for (final n in [
      'tx_queue_retry',
      'tx_queue_remove',
      'tx_queue_clear_sent',
      'settings_set',
    ]) {
      expect(perm(n), AgentPermission.ask, reason: n);
    }
  });

  test('tx_queue_list reports entries without payload material', () async {
    ide.txQueue
        .addAll([entry('tx-1'), entry('tx-2', status: SavedTxStatus.sent)]);
    final out = jsonDecode(await engine.invoke('tx_queue_list', {})) as Map;
    expect(out['waiting'], 1);
    final entries = out['entries'] as List;
    expect(entries.length, 2);
    expect(entries.first['id'], 'tx-1');
    expect(entries.first['status'], 'queued');
    expect(entries.first.toString(), isNot(contains('bytecode')));
    expect(entries.first.toString(), isNot(contains('AA==')));
  });

  test('tx_queue_retry refuses across networks, entry stays queued', () async {
    engine.trustMode = TrustMode.fullAuto;
    // Queued for devnet; a fresh WalletController defaults to mainnet.
    ide.txQueue.add(entry('tx-1', network: 'devnet'));
    final out = await engine.invoke('tx_queue_retry', {'id': 'tx-1'});
    expect(out, contains('retry refused'));
    expect(out, contains('Switch networks'));
    expect(ide.txQueue.single.status, SavedTxStatus.queued);
    expect(ide.txQueue.single.attempts, 0);
  });

  test('tx_queue_remove + clear_sent mutate and persist', () async {
    engine.trustMode = TrustMode.fullAuto;
    ide.txQueue
        .addAll([entry('tx-1'), entry('tx-2', status: SavedTxStatus.sent)]);
    expect(await engine.invoke('tx_queue_remove', {'id': 'nope'}),
        contains('error: no queue entry'));
    expect(await engine.invoke('tx_queue_remove', {'id': 'tx-1'}),
        contains('removed tx-1'));
    expect(await engine.invoke('tx_queue_clear_sent', {}),
        contains('cleared 1 sent entry'));
    expect(ide.txQueue, isEmpty);
    final reloaded =
        await TxQueueStore(file: File('${dir.path}/queue.json')).load();
    expect(reloaded, isEmpty);
  });

  test('denied approval returns the do-not-retry shape, nothing mutates',
      () async {
    ide.txQueue.add(entry('tx-1'));
    final future = engine.invoke('tx_queue_remove', {'id': 'tx-1'});
    await Future<void>.delayed(Duration.zero);
    expect(engine.pending.length, 1);
    expect(engine.pending.single.summary, contains('tx-1'));
    engine.resolveApproval(engine.pending.single, false);
    final out = await future;
    expect(out, startsWith('denied:'));
    expect(out, contains('Do not retry it unchanged'));
    expect(ide.txQueue.length, 1);
  });

  test('diagnostics_status reports diagnostics and offline state', () async {
    ide.diagnostics = const [
      AmlDiagnostic(
          message: 'unknown type', file: 'main.aml', line: 3, column: 5),
    ];
    ide.diagnosticsOffline = true;
    ide.diagnosticsStale = true;
    final out =
        jsonDecode(await engine.invoke('diagnostics_status', {})) as Map;
    expect(out['offline'], isTrue);
    expect(out['stale'], isTrue);
    expect(out['problem_count'], 1);
    final d = (out['diagnostics'] as List).single as Map;
    expect(d['file'], 'main.aml');
    expect(d['line'], 3);
  });

  test('bridge_status reports the real bridge surface', () async {
    final out = jsonDecode(await engine.invoke('bridge_status', {})) as Map;
    expect(out['answered_count'], 61);
    expect(out['grant_free_reads'], contains('circle.context'));
    final consent = out['consent_reads'] as Map;
    expect(consent['wallet.keys'], 'wallet.keys');
    expect(consent['sealed_slot.read'], 'circle.read');
    expect(out['confirmed_writes'],
        containsAll(['program.call', 'circle.deploy', 'wallet.send']));
    expect(out['deferred'], contains('fhe.decrypt'));
    expect(out['deferred_count'], 17);
    expect(out['grant_model'], contains('5 minutes'));
  });

  test('settings_get / settings_set validate before applying', () async {
    engine.trustMode = TrustMode.fullAuto;
    var out = jsonDecode(await engine.invoke('settings_get', {})) as Map;
    expect(out['theme'], 'dark');

    // Invalid member rejects the whole call — theme must not move.
    expect(
        await engine.invoke('settings_set', {'theme': 'navy', 'tab_size': 3}),
        contains('error: tab_size'));
    expect(settings.theme, 'dark');
    expect(settingsApplied, 0);

    out = jsonDecode(await engine.invoke('settings_set',
        {'theme': 'navy', 'editor_font_size': 15, 'auto_save': true})) as Map;
    expect((out['applied'] as Map)['theme'], 'navy');
    expect(settings.theme, 'navy');
    expect(settings.editorFontSize, 15);
    expect(settings.autoSave, isTrue);
    expect(settingsApplied, 1);

    expect(await engine.invoke('settings_set', {}),
        contains('error: no settings given'));
    expect(await engine.invoke('settings_set', {'theme': 'pink'}),
        contains('error: theme'));
  });

  test('open_view knows the new surfaces', () async {
    expect(await engine.invoke('open_view', {'view': 'settings'}),
        'opened settings');
    expect(await engine.invoke('open_view', {'view': 'fhe-playground'}),
        'opened fhe-playground');
  });
}
