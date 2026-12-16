import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Local AI settings for OctraStudio: provider choice + API key
/// for the built-in chat, and the Studio Bridge token. Stored as
/// JSON in ~/.octra-studio.json — this machine only, never synced.
class AiSettings {
  String provider; // 'anthropic' | 'openai'
  String apiKey;
  String model;
  String endpoint; // OpenAI-compatible base URL
  String bridgeToken;
  bool bridgeRemote; // reachable over Tailscale for Muse

  AiSettings({
    this.provider = 'anthropic',
    this.apiKey = '',
    this.model = 'claude-sonnet-4-5',
    this.endpoint = 'https://api.openai.com/v1',
    this.bridgeToken = '',
    this.bridgeRemote = false,
  });

  static File get _file {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return File('$home/.octra-studio.json');
  }

  static String _newToken() {
    final r = Random.secure();
    return List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  static Future<AiSettings> load() async {
    try {
      final f = _file;
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final s = AiSettings(
          provider: j['provider']?.toString() ?? 'anthropic',
          apiKey: j['apiKey']?.toString() ?? '',
          model: j['model']?.toString() ?? 'claude-sonnet-4-5',
          endpoint: j['endpoint']?.toString() ?? 'https://api.openai.com/v1',
          bridgeToken: j['bridgeToken']?.toString() ?? '',
          bridgeRemote: j['bridgeRemote'] == true,
        );
        if (s.bridgeToken.isEmpty) {
          s.bridgeToken = _newToken();
          await s.save();
        }
        return s;
      }
    } catch (_) {}
    final s = AiSettings(bridgeToken: _newToken());
    await s.save();
    return s;
  }

  Future<void> save() async {
    try {
      // Merge into the shared file so the workbench preferences
      // under the `ide` key (see ide_settings.dart) survive.
      var root = <String, dynamic>{};
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        if (decoded is Map<String, dynamic>) root = decoded;
      }
      root.addAll({
        'provider': provider,
        'apiKey': apiKey,
        'model': model,
        'endpoint': endpoint,
        'bridgeToken': bridgeToken,
        'bridgeRemote': bridgeRemote,
      });
      await _file.writeAsString(jsonEncode(root));
    } catch (_) {}
  }

  Future<void> regenerateToken() async {
    bridgeToken = _newToken();
    await save();
  }
}
