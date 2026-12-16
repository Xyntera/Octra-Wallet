import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'code_editor.dart';
import 'diagnostics.dart';
import 'tx_queue.dart';

enum SideView { explorer, search, circles, contracts, accounts }

enum PanelTab { problems, output, console, transactions }

/// One editor tab: a project file, or a special surface
/// (welcome / circle-studio / circle-manager / dev-tools / wallet).
class IdeTab {
  final String id; // file path, or special id
  final bool special;
  const IdeTab.file(this.id) : special = false;
  const IdeTab.special(this.id) : special = true;

  static const knownSpecialIds = {
    'welcome',
    'circle-studio',
    'circle-manager',
    'dev-tools',
    'chain-tools',
    'privacy',
    'docs',
    'ai',
    'wallet',
    'settings',
    'fhe-playground',
  };

  String get label => special
      ? const {
          'welcome': 'Welcome',
          'circle-studio': 'Circle Studio',
          'circle-manager': 'Circle Manager',
          'dev-tools': 'Developer Tools',
          'chain-tools': 'Chain Tools',
          'privacy': 'Privacy',
          'docs': 'Documentation',
          'ai': 'AI Assistant',
          'wallet': 'Wallet',
          'settings': 'Settings',
          'fhe-playground': 'FHE Playground',
        }[id]!
      : id.split('/').last;

  @override
  bool operator ==(Object other) =>
      other is IdeTab && other.id == id && other.special == special;
  @override
  int get hashCode => Object.hash(id, special);
}

/// The workbench state: project, tabs, compile, problems, output.
class IdeController extends ChangeNotifier {
  static const templates = <String, List<String>>{
    'empty': ['main.aml'],
    'token': ['main.aml', 'interfaces/IOCS01.aml'],
    'vault': ['main.aml'],
    'escrow': ['main.aml'],
    'multisig': ['main.aml'],
    'amm': ['main.aml'],
  };

  String projectName = 'untitled';
  String mainPath = 'main.aml';
  Map<String, String> savedFiles = {
    'main.aml': 'Program Untitled {\n  state { }\n}\n',
  };
  final Map<String, AmlController> _editors = {};

  final List<IdeTab> tabs = [const IdeTab.special('welcome')];
  IdeTab activeTab = const IdeTab.special('welcome');

  // ── split editors ────────────────────────────────────────────
  // A second editor group beside the primary one. The same tab
  // may live in both groups (two views of one file share one
  // AmlController, so edits stay in sync). Opens route to the
  // focused group while the split is visible.
  final List<IdeTab> splitTabs = [];
  IdeTab? splitActiveTab;
  int focusedGroup = 0; // 0 primary, 1 split
  double splitRatio = 0.5; // primary group's share of the width

  bool get splitVisible => splitTabs.isNotEmpty;

  IdeTab get focusedTab =>
      (focusedGroup == 1 && splitActiveTab != null)
          ? splitActiveTab!
          : activeTab;

  List<IdeTab> tabsFor(int group) => group == 1 ? splitTabs : tabs;

  IdeTab activeTabFor(int group) =>
      group == 1 ? (splitActiveTab ?? activeTab) : activeTab;

  void focusGroup(int group) {
    if (group == 1 && !splitVisible) return;
    if (focusedGroup == group) return;
    focusedGroup = group;
    notifyListeners();
  }

  /// Open [tab] in the split group, creating the split if needed.
  void openInSplit(IdeTab tab) {
    if (!splitTabs.contains(tab)) splitTabs.add(tab);
    splitActiveTab = tab;
    focusedGroup = 1;
    if (!tab.special) editorFor(tab.id);
    notifyListeners();
  }

  void openFileInSplit(String path) => openInSplit(IdeTab.file(path));

  /// Collapse the split: its tabs merge back into the primary
  /// group (deduplicated) and focus returns there.
  void closeSplit() {
    if (!splitVisible) return;
    for (final t in splitTabs) {
      if (!tabs.contains(t)) tabs.add(t);
    }
    if (focusedGroup == 1 && splitActiveTab != null) {
      activeTab = splitActiveTab!;
    }
    splitTabs.clear();
    splitActiveTab = null;
    focusedGroup = 0;
    notifyListeners();
  }

  void setSplitRatio(double ratio) {
    final clamped = ratio.clamp(0.2, 0.8);
    if (clamped == splitRatio) return;
    splitRatio = clamped;
    notifyListeners();
  }

  /// Split layout as JSON for the project file.
  Map<String, dynamic> splitStateJson() => {
        'tabs': [
          for (final t in splitTabs) {'id': t.id, 'special': t.special},
        ],
        'active': splitActiveTab == null
            ? null
            : {'id': splitActiveTab!.id, 'special': splitActiveTab!.special},
        'focusedGroup': focusedGroup,
        'ratio': splitRatio,
      };

  /// Restore a split layout saved by [splitStateJson]. File tabs
  /// that no longer exist in the project are dropped; a split
  /// left empty collapses to the primary group.
  void restoreSplitState(dynamic json) {
    splitTabs.clear();
    splitActiveTab = null;
    focusedGroup = 0;
    if (json is! Map) {
      notifyListeners();
      return;
    }
    IdeTab? decode(dynamic v) {
      if (v is! Map) return null;
      final id = v['id']?.toString() ?? '';
      if (id.isEmpty) return null;
      if (v['special'] == true) {
        return IdeTab.knownSpecialIds.contains(id)
            ? IdeTab.special(id)
            : null;
      }
      return savedFiles.containsKey(id) ? IdeTab.file(id) : null;
    }

    final rawTabs = json['tabs'];
    if (rawTabs is List) {
      for (final raw in rawTabs) {
        final t = decode(raw);
        if (t != null && !splitTabs.contains(t)) splitTabs.add(t);
      }
    }
    final active = decode(json['active']);
    splitActiveTab =
        (active != null && splitTabs.contains(active))
            ? active
            : (splitTabs.isEmpty ? null : splitTabs.first);
    final ratio = json['ratio'];
    if (ratio is num) splitRatio = ratio.toDouble().clamp(0.2, 0.8);
    focusedGroup =
        (splitVisible && json['focusedGroup'] == 1) ? 1 : 0;
    for (final t in splitTabs) {
      if (!t.special) editorFor(t.id);
    }
    notifyListeners();
  }

  SideView sideView = SideView.explorer;
  bool sidebarVisible = true;
  bool panelVisible = true;
  PanelTab panelTab = PanelTab.output;
  bool paletteOpen = false;
  bool quickOpenOpen = false;

  bool compiling = false;
  bool deploying = false;
  Map<String, dynamic>? compileResult;
  String? deployedAddress;
  final List<String> problems = [];
  final Map<String, List<String>> output = {
    'Compile': [],
    'Deploy': [],
    'Studio': [],
  };
  String outputChannel = 'Studio';

  // ── live compile diagnostics ─────────────────────────────────
  // Debounced node compile as the user types. Results are
  // generation-guarded: a slow compile of an older snapshot can
  // never overwrite diagnostics for newer text. Transport
  // failures degrade to diagnosticsOffline (last diagnostics
  // kept, marked stale) instead of fake problems.
  final Future<Map<String, dynamic>> Function(
      Map<String, String> files, String mainPath)? _diagnosticsCompiler;
  final Duration _diagnosticsDebounce;
  WalletController? _wallet;
  Timer? _diagnosticsTimer;
  int _diagnosticsGeneration = 0;
  List<AmlDiagnostic> diagnostics = [];
  bool diagnosticsRunning = false;
  bool diagnosticsOffline = false;
  bool diagnosticsStale = false;

  int get problemCount => problems.length + diagnostics.length;

  Set<int> diagnosticLinesFor(String path) => {
        for (final d in diagnostics)
          if (d.file == path && d.line != null) d.line!,
      };

  /// The shell hands over the wallet controller so editor edits
  /// can schedule live compiles. Re-attaching the same controller
  /// is a no-op; a new one reschedules.
  void attachWallet(WalletController ctrl) {
    if (identical(_wallet, ctrl)) return;
    _wallet = ctrl;
    scheduleDiagnostics();
  }

  /// Settings: auto-save the project shortly after edits stop.
  /// Only once the project has been saved (or opened) at least
  /// once — a fresh template never writes itself to disk.
  bool autoSaveEnabled = false;
  bool _projectSavedOnce = false;
  Timer? _autoSaveTimer;

  void _onEditorChanged(String path) {
    notifyListeners();
    if (path.endsWith('.aml')) scheduleDiagnostics();
    if (autoSaveEnabled && _projectSavedOnce) {
      _autoSaveTimer?.cancel();
      _autoSaveTimer = Timer(const Duration(milliseconds: 1500), () {
        if (anyDirty) saveProject();
      });
    }
  }

  void scheduleDiagnostics() {
    if (_wallet == null && _diagnosticsCompiler == null) return;
    diagnosticsStale = diagnostics.isNotEmpty;
    _diagnosticsTimer?.cancel();
    _diagnosticsTimer = Timer(_diagnosticsDebounce, runDiagnostics);
  }

  Future<void> runDiagnostics() async {
    final generation = ++_diagnosticsGeneration;
    final files = compilableFiles();
    if (files.isEmpty) {
      diagnostics = [];
      diagnosticsStale = false;
      notifyListeners();
      return;
    }
    diagnosticsRunning = true;
    notifyListeners();
    try {
      final compiler = _diagnosticsCompiler;
      if (compiler != null) {
        await compiler(files, mainPath);
      } else if (files.length == 1) {
        await _wallet!.compileAml(files.values.first);
      } else {
        await _wallet!.compileAmlMulti(files, mainPath);
      }
      if (generation != _diagnosticsGeneration) return;
      diagnostics = [];
      diagnosticsOffline = false;
      diagnosticsStale = false;
    } catch (e) {
      if (generation != _diagnosticsGeneration) return;
      final text = e.toString();
      if (isNodeUnreachableError(text)) {
        if (!diagnosticsOffline) {
          log('Compile',
              'Live diagnostics paused — node unreachable. Editing is unaffected; diagnostics resume on the next change.');
        }
        diagnosticsOffline = true;
        diagnosticsStale = true;
      } else {
        diagnosticsOffline = false;
        diagnosticsStale = false;
        diagnostics = parseCompileDiagnostics(
          text,
          mainPath: mainPath,
          knownFiles: files.keys.toSet(),
        );
      }
    } finally {
      if (generation == _diagnosticsGeneration) {
        diagnosticsRunning = false;
        notifyListeners();
      }
    }
  }

  int cursorLine = 1;
  int cursorCol = 1;

  IdeController({
    TxQueueStore? txQueueStore,
    Future<Map<String, dynamic>> Function(
            Map<String, String> files, String mainPath)?
        diagnosticsCompiler,
    Duration diagnosticsDebounce = const Duration(milliseconds: 900),
  })  : _txQueueStore = txQueueStore ?? TxQueueStore(),
        _diagnosticsCompiler = diagnosticsCompiler,
        _diagnosticsDebounce = diagnosticsDebounce {
    log('Studio', 'OctraStudio workbench ready.');
    log('Studio', 'Pick a template in the Explorer or open a project.');
    loadTxQueue();
  }

  // ── saved transaction queue ──────────────────────────────────
  // Persisted deploy intents (public material only — no keys or
  // signed payloads). Failed broadcasts land here for retry;
  // retry re-signs fresh after the shell's native confirmation
  // and refuses to cross network or wallet.
  final TxQueueStore _txQueueStore;
  final List<SavedTx> txQueue = [];
  bool txQueueLoaded = false;
  Future<void>? _txQueueLoadFuture;

  /// Idempotent: the constructor kicks this off, and every queue
  /// mutation awaits the same future first, so a late load can
  /// never overwrite entries added in the meantime.
  Future<void> loadTxQueue() =>
      _txQueueLoadFuture ??= _loadTxQueueOnce();

  Future<void> _loadTxQueueOnce() async {
    final entries = await _txQueueStore.load();
    txQueue
      ..clear()
      ..addAll(entries);
    txQueueLoaded = true;
    if (entries.any((e) => e.retryable)) {
      log('Studio',
          '${entries.where((e) => e.retryable).length} saved transaction(s) waiting in the queue.');
    }
    notifyListeners();
  }

  Future<void> _persistTxQueue() async {
    try {
      await _txQueueStore.save(txQueue);
    } catch (e) {
      log('Studio', 'Could not persist the transaction queue: $e');
    }
    notifyListeners();
  }

  /// Queue the current compile as a deploy intent without signing
  /// anything. Returns the entry, or null when there is no compile.
  Future<SavedTx?> queueDeploy({
    required String network,
    required String walletAddress,
    String? params,
  }) async {
    await loadTxQueue();
    final result = compileResult;
    if (result == null) return null;
    final entry = SavedTx(
      id: TxQueueStore.newId(),
      kind: 'program_deploy',
      label: 'Deploy "$projectName"',
      createdAt: DateTime.now(),
      network: network,
      walletAddress: walletAddress,
      payload: {
        'project': projectName,
        'bytecodeB64': (result['bytecode'] ?? '').toString(),
        'deployPayload': result['deploy_payload']?.toString(),
        'params': (params == null || params.trim().isEmpty)
            ? null
            : params.trim(),
        'feeOu': deployFeeOu,
      },
    );
    txQueue.add(entry);
    await _persistTxQueue();
    log('Deploy', 'Queued deploy of "$projectName" for later.');
    showPanel(PanelTab.transactions);
    return entry;
  }

  Future<void> removeQueuedTx(String id) async {
    await loadTxQueue();
    txQueue.removeWhere((e) => e.id == id);
    await _persistTxQueue();
  }

  Future<void> clearSentTxs() async {
    await loadTxQueue();
    txQueue.removeWhere((e) => e.status == SavedTxStatus.sent);
    await _persistTxQueue();
  }

  /// Retry one queued deploy. The shell confirms natively first;
  /// this additionally refuses when the active network or wallet
  /// differs from queue time.
  Future<void> retryQueuedTx(WalletController ctrl, SavedTx entry) async {
    if (deploying || !entry.retryable) return;
    final network = ctrl.isDevnetSync ? 'devnet' : 'mainnet';
    if (entry.network != network) {
      entry.lastError =
          'Queued for ${entry.network}, but $network is active. '
          'Switch networks to retry.';
      entry.updatedAt = DateTime.now();
      await _persistTxQueue();
      log('Deploy', 'Retry refused: ${entry.lastError}');
      return;
    }
    final wallet = ctrl.currentWallet?.address ?? '';
    if (entry.walletAddress.isNotEmpty && entry.walletAddress != wallet) {
      entry.lastError =
          'Queued from a different wallet (${entry.walletAddress}). '
          'Switch back to retry.';
      entry.updatedAt = DateTime.now();
      await _persistTxQueue();
      log('Deploy', 'Retry refused: ${entry.lastError}');
      return;
    }
    deploying = true;
    entry.attempts += 1;
    entry.updatedAt = DateTime.now();
    notifyListeners();
    log('Deploy', 'Retrying ${entry.label} (attempt ${entry.attempts})…');
    try {
      final deployed = await ctrl.deployProgram(
        bytecodeB64: (entry.payload['bytecodeB64'] ?? '').toString(),
        deployPayload: entry.payload['deployPayload']?.toString(),
        params: entry.payload['params']?.toString(),
      );
      entry.status = SavedTxStatus.sent;
      entry.resultAddress = deployed['address']?.toString();
      entry.lastError = null;
      deployedAddress = entry.resultAddress;
      log('Deploy',
          'Deployed at ${entry.resultAddress} · fee ${deployed['fee_ou']} ou');
    } catch (e) {
      entry.status = SavedTxStatus.failed;
      entry.lastError = e.toString();
      log('Deploy', 'Retry FAILED · $e');
    } finally {
      entry.updatedAt = DateTime.now();
      deploying = false;
      await _persistTxQueue();
      showPanel(PanelTab.transactions);
    }
  }

  AmlController editorFor(String path) {
    return _editors.putIfAbsent(path, () {
      final c = AmlController(text: savedFiles[path] ?? '');
      c.addListener(() => _onEditorChanged(path));
      return c;
    });
  }

  bool isDirty(String path) =>
      _editors[path] != null && _editors[path]!.text != (savedFiles[path] ?? '');

  bool get anyDirty => savedFiles.keys.any(isDirty);

  /// Open [tab] in [group] (default: the focused group while a
  /// split is visible, else the primary group).
  void openTab(IdeTab tab, {int? group}) {
    final g = group ?? (splitVisible ? focusedGroup : 0);
    if (g == 1 && splitVisible) {
      if (!splitTabs.contains(tab)) splitTabs.add(tab);
      splitActiveTab = tab;
      focusedGroup = 1;
    } else {
      if (!tabs.contains(tab)) tabs.add(tab);
      activeTab = tab;
      focusedGroup = 0;
    }
    if (!tab.special) editorFor(tab.id);
    notifyListeners();
  }

  void openFile(String path, {int? group}) =>
      openTab(IdeTab.file(path), group: group);

  void closeTab(IdeTab tab, {int? group}) {
    // Default to the focused group when it holds the tab.
    final g = group ??
        ((focusedGroup == 1 && splitTabs.contains(tab)) ? 1 : 0);
    if (g == 1) {
      final i = splitTabs.indexOf(tab);
      if (i < 0) return;
      splitTabs.removeAt(i);
      if (splitTabs.isEmpty) {
        // Last split tab closed: the split collapses cleanly.
        splitActiveTab = null;
        focusedGroup = 0;
      } else if (splitActiveTab == tab) {
        splitActiveTab =
            splitTabs[(i - 1).clamp(0, splitTabs.length - 1)];
      }
      notifyListeners();
      return;
    }
    final i = tabs.indexOf(tab);
    if (i < 0) return;
    tabs.removeAt(i);
    if (activeTab == tab) {
      activeTab = tabs.isEmpty
          ? const IdeTab.special('welcome')
          : tabs[(i - 1).clamp(0, tabs.length - 1)];
      if (tabs.isEmpty) tabs.add(activeTab);
    }
    notifyListeners();
  }

  void setSideView(SideView v) {
    if (sideView == v) {
      sidebarVisible = !sidebarVisible;
    } else {
      sideView = v;
      sidebarVisible = true;
    }
    notifyListeners();
  }

  /// Delete a project file (agent tool; approval-gated there).
  void deleteFile(String path) {
    savedFiles.remove(path);
    _editors.remove(path)?.dispose();
    tabs.removeWhere((t) => !t.special && t.id == path);
    splitTabs.removeWhere((t) => !t.special && t.id == path);
    if (splitTabs.isEmpty) {
      splitActiveTab = null;
      focusedGroup = 0;
    } else if (splitActiveTab != null &&
        !splitActiveTab!.special &&
        splitActiveTab!.id == path) {
      splitActiveTab = splitTabs.last;
    }
    if (!activeTab.special && activeTab.id == path) {
      activeTab =
          tabs.isNotEmpty ? tabs.last : const IdeTab.special('welcome');
      if (tabs.isEmpty) tabs.add(activeTab);
    }
    log('AI', 'File deleted: $path');
    notifyListeners();
  }

  /// Write a file on behalf of an AI (Studio Bridge or the
  /// built-in chat): creates or replaces the file, refreshes its
  /// editor and opens it.
  void applyAiFile(String path, String content) {
    final p = path.trim();
    if (p.isEmpty) return;
    savedFiles[p] = content;
    final ed = _editors[p];
    if (ed != null && ed.text != content) {
      ed.value = TextEditingValue(
        text: content,
        selection: const TextSelection.collapsed(offset: 0),
      );
    }
    openTab(IdeTab.file(p));
    log('AI', 'File written by AI: $p');
    notifyListeners();
  }

  void log(String channel, String line) {
    output[channel] = [...(output[channel] ?? []), line];
    notifyListeners();
  }

  void showPanel(PanelTab t) {
    panelTab = t;
    panelVisible = true;
    notifyListeners();
  }

  Future<void> loadTemplate(String name) async {
    final files = <String, String>{};
    for (final path in templates[name]!) {
      files[path] =
          await rootBundle.loadString('assets/templates/$name/$path');
    }
    _resetProject(name, 'main.aml', files);
    log('Studio', 'Template "$name" loaded (${files.length} files).');
  }

  void newProject() {
    _resetProject('untitled', 'main.aml', {
      'main.aml': 'Program Untitled {\n  state { }\n}\n',
    });
    log('Studio', 'New untitled project.');
  }

  void _resetProject(String name, String main, Map<String, String> files) {
    for (final c in _editors.values) {
      c.dispose();
    }
    _editors.clear();
    projectName = name;
    mainPath = main;
    savedFiles = Map<String, String>.from(files);
    compileResult = null;
    deployedAddress = null;
    problems.clear();
    diagnostics = [];
    diagnosticsStale = false;
    _diagnosticsTimer?.cancel();
    _diagnosticsGeneration++;
    splitTabs.clear();
    splitActiveTab = null;
    focusedGroup = 0;
    _projectSavedOnce = false;
    _autoSaveTimer?.cancel();
    tabs
      ..clear()
      ..add(const IdeTab.special('welcome'));
    for (final p in savedFiles.keys) {
      tabs.add(IdeTab.file(p));
    }
    activeTab = IdeTab.file(mainPath);
    editorFor(mainPath);
    notifyListeners();
  }

  void addFile() {
    var i = 2;
    var path = 'file$i.aml';
    while (savedFiles.containsKey(path)) {
      i++;
      path = 'file$i.aml';
    }
    savedFiles[path] = '';
    openFile(path);
    log('Studio', 'Added $path.');
  }

  void syncSavedFromEditors() {
    for (final e in _editors.entries) {
      savedFiles[e.key] = e.value.text;
    }
  }

  Directory get _projectsDir {
    final env = Platform.environment;
    final home = env['USERPROFILE'] ?? env['HOME'] ?? '.';
    return Directory('$home/OctraStudioProjects');
  }

  Future<String> saveProject() async {
    syncSavedFromEditors();
    final dir = _projectsDir;
    await dir.create(recursive: true);
    final file = File('${dir.path}/$projectName.json');
    _projectSavedOnce = true;
    await file.writeAsString(jsonEncode({
      'name': projectName,
      'main': mainPath,
      'files': savedFiles,
      'split': splitStateJson(),
    }));
    notifyListeners();
    log('Studio', 'Project saved to ${file.path}');
    return file.path;
  }

  Future<List<String>> savedProjectNames() async {
    final dir = _projectsDir;
    if (!await dir.exists()) return [];
    return dir
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .map((e) => e.path.split(Platform.pathSeparator).last)
        .toList();
  }

  Future<void> openProjectFile(String fileName) async {
    final raw =
        await File('${_projectsDir.path}/$fileName').readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw 'Not a project file';
    final files = <String, String>{};
    (decoded['files'] as Map).forEach((k, v) => files['$k'] = '$v');
    _resetProject(
      (decoded['name'] ?? fileName.replaceAll('.json', '')).toString(),
      (decoded['main'] ?? 'main.aml').toString(),
      files,
    );
    restoreSplitState(decoded['split']);
    _projectSavedOnce = true;
    log('Studio', 'Project "$projectName" opened.');
  }

  Map<String, String> compilableFiles() {
    syncSavedFromEditors();
    return Map<String, String>.fromEntries(
        savedFiles.entries.where((e) => e.key.endsWith('.aml')));
  }

  Future<void> compile(WalletController ctrl) async {
    if (compiling) return;
    _diagnosticsTimer?.cancel();
    _diagnosticsGeneration++;
    compiling = true;
    problems.clear();
    notifyListeners();
    log('Compile', 'Compiling "$projectName" through the node…');
    try {
      final files = compilableFiles();
      final result = files.length == 1
          ? await ctrl.compileAml(files.values.first)
          : await ctrl.compileAmlMulti(files, mainPath);
      compileResult = result;
      diagnostics = [];
      diagnosticsOffline = false;
      diagnosticsStale = false;
      log('Compile',
          'OK · ${result['size'] ?? '?'} bytes · ${result['instructions'] ?? '?'} instructions'
          '${result['deploy_payload'] != null ? ' · deploy payload ready' : ''}');
      showPanel(PanelTab.output);
      outputChannel = 'Compile';
    } catch (e) {
      problems.add(e.toString());
      if (!isNodeUnreachableError(e.toString())) {
        diagnostics = parseCompileDiagnostics(
          e.toString(),
          mainPath: mainPath,
          knownFiles: compilableFiles().keys.toSet(),
        );
        diagnosticsStale = false;
      }
      log('Compile', 'FAILED · $e');
      showPanel(PanelTab.problems);
    } finally {
      compiling = false;
      notifyListeners();
    }
  }

  /// Deploys the last compile. The shell confirms first (fee +
  /// network), then calls this.
  Future<void> deploy(WalletController ctrl, {String? params}) async {
    final result = compileResult;
    if (result == null || deploying) return;
    deploying = true;
    notifyListeners();
    log('Deploy', 'Deploying "$projectName"…');
    try {
      final deployed = await ctrl.deployProgram(
        bytecodeB64: (result['bytecode'] ?? '').toString(),
        deployPayload: result['deploy_payload']?.toString(),
        params: (params == null || params.trim().isEmpty) ? null : params.trim(),
      );
      deployedAddress = deployed['address']?.toString();
      log('Deploy',
          'Deployed at $deployedAddress · fee ${deployed['fee_ou']} ou');
      showPanel(PanelTab.output);
      outputChannel = 'Deploy';
    } catch (e) {
      problems.add('Deploy failed: $e');
      log('Deploy', 'FAILED · $e');
      // The broadcast failed — save the intent so it can be
      // retried from the Transactions panel after a restart.
      final entry = SavedTx(
        id: TxQueueStore.newId(),
        kind: 'program_deploy',
        label: 'Deploy "$projectName"',
        createdAt: DateTime.now(),
        network: ctrl.isDevnetSync ? 'devnet' : 'mainnet',
        walletAddress: ctrl.currentWallet?.address ?? '',
        payload: {
          'project': projectName,
          'bytecodeB64': (result['bytecode'] ?? '').toString(),
          'deployPayload': result['deploy_payload']?.toString(),
          'params':
              (params == null || params.trim().isEmpty) ? null : params.trim(),
          'feeOu': deployFeeOu,
        },
        status: SavedTxStatus.failed,
        attempts: 1,
        lastError: e.toString(),
        updatedAt: DateTime.now(),
      );
      txQueue.add(entry);
      await _persistTxQueue();
      log('Deploy', 'Saved to the transaction queue for retry.');
      showPanel(PanelTab.transactions);
    } finally {
      deploying = false;
      notifyListeners();
    }
  }

  // ── program loading + source verification ─────────────────────

  Map<String, dynamic>? loadedProgram;
  String? loadedProgramAddress;
  String? verifyVerdict;
  bool verifying = false;

  static dynamic _findKey(dynamic node, List<String> keys) {
    if (node is Map) {
      for (final k in keys) {
        if (node[k] != null) return node[k];
      }
      for (final v in node.values) {
        final found = _findKey(v, keys);
        if (found != null) return found;
      }
    }
    return null;
  }

  Future<void> loadProgram(WalletController ctrl, String address) async {
    final addr = address.trim();
    if (addr.isEmpty) return;
    loadedProgram = await ctrl.programInfo(addr);
    loadedProgramAddress = addr;
    verifyVerdict = null;
    notifyListeners();
    log('Studio', 'Program $addr loaded into the Inspector.');
  }

  /// Source verification, the webcli way: compile the current
  /// project and compare its code against the deployed program.
  Future<void> verifyProgram(WalletController ctrl, String address) async {
    final addr = address.trim();
    if (addr.isEmpty || verifying) return;
    verifying = true;
    notifyListeners();
    try {
      if (compileResult == null) await compile(ctrl);
      final info = await ctrl.programInfo(addr);
      loadedProgram = info;
      loadedProgramAddress = addr;
      final compiledCode =
          _findKey(compileResult, ['bytecode', 'code', 'byte_code']);
      final chainCode =
          _findKey(info, ['bytecode', 'code', 'byte_code']);
      final compiledHash =
          _findKey(compileResult, ['code_hash', 'codeHash', 'hash']);
      final chainHash = _findKey(info, ['code_hash', 'codeHash', 'hash']);
      if (compiledCode != null && chainCode != null) {
        verifyVerdict = compiledCode.toString() == chainCode.toString()
            ? '✓ Verified — this source compiles to the deployed program.'
            : '✗ Mismatch — the compiled code differs from what is deployed at $addr.';
      } else if (compiledHash != null && chainHash != null) {
        verifyVerdict = compiledHash.toString() == chainHash.toString()
            ? '✓ Verified — code hash matches the deployed program.'
            : '✗ Mismatch — code hash differs from the deployed program.';
      } else {
        verifyVerdict =
            'Compiled OK. The node did not expose a comparable code hash '
            'for this program, so no byte-level verdict is possible — '
            'both results are shown in the Inspector.';
      }
      log('Studio', 'Verify $addr: $verifyVerdict');
    } catch (e) {
      verifyVerdict = 'Verification failed: $e';
    } finally {
      verifying = false;
      notifyListeners();
    }
  }

  int get deployFeeOu {
    final payload = compileResult?['deploy_payload']?.toString();
    return (payload != null && payload.isNotEmpty)
        ? WalletController.programDeployBaseOu(payload.length)
        : 200000;
  }

  void setCursor(int line, int col) {
    if (line == cursorLine && col == cursorCol) return;
    cursorLine = line;
    cursorCol = col;
    notifyListeners();
  }
}
