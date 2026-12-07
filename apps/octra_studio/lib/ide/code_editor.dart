import 'package:flutter/material.dart';

import 'ide_theme.dart';

/// A TextEditingController that renders AML with syntax colors —
/// the classic Flutter code-editor approach (buildTextSpan).
class AmlController extends TextEditingController {
  AmlController({super.text});

  static const _keywords = {
    'Program', 'state', 'constructor', 'pub', 'fn', 'let', 'mut', 'if',
    'else', 'while', 'for', 'in', 'return', 'self', 'true', 'false',
    'struct', 'enum', 'impl', 'use', 'const', 'event', 'error', 'match',
    'break', 'continue',
  };
  static const _types = {
    'u8', 'u16', 'u32', 'u64', 'u128', 'i64', 'bool', 'address', 'string',
    'map', 'vec', 'option', 'bytes', 'void',
  };

  static final _token = RegExp(
      r'(//[^\n]*)' // comment
      r'|("(?:[^"\\]|\\.)*")' // string
      r'|(\b\d[\d_]*\b)' // number
      r'|([A-Za-z_][A-Za-z0-9_]*)' // identifier
      );

  @override
  TextSpan buildTextSpan(
      {required BuildContext context,
      TextStyle? style,
      required bool withComposing}) {
    final base = style ?? Ide.mono;
    final spans = <TextSpan>[];
    final text = this.text;
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start), style: base));
      }
      final tok = m.group(0)!;
      Color color;
      if (m.group(1) != null) {
        color = const Color(0xFF6A737D);
      } else if (m.group(2) != null) {
        color = const Color(0xFFCE9178);
      } else if (m.group(3) != null) {
        color = const Color(0xFFB5CEA8);
      } else if (_keywords.contains(tok)) {
        color = const Color(0xFFC792EA);
      } else if (_types.contains(tok)) {
        color = const Color(0xFF82AAFF);
      } else {
        // Function call: identifier followed by '('.
        final after = m.end < text.length ? text[m.end] : '';
        color = after == '(' ? const Color(0xFFFFCB6B) : base.color!;
      }
      spans.add(TextSpan(
          text: tok,
          style: base.copyWith(
              color: color,
              fontStyle:
                  m.group(1) != null ? FontStyle.italic : FontStyle.normal)));
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: base));
    }
    return TextSpan(style: base, children: spans);
  }
}

/// Editor with a line-number gutter and synchronized scrolling.
/// Reports cursor line/col through [onCursor].
class CodeEditor extends StatefulWidget {
  final AmlController controller;
  final void Function(int line, int col)? onCursor;
  const CodeEditor({super.key, required this.controller, this.onCursor});

  @override
  State<CodeEditor> createState() => _CodeEditorState();
}

class _CodeEditorState extends State<CodeEditor> {
  final _vScroll = ScrollController();
  final _gutterScroll = ScrollController();
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _vScroll.addListener(_syncGutter);
    widget.controller.addListener(_onChange);
  }

  @override
  void dispose() {
    _vScroll.removeListener(_syncGutter);
    widget.controller.removeListener(_onChange);
    _vScroll.dispose();
    _gutterScroll.dispose();
    super.dispose();
  }

  void _syncGutter() {
    if (_syncing || !_gutterScroll.hasClients) return;
    _syncing = true;
    _gutterScroll.jumpTo(_vScroll.offset);
    _syncing = false;
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    final sel = widget.controller.selection;
    if (sel.isValid && widget.onCursor != null) {
      final upTo = widget.controller.text
          .substring(0, sel.baseOffset.clamp(0, widget.controller.text.length));
      final lines = upTo.split('\n');
      widget.onCursor!(lines.length, lines.last.length + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lineCount = '\n'.allMatches(widget.controller.text).length + 1;
    final gutterWidth = (lineCount.toString().length * 9.0) + 22;
    return Container(
      color: Ide.bg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Gutter
          Container(
            width: gutterWidth,
            color: Ide.bg,
            child: ListView.builder(
              controller: _gutterScroll,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 12, right: 10),
              itemCount: lineCount,
              itemBuilder: (_, i) => SizedBox(
                height: 12.5 * 1.55,
                child: Text('${i + 1}',
                    textAlign: TextAlign.right,
                    style: Ide.monoSize(12.5, color: Ide.faint)),
              ),
            ),
          ),
          Container(width: 1, color: Ide.lineSoft),
          // Text
          Expanded(
            child: TextField(
              controller: widget.controller,
              scrollController: _vScroll,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              style: Ide.mono,
              cursorColor: Ide.accent,
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.fromLTRB(14, 12, 16, 24),
                isCollapsed: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
