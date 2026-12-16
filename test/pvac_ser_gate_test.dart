import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/utils/pvac_ser.dart';

/// PVAC glue plan item 3 differential tests: pvac_ser
/// validation gate (Rust vs Dart fallback) against the item-1
/// v1–v5 cipher corpus. Corpus hashes are pinned in
/// native/cpp/vectors/vectors.json; the copies under
/// native/rust/tests/fixtures must match them.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  final corpus = <int, Uint8List>{
    for (var v = 1; v <= 5; v++)
      v: File('native/cpp/vectors/corpus/cipher_v$v.bin')
          .readAsBytesSync(),
  };

  test('crate fixture copies match corpus hashes', () {
    final pinned = jsonDecode(
        File('native/cpp/vectors/vectors.json').readAsStringSync());
    for (var v = 1; v <= 5; v++) {
      final want = pinned['corpus']['cipher_v$v']['sha256'];
      expect(crypto.sha256.convert(corpus[v]!).toString(), want,
          reason: 'corpus v$v');
      final fixture = File(
              'native/rust/tests/fixtures/pvac_corpus/cipher_v$v.bin')
          .readAsBytesSync();
      expect(crypto.sha256.convert(fixture).toString(), want,
          reason: 'crate fixture v$v');
    }
  });

  for (final forceDart in [false, true]) {
    final label = forceDart ? 'dart fallback' : 'rust-or-dart';

    test('profile gate accepts own versions, refuses others ($label)',
        () {
      for (var v = 1; v <= 5; v++) {
        final encoded = 'hfhe_v1|${base64Encode(corpus[v]!)}';
        final own = v <= 2 ? 'legacy' : 'extended';
        final other = v <= 2 ? 'extended' : 'legacy';
        expect(
          validatePvacCipherForProfile(encoded, own,
              forceDartFallbackForTest: forceDart),
          v,
        );
        expect(
          () => validatePvacCipherForProfile(encoded, other,
              forceDartFallbackForTest: forceDart),
          throwsA(isA<PvacSerException>().having(
              (e) => e.message,
              'message',
              contains(
                  'cipher version v$v does not belong to the $other profile'))),
          reason: 'v$v under $other',
        );
      }
    });

    test('malformed ciphers rejected ($label)', () {
      final good = corpus[2]!;
      String enc(List<int> raw) => 'hfhe_v1|${base64Encode(raw)}';
      final badMagic = Uint8List.fromList(good)..[0] = 0x58;
      final badVersion = Uint8List.fromList(good)..[4] = 0x7f;
      final wrongTag = Uint8List.fromList(good)..[5] = 1;
      final truncated = good.sublist(0, good.length ~/ 2);
      final trailing = [...good, 0];
      for (final raw in [badMagic, badVersion, wrongTag, truncated, trailing]) {
        expect(
          () => validatePvacCipherForProfile(enc(raw), 'legacy',
              forceDartFallbackForTest: forceDart),
          throwsA(isA<PvacSerException>()),
        );
      }
      expect(
        () => validatePvacCipherForProfile('not-a-cipher', 'legacy',
            forceDartFallbackForTest: forceDart),
        throwsA(isA<PvacSerException>()),
      );
      expect(
        () => validatePvacCipherForProfile('hfhe_v1|!!!', 'legacy',
            forceDartFallbackForTest: forceDart),
        throwsA(isA<PvacSerException>()),
      );
    });

    test('synthetic pubkeys validate, malformed rejected ($label)',
        () {
      for (var v = 1; v <= 5; v++) {
        final raw = syntheticPubkey(v);
        final (version, compressed) = validatePvacPubkeyBase64(
            base64Encode(raw),
            forceDartFallbackForTest: forceDart);
        expect(version, v);
        expect(compressed, isFalse);
      }
      final badProfile = syntheticPubkey(5);
      badProfile[badProfile.length - 1] = 9;
      expect(
        () => validatePvacPubkeyBase64(base64Encode(badProfile),
            forceDartFallbackForTest: forceDart),
        throwsA(isA<PvacSerException>()),
      );
      // A cipher is not a pubkey.
      expect(
        () => validatePvacPubkeyBase64(base64Encode(corpus[2]!),
            forceDartFallbackForTest: forceDart),
        throwsA(isA<PvacSerException>()),
      );
      // Compressed-header guards agree on both paths.
      expect(
        () => validatePvacPubkeyBase64(
            base64Encode([0xEC, 0, 0]),
            forceDartFallbackForTest: forceDart),
        throwsA(isA<PvacSerException>()),
      );
    });
  }
}

/// Minimal structurally-valid raw pubkey, same construction as
/// the crate's pvac_ser_vectors synthetic fixture
/// (B=3, m_bits=64, n_bits=2).
Uint8List syntheticPubkey(int version) {
  final out = BytesBuilder();
  void u64(int v) =>
      out.add((ByteData(8)..setUint64(0, v, Endian.little))
          .buffer
          .asUint8List());
  void i32(int v) =>
      out.add((ByteData(4)..setInt32(0, v, Endian.little))
          .buffer
          .asUint8List());
  void f64(double v) =>
      out.add((ByteData(8)..setFloat64(0, v, Endian.little))
          .buffer
          .asUint8List());
  out.add([0x50, 0x56, 0x41, 0x43, version, 1]); // PVAC, ver, tag
  for (final v in [3, 64, 2, 1, 1, 1]) {
    i32(v);
  }
  for (final v in [120.0, 0.5, 1.0]) {
    f64(v);
  }
  u64(1000);
  for (final v in [4096, 16384, 1, 8]) {
    i32(v);
  }
  for (final v in [0.25, 0.75]) {
    f64(v);
  }
  i32(2);
  u64(42); // canon_tag
  u64(2); // H columns
  for (var col = 0; col < 2; col++) {
    u64(64);
    u64(1);
    u64(0x1234 + col);
  }
  u64(64);
  for (var i = 0; i < 64; i++) {
    i32(i);
  }
  u64(64);
  for (var i = 0; i < 64; i++) {
    i32(i);
  }
  out.add(Uint8List.fromList(List.filled(32, 7))); // H_digest
  u64(5);
  u64(0); // omega
  u64(3);
  for (var i = 0; i < 3; i++) {
    u64(i + 1);
    u64(0);
  }
  if (version >= 3) out.add(Uint8List(32)); // Ristretto identity
  if (version >= 5) out.add([2]);
  return out.toBytes();
}
