/// Pure policy/spec table for the circle-page bridge.
///
/// The method names, grant scopes, required payload fields, node RPC
/// names and signed-read subjects mirror upstream webcli
/// (static/circles.js + main.cpp sign_circle_read_request calls).
/// Keeping this table free of Flutter/controller dependencies makes
/// the security classification directly unit-testable.
class CircleBridgeReadSpec {
  const CircleBridgeReadSpec({
    required this.method,
    required this.scope,
    required this.publicRpc,
    required this.authRpc,
    required this.authOp,
    this.requiredFields = const [],
    this.subjectFields = const [],
    this.subjectPrefix,
  });

  final String method;
  final String scope;
  final String publicRpc;
  final String authRpc;
  final String authOp;
  final List<String> requiredFields;

  /// Payload fields joined with `|` to form the signed-read subject.
  /// Empty means the subject is the empty string, as upstream.
  final List<String> subjectFields;
  final String? subjectPrefix;

  List<dynamic> params(String circleId, Map<String, dynamic> payload) => [
        circleId,
        for (final field in requiredFields) payload[field].toString(),
      ];

  String subject(Map<String, dynamic> payload) {
    final joined =
        subjectFields.map((field) => payload[field].toString()).join('|');
    return subjectPrefix == null ? joined : '$subjectPrefix$joined';
  }

  void validate(Map<String, dynamic> payload) {
    // A circle page is pinned to the circle it was opened from.
    // Upstream rejects target overrides; do the same before any
    // grant prompt or node call.
    if (payload.containsKey('address') || payload.containsKey('circle_id')) {
      throw StateError('bridge target override denied');
    }
    for (final field in requiredFields) {
      final value = payload[field];
      if (value == null || value.toString().isEmpty) {
        // Match webcli's error shapes (including its two-field
        // wording for outbox/ingress reads).
        if (method == 'outbox.intent' ||
            method == 'outbox.claim' ||
            method == 'outbox.status' ||
            method == 'ingress.packet') {
          throw StateError('$method requires circle_id and $field');
        }
        if (method == 'slot_policy.read') {
          throw StateError('$method requires circle_id and $field');
        }
        throw StateError('$method requires $field');
      }
      if (value is! String && value is! num) {
        throw StateError('$method requires $field');
      }
    }
  }
}

const _circleRead = 'circle.read';
const _circlePolicyRead = 'circle.policy.read';

/// Read-only runtime methods added in the bridge expansion wave.
/// Every entry is a node read; none signs a transaction or moves
/// value. Authenticated variants are only used after the public
/// read is refused and the user has granted [scope] for the circle.
const circleBridgeReadSpecs = <String, CircleBridgeReadSpec>{
  'sealed_slot.read': CircleBridgeReadSpec(
    method: 'sealed_slot.read',
    scope: _circleRead,
    publicRpc: 'circle_asset_ciphertext_by_slot_ref',
    authRpc: 'octra_circleAssetCiphertextBySlotRefAuth',
    authOp: 'octra_circle_asset_ciphertext_by_slot_ref',
    requiredFields: ['slot_ref'],
    subjectFields: ['slot_ref'],
    subjectPrefix: 'slot_ref|',
  ),
  'sealed_state.read': CircleBridgeReadSpec(
    method: 'sealed_state.read',
    scope: _circleRead,
    publicRpc: 'octra_circleAssetCiphertextByStateRef',
    authRpc: 'octra_circleAssetCiphertextByStateRefAuth',
    authOp: 'octra_circle_asset_ciphertext_by_state_ref',
    requiredFields: ['state_ref'],
    subjectFields: ['state_ref'],
    subjectPrefix: 'state_ref|',
  ),
  'slot_policy.read': CircleBridgeReadSpec(
    method: 'slot_policy.read',
    scope: _circleRead,
    publicRpc: 'octra_circleSlotPolicy',
    authRpc: 'octra_circleSlotPolicyAuth',
    authOp: 'octra_circle_slot_policy',
    requiredFields: ['slot_ref'],
    subjectFields: ['slot_ref'],
  ),
  'state_policy.read': CircleBridgeReadSpec(
    method: 'state_policy.read',
    scope: _circleRead,
    publicRpc: 'octra_circleStatePolicy',
    authRpc: 'octra_circleStatePolicyAuth',
    authOp: 'octra_circle_state_policy',
    requiredFields: ['state_ref'],
    subjectFields: ['state_ref'],
  ),
  'state_descriptor.read': CircleBridgeReadSpec(
    method: 'state_descriptor.read',
    scope: _circleRead,
    publicRpc: 'octra_circleStateDescriptor',
    authRpc: 'octra_circleStateDescriptorAuth',
    authOp: 'octra_circle_state_descriptor',
    requiredFields: ['state_ref'],
    subjectFields: ['state_ref'],
  ),
  'balance_cell.read': CircleBridgeReadSpec(
    method: 'balance_cell.read',
    scope: _circleRead,
    publicRpc: 'octra_circleBalanceCell',
    authRpc: 'octra_circleBalanceCellAuth',
    authOp: 'octra_circle_balance_cell',
    requiredFields: ['state_ref'],
    subjectFields: ['state_ref'],
  ),
  'balance_binding.read': CircleBridgeReadSpec(
    method: 'balance_binding.read',
    scope: _circleRead,
    publicRpc: 'octra_circleBalanceBinding',
    authRpc: 'octra_circleBalanceBindingAuth',
    authOp: 'octra_circle_balance_binding',
    requiredFields: ['subject_addr'],
    subjectFields: ['subject_addr'],
  ),
  'balance_workflow.read': CircleBridgeReadSpec(
    method: 'balance_workflow.read',
    scope: _circleRead,
    publicRpc: 'octra_circleBalanceWorkflow',
    authRpc: 'octra_circleBalanceWorkflowAuth',
    authOp: 'octra_circle_balance_workflow',
    requiredFields: ['workflow_ref'],
    subjectFields: ['workflow_ref'],
  ),
  'object.detail.read': CircleBridgeReadSpec(
    method: 'object.detail.read',
    scope: _circleRead,
    publicRpc: 'octra_circleObjectDetail',
    authRpc: 'octra_circleObjectDetailAuth',
    authOp: 'octra_circle_object_detail',
    requiredFields: ['object_ref'],
    subjectFields: ['object_ref'],
  ),
  'object.member.read': CircleBridgeReadSpec(
    method: 'object.member.read',
    scope: _circleRead,
    publicRpc: 'octra_circleObjectMember',
    authRpc: 'octra_circleObjectMemberAuth',
    authOp: 'octra_circle_object_member',
    requiredFields: ['object_ref', 'member_ref'],
    subjectFields: ['object_ref', 'member_ref'],
  ),
  'object.summary.read': CircleBridgeReadSpec(
    method: 'object.summary.read',
    scope: _circleRead,
    publicRpc: 'octra_circleObjectSummary',
    authRpc: 'octra_circleObjectSummaryAuth',
    authOp: 'octra_circle_object_summary',
    requiredFields: ['object_ref'],
    subjectFields: ['object_ref'],
  ),
  'object.members.read': CircleBridgeReadSpec(
    method: 'object.members.read',
    scope: _circleRead,
    publicRpc: 'octra_circleObjectMembers',
    authRpc: 'octra_circleObjectMembersAuth',
    authOp: 'octra_circle_object_members',
    requiredFields: ['object_ref'],
    subjectFields: ['object_ref'],
  ),
  'register_cell.read': CircleBridgeReadSpec(
    method: 'register_cell.read',
    scope: _circleRead,
    publicRpc: 'octra_circleRegisterCell',
    authRpc: 'octra_circleRegisterCellAuth',
    authOp: 'octra_circle_register_cell',
    requiredFields: ['state_ref'],
    subjectFields: ['state_ref'],
  ),
  'register_binding.read': CircleBridgeReadSpec(
    method: 'register_binding.read',
    scope: _circleRead,
    publicRpc: 'octra_circleRegisterBinding',
    authRpc: 'octra_circleRegisterBindingAuth',
    authOp: 'octra_circle_register_binding',
    requiredFields: ['register_ref'],
    subjectFields: ['register_ref'],
  ),
  'register_workflow.read': CircleBridgeReadSpec(
    method: 'register_workflow.read',
    scope: _circleRead,
    publicRpc: 'octra_circleRegisterWorkflow',
    authRpc: 'octra_circleRegisterWorkflowAuth',
    authOp: 'octra_circle_register_workflow',
    requiredFields: ['workflow_ref'],
    subjectFields: ['workflow_ref'],
  ),
  'transport_policy.read': CircleBridgeReadSpec(
    method: 'transport_policy.read',
    scope: _circlePolicyRead,
    publicRpc: 'octra_circleTransportPolicy',
    authRpc: 'octra_circleTransportPolicyAuth',
    authOp: 'octra_circle_transport_policy',
  ),
  'hfhe_policy.read': CircleBridgeReadSpec(
    method: 'hfhe_policy.read',
    scope: _circlePolicyRead,
    publicRpc: 'octra_circleHfhePolicy',
    authRpc: 'octra_circleHfhePolicyAuth',
    authOp: 'octra_circle_hfhe_policy',
  ),
  'key_policy.read': CircleBridgeReadSpec(
    method: 'key_policy.read',
    scope: _circlePolicyRead,
    publicRpc: 'octra_circleKeyPolicy',
    authRpc: 'octra_circleKeyPolicyAuth',
    authOp: 'octra_circle_key_policy',
    requiredFields: ['key_id'],
    subjectFields: ['key_id'],
  ),
  'outbox.intent': CircleBridgeReadSpec(
    method: 'outbox.intent',
    scope: _circleRead,
    publicRpc: 'octra_circleOutboxIntent',
    authRpc: 'octra_circleOutboxIntentAuth',
    authOp: 'octra_circle_outbox_intent',
    requiredFields: ['intent_id'],
    subjectFields: ['intent_id'],
  ),
  'outbox.claim': CircleBridgeReadSpec(
    method: 'outbox.claim',
    scope: _circlePolicyRead,
    publicRpc: 'octra_circleOutboxClaim',
    authRpc: 'octra_circleOutboxClaimAuth',
    authOp: 'octra_circle_outbox_claim',
    requiredFields: ['intent_id'],
    subjectFields: ['intent_id'],
  ),
  'outbox.status': CircleBridgeReadSpec(
    method: 'outbox.status',
    scope: _circleRead,
    publicRpc: 'octra_circleOutboxStatus',
    authRpc: 'octra_circleOutboxStatusAuth',
    authOp: 'octra_circle_outbox_status',
    requiredFields: ['intent_id'],
    subjectFields: ['intent_id'],
  ),
  'ingress.packet': CircleBridgeReadSpec(
    method: 'ingress.packet',
    scope: _circleRead,
    publicRpc: 'octra_circleIngressPacket',
    authRpc: 'octra_circleIngressPacketAuth',
    authOp: 'octra_circle_ingress_packet',
    requiredFields: ['intent_id'],
    subjectFields: ['intent_id'],
  ),
};

/// Grant scope for every bridge method this build answers, or null
/// for grant-free / per-call-confirmation / unsupported methods.
/// Scope names and grouping mirror webcli bridgeGrantScopeOf, with
/// the pre-existing local names retained where beta.5 shipped them
/// (circle.info is local; upstream has no circle.info bridge read).
String? circleBridgeReadScopeOf(String method) {
  final spec = circleBridgeReadSpecs[method];
  if (spec != null) return spec.scope;
  switch (method) {
    case 'wallet.info':
    case 'wallet.address':
      return 'wallet.info';
    case 'wallet.balance':
      return 'wallet.balance';
    case 'wallet.keys':
      return 'wallet.keys';
    case 'circle.info':
      return 'circle.info';
    case 'program.info':
    case 'program.view':
    case 'program.storage':
      return 'program.read';
    case 'object.list.read':
    case 'object.refs.read':
      return 'circle.read';
    default:
      return null;
  }
}

/// Consent text for a scope — webcli bridgeGrantTextOf wording.
String circleBridgeGrantText(String circleId, String scope) {
  final uri = 'oct://$circleId/';
  switch (scope) {
    case 'wallet.info':
      return 'allow this circle to read the active wallet address '
          'for this session?\n\n$uri';
    case 'wallet.balance':
      return 'allow this circle to read wallet balances for this '
          'session?\n\n$uri';
    case 'wallet.keys':
      return 'allow this circle to read the wallet view public key '
          'for this session?\n\n$uri';
    case 'program.read':
      return 'allow this circle to read onchain program state for '
          'this session?\n\n$uri';
    case 'circle.read':
      return 'allow this circle to read low-level circle runtime '
          'state for this session?\n\n$uri';
    case 'circle.policy.read':
      return 'allow this circle to read low-level circle policy or '
          'relay state for this session?\n\n$uri';
    default:
      return 'allow this circle to use runtime access method '
          '$scope for this session?\n\n$uri';
  }
}

/// Methods deliberately not implemented in this wave. Kept as data
/// so tests can prove none of them accidentally acquired a read
/// scope (which would answer them without per-call confirmation).
const circleBridgeDeferredMethods = <String>{
  // Publishing / value-moving / signing writes.
  'circle.deploy',
  'circle.asset_plain',
  'wallet.send',
  'compute.request',
  // Low-level runtime writes (signed transactions).
  'sealed_slot.put',
  'sealed_state.put',
  'slot_policy.put',
  'state_policy.put',
  'state_descriptor.put',
  'balance_cell.put',
  'register_cell.put',
  'object.policy.define',
  'object.bind',
  'object.member.attach',
  'object.member.detach',
  'object.transition.apply',
  'transport_policy.put',
  'hfhe_policy.put',
  'key_policy.put',
  'key.grant',
  'key.extend',
  'key.revoke',
  'key.erase',
  'outbox.open',
  'ingress.commit',
  'relay.claim',
  'relay.cancel',
  // FHE surface: decrypt is plaintext disclosure; the rest need a
  // dedicated CPU/confirmation design (upstream grant-caches most).
  'fhe.load_pk',
  'fhe.encrypt',
  'fhe.decrypt',
  'fhe.commit',
  'fhe.pedersen',
  'fhe.serialize_cipher',
  'fhe.deserialize_cipher',
  'fhe.verify_zero',
  'fhe.verify_bound',
  // Local relay membrane: no equivalent service in this app.
  'relay.request',
  'relay.status',
  'relay.response',
  'relay.receipt',
  'relay.ingress',
  'relay.health',
  // Upstream itself throws for this in native sealed mode.
  'program.abi',
};
