import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/pvac_capability.dart';

// Fixtures trimmed from live read-only probes, 2026-12-16:
// mainnet https://octra.network/rpc and devnet node
// http://78.47.214.204:8080/rpc, empty probe account
// oct11111111111111111111111111111111111111111111.
const mainnetRuntime = <String, dynamic>{
  'schema': 'octra-runtime-release',
  'schema_version': 1,
  'node': 'octra',
  'node_version': '3.0.0',
  'consensus_profile': 16,
  'chain_id': 'octra-mainnet',
  'profile_epoch': 2681369,
  'runtime_profiles': [
    {'from_epoch': 0, 'hash': '82c16f'},
    {'from_epoch': 2632742, 'hash': '19eaf5'},
  ],
};

const devnetRuntime = <String, dynamic>{
  'schema': 'octra-runtime-release-v1',
  'schema_version': 1,
  'node': 'octra',
  'node_version': '3.0.0',
  'consensus_profile': 16,
  'chain_id': 'octra-devnet-9871-cluster',
  'profile_epoch': 2075536,
};

// Mainnet schema: key_switch_admitted / can_keyed_migrate, and
// can_key_switch reads false for a fresh empty account.
const mainnetMigrationFresh = <String, dynamic>{
  'address': 'oct11111111111111111111111111111111111111111111',
  'proof_math': 'wide',
  'proof_key': true,
  'cipher_format': 'empty',
  'cipher_class': 'empty',
  'key_class': 'missing',
  'target_key_class': 'current',
  'migration_route': 'direct_key_switch',
  'key_switch_admitted': false,
  'can_key_switch': false,
  'can_keyed_migrate': false,
  'can_owner_proof_migrate': false,
  'can_cipher_proof_migrate': false,
  'reason': 'encrypted balance is empty',
};

// Devnet schema: can_v3_migrate / entitlement_*, can_key_switch true
// for the same fresh account shape.
const devnetMigrationFresh = <String, dynamic>{
  'address': 'oct11111111111111111111111111111111111111111111',
  'proof_math': 'wide',
  'proof_key': true,
  'cipher_format': 'empty',
  'cipher_class': 'empty',
  'key_class': 'missing',
  'target_key_class': 'current',
  'migration_route': 'direct_key_switch',
  'can_key_switch': true,
  'can_v3_migrate': false,
  'can_owner_proof_migrate': false,
  'can_cipher_proof_migrate': false,
  'entitlement_activation_epoch': 1260767,
  'reason': 'encrypted balance is empty',
};

void main() {
  group('capability parsing', () {
    test('mainnet runtime answer selects extended over legacy fallback', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: mainnetRuntime,
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'extended');
      expect(cap.fromNode, isTrue);
      expect(cap.nodeVersion, '3.0.0');
      expect(cap.consensusProfile, 16);
    });

    test('devnet runtime schema variant selects extended', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: devnetRuntime,
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'extended');
      expect(cap.fromNode, isTrue);
    });

    test('mainnet migration schema selects extended', () {
      final cap = pvacCapabilityFromNode(
        migrationStatus: mainnetMigrationFresh,
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'extended');
      expect(cap.fromNode, isTrue);
      expect(cap.proofMath, 'wide');
      expect(cap.migrationRoute, 'direct_key_switch');
    });

    test('devnet migration schema selects extended', () {
      final cap = pvacCapabilityFromNode(
        migrationStatus: devnetMigrationFresh,
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'extended');
      expect(cap.fromNode, isTrue);
    });

    test('pre-v3 node version selects legacy over extended fallback', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: const {'node_version': '2.4.1'},
        fallbackProfile: 'extended',
      );
      expect(cap.profile, 'legacy');
      expect(cap.fromNode, isTrue);
    });

    test('legacy target key class selects legacy', () {
      final cap = pvacCapabilityFromNode(
        migrationStatus: const {
          'proof_math': 'narrow',
          'target_key_class': 'legacy',
        },
        fallbackProfile: 'extended',
      );
      expect(cap.profile, 'legacy');
      expect(cap.fromNode, isTrue);
    });

    test('migration answer outranks runtime answer', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: mainnetRuntime,
        migrationStatus: const {'target_key_class': 'legacy'},
        fallbackProfile: 'extended',
      );
      expect(cap.profile, 'legacy');
    });

    test('no answer falls back to the network-name default', () {
      for (final fallback in ['legacy', 'extended']) {
        final cap = pvacCapabilityFromNode(fallbackProfile: fallback);
        expect(cap.profile, fallback);
        expect(cap.fromNode, isFalse);
      }
    });

    test('inconclusive answers fall back', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: const {'node': 'octra'},
        migrationStatus: const {'address': 'oct111'},
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'legacy');
      expect(cap.fromNode, isFalse);
    });

    test('consensus profile 16 alone selects extended', () {
      final cap = pvacCapabilityFromNode(
        runtimeVersion: const {'consensus_profile': 16},
        fallbackProfile: 'legacy',
      );
      expect(cap.profile, 'extended');
      expect(cap.fromNode, isTrue);
    });
  });

  group('key_switch decision', () {
    test(
        'fresh mainnet account: direct route allowed despite '
        'can_key_switch/key_switch_admitted false', () {
      final d = pvacKeySwitchDecision(mainnetMigrationFresh);
      expect(d.allowed, isTrue);
      expect(d.guidedStop, isFalse);
    });

    test('fresh devnet account: direct route allowed', () {
      expect(pvacKeySwitchDecision(devnetMigrationFresh).allowed, isTrue);
    });

    test('current key + current cipher allowed', () {
      final d = pvacKeySwitchDecision(const {
        'key_class': 'current',
        'cipher_class': 'current',
        'migration_route': 'direct_key_switch',
        'can_key_switch': true,
      });
      expect(d.allowed, isTrue);
    });

    test('legacy key class triggers guided stop', () {
      final status = {...mainnetMigrationFresh, 'key_class': 'legacy'};
      final d = pvacKeySwitchDecision(status);
      expect(d.allowed, isFalse);
      expect(d.guidedStop, isTrue);
      expect(pvacStatusShowsLegacyState(status), isTrue);
    });

    test('legacy cipher class triggers guided stop', () {
      final d = pvacKeySwitchDecision(const {
        'key_class': 'missing',
        'cipher_class': 'legacy',
        'migration_route': 'direct_key_switch',
      });
      expect(d.guidedStop, isTrue);
    });

    test('non-direct migration route triggers guided stop', () {
      for (final route in [
        'cipher_proof_migration',
        'history_migration',
        'bound_migration',
      ]) {
        final d = pvacKeySwitchDecision({
          'key_class': 'current',
          'cipher_class': 'current',
          'migration_route': route,
        });
        expect(d.allowed, isFalse, reason: route);
        expect(d.guidedStop, isTrue, reason: route);
      }
    });

    test('missing fields are a guided stop, never a blind submit', () {
      final d = pvacKeySwitchDecision(const {});
      expect(d.allowed, isFalse);
      expect(d.guidedStop, isTrue);
    });

    test('guidance is plain language and points at webcli', () {
      expect(pvacLegacyMigrationGuidance, contains('not lost'));
      expect(pvacLegacyMigrationGuidance, contains('webcli'));
    });
  });
}
