import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'native/octra_rust_core.dart';

/// Octra address codec: `"oct"` + base58.
///
/// Rust core slice 2: the Rust core (native/rust/, address module)
/// is the primary implementation; the Dart implementations below
/// are the fallback when the native library cannot load, with
/// identical semantics — including the encoder's quirks (plain
/// big-integer conversion, no leading-'1' padding for leading zero
/// bytes, all-zero input encodes to '', empty input throws).
/// Changing any of that would change derived addresses.

const _alphabet =
    '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';

/// Base58-encode exactly as the wallet always has: big-integer
/// conversion, no leading-'1' padding. All-zero input encodes to
/// ''; empty input throws [FormatException].
String base58Encode(Uint8List bytes,
    {bool forceDartFallbackForTest = false}) {
  if (bytes.isEmpty) {
    // Preserve the historical behaviour: BigInt.parse('') threw.
    throw FormatException('Invalid number', '');
  }
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      final encoded = native.base58Encode(bytes);
      if (encoded != null) return encoded;
      // Non-empty input cannot fail in the Rust core; fall through
      // to Dart rather than failing the caller.
    } else {
      logRustCoreFallbackOnce('base58 encode');
    }
  }
  return _base58EncodeDart(bytes);
}

/// Dart implementation of [base58Encode] — the fallback when the
/// Rust core cannot load.
String _base58EncodeDart(Uint8List bytes) {
  BigInt n = BigInt.parse(
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
    radix: 16,
  );
  const base = 58;
  var result = '';
  while (n > BigInt.zero) {
    final mod = n % BigInt.from(base);
    result = _alphabet[mod.toInt()] + result;
    n ~/= BigInt.from(base);
  }
  return result;
}

/// `"oct" + base58(SHA-256(pubkey))`.
Future<String> octraAddressFromPubKey(Uint8List pubKey,
    {bool forceDartFallbackForTest = false}) async {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) return native.addressFromPubkey(pubKey);
    logRustCoreFallbackOnce('address from pubkey');
  }
  final hash = await Sha256().hash(pubKey);
  return 'oct${_base58EncodeDart(Uint8List.fromList(hash.bytes))}';
}

/// The loose recipient sanity check used across the app: trimmed,
/// starts with `oct`, 40..64 chars. Deliberately does NOT verify
/// the base58 charset — the node remains the source of truth.
///
/// Callers that historically trimmed first and then applied this
/// check inline (addWatchWallet, addContact) keep identical
/// behaviour: trimming here again is a no-op, and non-ASCII input
/// (where Rust byte length and Dart string length would differ)
/// always takes the Dart path.
bool isPlausibleOctraAddress(String address,
    {bool forceDartFallbackForTest = false}) {
  final clean = address.trim();
  if (!forceDartFallbackForTest && isRustCoreSafeString(clean)) {
    final native = OctraRustCore.tryLoad();
    if (native != null) return native.isPlausibleAddress(clean);
    logRustCoreFallbackOnce('plausible address check');
  }
  return clean.startsWith('oct') && clean.length >= 40 && clean.length <= 64;
}
