import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/signer.dart';
import 'package:ouqro_wallet/utils/ed25519.dart';

/// Rust core slice 7 differential tests: Ed25519 public key +
/// signing. RFC 8032 deterministic — both paths byte-identical.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  test('fixture seed parity', () async {
    final seed = Uint8List.fromList(List.generate(32, (i) => i));
    expect(hex(await ed25519PublicKey(seed)),
        '03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8');
    expect(
        hex(await ed25519Sign(seed, [1, 2, 3])),
        '3a36b413b5ab3ab4b61d4ae0c1186a557ab72f04b057eae3cb7a518520747240'
        '80e2bbfe1654fc8885a854b9e8df1a886b6a19a20db70d362ecda1891b50ac0a');
    expect(await signTx(seed, Uint8List.fromList([1, 2, 3])),
        await ed25519Sign(seed, [1, 2, 3], forceDartFallbackForTest: true));
  });

  test('random seeds/messages parity', () async {
    final rng = Random(7);
    for (var i = 0; i < 25; i++) {
      final seed =
          Uint8List.fromList(List.generate(32, (_) => rng.nextInt(256)));
      final message =
          Uint8List.fromList(List.generate(rng.nextInt(200), (_) => rng.nextInt(256)));
      expect(await ed25519PublicKey(seed),
          await ed25519PublicKey(seed, forceDartFallbackForTest: true),
          reason: 'pubkey $i');
      expect(await ed25519Sign(seed, message),
          await ed25519Sign(seed, message, forceDartFallbackForTest: true),
          reason: 'sign $i');
    }
    // Empty message.
    final seed = Uint8List.fromList(List.generate(32, (i) => 255 - i));
    expect(await ed25519Sign(seed, const []),
        await ed25519Sign(seed, const [], forceDartFallbackForTest: true));
  });

  test('bad seed length throws the Dart error both ways', () async {
    final short = Uint8List(31);
    await expectLater(ed25519PublicKey(short), throwsArgumentError);
    await expectLater(ed25519Sign(short, [1]), throwsArgumentError);
  });
}
