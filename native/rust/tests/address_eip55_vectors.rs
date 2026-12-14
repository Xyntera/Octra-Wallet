//! Differential tests vs the Dart implementation. Expected values
//! were produced by running lib/address.dart and
//! lib/utils/eth_address.dart headlessly (gen_vectors2.dart /
//! vectors2.json), plus the official EIP-55 vectors from
//! test/eth_address_test.dart. derive_circle_id vectors come from a
//! verbatim transcription of wallet.dart (it imports Flutter and
//! cannot run under plain dart) — see SPIKE.md.

use octra_rust_core::address::*;
use octra_rust_core::eip55::*;

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn unhex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn base58_matches_dart() {
    let cases = [
        ("00", ""),
        ("000001", "2"),
        ("000000050607", "2gsG"),
        ("68656c6c6f20776f726c64", "StV1DL6CwTryKyV"),
        (
            "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
            "thX6LZfHDZZKUs92febYZhYRcXddmzfzF2NvTkPNE",
        ),
        (
            "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
            "JEKNVnkbo3jma5nREBBJCDoXFVeKkD56V3xKrvRmWxFG",
        ),
        (
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "GKot5hBsd81kMupNCXHaqbhv3huEbxAFMLnpcX2hniwn",
        ),
    ];
    for (input_hex, expected) in cases {
        assert_eq!(
            base58_encode(&unhex(input_hex)).unwrap(),
            expected,
            "input {input_hex}"
        );
    }
    // Dart throws FormatException on empty input.
    assert_eq!(base58_encode(&[]), Err(AddressError::EmptyInput));
}

#[test]
fn base58_decode_round_trip_and_rejects() {
    // Round-trip holds for values without leading zero bytes (the
    // Dart encoding drops them by design).
    for input in [
        vec![1u8],
        vec![0xff; 32],
        b"hello world".to_vec(),
        (1..=32u8).collect::<Vec<_>>(),
    ] {
        let encoded = base58_encode(&input).unwrap();
        assert_eq!(base58_decode(&encoded).unwrap(), input);
    }
    assert_eq!(base58_decode(""), Ok(vec![]));
    assert_eq!(base58_decode("1"), Ok(vec![])); // digit zero
    assert_eq!(base58_decode("2"), Ok(vec![1]));
    for bad in ["0", "O", "I", "l", "abc!", "oct BtEb"] {
        assert!(
            matches!(base58_decode(bad), Err(AddressError::InvalidCharacter(_))),
            "{bad:?} must be rejected"
        );
    }
}

#[test]
fn address_from_pubkey_matches_dart() {
    assert_eq!(
        address_from_pubkey(&(0..32u8).collect::<Vec<_>>()),
        "oct7ffZx9dmRweYnDbecGybaF66gitu9cbWBsJBzNEWF47v"
    );
    assert_eq!(
        address_from_pubkey(&[0u8; 32]),
        "oct7tkzFg8RHBmMw1ncRJZCCZAizgq4rwCftTKYLce8RU8t"
    );
    assert_eq!(
        address_from_pubkey(&[0xa5u8; 32]),
        "octHzq22FT6hAj6CFP1oArGK29KysceWhs6bDA6rpDesu9Q"
    );
}

#[test]
fn circle_id_validation() {
    assert!(is_valid_circle_id(
        "octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9"
    ));
    assert!(is_valid_circle_id(
        "octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ"
    ));
    for bad in [
        "",
        "oct",
        "octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh",   // 43 body
        "octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh99", // 45 body
        "oct0tEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9",  // '0' not base58
        "octOtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9",  // 'O'
        "octltEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9",  // 'l'
        "OCTBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9",  // case
        "octBtEb5kVCcLwTvsd234XuBxy7MKoxzhUfWCzVr615Qrh9 ", // trailing space
    ] {
        assert!(!is_valid_circle_id(bad), "{bad:?}");
    }
}

#[test]
fn plausible_address_matches_wallet_check() {
    assert!(is_plausible_address(
        "oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw"
    ));
    assert!(is_plausible_address(
        "  oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw  "
    ));
    // Loose by design: charset is NOT checked in Dart either.
    assert!(is_plausible_address(&format!("oct{}", "0".repeat(44))));
    assert!(!is_plausible_address("octShort"));
    assert!(!is_plausible_address(&format!("oct{}", "1".repeat(70))));
    assert!(!is_plausible_address(
        "xct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw"
    ));
}

#[test]
fn derive_circle_id_matches_transcribed_dart() {
    assert_eq!(
        derive_circle_id(
            "oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw",
            4,
            "{\"privacy_class\":\"public\",\"resource_mode\":\"public_resources\"}"
        ),
        "octED45AYhZK38KGdsaDH8nSCyhfoKHWyaDaMFUnn5LvHLj"
    );
    assert_eq!(
        derive_circle_id(
            "oct4XJpBgiUY8589fDjtRCtieapZR2VhbaXXPykpn4exUXw",
            5,
            "{\"privacy_class\":\"scoped\",\"resource_mode\":\"public_resources\"}"
        ),
        "octAAw9JWNakQApxwM88bQbmmWfJzSWAEkYFi3Chg23DYiw"
    );
    assert_eq!(
        derive_circle_id("octEzYcpPdKtYUFkvNtq9Yh7MDFrxyNng4auh8Rreik5SMu", 0, "{}"),
        "octGqizfy9BoXisHXmnqEY7Y1DxRmPjUprbLBQQSVMWMkLT"
    );
    // Derived ids always satisfy the strict shape.
    assert!(is_valid_circle_id(&derive_circle_id("octX", 12345, "body")));
}

#[test]
fn keccak256_matches_dart_and_canonical() {
    assert_eq!(
        hex(&keccak256(b"")),
        "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
    );
    assert_eq!(
        hex(&keccak256(b"abc")),
        "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"
    );
    assert_eq!(
        hex(&keccak256(&[0x61u8; 200])),
        "96ea54061def936c4be90b518992fdc6f12f535068a256229aca54267b4d084d"
    );
    assert_eq!(
        hex(&keccak256(&[0x61u8; 136])),
        "a6c4d403279fe3e0af03729caada8374b5ca54d8065329a3ebcaeb4b60aa386e"
    );
    assert_eq!(
        hex(&keccak256(&[0x61u8; 135])),
        "34367dc248bbd832f4e3e69dfaac2f92638bd0bbd18f2912ba4ef454919cf446"
    );
}

#[test]
fn eip55_official_vectors() {
    let checksummed = [
        "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed",
        "0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359",
        "0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB",
        "0xD1220A0cf47c7B9Be7A2E6BA89F429762e7b9aDb",
    ];
    for addr in checksummed {
        assert_eq!(check_eth_recipient(addr), EthRecipientCheck::Valid, "{addr}");
        assert_eq!(
            to_checksum_address(&addr.to_ascii_lowercase()).unwrap(),
            addr
        );
        assert_eq!(
            to_checksum_address(&addr.to_ascii_uppercase().replacen("0X", "0x", 1)).unwrap(),
            addr
        );
        assert_eq!(
            check_eth_recipient(&addr.to_ascii_lowercase()),
            EthRecipientCheck::Unchecksummed
        );
    }
}

#[test]
fn eip55_classification_matches_dart() {
    use EthRecipientCheck::*;
    let cases = [
        ("0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", Valid),
        ("0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed", Unchecksummed),
        ("0x5AAEB6053F3E94C9B9A09F33669435E7EF1BEAED", Unchecksummed),
        ("0x5aaeb6053F3E94C9b9A09f33669435E7Ef1BeAed", InvalidChecksum),
        ("0x1111111111111111111111111111111111111111", Unchecksummed),
        ("  0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed  ", Valid),
        ("", InvalidFormat),
        ("0x", InvalidFormat),
        ("5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", InvalidFormat),
        ("0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAe", InvalidFormat),
        ("0xZZAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", InvalidFormat),
        ("0X5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed", InvalidFormat),
    ];
    for (addr, expected) in cases {
        assert_eq!(check_eth_recipient(addr), expected, "{addr:?}");
    }
    assert!(to_checksum_address("0x123").is_err());
}
