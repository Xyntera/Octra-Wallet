//! pvac_ser parser tests against the item-1 vector corpus
//! (fixtures/pvac_corpus/cipher_v1..v5.bin, copied from
//! native/cpp/vectors/corpus — hashes pinned there and in the
//! Dart differential test) plus synthetic pubkeys and malformed
//! inputs. Every malformed input must fail typed, never parse.

use octra_rust_core::pvac_ser::{
    parse_cipher, parse_pubkey, serialize_cipher, serialize_pubkey_raw,
    validate_cipher_for_profile, PvacProfile, PvacSerError,
};

const CORPUS: [(u8, &[u8]); 5] = [
    (1, include_bytes!("fixtures/pvac_corpus/cipher_v1.bin")),
    (2, include_bytes!("fixtures/pvac_corpus/cipher_v2.bin")),
    (3, include_bytes!("fixtures/pvac_corpus/cipher_v3.bin")),
    (4, include_bytes!("fixtures/pvac_corpus/cipher_v4.bin")),
    (5, include_bytes!("fixtures/pvac_corpus/cipher_v5.bin")),
];

#[test]
fn corpus_parses_and_round_trips() {
    for (version, raw) in CORPUS {
        let cipher = parse_cipher(raw)
            .unwrap_or_else(|e| panic!("v{version} parse: {e}"));
        assert_eq!(cipher.version, version);
        assert_eq!(cipher.slots, 1);
        assert_eq!(cipher.layers.len(), 2);
        assert_eq!(cipher.edges.len(), 39);
        assert_eq!(serialize_cipher(&cipher), raw, "v{version} round-trip");
    }
}

#[test]
fn profile_gate_blocks_dec5_misdecode_shape() {
    for (version, raw) in CORPUS {
        let legacy = validate_cipher_for_profile(raw, PvacProfile::Legacy);
        let extended =
            validate_cipher_for_profile(raw, PvacProfile::Extended);
        if version <= 2 {
            assert!(legacy.is_ok(), "v{version} legacy");
            assert_eq!(
                extended.unwrap_err(),
                PvacSerError::WrongProfileVersion {
                    version,
                    profile: PvacProfile::Extended
                }
            );
        } else {
            assert!(extended.is_ok(), "v{version} extended");
            assert_eq!(
                legacy.unwrap_err(),
                PvacSerError::WrongProfileVersion {
                    version,
                    profile: PvacProfile::Legacy
                }
            );
        }
    }
}

#[test]
fn malformed_ciphers_rejected_typed() {
    let good = CORPUS[1].1; // v2
    let mut bad_magic = good.to_vec();
    bad_magic[0] = b'X';
    assert_eq!(parse_cipher(&bad_magic), Err(PvacSerError::BadMagic));

    let mut bad_version = good.to_vec();
    bad_version[4] = 0x7f;
    assert_eq!(
        parse_cipher(&bad_version),
        Err(PvacSerError::BadVersion(0x7f))
    );

    let mut wrong_tag = good.to_vec();
    wrong_tag[5] = 1;
    assert_eq!(
        parse_cipher(&wrong_tag),
        Err(PvacSerError::WrongTag {
            expected: 0,
            got: 1
        })
    );

    assert_eq!(
        parse_cipher(&good[..good.len() / 2]).unwrap_err(),
        PvacSerError::CountExceedsData
    );
    assert!(parse_cipher(&[]).is_err());
    assert!(parse_cipher(&good[..10]).is_err());

    let mut trailing = good.to_vec();
    trailing.push(0);
    assert_eq!(
        parse_cipher(&trailing),
        Err(PvacSerError::TrailingBytes)
    );

    // Corrupt a layer PC point (v2 layout: header 6 + slots 8 +
    // layers 8 + rule 1 + seed 24 + R_com 32 + PC count 8 = 87).
    let mut bad_point = good.to_vec();
    for b in &mut bad_point[87..119] {
        *b = 0xff;
    }
    assert_eq!(
        parse_cipher(&bad_point),
        Err(PvacSerError::InvalidRistrettoPoint)
    );

    // Slots = 0 and slots over the v4 public limit.
    let mut zero_slots = good.to_vec();
    zero_slots[6..14].copy_from_slice(&0u64.to_le_bytes());
    assert_eq!(
        parse_cipher(&zero_slots),
        Err(PvacSerError::CipherSlotLimit)
    );
    let mut v4_big_slots = CORPUS[3].1.to_vec();
    v4_big_slots[6..14].copy_from_slice(&9u64.to_le_bytes());
    assert_eq!(
        parse_cipher(&v4_big_slots),
        Err(PvacSerError::CipherSlotLimit)
    );
}

/// Builds a minimal structurally-valid raw pubkey:
/// B=3, m_bits=64, n_bits=2 (params are shape-checked only).
fn synthetic_pubkey(version: u8) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(b"PVAC");
    out.push(version);
    out.push(1); // TAG_PUBKEY
    // params: B, m_bits, n_bits, h_col_wt, x_col_wt, err_wt
    for v in [3i32, 64, 2, 1, 1, 1] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for v in [120.0f64, 0.5, 1.0] {
        out.extend_from_slice(&v.to_bits().to_le_bytes());
    }
    out.extend_from_slice(&1000u64.to_le_bytes()); // edge_budget
    for v in [4096i32, 16384, 1, 8] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for v in [0.25f64, 0.75] {
        out.extend_from_slice(&v.to_bits().to_le_bytes());
    }
    out.extend_from_slice(&2i32.to_le_bytes()); // recrypt_rounds
    out.extend_from_slice(&42u64.to_le_bytes()); // canon_tag
    // H: 2 columns of 64 bits
    out.extend_from_slice(&2u64.to_le_bytes());
    for col in 0..2u64 {
        out.extend_from_slice(&64u64.to_le_bytes()); // nbits
        out.extend_from_slice(&1u64.to_le_bytes()); // words
        out.extend_from_slice(&(0x1234u64 + col).to_le_bytes());
    }
    // perm = identity, inv = identity
    out.extend_from_slice(&64u64.to_le_bytes());
    for i in 0..64i32 {
        out.extend_from_slice(&i.to_le_bytes());
    }
    out.extend_from_slice(&64u64.to_le_bytes());
    for i in 0..64i32 {
        out.extend_from_slice(&i.to_le_bytes());
    }
    out.extend_from_slice(&[7u8; 32]); // H_digest
    out.extend_from_slice(&5u64.to_le_bytes()); // omega lo
    out.extend_from_slice(&0u64.to_le_bytes()); // omega hi
    out.extend_from_slice(&3u64.to_le_bytes()); // powg_B count
    for i in 0..3u64 {
        out.extend_from_slice(&(i + 1).to_le_bytes());
        out.extend_from_slice(&0u64.to_le_bytes());
    }
    if version >= 3 {
        // Ristretto identity point encoding (all zero).
        out.extend_from_slice(&[0u8; 32]);
    }
    if version >= 5 {
        out.push(2); // MiMC x5 v7
    }
    out
}

#[test]
fn synthetic_pubkeys_parse_and_round_trip_all_versions() {
    for version in 1..=5u8 {
        let raw = synthetic_pubkey(version);
        let pk = parse_pubkey(&raw)
            .unwrap_or_else(|e| panic!("pubkey v{version}: {e}"));
        assert_eq!(pk.version, version);
        assert!(!pk.compressed);
        assert_eq!(pk.params.b, 3);
        assert_eq!(pk.h.len(), 2);
        assert_eq!(serialize_pubkey_raw(&pk), raw, "v{version}");
    }
}

#[test]
fn malformed_pubkeys_rejected_typed() {
    let raw = synthetic_pubkey(5);

    let mut bad_profile = raw.clone();
    *bad_profile.last_mut().unwrap() = 9;
    assert!(matches!(
        parse_pubkey(&bad_profile),
        Err(PvacSerError::Structure(_))
    ));

    // Break the permutation (duplicate entry).
    let mut bad_perm = raw.clone();
    // perm starts after header/params/canon/H: find via parse of
    // a v2 key is fiddly; instead corrupt the last perm entry
    // region by flipping a byte inside the identity sequence.
    let pos = bad_perm
        .windows(8)
        .position(|w| w == [63, 0, 0, 0, 64, 0, 0, 0])
        .expect("perm tail + inv count");
    bad_perm[pos] = 62; // perm[63] = 62 duplicates perm[62]
    assert!(matches!(
        parse_pubkey(&bad_perm),
        Err(PvacSerError::Structure(_))
    ));

    assert!(parse_pubkey(&raw[..raw.len() - 1]).is_err());
    let mut trailing = raw.clone();
    trailing.push(1);
    assert_eq!(
        parse_pubkey(&trailing),
        Err(PvacSerError::TrailingBytes)
    );
    // Cipher bytes are not a pubkey.
    assert!(matches!(
        parse_pubkey(CORPUS[1].1),
        Err(PvacSerError::WrongTag { .. })
    ));
    // Compressed-header guards.
    assert_eq!(
        parse_pubkey(&[0xEC, 0, 0]),
        Err(PvacSerError::CompressedBadHeader)
    );
    let mut huge = vec![0xEC];
    huge.extend_from_slice(&(64u32 * 1024 * 1024).to_be_bytes());
    huge.extend_from_slice(&[0u8; 16]);
    assert_eq!(
        parse_pubkey(&huge),
        Err(PvacSerError::CompressedTooLarge)
    );
}
