import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/ide_settings.dart';
import 'package:octra_studio/ide/ide_theme.dart';

void main() {
  group('IdeSettings', () {
    test('defaults reproduce the original look and behavior', () {
      final s = IdeSettings();
      expect(s.theme, 'dark');
      expect(s.editorFontSize, 13);
      expect(s.tabSize, 2);
      expect(s.wordWrap, isTrue);
      expect(s.autoSave, isFalse);
    });

    test('fromJson validates and clamps', () {
      final s = IdeSettings.fromJson({
        'theme': 'light',
        'editorFontSize': 99,
        'tabSize': 4,
        'wordWrap': false,
        'autoSave': true,
      });
      expect(s.theme, 'light');
      expect(s.editorFontSize, 22);
      expect(s.tabSize, 4);
      expect(s.wordWrap, isFalse);
      expect(s.autoSave, isTrue);

      final bad = IdeSettings.fromJson(
          {'theme': 'solarized', 'tabSize': 3, 'editorFontSize': 'big'});
      expect(bad.theme, 'dark');
      expect(bad.tabSize, 2);
      expect(bad.editorFontSize, 13);
      expect(IdeSettings.fromJson('garbage').theme, 'dark');
      expect(IdeSettings.fromJson(null).theme, 'dark');
    });

    test('save merges into the shared file without clobbering AI keys',
        () async {
      final dir = await Directory.systemTemp.createTemp('ide-settings');
      final file = File('${dir.path}/.octra-studio.json');
      await file.writeAsString(jsonEncode({
        'provider': 'anthropic',
        'bridgeToken': 'keep-me',
      }));
      final s = IdeSettings(theme: 'navy', tabSize: 8, autoSave: true);
      await s.save(to: file);
      final root = jsonDecode(await file.readAsString()) as Map;
      expect(root['provider'], 'anthropic');
      expect(root['bridgeToken'], 'keep-me');
      expect((root['ide'] as Map)['theme'], 'navy');

      final loaded = IdeSettings.loadSync(from: file);
      expect(loaded.theme, 'navy');
      expect(loaded.tabSize, 8);
      expect(loaded.autoSave, isTrue);
      await dir.delete(recursive: true);
    });

    test('loadSync on missing/corrupt file gives defaults', () async {
      final dir = await Directory.systemTemp.createTemp('ide-settings2');
      expect(
          IdeSettings.loadSync(from: File('${dir.path}/nope.json')).theme,
          'dark');
      final corrupt = File('${dir.path}/bad.json');
      await corrupt.writeAsString('{not json');
      expect(IdeSettings.loadSync(from: corrupt).theme, 'dark');
      await dir.delete(recursive: true);
    });
  });

  group('Ide palettes', () {
    tearDown(() => Ide.applyTheme('dark'));

    test('dark palette is the original look', () {
      Ide.applyTheme('dark');
      expect(Ide.bg, const Color(0xFF14141B));
      expect(Ide.side, const Color(0xFF1B1B26));
      expect(Ide.accent, const Color(0xFF0A84FF));
      expect(Ide.bright, const Color(0xFFFFFFFF));
      expect(Ide.palette.brightness, Brightness.dark);
    });

    test('switching themes recolors through Ide', () {
      Ide.applyTheme('light');
      expect(Ide.themeName, 'light');
      expect(Ide.bg, const Color(0xFFFFFFFF));
      expect(Ide.palette.brightness, Brightness.light);
      Ide.applyTheme('navy');
      expect(Ide.bg, const Color(0xFF0A1120));
      expect(Ide.palette.brightness, Brightness.dark);
    });

    test('unknown theme falls back to dark', () {
      Ide.applyTheme('does-not-exist');
      expect(Ide.themeName, 'dark');
    });

    test('every palette defines syntax colors', () {
      for (final p in idePalettes) {
        expect(p.synKeyword, isNotNull);
        expect(p.synString, isNot(p.bg));
      }
      expect(idePalettes.map((p) => p.name),
          containsAll(['dark', 'navy', 'light']));
    });
  });
}
