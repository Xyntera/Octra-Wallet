//! HD key derivation ported from `lib/utils/derivation.dart`
//! (matching walletgen.js): SLIP-0010-style Ed25519 derivation
//! with HMAC-SHA512, master key from `"Octra seed"`.
//!
//! Byte-compatibility is existential here — a different derived
//! key is a different wallet. Pinned by Dart-generated fixtures
//! in `tests/derivation_vectors.rs` (master, hardened child,
//! non-hardened child — which needs the Ed25519 public key, via
//! ed25519-dalek — and full deriveForNetwork paths).

use hmac::{Hmac, Mac};
use sha2::Sha512;

const HARDENED: u32 = 0x8000_0000;
const SEED_KEY: &[u8] = b"Octra seed";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Keys {
    pub private_key: [u8; 32],
    pub chain_code: [u8; 32],
}

fn hmac_sha512(key: &[u8], data: &[u8]) -> [u8; 64] {
    let mut mac = <Hmac<Sha512> as Mac>::new_from_slice(key)
        .expect("HMAC accepts any key size");
    mac.update(data);
    mac.finalize().into_bytes().into()
}

fn split(digest: [u8; 64]) -> Keys {
    let mut private_key = [0u8; 32];
    let mut chain_code = [0u8; 32];
    private_key.copy_from_slice(&digest[..32]);
    chain_code.copy_from_slice(&digest[32..]);
    Keys {
        private_key,
        chain_code,
    }
}

/// Matches walletgen.js deriveMasterKey.
pub fn derive_master_key(seed: &[u8]) -> Keys {
    split(hmac_sha512(SEED_KEY, seed))
}

/// Matches walletgen.js deriveChildKeyEd25519: hardened children
/// hash `0x00 || priv || index_be`, normal children hash
/// `pub || index_be`, keyed by the parent chain code.
pub fn derive_child_key(parent: &Keys, index: u32) -> Keys {
    let index_bytes = index.to_be_bytes();
    let mut data = Vec::with_capacity(37);
    if index & HARDENED != 0 {
        data.push(0x00);
        data.extend_from_slice(&parent.private_key);
    } else {
        let pubkey = ed25519_dalek::SigningKey::from_bytes(&parent.private_key)
            .verifying_key()
            .to_bytes();
        data.extend_from_slice(&pubkey);
    }
    data.extend_from_slice(&index_bytes);
    split(hmac_sha512(&parent.chain_code, &data))
}

/// Matches walletgen.js derivePath.
pub fn derive_path(seed: &[u8], path: &[u32]) -> Keys {
    let mut keys = derive_master_key(seed);
    for &index in path {
        keys = derive_child_key(&keys, index);
    }
    keys
}

/// Matches walletgen.js deriveForNetwork: path
/// [H+345, H+coinType, H+network, H+contract, H+account,
///  H+token, H+subnet, index], returns the private key.
/// (Dart addition wraps in u32 the same way for in-range inputs;
/// the Dart dispatch guards parameter ranges.)
#[allow(clippy::too_many_arguments)]
pub fn derive_for_network(
    seed: &[u8],
    network_type: u32,
    network: u32,
    contract: u32,
    account: u32,
    index: u32,
    token: u32,
    subnet: u32,
) -> [u8; 32] {
    let coin_type = if network_type == 0 { 0 } else { network_type };
    let path = [
        HARDENED.wrapping_add(345),
        HARDENED.wrapping_add(coin_type),
        HARDENED.wrapping_add(network),
        HARDENED.wrapping_add(contract),
        HARDENED.wrapping_add(account),
        HARDENED.wrapping_add(token),
        HARDENED.wrapping_add(subnet),
        index,
    ];
    derive_path(seed, &path).private_key
}
