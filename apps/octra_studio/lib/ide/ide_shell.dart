import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/rpc.dart';
import 'package:ouqro_wallet/wallet.dart';

import '../pages/circle_manager.dart';
import 'agent_tools.dart';
import 'ai_panel.dart';
import 'ai_settings.dart';
import 'chain_tools.dart';
import 'circle_studio_tab.dart';
import 'code_editor.dart';
import 'dev_tools_tab.dart';
import 'fhe_playground_tab.dart';
import 'docs_view.dart';
import 'privacy_tab.dart';
import 'studio_bridge.dart';
import 'wallet_tab.dart';
import 'diagnostics.dart';
import 'ide_settings.dart';
import 'ide_state.dart';
import 'settings_tab.dart';
import 'tx_queue.dart';
import 'ide_theme.dart';
import 'palette.dart';
import 'welcome.dart';

/// The OctraStudio workbench: VS Code's chrome — title bar with a
/// command center, activity bar, side bar, tabbed editor, panel and
/// an indigo status bar — over the studio's real tools.
class IdeShell extends StatefulWidget {
  const IdeShell({super.key});

  @override
  State<IdeShell> createState() => _IdeShellState();
}

class _IdeShellState extends State<IdeShell> {
  final ide = IdeController();
  final _params = TextEditingController();
  final _programAddr = TextEditingController();
  AiSettings? _aiSettings;
  final _ideSettings = IdeSettings.loadSync();
  StudioBridge? _bridge;
  AgentEngine? _engine;
  final _keys = FocusNode();
  final _editorKeys = <String, GlobalKey<CodeEditorState>>{};
  // Simple by default (the design direction): the inspector
  // stays hidden until you compile or ask for it.
  bool _inspectorVisible = false;

  @override
  void initState() {
    super.initState();
    Ide.applyTheme(_ideSettings.theme);
    ide.autoSaveEnabled = _ideSettings.autoSave;
    // Start the Studio Bridge so an external AI (Claude, Muse,
    // scripts) can connect from the moment the studio opens.
    AiSettings.load().then((s) async {
      _aiSettings = s;
      _engine = AgentEngine(
        ide: ide,
        ctrlOf: () => context.read<WalletController>(),
        settings: _ideSettings,
        onSettingsChanged: _applySettings,
      );
      _bridge = StudioBridge(
        ide: ide,
        ctrlOf: () => context.read<WalletController>(),
        settings: s,
      );
      _bridge!.engine = _engine;
      _bridge!.remote = s.bridgeRemote;
      await _bridge!.start();
      if (mounted) setState(() {});
    });
  }

  GlobalKey<CodeEditorState> _editorKeyFor(String path, int group) =>
      _editorKeys.putIfAbsent(
          '$group:$path', () => GlobalKey<CodeEditorState>());

  CodeEditorState? get _activeEditor {
    final tab = ide.focusedTab;
    if (tab.special) return null;
    return _editorKeys['${ide.focusedGroup}:${tab.id}']?.currentState;
  }

  Future<void> _goToLineFlow() async {
    final ed = _activeEditor;
    if (ed == null) return;
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = TextEditingController();
        return AlertDialog(
          backgroundColor: Ide.raised,
          title: Text('Go to line',
              style:
                  Ide.uiSize(15, color: Ide.bright, weight: FontWeight.w600)),
          content: TextField(
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.number,
            style: Ide.uiSize(14),
            decoration: const InputDecoration(hintText: 'Line number'),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, c.text),
                child: const Text('Go')),
          ],
        );
      },
    );
    final n = int.tryParse(input ?? '');
    if (n != null) ed.goToLine(n);
  }

  WalletController get _ctrl => context.read<WalletController>();

  void _applySettings() {
    Ide.applyTheme(_ideSettings.theme);
    ide.autoSaveEnabled = _ideSettings.autoSave;
    _ideSettings.save();
    setState(() {});
  }

  @override
  void dispose() {
    _bridge?.stop();
    _params.dispose();
    _programAddr.dispose();
    _keys.dispose();
    ide.dispose();
    super.dispose();
  }

  // ── actions ──────────────────────────────────────────────────────

  Future<void> _toggleNetwork() async {
    final ctrl = _ctrl;
    final target = ctrl.isDevnetSync ? 'mainnet' : 'devnet';
    await ctrl.setNetworkProfile(
      target,
      rpcUrl: target == 'devnet'
          ? ctrl.devnetRpcBaseUrlSync
          : ctrl.mainnetRpcBaseUrlSync,
      explorerUrl: target == 'devnet'
          ? ctrl.devnetExplorerBaseUrlSync
          : ctrl.mainnetExplorerBaseUrlSync,
    );
    ide.log('Studio', 'Network switched to $target.');
  }

  Future<void> _deployFlow() async {
    if (ide.compileResult == null) {
      await ide.compile(_ctrl);
      if (ide.compileResult == null) return;
    }
    if (!mounted) return;
    final ctrl = _ctrl;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.raised,
        title: Text('Deploy program?',
            style: Ide.uiSize(17, color: Ide.bright, weight: FontWeight.w600)),
        content: Text(
            'Network: ${ctrl.isDevnetSync ? 'devnet' : 'mainnet'}\n'
            'Base fee: ${ide.deployFeeOu} ou (the node minimum applies '
            'when it is a sanctioned multiple)\n\n'
            'The contract address is computed by the node from the '
            'bytecode and your deploy nonce.',
            style: Ide.uiSize(13.5, color: Ide.muted)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Deploy')),
        ],
      ),
    );
    if (ok == true) await ide.deploy(_ctrl, params: _params.text);
  }

  Future<void> _openProjectFlow() async {
    final names = await ide.savedProjectNames();
    if (!mounted) return;
    if (names.isEmpty) {
      ide.log('Studio', 'No saved projects yet (~/OctraStudioProjects).');
      return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.raised,
        title: Text('Open project',
            style: Ide.uiSize(16, color: Ide.bright, weight: FontWeight.w600)),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final n in names)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.folder_open_outlined,
                      size: 17, color: Ide.accent),
                  title:
                      Text(n.replaceAll('.json', ''), style: Ide.uiSize(13.5)),
                  onTap: () => Navigator.pop(ctx, n),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ],
      ),
    );
    if (picked != null) await ide.openProjectFile(picked);
  }

  List<PaletteItem> _commands() {
    return [
      PaletteItem('Octra: Compile Project', () => ide.compile(_ctrl),
          subtitle: 'node compile'),
      PaletteItem('Octra: Deploy Program…', _deployFlow,
          subtitle: 'program_deploy'),
      PaletteItem('Project: Save', () => ide.saveProject(),
          subtitle: '~/OctraStudioProjects'),
      PaletteItem('Project: Open…', _openProjectFlow),
      PaletteItem('Project: New', ide.newProject),
      PaletteItem('File: New File', ide.addFile, subtitle: 'editor'),
      for (final t in IdeController.templates.keys)
        PaletteItem('Template: $t', () => ide.loadTemplate(t),
            subtitle: 'new project'),
      PaletteItem(
          'View: Welcome', () => ide.openTab(const IdeTab.special('welcome'))),
      PaletteItem('View: Circle Studio',
          () => ide.openTab(const IdeTab.special('circle-studio'))),
      PaletteItem('View: Circle Manager',
          () => ide.openTab(const IdeTab.special('circle-manager'))),
      PaletteItem('View: Developer Tools',
          () => ide.openTab(const IdeTab.special('dev-tools'))),
      PaletteItem('View: Chain Tools (Bridge & Swap)',
          () => ide.openTab(const IdeTab.special('chain-tools'))),
      PaletteItem('View: Privacy Tools',
          () => ide.openTab(const IdeTab.special('privacy'))),
      PaletteItem('View: FHE Playground',
          () => ide.openTab(const IdeTab.special('fhe-playground')),
          subtitle: 'read-only PVAC explorer'),
      PaletteItem('View: Documentation',
          () => ide.openTab(const IdeTab.special('docs'))),
      PaletteItem(
          'View: AI Assistant', () => ide.openTab(const IdeTab.special('ai'))),
      PaletteItem(
          'View: Wallet', () => ide.openTab(const IdeTab.special('wallet'))),
      PaletteItem(
          'View: Settings', () => ide.openTab(const IdeTab.special('settings')),
          subtitle: 'theme · editor · keybindings'),
      PaletteItem('View: Explorer', () => ide.setSideView(SideView.explorer)),
      PaletteItem('View: Search', () => ide.setSideView(SideView.search)),
      PaletteItem('View: Circles', () => ide.setSideView(SideView.circles)),
      PaletteItem('View: Contracts', () => ide.setSideView(SideView.contracts)),
      PaletteItem('View: Accounts', () => ide.setSideView(SideView.accounts)),
      PaletteItem('Network: Switch devnet/mainnet', _toggleNetwork),
      PaletteItem('Panel: Problems', () => ide.showPanel(PanelTab.problems)),
      PaletteItem('Panel: Output', () => ide.showPanel(PanelTab.output)),
      PaletteItem('Panel: Console', () => ide.showPanel(PanelTab.console)),
      PaletteItem(
          'Panel: Transactions', () => ide.showPanel(PanelTab.transactions)),
      PaletteItem('View: Split Editor', () => ide.openInSplit(ide.focusedTab),
          subtitle: 'Ctrl+\\'),
      PaletteItem('View: Close Split', ide.closeSplit),
      PaletteItem('View: Focus Primary Group', () => ide.focusGroup(0),
          subtitle: 'Ctrl+1'),
      PaletteItem('View: Focus Split Group', () => ide.focusGroup(1),
          subtitle: 'Ctrl+2'),
    ];
  }

  List<PaletteItem> _quickItems() {
    return [
      for (final p in ide.savedFiles.keys)
        PaletteItem(p, () => ide.openFile(p), subtitle: ide.projectName),
      PaletteItem('Welcome', () => ide.openTab(const IdeTab.special('welcome')),
          subtitle: 'tab'),
      PaletteItem('Circle Studio',
          () => ide.openTab(const IdeTab.special('circle-studio')),
          subtitle: 'tab'),
      PaletteItem('Circle Manager',
          () => ide.openTab(const IdeTab.special('circle-manager')),
          subtitle: 'tab'),
      PaletteItem('Developer Tools',
          () => ide.openTab(const IdeTab.special('dev-tools')),
          subtitle: 'tab'),
      PaletteItem(
          'Chain Tools', () => ide.openTab(const IdeTab.special('chain-tools')),
          subtitle: 'tab'),
      PaletteItem('Privacy', () => ide.openTab(const IdeTab.special('privacy')),
          subtitle: 'tab'),
      PaletteItem('FHE Playground',
          () => ide.openTab(const IdeTab.special('fhe-playground')),
          subtitle: 'tab'),
      PaletteItem(
          'Documentation', () => ide.openTab(const IdeTab.special('docs')),
          subtitle: 'tab'),
      PaletteItem('AI Assistant', () => ide.openTab(const IdeTab.special('ai')),
          subtitle: 'tab'),
      PaletteItem('Wallet', () => ide.openTab(const IdeTab.special('wallet')),
          subtitle: 'tab'),
      PaletteItem(
          'Settings', () => ide.openTab(const IdeTab.special('settings')),
          subtitle: 'tab'),
    ];
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final ctrlKey = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!ctrlKey) return KeyEventResult.ignored;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final key = event.logicalKey;
    if (shift && key == LogicalKeyboardKey.keyP) {
      setState(() => ide.paletteOpen = true);
      return KeyEventResult.handled;
    }
    if (!shift && key == LogicalKeyboardKey.keyP) {
      setState(() => ide.quickOpenOpen = true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyB) {
      setState(() => ide.sidebarVisible = !ide.sidebarVisible);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      setState(() => ide.panelVisible = !ide.panelVisible);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      ide.saveProject();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _activeEditor?.showFind();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyH) {
      _activeEditor?.showFind(replace: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyG) {
      _goToLineFlow();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.add) {
      _activeEditor?.zoom(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus) {
      _activeEditor?.zoom(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit0) {
      _activeEditor?.resetZoom();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backslash) {
      ide.openInSplit(ide.focusedTab);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit1) {
      ide.focusGroup(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit2) {
      ide.focusGroup(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── build ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    ide.attachWallet(context.read<WalletController>());
    final ctrl = context.watch<WalletController>();
    return IdeMaterialRoot(
      child: ListenableBuilder(
        listenable: ide,
        builder: (context, _) {
          return Focus(
            focusNode: _keys,
            autofocus: true,
            onKeyEvent: _onKey,
            child: Stack(
              children: [
                Column(
                  children: [
                    _titleBar(ctrl),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _activityBar(),
                          if (ide.sidebarVisible) _sidebar(ctrl),
                          Expanded(
                            child: Column(
                              children: [
                                _breadcrumbs(),
                                Expanded(child: _editorGroups(ctrl)),
                                if (ide.panelVisible) _panel(ctrl),
                              ],
                            ),
                          ),
                          if (_inspectorVisible) _inspector(ctrl),
                        ],
                      ),
                    ),
                    _statusBar(ctrl),
                  ],
                ),
                if (ide.paletteOpen)
                  PaletteOverlay(
                    placeholder:
                        '> Type a command — compile, deploy, templates, views…',
                    items: _commands(),
                    onClose: () => setState(() => ide.paletteOpen = false),
                  ),
                if (ide.quickOpenOpen)
                  PaletteOverlay(
                    placeholder: 'Type a file or tab name…',
                    items: _quickItems(),
                    onClose: () => setState(() => ide.quickOpenOpen = false),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _titleBar(WalletController ctrl) {
    Widget menu(String label, Map<String, VoidCallback> items) {
      return PopupMenuButton<String>(
        tooltip: '',
        color: Ide.raised,
        onSelected: (k) => items[k]?.call(),
        itemBuilder: (_) => [
          for (final e in items.entries)
            PopupMenuItem(
                value: e.key,
                height: 34,
                child: Text(e.key, style: Ide.uiSize(13))),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Text(label, style: Ide.uiSize(12.5, color: Ide.muted)),
        ),
      );
    }

    return Container(
      height: 42,
      color: Ide.titlebar,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
                color: Ide.accent, borderRadius: BorderRadius.circular(6)),
            child: const Icon(Icons.terminal, size: 13, color: Colors.white),
          ),
          const SizedBox(width: 8),
          menu('File', {
            'New Project': ide.newProject,
            'Open Project…': _openProjectFlow,
            'Save Project  (Ctrl+S)': () => ide.saveProject(),
            'New File': ide.addFile,
          }),
          menu('View', {
            'Command Palette  (Ctrl+Shift+P)': () =>
                setState(() => ide.paletteOpen = true),
            'Quick Open  (Ctrl+P)': () =>
                setState(() => ide.quickOpenOpen = true),
            'Find  (Ctrl+F)': () => _activeEditor?.showFind(),
            'Replace  (Ctrl+H)': () => _activeEditor?.showFind(replace: true),
            'Go to Line  (Ctrl+G)': _goToLineFlow,
            'Zoom In  (Ctrl+=)': () => _activeEditor?.zoom(1),
            'Zoom Out  (Ctrl+-)': () => _activeEditor?.zoom(-1),
            'Reset Zoom  (Ctrl+0)': () => _activeEditor?.resetZoom(),
            'Toggle Sidebar  (Ctrl+B)': () =>
                setState(() => ide.sidebarVisible = !ide.sidebarVisible),
            'Toggle Panel  (Ctrl+J)': () =>
                setState(() => ide.panelVisible = !ide.panelVisible),
            'Toggle Inspector': () =>
                setState(() => _inspectorVisible = !_inspectorVisible),
            'Split Editor  (Ctrl+\\)': () => ide.openInSplit(ide.focusedTab),
            'Close Split': ide.closeSplit,
            'Welcome': () => ide.openTab(const IdeTab.special('welcome')),
          }),
          menu('Run', {
            'Compile Project': () => ide.compile(_ctrl),
            'Deploy Program…': _deployFlow,
          }),
          const Spacer(),
          // Command center
          GestureDetector(
            onTap: () => setState(() => ide.paletteOpen = true),
            child: Container(
              width: 430,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Ide.fieldAlt,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: Ide.lineSoft),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.search, size: 13, color: Ide.faint),
                  const SizedBox(width: 7),
                  Text('${ide.projectName} · ${ctrl.activeNetworkLabelSync}',
                      style: Ide.uiSize(12, color: Ide.muted)),
                ],
              ),
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Toggle sidebar (Ctrl+B)',
            icon: Icon(Icons.view_sidebar_outlined, size: 17, color: Ide.muted),
            onPressed: () =>
                setState(() => ide.sidebarVisible = !ide.sidebarVisible),
          ),
          IconButton(
            tooltip: 'Toggle panel (Ctrl+J)',
            icon: Icon(Icons.view_agenda_outlined, size: 17, color: Ide.muted),
            onPressed: () =>
                setState(() => ide.panelVisible = !ide.panelVisible),
          ),
          IconButton(
            tooltip: 'Toggle inspector',
            icon: Icon(Icons.view_column_outlined, size: 17, color: Ide.muted),
            onPressed: () =>
                setState(() => _inspectorVisible = !_inspectorVisible),
          ),
        ],
      ),
    );
  }

  Widget _activityBar() {
    Widget item(IconData icon, SideView view, String tip) {
      final active = ide.sideView == view && ide.sidebarVisible;
      return Tooltip(
        message: tip,
        child: GestureDetector(
          onTap: () => ide.setSideView(view),
          child: Container(
            width: 52,
            height: 48,
            decoration: BoxDecoration(
              border: Border(
                  left: BorderSide(
                      color: active ? Ide.accent : Colors.transparent,
                      width: 2)),
            ),
            child: Icon(icon, size: 23, color: active ? Ide.bright : Ide.faint),
          ),
        ),
      );
    }

    return Container(
      width: 52,
      color: Ide.activity,
      child: Column(
        children: [
          item(Icons.copy_outlined, SideView.explorer, 'Explorer'),
          item(Icons.search, SideView.search, 'Search'),
          item(Icons.hub_outlined, SideView.circles, 'Circles'),
          item(Icons.code, SideView.contracts, 'Contracts & Deploy'),
          item(Icons.account_circle_outlined, SideView.accounts, 'Accounts'),
          Tooltip(
            message: 'Chain Tools — Bridge & Swap',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('chain-tools')),
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(Icons.swap_horiz, size: 22, color: Ide.faint),
              ),
            ),
          ),
          Tooltip(
            message: 'Privacy Tools',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('privacy')),
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(Icons.shield_outlined, size: 22, color: Ide.faint),
              ),
            ),
          ),
          Tooltip(
            message: 'FHE Playground — read-only PVAC explorer',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('fhe-playground')),
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(Icons.enhanced_encryption_outlined,
                    size: 22, color: Ide.faint),
              ),
            ),
          ),
          Tooltip(
            message: 'Documentation',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('docs')),
              child: SizedBox(
                width: 52,
                height: 48,
                child:
                    Icon(Icons.menu_book_outlined, size: 22, color: Ide.faint),
              ),
            ),
          ),
          Tooltip(
            message: 'AI Assistant — connect Claude / Muse, or chat',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('ai')),
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(Icons.auto_awesome_outlined,
                    size: 22, color: Ide.faint),
              ),
            ),
          ),
          const Spacer(),
          Tooltip(
            message: 'Settings — theme, editor, keybindings',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('settings')),
              child: SizedBox(
                width: 52,
                height: 48,
                child:
                    Icon(Icons.settings_outlined, size: 22, color: Ide.faint),
              ),
            ),
          ),
          Tooltip(
            message: 'Developer Tools',
            child: GestureDetector(
              onTap: () => ide.openTab(const IdeTab.special('dev-tools')),
              child: SizedBox(
                width: 52,
                height: 48,
                child: Icon(Icons.construction_outlined,
                    size: 22, color: Ide.faint),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── sidebar ──────────────────────────────────────────────────────

  Widget _sideHeader(String title, [Widget? action]) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: Ide.uiSize(11, color: Ide.muted, weight: FontWeight.w600)
                    .copyWith(letterSpacing: 1.1)),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _sidebar(WalletController ctrl) {
    return Container(
      width: 268,
      color: Ide.side,
      child: switch (ide.sideView) {
        SideView.explorer => _explorerView(),
        SideView.search => _SearchView(ide: ide),
        SideView.circles => _circlesView(),
        SideView.contracts => _contractsView(ctrl),
        SideView.accounts => _accountsView(ctrl),
      },
    );
  }

  Widget _explorerView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sideHeader(
            'EXPLORER',
            IconButton(
              tooltip: 'New file',
              icon: Icon(Icons.note_add_outlined, size: 16, color: Ide.muted),
              onPressed: ide.addFile,
            )),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 12, 6),
          child: Text(ide.projectName.toUpperCase(),
              style: Ide.uiSize(11.5, color: Ide.text, weight: FontWeight.w700)
                  .copyWith(letterSpacing: 0.8)),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final path in ide.savedFiles.keys) _fileRow(path),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 0, 6),
                child: Text('TEMPLATES',
                    style: Ide.uiSize(11,
                            color: Ide.muted, weight: FontWeight.w600)
                        .copyWith(letterSpacing: 1.1)),
              ),
              for (final t in IdeController.templates.keys)
                ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: Icon(Icons.description_outlined,
                      size: 15, color: Ide.faint),
                  title: Text(t, style: Ide.uiSize(13)),
                  subtitle: Text('load as new project',
                      style: Ide.uiSize(11, color: Ide.faint)),
                  onTap: () => ide.loadTemplate(t),
                ),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Ide.lineSoft))),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: _openProjectFlow,
                icon: const Icon(Icons.folder_open_outlined, size: 15),
                label: Text('Open…', style: Ide.uiSize(12.5)),
              ),
              TextButton.icon(
                onPressed: () => ide.saveProject(),
                icon: const Icon(Icons.save_outlined, size: 15),
                label: Text('Save', style: Ide.uiSize(12.5)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _fileRow(String path) {
    final active = ide.focusedTab == IdeTab.file(path);
    final dirty = ide.isDirty(path);
    return GestureDetector(
      onTap: () => ide.openFile(path),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? Ide.selection : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Icon(
              path.contains('/')
                  ? Icons.subdirectory_arrow_right
                  : Icons.description_outlined,
              size: 14,
              color: path == ide.mainPath ? Ide.violet : Ide.faint,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(path,
                  style: Ide.uiSize(13, color: active ? Ide.bright : Ide.text),
                  overflow: TextOverflow.ellipsis),
            ),
            if (path == ide.mainPath)
              Text('main', style: Ide.uiSize(10, color: Ide.violet)),
            if (dirty)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(left: 6),
                decoration:
                    BoxDecoration(color: Ide.amber, shape: BoxShape.circle),
              ),
            Tooltip(
              message: 'Open in split editor',
              child: GestureDetector(
                onTap: () => ide.openFileInSplit(path),
                child: Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.vertical_split, size: 14, color: Ide.faint),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circlesView() {
    Widget row(String title, String sub, IdeTab tab) {
      return ListTile(
        dense: true,
        leading: Icon(Icons.hub_outlined, size: 16, color: Ide.accent),
        title: Text(title, style: Ide.uiSize(13.5)),
        subtitle: Text(sub, style: Ide.uiSize(11.5, color: Ide.faint)),
        onTap: () => ide.openTab(tab),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sideHeader('CIRCLES'),
        row('Circle Studio', 'create + publish circles',
            const IdeTab.special('circle-studio')),
        row('Circle Manager', 'edit existing circles',
            const IdeTab.special('circle-manager')),
        row('Circle Browser', 'inside the Wallet tab',
            const IdeTab.special('wallet')),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
          child: Text(
              'Sealed files are encrypted on this device. Every publish '
              'opens with an itemized fee dry-run.',
              style: Ide.uiSize(12, color: Ide.faint)),
        ),
      ],
    );
  }

  Widget _contractsView(WalletController ctrl) {
    final result = ide.compileResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sideHeader('CONTRACTS & DEPLOY'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ide.projectName,
                  style: Ide.uiSize(14,
                      color: Ide.bright, weight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                  '${ide.compilableFiles().length} AML file(s) · main: ${ide.mainPath}',
                  style: Ide.uiSize(12, color: Ide.faint)),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: ide.compiling ? null : () => ide.compile(_ctrl),
                  icon: ide.compiling
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.build_outlined, size: 15),
                  label: const Text('Compile'),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _params,
                style: Ide.monoSize(12),
                decoration: InputDecoration(
                  hintText: 'constructor params (JSON, optional)',
                  hintStyle: Ide.monoSize(12, color: Ide.faint),
                  filled: true,
                  fillColor: Ide.field,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(7),
                      borderSide: BorderSide.none),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  isCollapsed: true,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed:
                      (result == null || ide.deploying) ? null : _deployFlow,
                  icon: const Icon(Icons.rocket_launch_outlined, size: 15),
                  label: Text(ide.deploying ? 'Deploying…' : 'Deploy…'),
                ),
              ),
              const SizedBox(height: 16),
              if (result != null) ...[
                Text('LAST COMPILE',
                    style: Ide.uiSize(11,
                            color: Ide.muted, weight: FontWeight.w600)
                        .copyWith(letterSpacing: 1)),
                const SizedBox(height: 6),
                Text(
                    '${result['size'] ?? '?'} bytes · ${result['instructions'] ?? '?'} instructions'
                    '${result['deploy_payload'] != null ? '\ndeploy payload ready' : ''}'
                    '\nbase fee ${ide.deployFeeOu} ou',
                    style: Ide.monoSize(11.5, color: Ide.muted)),
              ],
              if (ide.deployedAddress != null) ...[
                const SizedBox(height: 12),
                Text('DEPLOYED',
                    style: Ide.uiSize(11,
                            color: Ide.green, weight: FontWeight.w600)
                        .copyWith(letterSpacing: 1)),
                const SizedBox(height: 4),
                SelectableText(ide.deployedAddress!,
                    style: Ide.monoSize(11, color: Ide.green)),
              ],
              const SizedBox(height: 16),
              Text(
                  'Compilation runs on the node itself (octra_compileAml) — '
                  'the same compiler the official web IDE uses.',
                  style: Ide.uiSize(12, color: Ide.faint)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _accountsView(WalletController ctrl) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sideHeader('ACCOUNTS'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final w in ctrl.wallets)
                ListTile(
                  dense: true,
                  selected: ctrl.currentWallet?.address == w.address,
                  selectedTileColor: Ide.selection,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7)),
                  leading: CircleAvatar(
                    radius: 13,
                    backgroundColor: Ide.violet.withValues(alpha: 0.35),
                    child: Text(
                        (w.name.isNotEmpty ? w.name[0] : 'W').toUpperCase(),
                        style: Ide.uiSize(11, color: Colors.white)),
                  ),
                  title: Text(w.name, style: Ide.uiSize(13)),
                  subtitle: Text('${w.address.substring(0, 12)}…',
                      style: Ide.monoSize(10.5, color: Ide.faint)),
                  trailing: w.watchOnly
                      ? Text('WATCH', style: Ide.uiSize(9.5, color: Ide.amber))
                      : null,
                  onTap: () => ctrl.selectWallet(w),
                ),
              if (ctrl.wallets.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text('No wallets yet — create one in the Wallet tab.',
                      style: Ide.uiSize(12.5, color: Ide.faint)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ── editor area ──────────────────────────────────────────────────

  /// The editor area: one group, or two side by side with a
  /// draggable divider when the split is open.
  Widget _editorGroups(WalletController ctrl) {
    if (!ide.splitVisible) return _editorGroup(ctrl, 0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final total = constraints.maxWidth;
        final primaryWidth = (total - 5) * ide.splitRatio;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: primaryWidth, child: _editorGroup(ctrl, 0)),
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => ide
                    .setSplitRatio(ide.splitRatio + d.delta.dx / (total - 5)),
                child: Container(width: 5, color: Ide.lineSoft),
              ),
            ),
            Expanded(child: _editorGroup(ctrl, 1)),
          ],
        );
      },
    );
  }

  Widget _editorGroup(WalletController ctrl, int group) {
    return Listener(
      onPointerDown: (_) => ide.focusGroup(group),
      child: Column(
        children: [
          _tabBar(group),
          Expanded(child: _editorArea(ctrl, group)),
        ],
      ),
    );
  }

  Widget _tabBar(int group) {
    return Container(
      height: 38,
      color: Ide.tabInactive,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final t in ide.tabsFor(group)) _tabChip(t, group)
              ],
            ),
          ),
          if (group == 0) ...[
            IconButton(
              tooltip: 'Split editor (Ctrl+\\)',
              icon: Icon(Icons.vertical_split, size: 16, color: Ide.muted),
              onPressed: () => ide.openInSplit(ide.activeTabFor(0)),
            ),
            IconButton(
              tooltip: 'New file',
              icon: Icon(Icons.add, size: 16, color: Ide.muted),
              onPressed: ide.addFile,
            ),
          ] else
            IconButton(
              tooltip: 'Close split editor',
              icon: Icon(Icons.close, size: 16, color: Ide.muted),
              onPressed: ide.closeSplit,
            ),
        ],
      ),
    );
  }

  Widget _tabChip(IdeTab tab, int group) {
    final active = ide.activeTabFor(group) == tab;
    final focused = ide.focusedGroup == group;
    final dirty = !tab.special && ide.isDirty(tab.id);
    return GestureDetector(
      onTap: () => ide.openTab(tab, group: group),
      child: Container(
        padding: const EdgeInsets.only(left: 13, right: 6),
        decoration: BoxDecoration(
          color: active ? Ide.tabActive : Ide.tabInactive,
          border: Border(
            top: BorderSide(
                color: active
                    ? (focused ? Ide.accent : Ide.faint)
                    : Colors.transparent,
                width: 1.5),
            right: BorderSide(color: Ide.lineSoft),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              tab.special ? Icons.widgets_outlined : Icons.description_outlined,
              size: 13,
              color: active ? Ide.accent : Ide.faint,
            ),
            const SizedBox(width: 7),
            Text(tab.label,
                style:
                    Ide.uiSize(12.5, color: active ? Ide.bright : Ide.muted)),
            const SizedBox(width: 5),
            if (dirty)
              Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(color: Ide.amber, shape: BoxShape.circle),
              )
            else
              GestureDetector(
                onTap: () => ide.closeTab(tab, group: group),
                child: Icon(Icons.close, size: 14, color: Ide.faint),
              ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumbs() {
    final tab = ide.focusedTab;
    return Container(
      height: 26,
      color: Ide.bg,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Text(ide.projectName, style: Ide.uiSize(11.5, color: Ide.faint)),
          Icon(Icons.chevron_right, size: 13, color: Ide.faint),
          Text(tab.label, style: Ide.uiSize(11.5, color: Ide.muted)),
          const Spacer(),
          if (ide.compiling)
            Text('compiling…', style: Ide.uiSize(11.5, color: Ide.amber))
          else if (ide.compileResult != null)
            GestureDetector(
              onTap: () =>
                  setState(() => _inspectorVisible = !_inspectorVisible),
              child: Text(
                  'compiled · ${ide.compileResult!['size'] ?? '?'} bytes · inspector',
                  style: Ide.uiSize(11.5, color: Ide.green)),
            ),
          const SizedBox(width: 10),
          IconButton(
            tooltip: 'Compile (node)',
            icon: Icon(Icons.build_outlined, size: 15, color: Ide.muted),
            onPressed: () => ide.compile(_ctrl),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Deploy…',
            icon:
                Icon(Icons.rocket_launch_outlined, size: 15, color: Ide.muted),
            onPressed: ide.compileResult == null ? null : _deployFlow,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
        ],
      ),
    );
  }

  Widget _editorArea(WalletController ctrl, int group) {
    final tab = ide.activeTabFor(group);
    if (tab.special) {
      return switch (tab.id) {
        'circle-studio' => const CircleStudioTab(),
        'circle-manager' => const CircleManagerPage(),
        'dev-tools' => const DevToolsTab(),
        'chain-tools' => const ChainToolsTab(),
        'privacy' => const PrivacyTab(),
        'fhe-playground' => FhePlaygroundTab(ide: ide),
        'docs' => const DocsTab(),
        'ai' => (_bridge == null || _engine == null)
            ? Center(
                child: Text('Starting the Studio Bridge…',
                    style: Ide.uiSize(13, color: Ide.faint)))
            : AiTab(
                ide: ide,
                bridge: _bridge!,
                settings: _aiSettings!,
                engine: _engine!),
        'wallet' => const WalletTab(),
        'settings' =>
          SettingsTab(settings: _ideSettings, onChanged: _applySettings),
        _ => WelcomeTab(
            ide: ide,
            onOpenProject: _openProjectFlow,
            onOpenDevTools: () =>
                ide.openTab(const IdeTab.special('dev-tools')),
          ),
      };
    }
    return CodeEditor(
      key: _editorKeyFor(tab.id, group),
      controller: ide.editorFor(tab.id),
      onCursor: ide.setCursor,
      diagnosticLines: ide.diagnosticLinesFor(tab.id),
      fontSize: _ideSettings.editorFontSize,
      tabSize: _ideSettings.tabSize,
      wordWrap: _ideSettings.wordWrap,
    );
  }

  // ── panel ────────────────────────────────────────────────────────

  Widget _panel(WalletController ctrl) {
    Widget ptab(PanelTab t, String label, {int badge = 0}) {
      final active = ide.panelTab == t;
      return GestureDetector(
        onTap: () => ide.showPanel(t),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label.toUpperCase(),
                  style: Ide.uiSize(11,
                          color: active ? Ide.bright : Ide.muted,
                          weight: FontWeight.w600)
                      .copyWith(letterSpacing: 0.8)),
              if (badge > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                      color: Ide.red, borderRadius: BorderRadius.circular(8)),
                  child: Text('$badge',
                      style: Ide.uiSize(10, color: Colors.white)),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      height: 208,
      decoration: BoxDecoration(
        color: Ide.panel,
        border: Border(top: BorderSide(color: Ide.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ptab(PanelTab.problems, 'Problems', badge: ide.problemCount),
              ptab(PanelTab.output, 'Output'),
              ptab(PanelTab.console, 'Console'),
              ptab(PanelTab.transactions, 'Transactions',
                  badge: ide.txQueue.where((e) => e.retryable).length),
              const Spacer(),
              if (ide.panelTab == PanelTab.output)
                PopupMenuButton<String>(
                  tooltip: 'Output channel',
                  color: Ide.raised,
                  initialValue: ide.outputChannel,
                  onSelected: (c) => setState(() => ide.outputChannel = c),
                  itemBuilder: (_) => [
                    for (final c in ide.output.keys)
                      PopupMenuItem(
                          value: c,
                          height: 32,
                          child: Text(c, style: Ide.uiSize(12.5))),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(ide.outputChannel,
                        style: Ide.uiSize(11.5, color: Ide.muted)),
                  ),
                ),
              IconButton(
                tooltip: 'Close panel (Ctrl+J)',
                icon: Icon(Icons.close, size: 15, color: Ide.muted),
                onPressed: () => setState(() => ide.panelVisible = false),
              ),
            ],
          ),
          Container(height: 1, color: Ide.lineSoft),
          Expanded(
            child: switch (ide.panelTab) {
              PanelTab.problems => _problemsView(),
              PanelTab.output => _outputView(),
              PanelTab.console => _ConsolePanel(rpcUrl: ctrl.rpcBaseUrlSync),
              PanelTab.transactions => _transactionsView(ctrl),
            },
          ),
        ],
      ),
    );
  }

  Future<void> _retryQueuedFlow(SavedTx entry) async {
    final ctrl = _ctrl;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ide.raised,
        title: Text('Retry saved transaction?',
            style: Ide.uiSize(17, color: Ide.bright, weight: FontWeight.w600)),
        content: Text(
            '${entry.label}\nNetwork: ${entry.network}\n'
            'Wallet: ${entry.walletAddress}\n'
            'Attempts so far: ${entry.attempts}\n\n'
            'This signs and broadcasts a real transaction now.',
            style: Ide.uiSize(13.5, color: Ide.muted)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sign & broadcast')),
        ],
      ),
    );
    if (ok == true && mounted) await ide.retryQueuedTx(ctrl, entry);
  }

  Widget _transactionsView(WalletController ctrl) {
    final entries = ide.txQueue.reversed.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Row(
            children: [
              Text(
                  entries.isEmpty
                      ? 'No saved transactions. Failed broadcasts land here for retry; queued deploys survive restarts.'
                      : '${entries.where((e) => e.retryable).length} waiting · ${entries.length} total',
                  style: Ide.uiSize(12, color: Ide.faint)),
              const Spacer(),
              TextButton(
                onPressed: ide.compileResult == null
                    ? null
                    : () => ide.queueDeploy(
                          network: ctrl.isDevnetSync ? 'devnet' : 'mainnet',
                          walletAddress: ctrl.currentWallet?.address ?? '',
                          params: _params.text,
                        ),
                child: const Text('Queue current deploy'),
              ),
              TextButton(
                onPressed: entries.any((e) => e.status == SavedTxStatus.sent)
                    ? () => ide.clearSentTxs()
                    : null,
                child: const Text('Clear sent'),
              ),
            ],
          ),
        ),
        Expanded(
          child: entries.isEmpty
              ? const SizedBox.shrink()
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    final color = switch (e.status) {
                      SavedTxStatus.queued => Ide.accent,
                      SavedTxStatus.failed => Ide.red,
                      SavedTxStatus.sent => Ide.green,
                    };
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                              e.status == SavedTxStatus.sent
                                  ? Icons.check_circle_outline
                                  : e.status == SavedTxStatus.failed
                                      ? Icons.error_outline
                                      : Icons.schedule,
                              size: 15,
                              color: color),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    '${e.label} · ${e.status.name} · ${e.network} · attempts ${e.attempts}',
                                    style: Ide.uiSize(12.5, color: Ide.text)),
                                if (e.resultAddress != null)
                                  SelectableText(
                                      'deployed at ${e.resultAddress}',
                                      style:
                                          Ide.monoSize(11, color: Ide.muted)),
                                if (e.lastError != null)
                                  SelectableText(e.lastError!,
                                      style: Ide.monoSize(11, color: Ide.red)),
                              ],
                            ),
                          ),
                          if (e.retryable)
                            TextButton(
                              onPressed: ide.deploying
                                  ? null
                                  : () => _retryQueuedFlow(e),
                              child: const Text('Retry'),
                            ),
                          IconButton(
                            tooltip: 'Remove',
                            icon: Icon(Icons.close, size: 14, color: Ide.muted),
                            onPressed: () => ide.removeQueuedTx(e.id),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _problemsView() {
    final diags = ide.diagnostics;
    if (ide.problems.isEmpty && diags.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
            ide.diagnosticsOffline
                ? 'Live diagnostics paused — node unreachable. Editing is unaffected.'
                : ide.diagnosticsRunning
                    ? 'Checking with the node…'
                    : 'No problems — the last compile was clean.',
            style: Ide.uiSize(12.5, color: Ide.faint)),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        if (ide.diagnosticsOffline)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Text('Node unreachable — diagnostics below may be stale.',
                style: Ide.uiSize(12, color: Ide.faint)),
          ),
        for (final d in diags) _diagnosticRow(d),
        for (final p in ide.problems)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 14, color: Ide.red),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(p, style: Ide.monoSize(12, color: Ide.text))),
              ],
            ),
          ),
      ],
    );
  }

  Widget _diagnosticRow(AmlDiagnostic d) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 14, color: Ide.red),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              d.location.isEmpty ? d.message : '${d.location}: ${d.message}',
              style: Ide.monoSize(12, color: Ide.text),
            ),
          ),
        ],
      ),
    );
    if (d.file == null || d.line == null) return row;
    return GestureDetector(
      onTap: () {
        ide.openFile(d.file!);
        final group = ide.focusedGroup;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _editorKeys['$group:${d.file!}']?.currentState?.goToLine(d.line!);
        });
      },
      child: row,
    );
  }

  Widget _outputView() {
    final lines = ide.output[ide.outputChannel] ?? const <String>[];
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      itemCount: lines.length,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child:
            SelectableText(lines[i], style: Ide.monoSize(12, color: Ide.muted)),
      ),
    );
  }

  // ── inspector (secondary sidebar) ────────────────────────────────

  Widget _inspector(WalletController ctrl) {
    final result = ide.compileResult;
    final program = ide.loadedProgram;
    final storage = program?['storage'];
    return Container(
      width: 264,
      decoration: BoxDecoration(
        color: Ide.side,
        border: Border(left: BorderSide(color: Ide.lineSoft)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sideHeader('INSPECTOR'),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 16),
              children: [
                Text('PROGRAM',
                    style: Ide.uiSize(11,
                            color: Ide.muted, weight: FontWeight.w600)
                        .copyWith(letterSpacing: 1)),
                const SizedBox(height: 8),
                TextField(
                  controller: _programAddr,
                  style: Ide.monoSize(11.5),
                  decoration: InputDecoration(
                    hintText: 'program address (oct…)',
                    hintStyle: Ide.monoSize(11.5, color: Ide.faint),
                    filled: true,
                    fillColor: Ide.field,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide.none),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    isCollapsed: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            ide.loadProgram(ctrl, _programAddr.text),
                        child: const Text('Load'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: ide.verifying
                            ? null
                            : () => ide.verifyProgram(ctrl, _programAddr.text),
                        child: Text(
                            ide.verifying ? 'Verifying…' : 'Verify source'),
                      ),
                    ),
                  ],
                ),
                if (ide.verifyVerdict != null) ...[
                  const SizedBox(height: 8),
                  Text(ide.verifyVerdict!,
                      style: Ide.uiSize(12,
                          color: ide.verifyVerdict!.startsWith('✓')
                              ? Ide.green
                              : Ide.amber)),
                ],
                if (program != null) ...[
                  const SizedBox(height: 10),
                  if (storage is Map && storage.isNotEmpty) ...[
                    Text('STORAGE',
                        style: Ide.uiSize(11,
                                color: Ide.muted, weight: FontWeight.w600)
                            .copyWith(letterSpacing: 1)),
                    const SizedBox(height: 6),
                    for (final k
                        in (storage.keys.map((e) => '$e').toList()..sort()))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                                child: Text(k,
                                    style:
                                        Ide.monoSize(11, color: Ide.accent))),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${storage[k]}'.length > 60
                                    ? '${'${storage[k]}'.substring(0, 60)}…'
                                    : '${storage[k]}',
                                style: Ide.monoSize(11, color: Ide.muted),
                                textAlign: TextAlign.right,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                  Text('INFO',
                      style: Ide.uiSize(11,
                              color: Ide.muted, weight: FontWeight.w600)
                          .copyWith(letterSpacing: 1)),
                  const SizedBox(height: 6),
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(program),
                    style: Ide.monoSize(10.5, color: Ide.muted),
                  ),
                  const SizedBox(height: 18),
                ],
                Text('LAST COMPILE',
                    style: Ide.uiSize(11,
                            color: Ide.muted, weight: FontWeight.w600)
                        .copyWith(letterSpacing: 1)),
                const SizedBox(height: 8),
                if (result == null)
                  Text(
                      'Compile a program to inspect its ABI, size and deploy payload here.',
                      style: Ide.uiSize(12.5, color: Ide.faint))
                else ...[
                  Text('PROGRAM',
                      style: Ide.uiSize(11,
                              color: Ide.muted, weight: FontWeight.w600)
                          .copyWith(letterSpacing: 1)),
                  const SizedBox(height: 6),
                  Text(
                      'size ${result['size'] ?? '?'} bytes\n'
                      'instructions ${result['instructions'] ?? '?'}\n'
                      'payload ${result['deploy_payload'] != null ? 'ready' : '—'}',
                      style: Ide.monoSize(11.5, color: Ide.muted)),
                  const SizedBox(height: 16),
                  Text('ABI',
                      style: Ide.uiSize(11,
                              color: Ide.muted, weight: FontWeight.w600)
                          .copyWith(letterSpacing: 1)),
                  const SizedBox(height: 6),
                  SelectableText(
                    const JsonEncoder.withIndent('  ')
                        .convert(result['abi'] ?? result),
                    style: Ide.monoSize(10.5, color: Ide.muted),
                  ),
                  if (ide.deployedAddress != null) ...[
                    const SizedBox(height: 16),
                    Text('DEPLOYED',
                        style: Ide.uiSize(11,
                                color: Ide.green, weight: FontWeight.w600)
                            .copyWith(letterSpacing: 1)),
                    const SizedBox(height: 4),
                    SelectableText(ide.deployedAddress!,
                        style: Ide.monoSize(11, color: Ide.green)),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── status bar ───────────────────────────────────────────────────

  Widget _statusBar(WalletController ctrl) {
    final w = ctrl.currentWallet;
    Widget item(Widget child, {VoidCallback? onTap}) => GestureDetector(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: child,
          ),
        );
    TextStyle st = Ide.uiSize(11.5, color: Colors.white);
    return Container(
      height: 26,
      color: Ide.statusbar,
      child: Row(
        children: [
          item(
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: ctrl.isDevnetSync ? Ide.amber : Ide.green,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(ctrl.activeNetworkLabelSync.toLowerCase(), style: st),
            ]),
            onTap: _toggleNetwork,
          ),
          item(Text(w == null ? 'no wallet' : '${w.address.substring(0, 10)}…',
              style: st)),
          item(Text('PVAC: ${ctrl.activePvacProfile}', style: st)),
          const Spacer(),
          if (ide.problemCount > 0)
            item(
              Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.error_outline, size: 12, color: Colors.white),
                const SizedBox(width: 4),
                Text('${ide.problemCount}', style: st),
              ]),
              onTap: () => ide.showPanel(PanelTab.problems),
            ),
          item(Text('Ln ${ide.cursorLine}, Col ${ide.cursorCol}', style: st)),
          item(Text(ide.focusedTab.special ? 'Studio' : 'AML', style: st)),
          item(const Icon(Icons.notifications_outlined,
              size: 14, color: Colors.white)),
        ],
      ),
    );
  }
}

/// The Octra Console: an interactive JSON-RPC line against the
/// active network — `status`, `help`, `clear`, or any
/// `method [json-params]` (e.g. `octra_balance [123…]` is wrong;
/// params follow the node's own signatures).
class _ConsolePanel extends StatefulWidget {
  final String rpcUrl;
  const _ConsolePanel({required this.rpcUrl});

  @override
  State<_ConsolePanel> createState() => _ConsolePanelState();
}

class _ConsolePanelState extends State<_ConsolePanel> {
  final _input = TextEditingController();
  final _lines = <String>[
    'Octra Console — type "help" for usage. Calls go to the active network.',
  ];
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _input.text.trim();
    if (raw.isEmpty || _busy) return;
    _input.clear();
    setState(() => _lines.add('> $raw'));
    if (raw == 'clear') {
      setState(() => _lines.clear());
      return;
    }
    if (raw == 'help') {
      setState(() => _lines.addAll([
            'status                      node_status shortcut',
            '<method> [json-params]      e.g. node_status []',
            'clear                       clear the console',
          ]));
      return;
    }
    final method =
        raw == 'status' ? 'node_status' : raw.split(RegExp(r'\s+')).first;
    var params = <dynamic>[];
    if (raw != 'status') {
      final rest = raw.substring(method.length).trim();
      if (rest.isNotEmpty) {
        try {
          final decoded = jsonDecode(rest);
          params = decoded is List ? decoded : [decoded];
        } catch (_) {
          params = [rest];
        }
      }
    }
    setState(() => _busy = true);
    final client = RpcClient(baseUrl: widget.rpcUrl);
    try {
      final res = await client.rpcCall(method, params);
      final err = client.rpcError(res);
      final resultJson = res.json is Map ? (res.json as Map)['result'] : null;
      var out = err ??
          const JsonEncoder.withIndent('  ')
              .convert(resultJson ?? res.json ?? res.text);
      if (out.length > 2400) out = '${out.substring(0, 2400)}…';
      setState(() => _lines.add(out));
    } catch (e) {
      setState(() => _lines.add('error: $e'));
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            itemCount: _lines.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 1.5),
              child: SelectableText(_lines[i],
                  style: Ide.monoSize(12,
                      color: _lines[i].startsWith('>') ? Ide.text : Ide.muted)),
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Ide.lineSoft))),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Text('RPC >', style: Ide.monoSize(12, color: Ide.accent)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _input,
                  style: Ide.monoSize(12.5),
                  cursorColor: Ide.accent,
                  decoration: InputDecoration(
                    hintText: 'node_status []',
                    hintStyle: Ide.monoSize(12.5, color: Ide.faint),
                    border: InputBorder.none,
                    isCollapsed: true,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              if (_busy)
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Sidebar search: substring search across all project files.
class _SearchView extends StatefulWidget {
  final IdeController ide;
  const _SearchView({required this.ide});

  @override
  State<_SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<_SearchView> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ide = widget.ide;
    final q = _query.text.trim().toLowerCase();
    final hits = <(String, int, String)>[];
    if (q.isNotEmpty) {
      for (final e in ide.savedFiles.entries) {
        final lines = (ide.editorFor(e.key).text).split('\n');
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].toLowerCase().contains(q)) {
            hits.add((e.key, i + 1, lines[i].trim()));
          }
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 8),
          child: Text('SEARCH',
              style: Ide.uiSize(11, color: Ide.muted, weight: FontWeight.w600)
                  .copyWith(letterSpacing: 1.1)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: TextField(
            controller: _query,
            style: Ide.uiSize(13),
            cursorColor: Ide.accent,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search in project files',
              hintStyle: Ide.uiSize(13, color: Ide.faint),
              filled: true,
              fillColor: Ide.field,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide.none),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              isCollapsed: true,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: hits.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                      q.isEmpty
                          ? 'Type to search every file in the project.'
                          : 'No results.',
                      style: Ide.uiSize(12.5, color: Ide.faint)),
                )
              : ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final h in hits)
                      ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        title: Text('${h.$1}:${h.$2}',
                            style: Ide.uiSize(12, color: Ide.accent)),
                        subtitle: Text(h.$3,
                            style: Ide.monoSize(11, color: Ide.muted),
                            overflow: TextOverflow.ellipsis),
                        onTap: () => ide.openFile(h.$1),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
