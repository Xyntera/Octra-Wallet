import 'dart:convert';
import 'dart:io';
import 'dart:math';

enum SavedTxStatus { queued, failed, sent }

/// One persisted Studio transaction intent.
///
/// Only public deploy material is stored (bytecode / deploy payload /
/// constructor params). No keys, PINs, passphrases or signed payloads
/// ever enter this file: retrying re-signs fresh with the then-active
/// wallet after a native confirmation, so a stale entry can never
/// broadcast itself.
class SavedTx {
  SavedTx({
    required this.id,
    required this.kind,
    required this.label,
    required this.createdAt,
    required this.network,
    required this.walletAddress,
    required this.payload,
    this.status = SavedTxStatus.queued,
    this.attempts = 0,
    this.lastError,
    this.resultAddress,
    this.updatedAt,
  });

  final String id;

  /// e.g. `program_deploy`.
  final String kind;
  final String label;
  final DateTime createdAt;

  /// `devnet` | `mainnet` at queue time. Retry refuses to cross
  /// networks: a devnet-queued deploy must never land on mainnet
  /// because the user flipped the toggle in between.
  final String network;
  final String walletAddress;
  final Map<String, dynamic> payload;
  SavedTxStatus status;
  int attempts;
  String? lastError;
  String? resultAddress;
  DateTime? updatedAt;

  bool get retryable => status != SavedTxStatus.sent;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'label': label,
        'createdAt': createdAt.toIso8601String(),
        'network': network,
        'walletAddress': walletAddress,
        'payload': payload,
        'status': status.name,
        'attempts': attempts,
        'lastError': lastError,
        'resultAddress': resultAddress,
        'updatedAt': updatedAt?.toIso8601String(),
      };

  static SavedTx? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final kind = raw['kind']?.toString() ?? '';
    if (id.isEmpty || kind.isEmpty) return null;
    final payloadRaw = raw['payload'];
    return SavedTx(
      id: id,
      kind: kind,
      label: raw['label']?.toString() ?? kind,
      createdAt: DateTime.tryParse(raw['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      network: raw['network']?.toString() ?? 'devnet',
      walletAddress: raw['walletAddress']?.toString() ?? '',
      payload: payloadRaw is Map
          ? Map<String, dynamic>.from(payloadRaw)
          : <String, dynamic>{},
      status: SavedTxStatus.values.firstWhere(
        (s) => s.name == raw['status']?.toString(),
        orElse: () => SavedTxStatus.queued,
      ),
      attempts: (raw['attempts'] as num?)?.toInt() ?? 0,
      lastError: raw['lastError']?.toString(),
      resultAddress: raw['resultAddress']?.toString(),
      updatedAt: DateTime.tryParse(raw['updatedAt']?.toString() ?? ''),
    );
  }
}

/// JSON-file store for the saved-transaction queue. Injectable file
/// for tests; defaults to ~/.octra-studio-tx-queue.json.
class TxQueueStore {
  TxQueueStore({File? file}) : _file = file ?? defaultFile;

  final File _file;

  static File get defaultFile {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return File('$home/.octra-studio-tx-queue.json');
  }

  /// Hard cap so a runaway loop cannot grow the file unbounded;
  /// oldest sent entries are dropped first, then oldest overall.
  static const maxEntries = 100;

  Future<List<SavedTx>> load() async {
    try {
      if (!await _file.exists()) return [];
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded is! List) return [];
      return decoded.map(SavedTx.fromJson).whereType<SavedTx>().toList();
    } catch (_) {
      // A corrupt queue file must never block Studio startup;
      // the next save rewrites it.
      return [];
    }
  }

  Future<void> save(List<SavedTx> entries) async {
    final trimmed = trim(entries);
    await _file.parent.create(recursive: true);
    // Write-then-rename so a crash mid-write cannot truncate the
    // only copy of the queue.
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final e in trimmed) e.toJson()]));
    await tmp.rename(_file.path);
  }

  static List<SavedTx> trim(List<SavedTx> entries) {
    if (entries.length <= maxEntries) return List.of(entries);
    final kept = List<SavedTx>.of(entries);
    while (kept.length > maxEntries) {
      final sentIdx = kept.indexWhere((e) => e.status == SavedTxStatus.sent);
      kept.removeAt(sentIdx >= 0 ? sentIdx : 0);
    }
    return kept;
  }

  static String newId() {
    final r = Random.secure();
    final suffix =
        List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
    return 'tx-${DateTime.now().millisecondsSinceEpoch}-$suffix';
  }
}
