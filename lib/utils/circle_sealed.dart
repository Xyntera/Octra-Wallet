import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import '../native/octra_rust_core.dart';

/// Sealed-circle resource crypto, byte-compatible with the official
/// web client's circle implementation (octra-labs/webcli,
/// static/circles.js). A circle whose resource_mode is `sealed_read`
/// stores its assets as AES-256-GCM ciphertext in an "OCRS1"
/// envelope; the key is PBKDF2-HMAC-SHA256(passphrase, 120k rounds)
/// with a per-circle, per-key-id salt. The passphrase is only ever a
/// local KDF input — it never leaves the device.
///
/// Rust core slice 3: resource-key derivation, seal and unseal run
/// in the Rust core (native/rust/, sealed module) when it loads —
/// PBKDF2 at 120k rounds is ~29 ms native vs ~800 ms pure Dart.
/// The Dart implementations below remain the fallback with
/// identical semantics and error messages. Inputs containing NUL
/// (which would truncate at the C ABI) always take the Dart path.
/// The read-key cache stays Dart-side; the Rust path re-derives
/// per call. deriveSealedReadKeyBytes/sealedDigestSalt/
/// normalizeCircleResourcePath stay Dart (no external call sites
/// need them native).

const int kSealedPbkdf2Iterations = 120000;

final Pbkdf2 _sealedKdf = Pbkdf2(
  macAlgorithm: Hmac.sha256(),
  iterations: kSealedPbkdf2Iterations,
  bits: 256,
);

final _readKeyCache = <String, Uint8List>{};

/// webcli's normalizeAssetPath: blank means the index document, and
/// every path is absolute.
String normalizeCircleResourcePath(String raw) {
  final path = raw.trim();
  if (path.isEmpty) return '/index.html';
  return path.startsWith('/') ? path : '/$path';
}

Uint8List _u32be(int value) {
  final data = ByteData(4);
  data.setUint32(0, value);
  return data.buffer.asUint8List();
}

String _hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The node-side lookup key for a resource path:
/// hex(SHA-256(utf8(tag) || 0x00 || u32be(len) || circleId ||
/// u32be(len) || path)) with tag "octra:circle_resource_key:v1".
/// The node learns only this hash, never the path itself.
String circleResourceKey(String circleId, String path,
    {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest &&
      !circleId.contains('\x00') &&
      !path.contains('\x00')) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      // Pre-normalize in Dart so path-trimming semantics are
      // Dart's on both paths; Rust re-normalization is then a
      // no-op.
      final key =
          native.sealedResourceKey(circleId, normalizeCircleResourcePath(path));
      if (key != null) return key;
    } else {
      logRustCoreFallbackOnce('sealed resource key');
    }
  }
  return _circleResourceKeyDart(circleId, path);
}

/// Dart implementation of [circleResourceKey] — the fallback when
/// the Rust core cannot load.
String _circleResourceKeyDart(String circleId, String path) {
  final builder = BytesBuilder()
    ..add(utf8.encode('octra:circle_resource_key:v1'))
    ..add([0]);
  for (final part in [
    utf8.encode(circleId),
    utf8.encode(normalizeCircleResourcePath(path)),
  ]) {
    builder
      ..add(_u32be(part.length))
      ..add(part);
  }
  return crypto.sha256.convert(builder.toBytes()).toString();
}

Future<Uint8List> _deriveKeyBytes(
    String passphrase, List<int> saltBytes) async {
  final key = await _sealedKdf.deriveKey(
    secretKey: SecretKey(utf8.encode(passphrase)),
    nonce: saltBytes,
  );
  return Uint8List.fromList(await key.extractBytes());
}

/// The AES-256-GCM read key for (circleId, keyId, passphrase),
/// cached per combination as in webcli — PBKDF2 at 120k rounds is
/// deliberately expensive and a page may open several assets.
Future<Uint8List> deriveSealedReadKeyBytes(
    String circleId, String keyId, String passphrase) async {
  final cacheKey = '$circleId|$keyId|$passphrase';
  final cached = _readKeyCache[cacheKey];
  if (cached != null) return cached;
  final bytes = await _deriveKeyBytes(
    passphrase,
    utf8.encode('octra:circle:sealed_read:v1:$circleId:$keyId'),
  );
  _readKeyCache[cacheKey] = bytes;
  return bytes;
}

/// JSON string escaping as V8's JSON.stringify does it — including
/// the \u007f escape for DEL, which Dart's jsonEncode does not emit.
/// The digest salt is a JSON string, so this byte shape matters.
String _v8JsonString(String value) {
  final out = StringBuffer('"');
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x22:
        out.write(r'\"');
      case 0x5C:
        out.write(r'\\');
      case 0x08:
        out.write(r'\b');
      case 0x09:
        out.write(r'\t');
      case 0x0A:
        out.write(r'\n');
      case 0x0C:
        out.write(r'\f');
      case 0x0D:
        out.write(r'\r');
      default:
        if (unit < 0x20 || unit == 0x7F) {
          out.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(unit);
        }
    }
  }
  out.write('"');
  return out.toString();
}

/// The keyed-digest salt: JSON of ["octra:circle:sealed_digest",
/// circleId, keyId]. [escapeDel] selects the V8 byte shape (DEL
/// escaped); the unescaped shape is also accepted on verify because
/// some clients produced it.
String sealedDigestSalt(String circleId, String keyId,
    {bool escapeDel = true}) {
  if (escapeDel) {
    return '["octra:circle:sealed_digest",'
        '${_v8JsonString(circleId)},${_v8JsonString(keyId)}]';
  }
  return jsonEncode(['octra:circle:sealed_digest', circleId, keyId]);
}

Future<String> _keyedDigestHex(
    String salt, String passphrase, Uint8List plaintext) async {
  final keyBytes = await _deriveKeyBytes(passphrase, utf8.encode(salt));
  final mac = await Hmac.sha256().calculateMac(
    plaintext,
    secretKey: SecretKey(keyBytes),
  );
  return _hexOf(mac.bytes);
}

/// Decrypts one sealed asset (the node's ciphertext response map:
/// ciphertext_b64, key_id, plaintext_hash) with [passphrase] and
/// returns the plaintext bytes. Throws [FormatException] with a
/// plain-language message on any failure — a wrong passphrase fails
/// the GCM tag check, and the stored plaintext digest (plain SHA-256
/// or the keyed HMAC, both accepted as in webcli) is verified after
/// decryption.
Future<Uint8List> decryptSealedAsset({
  required String circleId,
  required Map<String, dynamic> asset,
  required String passphrase,
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest &&
      !circleId.contains('\x00') &&
      !passphrase.contains('\x00')) {
    final keyId = asset['key_id']?.toString();
    final expectedHash = asset['plaintext_hash']?.toString();
    final ciphertextB64 = asset['ciphertext_b64']?.toString();
    if (keyId == null ||
        keyId.isEmpty ||
        ciphertextB64 == null ||
        expectedHash == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
      throw const FormatException('Sealed asset metadata is incomplete.');
    }
    if (!keyId.contains('\x00')) {
      // Decode in Dart first: identical FormatException on bad
      // base64 as the fallback, and a canonical re-encode for the
      // Rust decoder (which rejects shapes Dart tolerates).
      final envelope = base64Decode(ciphertextB64);
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        try {
          return native.sealedUnseal(
            circleId: circleId,
            keyId: keyId,
            passphrase: passphrase,
            ciphertextB64: base64Encode(envelope),
            expectedHash: expectedHash,
          );
        } on OctraRustCoreException catch (e) {
          // Same plain-language messages as the Dart implementation.
          throw FormatException(e.message);
        }
      }
      logRustCoreFallbackOnce('sealed asset decrypt');
    }
  }
  return _decryptSealedAssetDart(
      circleId: circleId, asset: asset, passphrase: passphrase);
}

/// Dart implementation of [decryptSealedAsset] — the fallback when
/// the Rust core cannot load.
Future<Uint8List> _decryptSealedAssetDart({
  required String circleId,
  required Map<String, dynamic> asset,
  required String passphrase,
}) async {
  final keyId = asset['key_id']?.toString();
  final expectedHash = asset['plaintext_hash']?.toString();
  final ciphertextB64 = asset['ciphertext_b64']?.toString();
  if (keyId == null ||
      keyId.isEmpty ||
      ciphertextB64 == null ||
      expectedHash == null ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
    throw const FormatException('Sealed asset metadata is incomplete.');
  }
  final envelope = base64Decode(ciphertextB64);
  if (envelope.length < 5 + 12 + 16) {
    throw const FormatException('Invalid sealed envelope.');
  }
  if (ascii.decode(envelope.sublist(0, 5)) != 'OCRS1') {
    throw const FormatException('Invalid sealed envelope.');
  }
  final nonce = envelope.sublist(5, 17);
  final cipherAndTag = envelope.sublist(17);
  final cipherText = cipherAndTag.sublist(0, cipherAndTag.length - 16);
  final tag = cipherAndTag.sublist(cipherAndTag.length - 16);

  final keyBytes =
      await deriveSealedReadKeyBytes(circleId, keyId, passphrase);
  final aes = AesGcm.with256bits();
  final Uint8List frame;
  try {
    frame = Uint8List.fromList(await aes.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
      secretKey: await aes.newSecretKeyFromBytes(keyBytes),
    ));
  } catch (_) {
    throw const FormatException('Could not decrypt this resource. '
        'The sealed read passphrase may be wrong.');
  }
  if (frame.length < 4) {
    throw const FormatException('Invalid sealed payload.');
  }
  final plainSize = ByteData.sublistView(frame, 0, 4).getUint32(0);
  if (plainSize > frame.length - 4) {
    throw const FormatException('Invalid sealed payload.');
  }
  final plaintext = frame.sublist(4, 4 + plainSize);

  if (crypto.sha256.convert(plaintext).toString() != expectedHash) {
    var verified = false;
    for (final salt in [
      sealedDigestSalt(circleId, keyId),
      sealedDigestSalt(circleId, keyId, escapeDel: false),
    ]) {
      if (await _keyedDigestHex(salt, passphrase, plaintext) ==
          expectedHash) {
        verified = true;
        break;
      }
    }
    if (!verified) {
      throw const FormatException(
          'This resource failed its integrity check.');
    }
  }
  return plaintext;
}

/// Encrypts one asset for a sealed circle (the write side of
/// [decryptSealedAsset], mirroring webcli's encryptSealedBytes):
/// frames the plaintext as u32be length + bytes + random padding
/// up to the [paddingClass] boundary, encrypts with the read key
/// under a random 12-byte nonce, and returns the base64 "OCRS1"
/// envelope plus the keyed plaintext digest the node stores.
Future<({String ciphertextB64, String plaintextHash})> encryptSealedAsset({
  required String circleId,
  required String keyId,
  required String passphrase,
  required Uint8List plaintext,
  String paddingClass = '16k',
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest &&
      !circleId.contains('\x00') &&
      !keyId.contains('\x00') &&
      !passphrase.contains('\x00') &&
      !paddingClass.contains('\x00')) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      return native.sealedSeal(
        circleId: circleId,
        keyId: keyId,
        passphrase: passphrase,
        plaintext: plaintext,
        paddingClass: paddingClass,
      );
    }
    logRustCoreFallbackOnce('sealed asset encrypt');
  }
  return _encryptSealedAssetDart(
    circleId: circleId,
    keyId: keyId,
    passphrase: passphrase,
    plaintext: plaintext,
    paddingClass: paddingClass,
  );
}

/// Dart implementation of [encryptSealedAsset] — the fallback when
/// the Rust core cannot load.
Future<({String ciphertextB64, String plaintextHash})>
    _encryptSealedAssetDart({
  required String circleId,
  required String keyId,
  required String passphrase,
  required Uint8List plaintext,
  String paddingClass = '16k',
}) async {
  final target = switch (paddingClass) {
    '4k' => 4096,
    '16k' => 16384,
    '32k' => 32768,
    '128k' => 131072,
    _ => 0,
  };
  final bare = BytesBuilder(copy: false)
    ..add(_u32be(plaintext.length))
    ..add(plaintext);
  var frame = bare.toBytes();
  if (target > 0) {
    final aligned = (frame.length + target - 1) ~/ target * target;
    if (aligned > frame.length) {
      final rnd = Random.secure();
      frame = Uint8List.fromList([
        ...frame,
        ...List.generate(aligned - frame.length, (_) => rnd.nextInt(256)),
      ]);
    }
  }
  final keyBytes =
      await deriveSealedReadKeyBytes(circleId, keyId, passphrase);
  final aes = AesGcm.with256bits();
  final nonce = aes.newNonce();
  final box = await aes.encrypt(
    frame,
    secretKey: await aes.newSecretKeyFromBytes(keyBytes),
    nonce: nonce,
  );
  final envelope = BytesBuilder(copy: false)
    ..add(ascii.encode('OCRS1'))
    ..add(nonce)
    ..add(box.cipherText)
    ..add(box.mac.bytes);
  final digest = await _keyedDigestHex(
    sealedDigestSalt(circleId, keyId),
    passphrase,
    plaintext,
  );
  return (
    ciphertextB64: base64Encode(envelope.toBytes()),
    plaintextHash: digest,
  );
}

/// Whether a content type renders as text in the viewer (mirrors
/// webcli's isTextContent).
bool isTextContentType(String contentType) {
  final type = contentType.toLowerCase();
  return type.startsWith('text/') ||
      type.contains('json') ||
      type.contains('javascript') ||
      type.contains('xml') ||
      type.contains('svg');
}
