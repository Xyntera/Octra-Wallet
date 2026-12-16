import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../utils/stealth.dart';
import 'octra_core_bridge.dart';

class PvacOperations {
  final OctraCoreBridge core;
  final Random _random;

  /// Active PVAC key profile ('legacy' | 'extended'); see PvacWorker.
  String pvacProfile = 'legacy';

  PvacOperations(this.core, {Random? random}) : _random = random ?? Random.secure();

  Future<Map<String, dynamic>> registerPubkey({
    required String privateKeyBase64,
  }) {
    return _execute({
      'op': 'register_pubkey',
      'private_key_b64': privateKeyBase64,
    });
  }

  Future<Map<String, dynamic>> fheEncrypt({
    required String privateKeyBase64,
    required int amountRaw,
  }) {
    return _execute({
      'op': 'fhe_encrypt',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'seed_b64': _randomBase64(32),
    });
  }

  Future<Map<String, dynamic>> fheDecrypt({
    required String privateKeyBase64,
    required String cipher,
  }) {
    return _execute({
      'op': 'fhe_decrypt',
      'private_key_b64': privateKeyBase64,
      'cipher': cipher,
    });
  }

  Future<Map<String, dynamic>> encryptBalance({
    required String privateKeyBase64,
    required int amountRaw,
  }) {
    return _execute({
      'op': 'encrypt_balance',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': _randomBase64(32),
    });
  }

  Future<Map<String, dynamic>> decryptBalance({
    required String privateKeyBase64,
    required int amountRaw,
    required String currentCipher,
    required int currentBalanceRaw,
  }) {
    return _execute({
      'op': 'decrypt_balance',
      'private_key_b64': privateKeyBase64,
      'amount_raw': amountRaw.toString(),
      'current_cipher': currentCipher,
      'current_balance_raw': currentBalanceRaw.toString(),
      'seed_b64': _randomBase64(32),
      'blinding_b64': _randomBase64(32),
    });
  }

  /// Via the Rust/Dart stealth glue (PVAC glue plan item 2);
  /// same result shape the C++ op returned.
  Future<Map<String, dynamic>> deriveViewKeypair({
    required String privateKeyBase64,
  }) async {
    final (viewSk, viewPk) =
        await stealthViewKeypair(_seedBytes(privateKeyBase64));
    return {
      'ok': true,
      'operation': 'derive_view_keypair',
      'view_private_key_b64': base64Encode(viewSk),
      'view_public_key_b64': base64Encode(viewPk),
    };
  }

  Future<Map<String, dynamic>> stealthPrepareSend({
    required String privateKeyBase64,
    required String recipientAddress,
    required String recipientPublicKeyBase64,
    required int amountRaw,
    required String currentCipher,
    required int currentBalanceRaw,
  }) async {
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
    return _execute({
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
    });
  }

  /// Via the Rust/Dart stealth glue; same claim shape the C++
  /// op returned, untrusted non-matching outputs skipped.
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
        final scanned = await stealthScanOne(
          viewSk: viewSk,
          ephPub: ephPub,
          stealthTag: tag,
          encAmount: base64Decode(output['enc_amount']?.toString() ?? ''),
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
    return _execute({
      'op': 'stealth_prepare_claim',
      'private_key_b64': privateKeyBase64,
      'output_id': outputId,
      'amount_raw': amountRaw.toString(),
      'claim_secret': claimSecret,
      'blinding_b64': blindingBase64,
      'seed_b64': _randomBase64(32),
    });
  }

  Future<Map<String, dynamic>> _execute(Map<String, dynamic> payload) async {
    if (!core.isAvailable) {
      throw StateError('Octra native core is not available');
    }

    final result =
        await core.executePrivacyOperation(payload, profile: pvacProfile);
    if (result['ok'] != true) {
      throw StateError((result['error'] ?? 'PVAC operation failed').toString());
    }
    return result;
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
