//! Ethereum recipient validation for the bridge lock flow (R-1
//! hardening): EIP-55 checksum enforcement, ported from
//! `lib/utils/eth_address.dart` with identical classification
//! semantics. Keccak-256 is the original Keccak padding (domain
//! byte 0x01), NOT FIPS SHA3-256 — via the `sha3` crate's
//! `Keccak256`.

use sha3::{Digest, Keccak256};

/// Outcome of [`check_eth_recipient`], mirroring Dart's
/// `EthRecipientCheck` enum (same order — FFI codes match).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EthRecipientCheck {
    /// Mixed-case address whose EIP-55 checksum verifies.
    Valid = 0,
    /// Not `0x` + 40 hex characters.
    InvalidFormat = 1,
    /// Mixed-case address whose EIP-55 checksum does NOT verify —
    /// a character is almost certainly wrong.
    InvalidChecksum = 2,
    /// All-lowercase or all-uppercase: well-formed, but the spelling
    /// carries no checksum, so a typo is undetectable.
    Unchecksummed = 3,
}

fn is_eth_address_format(addr: &str) -> bool {
    let bytes = addr.as_bytes();
    bytes.len() == 42
        && &bytes[0..2] == b"0x"
        && bytes[2..].iter().all(|b| b.is_ascii_hexdigit())
}

/// Classify an Ethereum address the user typed as a bridge lock
/// recipient. Surrounding whitespace is ignored.
pub fn check_eth_recipient(address: &str) -> EthRecipientCheck {
    let addr = address.trim();
    if !is_eth_address_format(addr) {
        return EthRecipientCheck::InvalidFormat;
    }
    let hex = &addr[2..];
    let has_lower = hex.bytes().any(|b| b.is_ascii_lowercase() && b.is_ascii_hexdigit() && b >= b'a');
    let has_upper = hex.bytes().any(|b| b.is_ascii_uppercase() && b.is_ascii_hexdigit() && b >= b'A');
    if !has_lower || !has_upper {
        return EthRecipientCheck::Unchecksummed;
    }
    // Format was just verified, so checksum computation cannot fail.
    if to_checksum_address(addr).as_deref() == Ok(addr) {
        EthRecipientCheck::Valid
    } else {
        EthRecipientCheck::InvalidChecksum
    }
}

/// The EIP-55 checksummed spelling of `address` (any input casing).
/// `Err(())` if the address is not `0x` + 40 hex (Dart throws
/// FormatException).
pub fn to_checksum_address(address: &str) -> Result<String, ()> {
    let addr = address.trim();
    if !is_eth_address_format(addr) {
        return Err(());
    }
    let lower = addr[2..].to_ascii_lowercase();
    let hash = Keccak256::digest(lower.as_bytes());
    let mut out = String::with_capacity(42);
    out.push_str("0x");
    for (i, ch) in lower.chars().enumerate() {
        let nibble = (hash[i >> 1] >> if i % 2 == 0 { 4 } else { 0 }) & 0xf;
        if nibble >= 8 {
            out.extend(ch.to_uppercase());
        } else {
            out.push(ch);
        }
    }
    Ok(out)
}

/// Keccak-256 digest (Ethereum's hash — original Keccak padding,
/// not SHA3-256). Exposed for parity with the Dart helper.
pub fn keccak256(input: &[u8]) -> [u8; 32] {
    Keccak256::digest(input).into()
}
