/// Hash-verified reassembly of chunked circle assets.
///
/// Security finding (c) (wave 6, proven on the deployed devnet
/// build): the node stores and serves chunk bytes without checking
/// them against the manifest's declared hashes, and the wallet's
/// old `_reassemble` verified only the total length — a corrupted
/// or substituted chunk under a correct-hash manifest passed
/// silently into the rendered page.
///
/// Reassembly now verifies, before returning any bytes:
/// chunk count, every chunk's size AND SHA-256, total size, and
/// total SHA-256. Any mismatch throws [ChunkVerificationException]
/// — never partial or unverified output.
///
/// The Rust core (`native/rust/`, chunks module) is the primary
/// implementation. If the native library cannot load, the Dart
/// implementation below performs the SAME verification (SHA-256
/// via package:crypto) — the security property must not depend on
/// the native library loading. A verification failure reported by
/// the native library is final: it is never retried through the
/// fallback.
library;

import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../native/octra_rust_core.dart';

const String chunksManifestFormat = 'octra.circle.asset.chunks.v1';

/// A chunked asset failed hash verification (or its manifest is
/// malformed). The asset must not be served.
class ChunkVerificationException implements Exception {
  ChunkVerificationException(this.message);
  final String message;
  @override
  String toString() => 'ChunkVerificationException: $message';
}

/// One chunk entry from a chunks manifest.
typedef ChunkRef = ({String path, int sizeBytes, String sha256});

/// Parsed chunks manifest (`octra.circle.asset.chunks.v1`).
typedef ChunkManifest = ({
  String contentType,
  int sizeBytes,
  String sha256,
  List<ChunkRef> chunks,
});

int _flexibleInt(Object? value, String field) {
  final parsed = value is int ? value : int.tryParse(value?.toString() ?? '');
  if (parsed == null || parsed < 0) {
    throw ChunkVerificationException('invalid chunk manifest: bad $field');
  }
  return parsed;
}

/// Parses and structurally validates a chunks manifest. Throws
/// [ChunkVerificationException] on any malformed field.
ChunkManifest parseChunkManifest(Uint8List manifestJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(manifestJson));
  } catch (e) {
    throw ChunkVerificationException('invalid chunk manifest: $e');
  }
  if (decoded is! Map<String, dynamic>) {
    throw ChunkVerificationException('invalid chunk manifest: not an object');
  }
  final format = decoded['format']?.toString() ?? '';
  if (format != chunksManifestFormat) {
    throw ChunkVerificationException(
        'unsupported chunk manifest format: $format');
  }
  final encoding = decoded['encoding']?.toString() ?? 'identity';
  if (encoding != 'identity') {
    throw ChunkVerificationException(
        'unsupported chunk encoding: $encoding');
  }
  final rawChunks = decoded['chunks'];
  if (rawChunks is! List) {
    throw ChunkVerificationException('invalid chunk manifest: no chunks');
  }
  final chunks = <ChunkRef>[];
  for (final raw in rawChunks) {
    if (raw is! Map) {
      throw ChunkVerificationException(
          'invalid chunk manifest: chunk is not an object');
    }
    final path = raw['path']?.toString() ?? '';
    final sha = raw['sha256']?.toString() ?? '';
    if (path.isEmpty || sha.isEmpty) {
      throw ChunkVerificationException(
          'invalid chunk manifest: chunk missing path/sha256');
    }
    chunks.add((
      path: path,
      sizeBytes: _flexibleInt(raw['size_bytes'], 'chunk size_bytes'),
      sha256: sha,
    ));
  }
  final totalSha = decoded['sha256']?.toString() ?? '';
  if (totalSha.isEmpty) {
    throw ChunkVerificationException('invalid chunk manifest: missing sha256');
  }
  return (
    contentType: decoded['content_type']?.toString() ?? '',
    sizeBytes: _flexibleInt(decoded['size_bytes'], 'size_bytes'),
    sha256: totalSha,
    chunks: chunks,
  );
}

/// Dart implementation of hash-verified reassembly — same checks,
/// same order, same error wording as the Rust core. This is the
/// fallback when the native library cannot load; it is NOT a
/// length-only path.
Uint8List reassembleChunksVerifiedDart(
    ChunkManifest manifest, List<Uint8List> chunks) {
  if (chunks.length != manifest.chunks.length) {
    throw ChunkVerificationException(
        'chunk count mismatch: manifest declares '
        '${manifest.chunks.length}, got ${chunks.length}');
  }
  final builder = BytesBuilder(copy: false);
  for (var i = 0; i < chunks.length; i++) {
    final ref = manifest.chunks[i];
    final chunk = chunks[i];
    if (chunk.length != ref.sizeBytes) {
      throw ChunkVerificationException(
          'chunk $i size mismatch: manifest declares ${ref.sizeBytes} '
          'bytes, got ${chunk.length}');
    }
    final actualHash = crypto.sha256.convert(chunk).toString();
    if (actualHash != ref.sha256.toLowerCase()) {
      throw ChunkVerificationException(
          'chunk $i hash mismatch: manifest declares ${ref.sha256}, '
          'actual $actualHash');
    }
    builder.add(chunk);
  }
  final bytes = builder.takeBytes();
  if (bytes.length != manifest.sizeBytes) {
    throw ChunkVerificationException(
        'reassembled size mismatch: manifest declares '
        '${manifest.sizeBytes} bytes, got ${bytes.length}');
  }
  final totalHash = crypto.sha256.convert(bytes).toString();
  if (totalHash != manifest.sha256.toLowerCase()) {
    throw ChunkVerificationException(
        'reassembled hash mismatch: manifest declares ${manifest.sha256}, '
        'actual $totalHash');
  }
  return bytes;
}

/// Reassembles [chunks] (in manifest order) against [manifestJson]
/// with full hash verification: Rust core when it loads, otherwise
/// the equally-verifying Dart implementation (logged loudly).
/// Throws [ChunkVerificationException] on any mismatch.
Uint8List reassembleChunksVerified(
  Uint8List manifestJson,
  List<Uint8List> chunks, {
  bool forceDartFallbackForTest = false,
}) {
  final manifest = parseChunkManifest(manifestJson);
  if (!forceDartFallbackForTest) {
    final native = OctraRustCore.tryLoad();
    if (native != null) {
      try {
        return native.reassembleChunks(manifestJson, chunks);
      } on OctraRustCoreException catch (e) {
        // Verification verdict from the native core is final.
        throw ChunkVerificationException(e.message);
      }
    }
    developer.log(
      'Octra Rust core unavailable (${OctraRustCore.lastLoadError}); '
      'using hash-verifying Dart chunk reassembly',
      name: 'octra.chunks',
      level: 900, // WARNING
    );
  }
  return reassembleChunksVerifiedDart(manifest, chunks);
}
