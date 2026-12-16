//! Octra Wallet core library (Rust).
//!
//! Byte-compatible ports of the wallet's Dart implementations,
//! designed to be called from Dart via FFI (see [`ffi`]) while the
//! Flutter UI stays as-is. PVAC remains the native C++ core vendored
//! from webcli — this crate covers the wallet-logic/crypto layer
//! around it:
//!
//! - [`sealed`] — sealed-circle resource crypto (OCRS1 envelope,
//!   PBKDF2-HMAC-SHA256 120k, AES-256-GCM), port of
//!   `lib/utils/circle_sealed.dart`.
//! - [`address`] — base58 codec, address derivation, circle-id
//!   validation/derivation, port of `lib/address.dart` +
//!   `deriveCircleId`.
//! - [`eip55`] — EIP-55 checksum validation for bridge recipients,
//!   port of `lib/utils/eth_address.dart`.
//! - [`chunks`] — hash-verified chunked-asset reassembly (fix for
//!   security finding (c): the Dart length-only check passed
//!   corrupted chunks).
//! - [`vault`] — wallet vault crypto (AES-256-GCM +
//!   PBKDF2-HMAC-SHA256 150k PIN keys), port of
//!   `lib/utils/vault.dart`; byte-compatible with existing vaults.

pub mod address;
pub mod chunks;
pub mod derivation;
pub mod ed25519;
pub mod eip55;
pub mod ffi;
pub mod pvac_ser;
pub mod sealed;
pub mod stealth;
pub mod tx;
pub mod vault;
