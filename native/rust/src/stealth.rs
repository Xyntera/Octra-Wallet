//! Stealth-transfer glue, byte-compatible with the vendored
//! webcli `lib/stealth.hpp` + `crypto_utils.hpp` stack it replaces
//! (PVAC glue plan item 2). The FHE math stays in the C++ core;
//! this module owns the X25519 / SHA-256-domain / AES-256-GCM
//! wrapper around it, which previously pulled OpenSSL libcrypto
//! and TweetNaCl into every platform build.
//!
//! Wire formats (unchanged from C++):
//! - view keypair: `x_sk = clamp(SHA-512(ed_seed)[..32])`,
//!   `x_pk = X25519(x_sk, basepoint)`
//! - shared secret: `SHA-256(X25519(our_sk, their_pub))`
//! - stealth tag: `SHA-256(shared || "OCTRA_STEALTH_TAG_V1")[..16]`
//! - claim secret: `SHA-256(shared || "OCTRA_CLAIM_SECRET_V1")`
//! - claim pub: `SHA-256(claim_secret || addr ||
//!   "OCTRA_CLAIM_BIND_V1")`
//! - enc_amount: `nonce(12) || AES-256-GCM(shared,
//!   amount_le64 || blinding) || tag(16)` (68 bytes, base64 on
//!   the wire)
//!
//! Deliberate divergences from the C++ glue, both fail-closed:
//! - a low-order peer public key (all-zero X25519 output) is
//!   rejected, matching the extended tree's `stealth.hpp`; the
//!   legacy tree silently hashed the zero secret.
//! - a recipient Ed25519 public key that is not a valid Edwards
//!   point is rejected; the C++ OpenSSL BN conversion computed a
//!   Montgomery u-coordinate for any 32 bytes, producing stealth
//!   outputs nobody could ever scan/claim.
//!
//! Pinned against C++-generated fixtures in
//! `tests/stealth_vectors.rs`.

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use curve25519_dalek::edwards::CompressedEdwardsY;
use sha2::{Digest, Sha256, Sha512};
use x25519_dalek::{PublicKey, StaticSecret};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StealthError {
    /// Peer public key is low-order: X25519 output is all zero.
    LowOrderPublicKey,
    /// Recipient Ed25519 public key is not a valid Edwards point.
    InvalidRecipientPublicKey,
    /// enc_amount blob is not exactly 68 bytes.
    InvalidEncAmountLength,
    /// AES-256-GCM tag verification failed.
    DecryptFailed,
}

impl std::fmt::Display for StealthError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let msg = match self {
            StealthError::LowOrderPublicKey => {
                "x25519 low-order public key rejected"
            }
            StealthError::InvalidRecipientPublicKey => {
                "ed25519 to x25519 conversion failed"
            }
            StealthError::InvalidEncAmountLength => {
                "enc_amount must decode to 68 bytes"
            }
            StealthError::DecryptFailed => {
                "stealth amount decryption failed"
            }
        };
        f.write_str(msg)
    }
}

impl std::error::Error for StealthError {}

fn sha256_domain(shared: &[u8; 32], domain: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(shared);
    hasher.update(domain);
    hasher.finalize().into()
}

/// Stealth view keypair for a 32-byte Ed25519 seed:
/// `(view_sk, view_pk)`. Matches `octra::derive_view_keypair`
/// (the C++ took the 64-byte expanded secret; only its first
/// 32 bytes — the seed — feed the SHA-512 clamp).
pub fn derive_view_keypair(ed_seed: &[u8; 32]) -> ([u8; 32], [u8; 32]) {
    let hash = Sha512::digest(ed_seed);
    let mut view_sk = [0u8; 32];
    view_sk.copy_from_slice(&hash[..32]);
    view_sk[0] &= 248;
    view_sk[31] &= 127;
    view_sk[31] |= 64;
    let view_pk = PublicKey::from(&StaticSecret::from(view_sk)).to_bytes();
    (view_sk, view_pk)
}

/// X25519 public key for an ephemeral secret (clamped inside,
/// exactly like TweetNaCl `crypto_scalarmult_base`).
pub fn x25519_public_key(secret: &[u8; 32]) -> [u8; 32] {
    PublicKey::from(&StaticSecret::from(*secret)).to_bytes()
}

/// Recipient Ed25519 public key -> X25519 (Montgomery) public
/// key, `u = (1 + y) / (1 - y) mod 2^255 - 19`. Rejects bytes
/// that are not a valid Edwards point (see module docs).
pub fn ed25519_pub_to_x25519(
    ed_pub: &[u8; 32],
) -> Result<[u8; 32], StealthError> {
    let point = CompressedEdwardsY(*ed_pub)
        .decompress()
        .ok_or(StealthError::InvalidRecipientPublicKey)?;
    Ok(point.to_montgomery().to_bytes())
}

/// `SHA-256(X25519(our_sk, their_pub))`, rejecting low-order
/// peer keys. Matches `octra::ecdh_shared_secret` (extended
/// tree semantics).
pub fn ecdh_shared_secret(
    our_sk: &[u8; 32],
    their_pub: &[u8; 32],
) -> Result<[u8; 32], StealthError> {
    let shared = StaticSecret::from(*our_sk)
        .diffie_hellman(&PublicKey::from(*their_pub));
    if !shared.was_contributory() {
        return Err(StealthError::LowOrderPublicKey);
    }
    Ok(Sha256::digest(shared.as_bytes()).into())
}

/// First 16 bytes of `SHA-256(shared || "OCTRA_STEALTH_TAG_V1")`.
pub fn stealth_tag(shared: &[u8; 32]) -> [u8; 16] {
    let hash = sha256_domain(shared, b"OCTRA_STEALTH_TAG_V1");
    hash[..16].try_into().expect("16 bytes")
}

/// `SHA-256(shared || "OCTRA_CLAIM_SECRET_V1")`.
pub fn claim_secret(shared: &[u8; 32]) -> [u8; 32] {
    sha256_domain(shared, b"OCTRA_CLAIM_SECRET_V1")
}

/// `SHA-256(claim_secret || recipient_addr ||
/// "OCTRA_CLAIM_BIND_V1")`.
pub fn claim_pub(claim_secret: &[u8; 32], recipient_addr: &str) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(claim_secret);
    hasher.update(recipient_addr.as_bytes());
    hasher.update(b"OCTRA_CLAIM_BIND_V1");
    hasher.finalize().into()
}

/// Encrypts `amount || blinding` under the shared secret with a
/// caller-supplied nonce, returning the 68-byte wire blob
/// `nonce || ciphertext || tag`. The caller owns nonce
/// randomness (Dart `Random.secure`), mirroring how the wallet
/// already supplies ephemeral keys and blindings.
pub fn encrypt_stealth_amount(
    shared: &[u8; 32],
    amount: u64,
    blinding: &[u8; 32],
    nonce: &[u8; 12],
) -> [u8; 68] {
    let mut plaintext = [0u8; 40];
    plaintext[..8].copy_from_slice(&amount.to_le_bytes());
    plaintext[8..].copy_from_slice(blinding);
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(shared));
    let ciphertext = cipher
        .encrypt(Nonce::from_slice(nonce), plaintext.as_slice())
        .expect("40-byte plaintext is within AES-GCM limits");
    let mut out = [0u8; 68];
    out[..12].copy_from_slice(nonce);
    out[12..].copy_from_slice(&ciphertext);
    out
}

/// Decrypts a 68-byte enc_amount blob to `(amount, blinding)`.
pub fn decrypt_stealth_amount(
    shared: &[u8; 32],
    enc_amount: &[u8],
) -> Result<(u64, [u8; 32]), StealthError> {
    if enc_amount.len() != 68 {
        return Err(StealthError::InvalidEncAmountLength);
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(shared));
    let plaintext = cipher
        .decrypt(
            Nonce::from_slice(&enc_amount[..12]),
            &enc_amount[12..],
        )
        .map_err(|_| StealthError::DecryptFailed)?;
    let amount = u64::from_le_bytes(
        plaintext[..8].try_into().expect("8 bytes"),
    );
    let blinding: [u8; 32] =
        plaintext[8..].try_into().expect("32 bytes");
    Ok((amount, blinding))
}

/// Everything the sender side needs from the glue layer, computed
/// in one call so the Dart layer makes a single FFI crossing
/// before handing the PVAC fields to the C++ core.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StealthSendFields {
    pub eph_pub: [u8; 32],
    pub stealth_tag: [u8; 16],
    pub claim_pub: [u8; 32],
    pub enc_amount: [u8; 68],
}

pub fn stealth_send_fields(
    ephemeral_sk: &[u8; 32],
    recipient_ed_pub: &[u8; 32],
    recipient_addr: &str,
    amount: u64,
    blinding: &[u8; 32],
    nonce: &[u8; 12],
) -> Result<StealthSendFields, StealthError> {
    let recipient_view_pub = ed25519_pub_to_x25519(recipient_ed_pub)?;
    let shared = ecdh_shared_secret(ephemeral_sk, &recipient_view_pub)?;
    Ok(StealthSendFields {
        eph_pub: x25519_public_key(ephemeral_sk),
        stealth_tag: stealth_tag(&shared),
        claim_pub: claim_pub(&claim_secret(&shared), recipient_addr),
        enc_amount: encrypt_stealth_amount(
            &shared, amount, blinding, nonce,
        ),
    })
}

/// Recipient-side scan of one output: returns
/// `Some((amount, blinding, claim_secret))` iff the stealth tag
/// matches and the amount decrypts. A low-order ephemeral key or
/// a tag/decrypt mismatch is `None`, never an error — scanning
/// walks untrusted chain outputs and skips what is not ours,
/// exactly like the C++ `stealth_scan_outputs` loop.
pub fn stealth_scan_one(
    view_sk: &[u8; 32],
    eph_pub: &[u8; 32],
    expected_tag: &[u8; 16],
    enc_amount: &[u8],
) -> Option<(u64, [u8; 32], [u8; 32])> {
    let shared = ecdh_shared_secret(view_sk, eph_pub).ok()?;
    if &stealth_tag(&shared) != expected_tag {
        return None;
    }
    let (amount, blinding) =
        decrypt_stealth_amount(&shared, enc_amount).ok()?;
    Some((amount, blinding, claim_secret(&shared)))
}
