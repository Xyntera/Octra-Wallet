import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ide_theme.dart';

class PaletteItem {
  final String title;
  final String? subtitle;
  final VoidCallback run;
  const PaletteItem(this.title, this.run, {this.subtitle});
}

/// VS Code-style command palette / quick-open overlay: a centered
/// top input with a filtered, keyboard-navigable list.
class PaletteOverlay extends StatefulWidget {
  final String placeholder;
  final List<PaletteItem> items;
  final VoidCallback onClose;
  const PaletteOverlay({
    super.key,
    required this.placeholder,
    required this.items,
    required this.onClose,
  });

  @override
  State<PaletteOverlay> createState() => _PaletteOverlayState();
}

class _PaletteOverlayState extends State<PaletteOverlay> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  int _selected = 0;

  List<PaletteItem> get _filtered {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return widget.items;
    return widget.items
        .where((i) => i.title.toLowerCase().contains(q))
        .toList();
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _run(PaletteItem item) {
    widget.onClose();
    item.run();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final items = _filtered;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _selected = (_selected + 1).clamp(0, items.length - 1));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _selected = (_selected - 1).clamp(0, items.length - 1));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter && items.isNotEmpty) {
      _run(items[_selected.clamp(0, items.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    return Positioned.fill(
      child: GestureDetector(
        onTap: widget.onClose,
        child: Container(
          color: const Color(0x66000000),
          alignment: Alignment.topCenter,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: 620,
              margin: const EdgeInsets.only(top: 42),
              decoration: BoxDecoration(
                color: const Color(0xFF25252F),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Ide.line),
                boxShadow: const [
                  BoxShadow(color: Color(0xAA000000), blurRadius: 40, offset: Offset(0, 16)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Focus(
                    focusNode: _focus,
                    onKeyEvent: _onKey,
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      style: Ide.uiSize(14),
                      cursorColor: Ide.accent,
                      onChanged: (_) => setState(() => _selected = 0),
                      decoration: InputDecoration(
                        hintText: widget.placeholder,
                        hintStyle: Ide.uiSize(14, color: Ide.faint),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        isCollapsed: true,
                      ),
                    ),
                  ),
                  Container(height: 1, color: Ide.lineSoft),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 340),
                    child: items.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text('No matching results',
                                style: Ide.uiSize(13, color: Ide.muted)),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            itemCount: items.length,
                            itemBuilder: (_, i) {
                              final item = items[i];
                              final sel = i == _selected;
                              return GestureDetector(
                                onTap: () => _run(item),
                                child: Container(
                                  color: sel ? Ide.selection : Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 7),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(item.title,
                                            style: Ide.uiSize(13.5,
                                                color: sel ? Colors.white : Ide.text),
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                      if (item.subtitle != null)
                                        Text(item.subtitle!,
                                            style: Ide.uiSize(11.5, color: Ide.faint)),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
