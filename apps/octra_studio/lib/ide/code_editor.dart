import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
        color = Ide.palette.synComment;
      } else if (m.group(2) != null) {
        color = Ide.palette.synString;
      } else if (m.group(3) != null) {
        color = Ide.palette.synNumber;
      } else if (_keywords.contains(tok)) {
        color = Ide.palette.synKeyword;
      } else if (_types.contains(tok)) {
        color = Ide.palette.synType;
      } else {
        // Function call: identifier followed by '('.
        final after = m.end < text.length ? text[m.end] : '';
        color = after == '(' ? Ide.palette.synCall : base.color!;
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

/// The workbench code editor: line-number gutter with a current-line
/// marker, find & replace bar, go-to-line, zoom, Tab indentation,
/// Enter auto-indent and bracket auto-close / type-over — the
/// editing behaviors a developer expects, on a plain Flutter field.
class CodeEditor extends StatefulWidget {
  final AmlController controller;
  final void Function(int line, int col)? onCursor;

  /// 1-based lines carrying a live-compile diagnostic; rendered
  /// as a red gutter marker + red line number.
  final Set<int> diagnosticLines;

  /// Editor preferences from Settings. [fontSize] is the base
  /// size (Ctrl+= zoom adjusts from there until it changes in
  /// Settings again); [tabSize] is spaces per indent level;
  /// [wordWrap] off gives horizontal scrolling instead of
  /// wrapped lines.
  final double fontSize;
  final int tabSize;
  final bool wordWrap;
  const CodeEditor({
    super.key,
    required this.controller,
    this.onCursor,
    this.diagnosticLines = const {},
    this.fontSize = 13,
    this.tabSize = 2,
    this.wordWrap = true,
  });

  @override
  State<CodeEditor> createState() => CodeEditorState();
}

class CodeEditorState extends State<CodeEditor> {
  final _vScroll = ScrollController();
  final _gutterScroll = ScrollController();
  final _findQuery = TextEditingController();
  final _replaceQuery = TextEditingController();
  bool _syncing = false;
  double _fontSize = 13;
  int _cursorLine = 1;
  bool _findVisible = false;
  bool _replaceMode = false;
  List<int> _matches = const [];
  int _matchIndex = 0;

  AmlController get _c => widget.controller;
  double get _lineHeight => _fontSize * 1.55;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.fontSize;
    _vScroll.addListener(_syncGutter);
    _c.addListener(_onChange);
  }

  @override
  void didUpdateWidget(CodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize) _fontSize = widget.fontSize;
  }

  @override
  void dispose() {
    _vScroll.removeListener(_syncGutter);
    _c.removeListener(_onChange);
    _vScroll.dispose();
    _gutterScroll.dispose();
    _findQuery.dispose();
    _replaceQuery.dispose();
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
    final sel = _c.selection;
    if (sel.isValid) {
      final upTo =
          _c.text.substring(0, sel.baseOffset.clamp(0, _c.text.length));
      final lines = upTo.split('\n');
      _cursorLine = lines.length;
      widget.onCursor?.call(lines.length, lines.last.length + 1);
    }
    setState(() {});
  }

  // ── public controls (driven by the shell) ─────────────────────

  void showFind({bool replace = false}) {
    setState(() {
      _findVisible = true;
      _replaceMode = replace;
      final sel = _c.selection;
      if (sel.isValid && !sel.isCollapsed) {
        _findQuery.text = _c.text.substring(sel.start, sel.end);
      }
    });
    _recomputeMatches();
  }

  void hideFind() => setState(() => _findVisible = false);

  void zoom(double delta) {
    setState(() => _fontSize = (_fontSize + delta).clamp(10, 22));
  }

  void resetZoom() => setState(() => _fontSize = widget.fontSize);

  void goToLine(int line) {
    final lines = _c.text.split('\n');
    final target = line.clamp(1, lines.length);
    var offset = 0;
    for (var i = 0; i < target - 1; i++) {
      offset += lines[i].length + 1;
    }
    _c.selection = TextSelection.collapsed(offset: offset);
  }

  // ── find & replace ────────────────────────────────────────────

  void _recomputeMatches() {
    final q = _findQuery.text;
    if (q.isEmpty) {
      setState(() => _matches = const []);
      return;
    }
    final hay = _c.text.toLowerCase();
    final needle = q.toLowerCase();
    final found = <int>[];
    var from = 0;
    while (true) {
      final i = hay.indexOf(needle, from);
      if (i < 0) break;
      found.add(i);
      from = i + 1;
    }
    setState(() {
      _matches = found;
      _matchIndex = 0;
    });
  }

  void _jumpToMatch(int index) {
    if (_matches.isEmpty) return;
    final i = index % _matches.length;
    final start = _matches[i];
    setState(() => _matchIndex = i);
    _c.selection = TextSelection(
        baseOffset: start, extentOffset: start + _findQuery.text.length);
  }

  void _findNext() {
    if (_matches.isEmpty) _recomputeMatches();
    final after = _c.selection.isValid ? _c.selection.start : -1;
    var next = _matches.indexWhere((m) => m > after);
    if (next < 0) next = 0;
    _jumpToMatch(next);
  }

  void _findPrev() {
    if (_matches.isEmpty) _recomputeMatches();
    final before = _c.selection.isValid ? _c.selection.start : 1 << 30;
    var prev = -1;
    for (var i = 0; i < _matches.length; i++) {
      if (_matches[i] < before) prev = i;
    }
    _jumpToMatch(prev < 0 ? _matches.length - 1 : prev);
  }

  void _replaceNext() {
    final q = _findQuery.text;
    if (q.isEmpty) return;
    final sel = _c.selection;
    if (sel.isValid &&
        !sel.isCollapsed &&
        _c.text.substring(sel.start, sel.end).toLowerCase() == q.toLowerCase()) {
      _setText(
        _c.text.replaceRange(sel.start, sel.end, _replaceQuery.text),
        sel.start + _replaceQuery.text.length,
      );
      _recomputeMatches();
    }
    _findNext();
  }

  void _replaceAll() {
    final q = _findQuery.text;
    if (q.isEmpty) return;
    final count = _matches.length;
    if (count == 0) return;
    final next = _c.text.replaceAll(
        RegExp(RegExp.escape(q), caseSensitive: false), _replaceQuery.text);
    _setText(next, 0);
    _recomputeMatches();
  }

  // ── editing behaviors ─────────────────────────────────────────

  void _setText(String text, int cursor) {
    _c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor.clamp(0, text.length)),
    );
  }

  static const _pairs = {'(': ')', '{': '}', '[': ']', '"': '"'};
  static const _closers = {')', '}', ']', '"'};

  KeyEventResult _onEditorKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final sel = _c.selection;
    if (!sel.isValid) return KeyEventResult.ignored;
    final text = _c.text;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.tab) {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      if (!shift && sel.isCollapsed) {
        final indent = ' ' * widget.tabSize;
        _setText(text.replaceRange(sel.start, sel.end, indent),
            sel.start + indent.length);
      } else {
        // Dedent the cursor's line by up to one indent level.
        final lineStart = text.lastIndexOf('\n', sel.start - 1) + 1;
        var remove = 0;
        while (remove < widget.tabSize &&
            lineStart + remove < text.length &&
            text[lineStart + remove] == ' ') {
          remove++;
        }
        if (remove > 0) {
          _setText(text.replaceRange(lineStart, lineStart + remove, ''),
              sel.start - remove);
        }
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed) {
      final lineStart = sel.start == 0
          ? 0
          : text.lastIndexOf('\n', sel.start - 1) + 1;
      final lineUpTo = text.substring(lineStart, sel.start);
      final indent = RegExp(r'^[ ]*').firstMatch(lineUpTo)?.group(0) ?? '';
      final extra =
          lineUpTo.trimRight().endsWith('{') ? ' ' * widget.tabSize : '';
      final insert = '\n$indent$extra';
      _setText(text.replaceRange(sel.start, sel.end, insert),
          sel.start + insert.length);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.backspace && sel.isCollapsed && sel.start > 0) {
      final prev = text[sel.start - 1];
      final next = sel.start < text.length ? text[sel.start] : '';
      if (_pairs[prev] == next) {
        _setText(text.replaceRange(sel.start - 1, sel.start + 1, ''),
            sel.start - 1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final ch = event.character;
    if (ch != null && ch.length == 1 && sel.isCollapsed) {
      // Type-over an existing closer.
      if (_closers.contains(ch) &&
          sel.start < text.length &&
          text[sel.start] == ch) {
        _c.selection = TextSelection.collapsed(offset: sel.start + 1);
        return KeyEventResult.handled;
      }
      // Auto-close an opener.
      if (_pairs.containsKey(ch)) {
        if (ch == '"') {
          final prevOk = sel.start == 0 ||
              !RegExp(r'[A-Za-z0-9_]').hasMatch(text[sel.start - 1]);
          if (!prevOk) return KeyEventResult.ignored;
        }
        _setText(
          text.replaceRange(sel.start, sel.end, '$ch${_pairs[ch]}'),
          sel.start + 1,
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // ── build ─────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final lineCount = '\n'.allMatches(_c.text).length + 1;
    final gutterWidth = (lineCount.toString().length * 9.0) + 24;
    final style = Ide.mono.copyWith(fontSize: _fontSize, height: 1.55);
    return Container(
      color: Ide.bg,
      child: Stack(
        children: [
          Row(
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
                  itemBuilder: (_, i) => Container(
                    height: _lineHeight,
                    alignment: Alignment.centerRight,
                    decoration: BoxDecoration(
                      border: Border(
                        right: BorderSide(
                          color: i + 1 == _cursorLine
                              ? Ide.accent
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (widget.diagnosticLines.contains(i + 1))
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: Ide.red,
                              shape: BoxShape.circle,
                            ),
                          ),
                        Text('${i + 1}',
                            style: Ide.monoSize(_fontSize,
                                color: widget.diagnosticLines
                                        .contains(i + 1)
                                    ? Ide.red
                                    : i + 1 == _cursorLine
                                        ? Ide.text
                                        : Ide.faint)),
                      ],
                    ),
                  ),
                ),
              ),
              Container(width: 1, color: Ide.lineSoft),
              // Text
              Expanded(
                child: Focus(
                  onKeyEvent: _onEditorKey,
                  child: _textField(style),
                ),
              ),
            ],
          ),
          if (_findVisible) _findBar(),
        ],
      ),
    );
  }

  Widget _textField(TextStyle style) {
    final field = TextField(
      controller: _c,
      scrollController: _vScroll,
      maxLines: null,
      expands: true,
      keyboardType: TextInputType.multiline,
      style: style,
      cursorColor: Ide.accent,
      decoration: const InputDecoration(
        border: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.fromLTRB(14, 12, 16, 24),
        isCollapsed: true,
      ),
    );
    if (widget.wordWrap) return field;
    // No wrap: TextField has no softWrap switch, so give it a
    // wide canvas inside a horizontal scroll view. Lines scroll
    // sideways instead of wrapping (lines beyond the canvas
    // width still wrap at its edge).
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(width: 4000, child: field),
    );
  }

  Widget _findBar() {
    Widget smallBtn(IconData icon, VoidCallback run, String tip) => Tooltip(
          message: tip,
          child: GestureDetector(
            onTap: run,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Icon(icon, size: 15, color: Ide.muted),
            ),
          ),
        );
    InputDecoration dec(String hint) => InputDecoration(
          hintText: hint,
          hintStyle: Ide.uiSize(12, color: Ide.faint),
          filled: true,
          fillColor: Ide.fieldAlt,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(5),
              borderSide: BorderSide.none),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          isCollapsed: true,
        );
    return Positioned(
      top: 8,
      right: 14,
      child: Container(
        width: 380,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Ide.raised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Ide.line),
          boxShadow: const [
            BoxShadow(color: Color(0x88000000), blurRadius: 18, offset: Offset(0, 6)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _findQuery,
                    style: Ide.uiSize(12.5),
                    decoration: dec('Find'),
                    onChanged: (_) => _recomputeMatches(),
                    onSubmitted: (_) => _findNext(),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _findQuery.text.isEmpty
                      ? ''
                      : _matches.isEmpty
                          ? 'No results'
                          : '${_matchIndex + 1} of ${_matches.length}',
                  style: Ide.uiSize(11, color: Ide.faint),
                ),
                smallBtn(Icons.keyboard_arrow_up, _findPrev, 'Previous (Shift+Enter)'),
                smallBtn(Icons.keyboard_arrow_down, _findNext, 'Next (Enter)'),
                smallBtn(Icons.close, hideFind, 'Close (Esc)'),
              ],
            ),
            if (_replaceMode) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _replaceQuery,
                      style: Ide.uiSize(12.5),
                      decoration: dec('Replace'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: _replaceNext,
                    child: Text('Replace', style: Ide.uiSize(12)),
                  ),
                  TextButton(
                    onPressed: _replaceAll,
                    child: Text('All', style: Ide.uiSize(12)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
