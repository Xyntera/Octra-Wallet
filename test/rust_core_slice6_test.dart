import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/utils/derivation.dart';

/// Rust core slice 6 differential tests: HD derivation. A
/// mismatch is a different wallet — both paths must agree on
/// every byte, hardened and non-hardened alike.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  void expectKeys(Keys a, Keys b, String reason) {
    expect(a.privateKey, b.privateKey, reason: '$reason privateKey');
    expect(a.chainCode, b.chainCode, reason: '$reason chainCode');
  }

  test('master + child + path parity', () async {
    final seed = Uint8List.fromList(List.generate(64, (i) => i));
    final master = deriveMasterKey(seed);
    expectKeys(master,
        deriveMasterKey(seed, forceDartFallbackForTest: true), 'master');

    for (final index in [0x80000000 + 345, 5, 0, 0x7fffffff, 0xffffffff]) {
      expectKeys(
        await deriveChildKeyEd25519(master, index),
        await deriveChildKeyEd25519(master, index,
            forceDartFallbackForTest: true),
        'child $index',
      );
    }

    final path = [0x80000000 + 345, 0x80000000, 0x80000000 + 2, 7];
    expectKeys(await derivePath(seed, path),
        await derivePath(seed, path, forceDartFallbackForTest: true),
        'path');
    expectKeys(await derivePath(seed, const []),
        await derivePath(seed, const [], forceDartFallbackForTest: true),
        'empty path');
  });

  test('deriveForNetwork parity incl. fixtures', () async {
    final seed = Uint8List.fromList(List.generate(64, (i) => i));
    String hex(List<int> b) =>
        b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    expect(hex(await deriveForNetwork(seed)),
        'a398fa9e72edd56fd399e2ab05f1e11dc0c920b3e4f9d8bd80aa6edf63f15545');
    expect(
        hex(await deriveForNetwork(seed,
            networkType: 1, account: 2, index: 3)),
        '7bf972335a93f9aeebb1f05b642ba8dd3ff5f9410886176e74456137081e90db');

    final rng = Random(42);
    for (var i = 0; i < 20; i++) {
      final s = Uint8List.fromList(
          List.generate(rng.nextBool() ? 64 : 32, (_) => rng.nextInt(256)));
      final args = (
        networkType: rng.nextInt(3),
        network: rng.nextInt(4),
        contract: rng.nextInt(4),
        account: rng.nextInt(10),
        index: rng.nextInt(10),
        token: rng.nextInt(4),
        subnet: rng.nextInt(4),
      );
      expect(
        await deriveForNetwork(s,
            networkType: args.networkType,
            network: args.network,
            contract: args.contract,
            account: args.account,
            index: args.index,
            token: args.token,
            subnet: args.subnet),
        await deriveForNetwork(s,
            networkType: args.networkType,
            network: args.network,
            contract: args.contract,
            account: args.account,
            index: args.index,
            token: args.token,
            subnet: args.subnet,
            forceDartFallbackForTest: true),
        reason: 'random $i',
      );
    }
  });
}
