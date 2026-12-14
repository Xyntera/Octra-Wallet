import 'dart:convert';
import 'dart:typed_data';

import '../native/octra_rust_core.dart';

/// Ethereum recipient validation for the bridge lock flow (R-1
/// hardening, wave-3 audit): EIP-55 checksum enforcement.
///
/// Before this, the bridge accepted any `0x` + 40-hex string as the
/// lock recipient. A single-character typo in an all-lowercase or
/// all-uppercase address — spellings that carry no checksum — locks
/// OCT whose wOCT can only ever be claimed by the mistyped address.
/// [checkEthRecipient] classifies user input so callers can hard-
/// block a bad checksum and warn on un-checksummed input.
///
/// Rust core slice 2: the Rust core (native/rust/, eip55 module) is
/// the primary implementation; the pure-Dart implementation below
/// is the fallback when the native library cannot load, with
/// identical classification semantics — the R-1 behaviour must not
/// change by one case depending on which path runs. Inputs that
/// cannot cross the C ABI without semantic drift (NUL bytes,
/// non-ASCII, interior whitespace — see [isRustCoreSafeString])
/// always take the Dart path; every address that could possibly
/// verify is printable ASCII and takes the Rust path when present.
///
/// Keccak-256 is implemented here in pure Dart (the original Keccak
/// padding, domain byte 0x01 — NOT FIPS SHA3-256, which uses 0x06):
/// no Dart dependency in this project ships Keccak, and the native
/// PVAC core's Keccak is not exposed to Dart. It remains the
/// fallback engine.

/// Outcome of [checkEthRecipient].
enum EthRecipientCheck {
  /// Mixed-case address whose EIP-55 checksum verifies.
  valid,

  /// Not `0x` + 40 hex characters.
  invalidFormat,

  /// Mixed-case address whose EIP-55 checksum does NOT verify —
  /// a character is almost certainly wrong.
  invalidChecksum,

  /// All-lowercase or all-uppercase: well-formed, but the spelling
  /// carries no checksum, so a typo is undetectable.
  unchecksummed,
}

final _ethAddressFormat = RegExp(r'^0x[0-9a-fA-F]{40}$');

/// Classify an Ethereum address the user typed as a bridge lock
/// recipient. Surrounding whitespace is ignored.
EthRecipientCheck checkEthRecipient(String address,
    {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest) {
    // Trim in Dart first so whitespace semantics are Dart's on both
    // paths; the Rust re-trim is then a no-op.
    final trimmed = address.trim();
    if (isRustCoreSafeString(trimmed)) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        // FFI codes match EthRecipientCheck declaration order.
        return EthRecipientCheck.values[native.checkEthRecipientCode(trimmed)];
      }
      logRustCoreFallbackOnce('EIP-55 recipient check');
    }
  }
  return _checkEthRecipientDart(address);
}

/// Dart implementation of [checkEthRecipient] — the fallback when
/// the Rust core cannot load. Identical classification semantics.
EthRecipientCheck _checkEthRecipientDart(String address) {
  final addr = address.trim();
  if (!_ethAddressFormat.hasMatch(addr)) {
    return EthRecipientCheck.invalidFormat;
  }
  final hex = addr.substring(2);
  final hasLower = hex.contains(RegExp(r'[a-f]'));
  final hasUpper = hex.contains(RegExp(r'[A-F]'));
  if (!hasLower || !hasUpper) return EthRecipientCheck.unchecksummed;
  return _toChecksumAddressDart(addr) == addr
      ? EthRecipientCheck.valid
      : EthRecipientCheck.invalidChecksum;
}

/// The EIP-55 checksummed spelling of [address] (any input casing).
/// Throws [FormatException] if the address is not `0x` + 40 hex.
String toChecksumAddress(String address,
    {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest) {
    final trimmed = address.trim();
    if (isRustCoreSafeString(trimmed)) {
      final native = OctraRustCore.tryLoad();
      if (native != null) {
        final checksummed = native.toChecksumAddress(trimmed);
        if (checksummed == null) {
          throw FormatException('Invalid Ethereum address', address);
        }
        return checksummed;
      }
      logRustCoreFallbackOnce('EIP-55 checksum address');
    }
  }
  return _toChecksumAddressDart(address);
}

/// Dart implementation of [toChecksumAddress] — the fallback when
/// the Rust core cannot load.
String _toChecksumAddressDart(String address) {
  final addr = address.trim();
  if (!_ethAddressFormat.hasMatch(addr)) {
    throw FormatException('Invalid Ethereum address', address);
  }
  final lower = addr.substring(2).toLowerCase();
  final hash = keccak256(utf8.encode(lower));
  final out = StringBuffer('0x');
  for (var i = 0; i < 40; i++) {
    final ch = lower[i];
    final nibble = (hash[i >> 1] >> (i.isEven ? 4 : 0)) & 0xf;
    out.write(nibble >= 8 ? ch.toUpperCase() : ch);
  }
  return out.toString();
}

// ── Keccak-256 (Keccak-f[1600] sponge, rate 136 bytes) ─────────────────────

const _roundConstants = <int>[
  0x0000000000000001, 0x0000000000008082, 0x800000000000808a,
  0x8000000080008000, 0x000000000000808b, 0x0000000080000001,
  0x8000000080008081, 0x8000000000008009, 0x000000000000008a,
  0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
  0x000000008000808b, 0x800000000000008b, 0x8000000000008089,
  0x8000000000008003, 0x8000000000008002, 0x8000000000000080,
  0x000000000000800a, 0x800000008000000a, 0x8000000080008081,
  0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
];

// Keccak-f[1600] in the Keccak team's compact reference form
// (rotc/piln tables — the formulation used by tiny_sha3). Verified
// against the canonical Keccak-256 and SHA3-256 empty-input
// digests in test/eth_address_test.dart.
const _rotc = <int>[
  1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, //
  27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44,
];
const _piln = <int>[
  10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, //
  15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1,
];

int _rotl64(int x, int n) =>
    n == 0 ? x : ((x << n) | (x >>> (64 - n)));

void _keccakF1600(List<int> st) {
  final bc = List<int>.filled(5, 0);
  for (var r = 0; r < 24; r++) {
    // θ (theta)
    for (var i = 0; i < 5; i++) {
      bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
    }
    for (var i = 0; i < 5; i++) {
      final t = bc[(i + 4) % 5] ^ _rotl64(bc[(i + 1) % 5], 1);
      for (var j = 0; j < 25; j += 5) {
        st[j + i] ^= t;
      }
    }
    // ρ (rho) + π (pi)
    var t = st[1];
    for (var i = 0; i < 24; i++) {
      final j = _piln[i];
      final tmp = st[j];
      st[j] = _rotl64(t, _rotc[i]);
      t = tmp;
    }
    // χ (chi)
    for (var j = 0; j < 25; j += 5) {
      for (var i = 0; i < 5; i++) {
        bc[i] = st[j + i];
      }
      for (var i = 0; i < 5; i++) {
        st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5];
      }
    }
    // ι (iota)
    st[0] ^= _roundConstants[r];
  }
}

/// Keccak-256 digest of [input] (Ethereum's hash — original Keccak
/// padding, not SHA3-256).
Uint8List keccak256(List<int> input) {
  const rate = 136; // (1600 - 512) / 8
  final state = List<int>.filled(25, 0);

  void absorbBlock(List<int> block, int offset) {
    for (var i = 0; i < rate; i++) {
      state[i >> 3] ^= block[offset + i] << (8 * (i & 7));
    }
    _keccakF1600(state);
  }

  var offset = 0;
  while (input.length - offset >= rate) {
    absorbBlock(input, offset);
    offset += rate;
  }
  // pad10*1 with the Keccak domain byte 0x01.
  final tail = Uint8List(rate);
  final remaining = input.length - offset;
  for (var i = 0; i < remaining; i++) {
    tail[i] = input[offset + i];
  }
  tail[remaining] = 0x01;
  tail[rate - 1] |= 0x80;
  absorbBlock(tail, 0);

  final out = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    out[i] = (state[i >> 3] >> (8 * (i & 7))) & 0xff;
  }
  return out;
}
