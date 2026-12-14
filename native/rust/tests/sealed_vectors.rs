//! Byte-compatibility tests. Every expected value below was produced
//! by running the wallet's real Dart implementation
//! (lib/utils/circle_sealed.dart) headlessly — see
//! ~/workspace/rust-spike/gen_vectors.dart and vectors.json.

use octra_rust_core::sealed::*;

const CIRCLE: &str = "octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9";
const KEY_ID: &str = "key-2026-01";
const PASS: &str = "correct horse battery staple";
const PLAINTEXT: &[u8] = b"Hello, sealed circle! Octra Wallet spike vector #1.";

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

#[test]
fn resource_keys_match_dart() {
    let index = "85f89f8e33a7395f75b9d81fd38422e982e778ab20b7187476a84d8a7fd23b42";
    assert_eq!(circle_resource_key(CIRCLE, "/index.html"), index);
    assert_eq!(circle_resource_key(CIRCLE, "index.html"), index);
    assert_eq!(circle_resource_key(CIRCLE, ""), index);
    assert_eq!(circle_resource_key(CIRCLE, "  "), index);
    assert_eq!(
        circle_resource_key(CIRCLE, "/a/b/c.txt"),
        "b95ef76cb033356f3f3b4c50d3db02f0a4476cb9dd11166cff4ac80d17fae381"
    );
    assert_eq!(
        circle_resource_key(CIRCLE, "/ünïcode/文件.txt"),
        "4289e8f38f8acbd68affc95ba6202bc6661ecce69d6880d65d7e3e05112362a8"
    );
}

#[test]
fn pbkdf2_read_key_matches_dart() {
    assert_eq!(
        hex(&derive_sealed_read_key(CIRCLE, KEY_ID, PASS)),
        "edff5a2a572d7d369cc3a109409b5a70d5e159f208b8f896a8923f69f4df174f"
    );
}

#[test]
fn digest_salts_match_dart() {
    let plain = "[\"octra:circle:sealed_digest\",\"octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9\",\"key-2026-01\"]";
    assert_eq!(sealed_digest_salt(CIRCLE, KEY_ID, true), plain);
    assert_eq!(sealed_digest_salt(CIRCLE, KEY_ID, false), plain);
    // DEL + control-char edge case: V8 escapes DEL, Dart jsonEncode doesn't.
    assert_eq!(
        sealed_digest_salt("octX\u{7f}Y", "k\u{1}z", true),
        "[\"octra:circle:sealed_digest\",\"octX\\u007fY\",\"k\\u0001z\"]"
    );
    assert_eq!(
        sealed_digest_salt("octX\u{7f}Y", "k\u{1}z", false),
        "[\"octra:circle:sealed_digest\",\"octX\u{7f}Y\",\"k\\u0001z\"]"
    );
}

#[test]
fn fixed_nonce_seal_matches_dart_byte_for_byte() {
    let nonce: [u8; 12] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
    let (b64, hash) = seal_with_nonce_and_padding(CIRCLE, KEY_ID, PASS, PLAINTEXT, &nonce, &[]);
    assert_eq!(
        b64,
        "T0NSUzEAAQIDBAUGBwgJCguDjUJGRftrFFZVPCDj7PDooBtS76rlsYfKr9c4utCr8WCm1PKjJFxNgMpe2V7sI4NGffl9Co7Dw754BcLeezg5YSkBKOQ2IA=="
    );
    assert_eq!(
        hash,
        "274edcf5e5d94608d6f3decb92a66db4aa7b4a7ccc55cfc08e3bf018f453a50a"
    );
}

#[test]
fn unseal_dart_envelope() {
    let pt = unseal(
        CIRCLE,
        KEY_ID,
        PASS,
        "T0NSUzEAAQIDBAUGBwgJCguDjUJGRftrFFZVPCDj7PDooBtS76rlsYfKr9c4utCr8WCm1PKjJFxNgMpe2V7sI4NGffl9Co7Dw754BcLeezg5YSkBKOQ2IA==",
        "274edcf5e5d94608d6f3decb92a66db4aa7b4a7ccc55cfc08e3bf018f453a50a",
    )
    .expect("Dart-produced envelope must unseal");
    assert_eq!(pt, PLAINTEXT);
}

#[test]
fn round_trip_and_padding_lengths() {
    for (class, frame_len) in [("none", 55usize), ("4k", 4096), ("16k", 16384), ("128k", 131072)] {
        let (b64, hash) = seal(CIRCLE, KEY_ID, PASS, PLAINTEXT, class);
        // envelope = 5 magic + 12 nonce + frame + 16 tag
        let raw_len = {
            use base64::{engine::general_purpose::STANDARD, Engine};
            STANDARD.decode(&b64).unwrap().len()
        };
        assert_eq!(raw_len, 5 + 12 + frame_len + 16, "class {class}");
        let pt = unseal(CIRCLE, KEY_ID, PASS, &b64, &hash).unwrap();
        assert_eq!(pt, PLAINTEXT, "class {class}");
    }
}

#[test]
fn wrong_passphrase_and_tamper_fail() {
    let (b64, hash) = seal(CIRCLE, KEY_ID, PASS, PLAINTEXT, "none");
    assert_eq!(
        unseal(CIRCLE, KEY_ID, "wrong passphrase", &b64, &hash),
        Err(SealedError::DecryptFailed)
    );
    let bad_hash = "0".repeat(64);
    assert_eq!(
        unseal(CIRCLE, KEY_ID, PASS, &b64, &bad_hash),
        Err(SealedError::IntegrityFailed)
    );
    assert_eq!(
        unseal(CIRCLE, "", PASS, &b64, &hash),
        Err(SealedError::IncompleteMetadata)
    );
    assert_eq!(
        unseal(CIRCLE, KEY_ID, PASS, "aGVsbG8=", &hash),
        Err(SealedError::InvalidEnvelope)
    );
}
