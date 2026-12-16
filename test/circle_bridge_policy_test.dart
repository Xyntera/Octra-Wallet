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
      expect(circleBridgeDeferredMethods.length, 43);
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
}
