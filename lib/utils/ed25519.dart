import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../native/octra_rust_core.dart';

/// Ed25519 public-key derivation and signing.
///
/// Rust core slice 7: runs in the Rust core (ed25519-dalek) when
/// it loads; the Dart `cryptography` package is the fallback.
/// RFC 8032 signatures are deterministic, so both paths produce
/// byte-identical public keys and signatures — pinned by
/// Dart-generated fixtures in the crate's ed25519_vectors tests
/// and differential tests both paths. A non-32-byte seed always
/// takes the Dart path, preserving its ArgumentError.

/// 32-byte public key for a 32-byte [seed].
Future<Uint8List> ed25519PublicKey(Uint8List seed,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest && seed.length == 32) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final pubkey = native.ed25519PublicKey(seed);
      if (pubkey != null) return pubkey;
    } else {
      logRustCoreFallbackOnce('Ed25519');
    }
  }
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final pubKey = await keyPair.extractPublicKey();
  return Uint8List.fromList(pubKey.bytes);
}

/// 64-byte signature over [message] for a 32-byte [seed].
Future<Uint8List> ed25519Sign(Uint8List seed, List<int> message,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest && seed.length == 32) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final signature =
          native.ed25519Sign(seed, Uint8List.fromList(message));
      if (signature != null) return signature;
    } else {
      logRustCoreFallbackOnce('Ed25519');
    }
  }
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final signature = await Ed25519().sign(message, keyPair: keyPair);
  return Uint8List.fromList(signature.bytes);
}
