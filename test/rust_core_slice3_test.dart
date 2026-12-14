@Timeout(Duration(minutes: 3))
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/utils/circle_sealed.dart';

/// Rust core slice 3 differential tests: sealed-circle crypto.
///
/// Both paths (Rust primary when OCTRA_RUST_CORE_LIB points at a
/// built library, Dart fallback forced) must produce mutually
/// decryptable envelopes, identical digests/resource keys, and
/// identical failure behaviour. The fixed-nonce test proves
/// byte-identical envelopes through the Dart API.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;
  const circleId = 'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ';
  const keyId = 'key-1';
  const passphrase = 'correct horse battery staple';

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  test('resource key parity incl. path normalization', () {
    for (final path in [
      '',
      '   ',
      '/index.html',
      'index.html',
      '/a/b c.html',
      'rel/path?x=1',
      '/ünïcode/ページ.html',
      '/trailing ',
    ]) {
      expect(circleResourceKey(circleId, path),
          circleResourceKey(circleId, path, forceDartFallbackForTest: true),
          reason: path);
    }
  });

  test('fixed-nonce envelope is byte-identical through the Dart API',
      () async {
    final native = OctraRustCore.tryLoad();
    if (native == null) {
      // Without the library there is no native path to compare;
      // the env-set guard above fails the run if it should exist.
      return;
    }
    final plaintext = utf8.encode('Sealed by Rust, opened by Dart.');
    final nonce = Uint8List.fromList(List.generate(12, (i) => i * 7 % 256));
    final padding = Uint8List.fromList(List.generate(100, (i) => 255 - i));

    final rust = native.sealedSealWithNonceAndPaddingForTest(
      circleId: circleId,
      keyId: keyId,
      passphrase: passphrase,
      plaintext: plaintext,
      nonce: nonce,
      padding: padding,
    );

    // Independent Dart construction of the same envelope.
    final keyBytes =
        await deriveSealedReadKeyBytes(circleId, keyId, passphrase);
    final frame = BytesBuilder(copy: false)
      ..add((ByteData(4)..setUint32(0, plaintext.length)).buffer.asUint8List())
      ..add(plaintext)
      ..add(padding);
    final aes = AesGcm.with256bits();
    final box = await aes.encrypt(
      frame.toBytes(),
      secretKey: await aes.newSecretKeyFromBytes(keyBytes),
      nonce: nonce,
    );
    final envelope = BytesBuilder(copy: false)
      ..add(ascii.encode('OCRS1'))
      ..add(nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    expect(rust.ciphertextB64, base64Encode(envelope.toBytes()));

    // The keyed digest is deterministic: it must equal the Dart
    // encrypt path's digest for the same inputs.
    final dart = await encryptSealedAsset(
      circleId: circleId,
      keyId: keyId,
      passphrase: passphrase,
      plaintext: plaintext,
      forceDartFallbackForTest: true,
    );
    expect(rust.plaintextHash, dart.plaintextHash);
  });

  test('cross-decrypt both directions, padding classes, sizes', () async {
    for (final (size, paddingClass) in [
      (0, '4k'),
      (100, '16k'),
      (5000, '4k'),
      (20000, '128k'),
      (300, 'none'),
    ]) {
      final plaintext =
          Uint8List.fromList(List.generate(size, (i) => (i * 13 + 5) % 256));
      // Primary encrypt -> fallback decrypt, and vice versa.
      final sealedPrimary = await encryptSealedAsset(
        circleId: circleId,
        keyId: keyId,
        passphrase: passphrase,
        plaintext: plaintext,
        paddingClass: paddingClass,
      );
      final sealedFallback = await encryptSealedAsset(
        circleId: circleId,
        keyId: keyId,
        passphrase: passphrase,
        plaintext: plaintext,
        paddingClass: paddingClass,
        forceDartFallbackForTest: true,
      );
      // Digests are deterministic and must match across paths.
      expect(sealedPrimary.plaintextHash, sealedFallback.plaintextHash,
          reason: 'size $size $paddingClass');
      // Envelope lengths match (same framing/padding arithmetic).
      expect(base64Decode(sealedPrimary.ciphertextB64).length,
          base64Decode(sealedFallback.ciphertextB64).length,
          reason: 'size $size $paddingClass');

      Map<String, dynamic> assetOf(
              ({String ciphertextB64, String plaintextHash}) s) =>
          {
            'key_id': keyId,
            'ciphertext_b64': s.ciphertextB64,
            'plaintext_hash': s.plaintextHash,
          };
      expect(
        await decryptSealedAsset(
            circleId: circleId,
            asset: assetOf(sealedPrimary),
            passphrase: passphrase,
            forceDartFallbackForTest: true),
        plaintext,
        reason: 'primary->fallback size $size $paddingClass',
      );
      expect(
        await decryptSealedAsset(
            circleId: circleId,
            asset: assetOf(sealedFallback),
            passphrase: passphrase),
        plaintext,
        reason: 'fallback->primary size $size $paddingClass',
      );
    }
  });

  test('failure behaviour identical on both paths', () async {
    final plaintext = utf8.encode('secret page');
    final sealed = await encryptSealedAsset(
      circleId: circleId,
      keyId: keyId,
      passphrase: passphrase,
      plaintext: plaintext,
      forceDartFallbackForTest: true,
    );
    Map<String, dynamic> asset(
            {String? b64, String? hash, String? key = keyId}) =>
        {
          'key_id': key,
          'ciphertext_b64': b64 ?? sealed.ciphertextB64,
          'plaintext_hash': hash ?? sealed.plaintextHash,
        };

    Future<void> expectBothThrow(
        Map<String, dynamic> a, String pass, String messagePart) async {
      for (final force in [false, true]) {
        await expectLater(
          decryptSealedAsset(
              circleId: circleId,
              asset: a,
              passphrase: pass,
              forceDartFallbackForTest: force),
          throwsA(isA<FormatException>()
              .having((e) => e.message, 'message', contains(messagePart))),
          reason: 'force=$force',
        );
      }
    }

    // Wrong passphrase.
    await expectBothThrow(
        asset(), 'wrong passphrase', 'passphrase may be wrong');
    // Tampered ciphertext (flip a byte past the header).
    final envelope = base64Decode(sealed.ciphertextB64);
    envelope[20] ^= 0xFF;
    await expectBothThrow(asset(b64: base64Encode(envelope)), passphrase,
        'passphrase may be wrong');
    // Bad magic / truncated envelope.
    await expectBothThrow(
        asset(b64: base64Encode(utf8.encode('NOPE!....................'))),
        passphrase,
        'Invalid sealed envelope');
    // Incomplete metadata.
    await expectBothThrow(
        asset(hash: 'xyz'), passphrase, 'metadata is incomplete');
    await expectBothThrow(
        asset(key: ''), passphrase, 'metadata is incomplete');
    // Integrity: valid envelope, wrong (well-formed) hash.
    await expectBothThrow(asset(hash: '0' * 64), passphrase,
        'failed its integrity check');
    // Invalid base64: FormatException on both paths (message is
    // the Dart decoder's on both, by construction).
    for (final force in [false, true]) {
      await expectLater(
        decryptSealedAsset(
            circleId: circleId,
            asset: asset(b64: '!!!not-base64!!!'),
            passphrase: passphrase,
            forceDartFallbackForTest: force),
        throwsA(isA<FormatException>()),
        reason: 'force=$force',
      );
    }
  });

  test('plain SHA-256 and unescaped-DEL digests accepted both paths',
      () async {
    final plaintext = utf8.encode('digest shapes');
    final sealed = await encryptSealedAsset(
      circleId: circleId,
      keyId: keyId,
      passphrase: passphrase,
      plaintext: plaintext,
      forceDartFallbackForTest: true,
    );
    // Plain SHA-256 plaintext_hash (webcli accepts both shapes).
    final plainAsset = {
      'key_id': keyId,
      'ciphertext_b64': sealed.ciphertextB64,
      'plaintext_hash': crypto.sha256.convert(plaintext).toString(),
    };
    for (final force in [false, true]) {
      expect(
        await decryptSealedAsset(
            circleId: circleId,
            asset: plainAsset,
            passphrase: passphrase,
            forceDartFallbackForTest: force),
        plaintext,
        reason: 'plain sha force=$force',
      );
    }

    // Keyed digest with the unescaped-DEL salt shape, key id
    // containing a DEL character.
    const delKeyId = 'key\x7f1';
    final sealedDel = await encryptSealedAsset(
      circleId: circleId,
      keyId: delKeyId,
      passphrase: passphrase,
      plaintext: plaintext,
      forceDartFallbackForTest: true,
    );
    final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: kSealedPbkdf2Iterations,
        bits: 256);
    final digestKey = await kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: utf8.encode(sealedDigestSalt(circleId, delKeyId,
          escapeDel: false)),
    );
    final mac = await Hmac.sha256().calculateMac(plaintext,
        secretKey: SecretKey(await digestKey.extractBytes()));
    final unescapedHash =
        mac.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final delAsset = {
      'key_id': delKeyId,
      'ciphertext_b64': sealedDel.ciphertextB64,
      'plaintext_hash': unescapedHash,
    };
    for (final force in [false, true]) {
      expect(
        await decryptSealedAsset(
            circleId: circleId,
            asset: delAsset,
            passphrase: passphrase,
            forceDartFallbackForTest: force),
        plaintext,
        reason: 'unescaped DEL force=$force',
      );
    }
  });
}
