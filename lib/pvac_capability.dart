/// Node-capability-driven PVAC profile selection.
///
/// The PVAC key profile ('legacy' vs 'extended') used to be hardcoded
/// by network name (devnet extended, mainnet legacy). That broke when
/// mainnet upgraded to the v3.0.0 node generation: the legacy
/// `octra_registerPvacPubkey` RPC is refused there ("pvac pubkey
/// registration must be submitted as a canonical key_switch
/// transaction"), exactly as devnet already refused it.
///
/// The profile now follows what the connected node says about
/// itself:
///
///  * `octra_pvacMigrationStatus` is the strongest signal — a node
///    answering `proof_math: "wide"` with `target_key_class:
///    "current"` runs the extended profile; a legacy target class
///    means the legacy profile.
///  * `octra_runtimeVersion` is next — node generation 3+ (or
///    consensus profile 16, the v3 activation profile on both
///    networks) is extended; a parsed pre-3 node version is legacy.
///  * When neither answers (old node, method-not-found, unreachable),
///    the caller falls back to the historical network-name default.
///
/// Everything in this file is pure parsing/decision logic so the
/// schema variants can be unit-tested without a node. The two live
/// schemas differ slightly (verified 2026-12-16): mainnet's
/// migration status carries `key_switch_admitted` /
/// `can_keyed_migrate`, devnet's carries `can_v3_migrate` /
/// `entitlement_*`; the fields read here are common to both.
library;

/// What the connected node told us about its PVAC generation.
class PvacNodeCapability {
  const PvacNodeCapability({
    required this.profile,
    required this.fromNode,
    this.nodeVersion,
    this.consensusProfile,
    this.proofMath,
    this.targetKeyClass,
    this.migrationRoute,
  });

  /// 'extended' or 'legacy' — the profile the native core must use.
  final String profile;

  /// True when [profile] came from the node's own answer; false when
  /// it is the network-name fallback because the node did not answer
  /// (or answered inconclusively).
  final bool fromNode;

  final String? nodeVersion;
  final int? consensusProfile;
  final String? proofMath;
  final String? targetKeyClass;
  final String? migrationRoute;

  bool get isExtended => profile == 'extended';

  @override
  String toString() => 'PvacNodeCapability($profile, '
      '${fromNode ? 'node' : 'fallback'}'
      '${nodeVersion != null ? ', node $nodeVersion' : ''}'
      '${consensusProfile != null ? ', profile $consensusProfile' : ''})';
}

/// Selects the PVAC profile from node answers. Either map may be
/// null (method missing / request failed / non-map result).
PvacNodeCapability pvacCapabilityFromNode({
  Map<String, dynamic>? runtimeVersion,
  Map<String, dynamic>? migrationStatus,
  required String fallbackProfile,
}) {
  final proofMath = migrationStatus?['proof_math']?.toString();
  final targetKeyClass = migrationStatus?['target_key_class']?.toString();
  final migrationRoute = migrationStatus?['migration_route']?.toString();
  final nodeVersion = runtimeVersion?['node_version']?.toString();
  final consensusProfile =
      int.tryParse(runtimeVersion?['consensus_profile']?.toString() ?? '');

  PvacNodeCapability result(String profile, bool fromNode) =>
      PvacNodeCapability(
        profile: profile,
        fromNode: fromNode,
        nodeVersion: nodeVersion,
        consensusProfile: consensusProfile,
        proofMath: proofMath,
        targetKeyClass: targetKeyClass,
        migrationRoute: migrationRoute,
      );

  // Migration status speaks directly about PVAC: trust it first.
  if (proofMath == 'wide' && targetKeyClass == 'current') {
    return result('extended', true);
  }
  if (targetKeyClass == 'legacy' ||
      proofMath == 'narrow' ||
      proofMath == 'legacy') {
    return result('legacy', true);
  }
  if (migrationRoute != null && migrationRoute.isNotEmpty) {
    // Only the extended generation reports a migration route at all.
    return result('extended', true);
  }

  // Runtime version: generation 3 is the extended-profile node on
  // both networks (consensus profile 16 at activation).
  final major = int.tryParse((nodeVersion ?? '').split('.').first);
  if (major != null) {
    return result(major >= 3 ? 'extended' : 'legacy', true);
  }
  if (consensusProfile != null && consensusProfile >= 16) {
    return result('extended', true);
  }

  return result(fallbackProfile, false);
}

/// Decision for a canonical `key_switch` registration, from an
/// `octra_pvacMigrationStatus` answer for the account.
class PvacKeySwitchDecision {
  const PvacKeySwitchDecision._(this.allowed, this.guidedStop, this.reason);

  const PvacKeySwitchDecision.allow()
      : this._(true, false, 'direct key_switch');

  const PvacKeySwitchDecision.stop(String reason) : this._(false, true, reason);

  /// True when the direct key_switch route may be submitted.
  final bool allowed;

  /// True when the account holds legacy PVAC state that needs the
  /// cipher-proof migration this build does not produce. The UI
  /// shows [pvacLegacyMigrationGuidance] instead of a raw error.
  final bool guidedStop;

  final String reason;
}

/// Plain-language guided stop for legacy accounts on an extended
/// node. Deliberately honest: the encrypted balance is not lost, it
/// just cannot be moved by this build yet.
const String pvacLegacyMigrationGuidance =
    'This account has a private (encrypted) balance from before the '
    'network upgrade. Moving it to the new encryption key needs a '
    'special migration proof that this version of Octra Wallet does '
    'not create yet, so private features are paused for this account '
    'rather than risking the balance. Your funds are not lost. '
    'To migrate now, use the official webcli wallet, which supports '
    'the full migration; afterwards this wallet will pick the new '
    'key up automatically.';

/// Decides whether [status] permits the direct key_switch route.
///
/// The direct route covers fresh accounts (no key, empty cipher) and
/// current-key accounts. Anything else — a legacy key class, a
/// non-empty legacy cipher, a non-direct migration route — is the
/// cipher-proof migration and gets the guided stop.
///
/// `can_key_switch` is intentionally NOT a gate: on the upgraded
/// mainnet it reads false for a fresh/empty account (verified live
/// 2026-12-16, `key_switch_admitted: false` alongside
/// `migration_route: "direct_key_switch"`), while devnet reads true
/// for the same account shape. webcli likewise submits the empty
/// key_switch without consulting it. The node remains the final
/// arbiter and its rejection is surfaced verbatim.
PvacKeySwitchDecision pvacKeySwitchDecision(Map<String, dynamic> status) {
  final keyClass = status['key_class']?.toString() ?? '';
  final cipherClass = status['cipher_class']?.toString() ?? '';
  final route = status['migration_route']?.toString() ?? '';

  if (route.isNotEmpty && route != 'direct_key_switch') {
    return PvacKeySwitchDecision.stop('migration_route=$route');
  }
  if (keyClass != 'missing' && keyClass != 'current') {
    return PvacKeySwitchDecision.stop('key_class=$keyClass');
  }
  if (cipherClass != 'empty' && cipherClass != 'current') {
    return PvacKeySwitchDecision.stop('cipher_class=$cipherClass');
  }
  return const PvacKeySwitchDecision.allow();
}

/// True when [status] shows legacy PVAC state on this account —
/// used to tell a legacy-key account apart from a genuine
/// different-seed key conflict when the on-chain key does not match
/// the locally derived extended key.
bool pvacStatusShowsLegacyState(Map<String, dynamic> status) =>
    pvacKeySwitchDecision(status).guidedStop;
