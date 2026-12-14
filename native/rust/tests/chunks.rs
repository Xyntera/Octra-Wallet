//! Hash-verified chunk reassembly tests, including the wave-6
//! security case: a corrupted chunk (1 byte flipped) under a
//! manifest declaring the CORRECT hashes. The Dart length-only
//! `_reassemble` accepted it (reassembled length matched
//! size_bytes; sha256 differed). This module must REJECT it.

use octra_rust_core::chunks::*;
use sha2::{Digest, Sha256};

fn sha256_hex(b: &[u8]) -> String {
    Sha256::digest(b)
        .iter()
        .map(|x| format!("{x:02x}"))
        .collect()
}

/// Build a manifest exactly as the wallet's putCircleAsset writes it.
fn manifest_json(data: &[u8], chunk_size: usize, content_type: &str) -> (String, Vec<Vec<u8>>) {
    let digest = sha256_hex(data);
    let mut chunks = Vec::new();
    let mut entries = Vec::new();
    for (index, chunk) in data.chunks(chunk_size).enumerate() {
        entries.push(format!(
            "{{\"path\":\"/.octra/chunks/{digest}/{index:04}\",\"size_bytes\":\"{}\",\"sha256\":\"{}\"}}",
            chunk.len(),
            sha256_hex(chunk)
        ));
        chunks.push(chunk.to_vec());
    }
    let json = format!(
        "{{\"format\":\"octra.circle.asset.chunks.v1\",\"content_type\":\"{content_type}\",\"encoding\":\"identity\",\"size_bytes\":\"{}\",\"sha256\":\"{digest}\",\"chunks\":[{}]}}",
        data.len(),
        entries.join(",")
    );
    (json, chunks)
}

fn refs(chunks: &[Vec<u8>]) -> Vec<&[u8]> {
    chunks.iter().map(|c| c.as_slice()).collect()
}

#[test]
fn reassembles_valid_asset() {
    let data: Vec<u8> = (0..300_000u32).map(|i| (i % 251) as u8).collect();
    let (json, chunks) = manifest_json(&data, 100_000, "application/octet-stream");
    let out = reassemble_from_json(json.as_bytes(), &refs(&chunks)).unwrap();
    assert_eq!(out, data);
}

#[test]
fn wave6_corrupted_chunk_is_rejected() {
    // The wave-6 shape: manifest declares the correct hashes, one
    // stored chunk has a flipped byte, total length still matches.
    let data = vec![0x5au8; 250_000];
    let (json, mut chunks) = manifest_json(&data, 100_000, "text/html");
    chunks[1][42] ^= 0xff; // corrupt 1 byte, length unchanged

    // The old Dart check (total length only) would pass this:
    let total: usize = chunks.iter().map(|c| c.len()).sum();
    assert_eq!(total, data.len());

    let err = reassemble_from_json(json.as_bytes(), &refs(&chunks)).unwrap_err();
    match err {
        ChunkError::ChunkHashMismatch { index, .. } => assert_eq!(index, 1),
        other => panic!("expected ChunkHashMismatch, got {other:?}"),
    }
}

#[test]
fn rejects_every_tamper_shape() {
    let data: Vec<u8> = (0..10_000u32).map(|i| (i % 253) as u8).collect();
    let (json, chunks) = manifest_json(&data, 4_000, "text/plain");

    // Missing chunk
    assert!(matches!(
        reassemble_from_json(json.as_bytes(), &refs(&chunks[..2])),
        Err(ChunkError::ChunkCountMismatch { .. })
    ));
    // Extra chunk
    let mut extra = chunks.clone();
    extra.push(vec![1, 2, 3]);
    assert!(matches!(
        reassemble_from_json(json.as_bytes(), &refs(&extra)),
        Err(ChunkError::ChunkCountMismatch { .. })
    ));
    // Truncated chunk
    let mut truncated = chunks.clone();
    truncated[0].pop();
    assert!(matches!(
        reassemble_from_json(json.as_bytes(), &refs(&truncated)),
        Err(ChunkError::ChunkSizeMismatch { index: 0, .. })
    ));
    // Swapped chunks (same length, wrong order)
    let mut swapped = chunks.clone();
    swapped.swap(0, 1);
    assert!(matches!(
        reassemble_from_json(json.as_bytes(), &refs(&swapped)),
        Err(ChunkError::ChunkHashMismatch { index: 0, .. })
    ));
    // Manifest total hash tampered (chunk hashes still correct)
    let bad_total = json.replacen(&sha256_hex(&data), &"0".repeat(64), 1);
    assert!(matches!(
        reassemble_from_json(bad_total.as_bytes(), &refs(&chunks)),
        Err(ChunkError::TotalHashMismatch { .. })
    ));
    // Manifest total size tampered
    let bad_size = json.replacen(
        &format!("\"size_bytes\":\"{}\"", data.len()),
        "\"size_bytes\":\"9999\"",
        1,
    );
    assert!(matches!(
        reassemble_from_json(bad_size.as_bytes(), &refs(&chunks)),
        Err(ChunkError::TotalSizeMismatch { .. })
    ));
}

#[test]
fn rejects_bad_manifests() {
    assert!(matches!(
        parse_manifest(b"not json"),
        Err(ChunkError::ManifestParse(_))
    ));
    assert!(matches!(
        parse_manifest(br#"{"format":"other.v9","size_bytes":"0","sha256":"00","chunks":[]}"#),
        Err(ChunkError::UnsupportedFormat(_))
    ));
    assert!(matches!(
        parse_manifest(
            br#"{"format":"octra.circle.asset.chunks.v1","encoding":"gzip","size_bytes":"0","sha256":"00","chunks":[]}"#
        ),
        Err(ChunkError::UnsupportedEncoding(_))
    ));
    // Numeric size_bytes tolerated (Dart reader tolerates both).
    let m = parse_manifest(
        br#"{"format":"octra.circle.asset.chunks.v1","size_bytes":0,"sha256":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855","chunks":[]}"#,
    )
    .unwrap();
    assert_eq!(reassemble_verified(&m, &[]).unwrap(), Vec::<u8>::new());
}
