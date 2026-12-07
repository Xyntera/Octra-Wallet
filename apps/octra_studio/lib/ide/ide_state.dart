import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'code_editor.dart';

enum SideView { explorer, search, circles, contracts, accounts }

enum PanelTab { problems, output, console, transactions }

/// One editor tab: a project file, or a special surface
/// (welcome / circle-studio / circle-manager / dev-tools / wallet).
class IdeTab {
  final String id; // file path, or special id
  final bool special;
  const IdeTab.file(this.id) : special = false;
  const IdeTab.special(this.id) : special = true;

  String get label => special
      ? const {
          'welcome': 'Welcome',
          'circle-studio': 'Circle Studio',
          'circle-manager': 'Circle Manager',
          'dev-tools': 'Developer Tools',
          'chain-tools': 'Chain Tools',
          'wallet': 'Wallet',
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

  int cursorLine = 1;
  int cursorCol = 1;

  IdeController() {
    log('Studio', 'OctraStudio workbench ready.');
    log('Studio', 'Pick a template in the Explorer or open a project.');
  }

  AmlController editorFor(String path) {
    return _editors.putIfAbsent(path, () {
      final c = AmlController(text: savedFiles[path] ?? '');
      c.addListener(notifyListeners);
      return c;
    });
  }

  bool isDirty(String path) =>
      _editors[path] != null && _editors[path]!.text != (savedFiles[path] ?? '');

  bool get anyDirty => savedFiles.keys.any(isDirty);

  void openTab(IdeTab tab) {
    if (!tabs.contains(tab)) tabs.add(tab);
    activeTab = tab;
    if (!tab.special) editorFor(tab.id);
    notifyListeners();
  }

  void openFile(String path) => openTab(IdeTab.file(path));

  void closeTab(IdeTab tab) {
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
      c.removeListener(notifyListeners);
      c.dispose();
    }
    _editors.clear();
    projectName = name;
    mainPath = main;
    savedFiles = Map<String, String>.from(files);
    compileResult = null;
    deployedAddress = null;
    problems.clear();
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
    await file.writeAsString(jsonEncode({
      'name': projectName,
      'main': mainPath,
      'files': savedFiles,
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
    log('Studio', 'Project "$projectName" opened.');
  }

  Map<String, String> compilableFiles() {
    syncSavedFromEditors();
    return Map<String, String>.fromEntries(
        savedFiles.entries.where((e) => e.key.endsWith('.aml')));
  }

  Future<void> compile(WalletController ctrl) async {
    if (compiling) return;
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
      log('Compile',
          'OK · ${result['size'] ?? '?'} bytes · ${result['instructions'] ?? '?'} instructions'
          '${result['deploy_payload'] != null ? ' · deploy payload ready' : ''}');
      showPanel(PanelTab.output);
      outputChannel = 'Compile';
    } catch (e) {
      problems.add(e.toString());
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
      showPanel(PanelTab.problems);
    } finally {
      deploying = false;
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
