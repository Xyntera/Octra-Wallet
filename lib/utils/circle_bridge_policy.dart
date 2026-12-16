import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;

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
  // Signed compute quote, not a payment — but answering it
  // safely needs the whole upstream flow ported: the signed
  // intent digest framing, node-status/validator-proof binding,
  // up to six minutes of signed status polling, and receipt
  // verification of the finished result against the validator
  // set proof (webcli lib/resource_compute_intent.hpp, ~1000
  // lines). Returning an unverified result would be weaker than
  // upstream, and the submit/poll shapes cannot be validated
  // read-only (no executor to test against; submit is
  // state-changing). Deferred until that port can be verified,
  // never grant-cached.
  'compute.request',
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

/// Low-level runtime writes (wave 5): signed zero-amount
/// transactions to the opened circle, prepared by
/// [prepareBridgeRuntimeWrite]. Object writes ride `circle_call`
/// native methods; the rest carry their own op_type and a JSON
/// message, exactly as webcli's server handlers build them.
const circleBridgeRuntimeWriteMethods = <String>{
  'sealed_slot.put',
  'sealed_state.put',
  'slot_policy.put',
  'state_policy.put',
  'state_descriptor.put',
  'balance_cell.put',
  'register_cell.put',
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
  'object.policy.define',
  'object.bind',
  'object.member.attach',
  'object.member.detach',
  'object.transition.apply',
};

/// Bridge methods that sign. `program.call` predates wave 3 and
/// keeps its own confirmation; asset_plain/deploy/wallet.send
/// are wave 3; the runtime writes are wave 5.
const circleBridgeWriteMethods = <String>{
  'program.call',
  'circle.asset_plain',
  'circle.deploy',
  'wallet.send',
  ...circleBridgeRuntimeWriteMethods,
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

// --- Low-level runtime writes (wave 5) --------------------------------------
//
// The 23 writes webcli answers through postWrite: zero-amount
// signed transactions to the opened circle. Field allowlists,
// required-field errors, op_types, native method names, params
// order and default fees mirror webcli's circles.js postWrite +
// main.cpp handlers exactly; the confirmation model does not
// (upstream layers a session grant under a PIN prompt showing
// only method/circle/fee — here every write is prepared, frozen
// and confirmed per call with the full signed message/params).
//
// A prepared write is the exact transaction content: op_type,
// encrypted_data (ciphertext base64 or native method name) and
// the JSON message / params array. The dialog shows that
// content verbatim (ciphertext by length + SHA-256, as with
// asset uploads); execution signs this value, never a re-read
// of page input. Relay claim/cancel additionally embed a wallet
// signature over a subject string built from frozen fields —
// the dialog shows that subject, and the controller signs it at
// execution time with the re-checked signing wallet.

/// Upstream CIRCLE_ASSET_MAX_B64_BYTES: base64 cap for a 32 MiB
/// ciphertext body.
const bridgeCiphertextMaxB64Chars = ((33554432 + 2) ~/ 3) * 4;

/// Display bound for a signed message/params JSON shown in the
/// confirmation dialog (upstream callTerms' params limit). A
/// payload whose signed content cannot be shown in full is
/// refused before any prompt, never truncated into a yes.
const bridgeRuntimeWriteMaxMessageChars = 65536;

class BridgeRuntimeWrite {
  const BridgeRuntimeWrite({
    required this.method,
    required this.circleId,
    required this.opType,
    required this.action,
    required this.feeOu,
    required this.referenceFeeOu,
    required this.feeExceedsReference,
    this.encryptedData,
    this.messageFields,
    this.params,
    this.relaySubject,
    this.ciphertextB64Chars,
    this.ciphertextSha256,
    this.extraDetailLines = const [],
  });

  final String method;

  /// Always the opened circle — runtime writes cannot target
  /// another circle, session-created or otherwise.
  final String circleId;

  /// Transaction op_type (`circle_call` for object writes).
  final String opType;

  /// Dialog verb phrase following "This circle app wants to".
  final String action;
  final int feeOu;
  final int referenceFeeOu;
  final bool feeExceedsReference;

  /// Ciphertext base64 for cell/slot puts, native method name
  /// for object writes, null otherwise.
  final String? encryptedData;

  /// Signed JSON message fields (allowlisted, frozen). Relay
  /// writes gain their `signature` field at execution; every
  /// other field is final here.
  final Map<String, dynamic>? messageFields;

  /// Signed params array for object native calls.
  final List<dynamic>? params;

  /// Exact subject the wallet signs into the message for
  /// relay.claim / relay.cancel, else null.
  final String? relaySubject;

  final int? ciphertextB64Chars;
  final String? ciphertextSha256;
  final List<String> extraDetailLines;

  String get messageJson => jsonEncode(messageFields);
  String get paramsJson => jsonEncode(params);

  /// Confirmation detail lines carrying every signed value:
  /// method, target, operation, the full message/params JSON,
  /// ciphertext identity, relay subject, zero transfer amount.
  List<String> get detailLines => [
        'Method: $method',
        'Target circle: $circleId',
        if (params != null) 'Native method: $encryptedData',
        'Operation: $opType',
        if (ciphertextB64Chars != null)
          'Ciphertext: $ciphertextB64Chars base64 chars, '
              'SHA-256 of base64 text: $ciphertextSha256',
        if (messageFields != null) 'Signed message: $messageJson',
        if (params != null) 'Signed params: $paramsJson',
        if (relaySubject != null) 'Wallet signature over: $relaySubject',
        ...extraDetailLines,
        'Transfer amount: 0 ou (fee only)',
      ];
}

/// Canonical JSON with recursively sorted object keys — the
/// dump webcli's nlohmann::json produces, which is what
/// `proof_receipt_hash` is computed over upstream.
String bridgeCanonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:'
        '${bridgeCanonicalJson(value[k])}').join(',')}}';
  }
  if (value is List) {
    return '[${value.map(bridgeCanonicalJson).join(',')}]';
  }
  return jsonEncode(value);
}

/// Validates and freezes one runtime write. [signingAddress] is
/// the wallet that will sign (relay writes embed it as relay_id
/// and in the signed subject, so it is part of the prepared
/// value the user confirms). [feeOfRawBytes] is the asset fee
/// table, used for the ciphertext-size default fee exactly as
/// upstream postWrite computes its base fee.
BridgeRuntimeWrite prepareBridgeRuntimeWrite({
  required String method,
  required String activeCircleId,
  required String signingAddress,
  required Map<String, dynamic> payload,
  required int Function(int rawBytes) feeOfRawBytes,
}) {
  if (!circleBridgeRuntimeWriteMethods.contains(method)) {
    throw StateError('This circle asked for "$method", which this '
        'build does not support yet.');
  }
  // Page pinned to its opened circle (upstream
  // requireBridgeCircleId): any address override, or a circle_id
  // naming another circle, is denied before anything else.
  final addressOverride = payload['address'];
  if (addressOverride != null &&
      addressOverride != false &&
      addressOverride.toString().isNotEmpty) {
    throw StateError('bridge target override denied');
  }
  final requestedCircle = payload['circle_id'];
  if (requestedCircle != null &&
      requestedCircle.toString().isNotEmpty &&
      requestedCircle.toString() != activeCircleId) {
    throw StateError('bridge target override denied');
  }

  String reqString(String field, String requiredError) {
    final value = payload[field];
    if (value is! String || value.isEmpty) {
      throw StateError(requiredError);
    }
    return value;
  }

  // Optional string upstream reads with body.value<string>(""):
  // absent/empty omits the field; a non-string is refused here
  // (upstream's handler throws on the type mismatch).
  String optString(String field) {
    final value = payload[field];
    if (value == null) return '';
    if (value is! String) {
      throw StateError('$method field invalid: $field');
    }
    return value;
  }

  // Upstream read_optional_scalar: string or integer epoch,
  // rendered as text; anything else (or empty) omits the field.
  String optScalar(String field) {
    final value = payload[field];
    if (value is String) return value;
    if (value is int) return value.toString();
    return '';
  }

  String reqScalar(String field, String requiredError) {
    final value = optScalar(field);
    if (value.isEmpty) throw StateError(requiredError);
    return value;
  }

  bool optBool(String field) {
    final value = payload[field];
    if (value == null) return false;
    if (value is! bool) {
      throw StateError('$method field invalid: $field');
    }
    return value;
  }

  // Fields upstream copies verbatim when present (any JSON
  // value). The copy is deep-frozen through a JSON round trip so
  // later page mutation cannot reach the prepared value, and
  // non-JSON values are refused.
  void copyVerbatim(Map<String, dynamic> into, List<String> fields) {
    for (final field in fields) {
      if (!payload.containsKey(field)) continue;
      try {
        into[field] = jsonDecode(jsonEncode(payload[field]));
      } catch (_) {
        throw StateError('$method field invalid: $field');
      }
    }
  }

  void putOpt(Map<String, dynamic> into, String field, String value) {
    if (value.isNotEmpty) into[field] = value;
  }

  String? ciphertext;
  String ciphertextField(String requiredError) {
    final value = reqString('ciphertext_b64', requiredError);
    if (value.length > bridgeCiphertextMaxB64Chars) {
      throw StateError('circle asset body exceeds max encoded size');
    }
    ciphertext = value;
    return value;
  }

  // Upstream circle_cell_proof_payload (balance/register cells).
  void cellProof(Map<String, dynamic> into) {
    copyVerbatim(into, const [
      'proof_kind',
      'zero_proof',
      'range_proof',
      'amount_commitment',
      'intent_id',
    ]);
    if (!payload.containsKey('proof_receipt')) {
      if (payload.containsKey('proof_receipt_hash')) {
        throw StateError('proof_receipt_hash requires proof_receipt');
      }
      return;
    }
    final receipt = payload['proof_receipt'];
    if (receipt is! Map) {
      throw StateError('proof_receipt must be an object');
    }
    final frozen = jsonDecode(jsonEncode(receipt)) as Map<String, dynamic>;
    final hash = crypto_hash.sha256
        .convert(utf8.encode(bridgeCanonicalJson(frozen)))
        .toString();
    if (payload.containsKey('proof_receipt_hash') &&
        payload['proof_receipt_hash'].toString() != hash) {
      throw StateError('proof_receipt_hash does not match proof_receipt');
    }
    into['proof_receipt'] = frozen;
    into['proof_receipt_hash'] = hash;
  }

  // Shared optional tail of the two cell puts.
  void cellTail(Map<String, dynamic> into) {
    copyVerbatim(into, const [
      'content_type',
      'encoding',
      'padding_class',
      'delivery_key_id',
    ]);
    putOpt(into, 'activate_after_epoch', optScalar('activate_after_epoch'));
    putOpt(into, 'expire_after_epoch', optScalar('expire_after_epoch'));
    copyVerbatim(into, const [
      'metadata_mode',
      'codec',
      'schema_hash',
      'subject_addr',
      'mutable_state',
      'hfhe_profile',
    ]);
    cellProof(into);
  }

  var opType = '';
  var action = '';
  Map<String, dynamic>? message;
  List<dynamic>? params;
  String? encryptedData;
  String? relaySubject;
  var extraLines = const <String>[];

  switch (method) {
    case 'sealed_slot.put':
    case 'sealed_state.put':
      // Both bridge methods land on upstream's sealed_slot_put
      // handler; exactly one of slot_ref/state_ref names the
      // target, whichever method the page called.
      const required = 'circle_id, content_type, ciphertext_b64, '
          'key_id, and plaintext_hash required';
      final slotRef = optString('slot_ref');
      final stateRef = optString('state_ref');
      final contentType = reqString('content_type', required);
      ciphertextField(required);
      final keyId = reqString('key_id', required);
      final plaintextHash = reqString('plaintext_hash', required);
      if ((slotRef.isEmpty && stateRef.isEmpty) ||
          (slotRef.isNotEmpty && stateRef.isNotEmpty)) {
        throw StateError('provide exactly one of slot_ref or state_ref');
      }
      opType = 'circle_sealed_slot_put';
      action = method == 'sealed_slot.put'
          ? 'write a sealed slot'
          : 'write sealed state';
      message = <String, dynamic>{
        if (slotRef.isNotEmpty) 'slot_ref': slotRef,
        if (stateRef.isNotEmpty) 'state_ref': stateRef,
        'content_type': contentType,
        'key_id': keyId,
        'plaintext_hash': plaintextHash,
      };
      putOpt(message, 'encoding', optString('encoding'));
      putOpt(message, 'padding_class', optString('padding_class'));
      putOpt(
          message, 'activate_after_epoch', optScalar('activate_after_epoch'));
      putOpt(message, 'expire_after_epoch', optScalar('expire_after_epoch'));
      putOpt(message, 'metadata_mode', optString('metadata_mode'));
      encryptedData = ciphertext;
    case 'slot_policy.put':
    case 'state_policy.put':
      final slotRef = optString('slot_ref');
      final stateRef = optString('state_ref');
      if ((slotRef.isEmpty && stateRef.isEmpty) ||
          (slotRef.isNotEmpty && stateRef.isNotEmpty)) {
        throw StateError('provide exactly one of slot_ref or state_ref');
      }
      opType = 'circle_slot_policy_put';
      action = method == 'slot_policy.put'
          ? 'set a slot policy'
          : 'set a state policy';
      message = <String, dynamic>{
        if (slotRef.isNotEmpty) 'slot_ref': slotRef,
        if (stateRef.isNotEmpty) 'state_ref': stateRef,
      };
      putOpt(message, 'delivery_key_id', optString('delivery_key_id'));
      putOpt(
          message, 'activate_after_epoch', optScalar('activate_after_epoch'));
      putOpt(message, 'expire_after_epoch', optScalar('expire_after_epoch'));
      if (optBool('tombstone')) message['tombstone'] = true;
      if (optBool('revoked')) message['revoked'] = true;
    case 'state_descriptor.put':
      const required = 'circle_id and state_ref required';
      opType = 'circle_state_descriptor_put';
      action = 'set a state descriptor';
      message = <String, dynamic>{
        'state_ref': reqString('state_ref', required),
      };
      copyVerbatim(message, const [
        'state_class',
        'codec',
        'schema_hash',
        'subject_addr',
        'hfhe_profile',
        'mutable_state',
      ]);
    case 'balance_cell.put':
      const required = 'circle_id, state_ref, ciphertext_b64, key_id, '
          'plaintext_hash, ciphertext_commitment, and '
          'amount_commitment required';
      final stateRef = reqString('state_ref', required);
      ciphertextField(required);
      opType = 'circle_balance_cell_put';
      action = 'write a balance cell';
      message = <String, dynamic>{
        'state_ref': stateRef,
        'key_id': reqString('key_id', required),
        'plaintext_hash': reqString('plaintext_hash', required),
        'ciphertext_commitment': reqString('ciphertext_commitment', required),
        'amount_commitment': reqString('amount_commitment', required),
      };
      cellTail(message);
      encryptedData = ciphertext;
    case 'register_cell.put':
      const required = 'circle_id, state_ref, ciphertext_b64, key_id, '
          'plaintext_hash, and ciphertext_commitment required';
      final stateRef = reqString('state_ref', required);
      ciphertextField(required);
      opType = 'circle_register_cell_put';
      action = 'write a register cell';
      message = <String, dynamic>{
        'state_ref': stateRef,
        'key_id': reqString('key_id', required),
        'plaintext_hash': reqString('plaintext_hash', required),
        'ciphertext_commitment': reqString('ciphertext_commitment', required),
      };
      cellTail(message);
      encryptedData = ciphertext;
    case 'transport_policy.put':
      opType = 'circle_transport_policy_put';
      action = 'set the transport policy';
      message = <String, dynamic>{};
      copyVerbatim(message, const [
        'relay_mode',
        'lease_class',
        'claim_strategy',
        'claim_topology',
        'quorum_mode',
        'ingress_strategy',
        'quorum_threshold',
        'quorum_weight_threshold',
        'max_active_claims',
        'relay_allowlist',
        'relay_weights',
        'max_claim_window_epochs',
        'max_response_bytes',
        'require_response_ciphertext',
        'require_external_receipt',
        'accepted_result_codes',
      ]);
    case 'hfhe_policy.put':
      opType = 'circle_hfhe_policy_put';
      action = 'set the HFHE policy';
      message = <String, dynamic>{};
      copyVerbatim(message, const [
        'load_pk_mode',
        'encrypt_mode',
        'decrypt_mode',
        'cipher_arithmetic_mode',
        'commit_mode',
        'pedersen_mode',
        'cipher_serde_mode',
        'pubkey_serde_mode',
        'verify_zero_mode',
        'verify_range_mode',
        'verify_bound_mode',
        'proof_receipt_signer_mode',
        'proof_receipt_class',
        'pk_allowlist',
        'require_live_key_policy',
        'require_receipt_transport_binding',
        'encrypt_proof',
        'decrypt_proof',
      ]);
    case 'key_policy.put':
      const required = 'circle_id and key_id required';
      opType = 'circle_key_policy_put';
      action = 'set a key policy';
      message = <String, dynamic>{
        'key_id': reqString('key_id', required),
      };
      copyVerbatim(
          message, const ['activate_after_epoch', 'expire_after_epoch']);
      message['revoked'] = optBool('revoked');
      message['erased'] = optBool('erased');
    case 'key.grant':
      const required = 'circle_id and key_id required';
      opType = 'circle_key_grant';
      action = 'grant a circle key';
      message = <String, dynamic>{
        'key_id': reqString('key_id', required),
      };
      copyVerbatim(
          message, const ['activate_after_epoch', 'expire_after_epoch']);
    case 'key.extend':
      const required = 'circle_id, key_id, and expire_after_epoch required';
      final keyId = reqString('key_id', required);
      if (!payload.containsKey('expire_after_epoch')) {
        throw StateError(required);
      }
      opType = 'circle_key_extend';
      action = 'extend a circle key';
      message = <String, dynamic>{'key_id': keyId};
      copyVerbatim(message, const ['expire_after_epoch']);
    case 'key.revoke':
    case 'key.erase':
      const required = 'circle_id and key_id required';
      final keyId = reqString('key_id', required);
      final erase = method == 'key.erase';
      opType = erase ? 'circle_key_erase' : 'circle_key_revoke';
      action = erase ? 'ERASE a circle key' : 'REVOKE a circle key';
      message = <String, dynamic>{'key_id': keyId};
      extraLines = [
        'WARNING: this ${erase ? 'erases' : 'revokes'} key "$keyId" '
            'for this circle. Sealed data under it may become '
            'unreadable.',
      ];
    case 'outbox.open':
      const required = 'circle_id, intent_id, expiry_epoch, '
          'relay_policy_hash, payload_hash, max_response_bytes, '
          'and fee_budget required';
      opType = 'circle_outbox_open';
      action = 'open an outbox intent';
      message = <String, dynamic>{
        'intent_id': reqString('intent_id', required),
        'expiry_epoch': reqScalar('expiry_epoch', required),
        'relay_policy_hash': reqString('relay_policy_hash', required),
        'payload_hash': reqString('payload_hash', required),
        'max_response_bytes': reqScalar('max_response_bytes', required),
        'fee_budget': reqScalar('fee_budget', required),
      };
      putOpt(
          message, 'ciphertext_blob_hash', optString('ciphertext_blob_hash'));
      putOpt(message, 'delivery_key_id', optString('delivery_key_id'));
      putOpt(message, 'route_hint', optString('route_hint'));
      putOpt(
          message, 'callback_policy_hash', optString('callback_policy_hash'));
      extraLines = [
        'Fee budget authorized in the signed message: '
            '${message['fee_budget']} (relay fees may be drawn '
            'against it)',
      ];
    case 'ingress.commit':
      const required = 'circle_id, intent_id, relay_id, '
          'ingress_nonce, response_payload_hash, '
          'response_size_bytes, and signature required';
      final resultCode = payload['result_code'];
      if (resultCode != null && resultCode is! int) {
        throw StateError('$method field invalid: result_code');
      }
      opType = 'circle_ingress_commit';
      action = 'commit an ingress result';
      message = <String, dynamic>{
        'intent_id': reqString('intent_id', required),
        'relay_id': reqString('relay_id', required),
        'ingress_nonce': reqScalar('ingress_nonce', required),
        'result_code': resultCode ?? 0,
        'response_payload_hash': reqString('response_payload_hash', required),
        'response_size_bytes': reqScalar('response_size_bytes', required),
        'signature': reqString('signature', required),
      };
      putOpt(message, 'response_ciphertext_blob_hash',
          optString('response_ciphertext_blob_hash'));
      putOpt(
          message, 'external_receipt_hash', optString('external_receipt_hash'));
      extraLines = const [
        'The signature in the message is supplied by the page '
            '(the relay\'s), not made by your wallet; your wallet '
            'signs and pays for this transaction.',
      ];
    case 'relay.claim':
      const required = 'circle_id, intent_id, claim_epoch, and '
          'claim_expiry_epoch required';
      final intentId = reqString('intent_id', required);
      final claimEpoch = reqScalar('claim_epoch', required);
      final claimExpiry = reqScalar('claim_expiry_epoch', required);
      opType = 'circle_relay_claim';
      action = 'claim a relay intent as your wallet';
      relaySubject = 'octra_circle_relay_claim|$activeCircleId|'
          '$intentId|$signingAddress|$claimEpoch|$claimExpiry';
      message = <String, dynamic>{
        'intent_id': intentId,
        'relay_id': signingAddress,
        'claim_epoch': claimEpoch,
        'claim_expiry_epoch': claimExpiry,
      };
    case 'relay.cancel':
      const required = 'circle_id, intent_id, and cancel_epoch required';
      const allowedReasons = {
        'relay_cancelled',
        'owner_cancelled',
        'intent_expired',
        'claim_expired',
        'claim_set_exhausted',
        'delivery_key_inactive',
        'delivery_key_expired',
        'delivery_key_revoked',
        'delivery_key_erased',
      };
      final intentId = reqString('intent_id', required);
      final cancelEpoch = reqScalar('cancel_epoch', required);
      final reasonValue = payload['reason'];
      if (reasonValue != null && reasonValue is! String) {
        throw StateError('$method field invalid: reason');
      }
      final reason = (reasonValue as String?) ?? 'relay_cancelled';
      if (!allowedReasons.contains(reason)) {
        throw StateError('invalid relay cancel reason');
      }
      final relatedKeyId = optString('related_key_id');
      opType = 'circle_relay_cancel';
      action = 'cancel a relay claim';
      relaySubject = 'octra_circle_relay_cancel|$activeCircleId|'
          '$intentId|$signingAddress|$cancelEpoch|$reason|'
          '$relatedKeyId';
      message = <String, dynamic>{
        'intent_id': intentId,
        'relay_id': signingAddress,
        'cancel_epoch': cancelEpoch,
        'reason': reason,
        if (relatedKeyId.isNotEmpty) 'related_key_id': relatedKeyId,
      };
    case 'object.policy.define':
    case 'object.bind':
    case 'object.member.attach':
    case 'object.member.detach':
    case 'object.transition.apply':
      // Object writes are circle_call native methods; params are
      // built from named fields in upstream callTerms order,
      // with its method/amount override refusals.
      const nativeMethods = {
        'object.policy.define': 'define_object_policy_native',
        'object.bind': 'bind_object_native',
        'object.member.attach': 'attach_object_member_native',
        'object.member.detach': 'detach_object_member_native',
        'object.transition.apply': 'apply_object_transition_native',
      };
      final nativeMethod = nativeMethods[method]!;
      final methodOverride = payload['method'];
      if (methodOverride != null &&
          methodOverride.toString().isNotEmpty &&
          methodOverride.toString() != nativeMethod) {
        throw StateError('bridge method override denied');
      }
      if (payload.containsKey('amount') && payload['amount'] != '0') {
        throw StateError('management call amount must be zero');
      }
      // A page-supplied params array is ignored upstream (params
      // are built from the named fields, and the dialog shows
      // the built array); params_raw is refused outright.
      if (payload.containsKey('params_raw')) {
        throw StateError('params_raw cannot be combined with params or '
            'management calls');
      }
      String text(String field) {
        final value = payload[field];
        if (value == null) return '';
        if (value is! String) {
          throw StateError('invalid program field: $field');
        }
        return value;
      }

      int integer(String field) {
        final value = payload[field];
        if (value == null) return 0;
        if (value is! int || value < 0 || value > 2147483647) {
          throw StateError('invalid program field: $field');
        }
        return value;
      }

      bool boolean(String field) {
        final value = payload[field];
        if (value is! bool) {
          throw StateError('invalid program field: $field');
        }
        return value;
      }

      void requireNonEmpty(List<String> fields, String required) {
        for (final field in fields) {
          if (text(field).isEmpty) throw StateError(required);
        }
      }

      opType = 'circle_call';
      encryptedData = nativeMethod;
      switch (method) {
        case 'object.policy.define':
          const required = 'circle_id, object_ref, transition_mode, '
              'required_proof_kind, member_quorum, allow_detach, '
              'and allow_root_state_rotation required';
          requireNonEmpty(
              const ['object_ref', 'transition_mode', 'required_proof_kind'],
              required);
          if (!payload.containsKey('member_quorum')) {
            throw StateError(required);
          }
          action = 'define an object policy';
          params = [
            text('object_ref'),
            text('delivery_key_id'),
            integer('activate_after_epoch'),
            integer('expire_after_epoch'),
            text('transition_mode'),
            text('required_proof_kind'),
            integer('member_quorum'),
            boolean('allow_detach'),
            boolean('allow_root_state_rotation'),
          ];
        case 'object.bind':
          const required = 'circle_id, object_ref, state_ref, '
              'transition_ref, and status required';
          requireNonEmpty(
              const ['object_ref', 'state_ref', 'transition_ref', 'status'],
              required);
          action = 'bind an object';
          params = [
            text('object_ref'),
            text('state_ref'),
            text('transition_ref'),
            text('status'),
          ];
        case 'object.member.attach':
          const required = 'circle_id, object_ref, member_ref, '
              'state_ref, member_kind, state_class, codec, and '
              'status required';
          requireNonEmpty(const [
            'object_ref',
            'member_ref',
            'state_ref',
            'member_kind',
            'state_class',
            'codec',
            'status',
          ], required);
          action = 'attach an object member';
          params = [
            text('object_ref'),
            text('member_ref'),
            text('state_ref'),
            text('member_kind'),
            text('state_class'),
            text('codec'),
            text('status'),
          ];
        case 'object.member.detach':
          const required = 'circle_id, object_ref, and member_ref required';
          requireNonEmpty(const ['object_ref', 'member_ref'], required);
          action = 'detach an object member';
          params = [text('object_ref'), text('member_ref')];
        case 'object.transition.apply':
          const required = 'circle_id, transition_ref, object_ref, '
              'next_state_ref, status, and intent_id required';
          requireNonEmpty(const [
            'transition_ref',
            'object_ref',
            'next_state_ref',
            'status',
            'intent_id',
          ], required);
          action = 'apply an object transition';
          params = [
            text('transition_ref'),
            text('object_ref'),
            text('previous_state_ref'),
            text('next_state_ref'),
            text('member_bundle'),
            text('touched_members_hash'),
            text('proof_kind'),
            text('proof_receipt_hash'),
            text('status'),
            text('intent_id'),
          ];
      }
  }

  // The signed content must be showable in full in the dialog.
  final signedJson = message != null ? jsonEncode(message) : jsonEncode(params);
  if (signedJson.length > bridgeRuntimeWriteMaxMessageChars) {
    throw StateError(params != null
        ? 'program parameters exceed display limit'
        : '$method message exceeds display limit');
  }

  // Default fee mirrors upstream postWrite's base fee (and the
  // node's recommended minimums, probed read-only on devnet
  // 2026-12-16: 1000 for policy/key/call ops, 3000 for
  // outbox/ingress, asset table for ciphertext puts). A
  // page-chosen ou/fee is bounded exactly as wave 3.
  final ciphertextText = ciphertext;
  final referenceFeeOu = ciphertextText != null
      ? feeOfRawBytes(((ciphertextText.length + 3) ~/ 4) * 3)
      : (method == 'outbox.open' ||
              method == 'ingress.commit' ||
              method == 'relay.claim' ||
              method == 'relay.cancel')
          ? 3000
          : 1000;
  final fee = circleBridgeFeeOu(payload, referenceFeeOu: referenceFeeOu);

  return BridgeRuntimeWrite(
    method: method,
    circleId: activeCircleId,
    opType: opType,
    action: action,
    feeOu: fee.feeOu,
    referenceFeeOu: referenceFeeOu,
    feeExceedsReference: fee.exceedsReference,
    encryptedData: encryptedData,
    messageFields: message,
    params: params,
    relaySubject: relaySubject,
    ciphertextB64Chars: ciphertextText?.length,
    ciphertextSha256: ciphertextText == null
        ? null
        : crypto_hash.sha256.convert(utf8.encode(ciphertextText)).toString(),
    extraDetailLines: extraLines,
  );
}
