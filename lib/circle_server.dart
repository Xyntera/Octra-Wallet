import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'native/octra_rust_core.dart';
import 'utils/chunk_reassembly.dart';

/// One fetched circle resource: raw bytes plus the content type the
/// node reported (may be empty; the server guesses from the path).
typedef CircleAsset = ({Uint8List bytes, String contentType, bool sealed});

/// Fetches a circle resource by path — public assets directly,
/// sealed assets decrypted locally before they reach this server.
typedef CircleAssetFetcher = Future<CircleAsset> Function(
    String circleId, String path);

/// Circle ids are `oct` followed by 44 base58 characters (the
/// base58 alphabet excludes 0, O, I and l). Anything else is not a
/// circle id and must never reach the host page or the asset routes
/// (W2-2: an unvalidated id was substituted unescaped into the host
/// page, allowing script breakout in the bridge's own context).
final RegExp circleIdPattern = RegExp(r'^oct[1-9A-HJ-NP-Za-km-z]{44}$');

/// Whether [id] is a syntactically valid circle id.
///
/// Rust core slice 2: the Rust core is primary when it loads; the
/// regex above is the fallback, with identical accept/reject
/// semantics (differential-tested, incl. bad-charset, wrong-length,
/// trailing-newline and NUL cases). Inputs that cannot cross the
/// C ABI without drift (see [isRustCoreSafeString]) always take
/// the regex path — a valid id is printable ASCII by definition,
/// so nothing legitimate is affected.
bool isValidCircleId(String id, {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest && isRustCoreSafeString(id)) {
    final native = OctraRustCore.tryLoad();
    if (native != null) return native.isValidCircleId(id);
    logRustCoreFallbackOnce('circle id validation');
  }
  return circleIdPattern.hasMatch(id);
}

/// Escapes a value for a double-quoted HTML attribute.
String escapeHtmlAttribute(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// Escapes a value for a single-quoted JS string literal in an
/// inline script (also neutralizes `</script>` breakouts).
String escapeJsString(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll("'", "\\'")
    .replaceAll('"', '\\"')
    .replaceAll('\n', '\\n')
    .replaceAll('\r', '\\r')
    .replaceAll('<', '\\x3c')
    .replaceAll('>', '\\x3e')
    .replaceAll('&', '\\x26');

/// Normalizes a circle resource path for use inside a URL in the
/// host page: forces a leading slash, drops any query/fragment (the
/// host page builds the query itself), and percent-encodes each
/// segment so no character can break out of the attribute or alter
/// the URL structure.
String encodeServingPath(String path) {
  var p = path.isEmpty ? '/index.html' : path;
  final q = p.indexOf('?');
  if (q >= 0) p = p.substring(0, q);
  final h = p.indexOf('#');
  if (h >= 0) p = p.substring(0, h);
  if (!p.startsWith('/')) p = '/$p';
  return p.split('/').map(Uri.encodeComponent).join('/');
}

/// Handles a wallet-mediated action requested by a circle page: a
/// program call, a bridge method, or one of the local API posts.
/// Returns the JSON result handed back to the page; throwing fails
/// the request with a plain-language error. Implementations are
/// expected to ask the user before anything is signed.
typedef CircleActionHandler = Future<Map<String, dynamic>> Function(
    String method, Map<String, dynamic> payload, String circleId);

/// Local HTTP server that runs circle apps inside the wallet,
/// mirroring the official web client's model:
///
/// * `GET /oct/{circle_id}/{path}` serves the circle's resources,
///   fetched through the node RPC (sealed resources are decrypted
///   before serving). HTML pages get the circle bridge prelude
///   injected, which provides `window.OctraCircle` — the same
///   postMessage bridge protocol the official client uses.
/// * `GET /view/{circle_id}` serves the host page: an iframe for the
///   circle plus the bridge dispatcher. Bridge requests travel to
///   the wallet either through the webview's JS handler or, when the
///   circle is open in an external browser, through `POST /bridge`.
/// * The local API subset circle apps call directly:
///   `GET /api/circle/asset`, `POST /api/program/call`,
///   `POST /api/circle/deploy`, `POST /api/circle/asset_plain`.
///
/// The server binds to 127.0.0.1 only and requires a per-session
/// token on every route. The token is visible to the circle page
/// (as in the official client); the real guard is that no route
/// accepts a PIN or key material — anything that signs goes through
/// the [CircleActionHandler], which confirms natively in the app.
///
/// Isolation (W2-2, mirroring the official client): circle pages
/// are served with a restrictive Content-Security-Policy (no
/// external network, no remote scripts, no nested frames), the
/// host page embeds them in an iframe sandboxed WITHOUT
/// allow-same-origin (so circle script can only speak the
/// token-checked postMessage bridge, never reach the host page or
/// the webview's JS handlers directly), circle ids are validated
/// before they are substituted or served, and every substitution
/// into the host page is escaped for its context.
class CircleServer {
  CircleServer._(this._server, this.token, this._fetchAsset, this._onAction);

  final HttpServer _server;
  final String token;
  final CircleAssetFetcher _fetchAsset;
  final CircleActionHandler _onAction;
  final Map<String, CircleAsset> _cache = {};

  static const String chunksManifestType =
      'application/vnd.octra.circle.chunks+json';

  int get port => _server.port;

  static Future<CircleServer> start({
    required CircleAssetFetcher fetchAsset,
    required CircleActionHandler onAction,
  }) async {
    final rnd = Random.secure();
    final token = List.generate(
        16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final self = CircleServer._(server, token, fetchAsset, onAction);
    server.listen(self._handle);
    return self;
  }

  Future<void> close() async {
    _cache.clear();
    await _server.close(force: true);
  }

  /// URL of the host page for [circleId] (the circle browser loads
  /// this; it can also be opened in an external browser).
  String viewUrl(String circleId, {String path = '/index.html'}) {
    if (!isValidCircleId(circleId)) {
      throw ArgumentError.value(circleId, 'circleId', 'invalid circle id');
    }
    return 'http://127.0.0.1:$port/view/$circleId'
        '?t=$token&path=${Uri.encodeComponent(path)}';
  }

  /// The Content-Security-Policy served with circle HTML pages —
  /// the webcli policy (`static/circles.js`: injectPublicPolicy /
  /// injectSealedPolicy) adapted to this server's model: webcli
  /// materializes every resource to a data: URL, while here the
  /// circle's own resources come from this loopback origin, so the
  /// origin replaces data: in the resource directives. The security
  /// properties match: no external network at all (connect-src is
  /// this origin only, which serves nothing but the circle's own
  /// resources and token-checked API routes), no remote scripts, no
  /// nested frames/workers/objects, no base or form targets.
  String get _circleContentSecurityPolicy {
    final origin = 'http://127.0.0.1:$port';
    return "default-src 'none'; "
        "script-src 'unsafe-inline' $origin; "
        "style-src 'unsafe-inline' $origin; "
        "img-src data: blob: $origin; "
        "font-src data: $origin; "
        "media-src data: blob: $origin; "
        "connect-src $origin; "
        "frame-src 'none'; child-src 'none'; worker-src 'none'; "
        "object-src 'none'; base-uri 'none'; form-action 'none'; "
        "manifest-src 'none'";
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.uri.queryParameters['t'] != token) {
        return _json(req, 403, {'error': 'invalid session token'});
      }
      final seg = req.uri.pathSegments;
      if (seg.length >= 2 && seg[0] == 'view') {
        if (!isValidCircleId(seg[1])) {
          return _json(req, 400, {'error': 'invalid circle id'});
        }
        return _hostPage(req, seg[1]);
      }
      if (seg.length >= 2 && seg[0] == 'oct') {
        if (!isValidCircleId(seg[1])) {
          return _json(req, 400, {'error': 'invalid circle id'});
        }
        final path = seg.length > 2 ? '/${seg.sublist(2).join('/')}' : '/';
        return _asset(req, seg[1], path);
      }
      if (seg.length == 3 && seg[0] == 'api' && seg[1] == 'circle' && seg[2] == 'asset') {
        return _apiAsset(req);
      }
      if (seg.length == 3 && seg[0] == 'api' && seg[1] == 'program' && seg[2] == 'call') {
        return _apiAction(req, 'program.call');
      }
      if (seg.length == 3 && seg[0] == 'api' && seg[1] == 'circle' &&
          (seg[2] == 'deploy' || seg[2] == 'asset_plain')) {
        return _apiAction(req, 'circle.${seg[2]}');
      }
      if (seg.length == 1 && seg[0] == 'bridge') {
        return _bridge(req);
      }
      return _json(req, 404, {'error': 'not found'});
    } catch (e) {
      try {
        return _json(req, 500, {'error': _plainError(e)});
      } catch (_) {
        return;
      }
    }
  }

  String _plainError(Object e) => e
      .toString()
      .replaceFirst('Bad state: ', '')
      .replaceFirst('StateError: ', '')
      .replaceFirst('FormatException: ', '');

  Future<void> _json(HttpRequest req, int status, Object body) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<CircleAsset> _fetch(String circleId, String path) async {
    final key = '$circleId $path';
    final hit = _cache[key];
    if (hit != null) return hit;
    var asset = await _fetchAsset(circleId, path);
    if (asset.contentType.trim() == chunksManifestType) {
      asset = await _reassemble(circleId, asset);
    }
    if (_cache.length > 128) _cache.clear();
    _cache[key] = asset;
    return asset;
  }

  /// Large assets (> 2 MiB) are stored as a manifest plus chunk
  /// resources under `/.octra/chunks/<sha256>/<index>`; stitch them
  /// back together in order (same layout the official client uses).
  ///
  /// Hash-verified (security finding (c)): every chunk's size and
  /// SHA-256, the total size, and the total SHA-256 are checked
  /// against the manifest before any bytes are served — via the
  /// Rust core when it loads, otherwise the equally-verifying Dart
  /// implementation. A mismatch throws and the asset is not served.
  Future<CircleAsset> _reassemble(String circleId, CircleAsset manifestAsset) async {
    final manifest = parseChunkManifest(manifestAsset.bytes);
    final parts = <Uint8List>[];
    for (final chunk in manifest.chunks) {
      final part = await _fetchAsset(circleId, chunk.path);
      parts.add(part.bytes);
    }
    final bytes = reassembleChunksVerified(manifestAsset.bytes, parts);
    return (
      bytes: bytes,
      contentType: manifest.contentType,
      sealed: manifestAsset.sealed,
    );
  }

  Future<void> _asset(HttpRequest req, String circleId, String rawPath) async {
    final path = rawPath == '/' ? '/index.html' : rawPath;
    final asset = await _fetch(circleId, path);
    var contentType = asset.contentType.trim();
    if (contentType.isEmpty) contentType = _guessContentType(path);
    var bytes = asset.bytes;
    final isHtml = contentType.toLowerCase().contains('text/html');
    if (isHtml) {
      bytes = _injectPrelude(bytes, circleId, path);
      contentType = 'text/html; charset=utf-8';
    }
    req.response.statusCode = 200;
    req.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    req.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (isHtml) {
      // W2-2: circle pages run under the webcli-equivalent CSP.
      req.response.headers.set(
          'Content-Security-Policy', _circleContentSecurityPolicy);
      req.response.headers.set('Referrer-Policy', 'no-referrer');
    }
    req.response.add(bytes);
    await req.response.close();
  }

  Future<void> _apiAsset(HttpRequest req) async {
    final circleId = req.uri.queryParameters['circle_id'] ?? '';
    final path = req.uri.queryParameters['path'] ?? '/index.html';
    if (circleId.isEmpty) {
      return _json(req, 400, {'error': 'circle_id required'});
    }
    if (!isValidCircleId(circleId)) {
      return _json(req, 400, {'error': 'invalid circle id'});
    }
    final asset = await _fetch(circleId, path);
    return _json(req, 200, {
      'circle_id': circleId,
      'canonical_path': path,
      'content_type':
          asset.contentType.isEmpty ? _guessContentType(path) : asset.contentType,
      'encoding': 'identity',
      'size_bytes': asset.bytes.length.toString(),
      'body_b64': base64Encode(asset.bytes),
    });
  }

  Future<Map<String, dynamic>> _readBody(HttpRequest req) async {
    final text = await utf8.decoder.bind(req).join();
    if (text.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const FormatException('request body must be a JSON object');
  }

  Future<void> _apiAction(HttpRequest req, String method) async {
    if (req.method != 'POST') {
      return _json(req, 405, {'error': 'POST required'});
    }
    final body = await _readBody(req);
    final circleId = (body['circle_id'] ?? '').toString();
    try {
      final result = await _onAction(method, body, circleId);
      return _json(req, result.containsKey('error') ? 500 : 200, result);
    } catch (e) {
      return _json(req, 500, {'error': _plainError(e)});
    }
  }

  Future<void> _bridge(HttpRequest req) async {
    if (req.method != 'POST') {
      return _json(req, 405, {'error': 'POST required'});
    }
    final body = await _readBody(req);
    final method = (body['method'] ?? '').toString();
    final payload = body['payload'] is Map
        ? Map<String, dynamic>.from(body['payload'] as Map)
        : <String, dynamic>{};
    final circleId = (body['circle_id'] ?? payload['circle_id'] ?? '').toString();
    try {
      final result = await _onAction(method, payload, circleId);
      return _json(req, 200, {'result': result});
    } catch (e) {
      return _json(req, 200, {'error': _plainError(e)});
    }
  }

  /// Injects the bridge prelude into an HTML page, right after the
  /// opening head tag (or prepended when the page has none).
  Uint8List _injectPrelude(Uint8List bytes, String circleId, String path) {
    final html = utf8.decode(bytes, allowMalformed: true);
    final context = jsonEncode({
      'circle_id': circleId,
      'path': path,
      'uri': 'oct://$circleId$path',
    }).replaceAll('&', '&amp;').replaceAll("'", '&#39;');
    final tag = '<script id="octra-circle-public-prelude" '
        "data-octra-context='$context' "
        'data-octra-bridge-token="$token">$_preludeJs</script>';
    final headEnd = html.toLowerCase().indexOf('<head');
    if (headEnd >= 0) {
      final close = html.indexOf('>', headEnd);
      if (close >= 0) {
        return utf8.encode(
            html.substring(0, close + 1) + tag + html.substring(close + 1));
      }
    }
    return utf8.encode(tag + html);
  }

  Future<void> _hostPage(HttpRequest req, String circleId) async {
    // Defense in depth: _handle already rejected invalid ids, and
    // the validated base58 charset is inert in every context below —
    // but each substitution is still escaped for the exact context
    // it lands in (JS string literal vs HTML attribute), and the
    // path is percent-encoded per segment, so no substitution can
    // break out of its string or attribute (W2-2).
    if (!isValidCircleId(circleId)) {
      return _json(req, 400, {'error': 'invalid circle id'});
    }
    final path = encodeServingPath(
        req.uri.queryParameters['path'] ?? '/index.html');
    final html = _hostHtml
        .replaceAll('__TOKEN_JS__', escapeJsString(token))
        .replaceAll('__CIRCLE_ID_JS__', escapeJsString(circleId))
        .replaceAll('__TOKEN_ATTR__', escapeHtmlAttribute(token))
        .replaceAll('__CIRCLE_ID_ATTR__', escapeHtmlAttribute(circleId))
        .replaceAll('__PATH_ATTR__', escapeHtmlAttribute(path));
    req.response.statusCode = 200;
    req.response.headers.contentType = ContentType.html;
    req.response.write(html);
    await req.response.close();
  }

  String _guessContentType(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html') || p.endsWith('.htm')) {
      return 'text/html; charset=utf-8';
    }
    if (p.endsWith('.js') || p.endsWith('.mjs')) return 'text/javascript';
    if (p.endsWith('.css')) return 'text/css';
    if (p.endsWith('.json')) return 'application/json';
    if (p.endsWith('.png')) return 'image/png';
    if (p.endsWith('.jpg') || p.endsWith('.jpeg')) return 'image/jpeg';
    if (p.endsWith('.gif')) return 'image/gif';
    if (p.endsWith('.svg')) return 'image/svg+xml';
    if (p.endsWith('.webp')) return 'image/webp';
    if (p.endsWith('.ico')) return 'image/x-icon';
    if (p.endsWith('.wasm')) return 'application/wasm';
    if (p.endsWith('.pdf')) return 'application/pdf';
    if (p.endsWith('.txt')) return 'text/plain; charset=utf-8';
    if (p.endsWith('.woff2')) return 'font/woff2';
    if (p.endsWith('.woff')) return 'font/woff';
    return 'application/octet-stream';
  }
}

/// The bridge prelude: defines `window.OctraCircle` inside the
/// circle page and speaks the same postMessage protocol as the
/// official client's prelude (request/reply with a session token).
const String _preludeJs = r'''
(() => {
  'use strict'
  const source = document.currentScript
  if (!source || source.id !== 'octra-circle-public-prelude') return
  let context
  try { context = JSON.parse(source.dataset.octraContext || '') } catch (_) { return }
  const bridgeToken = source.dataset.octraBridgeToken || ''
  if (!context || !context.circle_id || typeof context.path !== 'string') return
  const waiters = new Map()
  let nextRequestId = 0
  const bridge = Object.freeze({
    context: Object.freeze({ ...context }),
    request(method, payload) {
      if (typeof method !== 'string' || !method) {
        return Promise.reject(new Error('bridge method invalid'))
      }
      if (waiters.size >= 16) {
        return Promise.reject(new Error('bridge request capacity reached'))
      }
      return new Promise((resolve, reject) => {
        const id = 'req_' + String(++nextRequestId)
        const timeout = setTimeout(() => {
          if (!waiters.delete(id)) return
          reject(new Error('bridge request timed out'))
        }, 95000)
        waiters.set(id, { resolve, reject, timeout })
        parent.postMessage({
          type: 'octra.circle.bridge.request',
          token: <redacted>,
          id: id,
          method: method,
          payload: payload || {}
        }, '*')
      })
    },
    navigate(uri) {
      if (typeof uri !== 'string' || uri.indexOf('oct://') !== 0) return
      parent.postMessage({ type: 'octra.circle.navigate', token: <redacted>, uri: uri }, '*')
    }
  })
  window.OctraCircle = bridge
  window.addEventListener('message', (event) => {
    const data = event.data
    if (event.source !== parent || !data || data.token !== bridgeToken ||
        data.type !== 'octra.circle.bridge.reply' || !data.id || !waiters.has(data.id)) return
    const waiter = waiters.get(data.id)
    waiters.delete(data.id)
    clearTimeout(waiter.timeout)
    if (data.error) waiter.reject(new Error(String(data.error)))
    else waiter.resolve(data.result)
  })
})()
''';

/// The host page: an iframe for the circle plus the bridge
/// dispatcher. Bridge requests are forwarded to the wallet through
/// the webview's JS handler when embedded, or through POST /bridge
/// when the page runs in an external browser. The iframe is
/// sandboxed WITHOUT allow-same-origin (as in the official
/// client): circle script gets an opaque origin, cannot touch this
/// page's DOM or the webview's JS handlers, and can only reach the
/// wallet through the token-checked postMessage protocol below.
const String _hostHtml = r'''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Octra Circle</title>
<style>
  html, body { margin: 0; padding: 0; height: 100%; background: #0b0e13; }
  iframe { display: block; border: 0; width: 100%; height: 100%; }
</style>
</head>
<body>
<iframe id="app" sandbox="allow-scripts allow-forms" referrerpolicy="no-referrer" src="/oct/__CIRCLE_ID_ATTR____PATH_ATTR__?t=__TOKEN_ATTR__"></iframe>
<script>
  var TOKEN = '__TOKEN_JS__'
  var CIRCLE_ID = '__CIRCLE_ID_JS__'
  var frame = document.getElementById('app')
  function notifyHost(name, value) {
    if (window.flutter_inappwebview) {
      window.flutter_inappwebview.callHandler(name, value)
    }
  }
  function dispatch(method, payload) {
    if (window.flutter_inappwebview) {
      return window.flutter_inappwebview.callHandler('octraBridge', method, payload || {})
    }
    return fetch('/bridge?t=' + TOKEN, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ method: method, payload: payload || {}, circle_id: CIRCLE_ID })
    }).then(function (r) { return r.json() }).then(function (j) {
      if (j && j.error) throw new Error(j.error)
      return j ? j.result : null
    })
  }
  function parseOctUri(uri) {
    var rest = uri.substring(6)
    var slash = rest.indexOf('/')
    var cid = slash < 0 ? rest : rest.substring(0, slash)
    var path = slash < 0 ? '/index.html' : rest.substring(slash)
    return { circle_id: cid, path: path }
  }
  window.addEventListener('message', function (event) {
    var data = event.data
    if (!data || data.token !== TOKEN) return
    if (data.type === 'octra.circle.navigate') {
      var target = parseOctUri(data.uri)
      if (target.circle_id === CIRCLE_ID) {
        frame.src = '/oct/' + CIRCLE_ID + target.path + '?t=' + TOKEN
      }
      notifyHost('octraNavigate', data.uri)
      return
    }
    if (data.type !== 'octra.circle.bridge.request') return
    var source = event.source
    dispatch(data.method, data.payload).then(function (result) {
      source.postMessage({
        type: 'octra.circle.bridge.reply',
        token: <redacted>, id: data.id, result: result
      }, '*')
    }).catch(function (e) {
      source.postMessage({
        type: 'octra.circle.bridge.reply',
        token: <redacted>, id: data.id,
        error: String((e && e.message) || e)
      }, '*')
    })
  })
</script>
</body>
</html>
''';
