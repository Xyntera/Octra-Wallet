//! Octra address codec, byte-compatible with the wallet's Dart
//! implementation (`lib/address.dart`, `lib/circle_server.dart`,
//! `WalletController.deriveCircleId` in `lib/wallet.dart`).
//!
//! Addresses and circle ids are `"oct"` + base58. The Dart encoder
//! is a plain big-integer base58: it does NOT emit leading `'1'`
//! characters for leading zero bytes (unlike Bitcoin base58check),
//! an all-zero input encodes to the empty string, and empty input
//! throws. This port reproduces that behaviour exactly — changing
//! it would change derived addresses.

use sha2::{Digest, Sha256};

const ALPHABET: &[u8; 58] = b"123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AddressError {
    /// Dart's base58Encode throws FormatException on empty input
    /// (BigInt.parse of an empty hex string).
    EmptyInput,
    /// Character outside the base58 alphabet.
    InvalidCharacter(char),
}

impl std::fmt::Display for AddressError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            AddressError::EmptyInput => f.write_str("base58 encode of empty input"),
            AddressError::InvalidCharacter(c) => {
                write!(f, "invalid base58 character: {c:?}")
            }
        }
    }
}

impl std::error::Error for AddressError {}

/// Base58-encode exactly as Dart's `base58Encode`: big-integer
/// conversion, no leading-'1' padding for leading zero bytes.
/// All-zero input encodes to `""`; empty input is an error.
pub fn base58_encode(bytes: &[u8]) -> Result<String, AddressError> {
    if bytes.is_empty() {
        return Err(AddressError::EmptyInput);
    }
    // Repeated division by 58 over a big-endian byte array.
    let mut digits: Vec<u8> = Vec::new(); // base58 digits, little-endian
    for &byte in bytes {
        let mut carry = byte as u32;
        for d in digits.iter_mut() {
            carry += (*d as u32) << 8;
            *d = (carry % 58) as u8;
            carry /= 58;
        }
        while carry > 0 {
            digits.push((carry % 58) as u8);
            carry /= 58;
        }
    }
    // Leading zero bytes contribute nothing in the Dart scheme, and
    // a value of exactly zero yields no digits at all.
    Ok(digits
        .iter()
        .rev()
        .map(|&d| ALPHABET[d as usize] as char)
        .collect())
}

/// Base58-decode (the wallet has no decoder; this is the strict
/// inverse of [`base58_encode`] for values it can produce, plus
/// leading-'1' tolerance is deliberately NOT added: `'1'` decodes
/// as the digit zero, so `"1"` → `[0]`, `"12"` → `[0, 1]`-valued
/// big integer 1 → `[1]`). Empty string decodes to empty.
pub fn base58_decode(s: &str) -> Result<Vec<u8>, AddressError> {
    let mut bytes: Vec<u8> = Vec::new(); // big-endian magnitude
    for c in s.chars() {
        let digit = ALPHABET
            .iter()
            .position(|&a| a as char == c)
            .ok_or(AddressError::InvalidCharacter(c))? as u32;
        let mut carry = digit;
        for b in bytes.iter_mut().rev() {
            carry += (*b as u32) * 58;
            *b = (carry & 0xff) as u8;
            carry >>= 8;
        }
        while carry > 0 {
            bytes.insert(0, (carry & 0xff) as u8);
            carry >>= 8;
        }
    }
    Ok(bytes)
}

/// `octraAddressFromPubKey`: `"oct" + base58(SHA-256(pubkey))`.
pub fn address_from_pubkey(pubkey: &[u8]) -> String {
    let hash = Sha256::digest(pubkey);
    // A 32-byte hash is never empty input; encode cannot fail.
    format!("oct{}", base58_encode(&hash).expect("hash is non-empty"))
}

/// Strict circle-id shape: `^oct[1-9A-HJ-NP-Za-km-z]{44}$`
/// (47 chars total), as `isValidCircleId` in circle_server.dart.
/// Anything else must never reach the host page or asset routes
/// (W2-2).
pub fn is_valid_circle_id(id: &str) -> bool {
    let bytes = id.as_bytes();
    bytes.len() == 47
        && &bytes[0..3] == b"oct"
        && bytes[3..].iter().all(|b| ALPHABET.contains(b))
}

/// The wallet's loose recipient sanity check used across the app
/// (addWatchWallet and friends): trimmed, starts with `oct`,
/// 40..=64 chars. Note: this deliberately does NOT verify the
/// base58 charset — matching Dart behaviour.
pub fn is_plausible_address(address: &str) -> bool {
    let clean = address.trim();
    clean.starts_with("oct") && (40..=64).contains(&clean.len())
}

/// sha256(tag || 0x00 || u32be(len) || part || ...) — the framing
/// webcli uses for circle hashes (same as the resource key).
fn framed_hash(tag: &str, parts: &[&[u8]]) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(tag.as_bytes());
    h.update([0u8]);
    for part in parts {
        h.update((part.len() as u32).to_be_bytes());
        h.update(part);
    }
    h.finalize().into()
}

fn hex_of(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Derives the circle id a deploy will create, exactly as webcli
/// and `WalletController.deriveCircleId`:
/// seed = H("octra:circle_deploy_id:v1", [owner, nonce_be8,
/// H_hex("octra:circle_deploy_payload:v1", [deploy_body])]),
/// id = "oct" + first 44 base58 chars of the seed (cyclically
/// extended if the encoding is shorter).
pub fn derive_circle_id(owner_address: &str, deploy_nonce: u64, deploy_body: &str) -> String {
    let payload_hash = framed_hash(
        "octra:circle_deploy_payload:v1",
        &[deploy_body.as_bytes()],
    );
    let payload_hash_hex = hex_of(&payload_hash);
    let seed = framed_hash(
        "octra:circle_deploy_id:v1",
        &[
            owner_address.as_bytes(),
            &deploy_nonce.to_be_bytes(),
            payload_hash_hex.as_bytes(),
        ],
    );
    let b58 = base58_encode(&seed).expect("seed is non-empty");
    let part: String = if b58.len() >= 44 {
        b58[..44].to_string()
    } else if b58.is_empty() {
        "1".repeat(44)
    } else {
        let mut ext = b58.clone();
        let mut i = 0;
        while ext.len() < 44 {
            ext.push(b58.as_bytes()[i % b58.len()] as char);
            i += 1;
        }
        ext[..44].to_string()
    };
    format!("oct{part}")
}
