import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../native/octra_rust_core.dart';

/// Wallet vault crypto: AES-256-GCM, PBKDF2-HMAC-SHA256 (150k)
/// PIN keys, envelope JSON {version, mode, blob, salt?} with
/// blob = base64(nonce || ciphertext || tag).
///
/// Rust core slice 4: derive/encrypt/decrypt run in the Rust core
/// (native/rust/, vault module) when it loads, byte-compatible
/// with existing user vaults — proven against Dart-generated
/// known-answer fixtures in the crate's vault_vectors tests
/// before wiring. The Dart implementations remain the fallback,
/// and two runtime guards make a Rust bug unable to lock a user
/// out: every Rust-produced blob is verified by Dart-decrypting
/// it before it is returned (mismatch → Dart blob instead), and
/// a Rust decrypt failure falls through to the Dart decrypt
/// (whose result/error is then authoritative). PINs containing
/// NUL always take the Dart path (C ABI truncation guard).

const int kVaultKdfIterations = 150000;
final AesGcm _vaultAes = AesGcm.with256bits();
final Pbkdf2 _vaultKdf = Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: kVaultKdfIterations,
  bits: 256,
);

class WalletVaultEnvelope {
  final int version;
  final String mode;
  final String blobB64;
  final String? saltB64;

  const WalletVaultEnvelope({
    required this.version,
    required this.mode,
    required this.blobB64,
    this.saltB64,
  });

  Map<String, dynamic> toJson() => {
        'version': version,
        'mode': mode,
        'blob': blobB64,
        if (saltB64 != null) 'salt': saltB64,
      };

  factory WalletVaultEnvelope.fromJson(Map<String, dynamic> json) {
    return WalletVaultEnvelope(
      version: int.tryParse(json['version']?.toString() ?? '1') ?? 1,
      mode: json['mode']?.toString() ?? 'device',
      blobB64: json['blob']?.toString() ?? '',
      saltB64: json['salt']?.toString(),
    );
  }
}

Uint8List randomBytes(int length) {
  final rng = Random.secure();
  return Uint8List.fromList(List<int>.generate(length, (_) => rng.nextInt(256)));
}

Future<SecretKey> deriveVaultKeyFromPin(String pin, Uint8List salt,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest && !pin.contains('\x00')) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      return SecretKey(native.vaultDeriveKey(pin, salt));
    }
    logRustCoreFallbackOnce('vault key derivation');
  }
  return _vaultKdf.deriveKey(
    secretKey: SecretKey(utf8.encode(pin)),
    nonce: salt,
  );
}

Future<String> encryptTextWithKey(
  String plaintext,
  SecretKey key, {
  Uint8List? nonce,
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest) {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    if (keyBytes.length == 32 && (nonce == null || nonce.length == 12)) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final blob = native.vaultEncrypt(keyBytes, utf8.encode(plaintext),
            nonce: nonce);
        final blobB64 = base64Encode(blob);
        // Never persist a blob Dart cannot open: verify by
        // Dart-decrypting before returning. A mismatch (Rust bug)
        // falls through to the Dart encrypt below.
        try {
          if (await _decryptTextWithKeyDart(blobB64, key) == plaintext) {
            return blobB64;
          }
        } catch (_) {
          // Fall through to Dart encrypt.
        }
      } else {
        logRustCoreFallbackOnce('vault encrypt');
      }
    }
  }
  return _encryptTextWithKeyDart(plaintext, key, nonce: nonce);
}

/// Dart implementation of [encryptTextWithKey] — the fallback
/// when the Rust core cannot load (and the verifier for
/// Rust-produced blobs).
Future<String> _encryptTextWithKeyDart(
  String plaintext,
  SecretKey key, {
  Uint8List? nonce,
}) async {
  final usedNonce = nonce ?? _vaultAes.newNonce();
  final box = await _vaultAes.encrypt(
    utf8.encode(plaintext),
    secretKey: key,
    nonce: usedNonce,
  );
  final packed = <int>[
    ...usedNonce,
    ...box.cipherText,
    ...box.mac.bytes,
  ];
  return base64Encode(packed);
}

Future<String> decryptTextWithKey(
  String blobB64,
  SecretKey key, {
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest) {
    // Identical pre-checks to the Dart implementation, so error
    // behaviour matches before the native call is even made.
    final raw = base64Decode(blobB64);
    if (raw.length < 28 || raw.length - 12 < 16) {
      throw StateError('Invalid vault payload');
    }
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    if (keyBytes.length == 32) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        try {
          final clear = native.vaultDecrypt(keyBytes, raw);
          return utf8.decode(clear);
        } on OctraRustCoreException {
          // Fall through: the Dart decrypt is authoritative. If
          // it succeeds, a Rust bug cannot lock the user out; if
          // it fails, its error is the one callers have always
          // seen.
        }
      } else {
        logRustCoreFallbackOnce('vault decrypt');
      }
    }
  }
  return _decryptTextWithKeyDart(blobB64, key);
}

/// Dart implementation of [decryptTextWithKey] — the fallback
/// when the Rust core cannot load.
Future<String> _decryptTextWithKeyDart(
  String blobB64,
  SecretKey key,
) async {
  final raw = base64Decode(blobB64);
  if (raw.length < 28) {
    throw StateError('Invalid vault payload');
  }
  final nonce = raw.sublist(0, 12);
  final cipherWithTag = raw.sublist(12);
  if (cipherWithTag.length < 16) {
    throw StateError('Invalid vault payload');
  }
  final cipher = cipherWithTag.sublist(0, cipherWithTag.length - 16);
  final tag = cipherWithTag.sublist(cipherWithTag.length - 16);
  final box = SecretBox(cipher, nonce: nonce, mac: Mac(tag));
  final clearBytes = await _vaultAes.decrypt(box, secretKey: key);
  return utf8.decode(clearBytes);
}

String encodeVaultEnvelope(WalletVaultEnvelope envelope) {
  return jsonEncode(envelope.toJson());
}

WalletVaultEnvelope? decodeVaultEnvelope(String raw) {
  if (raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return WalletVaultEnvelope.fromJson(Map<String, dynamic>.from(decoded));
    }
  } catch (_) {
    return null;
  }
  return null;
}
