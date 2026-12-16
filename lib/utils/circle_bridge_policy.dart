import 'dart:convert';
import 'dart:typed_data';

/// Pure policy/spec table for the circle-page bridge.
///
/// The method names, grant scopes, required payload fields, node RPC
/// names and signed-read subjects mirror upstream webcli
/// (static/circles.js + main.cpp sign_circle_read_request calls).
/// Keeping this table free of Flutter/controller dependencies makes
/// the security classification directly unit-testable.
///
/// Signed writes (wave 3) live here too: payload validation and
/// "prepared write" values are pure, so the browser can validate
/// before any prompt, show the user the exact prepared values, and
/// then sign exactly those values — never a re-read of the page's
/// payload. Unlike upstream, no write is ever covered by a cached
/// session grant: every write needs its own native confirmation.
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

/// Methods deliberately not implemented yet. Kept as data so tests
/// can prove none of them accidentally acquired a read scope
/// (which would answer them without per-call confirmation) or a
/// write classification (which would answer them at all).
const circleBridgeDeferredMethods = <String>{
  // Signed quote, not a payment — but still a signature over
  // page-chosen terms, and there is no compute controller API in
  // this app to reuse. Deferred, not grant-cached.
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
  // FHE surface: fhe.decrypt is plaintext disclosure (upstream
  // itself throws 'circle plaintext disclosure disabled'); the
  // rest have no controller API here and need a dedicated
  // CPU/confirmation design (upstream grant-caches most).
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

// ---------------------------------------------------------------------------
// Signed writes (wave 3)
//
// Implemented: circle.asset_plain, circle.deploy, wallet.send —
// the writes with an existing WalletController API to reuse
// (putCircleAsset / deployCircle / send path). Everything else
// stays in circleBridgeDeferredMethods with its reason.
//
// Model, deliberately stricter than upstream webcli (which layers
// a 5-minute session grant under its per-call PIN prompt):
//   * no read scope, no cached grant — per-call native
//     confirmation for every single write;
//   * payload validated and frozen into a prepared value BEFORE
//     the prompt; the dialog shows that value; execution signs
//     that value (no TOCTOU re-read of page input);
//   * page pinned to its opened circle, plus circles this same
//     browser session created via circle.deploy (upstream's
//     bridgeCreatedCircleIds rule) for asset uploads;
//   * denial is final for the call and returns upstream's
//     cancellation error shape.
// ---------------------------------------------------------------------------

/// Bridge methods that sign. `program.call` predates this wave and
/// keeps its own confirmation; the other three are wave 3.
const circleBridgeWriteMethods = <String>{
  'program.call',
  'circle.asset_plain',
  'circle.deploy',
  'wallet.send',
};

/// Bridge reads answered without any consent grant (webcli's
/// ensureBridgeGrant returns early for these): the page's own
/// context and its own assets.
const circleBridgeGrantFreeMethods = <String>{
  'circle.context',
  'circle.asset',
};

/// Bridge reads answered by the browser itself (not the runtime
/// spec table), each behind its consent scope from
/// [circleBridgeReadScopeOf].
const circleBridgeLocalReadMethods = <String>{
  'circle.info',
  'program.info',
  'program.view',
  'program.storage',
  'wallet.info',
  'wallet.address',
  'wallet.balance',
  'wallet.keys',
  'object.list.read',
  'object.refs.read',
};

/// Every bridge method this build answers: grant-free reads +
/// consent reads (local + runtime spec table) + per-call-confirmed
/// writes. Kept as data so status surfaces (agent bridge_status,
/// docs) report the real surface and tests can prove it stays
/// disjoint from [circleBridgeDeferredMethods].
Set<String> get circleBridgeAnsweredMethods => {
      ...circleBridgeGrantFreeMethods,
      ...circleBridgeLocalReadMethods,
      ...circleBridgeReadSpecs.keys,
      ...circleBridgeWriteMethods,
    };

/// True when [method] must go through per-call native confirmation
/// and must never be answered from a cached read grant.
bool circleBridgeConfirmationRequired(String method) =>
    circleBridgeWriteMethods.contains(method);

/// Upstream cancellation error for a denied write confirmation.
String circleBridgeWriteCancelledError(String method) {
  switch (method) {
    case 'circle.deploy':
      return 'circle deploy cancelled';
    case 'circle.asset_plain':
      return 'circle asset upload cancelled';
    case 'wallet.send':
      return 'wallet.send cancelled';
    default:
      return '$method cancelled';
  }
}

/// Bounds concurrent write-confirmation prompts. A page spamming
/// write requests queues behind the one dialog on screen; past
/// [maxPending] (active + waiting) further writes fail fast with
/// upstream's queue-full shape instead of stacking dialogs.
class CircleBridgeWriteGate {
  CircleBridgeWriteGate({this.maxPending = 4});

  final int maxPending;
  int _pending = 0;

  int get pending => _pending;

  /// Reserves a prompt slot; false when the queue is full.
  bool tryAcquire() {
    if (_pending >= maxPending) return false;
    _pending++;
    return true;
  }

  void release() {
    if (_pending > 0) _pending--;
  }
}

final _octAddressPattern = RegExp(r'^oct[1-9A-HJ-NP-Za-km-z]{44}$');

/// Strict Octra address / circle-id shape (`oct` + 44 base58).
/// Bridge writes use the strict form, not the wallet's loose
/// recipient sanity check: a page-chosen recipient or target must
/// be exactly an address, never approximately one.
bool isStrictOctAddress(String value) => _octAddressPattern.hasMatch(value);

/// Formats raw ou as OCT, mirroring upstream paymentTerms' oct().
String bridgeOctText(BigInt rawOu) {
  final digits = rawOu.toString().padLeft(7, '0');
  final whole = digits.substring(0, digits.length - 6);
  var fraction = digits.substring(digits.length - 6);
  fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  return fraction.isEmpty ? whole : '$whole.$fraction';
}

/// The confirmation dialog body for a bridge write. Every
/// value-moving field the user is approving appears verbatim:
/// requesting circle, signing wallet, network, the caller's
/// [detailLines] (target/path/size, recipient/amount, profile),
/// exact fee, amount and total debit. [feeWarning] is shown when
/// a page-chosen fee exceeds 5x the reference (upstream rule).
String circleBridgeWriteConfirmationText({
  required String requestingCircleId,
  required String action,
  required List<String> detailLines,
  required String fromAddress,
  required String networkLabel,
  required int feeOu,
  BigInt? amountRawOu,
  bool feeExceedsReference = false,
  int? referenceFeeOu,
}) {
  final amount = amountRawOu ?? BigInt.zero;
  final total = amount + BigInt.from(feeOu);
  final lines = <String>[
    'This circle app wants to $action.',
    '',
    'Requesting circle: oct://$requestingCircleId/',
    'From wallet: $fromAddress',
    'Network: $networkLabel',
    ...detailLines,
    'Fee: $feeOu ou (${bridgeOctText(BigInt.from(feeOu))} OCT)',
    if (amountRawOu != null)
      'Amount: ${bridgeOctText(amount)} OCT ($amount ou)',
    'Total debit: ${bridgeOctText(total)} OCT',
    if (feeExceedsReference && referenceFeeOu != null)
      'WARNING: fee exceeds 5 x local reference '
          '($referenceFeeOu ou). Check the fee before approving.',
    '',
    'This signs a real transaction on $networkLabel with your '
        'wallet. Approve only if every value above is exactly '
        'what you expect.',
  ];
  return lines.join('\n');
}

/// Validates a page-chosen fee (`ou`/`fee`) against upstream's
/// paymentTerms bounds, or falls back to [referenceFeeOu] (the
/// node's recommended fee / fixed table fee the caller resolved).
/// Returns the exact fee that will be signed and whether it
/// exceeds 5x the reference (dialog warning).
({int feeOu, bool exceedsReference}) circleBridgeFeeOu(
  Map<String, dynamic> payload, {
  required int referenceFeeOu,
}) {
  final raw = payload['ou'] ?? payload['fee'];
  if (raw == null) return (feeOu: referenceFeeOu, exceedsReference: false);
  final text = raw.toString();
  if (!RegExp(r'^[1-9][0-9]*$').hasMatch(text)) {
    throw StateError('invalid transaction fee');
  }
  final fee = BigInt.parse(text);
  if (fee > BigInt.from(10000000)) {
    throw StateError('invalid transaction fee');
  }
  final feeOu = fee.toInt();
  return (
    feeOu: feeOu,
    exceedsReference: feeOu > 5 * referenceFeeOu,
  );
}

// --- circle.asset_plain -----------------------------------------------------

/// A validated, frozen asset upload. [bytes] is the exact body
/// that will be published; [path] is already canonical, so the
/// controller's re-normalization is a no-op and the dialog path
/// is the signed path.
class BridgeAssetPlainWrite {
  const BridgeAssetPlainWrite({
    required this.circleId,
    required this.path,
    required this.contentType,
    required this.bytes,
  });

  final String circleId;
  final String path;
  final String contentType;
  final Uint8List bytes;
}

final _assetMimePattern = RegExp(r'^[A-Za-z0-9!#$&^_.+-]+/[A-Za-z0-9!#$&^_.+-]+'
    r'(;[ ]*[A-Za-z0-9_-]+=([A-Za-z0-9_.+-]+|"[A-Za-z0-9_. +-]+"))*$');

/// Upstream assetMime: printable ASCII type/subtype, <= 256 chars.
String bridgeAssetMime(Object? raw) {
  if (raw is! String) return '';
  final contentType = raw.trim();
  if (contentType.isEmpty || contentType.length > 256) return '';
  if (!_assetMimePattern.hasMatch(contentType)) return '';
  for (final unit in contentType.codeUnits) {
    if (unit < 0x20 || unit > 0x7e) return '';
  }
  return contentType;
}

/// Upstream assetPath: percent-decode, absolute, `.`/empty
/// segments dropped, `..` refused, <= 1024 chars. '' = refused.
String bridgeAssetPath(Object? rawPath) {
  if (rawPath is! String) return '';
  String decoded;
  try {
    decoded = Uri.decodeComponent(rawPath.trim());
  } catch (_) {
    return '';
  }
  final path = decoded.startsWith('/') ? decoded : '/$decoded';
  final segments =
      path.split('/').where((s) => s.isNotEmpty && s != '.').toList();
  if (segments.contains('..')) return '';
  final normalized = segments.isEmpty ? '/' : '/${segments.join('/')}';
  return normalized.length <= 1024 ? normalized : '';
}

/// Validates a `circle.asset_plain` payload exactly as upstream
/// preparePlainAsset, with the target pinned to the opened circle
/// or a circle this session created. Throws upstream's error
/// shapes; on success the returned write is what gets confirmed
/// and signed.
BridgeAssetPlainWrite prepareBridgeAssetPlain({
  required String activeCircleId,
  required Set<String> createdCircleIds,
  required Map<String, dynamic> payload,
  required int maxBytes,
}) {
  if (payload.containsKey('address')) {
    throw StateError('circle.asset_plain payload rejected');
  }
  final requested = payload['circle_id']?.toString() ?? '';
  final target = requested.isEmpty ? activeCircleId : requested;
  if (!isStrictOctAddress(target) ||
      (target != activeCircleId && !createdCircleIds.contains(target))) {
    throw StateError('circle.asset_plain target denied');
  }
  final path = bridgeAssetPath(payload['path']);
  if (path.isEmpty || path == '/') {
    throw StateError('circle.asset_plain path invalid');
  }
  if (path.startsWith('/.octra/')) {
    throw StateError('circle.asset_plain path reserved');
  }
  final contentType = bridgeAssetMime(payload['content_type']);
  if (contentType.isEmpty) {
    throw StateError('circle.asset_plain content type invalid');
  }
  final encoding = payload['encoding'];
  if (encoding != null && encoding != 'identity') {
    throw StateError('circle.asset_plain encoding must be identity');
  }
  final bodyB64 = payload['body_b64'];
  if (bodyB64 is! String || bodyB64.isEmpty || bodyB64.length % 4 != 0) {
    throw StateError('circle.asset_plain body invalid');
  }
  Uint8List bytes;
  try {
    bytes = base64Decode(bodyB64);
  } catch (_) {
    throw StateError('circle.asset_plain body invalid');
  }
  // Canonical base64 only: re-encoding must reproduce the input,
  // so no alternate-spelling body slips past the size accounting.
  if (base64Encode(bytes) != bodyB64) {
    throw StateError('circle.asset_plain body invalid');
  }
  if (bytes.isEmpty || bytes.length > maxBytes) {
    throw StateError('circle.asset_plain body invalid');
  }
  return BridgeAssetPlainWrite(
    circleId: target,
    path: path,
    contentType: contentType,
    bytes: bytes,
  );
}

/// Exact fee for an asset upload under the controller's put
/// layout: direct single put at or under [directMaxBytes], else
/// [chunkBytes] chunks plus a manifest put. The manifest length
/// is computed from a same-shape manifest (hash fields are fixed
/// 64-hex), so the total shown in the dialog is the total the
/// table will charge — not an estimate.
({int txCount, int totalFeeOu, bool chunked}) bridgeAssetPlainFee(
  BridgeAssetPlainWrite write, {
  required int Function(int rawBytes) feeOf,
  required int directMaxBytes,
  required int chunkBytes,
}) {
  final size = write.bytes.length;
  if (size <= directMaxBytes) {
    return (txCount: 1, totalFeeOu: feeOf(size), chunked: false);
  }
  final chunkSizes = <int>[];
  for (var offset = 0; offset < size; offset += chunkBytes) {
    final end = offset + chunkBytes > size ? size : offset + chunkBytes;
    chunkSizes.add(end - offset);
  }
  final placeholderHash = '0' * 64;
  final manifest = jsonEncode({
    'format': 'octra.circle.asset.chunks.v1',
    'content_type': write.contentType,
    'encoding': 'identity',
    'size_bytes': size.toString(),
    'sha256': placeholderHash,
    'chunks': [
      for (var i = 0; i < chunkSizes.length; i++)
        {
          'path': '/.octra/chunks/$placeholderHash/'
              '${i.toString().padLeft(4, '0')}',
          'size_bytes': chunkSizes[i].toString(),
          'sha256': placeholderHash,
        },
    ],
  });
  var total = feeOf(utf8.encode(manifest).length);
  for (final chunkSize in chunkSizes) {
    total += feeOf(chunkSize);
  }
  return (
    txCount: chunkSizes.length + 1,
    totalFeeOu: total,
    chunked: true,
  );
}

// --- circle.deploy ----------------------------------------------------------

/// A validated, frozen circle deploy. Only the profile is
/// page-chosen; the descriptor body is the controller's fixed
/// webcli-identical template for that profile.
class BridgeDeployWrite {
  const BridgeDeployWrite({required this.sealed});

  final bool sealed;
  String get profile => sealed ? 'sealed' : 'public';
}

BridgeDeployWrite prepareBridgeDeploy(Map<String, dynamic> payload) {
  if (payload.containsKey('address') || payload.containsKey('circle_id')) {
    throw StateError('bridge target override denied');
  }
  final profile = payload['profile']?.toString() ?? 'public';
  if (profile != 'public' && profile != 'sealed') {
    throw StateError('circle.deploy profile must be public or sealed');
  }
  return BridgeDeployWrite(sealed: profile == 'sealed');
}

// --- wallet.send ------------------------------------------------------------

/// A validated, frozen OCT transfer. [amountRawOu] is exact
/// (parsed from the decimal text, never through a double), so
/// the dialog amount is the signed amount.
class BridgeWalletSendWrite {
  const BridgeWalletSendWrite({
    required this.to,
    required this.amountText,
    required this.amountRawOu,
  });

  final String to;
  final String amountText;
  final BigInt amountRawOu;
}

/// Upstream callAmount: OCT decimal text, up to 6 places, exact
/// raw conversion, i64 range.
BigInt bridgeCallAmountRaw(String text) {
  if (!RegExp(r'^(0|[1-9][0-9]{0,12})(\.[0-9]{1,6})?$').hasMatch(text)) {
    throw StateError('amount requires OCT with up to six decimal places');
  }
  final parts = text.split('.');
  final fraction = parts.length > 1 ? parts[1] : '';
  final raw = BigInt.parse(parts[0]) * BigInt.from(1000000) +
      BigInt.parse(fraction.padRight(6, '0'));
  if (raw > BigInt.parse('9223372036854775807')) {
    throw StateError('amount exceeds range');
  }
  return raw;
}

BridgeWalletSendWrite prepareBridgeWalletSend(Map<String, dynamic> payload) {
  if (payload.containsKey('message')) {
    throw StateError('wallet.send message is not supported');
  }
  if (payload.containsKey('address') || payload.containsKey('circle_id')) {
    throw StateError('bridge target override denied');
  }
  final to = payload['to']?.toString() ?? '';
  if (!isStrictOctAddress(to)) {
    throw StateError('wallet.send recipient invalid');
  }
  final amountValue = payload['amount'];
  if (amountValue is! String && amountValue is! num) {
    throw StateError('amount requires OCT with up to six decimal places');
  }
  final amountText = amountValue.toString();
  final amountRawOu = bridgeCallAmountRaw(amountText);
  if (amountRawOu <= BigInt.zero) {
    throw StateError('wallet.send amount must be positive');
  }
  return BridgeWalletSendWrite(
    to: to,
    amountText: amountText,
    amountRawOu: amountRawOu,
  );
}
