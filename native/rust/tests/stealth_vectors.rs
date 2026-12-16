//! Stealth glue fixtures generated from the vendored C++ stack
//! (webcli-legacy `lib/stealth.hpp` + `crypto_utils.hpp` +
//! TweetNaCl, compiled standalone) for fixed inputs:
//! eph_sk = 9..40, recipient ed25519 seed = 100..131,
//! blinding = 7..38, amount = 777,
//! recipient addr = "octTestRecipientAddress1111111111111111111".
//! The enc_amount blob carries a C++-random nonce; decrypting it
//! here proves AES-256-GCM wire compat in the C++ -> Rust
//! direction (the reverse is pinned by the Dart differential
//! tests and the fixed-nonce round-trip below).

use octra_rust_core::stealth::{
    claim_pub, claim_secret, decrypt_stealth_amount, derive_view_keypair,
    ecdh_shared_secret, ed25519_pub_to_x25519, encrypt_stealth_amount,
    stealth_scan_one, stealth_send_fields, stealth_tag,
    x25519_public_key, StealthError,
};

fn unhex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

fn arr<const N: usize>(s: &str) -> [u8; N] {
    unhex(s).try_into().unwrap()
}

const EPH_SK: &str =
    "090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728";
const EPH_PUB: &str =
    "808be2169ea81b45e407e79ce4e092add24a9fc6ec23843317cac34215f11822";
const RECIPIENT_SEED: &str =
    "6465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f80818283";
const RECIPIENT_ED_PUB: &str =
    "0bbc346a57667c380120bd9c7fd7e51d2c5fdfea37cd2f5bf405b2c6bf6f2d78";
const RECIPIENT_VIEW_PUB: &str =
    "5bccd484527714f28eb6b6fa9e43feabae73eab192aef1e7d59d2111343d7b70";
const VIEW_SK: &str =
    "6846779755e884ab17637435bac06937155ff978cb2d2081030147535989f97d";
const SHARED: &str =
    "d8fed27efc109acfbb6499a898faf2abcd4bdf9f9ec4b498fc43d7919716ed9c";
const TAG: &str = "07b35c6e0e11c53316b4f2a93df00467";
const CLAIM_SECRET: &str =
    "bb1251fc549d8d333071dfc88b5f6fe31a54d0586f3ea36a34446cde3b45a641";
const CLAIM_PUB: &str =
    "0865be802c845e9bcf48247f0da835bdab1d4962552cb152d2e38582afd78349";
const BLINDING: &str =
    "0708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20212223242526";
const ADDR: &str = "octTestRecipientAddress1111111111111111111";
// C++ encrypt_stealth_amount output (random nonce), base64.
const ENC_AMOUNT_CPP_B64: &str =
    "bX9zOULkxljDAIX60trSwTCtZyCuRNjZgRW9Ue7hqZ/7z5KyBEVNpgFldQmUfDcGY3tSbHTvmgc08Hek+T/E7R/5FZw=";

#[test]
fn view_keypair_matches_cpp() {
    let (sk, pk) = derive_view_keypair(&arr(RECIPIENT_SEED));
    assert_eq!(sk, arr::<32>(VIEW_SK));
    assert_eq!(pk, arr::<32>(RECIPIENT_VIEW_PUB));
}

#[test]
fn ed25519_pub_conversion_matches_cpp() {
    assert_eq!(
        ed25519_pub_to_x25519(&arr(RECIPIENT_ED_PUB)).unwrap(),
        arr::<32>(RECIPIENT_VIEW_PUB)
    );
}

#[test]
fn shared_secret_tag_and_claim_match_cpp() {
    let eph_sk = arr::<32>(EPH_SK);
    assert_eq!(x25519_public_key(&eph_sk), arr::<32>(EPH_PUB));
    let shared =
        ecdh_shared_secret(&eph_sk, &arr(RECIPIENT_VIEW_PUB)).unwrap();
    assert_eq!(shared, arr::<32>(SHARED));
    // Recipient side derives the same secret.
    let shared2 =
        ecdh_shared_secret(&arr(VIEW_SK), &arr(EPH_PUB)).unwrap();
    assert_eq!(shared2, shared);
    assert_eq!(stealth_tag(&shared), arr::<16>(TAG));
    assert_eq!(claim_secret(&shared), arr::<32>(CLAIM_SECRET));
    assert_eq!(
        claim_pub(&claim_secret(&shared), ADDR),
        arr::<32>(CLAIM_PUB)
    );
}

#[test]
fn decrypts_cpp_enc_amount() {
    use base64::Engine;
    let blob = base64::engine::general_purpose::STANDARD
        .decode(ENC_AMOUNT_CPP_B64)
        .unwrap();
    let (amount, blinding) =
        decrypt_stealth_amount(&arr(SHARED), &blob).unwrap();
    assert_eq!(amount, 777);
    assert_eq!(blinding, arr::<32>(BLINDING));
}

#[test]
fn send_fields_and_scan_round_trip() {
    let nonce: [u8; 12] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
    let fields = stealth_send_fields(
        &arr(EPH_SK),
        &arr(RECIPIENT_ED_PUB),
        ADDR,
        777,
        &arr(BLINDING),
        &nonce,
    )
    .unwrap();
    assert_eq!(fields.eph_pub, arr::<32>(EPH_PUB));
    assert_eq!(fields.stealth_tag, arr::<16>(TAG));
    assert_eq!(fields.claim_pub, arr::<32>(CLAIM_PUB));
    // Fixed-nonce enc_amount is deterministic; pin its bytes so
    // the Dart fallback differential has a Rust-side anchor.
    let direct = encrypt_stealth_amount(
        &arr(SHARED),
        777,
        &arr(BLINDING),
        &nonce,
    );
    assert_eq!(fields.enc_amount, direct);

    let scanned = stealth_scan_one(
        &arr(VIEW_SK),
        &fields.eph_pub,
        &fields.stealth_tag,
        &fields.enc_amount,
    )
    .expect("own output must scan");
    assert_eq!(scanned.0, 777);
    assert_eq!(scanned.1, arr::<32>(BLINDING));
    assert_eq!(scanned.2, arr::<32>(CLAIM_SECRET));

    // Wrong tag / wrong view key / tampered blob: skipped.
    assert!(stealth_scan_one(
        &arr(VIEW_SK),
        &fields.eph_pub,
        &[0u8; 16],
        &fields.enc_amount,
    )
    .is_none());
    let mut tampered = fields.enc_amount;
    tampered[20] ^= 1;
    assert!(stealth_scan_one(
        &arr(VIEW_SK),
        &fields.eph_pub,
        &fields.stealth_tag,
        &tampered,
    )
    .is_none());
}

#[test]
fn low_order_peer_key_rejected() {
    // u = 0 is a low-order point: X25519 output is all zero.
    assert_eq!(
        ecdh_shared_secret(&arr(EPH_SK), &[0u8; 32]),
        Err(StealthError::LowOrderPublicKey)
    );
    // Scanning skips it instead of erroring.
    assert!(stealth_scan_one(
        &arr(VIEW_SK),
        &[0u8; 32],
        &arr(TAG),
        &[0u8; 68],
    )
    .is_none());
}

#[test]
fn invalid_recipient_pubkey_rejected() {
    // y = 2 has no Edwards x (not on the curve).
    let mut bad = [0u8; 32];
    bad[0] = 2;
    assert_eq!(
        ed25519_pub_to_x25519(&bad),
        Err(StealthError::InvalidRecipientPublicKey)
    );
}

#[test]
fn enc_amount_length_and_tag_checked() {
    assert_eq!(
        decrypt_stealth_amount(&arr(SHARED), &[0u8; 67]),
        Err(StealthError::InvalidEncAmountLength)
    );
    assert_eq!(
        decrypt_stealth_amount(&arr(SHARED), &[0u8; 68]),
        Err(StealthError::DecryptFailed)
    );
}
