import 'package:flutter_test/flutter_test.dart';
import 'package:octra_studio/ide/fhe_inspect.dart';

void main() {
  group('fhe_inspect summarizers', () {
    test('migrationRows maps the node fields', () {
      final rows = migrationRows({
        'key_class': 'legacy',
        'target_key_class': 'current',
        'cipher_class': 'legacy',
        'proof_math': 'wide',
        'migration_route': 'direct_key_switch',
        'key_switch_admitted': false,
        'can_key_switch': true,
        'reason': 'encrypted balance is empty',
      });
      expect(rows, contains(('Key class', 'legacy')));
      expect(rows, contains(('Target key class', 'current')));
      expect(rows, contains(('Key switch admitted', 'no')));
      expect(rows, contains(('Can key switch', 'yes')));
      expect(rows, contains(('Reason', 'encrypted balance is empty')));
    });

    test('migrationRows tolerates missing fields and null', () {
      expect(migrationRows(null),
          const [('Migration status', 'unavailable')]);
      final rows = migrationRows({});
      expect(rows, contains(('Key class', 'not reported')));
      expect(rows.any((r) => r.$1 == 'Reason'), isFalse);
    });

    test('pubkeyRows: registered vs not, prefix only', () {
      expect(pubkeyRows(null),
          const [('PVAC public key', 'not registered')]);
      expect(pubkeyRows({'pvac_pubkey': null}),
          const [('PVAC public key', 'not registered')]);
      final key = 'A' * 100;
      final rows = pubkeyRows({'pvac_pubkey': key});
      expect(rows, contains(('PVAC public key', 'registered')));
      expect(rows, contains(('Encoded size', '100 chars')));
      expect(rows.last.$2.length, lessThan(30));
    });

    test('cipherRows: present vs none, never the cipher itself', () {
      expect(cipherRows(null),
          const [('Encrypted cipher', 'none on-chain')]);
      final rows = cipherRows({'cipher': 'x' * 500});
      expect(rows, contains(('Encrypted cipher', 'present')));
      expect(rows, contains(('Encoded size', '500 chars')));
    });

    test('nodeRows: runtime answered vs older build', () {
      final rows = nodeRows(
        status: {'network_version': 'v3.0.0-irmin', 'epoch': 123},
        runtime: {
          'node_version': '3.0.0',
          'chain_id': 'octra-mainnet',
          'consensus_profile': 16,
        },
        walletProfile: 'legacy',
      );
      expect(rows, contains(('Wallet PVAC profile', 'legacy')));
      expect(rows, contains(('Network version', 'v3.0.0-irmin')));
      expect(rows, contains(('Chain', 'octra-mainnet')));

      final old = nodeRows(status: null, runtime: null,
          walletProfile: 'extended');
      expect(old, contains(('Node status', 'unreachable')));
      expect(old.last.$2, contains('older node build'));
    });

    test('feeLabel formats ou and OCT', () {
      expect(feeLabel({'recommended': '3375'}),
          '3375 ou (0.003375 OCT)');
      expect(feeLabel({'recommended': 1000000}),
          '1000000 ou (1.000000 OCT)');
      expect(feeLabel(null), 'not reported');
      expect(feeLabel({'recommended': 'soon'}), 'not reported');
    });
  });
}
