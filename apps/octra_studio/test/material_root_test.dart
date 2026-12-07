import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:octra_studio/ide/code_editor.dart';
import 'package:octra_studio/ide/ide_theme.dart';

const crlfText = 'Program MyProgram {\r\n'
    '  state { owner: address }\r\n'
    '  constructor() {\r\n'
    '    self.owner = caller\r\n'
    '  }\r\n'
    '}';

/// The production context: a CupertinoApp root (like main.dart)
/// with the Material localization delegates, and the IDE wrapped
/// in IdeMaterialRoot (like IdeShell). Before this fix existed,
/// every Material TextField under the bare CupertinoApp threw
/// "No MaterialLocalizations found" while building and rendered
/// as a grey box in release — the blank-editor bug.
Widget production(Widget child) => CupertinoApp(
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: IdeMaterialRoot(child: child),
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('editor builds and accepts input in production context',
      (tester) async {
    final c = AmlController(text: crlfText);
    await tester.pumpWidget(production(Scaffold(body: CodeEditor(controller: c))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.tap(field);
    await tester.enterText(field, 'Program X {\n  state { a: int }\n}');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.text, contains('Program X'));
  });

  testWidgets('settings-style form builds in production context',
      (tester) async {
    await tester.pumpWidget(production(Scaffold(
      body: Column(
        children: [
          DropdownButtonFormField<String>(
            initialValue: 'anthropic',
            items: const [
              DropdownMenuItem(value: 'anthropic', child: Text('Anthropic')),
              DropdownMenuItem(value: 'openai', child: Text('OpenAI')),
            ],
            onChanged: (_) {},
          ),
          TextField(controller: TextEditingController(text: 'model')),
          Switch(value: true, onChanged: (_) {}),
        ],
      ),
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
