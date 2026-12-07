import 'dart:convert';
import 'dart:io';

import 'package:ouqro_wallet/wallet.dart';

import 'agent_tools.dart';
import 'ai_settings.dart';
import 'ide_state.dart';

/// Studio Bridge — the built-in extension surface that lets an
/// AI drive OctraStudio directly: Claude, Muse, or any tool
/// that can make an HTTP call. Loopback only, token-protected.
///
///   GET  /status           app, network, wallet
///   GET  /project          name, main file, all sources
///   POST /project/file     {path, content} — create/replace a file
///   POST /project/compile  compile through the node
///   GET  /project/output   problems + output logs
///
/// Deploying is deliberately NOT exposed — a human always
/// confirms a deploy in the UI.
class StudioBridge {
  final IdeController ide;
  final WalletController Function() ctrlOf;
  final AiSettings settings;

  /// The agent engine — external agents get the same tools and
  /// the same approval gates as the built-in chat.
  AgentEngine? engine;

  HttpServer? _server;
  int port = 49321;

  /// Remote mode: listen on all interfaces (not just loopback) so
  /// Muse can reach the studio over the owner's Tailscale
  /// network. The token is still required on every request.
  bool remote = false;

  StudioBridge({required this.ide, required this.ctrlOf, required this.settings});

  bool get running => _server != null;
  String get baseUrl => 'http://127.0.0.1:$port';

  Future<bool> start() async {
    if (running) return true;
    final address =
        remote ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;
    for (var p = 49321; p < 49327; p++) {
      try {
        _server = await HttpServer.bind(address, p);
        port = p;
        _server!.listen(_handle);
        ide.log('AI',
            'Studio Bridge listening on $baseUrl${remote ? ' (remote/Tailscale mode)' : ''}');
        return true;
      } catch (_) {
        continue;
      }
    }
    ide.log('AI', 'Studio Bridge could not bind a port (49321–49326 busy).');
    return false;
  }

  /// Switch between loopback-only and Tailscale-reachable,
  /// restarting the listener. Persists via the caller's settings.
  Future<void> setRemote(bool value) async {
    if (value == remote && running) return;
    remote = value;
    await restart();
  }

  /// This machine's reachable addresses for the bridge, labelled:
  /// the 100.64–100.127 range is Tailscale.
  Future<List<(String, String)>> addresses() async {
    final out = <(String, String)>[];
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in ifaces) {
        for (final a in iface.addresses) {
          if (a.isLoopback) continue;
          final ip = a.address;
          final parts = ip.split('.').map(int.tryParse).toList();
          final isTailnet = parts.length == 4 &&
              parts[0] == 100 &&
              (parts[1] ?? 0) >= 64 &&
              (parts[1] ?? 0) <= 127;
          out.add((isTailnet ? 'Tailscale' : 'LAN', 'http://$ip:$port'));
        }
      }
    } catch (_) {}
    return out;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> restart() async {
    await stop();
    await start();
  }

  void _reply(HttpRequest req, int code, Object body) {
    req.response
      ..statusCode = code
      ..headers.contentType = ContentType.json
      ..headers.add('Access-Control-Allow-Origin', '*')
      ..write(jsonEncode(body));
    req.response.close();
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.method == 'OPTIONS') {
        req.response
          ..headers.add('Access-Control-Allow-Origin', '*')
          ..headers.add('Access-Control-Allow-Headers', 'X-Studio-Token, Content-Type');
        await req.response.close();
        return;
      }
      final token = req.headers.value('x-studio-token') ??
          req.uri.queryParameters['token'];
      if (token != settings.bridgeToken) {
        _reply(req, 401, {'error': 'missing or wrong X-Studio-Token'});
        return;
      }
      final ctrl = ctrlOf();
      switch ('${req.method} ${req.uri.path}') {
        case 'GET /status':
          _reply(req, 200, {
            'app': 'OctraStudio',
            'bridge': '1.0',
            'network': ctrl.activeNetworkLabelSync,
            'wallet': ctrl.currentWallet?.address,
            'project': ide.projectName,
            'files': ide.savedFiles.keys.toList(),
          });
        case 'GET /project':
          _reply(req, 200, {
            'name': ide.projectName,
            'main': ide.mainPath,
            'files': ide.compilableFiles(),
          });
        case 'POST /project/file':
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final path = body['path']?.toString() ?? '';
          final content = body['content']?.toString() ?? '';
          if (path.isEmpty) {
            _reply(req, 400, {'error': 'path is required'});
            return;
          }
          ide.applyAiFile(path, content);
          _reply(req, 200, {'ok': true, 'path': path});
        case 'POST /project/compile':
          await ide.compile(ctrl);
          _reply(req, 200, {
            'ok': ide.compileResult != null,
            'problems': ide.problems,
            'result': ide.compileResult == null
                ? null
                : {
                    'size': ide.compileResult!['size'],
                    'instructions': ide.compileResult!['instructions'],
                    'has_deploy_payload':
                        ide.compileResult!['deploy_payload'] != null,
                  },
          });
        case 'GET /project/output':
          _reply(req, 200, {
            'problems': ide.problems,
            'output': ide.output,
          });
        case 'GET /agent/tools':
          final eng = engine;
          if (eng == null) {
            _reply(req, 503, {'error': 'agent engine not ready'});
            return;
          }
          _reply(req, 200, {
            'tools': [
              for (final t in eng.tools)
                {
                  'name': t.name,
                  'description': t.description,
                  'permission': t.permission.name,
                  'input_schema': t.schema,
                },
            ],
          });
        case 'POST /agent/tool':
          final eng2 = engine;
          if (eng2 == null) {
            _reply(req, 503, {'error': 'agent engine not ready'});
            return;
          }
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final name = body['name']?.toString() ?? '';
          final args =
              (body['args'] as Map?)?.cast<String, dynamic>() ?? {};
          // Approval-gated tools wait here until the user decides
          // in the studio's AI view.
          final result = await eng2.invoke(name, args, external: true);
          _reply(req, 200, {'result': result});
        default:
          _reply(req, 404, {'error': 'unknown route'});
      }
    } catch (e) {
      _reply(req, 500, {'error': '$e'});
    }
  }

  /// The ready-to-paste briefing that teaches an external AI the
  /// whole protocol — the "connect Claude / Muse" flow.
  String connectionPrompt() => connectionPromptFor(baseUrl);

  String connectionPromptFor(String base) {
    return '''
You are connected to OctraStudio, the Octra Network developer studio running on my machine. You can read and write the open AML project and compile it through the node. Base URL: $base — send header "X-Studio-Token: ${settings.bridgeToken}" on every request.

Endpoints:
- GET  /status — app, network, wallet, project, file list
- GET  /project — {name, main, files: {path: source}}
- POST /project/file — JSON {path, content} creates or replaces a file and opens it
- POST /project/compile — compiles through the Octra node; returns {ok, problems, result}
- GET  /project/output — problems and output logs
- GET  /agent/tools — the full agent tool catalog (project, compile, deploy, circles end-to-end, chain reads/writes, privacy, views)
- POST /agent/tool — JSON {name, args} runs one tool and returns {result}

Workflow: read the project first, write complete files (not diffs), then compile and fix every problem until ok is true. AML is Octra's contract language; the node compiles it (multi-file projects compile together, the main file is the entry point). Tools marked "ask" (deploy, send, swap, bridge lock, privacy ops, network switch) pop an approval card in the studio and the request waits for my decision — a denial comes back as the tool result; never retry a denied action unchanged.''';
  }
}
