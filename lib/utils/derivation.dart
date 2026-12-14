import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';

import '../native/octra_rust_core.dart';

// Constants
const int _h = 0x80000000;
const String _seedKey = "Octra seed";

class Keys {
  final Uint8List privateKey; // 32 bytes
  final Uint8List chainCode; // 32 bytes

  Keys(this.privateKey, this.chainCode);
}

// Rust core slice 6: HD derivation runs in the Rust core when it
// loads; the Dart implementations below remain the fallback and
// must produce byte-identical keys (a different derived key is a
// different wallet). Pinned by Dart-generated fixtures in the
// crate's derivation_vectors tests and differential tests both
// paths. On any native failure the Dart path runs — never a
// guessed key.

/// Matches walletgen.js deriveMasterKey
Keys deriveMasterKey(Uint8List seed,
    {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final keys = native.deriveMasterKey(seed);
      if (keys != null) return Keys(keys.$1, keys.$2);
    } else {
      logRustCoreFallbackOnce('HD derivation');
    }
  }
  return _deriveMasterKeyDart(seed);
}

/// Dart implementation of [deriveMasterKey] — the fallback when
/// the Rust core cannot load.
Keys _deriveMasterKeyDart(Uint8List seed) {
  final hmac = crypto_pkg.Hmac(crypto_pkg.sha512, utf8.encode(_seedKey));
  final digest = hmac.convert(seed);
  final bytes = digest.bytes;

  return Keys(
    Uint8List.fromList(bytes.sublist(0, 32)),
    Uint8List.fromList(bytes.sublist(32, 64)),
  );
}

/// Matches walletgen.js deriveChildKeyEd25519
Future<Keys> deriveChildKeyEd25519(Keys parent, int index,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final keys =
          native.deriveChildKey(parent.privateKey, parent.chainCode, index);
      if (keys != null) return Keys(keys.$1, keys.$2);
    } else {
      logRustCoreFallbackOnce('HD derivation');
    }
  }
  return _deriveChildKeyEd25519Dart(parent, index);
}

/// Dart implementation of [deriveChildKeyEd25519] — the fallback
/// when the Rust core cannot load.
Future<Keys> _deriveChildKeyEd25519Dart(Keys parent, int index) async {
  final indexBytes = Uint8List(4);
  final bd = ByteData.view(indexBytes.buffer);
  bd.setUint32(0, index, Endian.big);

  Uint8List data;

  if ((index & _h) != 0) {
    // Hardened
    // data = 0x00 || priv || index
    data = Uint8List.fromList([
      0x00,
      ...parent.privateKey,
      ...indexBytes,
    ]);
  } else {
    // Non-hardened
    // data = pub || index
    // Need public key from private key
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPairFromSeed(parent.privateKey);
    final pubKey = await keyPair.extractPublicKey();

    data = Uint8List.fromList([
      ...pubKey.bytes,
      ...indexBytes,
    ]);
  }

  final hmac = crypto_pkg.Hmac(crypto_pkg.sha512, parent.chainCode);
  final digest = hmac.convert(data);
  final bytes = digest.bytes;

  return Keys(
    Uint8List.fromList(bytes.sublist(0, 32)),
    Uint8List.fromList(bytes.sublist(32, 64)),
  );
}

/// Matches walletgen.js derivePath
Future<Keys> derivePath(Uint8List seed, List<int> path,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final keys = native.derivePath(seed, path);
      if (keys != null) return Keys(keys.$1, keys.$2);
    } else {
      logRustCoreFallbackOnce('HD derivation');
    }
  }
  return _derivePathDart(seed, path);
}

/// Dart implementation of [derivePath] — the fallback when the
/// Rust core cannot load.
Future<Keys> _derivePathDart(Uint8List seed, List<int> path) async {
  var keys = _deriveMasterKeyDart(seed);

  for (final index in path) {
    keys = await _deriveChildKeyEd25519Dart(keys, index);
  }

  return keys;
}

/// Matches walletgen.js deriveForNetwork
/// Returns the private key and public key for the wallet
Future<Uint8List> deriveForNetwork(Uint8List seed, {
  int networkType = 0,
  int network = 0,
  int contract = 0,
  int account = 0,
  int index = 0,
  int token = 0,
  int subnet = 0,
  bool forceDartFallbackForTest = false,
}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final key = native.deriveForNetwork(seed,
          networkType: networkType,
          network: network,
          contract: contract,
          account: account,
          index: index,
          token: token,
          subnet: subnet);
      if (key != null) return key;
    } else {
      logRustCoreFallbackOnce('HD derivation');
    }
  }
  return _deriveForNetworkDart(seed,
      networkType: networkType,
      network: network,
      contract: contract,
      account: account,
      index: index,
      token: token,
      subnet: subnet);
}

/// Dart implementation of [deriveForNetwork] — the fallback when
/// the Rust core cannot load.
Future<Uint8List> _deriveForNetworkDart(Uint8List seed, {
  int networkType = 0,
  int network = 0,
  int contract = 0,
  int account = 0,
  int index = 0,
  int token = 0,
  int subnet = 0,
}) async {
  final coinType = networkType == 0 ? 0 : networkType;

  final fullPath = [
    _h + 345,        // Purpose
    _h + coinType,   // Coin Type
    _h + network,    // Network
    _h + contract,   // Contract
    _h + account,    // Account
    _h + token,      // Token (Optional in js but in path construction)
    _h + subnet,     // Subnet (Optional in js but in path construction)
    index            // Index
  ];

  final keys = await _derivePathDart(seed, fullPath);
  return keys.privateKey;
}
