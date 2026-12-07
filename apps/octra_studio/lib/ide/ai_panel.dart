import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/wallet.dart';

import 'agent_tools.dart';
import 'ai_settings.dart';
import 'ide_state.dart';
import 'ide_theme.dart';
import 'studio_bridge.dart';

class _ChatMsg {
  final String role; // 'user' | 'ai' | 'tool' (activity line)
  final String text;
  final List<(String, String)> files; // proposed file writes
  bool applied = false;
  _ChatMsg(this.role, this.text, [this.files = const []]);
}

/// The AI view: (1) Studio Bridge — let Claude, Muse or any
/// AI drive the studio over a local token-protected API;
/// (2) a built-in chat that talks to a provider you configure,
/// sees the open project, and proposes file changes you apply.
class AiTab extends StatefulWidget {
  final IdeController ide;
  final StudioBridge bridge;
  final AiSettings settings;
  final AgentEngine engine;
  const AiTab(
      {super.key,
      required this.ide,
      required this.bridge,
      required this.settings,
      required this.engine});

  @override
  State<AiTab> createState() => _AiTabState();
}

class _AiTabState extends State<AiTab> {
  final _input = TextEditingController();
  final _model = TextEditingController();
  final _endpoint = TextEditingController();
  final _key = TextEditingController();
  final List<_ChatMsg> _chat = [];
  bool _sending = false;
  String? _chatError;
  bool _agentMode = true;
  String? _agentStatus;
  WalletController? _ctrl;

  IdeController get ide => widget.ide;
  AiSettings get settings => widget.settings;
  AgentEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    _model.text = settings.model;
    _endpoint.text = settings.endpoint;
    _key.text = settings.apiKey;
  }

  @override
  void dispose() {
    _input.dispose();
    _model.dispose();
    _endpoint.dispose();
    _key.dispose();
    super.dispose();
  }

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: Ide.uiSize(12.5, color: Ide.faint),
        filled: true,
        fillColor: const Color(0xFF23232F),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        isCollapsed: true,
      );

  Widget _card(String title, String sub, Widget child) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
      decoration: BoxDecoration(
        color: Ide.side,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Ide.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Ide.uiSize(18, color: Colors.white, weight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(sub, style: Ide.uiSize(12.5, color: Ide.faint)),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  String _projectContext() {
    final files = ide.compilableFiles();
    final buf = StringBuffer()
      ..writeln('Project "${ide.projectName}" (main: ${ide.mainPath})');
    for (final e in files.entries) {
      buf.writeln('\n```file:${e.key}\n${e.value}\n```');
    }
    final s = buf.toString();
    return s.length > 22000 ? '${s.substring(0, 22000)}\n…(truncated)' : s;
  }

  static List<(String, String)> _parseFiles(String reply) {
    final out = <(String, String)>[];
    final re = RegExp(r'```file:([^\n]+)\n(.*?)```', dotAll: true);
    for (final m in re.allMatches(reply)) {
      out.add((m.group(1)!.trim(), m.group(2)!));
    }
    return out;
  }

  /// Chat history for the providers: user/ai text only (tool
  /// activity lines stay in the UI), consecutive same-role
  /// messages merged.
  List<Map<String, String>> _history() {
    final out = <Map<String, String>>[];
    for (final m in _chat) {
      if (m.role != 'user' && m.role != 'ai') continue;
      final role = m.role == 'user' ? 'user' : 'assistant';
      if (out.isNotEmpty && out.last['role'] == role) {
        out.last['content'] = '${out.last['content']}\n${m.text}';
      } else {
        out.add({'role': role, 'content': m.text});
      }
    }
    return out;
  }

  /// One model call over the current chat history. Returns the
  /// reply text; throws on provider errors.
  Future<String> _askModel() async {
    const system = 'You are the AI inside OctraStudio, an IDE for Octra '
        'Network AML smart contracts. The node compiles AML; multi-file '
        'projects compile together. When you write or change code, output '
        'each complete file in its own fenced block whose info line is '
        'file:<path> (for example ```file:main.aml). Be concise.';
    final String reply;
    {
      if (settings.provider == 'anthropic') {
        final res = await http.post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'x-api-key': settings.apiKey,
            'anthropic-version': '2023-06-01',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'model': settings.model,
            'max_tokens': 4096,
            'system': '$system\n\nCurrent project:\n${_projectContext()}',
            'messages': _history(),
          }),
        );
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        if (res.statusCode != 200) {
          throw Exception(j['error']?['message'] ?? 'HTTP ${res.statusCode}');
        }
        final content = j['content'] as List;
        reply = content
            .where((c) => c['type'] == 'text')
            .map((c) => c['text'] as String)
            .join('\n');
      } else {
        final base = settings.endpoint.replaceAll(RegExp(r'/$'), '');
        final res = await http.post(
          Uri.parse('$base/chat/completions'),
          headers: {
            'authorization': 'Bearer ${settings.apiKey}',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'model': settings.model,
            'messages': [
              {'role': 'system', 'content': '$system\n\nCurrent project:\n${_projectContext()}'},
              ..._history(),
            ],
          }),
        );
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        if (res.statusCode != 200) {
          throw Exception(j['error']?['message'] ?? 'HTTP ${res.statusCode}');
        }
        reply = (j['choices'] as List).first['message']['content'] as String;
      }
    }
    return reply;
  }

  Future<void> _send() async {
    final prompt = _input.text.trim();
    if (prompt.isEmpty || _sending) return;
    if (settings.apiKey.isEmpty) {
      setState(() => _chatError =
          'Add your API key above first (stored only on this machine).');
      return;
    }
    if (_ctrl == null) return;
    _input.clear();
    setState(() {
      _chat.add(_ChatMsg('user', prompt));
      _sending = true;
      _chatError = null;
    });
    try {
      if (_agentMode) {
        await _sendAgent();
      } else {
        final reply = await _askModel();
        if (!mounted) return;
        setState(() => _chat.add(_ChatMsg('ai', reply, _parseFiles(reply))));
      }
    } catch (e) {
      if (mounted) setState(() => _chatError = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _agentStatus = null;
        });
      }
    }
  }

  static const _agentSystem = 'You are an autonomous agent inside '
      'OctraStudio, an IDE for Octra Network AML smart contracts, with '
      'tools that control the whole app — project, compile/deploy, '
      'programs, circles, bridge, swap, privacy, stealth, wallet and '
      'views.\n'
      'Workflows:\n'
      '- Programs: project_read first, write complete files with '
      'project_write_file, compile after changes, fix problems until it '
      'builds, then deploy_program (approval-gated).\n'
      '- Circles: circle_create makes a new circle (0.2 OCT). Always run '
      'circle_publish_plan before circle_publish so the user sees the '
      'fees in the approval. Sealed publishing needs a passphrase from '
      'the user — ask for it, never invent one, never repeat it back.\n'
      '- Bridge back is two user-signed Ethereum transactions: use '
      'bridge_back_calldata, explain the steps, then track with '
      'bridge_back_record once the user gives you the burn tx hash.\n'
      '- Privacy: PVAC profiles are routed automatically per network; '
      'fees are dynamic. Stealth claims need stealth_scan first.\n'
      'Tools that sign or spend ask the user for approval inside the '
      'studio — if one is denied, do not retry it unchanged; ask what '
      'they want instead. State amounts and networks plainly in your '
      'narration. Be concise; narrate briefly between tool calls.';

  void _activity(String line) {
    if (!mounted) return;
    setState(() => _chat.add(_ChatMsg('tool', line)));
  }

  Future<String> _runTool(String name, Map<String, dynamic> args) async {
    var argLine =
        args.entries.map((e) => '${e.key}: ${e.value}').join(', ');
    if (argLine.length > 90) argLine = '${argLine.substring(0, 90)}…';
    _activity('⚙ $name${argLine.isEmpty ? '' : ' · $argLine'}');
    final out = await engine.invoke(name, args);
    _activity(out.length > 220 ? '${out.substring(0, 220)}…' : out);
    return out;
  }

  /// The agentic loop with native tool use — the model calls
  /// tools, the engine runs them (with approval gates), results
  /// go back, until the model finishes or 12 steps are used.
  Future<void> _sendAgent() async {
    if (settings.provider == 'anthropic') {
      await _agentAnthropic();
    } else {
      await _agentOpenAI();
    }
  }

  Future<void> _agentAnthropic() async {
    final api = <Map<String, dynamic>>[
      for (final m in _history())
        {'role': m['role'], 'content': m['content']},
    ];
    final tools = [
      for (final t in engine.tools)
        {
          'name': t.name,
          'description': t.description,
          'input_schema': t.schema,
        },
    ];
    for (var step = 0; step < 12; step++) {
      if (!mounted) return;
      setState(() => _agentStatus = 'Agent step ${step + 1}…');
      final res = await http.post(
        Uri.parse('https://api.anthropic.com/v1/messages'),
        headers: {
          'x-api-key': settings.apiKey,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'model': settings.model,
          'max_tokens': 4096,
          'system': _agentSystem,
          'tools': tools,
          'messages': api,
        }),
      );
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        throw Exception(j['error']?['message'] ?? 'HTTP ${res.statusCode}');
      }
      final content = (j['content'] as List).cast<Map<String, dynamic>>();
      api.add({'role': 'assistant', 'content': content});
      final texts = content
          .where((c) => c['type'] == 'text')
          .map((c) => c['text'] as String)
          .join('\n')
          .trim();
      if (texts.isNotEmpty && mounted) {
        setState(() => _chat.add(_ChatMsg('ai', texts)));
      }
      final uses = content.where((c) => c['type'] == 'tool_use').toList();
      if (uses.isEmpty) return;
      final results = <Map<String, dynamic>>[];
      for (final u in uses) {
        final out = await _runTool(
            u['name'] as String,
            (u['input'] as Map?)?.cast<String, dynamic>() ?? {});
        results.add({
          'type': 'tool_result',
          'tool_use_id': u['id'],
          'content': out,
        });
      }
      api.add({'role': 'user', 'content': results});
    }
    _activity('Agent stopped after 12 steps.');
  }

  Future<void> _agentOpenAI() async {
    final base = settings.endpoint.replaceAll(RegExp(r'/$'), '');
    final api = <Map<String, dynamic>>[
      {'role': 'system', 'content': _agentSystem},
      for (final m in _history())
        {'role': m['role'], 'content': m['content']},
    ];
    final tools = [
      for (final t in engine.tools)
        {
          'type': 'function',
          'function': {
            'name': t.name,
            'description': t.description,
            'parameters': t.schema,
          },
        },
    ];
    for (var step = 0; step < 12; step++) {
      if (!mounted) return;
      setState(() => _agentStatus = 'Agent step ${step + 1}…');
      final res = await http.post(
        Uri.parse('$base/chat/completions'),
        headers: {
          'authorization': 'Bearer ${settings.apiKey}',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'model': settings.model,
          'tools': tools,
          'messages': api,
        }),
      );
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        throw Exception(j['error']?['message'] ?? 'HTTP ${res.statusCode}');
      }
      final msg =
          ((j['choices'] as List).first as Map)['message'] as Map<String, dynamic>;
      api.add(msg);
      final text = (msg['content'] as String?)?.trim() ?? '';
      if (text.isNotEmpty && mounted) {
        setState(() => _chat.add(_ChatMsg('ai', text)));
      }
      final calls = (msg['tool_calls'] as List?) ?? const [];
      if (calls.isEmpty) return;
      for (final c in calls) {
        final fn = (c as Map)['function'] as Map;
        final name = fn['name'] as String;
        Map<String, dynamic> args = {};
        try {
          args = (jsonDecode(fn['arguments'] as String) as Map)
              .cast<String, dynamic>();
        } catch (_) {}
        final out = await _runTool(name, args);
        api.add({'role': 'tool', 'tool_call_id': c['id'], 'content': out});
      }
    }
    _activity('Agent stopped after 12 steps.');
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    _ctrl = ctrl;
    final bridge = widget.bridge;
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 30, 40, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('AI',
                style: Ide.uiSize(26, color: Colors.white, weight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Connect an AI to the studio, or chat with one right here.',
                style: Ide.uiSize(13.5, color: Ide.muted)),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _connectCard(bridge)),
                const SizedBox(width: 20),
                Expanded(child: _settingsCard()),
              ],
            ),
            const SizedBox(height: 20),
            _approvalsCard(),
            const SizedBox(height: 20),
            _chatCard(ctrl),
          ],
        ),
      ),
    );
  }

  /// Permission center: the trust mode + live approval cards.
  /// When an agent (built-in or external) wants to sign or spend,
  /// it waits here for a human decision.
  Widget _approvalsCard() {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) => _card(
        'Agent permissions',
        'Tools that sign or spend wait for your approval. Reads and project edits run automatically.',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Trust mode', style: Ide.uiSize(12.5, color: Ide.muted)),
                const SizedBox(width: 12),
                DropdownButton<TrustMode>(
                  value: engine.trustMode,
                  dropdownColor: const Color(0xFF25252F),
                  style: Ide.uiSize(12.5),
                  items: const [
                    DropdownMenuItem(
                        value: TrustMode.askSigning,
                        child: Text('Ask for signing & spending')),
                    DropdownMenuItem(
                        value: TrustMode.askAll,
                        child: Text('Ask for everything')),
                    DropdownMenuItem(
                        value: TrustMode.fullAuto,
                        child: Text('Full auto (no asking)')),
                  ],
                  onChanged: (v) {
                    if (v != null) engine.setTrustMode(v);
                  },
                ),
              ],
            ),
            if (engine.pending.isEmpty)
              Text('No actions waiting for approval.',
                  style: Ide.uiSize(12.5, color: Ide.faint))
            else
              for (final ap in engine.pending)
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A2410),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Ide.amber),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 16, color: Ide.amber),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${ap.summary}${ap.external ? '  ·  requested by an external agent' : ''}',
                          style: Ide.uiSize(13, color: Colors.white),
                        ),
                      ),
                      TextButton(
                        onPressed: () => engine.resolveApproval(ap, false),
                        child: Text('Deny', style: Ide.uiSize(13, color: Ide.red)),
                      ),
                      FilledButton(
                        onPressed: () => engine.resolveApproval(ap, true),
                        style: FilledButton.styleFrom(backgroundColor: Ide.green),
                        child: const Text('Approve'),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _connectCard(StudioBridge bridge) {
    return _card(
      'Connect Claude, Muse, any AI',
      'Studio Bridge — a local API an AI can drive: read the project, write files, compile.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.circle,
                  size: 9, color: bridge.running ? Ide.green : Ide.red),
              const SizedBox(width: 7),
              Text(
                bridge.running
                    ? 'Running at ${bridge.baseUrl}'
                    : 'Stopped',
                style: Ide.monoSize(12, color: Ide.muted),
              ),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  if (bridge.running) {
                    await bridge.stop();
                  } else {
                    await bridge.start();
                  }
                  if (mounted) setState(() {});
                },
                child: Text(bridge.running ? 'Stop' : 'Start'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text('Token', style: Ide.uiSize(11.5, color: Ide.faint)),
          const SizedBox(height: 4),
          SelectableText(settings.bridgeToken, style: Ide.monoSize(12, color: Ide.muted)),
          const SizedBox(height: 14),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () => Clipboard.setData(
                    ClipboardData(text: bridge.connectionPrompt())),
                icon: const Icon(Icons.copy, size: 14),
                label: const Text('Copy connection prompt'),
                style: FilledButton.styleFrom(backgroundColor: Ide.accent),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: () async {
                  await settings.regenerateToken();
                  await bridge.restart();
                  if (mounted) setState(() {});
                },
                child: const Text('New token'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Paste the prompt into Claude or Muse (or any assistant that can '
            'call HTTP) and it can build in this studio with you. Deploying '
            'always stays a human click.',
            style: Ide.uiSize(12, color: Ide.faint),
          ),
          const Divider(height: 28, color: Ide.lineSoft),
          Text('Connect Muse from your chat',
              style: Ide.uiSize(14, color: Colors.white, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            'Let the Muse in your chat reach this studio over your '
            'Tailscale network, so you can say "build it in the studio" '
            'there and watch it happen here.',
            style: Ide.uiSize(12, color: Ide.faint),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Switch(
                value: settings.bridgeRemote,
                activeThumbColor: Ide.accent,
                onChanged: (v) async {
                  settings.bridgeRemote = v;
                  await settings.save();
                  await bridge.setRemote(v);
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  settings.bridgeRemote
                      ? 'Muse connection ON — the bridge is reachable on your tailnet'
                      : 'Muse connection off (loopback only)',
                  style: Ide.uiSize(12.5, color: Ide.muted),
                ),
              ),
            ],
          ),
          if (settings.bridgeRemote)
            FutureBuilder<List<(String, String)>>(
              future: bridge.addresses(),
              builder: (context, snap) {
                final addrs = snap.data ?? const <(String, String)>[];
                final tailnet =
                    addrs.where((a) => a.$1 == 'Tailscale').toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final a in addrs)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText('${a.$1}  ·  ${a.$2}',
                            style: Ide.monoSize(12,
                                color: a.$1 == 'Tailscale'
                                    ? Ide.text
                                    : Ide.faint)),
                      ),
                    if (tailnet.isEmpty)
                      Text(
                        'No Tailscale address found — is Tailscale running on this PC?',
                        style: Ide.uiSize(12, color: Ide.amber),
                      ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: tailnet.isEmpty
                          ? null
                          : () => Clipboard.setData(ClipboardData(
                              text: bridge.connectionPromptFor(tailnet.first.$2))),
                      icon: const Icon(Icons.copy, size: 14),
                      label: const Text('Copy details for Muse'),
                      style: FilledButton.styleFrom(backgroundColor: Ide.violet),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _settingsCard() {
    return _card(
      'Built-in chat provider',
      'For the chat below. The key is stored only on this machine.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: settings.provider,
                  decoration: _field('Provider'),
                  dropdownColor: const Color(0xFF25252F),
                  items: const [
                    DropdownMenuItem(value: 'anthropic', child: Text('Anthropic (Claude)')),
                    DropdownMenuItem(value: 'openai', child: Text('OpenAI-compatible')),
                  ],
                  onChanged: (v) => setState(() => settings.provider = v ?? 'anthropic'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _model,
                  style: Ide.uiSize(12.5),
                  decoration: _field('Model'),
                ),
              ),
            ],
          ),
          if (settings.provider == 'openai') ...[
            const SizedBox(height: 10),
            TextField(
              controller: _endpoint,
              style: Ide.monoSize(12),
              decoration: _field('Base URL (e.g. https://api.openai.com/v1)'),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _key,
            obscureText: true,
            style: Ide.uiSize(12.5),
            decoration: _field('API key'),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: () async {
                settings.model = _model.text.trim();
                settings.endpoint = _endpoint.text.trim();
                settings.apiKey = _key.text.trim();
                await settings.save();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('AI settings saved on this machine.')));
                }
              },
              style: FilledButton.styleFrom(backgroundColor: Ide.accent),
              child: const Text('Save provider'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chatCard(WalletController ctrl) {
    return _card(
      'Chat — build from a prompt',
      'In agent mode the AI drives the whole studio with tools and asks permission before anything that signs or spends.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_chat.isEmpty) ...[
            Text('Try one of these, or type your own:',
                style: Ide.uiSize(12.5, color: Ide.faint)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final prompt in const [
                  'Write a token program and compile it',
                  'Create a circle and publish a landing page for it',
                  'Check my wallet, balances and node status',
                  'Add a pause function to my program',
                  'Plan a publish of my project files to my circle',
                  'Scan for stealth transfers I can claim',
                ])
                  ActionChip(
                    label: Text(prompt, style: Ide.uiSize(12)),
                    backgroundColor: const Color(0xFF23232F),
                    side: const BorderSide(color: Ide.lineSoft),
                    onPressed: () => setState(() => _input.text = prompt),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          for (final m in _chat)
            if (m.role == 'tool')
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 4),
                child: Text(m.text, style: Ide.monoSize(11, color: Ide.faint)),
              )
            else ...[
              Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: m.role == 'user'
                    ? const Color(0xFF23233A)
                    : const Color(0xFF14141B),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Ide.lineSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.role == 'user' ? 'You' : 'AI',
                      style: Ide.uiSize(11, color: Ide.accent, weight: FontWeight.w700)),
                  const SizedBox(height: 5),
                  SelectableText(m.text, style: Ide.uiSize(13, color: Ide.muted)),
                  if (m.files.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        FilledButton(
                          onPressed: m.applied
                              ? null
                              : () {
                                  for (final f in m.files) {
                                    ide.applyAiFile(f.$1, f.$2);
                                  }
                                  setState(() => m.applied = true);
                                },
                          style: FilledButton.styleFrom(backgroundColor: Ide.green),
                          child: Text(m.applied
                              ? 'Applied ✓'
                              : 'Apply ${m.files.length} file(s)'),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () => ide.compile(ctrl),
                          child: const Text('Compile'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            m.files.map((f) => f.$1).join(', '),
                            style: Ide.monoSize(11, color: Ide.faint),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_chatError != null) ...[
            Text(_chatError!, style: Ide.uiSize(12.5, color: Ide.red)),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Switch(
                value: _agentMode,
                activeThumbColor: Ide.accent,
                onChanged: (v) => setState(() => _agentMode = v),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _agentMode
                      ? 'Agent mode — the AI controls the whole studio through tools (files, compile, chain, views); signing actions ask your permission below'
                      : 'Agent mode off — plain chat; you review and apply each reply yourself',
                  style: Ide.uiSize(12, color: Ide.muted),
                ),
              ),
              if (_agentStatus != null)
                Text(_agentStatus!, style: Ide.uiSize(12, color: Ide.amber)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  style: Ide.uiSize(13.5),
                  decoration: _field('Ask the AI to build or change something…'),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _sending ? null : _send,
                style: FilledButton.styleFrom(
                    backgroundColor: Ide.accent,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
                child: Text(_sending ? 'Thinking…' : 'Send'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
