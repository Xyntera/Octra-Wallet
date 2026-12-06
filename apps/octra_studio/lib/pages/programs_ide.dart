import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/wallet.dart';

/// Programs IDE: write AML, compile it through the node itself
/// (octra_compileAml / octra_compileAmlMulti — the same RPCs
/// webcli's IDE uses), inspect the result, and deploy with
/// webcli's fee rule. Projects save as JSON under
/// ~/OctraStudioProjects.
class ProgramsIdePage extends StatefulWidget {
  const ProgramsIdePage({super.key});

  @override
  State<ProgramsIdePage> createState() => _ProgramsIdePageState();
}

class _ProgramsIdePageState extends State<ProgramsIdePage> {
  static const _templates = <String, List<String>>{
    'empty': ['main.aml'],
    'token': ['main.aml', 'interfaces/IOCS01.aml'],
    'vault': ['main.aml'],
    'escrow': ['main.aml'],
    'multisig': ['main.aml'],
    'amm': ['main.aml'],
  };

  Map<String, String> _files = {
    'main.aml': 'Program MyProgram {\n'
        '  state { owner: address }\n'
        '  constructor() {\n'
        '    self.owner = caller\n'
        '  }\n'
        '}\n',
  };
  String _currentPath = 'main.aml';
  String _mainPath = 'main.aml';
  String _projectName = 'untitled';
  final _editor = TextEditingController();
  final _params = TextEditingController();
  Map<String, dynamic>? _compileResult;
  String _log = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _editor.text = _files[_currentPath] ?? '';
    _editor.addListener(() {
      _files[_currentPath] = _editor.text;
    });
  }

  @override
  void dispose() {
    _editor.dispose();
    _params.dispose();
    super.dispose();
  }

  WalletController get _ctrl => context.read<WalletController>();

  void _say(String message) => setState(() => _log = message);

  void _switchFile(String path) {
    setState(() {
      _currentPath = path;
      _editor.text = _files[path] ?? '';
    });
  }

  Future<void> _loadTemplate(String name) async {
    final files = <String, String>{};
    for (final path in _templates[name]!) {
      files[path] =
          await rootBundle.loadString('assets/templates/$name/$path');
    }
    setState(() {
      _files = files;
      _mainPath = 'main.aml';
      _projectName = name;
      _compileResult = null;
      _switchFile('main.aml');
      _log = 'Template "$name" loaded';
    });
  }

  void _addFile() {
    var i = 2;
    var path = 'file$i.aml';
    while (_files.containsKey(path)) {
      i++;
      path = 'file$i.aml';
    }
    setState(() {
      _files[path] = '';
      _switchFile(path);
    });
  }

  Future<void> _compile() async {
    setState(() {
      _busy = true;
      _log = 'Compiling through the node…';
    });
    try {
      final compilable = Map<String, String>.fromEntries(
          _files.entries.where((e) => e.key.endsWith('.aml')));
      final result = compilable.length == 1
          ? await _ctrl.compileAml(compilable.values.first)
          : await _ctrl.compileAmlMulti(compilable, _mainPath);
      if (!mounted) return;
      setState(() {
        _compileResult = result;
        _log = 'Compiled: ${result['size'] ?? '?'} bytes, '
            '${result['instructions'] ?? '?'} instructions'
            '${result['deploy_payload'] != null ? ', deploy payload ready' : ''}';
      });
    } catch (e) {
      if (mounted) _say('Compile failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deploy() async {
    final result = _compileResult;
    if (result == null) return;
    final bytecode = (result['bytecode'] ?? '').toString();
    final payload = result['deploy_payload']?.toString();
    if (bytecode.isEmpty) {
      _say('Nothing to deploy — compile first');
      return;
    }
    final fee = payload != null && payload.isNotEmpty
        ? WalletController.programDeployBaseOu(payload.length)
        : 200000;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Deploy program?'),
        content: Text(
            'Network: ${_ctrl.isDevnetSync ? 'devnet' : 'mainnet'}\n'
            'Base fee: $fee ou (the node minimum applies when it is '
            'a sanctioned multiple)\n'
            'The contract address is computed by the node from the '
            'bytecode and your deploy nonce.'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: const Text('Deploy'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _log = 'Deploying…';
    });
    try {
      final deployed = await _ctrl.deployProgram(
        bytecodeB64: bytecode,
        deployPayload: payload,
        params: _params.text.trim().isEmpty ? null : _params.text.trim(),
      );
      if (!mounted) return;
      _say('Deployed: ${deployed['address']} (fee ${deployed['fee_ou']} ou)');
    } catch (e) {
      if (mounted) _say('Deploy failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Directory get _projectsDir {
    final env = Platform.environment;
    final home = env['USERPROFILE'] ?? env['HOME'] ?? '.';
    return Directory('$home/OctraStudioProjects');
  }

  Future<void> _saveProject() async {
    try {
      final dir = _projectsDir;
      await dir.create(recursive: true);
      final file = File('${dir.path}/$_projectName.json');
      await file.writeAsString(jsonEncode({
        'name': _projectName,
        'main': _mainPath,
        'files': _files,
      }));
      _say('Saved to ${file.path}');
    } catch (e) {
      _say('Save failed: $e');
    }
  }

  Future<void> _openProject() async {
    try {
      final dir = _projectsDir;
      if (!await dir.exists()) {
        _say('No saved projects yet (${dir.path})');
        return;
      }
      final names = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.json'))
          .map((e) => e.path.split(Platform.pathSeparator).last)
          .toList();
      if (!mounted) return;
      if (names.isEmpty) {
        _say('No saved projects yet');
        return;
      }
      final picked = await showCupertinoDialog<String>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Open project'),
          content: Column(
            children: [
              for (final name in names)
                CupertinoButton(
                  onPressed: () => Navigator.pop(ctx, name),
                  child: Text(name.replaceAll('.json', '')),
                ),
            ],
          ),
          actions: [
            CupertinoDialogAction(
              child: const Text('Cancel'),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      );
      if (picked == null || !mounted) return;
      final decoded = jsonDecode(
          await File('${dir.path}/$picked').readAsString());
      if (decoded is Map) {
        setState(() {
          _files = Map<String, String>.from(
              (decoded['files'] as Map).map(
                  (k, v) => MapEntry(k.toString(), v.toString())));
          _mainPath = decoded['main']?.toString() ?? 'main.aml';
          _projectName = decoded['name']?.toString() ?? 'project';
          _compileResult = null;
          _switchFile(_files.containsKey(_mainPath)
              ? _mainPath
              : _files.keys.first);
          _log = 'Opened $_projectName';
        });
      }
    } catch (e) {
      _say('Open failed: $e');
    }
  }

  Widget _field(TextEditingController controller, String placeholder,
      {int maxLines = 1, bool mono = false}) {
    return CupertinoTextField(
      controller: controller,
      maxLines: maxLines,
      placeholder: placeholder,
      placeholderStyle: GoogleFonts.outfit(color: Colors.white30, fontSize: 13),
      style: mono
          ? GoogleFonts.robotoMono(color: Colors.white, fontSize: 13)
          : GoogleFonts.outfit(color: Colors.white, fontSize: 13.5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
    );
  }

  Widget _button(String label, VoidCallback? onPressed,
      {bool primary = false}) {
    return CupertinoButton(
      color: primary ? CupertinoColors.systemBlue : null,
      borderRadius: BorderRadius.circular(10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      onPressed: onPressed,
      child: Text(label,
          style: GoogleFonts.outfit(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _compileResult;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 30),
      children: [
        Text('Programs IDE',
            style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          'AML source compiles on the node itself — no local '
          'toolchain. Templates are the official webcli set.',
          style: GoogleFonts.outfit(color: Colors.white38, fontSize: 13),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in _templates.keys)
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(16),
                onPressed: () => _loadTemplate(name),
                child: Text(name,
                    style: GoogleFonts.outfit(
                        color: Colors.white70, fontSize: 12.5)),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final path in _files.keys)
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: path == _currentPath
                    ? CupertinoColors.systemBlue.withValues(alpha: 0.35)
                    : Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
                onPressed: () => _switchFile(path),
                child: Text(
                    path == _mainPath ? '$path ★' : path,
                    style: GoogleFonts.robotoMono(
                        color: Colors.white, fontSize: 12)),
              ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              onPressed: _addFile,
              child: const Text('+ File'),
            ),
            if (_files.length > 1)
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                onPressed: () => setState(() {
                  _files.remove(_currentPath);
                  if (_mainPath == _currentPath) {
                    _mainPath = _files.keys.first;
                  }
                  _switchFile(_files.keys.first);
                }),
                child: const Text('Remove file'),
              ),
            if (_currentPath != _mainPath)
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                onPressed: () => setState(() => _mainPath = _currentPath),
                child: const Text('Set as main'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _field(_editor, 'AML source', maxLines: 16, mono: true),
        const SizedBox(height: 12),
        _field(_params, 'Constructor params (optional, JSON)'),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _button('Compile', _busy ? null : _compile, primary: true),
            _button('Deploy',
                (_busy || result == null) ? null : _deploy),
            _button('Save project', _saveProject),
            _button('Open project', _openProject),
          ],
        ),
        if (_log.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_log,
              style:
                  GoogleFonts.outfit(color: Colors.white70, fontSize: 13)),
        ],
        if (result != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(result),
              style: GoogleFonts.robotoMono(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 11.5),
            ),
          ),
        ],
      ],
    );
  }
}
