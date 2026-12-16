import 'package:flutter/material.dart';

import 'ide_settings.dart';
import 'ide_theme.dart';

/// Settings — appearance (theme), editor behavior, and the
/// keybindings reference. Changes apply immediately and persist
/// to ~/.octra-studio.json via the shell's onChanged.
class SettingsTab extends StatelessWidget {
  final IdeSettings settings;
  final void Function() onChanged;

  const SettingsTab({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  Widget _section(String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: Ide.uiSize(15, color: Ide.bright, weight: FontWeight.w600)),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }

  Widget _themeCard(IdePalette p) {
    final selected = settings.theme == p.name;
    return GestureDetector(
      onTap: () {
        settings.theme = p.name;
        onChanged();
      },
      child: Container(
        width: 196,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.side,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: selected ? Ide.accent : Ide.lineSoft,
              width: selected ? 2 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mini workbench preview in the palette's own colors.
            Container(
              height: 64,
              decoration: BoxDecoration(
                color: p.bg,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: p.lineSoft),
              ),
              child: Row(
                children: [
                  Container(width: 16, color: p.activity),
                  Container(width: 34, color: p.side),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                              width: 64,
                              height: 6,
                              color: p.synKeyword),
                          const SizedBox(height: 5),
                          Container(
                              width: 88, height: 6, color: p.synType),
                          const SizedBox(height: 5),
                          Container(
                              width: 48,
                              height: 6,
                              color: p.synString),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(p.label,
                      style: Ide.uiSize(13,
                          color: p.text, weight: FontWeight.w600)),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 16, color: Ide.accent),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String hint, Widget control) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Ide.uiSize(13.5)),
                const SizedBox(height: 2),
                Text(hint, style: Ide.uiSize(12, color: Ide.faint)),
              ],
            ),
          ),
          control,
        ],
      ),
    );
  }

  Widget _segmented<T>(List<(T, String)> options, T value,
      void Function(T) onPick) {
    return Container(
      decoration: BoxDecoration(
        color: Ide.field,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (v, label) in options)
            GestureDetector(
              onTap: () => onPick(v),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
                decoration: BoxDecoration(
                  color: v == value ? Ide.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(label,
                    style: Ide.uiSize(12.5,
                        color: v == value ? Colors.white : Ide.muted)),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Settings',
                  style: Ide.uiSize(26,
                      color: Ide.bright, weight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                  'Workbench preferences, stored on this machine in '
                  '~/.octra-studio.json. Changes apply immediately.',
                  style: Ide.uiSize(13, color: Ide.muted)),
              const SizedBox(height: 28),
              _section('Appearance', [
                Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: [for (final p in idePalettes) _themeCard(p)],
                ),
              ]),
              _section('Editor', [
                _row(
                  'Font size',
                  'Base editor size; Ctrl+= / Ctrl+- zoom from here, '
                      'Ctrl+0 resets to it.',
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(Icons.remove, size: 16, color: Ide.muted),
                        onPressed: () {
                          settings.editorFontSize =
                              (settings.editorFontSize - 1).clamp(10, 22);
                          onChanged();
                        },
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                            '${settings.editorFontSize.toStringAsFixed(0)} px',
                            textAlign: TextAlign.center,
                            style: Ide.monoSize(13)),
                      ),
                      IconButton(
                        icon: Icon(Icons.add, size: 16, color: Ide.muted),
                        onPressed: () {
                          settings.editorFontSize =
                              (settings.editorFontSize + 1).clamp(10, 22);
                          onChanged();
                        },
                      ),
                    ],
                  ),
                ),
                _row(
                  'Tab size',
                  'Spaces inserted by Tab and each indent level.',
                  _segmented<int>(
                    const [(2, '2'), (4, '4'), (8, '8')],
                    settings.tabSize,
                    (v) {
                      settings.tabSize = v;
                      onChanged();
                    },
                  ),
                ),
                _row(
                  'Word wrap',
                  'Wrap long lines, or scroll sideways instead.',
                  Switch(
                    value: settings.wordWrap,
                    onChanged: (v) {
                      settings.wordWrap = v;
                      onChanged();
                    },
                  ),
                ),
                _row(
                  'Auto-save',
                  'Save the project shortly after edits stop. Only '
                      'after its first manual save (Ctrl+S).',
                  Switch(
                    value: settings.autoSave,
                    onChanged: (v) {
                      settings.autoSave = v;
                      onChanged();
                    },
                  ),
                ),
              ]),
              _section('Keybindings', [
                Text(
                    'Read-only reference for now — rebinding needs a '
                    'keymap layer over the shell and editor handlers.',
                    style: Ide.uiSize(12.5, color: Ide.faint)),
                const SizedBox(height: 12),
                for (final (keys, action) in ideKeybindings)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 190,
                          child: Text(keys,
                              style: Ide.monoSize(12.5, color: Ide.accent)),
                        ),
                        Expanded(
                            child: Text(action, style: Ide.uiSize(13))),
                      ],
                    ),
                  ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
