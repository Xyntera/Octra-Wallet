import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../utils/pvac_ser.dart';
import '../utils/stealth.dart';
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

  /// Stealth view keypair via the Rust/Dart glue layer (PVAC
  /// glue plan item 2) — no longer a C++ op, so it does not
  /// queue behind PVAC proofs. Same result shape as before.
  Future<Map<String, dynamic>> deriveViewKeypair({
    required String privateKeyBase64,
  }) async {
    final seed = _seedBytes(privateKeyBase64);
    final (viewSk, viewPk) = await stealthViewKeypair(seed);
    return {
      'ok': true,
      'operation': 'derive_view_keypair',
      'view_private_key_b64': base64Encode(viewSk),
      'view_public_key_b64': base64Encode(viewPk),
    };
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
    // pvac_ser gate (defense in depth; wallet read sites check
    // too): never queue proofs over a wrong-profile cipher.
    validatePvacCipherForProfile(currentCipher, pvacProfile);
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
  }) async {
    validatePvacCipherForProfile(currentCipher, pvacProfile);
    // Stealth fields (ephemeral key, tag, claim pub, encrypted
    // amount) are computed by the Rust/Dart glue layer; the C++
    // core only does the PVAC delta cipher + proofs. A bad
    // recipient key fails here, before minutes of range proofs.
    final blinding = _randomBytes(32);
    final (ephPub, stealthTag, claimPub, encAmount) =
        await stealthSendFields(
      ephemeralSk: _randomBytes(32),
      recipientEdPub: base64Decode(recipientPublicKeyBase64),
      recipientAddr: recipientAddress,
      amount: amountRaw,
      blinding: blinding,
      nonce: _randomBytes(12),
    );
    return _enqueue({
      'op': 'stealth_prepare_send',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'current_cipher': currentCipher,
      'current_balance_raw': currentBalanceRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': base64Encode(blinding),
      'eph_pub_b64': base64Encode(ephPub),
      'stealth_tag_hex': _hex(stealthTag),
      'claim_pub_hex': _hex(claimPub),
      'enc_amount_b64': base64Encode(encAmount),
      // Two 64-bit range proofs (run in parallel natively); still minutes on phones.
    }, timeout: const Duration(minutes: 10));
  }

  /// Recipient-side stealth scan via the Rust/Dart glue layer.
  /// Same claim shape the C++ op returned; untrusted outputs
  /// that do not match are skipped, never errors.
  Future<Map<String, dynamic>> stealthScanOutputs({
    required String privateKeyBase64,
    required List<dynamic> outputs,
  }) async {
    final (viewSk, viewPk) =
        await stealthViewKeypair(_seedBytes(privateKeyBase64));
    final claims = <Map<String, dynamic>>[];
    for (final output in outputs) {
      if (output is! Map) continue;
      try {
        if ((output['claimed'] as num? ?? 0) != 0) continue;
        final ephPub = base64Decode(output['eph_pub'].toString());
        if (ephPub.length != 32) continue;
        final tag = _unhex(output['stealth_tag']?.toString() ?? '');
        if (tag == null || tag.length != 16) continue;
        final encAmount =
            base64Decode(output['enc_amount']?.toString() ?? '');
        final scanned = await stealthScanOne(
          viewSk: viewSk,
          ephPub: ephPub,
          stealthTag: tag,
          encAmount: encAmount,
        );
        if (scanned == null) continue;
        claims.add({
          'id': output['id'],
          'amount_raw': scanned.$1.toString(),
          'epoch': output['epoch_id'],
          'sender': output['sender_addr']?.toString() ?? '',
          'tx_hash': output['tx_hash']?.toString() ?? '',
          'claim_secret': _hex(scanned.$3),
          'blinding_b64': base64Encode(scanned.$2),
          'claimed': false,
        });
      } catch (_) {
        continue;
      }
    }
    return {
      'ok': true,
      'operation': 'stealth_scan_outputs',
      'claims': claims,
      'view_public_key_b64': base64Encode(viewPk),
    };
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

  String _randomBase64(int length) => base64Encode(_randomBytes(length));

  Uint8List _randomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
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

/// First 32 bytes of the decoded private key (the Ed25519 seed),
/// matching the old C++ op's `private_key_b64` handling.
Uint8List _seedBytes(String privateKeyBase64) {
  final raw = base64Decode(privateKeyBase64);
  if (raw.length < 32) {
    throw ArgumentError('private_key_b64 must contain at least 32 bytes');
  }
  return Uint8List.fromList(raw.sublist(0, 32));
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List? _unhex(String hex) {
  if (hex.length.isOdd) return null;
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final byte = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    if (byte == null) return null;
    out[i] = byte;
  }
  return out;
}
