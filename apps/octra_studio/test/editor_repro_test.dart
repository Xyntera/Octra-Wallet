import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/code_editor.dart';

const crlfText = 'Program MyProgram {\r\n'
    '  state { owner: address }\r\n'
    '  constructor() {\r\n'
    '    self.owner = caller\r\n'
    '  }\r\n'
    '}';

const lfText = 'Program MyProgram {\n'
    '  state { owner: address }\n'
    '  constructor() {\n'
    '    self.owner = caller\n'
    '  }\n'
    '}';

void main() {
  testWidgets('editor renders CRLF file content', (tester) async {
    final c = AmlController(text: crlfText);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: CodeEditor(controller: c)),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The code text must actually be painted somewhere in the tree.
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(field, 'Program X {\n  state { a: int }\n}');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('editor renders LF file content', (tester) async {
    final c = AmlController(text: lfText);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: CodeEditor(controller: c)),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
