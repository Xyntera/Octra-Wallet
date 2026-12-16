/// Pure summarizers for the FHE playground's read-only node
/// responses. Defensive by design: node builds differ (mainnet
/// and devnet response schemas already diverge), so every field
/// is optional and unknown shapes summarize as "not reported"
/// instead of throwing.
library;

/// One label/value row for display.
typedef FheRow = (String, String);

String _s(dynamic v) {
  if (v == null) return 'not reported';
  if (v is bool) return v ? 'yes' : 'no';
  final text = v.toString().trim();
  return text.isEmpty ? 'not reported' : text;
}

/// Rows from octra_pvacMigrationStatus: which PVAC key/cipher
/// class an account is on, what the node wants it to become,
/// and whether a key_switch is admitted right now.
List<FheRow> migrationRows(Map<String, dynamic>? status) {
  if (status == null) return const [('Migration status', 'unavailable')];
  return [
    ('Key class', _s(status['key_class'])),
    ('Target key class', _s(status['target_key_class'])),
    ('Cipher class', _s(status['cipher_class'])),
    ('Proof math', _s(status['proof_math'])),
    ('Migration route', _s(status['migration_route'])),
    ('Key switch admitted', _s(status['key_switch_admitted'])),
    ('Can key switch', _s(status['can_key_switch'])),
    if (status['reason'] != null) ('Reason', _s(status['reason'])),
  ];
}

/// Whether the account has a registered PVAC public key, without
/// dumping the whole key: presence + encoded size + a short
/// prefix for eyeballing. The key is public chain data.
List<FheRow> pubkeyRows(Map<String, dynamic>? res) {
  final raw = res?['pvac_pubkey'] ?? res?['pubkey'] ?? res?['result'];
  if (raw == null || raw.toString().isEmpty) {
    return const [('PVAC public key', 'not registered')];
  }
  final text = raw.toString();
  final prefix = text.length > 24 ? '${text.substring(0, 24)}…' : text;
  return [
    ('PVAC public key', 'registered'),
    ('Encoded size', '${text.length} chars'),
    ('Prefix', prefix),
  ];
}

/// Whether an encrypted-balance cipher exists on-chain and its
/// encoded size. The cipher itself is never decrypted here —
/// decryption happens only inside the wallet core for the
/// unlocked owner.
List<FheRow> cipherRows(Map<String, dynamic>? res) {
  final raw = res?['cipher'] ??
      res?['encrypted_cipher'] ??
      res?['ciphertext'] ??
      res?['result'];
  if (raw == null || raw.toString().isEmpty) {
    return const [('Encrypted cipher', 'none on-chain')];
  }
  return [
    ('Encrypted cipher', 'present'),
    ('Encoded size', '${raw.toString().length} chars'),
  ];
}

/// Rows from node_status / octra_runtimeVersion, whichever
/// answered. [runtime] may be null on older node builds that do
/// not implement the method — that itself is the signal.
List<FheRow> nodeRows({
  Map<String, dynamic>? status,
  Map<String, dynamic>? runtime,
  required String walletProfile,
}) {
  final rows = <FheRow>[
    ('Wallet PVAC profile', walletProfile),
  ];
  if (status != null) {
    rows.add(('Network version',
        _s(status['network_version'] ?? status['version'])));
    rows.add(('Epoch', _s(status['epoch'] ?? status['current_epoch'])));
  } else {
    rows.add(('Node status', 'unreachable'));
  }
  if (runtime != null) {
    rows.add(('Runtime version',
        _s(runtime['node_version'] ?? runtime['version'])));
    rows.add(('Chain', _s(runtime['chain_id'])));
    rows.add(('Consensus profile', _s(runtime['consensus_profile'])));
  } else {
    rows.add(('Runtime version',
        'method not answered (older node build)'));
  }
  return rows;
}

/// Recommended fee in ou from a normalized recommendedFee map.
String feeLabel(Map<String, dynamic>? fee) {
  final rec = fee?['recommended'];
  final parsed = rec == null ? null : int.tryParse(rec.toString());
  if (parsed == null) return 'not reported';
  final oct = parsed / 1000000;
  return '$parsed ou (${oct.toStringAsFixed(6)} OCT)';
}
