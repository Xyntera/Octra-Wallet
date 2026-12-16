import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/diagnostics.dart';
import 'package:octra_studio/ide/ide_state.dart';
import 'package:octra_studio/ide/tx_queue.dart';

void main() {
  group('parseCompileDiagnostics', () {
    test('file:line:col form', () {
      final d = parseCompileDiagnostics(
        'main.aml:12:5: unknown identifier foo',
        mainPath: 'main.aml',
        knownFiles: {'main.aml'},
      );
      expect(d.single.file, 'main.aml');
      expect(d.single.line, 12);
      expect(d.single.column, 5);
      expect(d.single.message, 'unknown identifier foo');
      expect(d.single.location, 'main.aml:12:5');
    });

    test('bare filename resolves against project paths', () {
      final d = parseCompileDiagnostics(
        'IOCS01.aml:3: bad type',
        mainPath: 'main.aml',
        knownFiles: {'main.aml', 'interfaces/IOCS01.aml'},
      );
      expect(d.single.file, 'interfaces/IOCS01.aml');
      expect(d.single.line, 3);
    });

    test('line/column and paren forms default to main file', () {
      final a = parseCompileDiagnostics('line 7, column 2: expected }',
          mainPath: 'main.aml');
      expect(a.single.line, 7);
      expect(a.single.column, 2);
      expect(a.single.file, 'main.aml');
      final b =
          parseCompileDiagnostics('type error (line 9)', mainPath: 'main.aml');
      expect(b.single.line, 9);
    });

    test('multi-line errors keep every line; unlocated stays unlocated', () {
      final d = parseCompileDiagnostics(
        'main.aml:1: first\nsomething else entirely\n\nmain.aml:2: second',
        mainPath: 'main.aml',
        knownFiles: {'main.aml'},
      );
      expect(d.length, 3);
      expect(d[1].line, isNull);
      expect(d[1].message, 'something else entirely');
    });

    test('empty error still yields one diagnostic', () {
      expect(parseCompileDiagnostics('  ', mainPath: 'main.aml').single.message,
          'Compilation failed.');
    });
  });

  group('isNodeUnreachableError', () {
    test('transport failures are offline, source errors are not', () {
      expect(isNodeUnreachableError('SocketException: refused'), isTrue);
      expect(isNodeUnreachableError('request timed out'), isTrue);
      expect(isNodeUnreachableError('HTTP 502 Bad Gateway'), isTrue);
      expect(isNodeUnreachableError('main.aml:1: unknown identifier'), isFalse);
    });
  });

  group('IdeController live diagnostics', () {
    late Directory dir;
    late TxQueueStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('diag');
      store = TxQueueStore(file: File('${dir.path}/q.json'));
    });
    tearDown(() => dir.delete(recursive: true));

    IdeController make(
            Future<Map<String, dynamic>> Function(Map<String, String>, String)
                compiler) =>
        IdeController(
          txQueueStore: store,
          diagnosticsCompiler: compiler,
          diagnosticsDebounce: const Duration(milliseconds: 10),
        );

    test('edit schedules a debounced compile; error becomes diagnostic',
        () async {
      var calls = 0;
      final ide = make((files, main) async {
        calls++;
        throw StateError('main.aml:2:3: boom');
      });
      ide.editorFor('main.aml').text = 'Program X {\n  bad\n}';
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, 1);
      expect(ide.diagnostics.single.line, 2);
      expect(ide.diagnosticLinesFor('main.aml'), {2});
      expect(ide.problemCount, 1);
    });

    test('clean compile clears diagnostics', () async {
      var fail = true;
      final ide = make((files, main) async {
        if (fail) throw StateError('main.aml:1: nope');
        return {'size': 1};
      });
      await ide.runDiagnostics();
      expect(ide.diagnostics, isNotEmpty);
      fail = false;
      await ide.runDiagnostics();
      expect(ide.diagnostics, isEmpty);
      expect(ide.diagnosticsOffline, isFalse);
    });

    test('node unreachable degrades to offline, keeps last diagnostics',
        () async {
      var mode = 0;
      final ide = make((files, main) async {
        if (mode == 0) throw StateError('main.aml:4: real problem');
        throw StateError('SocketException: connection refused');
      });
      await ide.runDiagnostics();
      expect(ide.diagnostics.single.line, 4);
      mode = 1;
      await ide.runDiagnostics();
      expect(ide.diagnosticsOffline, isTrue);
      expect(ide.diagnosticsStale, isTrue);
      expect(ide.diagnostics.single.line, 4,
          reason: 'last real diagnostics kept, marked stale');
    });

    test('stale generation never overwrites newer diagnostics', () async {
      final completers = <Completer<Map<String, dynamic>>>[];
      final ide = make((files, main) {
        final c = Completer<Map<String, dynamic>>();
        completers.add(c);
        return c.future;
      });
      final first = ide.runDiagnostics();
      final second = ide.runDiagnostics();
      // Newer run finishes first with an error...
      completers[1].completeError(StateError('main.aml:9: newer'));
      await second;
      expect(ide.diagnostics.single.line, 9);
      // ...then the older run finishes clean; it must be discarded.
      completers[0].complete({'size': 1});
      await first;
      expect(ide.diagnostics.single.line, 9);
    });
  });
}
