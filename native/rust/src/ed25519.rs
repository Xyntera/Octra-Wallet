//! Ed25519 public-key derivation and signing, byte-identical to
//! the Dart `cryptography` package (RFC 8032 deterministic
//! signatures — same seed + message, same signature bytes).
//! Pinned by Dart-generated fixtures in
//! `tests/ed25519_vectors.rs`.

use ed25519_dalek::{Signer, SigningKey};

/// Public key for a 32-byte seed.
pub fn public_key(seed: &[u8; 32]) -> [u8; 32] {
    SigningKey::from_bytes(seed).verifying_key().to_bytes()
}

/// 64-byte signature over `message` for a 32-byte seed.
pub fn sign(seed: &[u8; 32], message: &[u8]) -> [u8; 64] {
    SigningKey::from_bytes(seed).sign(message).to_bytes()
}
