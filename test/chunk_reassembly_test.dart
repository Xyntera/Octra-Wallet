import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:ouqro_wallet/utils/chunk_reassembly.dart';

/// Builds a chunks manifest + chunk list for [data] split at
/// [splitAt], in the wallet/webcli layout.
({Uint8List manifestJson, List<Uint8List> chunks}) fixture(
    Uint8List data, List<int> splitAt) {
  final chunks = <Uint8List>[];
  var start = 0;
  for (final end in [...splitAt, data.length]) {
    chunks.add(Uint8List.sublistView(data, start, end));
    start = end;
  }
  final totalSha = crypto.sha256.convert(data).toString();
  final manifest = {
    'format': chunksManifestFormat,
    'content_type': 'application/octet-stream',
    'encoding': 'identity',
    'size_bytes': data.length.toString(),
    'sha256': totalSha,
    'chunks': [
      for (var i = 0; i < chunks.length; i++)
        {
          'path': '/.octra/chunks/$totalSha/${i.toString().padLeft(4, '0')}',
          'size_bytes': chunks[i].length.toString(),
          'sha256': crypto.sha256.convert(chunks[i]).toString(),
        },
    ],
  };
  return (manifestJson: utf8.encode(jsonEncode(manifest)), chunks: chunks);
}

void main() {
  final data = Uint8List.fromList(
      List.generate(300000, (i) => (i * 31 + 7) % 256));

  test('valid multi-chunk reassembly round-trips byte-exact', () {
    final f = fixture(data, [100000, 200001]);
    // Exercises the Rust core when OCTRA_RUST_CORE_LIB points at a
    // built library; otherwise the Dart fallback. Either way the
    // verification must pass and return the exact bytes.
    expect(reassembleChunksVerified(f.manifestJson, f.chunks), data);
    expect(
        reassembleChunksVerified(f.manifestJson, f.chunks,
            forceDartFallbackForTest: true),
        data);
  });

  test('wave-6 case: flipped-byte chunk under correct-hash manifest '
      'is rejected (old length-only check accepted it)', () {
    final f = fixture(data, [100000, 200001]);
    final corrupted = [...f.chunks];
    final bad = Uint8List.fromList(corrupted[1]);
    bad[42] ^= 0xFF; // same length — length-only check passed this
    corrupted[1] = bad;
    expect(
      () => reassembleChunksVerified(f.manifestJson, corrupted),
      throwsA(isA<ChunkVerificationException>()
          .having((e) => e.message, 'message', contains('chunk 1 hash'))),
    );
    expect(
      () => reassembleChunksVerified(f.manifestJson, corrupted,
          forceDartFallbackForTest: true),
      throwsA(isA<ChunkVerificationException>()
          .having((e) => e.message, 'message', contains('chunk 1 hash'))),
    );
  });

  test('missing, truncated and swapped chunks are rejected', () {
    final f = fixture(data, [100000, 200001]);
    expect(() => reassembleChunksVerified(f.manifestJson, f.chunks.sublist(1),
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
    final truncated = [...f.chunks];
    truncated[0] = Uint8List.sublistView(truncated[0], 0, 99999);
    expect(
        () => reassembleChunksVerified(f.manifestJson, truncated,
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
    final swapped = [f.chunks[1], f.chunks[0], f.chunks[2]];
    expect(
        () => reassembleChunksVerified(f.manifestJson, swapped,
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
  });

  test('tampered manifest total hash is rejected', () {
    final f = fixture(data, [150000]);
    final manifest =
        jsonDecode(utf8.decode(f.manifestJson)) as Map<String, dynamic>;
    manifest['sha256'] = '0' * 64;
    expect(
        () => reassembleChunksVerified(
            utf8.encode(jsonEncode(manifest)), f.chunks,
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
  });

  test('malformed manifest is rejected, never served', () {
    expect(
        () => reassembleChunksVerified(
            utf8.encode('{"format":"nope"}'), const [],
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
    expect(
        () => reassembleChunksVerified(utf8.encode('not json'), const [],
            forceDartFallbackForTest: true),
        throwsA(isA<ChunkVerificationException>()));
  });
}
