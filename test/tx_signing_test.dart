import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/tx_signing.dart';
import 'package:ouqro_wallet/utils/ed25519.dart';

/// Domain-separated transaction signing (webcli 0.07.00 sync).
///
/// Byte/signature vectors were generated 2026-12-20 by compiling
/// upstream octra-labs/webcli @ 8788a535 `lib/tx_signing.hpp`
/// headlessly and running `tx_signing_bytes` / `signing_json` /
/// `ed25519_sign_detached` on fixed inputs: seed bytes 1..32
/// (pubkey ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=, address
/// oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB), to
/// oct111...111, amount/ou 1000, nonce 7, timestamp 1766000000.25.
/// Runtime-report fixtures are trimmed from live read-only probes
/// the same day: mainnet reports tx_signing opening/octra-mainnet,
/// devnet reports its chain id and no tx_signing.
void main() {
  String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  // (name, chain, domain, op, canonicalJson, signingBytesHex,
  //  openingSigB64, historicalSigB64)
  const vectors =
      <(String, String, String, String, String, String, String, String)>[
    (
      'mainnet_standard',
      'octra-mainnet',
      'octra-mainnet',
      'standard',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"standard"}',
      '000000196f637472613a7472616e73616374696f6e3a6e6574776f726b0000000d6f637472612d6d61696e6e6574000000c77b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a227374616e64617264227d',
      'PjLwdRV2AoX6nQZc0WbHcvLX9Xce+Gj5mqxKYJ26Y3CUfKHuUFvMFzHybI7B8LzNwvb7jk6awGQeeXVzk5jdAQ==',
      'MCICGHdFihcSCoztDFj++4KrWiiirDElCFAWMwgQN0oC9NVzDbHkD1ErHHMwvO/JSzsSGChB0yvywOV2ZkE5Bg=='
    ),
    (
      'mainnet_call',
      'octra-mainnet',
      'octra-mainnet',
      'call',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"call","message":"{\\"method\\":\\"ping\\"}"}',
      '000000196f637472613a7472616e73616374696f6e3a70726f6772616d0000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e6574000000e57b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a2263616c6c222c226d657373616765223a227b5c226d6574686f645c223a5c2270696e675c227d227d',
      'grtAVO8scJzhKADm82yKFyMOKCmr3jNjZMksRpXeCxIf5M9A682zwd6HfrI0c5yv7BCKzkYUBTXV5V2Z9LZaDg==',
      'Ia77RSc5EJQLB9W1ALMqpIUHbvQuQOWDJjaJ4QAHyHgFLVuzpNhNbXphBK/jAXFJ7K2ZZJwqb9WE3JwLSDJmCQ=='
    ),
    (
      'mainnet_program_exec',
      'octra-mainnet',
      'octra-mainnet',
      'program_exec',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"program_exec","encrypted_data":"aGVsbG8="}',
      '000000196f637472613a7472616e73616374696f6e3a70726f6772616d0000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e6574000000e77b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a2270726f6772616d5f65786563222c22656e637279707465645f64617461223a22614756736247383d227d',
      'QdHxD2oRoBiRSTokGa04/zrr9MYb9ADSajjAssQCkeKaW1IYpQL7y6yT9aChPbD+n3NSe6Zn0dQLGR3y9582DQ==',
      '6zMnPOEj8A9X4u3A0UljCaALtm1xCCGJeWzdC66bPLH88wAbnC8SKXNXPZrZFP1YpV705Dwat3kioqgIQ2cDCQ=='
    ),
    (
      'mainnet_deploy_circle',
      'octra-mainnet',
      'octra-mainnet',
      'deploy_circle',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"deploy_circle","encrypted_data":"e30="}',
      '000000186f637472613a7472616e73616374696f6e3a636972636c650000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e6574000000e47b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a226465706c6f795f636972636c65222c22656e637279707465645f64617461223a226533303d227d',
      'R/16WjCZsn5y/EnHDaDpqMZI3leeOxo4yxwXJ30F9V4YE9dQibosQ1AaGaXx9XvJs/u9ML6epqIGjtFzKegyCg==',
      '7UtStHxziHZau0s2SeE/F1JbtWdquHOLl/uSJ4/SU459DEiGVVQmlnBjeC/pSV1n3yKWxINACTN8+HcBQ7hWBA=='
    ),
    (
      'mainnet_circle_asset_put',
      'octra-mainnet',
      'octra-mainnet',
      'circle_asset_put',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"circle_asset_put","encrypted_data":"e30=","message":"{\\"path\\":\\"index.html\\"}"}',
      '000000186f637472613a7472616e73616374696f6e3a636972636c650000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e65740000010d7b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a22636972636c655f61737365745f707574222c22656e637279707465645f64617461223a226533303d222c226d657373616765223a227b5c22706174685c223a5c22696e6465782e68746d6c5c227d227d',
      'q7v4SurTzmPKv90FC6j0IMmPjzYISpgGIk2rstafxwirEcAENrRiU5Hv5Pt0GBfxTi0u1MWZXcjyHOhrxNp5Bw==',
      'fyHtWiv6xKyBMlw7UumcY7vEn8Jn/4sNB55B/1fxMMiC759EHGYg7KP7Gs7O/N6JunFLYaPTz03g1OYMNGODDA=='
    ),
    (
      'mainnet_stealth',
      'octra-mainnet',
      'octra-mainnet',
      'stealth',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"stealth","encrypted_data":"c3RlYWx0aA=="}',
      '000000196f637472613a7472616e73616374696f6e3a737465616c74680000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e6574000000e67b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a22737465616c7468222c22656e637279707465645f64617461223a226333526c5957783061413d3d227d',
      'nG+Iro7GJtwYZ0r2H1mqOvNltvGo9Dg/0eA3SHN5cx76b5Trp/bUSNR8/v3xZN7ZW1e/O8KJthLpL+miaNqdAQ==',
      'JvXM8xSugsv3CnoPSshnkZwsRHk9UqmhncPWEiPzYkV2DsK3wrXTUgJJnGyKAptS54tBFfV+6i3o/qbGR2TxDw=='
    ),
    (
      'mainnet_claim',
      'octra-mainnet',
      'octra-mainnet',
      'claim',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"claim","encrypted_data":"Y2xhaW0="}',
      '000000176f637472613a7472616e73616374696f6e3a636c61696d0000000d6f637472612d6d61696e6e65740000000d6f637472612d6d61696e6e6574000000e07b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a22636c61696d222c22656e637279707465645f64617461223a22593278686157303d227d',
      'laUAca/0NxSjMYwJGK0erUvVm+Mn0ikTWcE0GZIaRr5GMowgc3QLi5W5GoHVSy4ceg8B0ZFSSQl5Ms30jMZRDQ==',
      'aGh5etonnBY/gPRGotIk3ssedErKQZ9nowEfQFcmxTeeTiTtICZ+X2iZT1QZUJSJ4JGuaolN/4KqYQ09U0F+Bw=='
    ),
    (
      'mainnet_key_switch',
      'octra-mainnet',
      'octra-mainnet',
      'key_switch',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"key_switch","encrypted_data":"a2V5"}',
      '000000196f637472613a7472616e73616374696f6e3a6e6574776f726b0000000d6f637472612d6d61696e6e6574000000e17b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a226b65795f737769746368222c22656e637279707465645f64617461223a2261325635227d',
      'ZdYhdDRvo6g4zgJCUeNMwOdj2bE33BkGqXXTxyooG8bNQw1JBPm77bJLrZB5AusXFcQZGaT20OCJFwTp905gDA==',
      'Ey/MeKs7nIxBdR/XqqU73wjbx9cIbf3JsUmB7ufFa5jfDg7H16UcI7Z99uPhSCJzH3Ph2K6Q8c1indWlIjVpCg=='
    ),
    (
      'mainnet_encrypt',
      'octra-mainnet',
      'octra-mainnet',
      'encrypt',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"encrypt","encrypted_data":"ZW5j"}',
      '000000196f637472613a7472616e73616374696f6e3a6e6574776f726b0000000d6f637472612d6d61696e6e6574000000de7b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a22656e6372797074222c22656e637279707465645f64617461223a225a57356a227d',
      'igYr8YSVnrF4BmETXQP+b8Z9rhdTO3e67VwVXbG74vkP2ShJ77pcXAxiouzn7G9waF69mmHIbdydk+Jhf3eMCg==',
      'rxthH1YeHSLxYueFuvfnGW3oBhgvMR3QcAR42EkfeIVujofhRDKcv5VvcvZgsHhzBUYQ+VKOrdWo6YDj7KCjAw=='
    ),
    (
      'devnet_standard',
      'octra-devnet-9871-cluster',
      'octra-devnet-9871-cluster',
      'standard',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"standard","message":"hello"}',
      '000000196f637472613a7472616e73616374696f6e3a6e6574776f726b000000196f637472612d6465766e65742d393837312d636c7573746572000000d97b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a227374616e64617264222c226d657373616765223a2268656c6c6f227d',
      '4VwLbIu6VwTSxXPJJTK3+SH/u0AFeaL2Pcr/EO26QK3sUUYefCKqZtT0P5ifMiczTPlhO1647bY5241SY7EHAQ==',
      'Kj5yy5O/KMW2tHsBYCTYmu0oy98TTsnCx9XW0PCDFE+tEvsBLcu7ciE2kJ8An2GlP03jyZXPfLFRizSr9cZWBg=='
    ),
    (
      'scope_standard',
      'octra-mainnet',
      'other-domain',
      'standard',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"standard"}',
      '000000176f637472613a7472616e73616374696f6e3a73636f70650000000d6f637472612d6d61696e6e65740000000c6f746865722d646f6d61696e000000c77b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a227374616e64617264227d',
      'gpqSXR7rXKisx/zrBG88Jwir33algAKmABgFKWT5OTpURhhq4qsjFj2CYRwj5osch13aRzZ6pIypjztvW0FsCQ==',
      'MCICGHdFihcSCoztDFj++4KrWiiirDElCFAWMwgQN0oC9NVzDbHkD1ErHHMwvO/JSzsSGChB0yvywOV2ZkE5Bg=='
    ),
    (
      'empty_op',
      'octra-mainnet',
      'octra-mainnet',
      '',
      '{"from":"oct7r3ANFFNoFyQJAtiK7JdF65mT62dXLPas7d1CEDmNvEB","to_":"oct11111111111111111111111111111111111111111111","amount":"1000","nonce":7,"ou":"1000","timestamp":1766000000.25,"op_type":"standard"}',
      '000000196f637472613a7472616e73616374696f6e3a6e6574776f726b0000000d6f637472612d6d61696e6e6574000000c77b2266726f6d223a226f6374377233414e46464e6f4679514a4174694b374a644636356d54363264584c5061733764314345446d4e764542222c22746f5f223a226f63743131313131313131313131313131313131313131313131313131313131313131313131313131313131313131222c22616d6f756e74223a2231303030222c226e6f6e6365223a372c226f75223a2231303030222c2274696d657374616d70223a313736363030303030302e32352c226f705f74797065223a227374616e64617264227d',
      'PjLwdRV2AoX6nQZc0WbHcvLX9Xce+Gj5mqxKYJ26Y3CUfKHuUFvMFzHybI7B8LzNwvb7jk6awGQeeXVzk5jdAQ==',
      'MCICGHdFihcSCoztDFj++4KrWiiirDElCFAWMwgQN0oC9NVzDbHkD1ErHHMwvO/JSzsSGChB0yvywOV2ZkE5Bg=='
    ),
  ];

  final seed = Uint8List.fromList(List.generate(32, (i) => i + 1));

  group('upstream tx_signing_bytes vectors', () {
    for (final (name, chain, domain, op, json, bytesHex, sig, histSig)
        in vectors) {
      test(name, () async {
        final bytes = txSigningBytes(
          chainId: chain,
          domain: domain,
          opType: op,
          canonicalJson: json,
        );
        expect(hex(bytes), bytesHex, reason: 'signing bytes');
        expect(base64Encode(await ed25519Sign(seed, bytes)), sig,
            reason: 'opening signature');
        // Historical mode signs the raw canonical JSON.
        final historical = txBytesToSign(
          decision: TxSigningDecision(
            format: TxSigningFormat.historical,
            chainId: chain,
            domain: domain,
            fromNode: true,
          ),
          opType: op,
          canonicalJson: json,
        );
        expect(historical, utf8.encode(json));
        expect(base64Encode(await ed25519Sign(seed, historical)), histSig,
            reason: 'historical signature');
        // Opening decision routes through the framed bytes.
        expect(
          txBytesToSign(
            decision: TxSigningDecision(
              format: TxSigningFormat.opening,
              chainId: chain,
              domain: domain,
              fromNode: true,
            ),
            opType: op,
            canonicalJson: json,
          ),
          bytes,
        );
      });
    }
  });

  group('operation labels', () {
    test('families mirror upstream tx_operation_label', () {
      for (final op in [
        'call',
        'program_deploy',
        'program_exec',
        'multi_exec',
        'upgrade',
        'program_upgrade',
      ]) {
        expect(txOperationLabel(op), 'octra:transaction:program', reason: op);
        expect(txOperationLabel(op, feeOrder: true), 'octra:fee_order:program',
            reason: op);
      }
      for (final op in [
        'deploy_circle',
        'circle_call',
        'circle_asset_put',
        'circle_asset_put_encrypted',
        'circle_sealed_slot_put',
      ]) {
        expect(txOperationLabel(op), 'octra:transaction:circle', reason: op);
      }
      expect(txOperationLabel('stealth'), 'octra:transaction:stealth');
      expect(txOperationLabel('claim'), 'octra:transaction:claim');
      for (final op in [
        'standard',
        'encrypt',
        'decrypt',
        'key_switch',
        '',
      ]) {
        expect(txOperationLabel(op), '', reason: op);
      }
      expect(
          () => txOperationLabel('deploy'), throwsA(isA<TxSigningRefusal>()));
    });
  });

  group('capability decision matrix', () {
    TxSigningDecision decide(Map<String, dynamic>? runtime,
            {bool devnet = false}) =>
        txSigningDecision(
          runtimeVersion: runtime,
          pinChainId: devnet ? kDevnetChainId : kMainnetChainId,
          pinDomain: devnet ? kDevnetSigningDomain : kMainnetSigningDomain,
        );

    // Trimmed live mainnet report, 2026-12-20.
    const mainnetOpening = <String, dynamic>{
      'schema': 'octra-runtime-release',
      'node_version': '3.0.0',
      'consensus_profile': 16,
      'chain_id': 'octra-mainnet',
      'tx_signing': {'mode': 'opening', 'domain': 'octra-mainnet'},
    };
    // Trimmed live devnet report, 2026-12-20: chain id, no tx_signing.
    const devnetHistorical = <String, dynamic>{
      'schema': 'octra-runtime-release-v1',
      'node_version': '3.0.0',
      'consensus_profile': 16,
      'chain_id': 'octra-devnet-9871-cluster',
    };

    test('mainnet opening report -> domain-separated', () {
      final d = decide(mainnetOpening);
      expect(d.format, TxSigningFormat.opening);
      expect(d.fromNode, isTrue);
      expect(d.chainId, 'octra-mainnet');
      expect(d.domain, 'octra-mainnet');
    });

    test('empty reported domain means chain id (upstream rule)', () {
      final d = decide({
        'chain_id': 'octra-mainnet',
        'tx_signing': {'mode': 'opening', 'domain': ''},
      });
      expect(d.format, TxSigningFormat.opening);
    });

    test('devnet without tx_signing -> historical from node', () {
      final d = decide(devnetHistorical, devnet: true);
      expect(d.format, TxSigningFormat.historical);
      expect(d.fromNode, isTrue);
    });

    test('devnet opening report -> domain-separated (future flip)', () {
      final d = decide({
        'chain_id': 'octra-devnet-9871-cluster',
        'tx_signing': {
          'mode': 'opening',
          'domain': 'octra-devnet-9871-cluster',
        },
      }, devnet: true);
      expect(d.format, TxSigningFormat.opening);
    });

    test('mainnet without tx_signing refuses historical signing', () {
      expect(
        () => decide({'chain_id': 'octra-mainnet'}),
        throwsA(isA<TxSigningRefusal>()),
      );
    });

    test('no runtime answer: mainnet refuses, devnet falls back', () {
      expect(() => decide(null), throwsA(isA<TxSigningRefusal>()));
      final d = decide(null, devnet: true);
      expect(d.format, TxSigningFormat.historical);
      expect(d.fromNode, isFalse);
    });

    test('pre-chain-id runtime answer: same rule as no answer', () {
      expect(() => decide({'node_version': '2.0.0'}),
          throwsA(isA<TxSigningRefusal>()));
      expect(decide({'node_version': '2.0.0'}, devnet: true).fromNode, isFalse);
    });

    test('chain mismatch refuses both ways (wrong endpoint)', () {
      // Devnet endpoint under the mainnet profile and vice versa.
      expect(() => decide(devnetHistorical), throwsA(isA<TxSigningRefusal>()));
      expect(() => decide(mainnetOpening, devnet: true),
          throwsA(isA<TxSigningRefusal>()));
    });

    test('domain mismatch refuses', () {
      expect(
        () => decide({
          'chain_id': 'octra-devnet-9871-cluster',
          'tx_signing': {'mode': 'opening', 'domain': 'octra-mainnet'},
        }, devnet: true),
        throwsA(isA<TxSigningRefusal>()),
      );
    });

    test('non-opening mode refuses', () {
      expect(
        () => decide({
          'chain_id': 'octra-mainnet',
          'tx_signing': {'mode': 'historical', 'domain': 'octra-mainnet'},
        }),
        throwsA(isA<TxSigningRefusal>()),
      );
    });

    test('malformed tx_signing refuses', () {
      for (final bad in [
        {'chain_id': 'octra-mainnet', 'tx_signing': 'opening'},
        {
          'chain_id': 'octra-mainnet',
          'tx_signing': {'mode': 'opening'}
        },
        {
          'chain_id': 'octra-mainnet',
          'tx_signing': {'mode': 'opening', 'domain': 7},
        },
        {
          'tx_signing': {'mode': 'opening', 'domain': 'octra-mainnet'}
        },
      ]) {
        expect(() => decide(bad), throwsA(isA<TxSigningRefusal>()),
            reason: '$bad');
      }
    });
  });
}
