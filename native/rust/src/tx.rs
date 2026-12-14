//! Tx-building helpers ported from `lib/wallet.dart`: human-amount
//! parsing, bridge-back (wOCT -> OCT) Ethereum calldata, circle
//! asset/deploy fee table, program deploy fee, and the circle
//! deploy descriptor body.
//!
//! These are byte-critical (calldata is signed by the user's EVM
//! wallet; the descriptor body is hashed into the circle id), so
//! Dart quirks are reproduced exactly — including `_parseUnits`
//! stripping every non-digit character ('1,000.5' and even '1e3'
//! parse as amounts) and truncating excess fraction digits.
//! Pinned by Dart-generated fixtures in `tests/tx_vectors.rs`.

/// Ethereum bridge contract (spender for approve / burn target).
pub const BRIDGE_ETH_CONTRACT: &str = "0xE7eD69b852fd2a1406080B26A37e8E04e7dA4caE";

/// Dart `_parseUnits`: parse a human decimal amount into raw
/// integer units (as a decimal string), or None on bad input.
/// Quirks preserved: surrounding whitespace trimmed, leading '-'
/// rejected, more than one '.' rejected, every non-digit stripped
/// from both parts, fraction truncated (not rounded) to
/// `decimals`, leading zeros stripped, zero renders as "0".
pub fn parse_units(human_amount: &str, decimals: u32) -> Option<String> {
    let value = human_amount.trim();
    if value.is_empty() || value.starts_with('-') {
        return None;
    }
    let parts: Vec<&str> = value.split('.').collect();
    if parts.len() > 2 {
        return None;
    }
    let whole: String = parts[0].chars().filter(|c| c.is_ascii_digit()).collect();
    let mut fraction: String = if parts.len() == 2 {
        parts[1].chars().filter(|c| c.is_ascii_digit()).collect()
    } else {
        String::new()
    };
    if whole.is_empty() && fraction.is_empty() {
        return None;
    }
    let decimals = decimals as usize;
    if fraction.len() > decimals {
        fraction.truncate(decimals);
    }
    while fraction.len() < decimals {
        fraction.push('0');
    }
    let raw = format!(
        "{}{}",
        if whole.is_empty() { "0" } else { &whole },
        fraction
    );
    let raw = raw.trim_start_matches('0');
    Some(if raw.is_empty() {
        "0".to_string()
    } else {
        raw.to_string()
    })
}

/// Dart's amount guard for bridge calldata:
/// `(int.tryParse(raw) ?? 0) <= 0` — Dart int is 64-bit, so a raw
/// value overflowing i64 is treated as invalid, exactly as here.
fn raw_amount_valid(raw: &str) -> bool {
    raw.parse::<i64>().map(|v| v > 0).unwrap_or(false)
}

fn eth_uint(v: u64) -> String {
    format!("{v:064x}")
}

/// ERC-20 approve calldata: let the bridge contract spend the
/// wOCT about to be burned. Empty string on a bad amount.
pub fn bridge_back_approve_calldata(human_amount: &str) -> String {
    let Some(raw) = parse_units(human_amount, 6) else {
        return String::new();
    };
    if !raw_amount_valid(&raw) {
        return String::new();
    }
    let spender = format!(
        "{:0>64}",
        BRIDGE_ETH_CONTRACT[2..].to_ascii_lowercase()
    );
    format!(
        "0x095ea7b3{spender}{}",
        eth_uint(raw.parse::<u64>().expect("validated i64-positive"))
    )
}

/// Bridge burn calldata: burn wOCT, naming the Octra recipient.
/// ABI-encodes (string, uint) exactly like upstream's
/// abiEncodeStringUint. Empty string on bad input.
///
/// The recipient is encoded as its UTF-8 bytes with the length
/// word = byte length. Dart encodes UTF-16 code units; the two
/// agree exactly for ASCII (every real Octra address), and the
/// Dart dispatch keeps non-ASCII recipients on the Dart path.
pub fn bridge_back_burn_calldata(octra_recipient: &str, human_amount: &str) -> String {
    let Some(raw) = parse_units(human_amount, 6) else {
        return String::new();
    };
    let recip = octra_recipient.trim();
    if !raw_amount_valid(&raw) || recip.is_empty() {
        return String::new();
    }
    let str_hex: String = recip.bytes().map(|b| format!("{b:02x}")).collect();
    let padded_len = str_hex.len().div_ceil(64) * 64;
    let padded_str = format!("{str_hex:0<padded_len$}");
    format!(
        "0xe3e3aed0{}{}{}{}",
        eth_uint(0x40),
        eth_uint(raw.parse::<u64>().expect("validated i64-positive")),
        eth_uint(recip.len() as u64),
        padded_str
    )
}

/// webcli's circle asset fee table on raw size, with the wave-6
/// correction: the 160000 ou tier is strict (< 2 MiB) per the
/// deployed node, other boundaries keep webcli's `<=`.
pub fn circle_asset_fee_ou(raw_bytes: i64) -> i64 {
    if raw_bytes <= 4096 {
        5000
    } else if raw_bytes <= 16384 {
        10000
    } else if raw_bytes <= 32768 {
        20000
    } else if raw_bytes <= 131072 {
        40000
    } else if raw_bytes <= 524288 {
        80000
    } else if raw_bytes < 2097152 {
        160000
    } else if raw_bytes <= 8388608 {
        320000
    } else {
        640000
    }
}

/// webcli's program deploy base fee: 200000 ou + 1000 ou per
/// started KiB of deploy payload. Dart integer division truncates
/// toward zero; payload sizes are non-negative in practice.
pub fn program_deploy_base_ou(payload_size: i64) -> i64 {
    200000 + ((payload_size + 1023) / 1024) * 1000
}

/// The circle deploy descriptor JSON, byte-identical to webcli's
/// deployPayload + deploy_body assembly (key order matters: the
/// descriptor is hashed into the circle id).
pub fn circle_deploy_body(sealed: bool) -> String {
    let (privacy_class, resource_mode) = if sealed {
        ("sealed", "sealed_read")
    } else {
        ("public", "public_resources")
    };
    format!(
        "{{\"runtime\":\"octb\",\"privacy_class\":\"{privacy_class}\",\
         \"browser_mode\":\"native_sealed\",\
         \"resource_mode\":\"{resource_mode}\",\"code_b64\":null,\
         \"policy_hash\":null,\"members_root\":null,\
         \"export_policy\":null,\"limits\":{{\
         \"max_stable_bytes\":\"33554432\",\
         \"max_assets_bytes\":\"33554432\",\
         \"max_inline_value\":\"65536\",\
         \"max_wasm_bytes\":\"33554432\"}}}}"
    )
}
