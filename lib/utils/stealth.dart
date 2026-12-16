import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import '../native/octra_rust_core.dart';

/// Stealth-transfer glue (PVAC glue plan item 2): X25519 shared
/// secret, SHA-256 domain tags/claim binding, and the AES-256-GCM
/// amount wrapper, byte-compatible with the vendored webcli
/// `lib/stealth.hpp` stack it replaces in the C++ core (which is
/// what pulled OpenSSL libcrypto + TweetNaCl into every build).
///
/// Runs in the Rust core (x25519-dalek + aes-gcm) when it loads;
/// the Dart implementation below is the fallback. Both are pinned
/// to C++-generated fixtures (crate `tests/stealth_vectors.rs`)
/// and differential-tested against each other.
///
/// Fail-closed divergences from the old C++ glue, identical on
/// both paths: a low-order peer key (all-zero X25519 output) is
/// rejected (the extended tree already did this; legacy silently
/// hashed the zero secret), and a recipient Ed25519 public key
/// that is not a valid Edwards point is rejected instead of
/// deriving an unclaimable Montgomery coordinate via OpenSSL BN.

/// A stealth glue rejection with the same message the Rust core
/// reports, so error text does not depend on which path ran.
class StealthException implements Exception {
  StealthException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _lowOrderMessage = 'x25519 low-order public key rejected';
const _invalidRecipientMessage = 'ed25519 to x25519 conversion failed';

Uint8List _sha256(List<int> data) =>
    Uint8List.fromList(crypto.sha256.convert(data).bytes);

/// (viewSk, viewPk) for a 32-byte Ed25519 seed:
/// `x_sk = clamp(SHA-512(seed)[..32])`, `x_pk = X25519(x_sk)`.
Future<(Uint8List, Uint8List)> stealthViewKeypair(Uint8List edSeed,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest && edSeed.length == 32) {
    final native = OctraRustCore.tryLoad();
    if (native != null) return native.stealthViewKeypair(edSeed);
    logRustCoreFallbackOnce('stealth glue');
  }
  final hash = crypto.sha512.convert(edSeed).bytes;
  final viewSk = Uint8List.fromList(hash.sublist(0, 32));
  viewSk[0] &= 248;
  viewSk[31] &= 127;
  viewSk[31] |= 64;
  final keyPair = await X25519().newKeyPairFromSeed(viewSk);
  final viewPk = await keyPair.extractPublicKey();
  return (viewSk, Uint8List.fromList(viewPk.bytes));
}

/// Sender-side stealth fields: (ephPub, stealthTag, claimPub,
/// encAmount68). [ephemeralSk], [blinding] and [nonce] are
/// caller-supplied randomness (Random.secure at the call site),
/// mirroring how the wallet already supplies PVAC seeds.
Future<(Uint8List, Uint8List, Uint8List, Uint8List)> stealthSendFields({
  required Uint8List ephemeralSk,
  required Uint8List recipientEdPub,
  required String recipientAddr,
  required int amount,
  required Uint8List blinding,
  required Uint8List nonce,
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      try {
        return native.stealthSendFields(
          ephemeralSk: ephemeralSk,
          recipientEdPub: recipientEdPub,
          recipientAddr: recipientAddr,
          amount: amount,
          blinding: blinding,
          nonce: nonce,
        );
      } on OctraRustCoreException catch (e) {
        // Typed security rejections must not fall back to a path
        // that might accept; surface the Rust message verbatim.
        throw StealthException(e.message);
      }
    }
    logRustCoreFallbackOnce('stealth glue');
  }
  final recipientViewPub = ed25519PubToX25519(recipientEdPub);
  final shared = await _ecdhSharedSecret(ephemeralSk, recipientViewPub);
  final ephKeyPair = await X25519().newKeyPairFromSeed(ephemeralSk);
  final ephPub = await ephKeyPair.extractPublicKey();
  final claimSecret = _claimSecret(shared);
  return (
    Uint8List.fromList(ephPub.bytes),
    _stealthTag(shared),
    _claimPub(claimSecret, recipientAddr),
    await _encryptStealthAmount(shared, amount, blinding, nonce),
  );
}

/// Recipient-side scan of one chain output: (amount, blinding,
/// claimSecret) iff the tag matches and the amount decrypts,
/// else null. Untrusted outputs are skipped, never errors —
/// exactly like the old C++ scan loop.
Future<(int, Uint8List, Uint8List)?> stealthScanOne({
  required Uint8List viewSk,
  required Uint8List ephPub,
  required Uint8List stealthTag,
  required Uint8List encAmount,
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      return native.stealthScanOne(
        viewSk: viewSk,
        ephPub: ephPub,
        stealthTag: stealthTag,
        encAmount: encAmount,
      );
    }
    logRustCoreFallbackOnce('stealth glue');
  }
  final Uint8List shared;
  try {
    shared = await _ecdhSharedSecret(viewSk, ephPub);
  } on StealthException {
    return null; // low-order ephemeral key: not ours, skip
  }
  if (!_bytesEqual(_stealthTag(shared), stealthTag)) return null;
  final decrypted = await _decryptStealthAmount(shared, encAmount);
  if (decrypted == null) return null;
  return (decrypted.$1, decrypted.$2, _claimSecret(shared));
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Future<Uint8List> _ecdhSharedSecret(
    Uint8List ourSk, Uint8List theirPub) async {
  final keyPair = await X25519().newKeyPairFromSeed(ourSk);
  final shared = await X25519().sharedSecretKey(
    keyPair: keyPair,
    remotePublicKey:
        SimplePublicKey(theirPub, type: KeyPairType.x25519),
  );
  final raw = await shared.extractBytes();
  if (raw.every((b) => b == 0)) {
    throw StealthException(_lowOrderMessage);
  }
  return _sha256(raw);
}

Uint8List _stealthTag(Uint8List shared) => Uint8List.fromList(
    _sha256([...shared, ...utf8.encode('OCTRA_STEALTH_TAG_V1')])
        .sublist(0, 16));

Uint8List _claimSecret(Uint8List shared) =>
    _sha256([...shared, ...utf8.encode('OCTRA_CLAIM_SECRET_V1')]);

Uint8List _claimPub(Uint8List claimSecret, String recipientAddr) =>
    _sha256([
      ...claimSecret,
      ...utf8.encode(recipientAddr),
      ...utf8.encode('OCTRA_CLAIM_BIND_V1'),
    ]);

final _aesGcm = AesGcm.with256bits();

Future<Uint8List> _encryptStealthAmount(Uint8List shared, int amount,
    Uint8List blinding, Uint8List nonce) async {
  final plaintext = Uint8List(40);
  ByteData.sublistView(plaintext).setUint64(0, amount, Endian.little);
  plaintext.setRange(8, 40, blinding);
  final box = await _aesGcm.encrypt(
    plaintext,
    secretKey: await _aesGcm.newSecretKeyFromBytes(shared),
    nonce: nonce,
  );
  return Uint8List.fromList(
      [...nonce, ...box.cipherText, ...box.mac.bytes]);
}

Future<(int, Uint8List)?> _decryptStealthAmount(
    Uint8List shared, Uint8List encAmount) async {
  if (encAmount.length != 68) return null;
  try {
    final plaintext = await _aesGcm.decrypt(
      SecretBox(
        encAmount.sublist(12, 52),
        nonce: encAmount.sublist(0, 12),
        mac: Mac(encAmount.sublist(52, 68)),
      ),
      secretKey: await _aesGcm.newSecretKeyFromBytes(shared),
    );
    final amount = ByteData.sublistView(Uint8List.fromList(plaintext))
        .getUint64(0, Endian.little);
    return (amount, Uint8List.fromList(plaintext.sublist(8, 40)));
  } catch (_) {
    return null;
  }
}

/// Recipient Ed25519 public key -> X25519 Montgomery public key,
/// `u = (1 + y) / (1 - y) mod 2^255 - 19`, rejecting bytes that
/// are not a valid Edwards point (matching curve25519-dalek
/// decompression on the Rust path).
Uint8List ed25519PubToX25519(Uint8List edPub) {
  if (edPub.length != 32) {
    throw StealthException(_invalidRecipientMessage);
  }
  final p = (BigInt.one << 255) - BigInt.from(19);
  final signBit = (edPub[31] >> 7) & 1;
  var y = BigInt.zero;
  for (var i = 31; i >= 0; i--) {
    y = (y << 8) | BigInt.from(i == 31 ? edPub[i] & 0x7f : edPub[i]);
  }
  y = y % p;
  // Curve: -x^2 + y^2 = 1 + d x^2 y^2, d = -121665/121666.
  // x^2 = (y^2 - 1) / (d y^2 + 1) must be a quadratic residue
  // (or zero with a clear sign bit — dalek rejects "negative
  // zero" encodings).
  final d = (p - BigInt.from(121665)) *
      BigInt.from(121666).modInverse(p) %
      p;
  final y2 = y * y % p;
  final numerator = (y2 - BigInt.one) % p;
  final denominator = (d * y2 + BigInt.one) % p;
  if (denominator == BigInt.zero) {
    throw StealthException(_invalidRecipientMessage);
  }
  final x2 = numerator * denominator.modInverse(p) % p;
  if (x2 == BigInt.zero) {
    if (signBit == 1) {
      throw StealthException(_invalidRecipientMessage);
    }
  } else if (x2.modPow((p - BigInt.one) ~/ BigInt.two, p) !=
      BigInt.one) {
    throw StealthException(_invalidRecipientMessage);
  }
  final u = y == BigInt.one
      ? BigInt.zero
      : (BigInt.one + y) * (BigInt.one - y).modInverse(p) % p;
  final out = Uint8List(32);
  var rest = u;
  for (var i = 0; i < 32; i++) {
    out[i] = (rest & BigInt.from(0xff)).toInt();
    rest = rest >> 8;
  }
  return out;
}
