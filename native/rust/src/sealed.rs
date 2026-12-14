//! Rust port of Octra Wallet's sealed-circle resource crypto
//! (`lib/utils/circle_sealed.dart`), byte-compatible with the
//! official web client (octra-labs/webcli, static/circles.js).
//!
//! A `sealed_read` circle stores assets as AES-256-GCM ciphertext in
//! an "OCRS1" envelope; the key is PBKDF2-HMAC-SHA256(passphrase,
//! 120k rounds) with a per-circle, per-key-id salt. The passphrase is
//! only ever a local KDF input — it never leaves the device.

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use hmac::{Hmac, Mac};
use rand::RngCore;
use sha2::{Digest, Sha256};


pub const SEALED_PBKDF2_ITERATIONS: u32 = 120_000;
const ENVELOPE_MAGIC: &[u8; 5] = b"OCRS1";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SealedError {
    IncompleteMetadata,
    InvalidEnvelope,
    DecryptFailed,
    InvalidPayload,
    IntegrityFailed,
}

impl std::fmt::Display for SealedError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Same plain-language messages as the Dart implementation.
        let msg = match self {
            SealedError::IncompleteMetadata => "Sealed asset metadata is incomplete.",
            SealedError::InvalidEnvelope => "Invalid sealed envelope.",
            SealedError::DecryptFailed => {
                "Could not decrypt this resource. The sealed read passphrase may be wrong."
            }
            SealedError::InvalidPayload => "Invalid sealed payload.",
            SealedError::IntegrityFailed => "This resource failed its integrity check.",
        };
        f.write_str(msg)
    }
}

impl std::error::Error for SealedError {}

fn hex_of(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        s.push_str(&format!("{b:02x}"));
    }
    s
}

/// webcli's normalizeAssetPath: blank means the index document, and
/// every path is absolute.
pub fn normalize_circle_resource_path(raw: &str) -> String {
    let path = raw.trim();
    if path.is_empty() {
        return "/index.html".to_string();
    }
    if path.starts_with('/') {
        path.to_string()
    } else {
        format!("/{path}")
    }
}

/// The node-side lookup key for a resource path:
/// hex(SHA-256(utf8(tag) || 0x00 || u32be(len) || circleId ||
/// u32be(len) || path)) with tag "octra:circle_resource_key:v1".
/// The node learns only this hash, never the path itself.
pub fn circle_resource_key(circle_id: &str, path: &str) -> String {
    let mut h = Sha256::new();
    h.update(b"octra:circle_resource_key:v1");
    h.update([0u8]);
    for part in [
        circle_id.as_bytes(),
        normalize_circle_resource_path(path).as_bytes(),
    ] {
        h.update((part.len() as u32).to_be_bytes());
        h.update(part);
    }
    hex_of(&h.finalize())
}

fn derive_key_bytes(passphrase: &str, salt: &[u8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    pbkdf2::pbkdf2::<Hmac<Sha256>>(
        passphrase.as_bytes(),
        salt,
        SEALED_PBKDF2_ITERATIONS,
        &mut out,
    )
    .expect("32-byte output is within PBKDF2 limits");
    out
}

/// The AES-256-GCM read key for (circleId, keyId, passphrase).
/// (The Dart version caches per combination; caching policy belongs
/// to the caller in this port.)
pub fn derive_sealed_read_key(circle_id: &str, key_id: &str, passphrase: &str) -> [u8; 32] {
    let salt = format!("octra:circle:sealed_read:v1:{circle_id}:{key_id}");
    derive_key_bytes(passphrase, salt.as_bytes())
}

/// JSON string escaping as V8's JSON.stringify does it — including
/// the \u007f escape for DEL. The digest salt is a JSON string, so
/// this byte shape matters.
fn v8_json_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for c in value.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\u{08}' => out.push_str("\\b"),
            '\u{09}' => out.push_str("\\t"),
            '\u{0a}' => out.push_str("\\n"),
            '\u{0c}' => out.push_str("\\f"),
            '\u{0d}' => out.push_str("\\r"),
            c if (c as u32) < 0x20 || c as u32 == 0x7f => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// The keyed-digest salt: JSON of ["octra:circle:sealed_digest",
/// circleId, keyId]. `escape_del` selects the V8 byte shape (DEL
/// escaped); the unescaped shape is also accepted on verify because
/// some clients produced it.
pub fn sealed_digest_salt(circle_id: &str, key_id: &str, escape_del: bool) -> String {
    if escape_del {
        format!(
            "[\"octra:circle:sealed_digest\",{},{}]",
            v8_json_string(circle_id),
            v8_json_string(key_id)
        )
    } else {
        // Dart jsonEncode shape: same escapes except DEL is literal.
        // Reuse the V8 escaper, then un-escape DEL — the only
        // difference between the two shapes.
        sealed_digest_salt(circle_id, key_id, true).replace("\\u007f", "\u{7f}")
    }
}

fn keyed_digest_hex(salt: &str, passphrase: &str, plaintext: &[u8]) -> String {
    let key = derive_key_bytes(passphrase, salt.as_bytes());
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(&key).expect("HMAC accepts any key size");
    mac.update(plaintext);
    hex_of(&mac.finalize().into_bytes())
}

fn padding_target(padding_class: &str) -> usize {
    match padding_class {
        "4k" => 4096,
        "16k" => 16384,
        "32k" => 32768,
        "128k" => 131072,
        _ => 0,
    }
}

/// Deterministic seal for testability: caller supplies the nonce and
/// the exact padding bytes (which must fill the frame to the padding
/// class boundary, or be empty for no padding). Returns the base64
/// "OCRS1" envelope and the keyed plaintext digest.
pub fn seal_with_nonce_and_padding(
    circle_id: &str,
    key_id: &str,
    passphrase: &str,
    plaintext: &[u8],
    nonce: &[u8; 12],
    padding: &[u8],
) -> (String, String) {
    let mut frame = Vec::with_capacity(4 + plaintext.len() + padding.len());
    frame.extend_from_slice(&(plaintext.len() as u32).to_be_bytes());
    frame.extend_from_slice(plaintext);
    frame.extend_from_slice(padding);

    let key_bytes = derive_sealed_read_key(circle_id, key_id, passphrase);
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key_bytes));
    let cipher_and_tag = cipher
        .encrypt(Nonce::from_slice(nonce), frame.as_slice())
        .expect("AES-GCM encryption of in-memory frame cannot fail");

    let mut envelope = Vec::with_capacity(5 + 12 + cipher_and_tag.len());
    envelope.extend_from_slice(ENVELOPE_MAGIC);
    envelope.extend_from_slice(nonce);
    envelope.extend_from_slice(&cipher_and_tag);

    let digest = keyed_digest_hex(
        &sealed_digest_salt(circle_id, key_id, true),
        passphrase,
        plaintext,
    );
    (B64.encode(envelope), digest)
}

/// Encrypts one asset for a sealed circle (mirrors webcli's
/// encryptSealedBytes and the Dart encryptSealedAsset): frames the
/// plaintext as u32be length + bytes + random padding up to the
/// padding-class boundary, encrypts under a random 12-byte nonce.
pub fn seal(
    circle_id: &str,
    key_id: &str,
    passphrase: &str,
    plaintext: &[u8],
    padding_class: &str,
) -> (String, String) {
    let target = padding_target(padding_class);
    let bare_len = 4 + plaintext.len();
    let mut padding = Vec::new();
    if target > 0 {
        let aligned = bare_len.div_ceil(target) * target;
        if aligned > bare_len {
            padding.resize(aligned - bare_len, 0);
            rand::rngs::OsRng.fill_bytes(&mut padding);
        }
    }
    let mut nonce = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    seal_with_nonce_and_padding(circle_id, key_id, passphrase, plaintext, &nonce, &padding)
}

/// Decrypts one sealed asset and returns the plaintext bytes.
/// A wrong passphrase fails the GCM tag check; the stored plaintext
/// digest (plain SHA-256 or the keyed HMAC, both accepted as in
/// webcli) is verified after decryption.
pub fn unseal(
    circle_id: &str,
    key_id: &str,
    passphrase: &str,
    ciphertext_b64: &str,
    expected_hash: &str,
) -> Result<Vec<u8>, SealedError> {
    if key_id.is_empty()
        || expected_hash.len() != 64
        || !expected_hash
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        return Err(SealedError::IncompleteMetadata);
    }
    let envelope = B64
        .decode(ciphertext_b64)
        .map_err(|_| SealedError::InvalidEnvelope)?;
    if envelope.len() < 5 + 12 + 16 || &envelope[0..5] != ENVELOPE_MAGIC {
        return Err(SealedError::InvalidEnvelope);
    }
    let nonce = &envelope[5..17];
    let cipher_and_tag = &envelope[17..];

    let key_bytes = derive_sealed_read_key(circle_id, key_id, passphrase);
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key_bytes));
    let frame = cipher
        .decrypt(Nonce::from_slice(nonce), cipher_and_tag)
        .map_err(|_| SealedError::DecryptFailed)?;

    if frame.len() < 4 {
        return Err(SealedError::InvalidPayload);
    }
    let plain_size = u32::from_be_bytes([frame[0], frame[1], frame[2], frame[3]]) as usize;
    if plain_size > frame.len() - 4 {
        return Err(SealedError::InvalidPayload);
    }
    let plaintext = &frame[4..4 + plain_size];

    if hex_of(&Sha256::digest(plaintext)) != expected_hash {
        let verified = [true, false].iter().any(|&escape_del| {
            keyed_digest_hex(
                &sealed_digest_salt(circle_id, key_id, escape_del),
                passphrase,
                plaintext,
            ) == expected_hash
        });
        if !verified {
            return Err(SealedError::IntegrityFailed);
        }
    }
    Ok(plaintext.to_vec())
}
