import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/native/octra_rust_core.dart';
import 'package:ouqro_wallet/wallet.dart';

/// Rust core slice 5 differential tests: tx-building helpers
/// (amount parsing, bridge calldata, fee table, deploy body).
/// Both paths must agree exactly — quirks included.
void main() {
  final libPath = Platform.environment['OCTRA_RUST_CORE_LIB'];
  final rustExpected = libPath != null && libPath.isNotEmpty;
  final controller = WalletController();

  test('rust core loads when OCTRA_RUST_CORE_LIB is set', () {
    if (rustExpected) {
      expect(OctraRustCore.tryLoad(), isNotNull,
          reason: 'load error: ${OctraRustCore.lastLoadError}');
    }
  });

  test('bridge approve calldata parity', () {
    for (final amount in [
      '2',
      '0.000001',
      '1,000.5',
      '0',
      'abc',
      '',
      '-5',
      '999999999999999999999',
      '123456789.123456',
    ]) {
      expect(
        controller.bridgeBackApproveCalldata(amount),
        controller.bridgeBackApproveCalldata(amount,
            forceDartFallbackForTest: true),
        reason: amount,
      );
    }
    expect(
      controller.bridgeBackApproveCalldata('2'),
      '0x095ea7b3000000000000000000000000e7ed69b852fd2a1406080b26a37e8e04e7da4cae'
      '00000000000000000000000000000000000000000000000000000000001e8480',
    );
  });

  test('bridge burn calldata parity', () {
    const recip = 'oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw';
    for (final (r, amount) in [
      (recip, '2'),
      ('octABC', '0.000001'),
      ('', '2'),
      ('octABC', '0'),
      (' octABC ', '1.5'),
      ('octéABC', '1.5'), // non-ASCII: Dart path both ways
      (recip, '999999999999999999999'),
    ]) {
      expect(
        controller.bridgeBackBurnCalldata(r, amount),
        controller.bridgeBackBurnCalldata(r, amount,
            forceDartFallbackForTest: true),
        reason: '$r $amount',
      );
    }
    expect(
      controller.bridgeBackBurnCalldata(recip, '2'),
      '0xe3e3aed0'
      '0000000000000000000000000000000000000000000000000000000000000040'
      '00000000000000000000000000000000000000000000000000000000001e8480'
      '000000000000000000000000000000000000000000000000000000000000002f'
      '6f637434584a7042676955593835383966446a74524374696561705a5232566862'
      '61585850796b706e3465785558770000000000000000000000000000000000',
    );
  });

  test('parseUnits quirk table via binding (when loaded)', () {
    final native = OctraRustCore.tryLoad();
    if (native == null) return;
    final cases = <String, String?>{
      '1': '1000000',
      '1.5': '1500000',
      '0.0000001': '0',
      '1,000.5': '1000500000',
      '.5': '500000',
      '5.': '5000000',
      '1.2.3': null,
      '-5': null,
      '': null,
      'abc': null,
      '00012.3400': '12340000',
      '1e3': '13000000',
      '+5': '5000000',
      ' 2.25 ': '2250000',
      '١٢٣': null,
      '1_000': '1000000000',
    };
    for (final entry in cases.entries) {
      expect(native.parseUnits(entry.key, 6), entry.value,
          reason: entry.key);
    }
    expect(native.parseUnits('1.5', 18), '1500000000000000000');
    expect(native.parseUnits('1.5', 0), '1');
  });

  test('fee table + deploy body parity', () {
    for (final size in [
      0, 4096, 4097, 16384, 32768, 131072, 524288, 524289, 2097151,
      2097152, 2097153, 8388608, 8388609, 33554432,
    ]) {
      expect(
        WalletController.circleAssetFeeOu(size),
        WalletController.circleAssetFeeOu(size,
            forceDartFallbackForTest: true),
        reason: 'size $size',
      );
    }
    for (final size in [0, 1, 1023, 1024, 1025, 65536, 1000000]) {
      expect(
        WalletController.programDeployBaseOu(size),
        WalletController.programDeployBaseOu(size,
            forceDartFallbackForTest: true),
        reason: 'payload $size',
      );
    }
    for (final sealed in [false, true]) {
      expect(
        WalletController.circleDeployBody(sealed: sealed),
        WalletController.circleDeployBody(
            sealed: sealed, forceDartFallbackForTest: true),
        reason: 'sealed=$sealed',
      );
    }
  });
}
