//! Hash-verified reassembly of chunked circle assets — the fix for
//! security finding (c) (wave 6, proven on the deployed devnet
//! build): the node stores and serves chunk bytes without checking
//! them against the manifest's declared hashes, and the wallet's
//! Dart `_reassemble` verified only the total length. A corrupted
//! (or maliciously substituted) chunk under a correct-hash manifest
//! therefore passed silently into the rendered page.
//!
//! This module reassembles ONLY if:
//! - the manifest is `octra.circle.asset.chunks.v1`, identity
//!   encoding (the layout webcli and the wallet write);
//! - the chunk count matches the manifest;
//! - every chunk's length equals its declared `size_bytes`;
//! - every chunk's SHA-256 equals its declared `sha256`;
//! - the reassembled total equals the manifest `size_bytes`;
//! - the reassembled SHA-256 equals the manifest `sha256`.
//! Any mismatch is a precise, typed error — never partial output.
//!
//! Manifest format (wallet `putCircleAsset`, webcli layout): chunks
//! live at `/.octra/chunks/<total-sha256>/<index:04d>`; the manifest
//! JSON is `{format, content_type, encoding, size_bytes (string),
//! sha256, chunks: [{path, size_bytes (string), sha256}]}`.

use serde::Deserialize;
use sha2::{Digest, Sha256};

pub const CHUNKS_FORMAT: &str = "octra.circle.asset.chunks.v1";
pub const CHUNKS_CONTENT_TYPE: &str = "application/vnd.octra.circle.chunks+json";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ChunkError {
    /// Manifest bytes are not valid manifest JSON.
    ManifestParse(String),
    /// `format` is not `octra.circle.asset.chunks.v1`.
    UnsupportedFormat(String),
    /// `encoding` is not `identity`.
    UnsupportedEncoding(String),
    /// Supplied chunk count differs from the manifest.
    ChunkCountMismatch { declared: usize, actual: usize },
    /// A chunk's length differs from its declared size.
    ChunkSizeMismatch {
        index: usize,
        declared: u64,
        actual: usize,
    },
    /// A chunk's SHA-256 differs from its declared hash — the
    /// wave-6 corruption case.
    ChunkHashMismatch {
        index: usize,
        declared: String,
        actual: String,
    },
    /// Reassembled length differs from manifest `size_bytes`.
    TotalSizeMismatch { declared: u64, actual: usize },
    /// Reassembled SHA-256 differs from manifest `sha256`.
    TotalHashMismatch { declared: String, actual: String },
}

impl std::fmt::Display for ChunkError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ChunkError::ManifestParse(e) => write!(f, "invalid chunk manifest: {e}"),
            ChunkError::UnsupportedFormat(fmt) => {
                write!(f, "unsupported chunk manifest format: {fmt}")
            }
            ChunkError::UnsupportedEncoding(enc) => {
                write!(f, "unsupported chunk encoding: {enc}")
            }
            ChunkError::ChunkCountMismatch { declared, actual } => write!(
                f,
                "chunk count mismatch: manifest declares {declared}, got {actual}"
            ),
            ChunkError::ChunkSizeMismatch {
                index,
                declared,
                actual,
            } => write!(
                f,
                "chunk {index} size mismatch: manifest declares {declared} bytes, got {actual}"
            ),
            ChunkError::ChunkHashMismatch {
                index,
                declared,
                actual,
            } => write!(
                f,
                "chunk {index} hash mismatch: manifest declares {declared}, actual {actual}"
            ),
            ChunkError::TotalSizeMismatch { declared, actual } => write!(
                f,
                "reassembled size mismatch: manifest declares {declared} bytes, got {actual}"
            ),
            ChunkError::TotalHashMismatch { declared, actual } => write!(
                f,
                "reassembled hash mismatch: manifest declares {declared}, actual {actual}"
            ),
        }
    }
}

impl std::error::Error for ChunkError {}

/// `size_bytes` is written as a JSON string by the wallet/webcli;
/// accept a JSON number too (the Dart reader tolerates both via
/// `toString()` + `tryParse`).
fn de_u64_flexible<'de, D>(deserializer: D) -> Result<u64, D::Error>
where
    D: serde::Deserializer<'de>,
{
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Flexible {
        Num(u64),
        Str(String),
    }
    match Flexible::deserialize(deserializer)? {
        Flexible::Num(n) => Ok(n),
        Flexible::Str(s) => s
            .trim()
            .parse::<u64>()
            .map_err(|_| serde::de::Error::custom(format!("invalid size_bytes: {s:?}"))),
    }
}

#[derive(Debug, Clone, Deserialize)]
pub struct ChunkRef {
    pub path: String,
    #[serde(deserialize_with = "de_u64_flexible")]
    pub size_bytes: u64,
    pub sha256: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ChunkManifest {
    pub format: String,
    #[serde(default)]
    pub content_type: String,
    #[serde(default = "default_encoding")]
    pub encoding: String,
    #[serde(deserialize_with = "de_u64_flexible")]
    pub size_bytes: u64,
    pub sha256: String,
    pub chunks: Vec<ChunkRef>,
}

fn default_encoding() -> String {
    "identity".to_string()
}

fn hex_of(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Parse and validate a chunk manifest's structure (not the chunk
/// bytes themselves — see [`reassemble_verified`]).
pub fn parse_manifest(manifest_json: &[u8]) -> Result<ChunkManifest, ChunkError> {
    let manifest: ChunkManifest = serde_json::from_slice(manifest_json)
        .map_err(|e| ChunkError::ManifestParse(e.to_string()))?;
    if manifest.format != CHUNKS_FORMAT {
        return Err(ChunkError::UnsupportedFormat(manifest.format));
    }
    if manifest.encoding != "identity" {
        return Err(ChunkError::UnsupportedEncoding(manifest.encoding));
    }
    Ok(manifest)
}

/// Reassemble `chunks` (in manifest order) with full hash
/// verification. Returns the exact asset bytes, or a precise error
/// identifying the first failed check. Never returns partial or
/// unverified bytes.
pub fn reassemble_verified(
    manifest: &ChunkManifest,
    chunks: &[&[u8]],
) -> Result<Vec<u8>, ChunkError> {
    if chunks.len() != manifest.chunks.len() {
        return Err(ChunkError::ChunkCountMismatch {
            declared: manifest.chunks.len(),
            actual: chunks.len(),
        });
    }
    let mut out = Vec::with_capacity(manifest.size_bytes as usize);
    let mut total_hasher = Sha256::new();
    for (index, (chunk_ref, chunk)) in manifest.chunks.iter().zip(chunks.iter()).enumerate() {
        if chunk.len() as u64 != chunk_ref.size_bytes {
            return Err(ChunkError::ChunkSizeMismatch {
                index,
                declared: chunk_ref.size_bytes,
                actual: chunk.len(),
            });
        }
        let actual_hash = hex_of(&Sha256::digest(chunk));
        if actual_hash != chunk_ref.sha256.to_ascii_lowercase() {
            return Err(ChunkError::ChunkHashMismatch {
                index,
                declared: chunk_ref.sha256.clone(),
                actual: actual_hash,
            });
        }
        total_hasher.update(chunk);
        out.extend_from_slice(chunk);
    }
    if out.len() as u64 != manifest.size_bytes {
        return Err(ChunkError::TotalSizeMismatch {
            declared: manifest.size_bytes,
            actual: out.len(),
        });
    }
    let total_hash = hex_of(&total_hasher.finalize());
    if total_hash != manifest.sha256.to_ascii_lowercase() {
        return Err(ChunkError::TotalHashMismatch {
            declared: manifest.sha256.clone(),
            actual: total_hash,
        });
    }
    Ok(out)
}

/// Convenience: parse + reassemble in one call.
pub fn reassemble_from_json(
    manifest_json: &[u8],
    chunks: &[&[u8]],
) -> Result<Vec<u8>, ChunkError> {
    let manifest = parse_manifest(manifest_json)?;
    reassemble_verified(&manifest, chunks)
}
