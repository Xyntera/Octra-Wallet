import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/ide_state.dart';
import 'package:octra_studio/ide/tx_queue.dart';

SavedTx entry(String id, {SavedTxStatus status = SavedTxStatus.queued}) =>
    SavedTx(
      id: id,
      kind: 'program_deploy',
      label: 'Deploy "demo"',
      createdAt: DateTime.utc(2026, 12, 16),
      network: 'devnet',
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
  group('TxQueueStore', () {
    late Directory dir;
    late File file;
    late TxQueueStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('txq');
      file = File('${dir.path}/queue.json');
      store = TxQueueStore(file: file);
    });
    tearDown(() => dir.delete(recursive: true));

    test('round-trips entries through disk (survives restart)', () async {
      final e = entry('tx-1', status: SavedTxStatus.failed)
        ..attempts = 2
        ..lastError = 'node unreachable';
      await store.save([e, entry('tx-2')]);
      final loaded = await TxQueueStore(file: file).load();
      expect(loaded.length, 2);
      expect(loaded.first.id, 'tx-1');
      expect(loaded.first.status, SavedTxStatus.failed);
      expect(loaded.first.attempts, 2);
      expect(loaded.first.lastError, 'node unreachable');
      expect(loaded.first.payload['bytecodeB64'], 'AA==');
      expect(loaded.first.retryable, isTrue);
    });

    test('missing or corrupt file loads as empty, never throws', () async {
      expect(await store.load(), isEmpty);
      await file.writeAsString('not json {{{');
      expect(await store.load(), isEmpty);
      await file.writeAsString(jsonEncode({'not': 'a list'}));
      expect(await store.load(), isEmpty);
      await file.writeAsString(jsonEncode([
        {'bogus': true},
        entry('tx-ok').toJson(),
      ]));
      final loaded = await store.load();
      expect(loaded.map((e) => e.id), ['tx-ok']);
    });

    test('stored JSON carries no key material fields', () async {
      await store.save([entry('tx-1')]);
      final raw = await file.readAsString();
      for (final banned in [
        'privateKey',
        'private_key',
        'mnemonic',
        'pin',
        'passphrase',
        'signature',
      ]) {
        expect(raw.contains(banned), isFalse, reason: banned);
      }
    });

    test('trim caps entries, dropping sent first', () {
      final many = [
        for (var i = 0; i < TxQueueStore.maxEntries + 5; i++)
          entry('tx-$i',
              status: i < 3 ? SavedTxStatus.sent : SavedTxStatus.queued),
      ];
      final trimmed = TxQueueStore.trim(many);
      expect(trimmed.length, TxQueueStore.maxEntries);
      expect(trimmed.where((e) => e.status == SavedTxStatus.sent), isEmpty);
      expect(trimmed.first.id, 'tx-5');
    });
  });

  group('IdeController queue integration', () {
    late Directory dir;
    late TxQueueStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('txq-ide');
      store = TxQueueStore(file: File('${dir.path}/queue.json'));
    });
    tearDown(() => dir.delete(recursive: true));

    test('queueDeploy captures compile + network + wallet, persists', () async {
      final ide = IdeController(txQueueStore: store);
      await ide.loadTxQueue();
      expect(await ide.queueDeploy(network: 'devnet', walletAddress: 'octW'),
          isNull,
          reason: 'no compile yet');
      ide.compileResult = {
        'bytecode': 'AA==',
        'deploy_payload': 'payload',
        'size': 1,
      };
      final queued = await ide.queueDeploy(
          network: 'devnet', walletAddress: 'octW', params: ' 42 ');
      expect(queued, isNotNull);
      expect(queued!.status, SavedTxStatus.queued);
      expect(queued.payload['params'], '42');
      expect(ide.panelTab, PanelTab.transactions);
      // A fresh controller (restart) sees the same queue.
      final ide2 = IdeController(txQueueStore: store);
      await ide2.loadTxQueue();
      expect(ide2.txQueue.map((e) => e.id), [queued.id]);
      await ide2.removeQueuedTx(queued.id);
      expect(ide2.txQueue, isEmpty);
      expect(await store.load(), isEmpty);
    });

    test('clearSentTxs keeps waiting entries', () async {
      await store.save([
        entry('tx-sent', status: SavedTxStatus.sent),
        entry('tx-wait'),
      ]);
      final ide = IdeController(txQueueStore: store);
      await ide.loadTxQueue();
      await ide.clearSentTxs();
      expect(ide.txQueue.map((e) => e.id), ['tx-wait']);
    });
  });
}
