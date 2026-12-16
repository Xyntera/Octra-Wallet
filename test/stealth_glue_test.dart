import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/utils/stealth.dart';

/// PVAC glue plan item 2 differential tests: stealth glue
/// (view keypair, send fields, scan) in Rust vs the Dart
/// fallback, both pinned to C++-generated fixtures from the
/// vendored webcli stealth.hpp stack (same constants as the
/// crate's tests/stealth_vectors.rs).
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  Uint8List unhex(String s) => Uint8List.fromList([
        for (var i = 0; i < s.length; i += 2)
          int.parse(s.substring(i, i + 2), radix: 16),
      ]);
  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  // C++ fixture inputs/outputs.
  final ephSk = unhex(
      '090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728');
  final recipientSeed = unhex(
      '6465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f80818283');
  final recipientEdPub = unhex(
      '0bbc346a57667c380120bd9c7fd7e51d2c5fdfea37cd2f5bf405b2c6bf6f2d78');
  final blinding = unhex(
      '0708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20212223242526');
  const addr = 'octTestRecipientAddress1111111111111111111';
  final nonce = Uint8List.fromList(List.generate(12, (i) => i));

  for (final forceDart in [false, true]) {
    final label = forceDart ? 'dart fallback' : 'rust-or-dart';

    test('view keypair matches C++ fixture ($label)', () async {
      final (sk, pk) = await stealthViewKeypair(recipientSeed,
          forceDartFallbackForTest: forceDart);
      expect(hex(sk),
          '6846779755e884ab17637435bac06937155ff978cb2d2081030147535989f97d');
      expect(hex(pk),
          '5bccd484527714f28eb6b6fa9e43feabae73eab192aef1e7d59d2111343d7b70');
    });

    test('send fields match C++ fixture ($label)', () async {
      final (ephPub, tag, claimPub, encAmount) = await stealthSendFields(
        ephemeralSk: ephSk,
        recipientEdPub: recipientEdPub,
        recipientAddr: addr,
        amount: 777,
        blinding: blinding,
        nonce: nonce,
        forceDartFallbackForTest: forceDart,
      );
      expect(hex(ephPub),
          '808be2169ea81b45e407e79ce4e092add24a9fc6ec23843317cac34215f11822');
      expect(hex(tag), '07b35c6e0e11c53316b4f2a93df00467');
      expect(hex(claimPub),
          '0865be802c845e9bcf48247f0da835bdab1d4962552cb152d2e38582afd78349');
      expect(encAmount.length, 68);
      expect(encAmount.sublist(0, 12), nonce);

      // Scan as the recipient finds it with the C++ claim secret.
      final (viewSk, _) = await stealthViewKeypair(recipientSeed,
          forceDartFallbackForTest: forceDart);
      final scanned = await stealthScanOne(
        viewSk: viewSk,
        ephPub: ephPub,
        stealthTag: tag,
        encAmount: encAmount,
        forceDartFallbackForTest: forceDart,
      );
      expect(scanned, isNotNull);
      expect(scanned!.$1, 777);
      expect(scanned.$2, blinding);
      expect(hex(scanned.$3),
          'bb1251fc549d8d333071dfc88b5f6fe31a54d0586f3ea36a34446cde3b45a641');
    });

    test('decrypts C++ enc_amount blob ($label)', () async {
      // C++ encrypt_stealth_amount output (random nonce) for the
      // fixture shared secret; scanning must recover 777.
      final encAmount = base64Decode(
          'bX9zOULkxljDAIX60trSwTCtZyCuRNjZgRW9Ue7hqZ/7z5KyBEVNpgFldQmUfDcGY3tSbHTvmgc08Hek+T/E7R/5FZw=');
      final (viewSk, _) = await stealthViewKeypair(recipientSeed,
          forceDartFallbackForTest: forceDart);
      final scanned = await stealthScanOne(
        viewSk: viewSk,
        ephPub: unhex(
            '808be2169ea81b45e407e79ce4e092add24a9fc6ec23843317cac34215f11822'),
        stealthTag: unhex('07b35c6e0e11c53316b4f2a93df00467'),
        encAmount: encAmount,
        forceDartFallbackForTest: forceDart,
      );
      expect(scanned?.$1, 777);
      expect(scanned?.$2, blinding);
    });

    test('rejects invalid recipient key ($label)', () async {
      final bad = Uint8List(32)..[0] = 2; // y=2, not on curve
      await expectLater(
        stealthSendFields(
          ephemeralSk: ephSk,
          recipientEdPub: bad,
          recipientAddr: addr,
          amount: 1,
          blinding: blinding,
          nonce: nonce,
          forceDartFallbackForTest: forceDart,
        ),
        throwsA(isA<StealthException>().having((e) => e.message,
            'message', 'ed25519 to x25519 conversion failed')),
      );
    });

    test('scan skips low-order and non-matching outputs ($label)',
        () async {
      final (viewSk, _) = await stealthViewKeypair(recipientSeed,
          forceDartFallbackForTest: forceDart);
      expect(
        await stealthScanOne(
          viewSk: viewSk,
          ephPub: Uint8List(32), // low-order u=0
          stealthTag: unhex('07b35c6e0e11c53316b4f2a93df00467'),
          encAmount: Uint8List(68),
          forceDartFallbackForTest: forceDart,
        ),
        isNull,
      );
      expect(
        await stealthScanOne(
          viewSk: viewSk,
          ephPub: unhex(
              '808be2169ea81b45e407e79ce4e092add24a9fc6ec23843317cac34215f11822'),
          stealthTag: Uint8List(16),
          encAmount: Uint8List(68),
          forceDartFallbackForTest: forceDart,
        ),
        isNull,
      );
    });
  }

  test('rust vs dart parity on random inputs', () async {
    if (!rustExpected) return;
    final rng = Random(11);
    Uint8List rand(int n) =>
        Uint8List.fromList(List.generate(n, (_) => rng.nextInt(256)));
    for (var i = 0; i < 10; i++) {
      final seed = rand(32);
      final rustView = await stealthViewKeypair(seed);
      final dartView =
          await stealthViewKeypair(seed, forceDartFallbackForTest: true);
      expect(rustView.$1, dartView.$1, reason: 'view sk $i');
      expect(rustView.$2, dartView.$2, reason: 'view pk $i');

      // Recipient = the view owner's own Ed25519 key is not
      // available here; use the fixture recipient with random
      // ephemeral/amount/blinding/nonce instead.
      final args = (
        ephemeralSk: rand(32),
        amount: rng.nextInt(1 << 31) * 512 + rng.nextInt(512),
        blinding: rand(32),
        nonce: rand(12),
      );
      final rustFields = await stealthSendFields(
        ephemeralSk: args.ephemeralSk,
        recipientEdPub: recipientEdPub,
        recipientAddr: addr,
        amount: args.amount,
        blinding: args.blinding,
        nonce: args.nonce,
      );
      final dartFields = await stealthSendFields(
        ephemeralSk: args.ephemeralSk,
        recipientEdPub: recipientEdPub,
        recipientAddr: addr,
        amount: args.amount,
        blinding: args.blinding,
        nonce: args.nonce,
        forceDartFallbackForTest: true,
      );
      expect(rustFields.$1, dartFields.$1, reason: 'eph pub $i');
      expect(rustFields.$2, dartFields.$2, reason: 'tag $i');
      expect(rustFields.$3, dartFields.$3, reason: 'claim pub $i');
      expect(rustFields.$4, dartFields.$4, reason: 'enc amount $i');
    }
  });
}
