import 'dart:convert';
import 'package:http/http.dart' as http;

const String kBaseUrl = 'https://octra.network';
const int kTimeoutSeconds = 10;
const int kMicro = 1000000;

/// Upstream webcli constants (octra-labs/webcli @ a9a6ce6, static/swap.js and
/// static/bridge.js). The swap pool is a devnet deployment; the bridge vault
/// locks OCT on Octra mainnet for wOCT on Ethereum mainnet.
const String kSwapAddress = 'octBjnQBicZs6iMwcRxrdzLYAzyVTi91KEiA8RGkVjco2w6';
const String kSwapTokenAddress =
    'oct6J37Wx7Rb1putvfwFrFbGUStE8hGzsb33fhLgUdpTx6d';
const String kSwapTokenSymbol = 'tUSD';
const String kSwapFeeOu = '100000';
const String kSwapGrantFeeOu = '1000';
const String kBridgeVaultAddress =
    'oct5MrNfjiXFNRDLwsodn8Zm9hDKNGAYt3eQDCQ52bSpCHq';
const String kBridgeSignerUrl = 'https://relayer-002838819188.octra.network';
const String kBridgeWoctAddress = '0x4647e1fE715c9e23959022C2416C71867F5a6E80';
const String kBridgeEthContract = '0xE7eD69b852fd2a1406080B26A37e8E04e7dA4caE';
const String kBridgeFeeOu = '1000';

/// Public Ethereum mainnet JSON-RPC (the endpoint upstream's
/// bridge page uses) — for reading wOCT burn receipts.
const String kEthRpcUrl = 'https://ethereum-rpc.publicnode.com';

class RpcClient {
  final String baseUrl;
  final http.Client _client;
  int _rpcId = 0;

  RpcClient({this.baseUrl = kBaseUrl}) : _client = http.Client();

  void close() {
    _client.close();
  }

  /// The full JSON-RPC endpoint for the configured URL, following the
  /// upstream webcli model where the configured value IS the endpoint:
  /// a URL that already carries a path (…/rpc) is used verbatim, and so
  /// is a bare node address with an explicit port (http://IP:8080 — a
  /// node serves JSON-RPC at its root, which is how a transaction can
  /// be broadcast through any node instead of a gateway). Only a bare
  /// gateway origin (https://octra.network) gets /rpc appended.
  String get endpointUrl {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final uri = Uri.tryParse(base);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '$base/rpc';
    final hasPath = uri.path.isNotEmpty && uri.path != '/';
    if (hasPath || uri.hasPort) return base;
    return '$base/rpc';
  }

  /// The devnet scanner endpoint for history/token reads, mirroring
  /// upstream webcli's history_url policy: on devnet.octrascan.io the
  /// allowlisted scanner reads (octra_transactionsByAddress,
  /// octra_tokensByAddress) are served from /scanner/rpc, which stays
  /// up independently of the general /rpc gateway.
  String? get scannerUrl {
    final uri = Uri.tryParse(endpointUrl);
    if (uri != null && uri.host == 'devnet.octrascan.io') {
      return 'https://devnet.octrascan.io/scanner/rpc';
    }
    return null;
  }

  /// Basic Request
  Future<RpcResponse> req(String method, String path, {dynamic data}) async {
    final url = Uri.parse('$baseUrl$path');
    try {
      http.Response response;
      final headers = {'Content-Type': 'application/json'};
      final body = data != null ? jsonEncode(data) : null;

      if (method.toUpperCase() == 'POST') {
        response = await _client
            .post(url, headers: headers, body: body)
            .timeout(Duration(seconds: kTimeoutSeconds));
      } else {
        response = await _client
            .get(url, headers: headers)
            .timeout(Duration(seconds: kTimeoutSeconds));
      }

      dynamic jsonBody;
      try {
        if (response.body.trim().isNotEmpty) {
          jsonBody = jsonDecode(response.body);
        }
      } catch (_) {
        jsonBody = null;
      }

      return RpcResponse(response.statusCode, response.body, jsonBody);
    } catch (e) {
      return RpcResponse(0, e.toString(), null);
    }
  }

  /// Private Request (Authentication via Header)
  Future<RpcResponse> reqPrivate(String path, String privateKey,
      {String method = 'GET', dynamic data}) async {
    final url = Uri.parse('$baseUrl$path');
    try {
      final headers = {
        'Content-Type': 'application/json',
        'X-Private-Key': privateKey,
      };

      http.Response response;
      final body = data != null ? jsonEncode(data) : null;

      if (method.toUpperCase() == 'POST') {
        response = await _client
            .post(url, headers: headers, body: body)
            .timeout(Duration(seconds: kTimeoutSeconds));
      } else {
        response = await _client
            .get(url, headers: headers)
            .timeout(Duration(seconds: kTimeoutSeconds));
      }

      dynamic jsonBody;
      try {
        if (response.body.trim().isNotEmpty) {
          jsonBody = jsonDecode(response.body);
        }
      } catch (_) {
        jsonBody = {};
      }

      return RpcResponse(response.statusCode, response.body, jsonBody);
    } catch (e) {
      return RpcResponse(0, e.toString(), null);
    }
  }

  // --- Specific Methods ---

  Future<RpcResponse> rpcCall(
    String method,
    List<dynamic> params, {
    int timeoutSeconds = 30,
    bool scanner = false,
  }) async {
    if (scanner) {
      final scan = scannerUrl;
      if (scan != null) {
        final res = await _rpcCallAt(scan, method, params,
            timeoutSeconds: timeoutSeconds);
        // The scanner allowlist can change; if it refuses the method,
        // fall back to the general endpoint rather than failing the read.
        if (!_isScannerRefusal(res)) return res;
      }
    }
    return _rpcCallAt(endpointUrl, method, params,
        timeoutSeconds: timeoutSeconds);
  }

  bool _isScannerRefusal(RpcResponse res) {
    final body = res.json;
    if (body is Map && body['error'] is Map) {
      final message = (body['error'] as Map)['message']?.toString() ?? '';
      return message.contains('not allowed');
    }
    return false;
  }

  Future<RpcResponse> _rpcCallAt(
    String url,
    String method,
    List<dynamic> params, {
    int timeoutSeconds = 30,
  }) async {
    // Retry transient failures with backoff, mirroring upstream webcli's
    // rpc_retry behaviour (Nov 2026: "retry busy RPC" / "retry temporary
    // failures when reading network identity"). Retries only cover transport
    // failures, 429 and 5xx — a JSON-RPC error result is returned as-is.
    const delays = [Duration(milliseconds: 400), Duration(milliseconds: 1200)];
    // Never auto-retry a submission: a 5xx may still have reached the node,
    // and resubmitting could duplicate the transaction.
    final maxAttempts = method == 'octra_submit' ? 1 : delays.length + 1;
    var last = RpcResponse(0, 'no attempt made', null);
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) await Future.delayed(delays[attempt - 1]);
      last = await _rpcCallOnce(url, method, params,
          timeoutSeconds: timeoutSeconds);
      final retryable = last.statusCode == 0 ||
          last.statusCode == 429 ||
          last.statusCode >= 500;
      final hasRpcError =
          last.json is Map && (last.json as Map).containsKey('error');
      if (!retryable || hasRpcError) return last;
    }
    return last;
  }

  Future<RpcResponse> _rpcCallOnce(
    String url,
    String method,
    List<dynamic> params, {
    int timeoutSeconds = 30,
  }) async {
    final uri = Uri.parse(url);
    try {
      final response = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'jsonrpc': '2.0',
              'method': method,
              'params': params,
              'id': ++_rpcId,
            }),
          )
          .timeout(Duration(seconds: timeoutSeconds));

      dynamic jsonBody;
      try {
        jsonBody =
            response.body.trim().isEmpty ? null : jsonDecode(response.body);
      } catch (_) {
        jsonBody = null;
      }

      if (jsonBody is Map && jsonBody.containsKey('error')) {
        return RpcResponse(response.statusCode, response.body, jsonBody);
      }
      return RpcResponse(response.statusCode, response.body, jsonBody);
    } catch (e) {
      return RpcResponse(0, e.toString(), null);
    }
  }

  dynamic rpcResult(RpcResponse response) {
    final body = response.json;
    if (body is Map && body.containsKey('result')) return body['result'];
    return null;
  }

  /// The user-facing error for a response, or null when the response
  /// carries a usable JSON-RPC payload. Node-authored JSON-RPC errors
  /// surface their message; transport and HTTP failures are mapped to
  /// plain language here so raw node output (banner text, nginx error
  /// pages, exception strings) never reaches the UI.
  String? rpcError(RpcResponse response) {
    final body = response.json;
    if (body is Map && body['error'] != null) {
      final error = body['error'];
      if (error is Map && error['message'] != null) {
        return error['message'].toString();
      }
      return error.toString();
    }
    if (response.statusCode == 0) {
      return 'Could not reach the node. Check your connection and try again.';
    }
    if (response.statusCode == 429) {
      return 'The node is busy (rate limited). Wait a moment and try again.';
    }
    if (response.statusCode >= 400) {
      return 'The node is unavailable right now. Try again later.';
    }
    if (body == null && response.text.trim().isNotEmpty) {
      // HTTP 200 with a non-JSON body (e.g. a node banner page): the
      // endpoint did not answer as a JSON-RPC service.
      return 'The node returned an unreadable response. It may be syncing '
          'or busy — try again later.';
    }
    return null;
  }

  Future<Map<String, dynamic>?> getRecommendedFee(String operationType) async {
    final rpcRes = await rpcCall(
      'octra_recommendedFee',
      [operationType],
      timeoutSeconds: 10,
    );
    final body = rpcResult(rpcRes);
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);
    return null;
  }

  Future<Map<String, dynamic>> getBalanceAndNonce(String address) async {
    final rpcRes = await rpcCall('octra_balance', [address]);
    final rpcBody = rpcResult(rpcRes);
    if (rpcBody is Map) {
      return {
        "balance": double.tryParse(rpcBody['balance'].toString()) ?? 0.0,
        "nonce": int.tryParse(rpcBody['nonce'].toString()) ?? 0,
      };
    }

    // Mirrors cli.py st() logic
    // 1. Try /balance/{addr}
    final res = await req('GET', '/balance/$address');

    double balance = 0.0;
    int nonce = 0;

    if (res.statusCode == 200) {
      if (res.json != null) {
        balance = double.tryParse(res.json['balance'].toString()) ?? 0.0;
        nonce = int.tryParse(res.json['nonce'].toString()) ?? 0;
      } else if (res.text.isNotEmpty) {
        // Handle "100.000000 5" format
        final parts = res.text.trim().split(RegExp(r'\s+'));
        if (parts.length >= 2) {
          balance = double.tryParse(parts[0]) ?? 0.0;
          nonce = int.tryParse(parts[1]) ?? 0;
        }
      }
    } else if (res.statusCode == 404) {
      // New account
      balance = 0.0;
      nonce = 0;
    }

    return {"balance": balance, "nonce": nonce};
  }

  Future<Map<String, dynamic>?> getAddressInfo(String address) async {
    final parts = address.split('?limit=');
    final addr = parts.first;
    final limit = parts.length > 1 ? int.tryParse(parts[1]) ?? 20 : 20;
    final rpcRes = await rpcCall('octra_account', [addr, limit]);
    final rpcBody = rpcResult(rpcRes);
    if (rpcBody is Map<String, dynamic>) {
      return rpcBody;
    }
    if (rpcBody is Map) {
      return Map<String, dynamic>.from(rpcBody);
    }

    final res = await req('GET', '/address/$address');
    if (res.statusCode == 200 && res.json != null) {
      return res.json;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getTransactionsByAddress(
    String address, {
    int limit = 20,
    int offset = 0,
  }) async {
    final rpcRes = await rpcCall(
      'octra_transactionsByAddress',
      [address, limit, offset],
      timeoutSeconds: 20,
      scanner: true,
    );
    final rpcBody = rpcResult(rpcRes);
    if (rpcBody is Map<String, dynamic>) return rpcBody;
    if (rpcBody is Map) return Map<String, dynamic>.from(rpcBody);
    return null;
  }

  Future<String?> getPublicKey(String address) async {
    final rpcRes = await rpcCall('octra_publicKey', [address]);
    final rpcBody = rpcResult(rpcRes);
    if (rpcBody is Map && rpcBody['public_key'] != null) {
      return rpcBody['public_key'].toString();
    }
    if (rpcBody is String) return rpcBody;

    final res = await req('GET', '/public_key/$address');
    if (res.statusCode == 200 && res.json != null) {
      return res.json['public_key'];
    }
    return null;
  }

  Future<Map<String, dynamic>?> getEncryptedBalance(
      String address, String privateKey) async {
    final res =
        await reqPrivate('/view_encrypted_balance/$address', privateKey);
    if (res.statusCode == 200) {
      return res.json;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getEncryptedBalanceRpc(
    String address,
    String signatureBase64,
    String publicKeyBase64,
  ) async {
    final res = await rpcCall(
      'octra_encryptedBalance',
      [address, signatureBase64, publicKeyBase64],
      timeoutSeconds: 30,
    );
    final body = rpcResult(res);
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);
    return null;
  }

  Future<Map<String, dynamic>?> getEncryptedCipherRpc(String address) async {
    final res =
        await rpcCall('octra_encryptedCipher', [address], timeoutSeconds: 30);
    final body = rpcResult(res);
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);
    return null;
  }

  Future<Map<String, dynamic>?> getPvacPubkeyRpc(String address) async {
    final res =
        await rpcCall('octra_pvacPubkey', [address], timeoutSeconds: 30);
    final body = rpcResult(res);
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);
    return null;
  }

  Future<List<dynamic>> getStealthOutputsRpc({int fromEpoch = 0}) async {
    final res =
        await rpcCall('octra_stealthOutputs', [fromEpoch], timeoutSeconds: 30);
    final body = rpcResult(res);
    if (body is Map && body['outputs'] is List) return body['outputs'] as List;
    if (body is List) return body;
    return const [];
  }

  /// One page of stealth outputs from the node's paging endpoint
  /// (`octra_stealthOutputsPage`): outputs come newest-first and
  /// [beforeId] walks the cursor down. Returns the page map, or an
  /// error string when the node answers with an RPC error — older
  /// nodes reply "method not found", which the caller treats as the
  /// signal to fall back to the legacy single-call fetch above.
  Future<({Map<String, dynamic>? page, String? error})>
      getStealthOutputsPageRpc({
    int fromEpoch = 0,
    int? beforeId,
    int limit = 100,
  }) async {
    final res = await rpcCall(
      'octra_stealthOutputsPage',
      [fromEpoch, beforeId, limit],
      timeoutSeconds: 20,
    );
    final body = rpcResult(res);
    if (body is Map<String, dynamic>) return (page: body, error: null);
    if (body is Map) {
      return (page: Map<String, dynamic>.from(body), error: null);
    }
    return (page: null, error: rpcError(res) ?? 'Stealth page request failed');
  }

  Future<RpcResponse> registerPvacPubkeyRpc(
    String address,
    String pvacPubkeyBase64,
    String signatureBase64,
    String walletPublicKeyBase64,
    String aesKatHex,
  ) {
    return rpcCall(
      'octra_registerPvacPubkey',
      [
        address,
        pvacPubkeyBase64,
        signatureBase64,
        walletPublicKeyBase64,
        aesKatHex,
      ],
      timeoutSeconds: 30,
    );
  }

  Future<List<dynamic>> listContractsRpc() async {
    final res = await rpcCall('octra_listContracts', [], timeoutSeconds: 15);
    final body = rpcResult(res);
    if (body is Map && body['contracts'] is List) {
      return body['contracts'] as List;
    }
    if (body is List) return body;
    return const [];
  }

  Future<List<dynamic>> tokensByAddressRpc(String walletAddress) async {
    final res = await rpcCall('octra_tokensByAddress', [walletAddress],
        timeoutSeconds: 15, scanner: true);
    final body = rpcResult(res);
    if (body is Map && body['tokens'] is List) return body['tokens'] as List;
    if (body is List) return body;
    return const [];
  }

  Future<dynamic> contractStorageRpc(String address, String key) async {
    final res = await rpcCall('octra_contractStorage', [address, key],
        timeoutSeconds: 15);
    final body = rpcResult(res);
    if (body is Map && body.containsKey('value')) return body['value'];
    return null;
  }

  Future<dynamic> programStorageRpc(String address, String key) async {
    final res = await rpcCall('octra_programStorage', [address, key],
        timeoutSeconds: 15);
    final body = rpcResult(res);
    if (body is Map && body.containsKey('value')) return body['value'];
    return body;
  }

  Future<dynamic> contractCallViewRpc(
    String address,
    String method,
    List<dynamic> params,
    String caller,
  ) async {
    final res = await rpcCall(
      'contract_call',
      [address, method, params, caller],
      timeoutSeconds: 15,
    );
    final body = rpcResult(res);
    if (body is Map && body.containsKey('result')) return body['result'];
    return body;
  }

  Future<RpcResponse> encryptBalance(String address, double amount,
      String privateKey, String encryptedData) async {
    final data = {
      "address": address,
      "amount": (amount * kMicro).toInt().toString(),
      "private_key": privateKey,
      "encrypted_data": encryptedData,
    };
    return await req('POST', '/encrypt_balance', data: data);
  }

  Future<RpcResponse> decryptBalance(String address, double amount,
      String privateKey, String encryptedData) async {
    final data = {
      "address": address,
      "amount": (amount * kMicro).toInt().toString(),
      "private_key": privateKey,
      "encrypted_data": encryptedData,
    };
    return await req('POST', '/decrypt_balance', data: data);
  }

  Future<RpcResponse> createPrivateTransfer(String fromAddr, String toAddr,
      double amount, String fromPrivKey, String toPubKey) async {
    final data = {
      "from": fromAddr,
      "to": toAddr,
      "amount": (amount * kMicro).toInt().toString(),
      "from_private_key": fromPrivKey,
      "to_public_key": toPubKey
    };
    return await req('POST', '/private_transfer', data: data);
  }

  Future<List<dynamic>> getPendingPrivateTransfers(
      String address, String privateKey) async {
    final res = await reqPrivate(
        '/pending_private_transfers?address=$address', privateKey);
    if (res.statusCode == 200 && res.json != null) {
      return res.json['pending_transfers'] ?? [];
    }
    return [];
  }

  Future<RpcResponse> claimPrivateTransfer(
      String address, String privateKey, String transferId) async {
    final data = {
      "recipient_address": address,
      "private_key": privateKey,
      "transfer_id": transferId
    };
    return await req('POST', '/claim_private_transfer', data: data);
  }

  Future<RpcResponse> sendTransaction(Map<String, dynamic> tx) async {
    final rpcRes = await rpcCall('octra_submit', [tx], timeoutSeconds: 30);
    if (rpcRes.statusCode == 200 && rpcError(rpcRes) == null) {
      return rpcRes;
    }
    return await req('POST', '/send-tx', data: tx);
  }

  Future<Map<String, dynamic>> getStaging() async {
    final rpcRes = await rpcCall('staging_view', [], timeoutSeconds: 5);
    final body = rpcResult(rpcRes);
    if (body is Map<String, dynamic>) return body;
    if (body is Map) return Map<String, dynamic>.from(body);

    final res = await req('GET', '/staging?t=5'); // timeout 5s matches cli
    return res.json ?? {};
  }

  /// JSON-RPC call to the bridge signer/relayer (upstream webcli proxies the
  /// same service at /api/bridge/signer). Allowed methods upstream:
  /// bridgeStatus, bridgeHeader, bridgeMessagesByEpoch,
  /// bridgeProofByLeafIndex, bridgeClaimCalldata.
  Future<dynamic> bridgeSignerCall(String method, List<dynamic> params) async {
    try {
      final response = await _client
          .post(
            Uri.parse(kBridgeSignerUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'jsonrpc': '2.0',
              'method': method,
              'params': params,
              'id': ++_rpcId,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.body.trim().isEmpty) return null;
      final body = jsonDecode(response.body);
      if (body is Map && body.containsKey('result')) return body['result'];
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<RpcResponse> getTx(String hash) async {
    final rpcRes =
        await rpcCall('octra_transaction', [hash], timeoutSeconds: 30);
    if (rpcRes.statusCode == 200 && rpcError(rpcRes) == null) {
      return rpcRes;
    }
    return await req('GET', '/tx/$hash');
  }
}

class RpcResponse {
  final int statusCode;
  final String text;
  final dynamic json;

  RpcResponse(this.statusCode, this.text, this.json);
}
