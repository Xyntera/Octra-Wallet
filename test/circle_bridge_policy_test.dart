import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/utils/circle_bridge_policy.dart';

void main() {
  group('circle bridge read expansion', () {
    test('adds 22 runtime reads, all scoped', () {
      expect(circleBridgeReadSpecs.length, 22);
      for (final spec in circleBridgeReadSpecs.values) {
        expect(circleBridgeReadScopeOf(spec.method), spec.scope,
            reason: spec.method);
        expect(spec.publicRpc, isNotEmpty, reason: spec.method);
        expect(spec.authRpc, endsWith('Auth'), reason: spec.method);
        expect(spec.authOp, startsWith('octra_circle_'), reason: spec.method);
      }
    });

    test('scope grouping mirrors webcli', () {
      expect(circleBridgeReadScopeOf('object.detail.read'), 'circle.read');
      expect(circleBridgeReadScopeOf('sealed_slot.read'), 'circle.read');
      expect(circleBridgeReadScopeOf('outbox.status'), 'circle.read');
      expect(circleBridgeReadScopeOf('transport_policy.read'),
          'circle.policy.read');
      expect(circleBridgeReadScopeOf('hfhe_policy.read'), 'circle.policy.read');
      expect(circleBridgeReadScopeOf('key_policy.read'), 'circle.policy.read');
      expect(circleBridgeReadScopeOf('outbox.claim'), 'circle.policy.read');
      expect(circleBridgeReadScopeOf('wallet.keys'), 'wallet.keys');
      // Pre-existing surface keeps its scopes.
      expect(circleBridgeReadScopeOf('wallet.info'), 'wallet.info');
      expect(circleBridgeReadScopeOf('program.view'), 'program.read');
      expect(circleBridgeReadScopeOf('object.refs.read'), 'circle.read');
      // Grant-free / per-call-confirmation methods stay scopeless.
      expect(circleBridgeReadScopeOf('circle.context'), isNull);
      expect(circleBridgeReadScopeOf('circle.asset'), isNull);
      expect(circleBridgeReadScopeOf('program.call'), isNull);
    });

    test('deferred write/FHE/relay methods acquire no read scope', () {
      expect(circleBridgeDeferredMethods.length, 17);
      for (final method in circleBridgeDeferredMethods) {
        expect(circleBridgeReadScopeOf(method), isNull, reason: method);
        expect(circleBridgeReadSpecs.containsKey(method), isFalse,
            reason: method);
      }
    });

    test('required-field errors match webcli shapes', () {
      expect(
        () => circleBridgeReadSpecs['sealed_slot.read']!.validate({}),
        throwsA(predicate((e) =>
            e.toString().contains('sealed_slot.read requires slot_ref'))),
      );
      expect(
        () => circleBridgeReadSpecs['object.member.read']!
            .validate({'object_ref': 'o1'}),
        throwsA(predicate((e) =>
            e.toString().contains('object.member.read requires member_ref'))),
      );
      expect(
        () => circleBridgeReadSpecs['outbox.status']!.validate({}),
        throwsA(predicate((e) => e
            .toString()
            .contains('outbox.status requires circle_id and intent_id'))),
      );
      expect(
        () =>
            circleBridgeReadSpecs['key_policy.read']!.validate({'key_id': ''}),
        throwsStateError,
      );
      expect(
        () => circleBridgeReadSpecs['balance_cell.read']!.validate({
          'state_ref': ['not', 'scalar']
        }),
        throwsStateError,
      );
    });

    test('target override is denied before any node call', () {
      final spec = circleBridgeReadSpecs['object.detail.read']!;
      expect(
        () => spec.validate({'object_ref': 'o1', 'circle_id': 'octOther'}),
        throwsA(predicate(
            (e) => e.toString().contains('bridge target override denied'))),
      );
      expect(
        () => spec.validate({'object_ref': 'o1', 'address': 'octOther'}),
        throwsStateError,
      );
    });

    test('params and signed-read subjects mirror upstream framing', () {
      final member = circleBridgeReadSpecs['object.member.read']!;
      expect(
        member.params('octCircle', {'object_ref': 'o1', 'member_ref': 'm2'}),
        ['octCircle', 'o1', 'm2'],
      );
      expect(
        member.subject({'object_ref': 'o1', 'member_ref': 'm2'}),
        'o1|m2',
      );
      final slot = circleBridgeReadSpecs['sealed_slot.read']!;
      expect(slot.subject({'slot_ref': 's1'}), 'slot_ref|s1');
      final transport = circleBridgeReadSpecs['transport_policy.read']!;
      expect(transport.params('octCircle', {}), ['octCircle']);
      expect(transport.subject({}), '');
    });

    test('grant text names scope and circle URI', () {
      expect(
        circleBridgeGrantText('octCircle', 'circle.policy.read'),
        contains('low-level circle policy or relay state'),
      );
      expect(
        circleBridgeGrantText('octCircle', 'wallet.keys'),
        contains('view public key'),
      );
      expect(
        circleBridgeGrantText('octCircle', 'circle.read'),
        contains('oct://octCircle/'),
      );
    });
  });

  group('circle bridge signed writes', () {
    const active = 'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ';
    const created = 'octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9';
    const other = 'oct3K5KsomirPMaPrGZC2dRv7ZvirdAm6WV7DybuH3gePYe';

    test('write methods need confirmation and hold no read scope', () {
      for (final method in [
        'program.call',
        'circle.asset_plain',
        'circle.deploy',
        'wallet.send',
      ]) {
        expect(circleBridgeConfirmationRequired(method), isTrue,
            reason: method);
        expect(circleBridgeReadScopeOf(method), isNull, reason: method);
        expect(circleBridgeDeferredMethods.contains(method), isFalse,
            reason: method);
      }
      // Deferred writes stay unclassified: no scope, no write path.
      for (final method in circleBridgeDeferredMethods) {
        expect(circleBridgeConfirmationRequired(method), isFalse,
            reason: method);
      }
      expect(circleBridgeWriteCancelledError('circle.deploy'),
          'circle deploy cancelled');
      expect(circleBridgeWriteCancelledError('circle.asset_plain'),
          'circle asset upload cancelled');
      expect(circleBridgeWriteCancelledError('wallet.send'),
          'wallet.send cancelled');
    });

    test('prompt gate bounds pending confirmations', () {
      final gate = CircleBridgeWriteGate(maxPending: 4);
      for (var i = 0; i < 4; i++) {
        expect(gate.tryAcquire(), isTrue);
      }
      expect(gate.tryAcquire(), isFalse);
      gate.release();
      expect(gate.tryAcquire(), isTrue);
      expect(gate.pending, 4);
    });

    test('asset_plain prepares a frozen canonical write', () {
      final write = prepareBridgeAssetPlain(
        activeCircleId: active,
        createdCircleIds: const {},
        payload: {
          'path': 'docs/./index.html',
          'content_type': 'text/html; charset=utf-8',
          'body_b64': base64Encode(utf8.encode('<h1>hi</h1>')),
        },
        maxBytes: 33554432,
      );
      expect(write.circleId, active);
      expect(write.path, '/docs/index.html');
      expect(write.contentType, 'text/html; charset=utf-8');
      expect(utf8.decode(write.bytes), '<h1>hi</h1>');
    });

    test('asset_plain target pinning: own + session-created only', () {
      Map<String, dynamic> payload(String target) => {
            'circle_id': target,
            'path': '/index.html',
            'content_type': 'text/html',
            'body_b64': base64Encode([1, 2, 3]),
          };
      // Session-created circle is allowed.
      final ok = prepareBridgeAssetPlain(
        activeCircleId: active,
        createdCircleIds: const {created},
        payload: payload(created),
        maxBytes: 33554432,
      );
      expect(ok.circleId, created);
      // Any other circle is denied, even a well-formed id.
      expect(
        () => prepareBridgeAssetPlain(
          activeCircleId: active,
          createdCircleIds: const {created},
          payload: payload(other),
          maxBytes: 33554432,
        ),
        throwsA(predicate((e) => e.toString().contains('target denied'))),
      );
      // address override is rejected outright.
      expect(
        () => prepareBridgeAssetPlain(
          activeCircleId: active,
          createdCircleIds: const {},
          payload: {...payload(active), 'address': other},
          maxBytes: 33554432,
        ),
        throwsStateError,
      );
    });

    test('asset_plain rejects traversal, reserved, bad mime/body', () {
      Map<String, dynamic> base() => {
            'path': '/index.html',
            'content_type': 'text/html',
            'body_b64': base64Encode([1]),
          };
      void bad(Map<String, dynamic> payload, String fragment) {
        expect(
          () => prepareBridgeAssetPlain(
            activeCircleId: active,
            createdCircleIds: const {},
            payload: payload,
            maxBytes: 33554432,
          ),
          throwsA(predicate((e) => e.toString().contains(fragment))),
          reason: fragment,
        );
      }

      bad({...base(), 'path': '/../etc/passwd'}, 'path invalid');
      bad({...base(), 'path': '/%2e%2e/secret'}, 'path invalid');
      bad({...base(), 'path': '/'}, 'path invalid');
      bad({...base(), 'path': '/.octra/chunks/x/0000'}, 'path reserved');
      bad({...base(), 'content_type': 'text/html\nInjected: 1'},
          'content type invalid');
      bad({...base(), 'content_type': 'not-a-mime'}, 'content type invalid');
      bad({...base(), 'encoding': 'gzip'}, 'encoding must be identity');
      bad({...base(), 'body_b64': '!!!'}, 'body invalid');
      bad({...base(), 'body_b64': ''}, 'body invalid');
      // Non-canonical base64 spelling of the same bytes.
      bad({...base(), 'body_b64': 'AR=='}, 'body invalid');
    });

    test('asset fee is exact for direct and chunked layouts', () {
      int feeOf(int raw) {
        if (raw <= 4096) return 5000;
        if (raw <= 16384) return 10000;
        if (raw <= 32768) return 20000;
        if (raw <= 131072) return 40000;
        if (raw <= 524288) return 80000;
        if (raw < 2097152) return 160000;
        if (raw <= 8388608) return 320000;
        return 640000;
      }

      BridgeAssetPlainWrite writeOf(int size) => BridgeAssetPlainWrite(
            circleId: active,
            path: '/big.bin',
            contentType: 'application/octet-stream',
            bytes: Uint8List(size),
          );
      final direct = bridgeAssetPlainFee(writeOf(100),
          feeOf: feeOf, directMaxBytes: 2097152, chunkBytes: 2031616);
      expect(direct.txCount, 1);
      expect(direct.totalFeeOu, 5000);
      expect(direct.chunked, isFalse);
      // 2,306,867 B: one full chunk (160000) + remainder (80000)
      // + manifest (5000) = 245000 — the wave-7 live-verified total.
      final chunked = bridgeAssetPlainFee(writeOf(2306867),
          feeOf: feeOf, directMaxBytes: 2097152, chunkBytes: 2031616);
      expect(chunked.txCount, 3);
      expect(chunked.totalFeeOu, 245000);
      expect(chunked.chunked, isTrue);
    });

    test('deploy profile validation', () {
      expect(prepareBridgeDeploy({}).profile, 'public');
      expect(prepareBridgeDeploy({'profile': 'sealed'}).sealed, isTrue);
      expect(
          () => prepareBridgeDeploy({'profile': 'scoped'}), throwsStateError);
      expect(
          () => prepareBridgeDeploy({'circle_id': active}),
          throwsA(predicate(
              (e) => e.toString().contains('bridge target override denied'))));
    });

    test('wallet.send exact amount parsing, no double drift', () {
      final write = prepareBridgeWalletSend({
        'to': other,
        'amount': '1.005',
      });
      // (1.005 * 1000000).toInt() through a double is 1004999;
      // the prepared value must be the exact 1005000.
      expect(write.amountRawOu, BigInt.from(1005000));
      expect(
          prepareBridgeWalletSend({'to': other, 'amount': '0.000001'})
              .amountRawOu,
          BigInt.one);
      expect(bridgeCallAmountRaw('12'), BigInt.from(12000000));
      expect(() => bridgeCallAmountRaw('1.0000001'), throwsStateError);
      expect(() => bridgeCallAmountRaw('-1'), throwsStateError);
      expect(() => bridgeCallAmountRaw('1e3'), throwsStateError);
      expect(() => prepareBridgeWalletSend({'to': other, 'amount': '0'}),
          throwsStateError);
      expect(() => prepareBridgeWalletSend({'to': 'octShort', 'amount': '1'}),
          throwsStateError);
      expect(
          () => prepareBridgeWalletSend(
              {'to': other, 'amount': '1', 'message': 'hi'}),
          throwsA(predicate((e) =>
              e.toString().contains('wallet.send message is not supported'))));
    });

    test('page-chosen fee bounds and 5x warning', () {
      expect(circleBridgeFeeOu({}, referenceFeeOu: 1000).feeOu, 1000);
      final chosen = circleBridgeFeeOu({'ou': '6000'}, referenceFeeOu: 1000);
      expect(chosen.feeOu, 6000);
      expect(chosen.exceedsReference, isTrue);
      expect(
          circleBridgeFeeOu({'fee': '5000'}, referenceFeeOu: 1000)
              .exceedsReference,
          isFalse);
      expect(() => circleBridgeFeeOu({'ou': '0'}, referenceFeeOu: 1000),
          throwsStateError);
      expect(() => circleBridgeFeeOu({'ou': '10000001'}, referenceFeeOu: 1000),
          throwsStateError);
      expect(() => circleBridgeFeeOu({'ou': '1.5'}, referenceFeeOu: 1000),
          throwsStateError);
    });

    test('confirmation text shows every value being signed', () {
      final text = circleBridgeWriteConfirmationText(
        requestingCircleId: active,
        action: 'send OCT from your wallet',
        detailLines: ['To: $other'],
        fromAddress: created,
        networkLabel: 'Devnet',
        feeOu: 6000,
        amountRawOu: BigInt.from(1005000),
        feeExceedsReference: true,
        referenceFeeOu: 1000,
      );
      expect(text, contains('oct://$active/'));
      expect(text, contains('From wallet: $created'));
      expect(text, contains('Network: Devnet'));
      expect(text, contains('To: $other'));
      expect(text, contains('Fee: 6000 ou (0.006 OCT)'));
      expect(text, contains('Amount: 1.005 OCT (1005000 ou)'));
      expect(text, contains('Total debit: 1.011 OCT'));
      expect(text, contains('WARNING: fee exceeds 5 x'));
      expect(bridgeOctText(BigInt.from(200000)), '0.2');
      expect(bridgeOctText(BigInt.zero), '0');
      expect(bridgeOctText(BigInt.from(1000000)), '1');
    });

    test('answered surface is 61 and disjoint from deferred', () {
      expect(circleBridgeAnsweredMethods.length, 61);
      expect(
          circleBridgeAnsweredMethods.intersection(circleBridgeDeferredMethods),
          isEmpty);
      for (final m in circleBridgeWriteMethods) {
        expect(circleBridgeReadScopeOf(m), isNull, reason: m);
      }
      for (final m in circleBridgeGrantFreeMethods) {
        expect(circleBridgeReadScopeOf(m), isNull, reason: m);
      }
      for (final m in circleBridgeLocalReadMethods) {
        expect(circleBridgeReadScopeOf(m), isNotNull, reason: m);
      }
    });
  });

  group('circle bridge runtime writes', () {
    const active = 'octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ';
    const signer = 'octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9';
    const other = 'oct3K5KsomirPMaPrGZC2dRv7ZvirdAm6WV7DybuH3gePYe';

    int feeOf(int raw) {
      if (raw <= 4096) return 5000;
      if (raw <= 16384) return 10000;
      if (raw <= 32768) return 20000;
      if (raw <= 131072) return 40000;
      if (raw <= 524288) return 80000;
      if (raw < 2097152) return 160000;
      if (raw <= 8388608) return 320000;
      return 640000;
    }

    BridgeRuntimeWrite prep(String method, Map<String, dynamic> payload) =>
        prepareBridgeRuntimeWrite(
          method: method,
          activeCircleId: active,
          signingAddress: signer,
          payload: payload,
          feeOfRawBytes: feeOf,
        );

    test('all 23 runtime writes confirm per call, hold no read scope', () {
      expect(circleBridgeRuntimeWriteMethods.length, 23);
      for (final method in circleBridgeRuntimeWriteMethods) {
        expect(circleBridgeConfirmationRequired(method), isTrue,
            reason: method);
        expect(circleBridgeReadScopeOf(method), isNull, reason: method);
        expect(circleBridgeDeferredMethods.contains(method), isFalse,
            reason: method);
        expect(circleBridgeWriteCancelledError(method), '$method cancelled',
            reason: method);
      }
      // compute.request stays deferred with the FHE/relay surface.
      expect(circleBridgeDeferredMethods, contains('compute.request'));
      expect(circleBridgeConfirmationRequired('compute.request'), isFalse);
    });

    test('target pinning: opened circle only, overrides denied', () {
      expect(
        () => prep('key.revoke', {'key_id': 'k1', 'circle_id': other}),
        throwsA(predicate(
            (e) => e.toString().contains('bridge target override denied'))),
      );
      expect(
        () => prep('key.revoke', {'key_id': 'k1', 'address': other}),
        throwsStateError,
      );
      // Naming the opened circle itself is upstream-legal.
      final ok = prep('key.revoke', {'key_id': 'k1', 'circle_id': active});
      expect(ok.circleId, active);
      expect(ok.opType, 'circle_key_revoke');
      expect(ok.messageFields, {'key_id': 'k1'});
      expect(ok.feeOu, 1000);
    });

    test('sealed puts: exactly one ref, ciphertext fee tier, frozen', () {
      final payload = <String, dynamic>{
        'slot_ref': 's1',
        'content_type': 'application/octet-stream',
        'ciphertext_b64': base64Encode(List.filled(100, 7)),
        'key_id': 'main',
        'plaintext_hash': 'ab' * 32,
        'encoding': 'ocrs1',
        'activate_after_epoch': 42,
        'unknown_field': 'dropped',
      };
      final write = prep('sealed_slot.put', payload);
      expect(write.opType, 'circle_sealed_slot_put');
      expect(write.encryptedData, payload['ciphertext_b64']);
      expect(write.feeOu, 5000); // smallest asset tier
      expect(write.messageFields?['activate_after_epoch'], '42');
      expect(write.messageFields?.containsKey('unknown_field'), isFalse);
      expect(write.ciphertextB64Chars, (payload['ciphertext_b64'] as String).length);
      expect(write.ciphertextSha256, hasLength(64));
      // Mutating the page payload after preparation cannot reach
      // the prepared value.
      payload['slot_ref'] = 'evil';
      expect(write.messageFields?['slot_ref'], 's1');
      expect(
        () => prep('sealed_state.put', {
          'slot_ref': 's1',
          'state_ref': 'st1',
          'content_type': 'x/y',
          'ciphertext_b64': 'AAAA',
          'key_id': 'k',
          'plaintext_hash': 'h',
        }),
        throwsA(predicate((e) =>
            e.toString().contains('exactly one of slot_ref or state_ref'))),
      );
      expect(
        () => prep('sealed_slot.put', {'slot_ref': 's1'}),
        throwsA(predicate((e) => e
            .toString()
            .contains('content_type, ciphertext_b64, key_id'))),
      );
    });

    test('policy puts copy allowlisted fields verbatim, drop the rest', () {
      final write = prep('transport_policy.put', {
        'relay_mode': 'quorum',
        'quorum_threshold': 2,
        'relay_allowlist': [other],
        'evil': true,
      });
      expect(write.opType, 'circle_transport_policy_put');
      expect(write.messageFields, {
        'relay_mode': 'quorum',
        'quorum_threshold': 2,
        'relay_allowlist': [other],
      });
      expect(write.feeOu, 1000);
      final hfhe = prep('hfhe_policy.put', {'encrypt_proof': 'bound_zero_v1'});
      expect(hfhe.opType, 'circle_hfhe_policy_put');
      final slot = prep('slot_policy.put',
          {'state_ref': 'st1', 'tombstone': true, 'revoked': false});
      expect(slot.messageFields, {'state_ref': 'st1', 'tombstone': true});
      expect(
          () => prep('slot_policy.put', {'slot_ref': 's', 'tombstone': 'yes'}),
          throwsStateError);
    });

    test('cell puts: proof receipt hash is canonical, mismatch refused', () {
      final receipt = {
        'b': 1,
        'a': {'y': [1, 2], 'x': 'z'},
      };
      final write = prep('register_cell.put', {
        'state_ref': 'st1',
        'ciphertext_b64': 'AAAA',
        'key_id': 'k',
        'plaintext_hash': 'h',
        'ciphertext_commitment': 'c',
        'proof_receipt': receipt,
      });
      expect(write.opType, 'circle_register_cell_put');
      // Sorted-key canonical dump, as nlohmann produces upstream.
      expect(bridgeCanonicalJson(receipt), '{"a":{"x":"z","y":[1,2]},"b":1}');
      expect(write.messageFields?['proof_receipt_hash'], hasLength(64));
      expect(
        () => prep('register_cell.put', {
          'state_ref': 'st1',
          'ciphertext_b64': 'AAAA',
          'key_id': 'k',
          'plaintext_hash': 'h',
          'ciphertext_commitment': 'c',
          'proof_receipt': receipt,
          'proof_receipt_hash': 'deadbeef',
        }),
        throwsA(predicate((e) => e
            .toString()
            .contains('proof_receipt_hash does not match'))),
      );
      expect(
        () => prep('balance_cell.put', {
          'state_ref': 'st1',
          'ciphertext_b64': 'AAAA',
          'key_id': 'k',
          'plaintext_hash': 'h',
          'ciphertext_commitment': 'c',
          'amount_commitment': 'a',
          'proof_receipt_hash': 'ab' * 32,
        }),
        throwsA(predicate((e) => e
            .toString()
            .contains('proof_receipt_hash requires proof_receipt'))),
      );
    });

    test('key lifecycle: grant/extend/policy/revoke/erase shapes', () {
      final grant = prep('key.grant',
          {'key_id': 'k1', 'expire_after_epoch': 100});
      expect(grant.opType, 'circle_key_grant');
      expect(grant.messageFields, {'key_id': 'k1', 'expire_after_epoch': 100});
      expect(() => prep('key.extend', {'key_id': 'k1'}),
          throwsA(predicate((e) =>
              e.toString().contains('expire_after_epoch required'))));
      final policy = prep('key_policy.put', {'key_id': 'k1', 'revoked': true});
      expect(policy.messageFields,
          {'key_id': 'k1', 'revoked': true, 'erased': false});
      final erase = prep('key.erase', {'key_id': 'k1'});
      expect(erase.action, contains('ERASE'));
      expect(erase.detailLines.join('\n'), contains('WARNING'));
    });

    test('outbox/ingress: required scalars, fee defaults, budget shown', () {
      final open = prep('outbox.open', {
        'intent_id': 'i1',
        'expiry_epoch': 500,
        'relay_policy_hash': 'rh',
        'payload_hash': 'ph',
        'max_response_bytes': '4096',
        'fee_budget': '20000',
      });
      expect(open.opType, 'circle_outbox_open');
      expect(open.feeOu, 3000);
      expect(open.messageFields?['expiry_epoch'], '500');
      expect(open.detailLines.join('\n'), contains('Fee budget'));
      expect(open.detailLines.join('\n'), contains('20000'));
      expect(
        () => prep('outbox.open', {'intent_id': 'i1'}),
        throwsA(predicate(
            (e) => e.toString().contains('fee_budget required'))),
      );
      final commit = prep('ingress.commit', {
        'intent_id': 'i1',
        'relay_id': other,
        'ingress_nonce': 7,
        'response_payload_hash': 'h',
        'response_size_bytes': '128',
        'signature': 'c2ln',
      });
      expect(commit.feeOu, 3000);
      expect(commit.messageFields?['result_code'], 0);
      expect(commit.messageFields?['ingress_nonce'], '7');
    });

    test('relay claim/cancel: subject framing and reason allowlist', () {
      final claim = prep('relay.claim', {
        'intent_id': 'i1',
        'claim_epoch': 10,
        'claim_expiry_epoch': '20',
      });
      expect(claim.opType, 'circle_relay_claim');
      expect(claim.feeOu, 3000);
      expect(claim.messageFields?['relay_id'], signer);
      expect(claim.relaySubject,
          'octra_circle_relay_claim|$active|i1|$signer|10|20');
      expect(claim.detailLines.join('\n'),
          contains('Wallet signature over: ${claim.relaySubject}'));
      final cancel = prep('relay.cancel', {
        'intent_id': 'i1',
        'cancel_epoch': 11,
        'reason': 'intent_expired',
        'related_key_id': 'k1',
      });
      expect(cancel.relaySubject,
          'octra_circle_relay_cancel|$active|i1|$signer|11|intent_expired|k1');
      expect(
        () => prep('relay.cancel', {
          'intent_id': 'i1',
          'cancel_epoch': 11,
          'reason': 'because',
        }),
        throwsA(predicate(
            (e) => e.toString().contains('invalid relay cancel reason'))),
      );
      // Default reason mirrors upstream.
      expect(
          prep('relay.cancel', {'intent_id': 'i1', 'cancel_epoch': 1})
              .messageFields?['reason'],
          'relay_cancelled');
    });

    test('object writes: native params order and override refusals', () {
      final define = prep('object.policy.define', {
        'object_ref': 'o1',
        'transition_mode': 'quorum',
        'required_proof_kind': 'receipt',
        'member_quorum': 2,
        'allow_detach': true,
        'allow_root_state_rotation': false,
      });
      expect(define.opType, 'circle_call');
      expect(define.encryptedData, 'define_object_policy_native');
      expect(define.params,
          ['o1', '', 0, 0, 'quorum', 'receipt', 2, true, false]);
      expect(define.feeOu, 1000);
      final attach = prep('object.member.attach', {
        'object_ref': 'o1',
        'member_ref': 'm1',
        'state_ref': 'st1',
        'member_kind': 'cell',
        'state_class': 'balance',
        'codec': 'hfhe',
        'status': 'active',
      });
      expect(attach.params,
          ['o1', 'm1', 'st1', 'cell', 'balance', 'hfhe', 'active']);
      expect(
        () => prep('object.bind', {
          'object_ref': 'o1',
          'state_ref': 'st1',
          'transition_ref': 't1',
          'status': 'active',
          'method': 'evil_native',
        }),
        throwsA(predicate((e) =>
            e.toString().contains('bridge method override denied'))),
      );
      expect(
        () => prep('object.member.detach', {
          'object_ref': 'o1',
          'member_ref': 'm1',
          'amount': '5',
        }),
        throwsA(predicate((e) =>
            e.toString().contains('management call amount must be zero'))),
      );
      expect(
        () => prep('object.transition.apply', {
          'transition_ref': 't1',
          'object_ref': 'o1',
          'next_state_ref': 'st2',
          'status': 'applied',
        }),
        throwsA(predicate(
            (e) => e.toString().contains('intent_id required'))),
      );
      expect(
        () => prep('object.policy.define', {
          'object_ref': 'o1',
          'transition_mode': 'quorum',
          'required_proof_kind': 'receipt',
          'allow_detach': true,
          'allow_root_state_rotation': false,
        }),
        throwsA(predicate(
            (e) => e.toString().contains('member_quorum'))),
      );
    });

    test('page-chosen fee bounded, 5x warning, display limit', () {
      final pricey = prep('key.grant', {'key_id': 'k1', 'ou': '6000'});
      expect(pricey.feeOu, 6000);
      expect(pricey.feeExceedsReference, isTrue);
      expect(pricey.referenceFeeOu, 1000);
      expect(() => prep('key.grant', {'key_id': 'k1', 'ou': '10000001'}),
          throwsStateError);
      expect(
        () => prep('transport_policy.put',
            {'relay_allowlist': List.filled(3000, other)}),
        throwsA(predicate(
            (e) => e.toString().contains('exceeds display limit'))),
      );
    });

    test('confirmation text carries every signed runtime value', () {
      final write = prep('relay.claim', {
        'intent_id': 'i1',
        'claim_epoch': 10,
        'claim_expiry_epoch': 20,
        'ou': '20000',
      });
      final text = circleBridgeWriteConfirmationText(
        requestingCircleId: active,
        action: write.action,
        detailLines: write.detailLines,
        fromAddress: signer,
        networkLabel: 'Devnet',
        feeOu: write.feeOu,
        feeExceedsReference: write.feeExceedsReference,
        referenceFeeOu: write.referenceFeeOu,
      );
      expect(text, contains('claim a relay intent'));
      expect(text, contains('Method: relay.claim'));
      expect(text, contains('Target circle: $active'));
      expect(text, contains('Operation: circle_relay_claim'));
      expect(text, contains('"intent_id":"i1"'));
      expect(text, contains('Wallet signature over:'));
      expect(text, contains('Transfer amount: 0 ou'));
      expect(text, contains('Fee: 20000 ou'));
      expect(text, contains('Total debit: 0.02 OCT'));
      expect(text, contains('WARNING: fee exceeds 5 x'));
    });
  });
}
