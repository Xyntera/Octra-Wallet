import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'octra_core_bridge.dart';

class PvacWorker {
  final List<_QueuedPvacTask> _queue = [];
  bool _draining = false;
  final Random _random;

  /// Active PVAC key profile ('legacy' | 'extended'), kept in sync
  /// with the selected network by WalletController. Injected into
  /// every queued payload; the isolate-side runner strips it and
  /// routes the call to the matching native stack.
  String pvacProfile = 'legacy';

  PvacWorker({Random? random}) : _random = random ?? Random.secure();

  Future<Map<String, dynamic>> registerPubkey({
    required String privateKeyBase64,
  }) {
    return _enqueue({
      'op': 'register_pubkey',
      'private_key_b64': privateKeyBase64,
    }, timeout: const Duration(seconds: 90));
  }

  /// Owner-proof material for a canonical key_switch registration
  /// (devnet / extended profile): a seeded encryption of 0 plus its
  /// bound amount proof, computed by the native core. The caller
  /// supplies the random [seedB64] and the key-owner [blindB64]
  /// (sha256 of "octra:pvac:key_owner" || 0x00 || address).
  Future<Map<String, dynamic>> keySwitchMaterial({
    required String privateKeyBase64,
    required String seedB64,
    required String blindB64,
    required bool wide,
  }) {
    return _enqueue({
      'op': 'key_switch_material',
      'private_key_b64': privateKeyBase64,
      'seed_b64': seedB64,
      'blind_b64': blindB64,
      'wide': wide ? 1 : 0,
    }, timeout: const Duration(seconds: 240));
  }

  Future<Map<String, dynamic>> deriveViewKeypair({
    required String privateKeyBase64,
  }) {
    return _enqueue({
      'op': 'derive_view_keypair',
      'private_key_b64': privateKeyBase64,
    }, timeout: const Duration(seconds: 45));
  }

  Future<Map<String, dynamic>> fheDecrypt({
    required String privateKeyBase64,
    required String cipher,
  }) {
    return _enqueue({
      'op': 'fhe_decrypt',
      'private_key_b64': privateKeyBase64,
      'cipher': cipher,
    }, timeout: const Duration(seconds: 45));
  }

  Future<Map<String, dynamic>> encryptBalance({
    required String privateKeyBase64,
    required int amountRaw,
  }) {
    return _enqueue({
      'op': 'encrypt_balance',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': _randomBase64(32),
    }, timeout: const Duration(minutes: 2));
  }

  Future<Map<String, dynamic>> decryptBalance({
    required String privateKeyBase64,
    required int amountRaw,
    required String currentCipher,
    required int currentBalanceRaw,
  }) {
    return _enqueue({
      'op': 'decrypt_balance',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'current_cipher': currentCipher,
      'current_balance_raw': currentBalanceRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': _randomBase64(32),
      // The 64-bit range proof takes minutes on phone-class CPUs.
    }, timeout: const Duration(minutes: 10));
  }

  Future<Map<String, dynamic>> stealthPrepareSend({
    required String privateKeyBase64,
    required String recipientAddress,
    required String recipientPublicKeyBase64,
    required int amountRaw,
    required String currentCipher,
    required int currentBalanceRaw,
  }) {
    return _enqueue({
      'op': 'stealth_prepare_send',
      'private_key_b64': privateKeyBase64,
      'recipient_address': recipientAddress,
      'recipient_public_key_b64': recipientPublicKeyBase64,
      'amount_raw': amountRaw.toString(),
      'current_cipher': currentCipher,
      'current_balance_raw': currentBalanceRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': _randomBase64(32),
      'ephemeral_private_key_b64': _randomBase64(32),
      // Two 64-bit range proofs (run in parallel natively); still minutes on phones.
    }, timeout: const Duration(minutes: 10));
  }

  Future<Map<String, dynamic>> stealthScanOutputs({
    required String privateKeyBase64,
    required List<dynamic> outputs,
  }) {
    return _enqueue({
      'op': 'stealth_scan_outputs',
      'private_key_b64': privateKeyBase64,
      'outputs': outputs,
    }, timeout: const Duration(minutes: 2));
  }

  Future<Map<String, dynamic>> stealthPrepareClaim({
    required String privateKeyBase64,
    required dynamic outputId,
    required int amountRaw,
    required String claimSecret,
    required String blindingBase64,
  }) {
    return _enqueue({
      'op': 'stealth_prepare_claim',
      'private_key_b64': privateKeyBase64,
      'output_id': outputId,
      'amount_raw': amountRaw.toString(),
      'claim_secret': claimSecret,
      'blinding_b64': blindingBase64,
      'seed_b64': _randomBase64(32),
    }, timeout: const Duration(minutes: 2));
  }

  Future<Map<String, dynamic>> _enqueue(
    Map<String, dynamic> payload, {
    required Duration timeout,
  }) {
    final completer = Completer<Map<String, dynamic>>();
    final routed = Map<String, dynamic>.from(payload)
      ..['pvac_profile'] = pvacProfile;
    _queue.add(_QueuedPvacTask(payload: routed, timeout: timeout, completer: completer));
    _drainQueue();
    return completer.future;
  }

  void _drainQueue() {
    if (_draining || _queue.isEmpty) return;
    _draining = true;
    _processNext();
  }

  void _processNext() {
    if (_queue.isEmpty) {
      _draining = false;
      return;
    }

    final task = _queue.removeAt(0);
    var finished = false;
    Timer? timer;
    Isolate? isolate;
    final responsePort = ReceivePort();
    StreamSubscription? subscription;

    void completeQueue() {
      subscription?.cancel();
      responsePort.close();
      if (_queue.isNotEmpty) {
        _processNext();
      } else {
        _draining = false;
      }
    }

    void finishWithError(Object error, [StackTrace? stackTrace]) {
      if (finished) return;
      finished = true;
      timer?.cancel();
      if (!task.completer.isCompleted) {
        if (stackTrace != null) {
          task.completer.completeError(error, stackTrace);
        } else {
          task.completer.completeError(error);
        }
      }
      isolate?.kill(priority: Isolate.immediate);
      completeQueue();
    }

    timer = Timer(task.timeout, () {
      finishWithError(
        TimeoutException(
          'PVAC ${task.operation} timed out after ${task.timeout.inSeconds} seconds',
        ),
      );
    });

    subscription = responsePort.listen((message) {
      if (finished) return;
      finished = true;
      timer?.cancel();
      isolate?.kill(priority: Isolate.immediate);
      if (message is Map && message['ok'] == true) {
        if (!task.completer.isCompleted) {
          task.completer.complete(Map<String, dynamic>.from(message));
        }
      } else {
        final error = message is Map
            ? (message['error'] ?? 'PVAC operation failed').toString()
            : 'PVAC operation failed';
        final stack = message is Map && message['stack'] != null
            ? StackTrace.fromString(message['stack'].toString())
            : null;
        if (!task.completer.isCompleted) {
          if (stack != null) {
            task.completer.completeError(StateError(error), stack);
          } else {
            task.completer.completeError(StateError(error));
          }
        }
      }
      completeQueue();
    });

    Isolate.spawn<Map<String, dynamic>>(
      _executePvacIsolate,
      {
        'payload': task.payload,
        'sendPort': responsePort.sendPort,
      },
    ).then((spawned) {
      if (finished) {
        spawned.kill(priority: Isolate.immediate);
        return;
      }
      isolate = spawned;
    }).catchError((error, stackTrace) {
      finishWithError(error, stackTrace);
    });
  }

  String _randomBase64(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return base64Encode(bytes);
  }
}

class _QueuedPvacTask {
  final Map<String, dynamic> payload;
  final Duration timeout;
  final Completer<Map<String, dynamic>> completer;

  _QueuedPvacTask({
    required this.payload,
    required this.timeout,
    required this.completer,
  });

  String get operation => payload['op']?.toString() ?? 'pvac_operation';
}

Future<Map<String, dynamic>> _executePvac(Map<String, dynamic> payload) async {
  final core = createOctraCoreBridge();
  if (!core.isAvailable) {
    throw StateError(
        core.unavailableReason ?? 'Octra native core is not available');
  }

  final routed = Map<String, dynamic>.from(payload);
  final profile = routed.remove('pvac_profile')?.toString() ?? 'legacy';
  final result = await core.executePrivacyOperation(routed, profile: profile);
  if (result['ok'] != true) {
    throw StateError((result['error'] ?? 'PVAC operation failed').toString());
  }
  return result;
}

void _executePvacIsolate(Map<String, dynamic> message) async {
  try {
    final payload = Map<String, dynamic>.from(message['payload'] as Map);
    final sendPort = message['sendPort'] as SendPort;
    final result = await _executePvac(payload);
    sendPort.send(result);
  } catch (error, stackTrace) {
    final sendPort = message['sendPort'] as SendPort;
    sendPort.send({
      'ok': false,
      'error': error.toString(),
      'stack': stackTrace.toString(),
    });
  }
}
