//! Rust port of the wallet vault crypto (`lib/utils/vault.dart`):
//! AES-256-GCM with PBKDF2-HMAC-SHA256 (150k rounds) PIN keys.
//!
//! Byte-compatibility with existing user vaults is the whole
//! point: blob layout is `nonce(12) || ciphertext || tag(16)`,
//! base64 in the envelope JSON, exactly as Dart produces. Proven
//! against Dart-generated known-answer fixtures in
//! `tests/vault_vectors.rs` before any call site was wired.

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use hmac::Hmac;
use rand::RngCore;
use sha2::Sha256;

pub const VAULT_KDF_ITERATIONS: u32 = 150_000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VaultError {
    /// Blob too short to contain nonce + tag (Dart throws
    /// StateError('Invalid vault payload')).
    InvalidPayload,
    /// GCM tag verification failed (wrong key / tampered blob).
    DecryptFailed,
}

impl std::fmt::Display for VaultError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let msg = match self {
            VaultError::InvalidPayload => "Invalid vault payload",
            VaultError::DecryptFailed => "vault decryption failed",
        };
        f.write_str(msg)
    }
}

impl std::error::Error for VaultError {}

/// PBKDF2-HMAC-SHA256(pin, salt, 150k) -> 32-byte vault key.
/// Identical to Dart's `deriveVaultKeyFromPin`.
pub fn derive_vault_key(pin: &str, salt: &[u8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    pbkdf2::pbkdf2::<Hmac<Sha256>>(pin.as_bytes(), salt, VAULT_KDF_ITERATIONS, &mut out)
        .expect("32-byte output is within PBKDF2 limits");
    out
}

/// Encrypts `plaintext` under `key`, returning the packed blob
/// `nonce || ciphertext || tag`. Random nonce unless the caller
/// supplies one (tests / Dart API parity).
pub fn vault_encrypt(key: &[u8; 32], plaintext: &[u8], nonce: Option<&[u8; 12]>) -> Vec<u8> {
    let mut nonce_buf = [0u8; 12];
    let nonce = match nonce {
        Some(n) => n,
        None => {
            rand::rngs::OsRng.fill_bytes(&mut nonce_buf);
            &nonce_buf
        }
    };
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
    let cipher_and_tag = cipher
        .encrypt(Nonce::from_slice(nonce), plaintext)
        .expect("AES-GCM encryption of in-memory plaintext cannot fail");
    let mut packed = Vec::with_capacity(12 + cipher_and_tag.len());
    packed.extend_from_slice(nonce);
    packed.extend_from_slice(&cipher_and_tag);
    packed
}

/// Decrypts a packed vault blob. Mirrors Dart's length checks:
/// blobs under 28 bytes (nonce + tag) are `InvalidPayload`.
pub fn vault_decrypt(key: &[u8; 32], blob: &[u8]) -> Result<Vec<u8>, VaultError> {
    if blob.len() < 28 {
        return Err(VaultError::InvalidPayload);
    }
    let (nonce, cipher_and_tag) = blob.split_at(12);
    if cipher_and_tag.len() < 16 {
        return Err(VaultError::InvalidPayload);
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
    cipher
        .decrypt(Nonce::from_slice(nonce), cipher_and_tag)
        .map_err(|_| VaultError::DecryptFailed)
}
