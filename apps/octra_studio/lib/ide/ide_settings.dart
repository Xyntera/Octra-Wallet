import 'dart:convert';
import 'dart:io';

/// Workbench preferences: theme + editor behavior. Persisted
/// under the `ide` key of ~/.octra-studio.json, alongside the AI
/// settings in the same file (both writers merge, never clobber
/// each other's keys). Defaults reproduce the original look and
/// behavior exactly.
class IdeSettings {
  String theme; // 'dark' | 'navy' | 'light'
  double editorFontSize;
  int tabSize; // spaces per Tab / indent level
  bool wordWrap;
  bool autoSave;

  IdeSettings({
    this.theme = 'dark',
    this.editorFontSize = 13,
    this.tabSize = 2,
    this.wordWrap = true,
    this.autoSave = false,
  });

  static File get file {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return File('$home/.octra-studio.json');
  }

  Map<String, dynamic> toJson() => {
        'theme': theme,
        'editorFontSize': editorFontSize,
        'tabSize': tabSize,
        'wordWrap': wordWrap,
        'autoSave': autoSave,
      };

  static IdeSettings fromJson(dynamic json) {
    final s = IdeSettings();
    if (json is! Map) return s;
    final theme = json['theme']?.toString();
    if (theme == 'dark' || theme == 'navy' || theme == 'light') {
      s.theme = theme!;
    }
    final font = json['editorFontSize'];
    if (font is num) s.editorFontSize = font.toDouble().clamp(10, 22);
    final tab = json['tabSize'];
    if (tab is num && [2, 4, 8].contains(tab.toInt())) {
      s.tabSize = tab.toInt();
    }
    if (json['wordWrap'] is bool) s.wordWrap = json['wordWrap'] as bool;
    if (json['autoSave'] is bool) s.autoSave = json['autoSave'] as bool;
    return s;
  }

  /// Synchronous load so the saved theme applies before the
  /// first frame (no dark flash). Missing/corrupt file = defaults.
  static IdeSettings loadSync({File? from}) {
    try {
      final f = from ?? file;
      if (f.existsSync()) {
        final decoded = jsonDecode(f.readAsStringSync());
        if (decoded is Map) return fromJson(decoded['ide']);
      }
    } catch (_) {}
    return IdeSettings();
  }

  /// Merge-save: read the shared settings file, replace only the
  /// `ide` key, write back — AI settings survive untouched.
  Future<void> save({File? to}) async {
    try {
      final f = to ?? file;
      var root = <String, dynamic>{};
      if (await f.exists()) {
        final decoded = jsonDecode(await f.readAsString());
        if (decoded is Map<String, dynamic>) root = decoded;
      }
      root['ide'] = toJson();
      await f.writeAsString(jsonEncode(root));
    } catch (_) {}
  }
}

/// The workbench keybindings, as implemented in the shell and
/// editor key handlers. Shown read-only in Settings; rebinding
/// needs a keymap layer over those handlers (deferred).
const ideKeybindings = <(String, String)>[
  ('Ctrl+Shift+P', 'Command palette'),
  ('Ctrl+P', 'Quick open (file or tab)'),
  ('Ctrl+S', 'Save project'),
  ('Ctrl+B', 'Toggle sidebar'),
  ('Ctrl+J', 'Toggle panel'),
  ('Ctrl+F', 'Find in editor'),
  ('Ctrl+H', 'Find & replace'),
  ('Ctrl+G', 'Go to line'),
  ('Ctrl+= / Ctrl+-', 'Editor zoom in / out'),
  ('Ctrl+0', 'Reset editor zoom'),
  ('Ctrl+\\', 'Split editor'),
  ('Ctrl+1 / Ctrl+2', 'Focus primary / split group'),
  ('Tab / Shift+Tab', 'Indent / dedent (tab size from Settings)'),
  ('Enter', 'New line with auto-indent'),
];
