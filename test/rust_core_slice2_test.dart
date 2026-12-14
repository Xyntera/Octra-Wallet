import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/address.dart';
import 'package:ouqro_wallet/circle_server.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/utils/eth_address.dart';
import 'package:ouqro_wallet/wallet.dart';

/// Rust core slice 2 differential tests: EIP-55 + address codec.
///
/// Every case runs through the public Dart API twice — once on the
/// primary path (Rust core when OCTRA_RUST_CORE_LIB points at a
/// built library, Dart fallback otherwise) and once with the Dart
/// fallback forced — and both must agree with the expected value.
/// When the env var is set, the library MUST actually load, so a
/// silent fallback can never mask a broken native path.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  group('EIP-55 classification parity (R-1 semantics unchanged)', () {
    const cases = <String, EthRecipientCheck>{
      // Official EIP-55 vectors.
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed': EthRecipientCheck.valid,
      '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359': EthRecipientCheck.valid,
      '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB': EthRecipientCheck.valid,
      '0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDb': EthRecipientCheck.valid,
      '0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed':
          EthRecipientCheck.unchecksummed,
      '0x5AAEB6053F3E94C9B9A09F33669435E7EF1BEAED':
          EthRecipientCheck.unchecksummed,
      '0x1111111111111111111111111111111111111111':
          EthRecipientCheck.unchecksummed,
      // Single wrong-case letter: hard block.
      '0x5aaeb6053F3E94C9b9A09f33669435E7Ef1BeAed':
          EthRecipientCheck.invalidChecksum,
      '0xD1220A0cf47c7b9be7a2e6ba89f429762e7b9aDB':
          EthRecipientCheck.invalidChecksum,
      // Format failures.
      '': EthRecipientCheck.invalidFormat,
      '0x': EthRecipientCheck.invalidFormat,
      '5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed':
          EthRecipientCheck.invalidFormat,
      '0X5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed':
          EthRecipientCheck.invalidFormat,
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAe':
          EthRecipientCheck.invalidFormat,
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed1':
          EthRecipientCheck.invalidFormat,
      '0xZZAeb6053F3E94C9b9A09f33669435E7Ef1BeAed':
          EthRecipientCheck.invalidFormat,
      // Surrounding whitespace is ignored on both paths.
      '  0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed  ':
          EthRecipientCheck.valid,
      '\t0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed\n':
          EthRecipientCheck.unchecksummed,
      // Interior whitespace / NUL / non-ASCII: never valid, and the
      // C ABI must not truncate its way to a different verdict.
      '0x5aAe b6053F3E94C9b9A09f33669435E7Ef1BeAed':
          EthRecipientCheck.invalidFormat,
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed\x00junk':
          EthRecipientCheck.invalidFormat,
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAeé':
          EthRecipientCheck.invalidFormat,
    };

    test('both paths classify identically', () {
      for (final entry in cases.entries) {
        expect(checkEthRecipient(entry.key), entry.value,
            reason: 'primary: ${entry.key}');
        expect(
            checkEthRecipient(entry.key, forceDartFallbackForTest: true),
            entry.value,
            reason: 'fallback: ${entry.key}');
      }
    });

    test('toChecksumAddress parity incl. failure mode', () {
      const vectors = {
        '0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed':
            '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
        '0xFB6916095CA1DF60BB79CE92CE3EA74C37C5D359':
            '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
        ' 0xdbf03b407c01e7cd3cbea99509d93f8dddc8c6fb ':
            '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
      };
      for (final entry in vectors.entries) {
        expect(toChecksumAddress(entry.key), entry.value);
        expect(toChecksumAddress(entry.key, forceDartFallbackForTest: true),
            entry.value);
      }
      for (final bad in ['0x123', '', 'nope', '0xZZaeb6053f3e94c9b9a09f33669435e7ef1beaed']) {
        expect(() => toChecksumAddress(bad), throwsA(isA<FormatException>()),
            reason: 'primary: $bad');
        expect(
            () => toChecksumAddress(bad, forceDartFallbackForTest: true),
            throwsA(isA<FormatException>()),
            reason: 'fallback: $bad');
      }
    });
  });

  group('base58 codec parity (Dart-exact quirks preserved)', () {
    test('empty input throws FormatException on both paths', () {
      expect(() => base58Encode(Uint8List(0)),
          throwsA(isA<FormatException>()));
      expect(
          () => base58Encode(Uint8List(0), forceDartFallbackForTest: true),
          throwsA(isA<FormatException>()));
    });

    test('all-zero and leading-zero encodings match', () {
      for (final bytes in [
        [0],
        [0, 0, 0],
        [0, 1],
        [0, 0, 255],
        [1],
        [57],
        [58],
        [255, 255],
      ]) {
        final input = Uint8List.fromList(bytes);
        expect(base58Encode(input),
            base58Encode(input, forceDartFallbackForTest: true),
            reason: '$bytes');
      }
      expect(base58Encode(Uint8List.fromList([0, 0, 0])), '');
      expect(base58Encode(Uint8List.fromList([1])), '2');
    });

    test('random inputs encode identically; Rust decode round-trips', () {
      final rng = Random(0x0C7A);
      final native = OctraRustCore.tryLoad();
      for (var i = 0; i < 200; i++) {
        final len = 1 + rng.nextInt(64);
        final bytes =
            Uint8List.fromList(List.generate(len, (_) => rng.nextInt(256)));
        final primary = base58Encode(bytes);
        expect(primary, base58Encode(bytes, forceDartFallbackForTest: true),
            reason: 'len $len');
        if (native != null && primary.isNotEmpty) {
          // Decode is the strict inverse for values the encoder can
          // produce (leading zero bytes are not recoverable — the
          // Dart scheme never encoded them).
          final stripped = bytes.skipWhile((b) => b == 0).toList();
          expect(native.base58Decode(primary), stripped,
              reason: 'round-trip len $len');
        }
      }
      if (native != null) {
        for (final bad in ['0', 'O', 'I', 'l', 'abc0', 'a b']) {
          expect(native.base58Decode(bad), isNull, reason: bad);
        }
      }
    });

    test('addressFromPubkey parity', () async {
      final rng = Random(42);
      for (final len in [0, 1, 32, 33, 64]) {
        final pubkey =
            Uint8List.fromList(List.generate(len, (_) => rng.nextInt(256)));
        final primary = await octraAddressFromPubKey(pubkey);
        final fallback = await octraAddressFromPubKey(pubkey,
            forceDartFallbackForTest: true);
        expect(primary, fallback, reason: 'pubkey len $len');
        expect(primary.startsWith('oct'), isTrue);
      }
    });
  });

  group('circle id validation parity', () {
    const valid = [
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ',
      'octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9',
      'oct11111111111111111111111111111111111111111111',
    ];
    final invalid = <String>[
      '',
      'oct',
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQL', // 43 chars
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJJ', // 45 chars
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQL0', // '0' not base58
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLO', // 'O'
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLI', // 'I'
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLl', // 'l'
      'OCTB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ', // wrong prefix
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ\n', // trailing NL
      ' octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ', // leading space
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ\x00', // NUL
      'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLé', // non-ASCII
      'oct://octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ',
    ];

    test('both paths accept/reject identically', () {
      for (final id in valid) {
        expect(isValidCircleId(id), isTrue, reason: id);
        expect(isValidCircleId(id, forceDartFallbackForTest: true), isTrue,
            reason: id);
      }
      for (final id in invalid) {
        expect(isValidCircleId(id), isFalse, reason: id);
        expect(isValidCircleId(id, forceDartFallbackForTest: true), isFalse,
            reason: id);
      }
    });
  });

  group('plausible address parity', () {
    final cases = <String, bool>{
      'oct${'A' * 37}': true, // 40 chars
      'oct${'A' * 61}': true, // 64 chars
      'oct${'A' * 36}': false, // 39
      'oct${'A' * 62}': false, // 65
      'oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw': true,
      '  oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw  ': true,
      'OCT${'A' * 44}': false,
      'oct${'0' * 44}': true, // charset deliberately not verified
      '': false,
      'oct': false,
      // Non-ASCII: Dart length (UTF-16 units) governs on both paths.
      'oct${'é' * 37}': true,
      'oct${'é' * 62}': false,
    };

    test('both paths agree', () {
      for (final entry in cases.entries) {
        expect(isPlausibleOctraAddress(entry.key), entry.value,
            reason: 'primary: ${entry.key}');
        expect(
            isPlausibleOctraAddress(entry.key,
                forceDartFallbackForTest: true),
            entry.value,
            reason: 'fallback: ${entry.key}');
      }
    });
  });

  group('deriveCircleId', () {
    // Real on-chain cross-check: the source-code circle deployed
    // 2026-12-09 from demo wallet #1 at nonce 4 with the public
    // descriptor body (lab/circle-source-run-summary.json). The
    // node accepted the deploy at this id, so the derivation is
    // proven against the deployed network, not just against Dart.
    const owner = 'oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw';
    const body =
        '{"runtime":"octb","privacy_class":"public","browser_mode":"native_sealed",'
        '"resource_mode":"public_resources","code_b64":null,"policy_hash":null,'
        '"members_root":null,"export_policy":null,'
        '"limits":{"max_stable_bytes":"33554432","max_assets_bytes":"33554432",'
        '"max_inline_value":"65536","max_wasm_bytes":"33554432"}}';
    const onChainId = 'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ';

    test('matches the real on-chain circle id on both paths', () {
      expect(WalletController.circleDeployBody(sealed: false), body);
      expect(WalletController.deriveCircleId(owner, 4, body), onChainId);
      expect(
          WalletController.deriveCircleId(owner, 4, body,
              forceDartFallbackForTest: true),
          onChainId);
    });

    test('randomized differential vs Dart fallback', () {
      final rng = Random(0xC12C1E);
      const alphabet =
          '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
      for (var i = 0; i < 100; i++) {
        final fakeOwner =
            'oct${List.generate(44, (_) => alphabet[rng.nextInt(58)]).join()}';
        final nonce = rng.nextInt(1 << 31);
        final fakeBody = WalletController.circleDeployBody(
            sealed: rng.nextBool());
        expect(
          WalletController.deriveCircleId(fakeOwner, nonce, fakeBody),
          WalletController.deriveCircleId(fakeOwner, nonce, fakeBody,
              forceDartFallbackForTest: true),
          reason: 'case $i nonce $nonce',
        );
      }
      // Edge nonces and a unicode body (UTF-8 framing parity).
      for (final nonce in [0, 1, -1, 1099511627776]) {
        expect(
          WalletController.deriveCircleId(owner, nonce, '{"x":"é"}'),
          WalletController.deriveCircleId(owner, nonce, '{"x":"é"}',
              forceDartFallbackForTest: true),
          reason: 'nonce $nonce',
        );
      }
    });
  });
}
