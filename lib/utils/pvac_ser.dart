import 'dart:convert';
import 'dart:typed_data';

import '../native/octra_rust_core.dart';

/// Read-only pvac_ser validation gate (PVAC glue plan item 3):
/// parse/shape-check PVAC ciphers and pubkeys from untrusted
/// chain bytes before they reach the C++ core, with honest
/// typed errors. The headline case is 2026-12-05: a legacy
/// v1/v2 cipher handed to the extended stack silently
/// mis-decodes into a garbage balance (`ok: true`), so the
/// profile gate refuses wrong-profile cipher versions up front.
///
/// Runs in the Rust core when it loads; the Dart parser below is
/// the fallback. Known fallback shallowness (C++ still rejects
/// downstream, so no safety is lost): Ristretto point validity
/// inside cipher layers is not checked in Dart, and
/// compress-packed pubkeys get header/declared-size checks only
/// (full range-decoder unpack is Rust-side; a 3 MB packed key
/// unpacks to ~17 MB). Raw pubkeys and all ciphers are fully
/// parsed on both paths.

/// A pvac_ser validation failure; [message] matches the Rust
/// core's wording so error text does not depend on the path.
class PvacSerException implements Exception {
  PvacSerException(this.message);
  final String message;
  @override
  String toString() => message;
}

bool _profileAccepts(String profile, int version) =>
    profile == 'extended'
        ? version >= 3 && version <= 5
        : version == 1 || version == 2;

String _wrongProfileMessage(int version, String profile) =>
    'pvac_ser: cipher version v$version does not belong to the '
    '$profile profile (refusing to hand it to a stack that '
    'would mis-decode it)';

/// Validates an `hfhe_v1|<base64>` cipher string for [profile]
/// ('legacy' | 'extended'). Returns the pvac_ser version.
/// Throws [PvacSerException] on any malformed/wrong-profile
/// input — callers must not hand the cipher to the native core
/// when this throws.
int validatePvacCipherForProfile(String encoded, String profile,
    {bool forceDartFallbackForTest = false}) {
  if (!encoded.startsWith('hfhe_v1|')) {
    throw PvacSerException('cipher must start with hfhe_v1|');
  }
  final Uint8List raw;
  try {
    raw = base64Decode(encoded.substring('hfhe_v1|'.length));
  } catch (_) {
    throw PvacSerException('pvac_ser: cipher is not valid base64');
  }
  return validatePvacCipherBytesForProfile(raw, profile,
      forceDartFallbackForTest: forceDartFallbackForTest);
}

/// Byte form of [validatePvacCipherForProfile].
int validatePvacCipherBytesForProfile(Uint8List raw, String profile,
    {bool forceDartFallbackForTest = false}) {
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      try {
        return native.pvacValidateCipher(raw, profile);
      } on OctraRustCoreException catch (e) {
        throw PvacSerException(e.message);
      }
    }
    logRustCoreFallbackOnce('pvac_ser validation');
  }
  return _DartPvacSer.validateCipherForProfile(raw, profile);
}

/// Validates a base64 pvac_ser pubkey (raw or compress-packed).
/// Returns (version, compressed). For compressed keys on the
/// Dart fallback path the version is reported as 0 (unknown
/// without unpacking) — see the library doc comment.
(int, bool) validatePvacPubkeyBase64(String encoded,
    {bool forceDartFallbackForTest = false}) {
  final Uint8List raw;
  try {
    raw = base64Decode(encoded);
  } catch (_) {
    throw PvacSerException('pvac_ser: pubkey is not valid base64');
  }
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      try {
        return native.pvacValidatePubkey(raw);
      } on OctraRustCoreException catch (e) {
        throw PvacSerException(e.message);
      }
    }
    logRustCoreFallbackOnce('pvac_ser validation');
  }
  return _DartPvacSer.validatePubkey(raw);
}

/// Dart fallback parser mirroring the Rust `pvac_ser` module
/// (which mirrors the vendored pvac_serialize.hpp readers).
class _DartPvacSer {
  static const _maxBitvecBits = 1 << 20;
  static const _maxCipherSlots = 1 << 16;
  static const _maxPublicCipherSlots = 8;
  static const _maxPublicCipherCells = 1 << 12;
  static const _maxCount = 1 << 24;

  static int validateCipherForProfile(Uint8List raw, String profile) {
    if (raw.length >= 6 &&
        raw[0] == 0x50 && // P
        raw[1] == 0x56 && // V
        raw[2] == 0x41 && // A
        raw[3] == 0x43) {
      // C
      final version = raw[4];
      if (version >= 1 &&
          version <= 5 &&
          !_profileAccepts(profile, version)) {
        throw PvacSerException(_wrongProfileMessage(version, profile));
      }
    }
    return _Reader(raw).parseCipher();
  }

  static (int, bool) validatePubkey(Uint8List raw) {
    if (raw.isNotEmpty && raw[0] == 0xEC) {
      // Compress-packed: header + declared-size guards only on
      // this path (see library doc).
      if (raw.length < 5) {
        throw PvacSerException('pvac_compress: bad header');
      }
      final origSize =
          (raw[1] << 24) | (raw[2] << 16) | (raw[3] << 8) | raw[4];
      if (origSize > 32 * 1024 * 1024) {
        throw PvacSerException(
            'pvac_compress: size exceeds 32MB limit');
      }
      final payload = raw.length - 5;
      if (origSize > 0 &&
          (payload == 0 || payload < (origSize + 63) ~/ 64)) {
        throw PvacSerException(
            'pvac_compress: expansion ratio rejected');
      }
      return (0, true);
    }
    return (_Reader(raw).parsePubkey(), false);
  }
}

class _Reader {
  _Reader(this.data);
  final Uint8List data;
  int pos = 0;

  int get remaining => data.length - pos;

  Never _fail(String message) => throw PvacSerException(message);

  Uint8List take(int n) {
    if (n > remaining) _fail('pvac_ser: truncated');
    final out = Uint8List.sublistView(data, pos, pos + n);
    pos += n;
    return out;
  }

  int u8() => take(1)[0];

  int u16() {
    final b = take(2);
    return b[0] | (b[1] << 8);
  }

  int u32() {
    final b = take(4);
    return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
  }

  int i32() {
    final v = u32();
    return v >= 0x80000000 ? v - 0x100000000 : v;
  }

  /// u64 as Dart int; counts/slots in valid blobs are far below
  /// 2^63, and anything with the top bit set is rejected by the
  /// limit checks that follow every read of a count.
  int u64() {
    final b = take(8);
    var v = 0;
    for (var i = 7; i >= 0; i--) {
      v = (v << 8) | b[i];
    }
    return v;
  }

  void checkCount(int count, int elemBytes) {
    if (count < 0 ||
        (elemBytes > 0 && count > remaining ~/ elemBytes)) {
      _fail('pvac_ser: count exceeds remaining data');
    }
    if (count > _DartPvacSer._maxCount) {
      _fail('pvac_ser: count exceeds maximum');
    }
  }

  int header(int expectedTag) {
    final magic = take(4);
    if (magic[0] != 0x50 ||
        magic[1] != 0x56 ||
        magic[2] != 0x41 ||
        magic[3] != 0x43) {
      _fail('pvac_ser: bad magic');
    }
    final version = u8();
    if (version < 1 || version > 5) {
      _fail('pvac_ser: bad version $version');
    }
    final tag = u8();
    if (tag != expectedTag) {
      _fail(
          'pvac_ser: wrong type tag (expected $expectedTag, got $tag)');
    }
    return version;
  }

  void fp() {
    u64(); // lo
    final hiBytes = take(8);
    // Canonical: hi < 2^63 and not (lo == 2^64-1 && hi == 2^63-1)
    // is checked on the hi word's top bit here; the exact
    // p-1 corner is Rust/C++-checked downstream.
    if (hiBytes[7] & 0x80 != 0) {
      _fail('pvac_ser: noncanonical field element');
    }
  }

  int bitvec() {
    final nbits = u64();
    final nw = u64();
    if (nbits < 0 || nbits > _DartPvacSer._maxBitvecBits) {
      _fail('pvac_ser: bitvec too large');
    }
    checkCount(nw, 8);
    if (nw != (nbits + 63) ~/ 64) {
      _fail('pvac_ser: bitvec word count mismatch');
    }
    take(nw * 8);
    return nbits;
  }

  void finish() {
    if (remaining != 0) _fail('pvac_ser: trailing bytes');
  }

  /// Returns the cipher version; throws on any malformation.
  int parseCipher() {
    final version = header(0);
    final slots = u64();
    if (slots <= 0 ||
        slots > _DartPvacSer._maxCipherSlots ||
        (version >= 4 && slots > _DartPvacSer._maxPublicCipherSlots)) {
      _fail('pvac_ser: cipher slot limit');
    }
    final nLayers = u64();
    checkCount(nLayers, 8);
    if (version >= 4 &&
        nLayers > _DartPvacSer._maxPublicCipherCells ~/ slots) {
      _fail('pvac_ser: cipher cell limit');
    }
    // (rule, pa, pb, pcCount, rpcCount) per layer for structure.
    final layers = <(int, int, int, int, int)>[];
    for (var i = 0; i < nLayers; i++) {
      final rule = u8();
      var pa = 0;
      var pb = 0;
      if (rule == 0) {
        take(24); // seed ztag + nonce
      } else {
        pa = u32();
        pb = u32();
      }
      if (version < 4) take(32); // R_com
      var rpcCount = 0;
      if (version == 3) {
        rpcCount = u64();
        checkCount(rpcCount, 32);
        take(rpcCount * 32);
      }
      var pcCount = 0;
      if (version >= 2 && version < 4) {
        pcCount = u64();
        checkCount(pcCount, 32);
        take(pcCount * 32);
      }
      layers.add((rule, pa, pb, pcCount, rpcCount));
    }
    final nc = u64();
    checkCount(nc, 16);
    if (nc != 0 && nc != slots) {
      _fail('pvac_ser: c0/slots size mismatch');
    }
    for (var i = 0; i < nc; i++) {
      fp();
    }
    final nEdges = u64();
    checkCount(nEdges, 8);
    final edges = <(int, int)>[]; // (layerId, ch)
    for (var i = 0; i < nEdges; i++) {
      final layerId = u32();
      u16(); // idx
      final ch = u8();
      final nw = u64();
      checkCount(nw, 16);
      if (nw != slots) {
        _fail('pvac_ser: edge weight/slots size mismatch');
      }
      for (var j = 0; j < nw; j++) {
        fp();
      }
      bitvec();
      edges.add((layerId, ch));
    }
    finish();
    for (var i = 0; i < layers.length; i++) {
      final (rule, pa, pb, pcCount, rpcCount) = layers[i];
      if (rule != 0 && rule != 1) {
        _fail('pvac_ser: invalid layer rule');
      }
      if (rule == 1) {
        if (pa >= i || pb >= i) {
          _fail('pvac_ser: invalid product parent');
        }
        if (pcCount != 0) {
          _fail('pvac_ser: product layer must not contain PC');
        }
        if (rpcCount != 0) {
          _fail('pvac_ser: product layer must not contain R_PC');
        }
      }
      if (pcCount != 0 && pcCount != slots) {
        _fail('pvac_ser: layer PC/slots size mismatch');
      }
      if (rpcCount != 0 && rpcCount != slots) {
        _fail('pvac_ser: layer R_PC/slots size mismatch');
      }
    }
    for (final (layerId, ch) in edges) {
      if (layerId >= layers.length) {
        _fail('pvac_ser: edge layer out of range');
      }
      if (ch > 1) _fail('pvac_ser: invalid edge sign');
    }
    return version;
  }

  /// Returns the pubkey version; throws on any malformation.
  int parsePubkey() {
    final version = header(1);
    final b = i32();
    final mBits = i32();
    final nBits = i32();
    i32();
    i32();
    i32(); // h_col_wt, x_col_wt, err_wt
    take(8 * 3); // noise/tuple2/depth f64s
    u64(); // edge_budget
    i32();
    i32();
    i32();
    i32(); // lpn params
    take(8 * 2); // recrypt lo/hi
    i32(); // recrypt_rounds
    u64(); // canon_tag
    if (b <= 0 || mBits <= 0 || nBits <= 0) {
      _fail('pvac_ser: invalid public key dimensions');
    }
    final nH = u64();
    if (nH != nBits) {
      _fail('pvac_ser: public key dimensions differ');
    }
    checkCount(nH, 8);
    for (var i = 0; i < nH; i++) {
      if (bitvec() != mBits) {
        _fail('pvac_ser: H bitvec length mismatch');
      }
    }
    List<int> readPerm() {
      final n = u64();
      if (n != mBits) _fail('pvac_ser: UBK size mismatch');
      checkCount(n, 4);
      return [for (var i = 0; i < n; i++) i32()];
    }

    final perm = readPerm();
    final inv = readPerm();
    take(32); // H_digest
    fp(); // omega_B
    final nG = u64();
    if (nG != b) _fail('pvac_ser: powg_B size mismatch');
    checkCount(nG, 16);
    for (var i = 0; i < nG; i++) {
      fp();
    }
    if (version >= 3) take(32); // circuit PRF commit (point
    // validity is Rust/C++-checked; see library doc)
    int? circuitProfile;
    if (version >= 5) circuitProfile = u8();
    finish();
    final seenPerm = List<bool>.filled(mBits, false);
    final seenInv = List<bool>.filled(mBits, false);
    for (var i = 0; i < mBits; i++) {
      final p = perm[i];
      final q = inv[i];
      if (p < 0 || q < 0 || p >= mBits || q >= mBits) {
        _fail('pvac_ser: invalid UBK permutation');
      }
      if (seenPerm[p] || seenInv[q]) {
        _fail('pvac_ser: invalid UBK permutation');
      }
      seenPerm[p] = true;
      seenInv[q] = true;
    }
    for (var i = 0; i < mBits; i++) {
      if (inv[perm[i]] != i) {
        _fail('pvac_ser: invalid UBK permutation');
      }
    }
    if (circuitProfile != null &&
        circuitProfile != 1 &&
        circuitProfile != 2) {
      _fail('pvac_ser: invalid circuit PRF profile');
    }
    return version;
  }
}
