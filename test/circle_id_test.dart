import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/wallet.dart';

/// The expected values come from an independent implementation of
/// webcli's deploy derivation (main.cpp: payload hash over the
/// descriptor JSON, seed from owner + nonce + payload hash, circle
/// id = "oct" + base58(seed)[0..44]).
void main() {
  const owner = 'octAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

  test('deploy body matches webcli byte shape', () {
    expect(
      WalletController.circleDeployBody(sealed: false),
      '{"runtime":"octb","privacy_class":"public","browser_mode":"native_sealed",'
      '"resource_mode":"public_resources","code_b64":null,"policy_hash":null,'
      '"members_root":null,"export_policy":null,'
      '"limits":{"max_stable_bytes":"33554432","max_assets_bytes":"33554432",'
      '"max_inline_value":"65536","max_wasm_bytes":"33554432"}}',
    );
  });

  test('deriveCircleId matches the independent implementation', () {
    expect(
      WalletController.deriveCircleId(
          owner, 7, WalletController.circleDeployBody(sealed: false)),
      'oct98TYd1BwjwMokXqcfaBA8oB2GSqcQxiu3o7pbrbiQnCJ',
    );
    expect(
      WalletController.deriveCircleId(
          owner, 7, WalletController.circleDeployBody(sealed: true)),
      'oct26ELWRh3a8aPN4Ayro4JWZKSjEP5VYXmx9kWYEzJgJrX',
    );
  });

  test('asset fee table matches webcli', () {
    expect(WalletController.circleAssetFeeOu(4096), 5000);
    expect(WalletController.circleAssetFeeOu(4097), 10000);
    expect(WalletController.circleAssetFeeOu(100000), 40000);
    expect(WalletController.circleAssetFeeOu(3000000), 320000);
  });

  // Wave-6 live evidence against the deployed node: a put of
  // exactly 2 MiB is rejected at 160000 ou with code 113
  // "fee too low (min: 320000)" — the node's 160000 tier is
  // strict (< 2 MiB), unlike webcli's <= table.
  test('asset fee at the 2 MiB boundary matches the deployed node', () {
    expect(WalletController.circleAssetFeeOu(2097151), 160000);
    expect(WalletController.circleAssetFeeOu(2097152), 320000);
    expect(WalletController.circleAssetFeeOu(2097153), 320000);
  });

  test('upload chunk size stays under the 2 MiB fee boundary', () {
    expect(WalletController.circleAssetChunkBytes,
        lessThan(WalletController.circleAssetDirectMaxBytes));
    expect(
        WalletController.circleAssetFeeOu(
            WalletController.circleAssetChunkBytes),
        160000);
  });
}
