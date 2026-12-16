import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/ide_state.dart';
import 'package:octra_studio/ide/tx_queue.dart';

void main() {
  late Directory dir;
  late IdeController ide;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('split-test');
    ide = IdeController(
        txQueueStore: TxQueueStore(file: File('${dir.path}/queue.json')));
    ide.savedFiles['other.aml'] = 'Program Other { }';
    await ide.loadTxQueue();
  });

  tearDown(() async {
    ide.dispose();
    await dir.delete(recursive: true);
  });

  group('split editors', () {
    test('openInSplit creates the split and focuses it', () {
      expect(ide.splitVisible, isFalse);
      ide.openFile('main.aml');
      ide.openFileInSplit('other.aml');
      expect(ide.splitVisible, isTrue);
      expect(ide.focusedGroup, 1);
      expect(ide.focusedTab, const IdeTab.file('other.aml'));
      expect(ide.activeTab, const IdeTab.file('main.aml'));
    });

    test('opens route to the focused group', () {
      ide.openFileInSplit('other.aml');
      ide.openTab(const IdeTab.special('docs'));
      expect(ide.splitTabs, contains(const IdeTab.special('docs')));
      expect(ide.tabs, isNot(contains(const IdeTab.special('docs'))));
      ide.focusGroup(0);
      ide.openTab(const IdeTab.special('wallet'));
      expect(ide.tabs, contains(const IdeTab.special('wallet')));
      expect(ide.splitTabs, isNot(contains(const IdeTab.special('wallet'))));
    });

    test('same file can live in both groups sharing one editor', () {
      ide.openFile('main.aml');
      ide.openFileInSplit('main.aml');
      expect(ide.tabs, contains(const IdeTab.file('main.aml')));
      expect(ide.splitTabs, contains(const IdeTab.file('main.aml')));
      ide.editorFor('main.aml').text = 'edited';
      expect(ide.editorFor('main.aml').text, 'edited');
      expect(ide.isDirty('main.aml'), isTrue);
    });

    test('closing the last split tab collapses the split', () {
      ide.openFile('main.aml');
      ide.openFileInSplit('other.aml');
      ide.closeTab(const IdeTab.file('other.aml'), group: 1);
      expect(ide.splitVisible, isFalse);
      expect(ide.splitActiveTab, isNull);
      expect(ide.focusedGroup, 0);
      expect(ide.focusedTab, const IdeTab.file('main.aml'));
    });

    test('closeSplit merges tabs back without duplicates', () {
      ide.openFile('main.aml');
      ide.openFileInSplit('other.aml');
      ide.openInSplit(const IdeTab.file('main.aml'));
      ide.closeSplit();
      expect(ide.splitVisible, isFalse);
      expect(ide.focusedGroup, 0);
      expect(
          ide.tabs.where((t) => t == const IdeTab.file('main.aml')).length,
          1);
      expect(ide.tabs, contains(const IdeTab.file('other.aml')));
      // Focus was in the split on main.aml, so it stays active.
      expect(ide.activeTab, const IdeTab.file('main.aml'));
    });

    test('focusGroup(1) is a no-op without a split', () {
      ide.focusGroup(1);
      expect(ide.focusedGroup, 0);
    });

    test('split ratio clamps', () {
      ide.setSplitRatio(0.95);
      expect(ide.splitRatio, 0.8);
      ide.setSplitRatio(0.05);
      expect(ide.splitRatio, 0.2);
    });

    test('deleting a file removes it from both groups', () {
      ide.openFile('other.aml');
      ide.openFileInSplit('other.aml');
      ide.deleteFile('other.aml');
      expect(ide.tabs, isNot(contains(const IdeTab.file('other.aml'))));
      expect(ide.splitVisible, isFalse);
      expect(ide.focusedGroup, 0);
    });

    test('split state round-trips through JSON', () async {
      ide.openFileInSplit('other.aml');
      ide.openInSplit(const IdeTab.special('docs'));
      ide.setSplitRatio(0.65);
      final json = ide.splitStateJson();

      final ide2 = IdeController(
          txQueueStore: TxQueueStore(file: File('${dir.path}/q2.json')));
      ide2.savedFiles['other.aml'] = 'Program Other { }';
      await ide2.loadTxQueue();
      ide2.restoreSplitState(json);
      expect(ide2.splitTabs, [
        const IdeTab.file('other.aml'),
        const IdeTab.special('docs'),
      ]);
      expect(ide2.splitActiveTab, const IdeTab.special('docs'));
      expect(ide2.focusedGroup, 1);
      expect(ide2.splitRatio, 0.65);
      ide2.dispose();
    });

    test('restore drops missing files and unknown special tabs', () {
      ide.restoreSplitState({
        'tabs': [
          {'id': 'gone.aml', 'special': false},
          {'id': 'not-a-tab', 'special': true},
          {'id': 'main.aml', 'special': false},
        ],
        'active': {'id': 'gone.aml', 'special': false},
        'focusedGroup': 1,
        'ratio': 0.5,
      });
      expect(ide.splitTabs, [const IdeTab.file('main.aml')]);
      expect(ide.splitActiveTab, const IdeTab.file('main.aml'));
      expect(ide.focusedGroup, 1);
    });

    test('restore of garbage collapses to primary', () {
      ide.openFileInSplit('other.aml');
      ide.restoreSplitState('nonsense');
      expect(ide.splitVisible, isFalse);
      expect(ide.focusedGroup, 0);
    });
  });
}
