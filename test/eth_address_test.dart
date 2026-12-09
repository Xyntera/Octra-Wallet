import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/utils/eth_address.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('keccak256', () {
    test('empty input matches the canonical Keccak-256 digest', () {
      expect(_hex(keccak256(const [])),
          'c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470');
    });

    test('"abc" matches the canonical Keccak-256 digest', () {
      expect(_hex(keccak256(utf8.encode('abc'))),
          '4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45');
    });

    test('multi-block input (>136 bytes) is deterministic and full-length',
        () {
      // Exercises the absorb loop past one rate block. (Digest
      // correctness itself is pinned by the canonical vectors above
      // and the EIP-55 vectors below; EIP-55 only ever hashes the
      // 40-char address string.)
      final input = List<int>.filled(200, 0x61);
      final a = keccak256(input);
      final b = keccak256(List<int>.from(input));
      expect(a.length, 32);
      expect(a, b);
      expect(a, isNot(keccak256(List<int>.filled(136, 0x61))));
    });
  });

  group('EIP-55 (official test vectors from the EIP)', () {
    const checksummed = [
      '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
      '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
      '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
      '0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDb',
    ];
    const allLower = [
      '0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed',
      '0xfb6916095ca1df60bb79ce92ce3ea74c37c5d359',
      '0xdbf03b407c01e7cd3cbea99509d93f8dddc8c6fb',
      '0xd1220a0cf47c7b9be7a2e6ba89f429762e7b9adb',
    ];
    const allUpper = [
      '0x5AAEB6053F3E94C9B9A09F33669435E7EF1BEAED',
      '0xFB6916095CA1DF60BB79CE92CE3EA74C37C5D359',
      '0xDBF03B407C01E7CD3CBEA99509D93F8DDDC8C6FB',
      '0xD1220A0CF47C7B9BE7A2E6BA89F429762E7B9ADB',
    ];

    test('checksummed vectors verify and round-trip', () {
      for (var i = 0; i < checksummed.length; i++) {
        expect(checkEthRecipient(checksummed[i]), EthRecipientCheck.valid,
            reason: checksummed[i]);
        expect(toChecksumAddress(allLower[i]), checksummed[i]);
        expect(toChecksumAddress(allUpper[i]), checksummed[i]);
        expect(toChecksumAddress(checksummed[i]), checksummed[i]);
      }
    });

    test('all-lowercase and all-uppercase spellings are unchecksummed', () {
      for (final addr in [...allLower, ...allUpper]) {
        expect(checkEthRecipient(addr), EthRecipientCheck.unchecksummed,
            reason: addr);
      }
    });

    test('a single wrong-case letter fails the checksum', () {
      // The first vector with its first checksum letter flipped.
      expect(
          checkEthRecipient('0x5aaeb6053F3E94C9b9A09f33669435E7Ef1BeAed'),
          EthRecipientCheck.invalidChecksum);
      expect(
          checkEthRecipient('0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDB'),
          EthRecipientCheck.invalidChecksum);
    });

    test('malformed input is invalidFormat', () {
      for (final addr in [
        '',
        '0x',
        '5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed', // no 0x
        '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAe', // 39 hex
        '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed1', // 41 hex
        '0xZZAeb6053F3E94C9b9A09f33669435E7Ef1BeAed', // non-hex
      ]) {
        expect(checkEthRecipient(addr), EthRecipientCheck.invalidFormat,
            reason: addr);
      }
      expect(() => toChecksumAddress('0x123'),
          throwsA(isA<FormatException>()));
    });

    test('an all-digit address carries no checksum', () {
      expect(checkEthRecipient('0x1111111111111111111111111111111111111111'),
          EthRecipientCheck.unchecksummed);
    });
  });
}
