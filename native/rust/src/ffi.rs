//! C ABI for the whole crate, suitable for Dart FFI.
//!
//! Ownership contract (uniform across every function):
//! - Input strings: NUL-terminated UTF-8, borrowed for the call.
//! - Input byte buffers: `(ptr, len)`, borrowed for the call.
//! - Returned strings/buffers: heap-allocated by Rust; release
//!   exactly once with `octra_core_free_string` /
//!   `octra_core_free_bytes(ptr, len)`.
//! - Status returns: 0 = ok; negative = typed error (table below);
//!   `octra_core_last_error()` yields a thread-local, Rust-allocated
//!   message for the most recent failure on this thread (free it
//!   like any returned string; null if none).
//! - No panics cross the boundary (catch_unwind everywhere).
//!
//! Error codes:
//! - sealed: -1 incomplete metadata, -2 invalid envelope,
//!   -3 decrypt failed (wrong passphrase), -4 invalid payload,
//!   -5 integrity check failed
//! - chunks: -10 manifest parse, -11 unsupported format,
//!   -12 unsupported encoding, -13 chunk count mismatch,
//!   -14 chunk size mismatch, -15 chunk hash mismatch,
//!   -16 total size mismatch, -17 total hash mismatch
//! - address: -20 empty input, -21 invalid base58 character
//! - vault: -30 decrypt failed, -31 invalid payload
//! - stealth: -110 low-order peer key, -111 invalid recipient
//!   Ed25519 public key
//! - pvac_ser: -120 bad magic, -121 bad version, -122 wrong
//!   profile version, -123 wrong tag, -124 truncated/trailing,
//!   -125 structural/count/limit, -126 compressed-blob error
//! - generic: -100 null/invalid argument, -101 invalid UTF-8

use std::cell::RefCell;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use crate::address::AddressError;
use crate::chunks::ChunkError;
use crate::sealed::SealedError;

thread_local! {
    static LAST_ERROR: RefCell<Option<String>> = const { RefCell::new(None) };
}

fn set_last_error(msg: String) {
    LAST_ERROR.with(|e| *e.borrow_mut() = Some(msg));
}

/// Most recent error message on this thread, or null. Free with
/// `octra_core_free_string`.
#[no_mangle]
pub extern "C" fn octra_core_last_error() -> *mut c_char {
    let msg = LAST_ERROR.with(|e| e.borrow_mut().take());
    match msg {
        Some(m) => leak_string(m),
        None => std::ptr::null_mut(),
    }
}

/// # Safety
/// `ptr` must be a valid NUL-terminated C string or null.
unsafe fn cstr<'a>(ptr: *const c_char) -> Result<&'a str, i32> {
    if ptr.is_null() {
        set_last_error("null string argument".into());
        return Err(-100);
    }
    CStr::from_ptr(ptr).to_str().map_err(|_| {
        set_last_error("invalid UTF-8 in string argument".into());
        -101
    })
}

/// # Safety
/// `ptr` must be valid for `len` bytes, or null when `len == 0`.
unsafe fn bytes<'a>(ptr: *const u8, len: usize) -> Result<&'a [u8], i32> {
    if len == 0 {
        return Ok(&[]);
    }
    if ptr.is_null() {
        set_last_error("null buffer argument".into());
        return Err(-100);
    }
    Ok(slice::from_raw_parts(ptr, len))
}

fn leak_string(s: String) -> *mut c_char {
    // All outputs are hex/base64/addresses or our own messages —
    // none contain NUL. Fall back to empty string rather than panic.
    CString::new(s)
        .unwrap_or_else(|_| CString::new("").expect("empty CString"))
        .into_raw()
}

fn leak_bytes(b: Vec<u8>, out_len: *mut usize) -> *mut u8 {
    let boxed = b.into_boxed_slice();
    let len = boxed.len();
    let ptr = Box::leak(boxed).as_mut_ptr();
    if !out_len.is_null() {
        unsafe { *out_len = len };
    }
    ptr
}

fn sealed_code(e: &SealedError) -> i32 {
    set_last_error(e.to_string());
    match e {
        SealedError::IncompleteMetadata => -1,
        SealedError::InvalidEnvelope => -2,
        SealedError::DecryptFailed => -3,
        SealedError::InvalidPayload => -4,
        SealedError::IntegrityFailed => -5,
    }
}

fn chunk_code(e: &ChunkError) -> i32 {
    set_last_error(e.to_string());
    match e {
        ChunkError::ManifestParse(_) => -10,
        ChunkError::UnsupportedFormat(_) => -11,
        ChunkError::UnsupportedEncoding(_) => -12,
        ChunkError::ChunkCountMismatch { .. } => -13,
        ChunkError::ChunkSizeMismatch { .. } => -14,
        ChunkError::ChunkHashMismatch { .. } => -15,
        ChunkError::TotalSizeMismatch { .. } => -16,
        ChunkError::TotalHashMismatch { .. } => -17,
    }
}

fn address_code(e: &AddressError) -> i32 {
    set_last_error(e.to_string());
    match e {
        AddressError::EmptyInput => -20,
        AddressError::InvalidCharacter(_) => -21,
    }
}

// ── sealed ──────────────────────────────────────────────────────────

/// circle_resource_key -> hex string or null.
///
/// # Safety
/// Valid C strings or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_sealed_resource_key(
    circle_id: *const c_char,
    path: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(cid), Ok(p)) = (cstr(circle_id), cstr(path)) else {
            return std::ptr::null_mut();
        };
        leak_string(crate::sealed::circle_resource_key(cid, p))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// seal -> status; on success both out strings are Rust-allocated.
///
/// # Safety
/// Valid C strings; plaintext valid for its length; outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_sealed_seal(
    circle_id: *const c_char,
    key_id: *const c_char,
    passphrase: *const c_char,
    plaintext: *const u8,
    plaintext_len: usize,
    padding_class: *const c_char,
    out_ciphertext_b64: *mut *mut c_char,
    out_plaintext_hash: *mut *mut c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(cid), Ok(kid), Ok(pass), Ok(pad)) = (
            cstr(circle_id),
            cstr(key_id),
            cstr(passphrase),
            cstr(padding_class),
        ) else {
            return -100;
        };
        let Ok(pt) = bytes(plaintext, plaintext_len) else {
            return -100;
        };
        let (b64, hash) = crate::sealed::seal(cid, kid, pass, pt, pad);
        if !out_ciphertext_b64.is_null() {
            *out_ciphertext_b64 = leak_string(b64);
        }
        if !out_plaintext_hash.is_null() {
            *out_plaintext_hash = leak_string(hash);
        }
        0
    }))
    .unwrap_or(-100)
}

/// seal_with_nonce_and_padding -> status; deterministic variant
/// for byte-compatibility tests ONLY. Production code must use
/// `octra_core_sealed_seal` (random nonce): reusing a nonce under
/// the same read key breaks AES-GCM confidentiality/authenticity.
/// `nonce` must point to exactly 12 bytes; `padding` is appended
/// verbatim after the plaintext frame.
///
/// # Safety
/// Valid C strings; buffers valid for their lengths (nonce: 12);
/// outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_sealed_seal_with_nonce_and_padding(
    circle_id: *const c_char,
    key_id: *const c_char,
    passphrase: *const c_char,
    plaintext: *const u8,
    plaintext_len: usize,
    nonce: *const u8,
    padding: *const u8,
    padding_len: usize,
    out_ciphertext_b64: *mut *mut c_char,
    out_plaintext_hash: *mut *mut c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(cid), Ok(kid), Ok(pass)) =
            (cstr(circle_id), cstr(key_id), cstr(passphrase))
        else {
            return -100;
        };
        let (Ok(pt), Ok(nonce_bytes), Ok(pad)) = (
            bytes(plaintext, plaintext_len),
            bytes(nonce, 12),
            bytes(padding, padding_len),
        ) else {
            return -100;
        };
        let mut nonce_arr = [0u8; 12];
        nonce_arr.copy_from_slice(nonce_bytes);
        let (b64, hash) = crate::sealed::seal_with_nonce_and_padding(
            cid, kid, pass, pt, &nonce_arr, pad,
        );
        if !out_ciphertext_b64.is_null() {
            *out_ciphertext_b64 = leak_string(b64);
        }
        if !out_plaintext_hash.is_null() {
            *out_plaintext_hash = leak_string(hash);
        }
        0
    }))
    .unwrap_or(-100)
}

/// unseal -> status; on success out buffer is Rust-allocated.
///
/// # Safety
/// Valid C strings; outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_sealed_unseal(
    circle_id: *const c_char,
    key_id: *const c_char,
    passphrase: *const c_char,
    ciphertext_b64: *const c_char,
    expected_hash: *const c_char,
    out_plaintext: *mut *mut u8,
    out_plaintext_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(cid), Ok(kid), Ok(pass), Ok(b64), Ok(hash)) = (
            cstr(circle_id),
            cstr(key_id),
            cstr(passphrase),
            cstr(ciphertext_b64),
            cstr(expected_hash),
        ) else {
            return -100;
        };
        match crate::sealed::unseal(cid, kid, pass, b64, hash) {
            Ok(pt) => {
                let ptr = leak_bytes(pt, out_plaintext_len);
                if !out_plaintext.is_null() {
                    *out_plaintext = ptr;
                }
                0
            }
            Err(e) => sealed_code(&e),
        }
    }))
    .unwrap_or(-100)
}

// ── address ─────────────────────────────────────────────────────────

/// base58_encode -> string or null (empty input is an error,
/// matching Dart).
///
/// # Safety
/// Buffer valid for its length.
#[no_mangle]
pub unsafe extern "C" fn octra_core_base58_encode(
    data: *const u8,
    data_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(data) = bytes(data, data_len) else {
            return std::ptr::null_mut();
        };
        match crate::address::base58_encode(data) {
            Ok(s) => leak_string(s),
            Err(e) => {
                address_code(&e);
                std::ptr::null_mut()
            }
        }
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// base58_decode -> status; on success out buffer is Rust-allocated.
///
/// # Safety
/// Valid C string; outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_base58_decode(
    s: *const c_char,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(s) = cstr(s) else { return -100 };
        match crate::address::base58_decode(s) {
            Ok(b) => {
                let ptr = leak_bytes(b, out_len);
                if !out.is_null() {
                    *out = ptr;
                }
                0
            }
            Err(e) => address_code(&e),
        }
    }))
    .unwrap_or(-100)
}

/// address_from_pubkey -> "oct..." string or null.
///
/// # Safety
/// Buffer valid for its length.
#[no_mangle]
pub unsafe extern "C" fn octra_core_address_from_pubkey(
    pubkey: *const u8,
    pubkey_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(pk) = bytes(pubkey, pubkey_len) else {
            return std::ptr::null_mut();
        };
        leak_string(crate::address::address_from_pubkey(pk))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// is_valid_circle_id -> 1/0.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_is_valid_circle_id(id: *const c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| match cstr(id) {
        Ok(id) => crate::address::is_valid_circle_id(id) as i32,
        Err(_) => 0,
    }))
    .unwrap_or(0)
}

/// is_plausible_address (wallet's loose check) -> 1/0.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_is_plausible_address(address: *const c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| match cstr(address) {
        Ok(a) => crate::address::is_plausible_address(a) as i32,
        Err(_) => 0,
    }))
    .unwrap_or(0)
}

/// derive_circle_id -> "oct..." string or null.
///
/// # Safety
/// Valid C strings or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_derive_circle_id(
    owner_address: *const c_char,
    deploy_nonce: u64,
    deploy_body: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(owner), Ok(body)) = (cstr(owner_address), cstr(deploy_body)) else {
            return std::ptr::null_mut();
        };
        leak_string(crate::address::derive_circle_id(owner, deploy_nonce, body))
    }))
    .unwrap_or(std::ptr::null_mut())
}

// ── eip55 ───────────────────────────────────────────────────────────

/// check_eth_recipient -> 0 valid, 1 invalid format,
/// 2 invalid checksum, 3 unchecksummed.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_check_eth_recipient(address: *const c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| match cstr(address) {
        Ok(a) => crate::eip55::check_eth_recipient(a) as i32,
        Err(_) => 1,
    }))
    .unwrap_or(1)
}

/// to_checksum_address -> checksummed string or null on bad format.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_to_checksum_address(
    address: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(a) = cstr(address) else {
            return std::ptr::null_mut();
        };
        match crate::eip55::to_checksum_address(a) {
            Ok(s) => leak_string(s),
            Err(()) => {
                set_last_error(format!("Invalid Ethereum address: {a}"));
                std::ptr::null_mut()
            }
        }
    }))
    .unwrap_or(std::ptr::null_mut())
}

// ── chunks ──────────────────────────────────────────────────────────

/// reassemble_verified -> status; on success out buffer is
/// Rust-allocated. `chunk_ptrs`/`chunk_lens` are parallel arrays of
/// `chunk_count` entries, in manifest order.
///
/// # Safety
/// Manifest buffer valid for its length; chunk arrays valid for
/// `chunk_count` entries; each chunk buffer valid for its length;
/// outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_chunks_reassemble(
    manifest_json: *const u8,
    manifest_len: usize,
    chunk_ptrs: *const *const u8,
    chunk_lens: *const usize,
    chunk_count: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(manifest_bytes) = bytes(manifest_json, manifest_len) else {
            return -100;
        };
        if chunk_count > 0 && (chunk_ptrs.is_null() || chunk_lens.is_null()) {
            set_last_error("null chunk array argument".into());
            return -100;
        }
        let mut chunks: Vec<&[u8]> = Vec::with_capacity(chunk_count);
        for i in 0..chunk_count {
            let ptr = *chunk_ptrs.add(i);
            let len = *chunk_lens.add(i);
            match bytes(ptr, len) {
                Ok(b) => chunks.push(b),
                Err(code) => return code,
            }
        }
        match crate::chunks::reassemble_from_json(manifest_bytes, &chunks) {
            Ok(data) => {
                let ptr = leak_bytes(data, out_len);
                if !out.is_null() {
                    *out = ptr;
                }
                0
            }
            Err(e) => chunk_code(&e),
        }
    }))
    .unwrap_or(-100)
}

// ── vault ───────────────────────────────────────────────────────────

fn vault_code(e: &crate::vault::VaultError) -> i32 {
    set_last_error(e.to_string());
    match e {
        crate::vault::VaultError::DecryptFailed => -30,
        crate::vault::VaultError::InvalidPayload => -31,
    }
}

/// vault_derive_key -> status; writes the 32-byte PBKDF2 key to
/// `out_key` (caller-allocated, exactly 32 bytes).
///
/// # Safety
/// Valid C string; salt valid for its length; out_key writable
/// for 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn octra_core_vault_derive_key(
    pin: *const c_char,
    salt: *const u8,
    salt_len: usize,
    out_key: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(pin) = cstr(pin) else { return -100 };
        let Ok(salt) = bytes(salt, salt_len) else {
            return -100;
        };
        if out_key.is_null() {
            set_last_error("null out_key argument".into());
            return -100;
        }
        let key = crate::vault::derive_vault_key(pin, salt);
        std::ptr::copy_nonoverlapping(key.as_ptr(), out_key, 32);
        0
    }))
    .unwrap_or(-100)
}

/// vault_encrypt -> status; on success out buffer is
/// Rust-allocated packed blob (nonce || ciphertext || tag).
/// `nonce` may be null for a random nonce; otherwise it must
/// point to exactly 12 bytes. Key must be exactly 32 bytes.
///
/// # Safety
/// Buffers valid for their lengths; outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_vault_encrypt(
    key: *const u8,
    key_len: usize,
    plaintext: *const u8,
    plaintext_len: usize,
    nonce: *const u8,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(key), Ok(pt)) = (bytes(key, key_len), bytes(plaintext, plaintext_len))
        else {
            return -100;
        };
        let Ok(key_arr) = <&[u8; 32]>::try_from(key) else {
            set_last_error("vault key must be 32 bytes".into());
            return -100;
        };
        let nonce_arr;
        let nonce_ref = if nonce.is_null() {
            None
        } else {
            match bytes(nonce, 12) {
                Ok(n) => {
                    nonce_arr = <[u8; 12]>::try_from(n).expect("12 bytes");
                    Some(&nonce_arr)
                }
                Err(code) => return code,
            }
        };
        let blob = crate::vault::vault_encrypt(key_arr, pt, nonce_ref);
        let ptr = leak_bytes(blob, out_len);
        if !out.is_null() {
            *out = ptr;
        }
        0
    }))
    .unwrap_or(-100)
}

/// vault_decrypt -> status; on success out buffer is
/// Rust-allocated plaintext. Key must be exactly 32 bytes.
///
/// # Safety
/// Buffers valid for their lengths; outs writable.
#[no_mangle]
pub unsafe extern "C" fn octra_core_vault_decrypt(
    key: *const u8,
    key_len: usize,
    blob: *const u8,
    blob_len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(key), Ok(blob)) = (bytes(key, key_len), bytes(blob, blob_len)) else {
            return -100;
        };
        let Ok(key_arr) = <&[u8; 32]>::try_from(key) else {
            set_last_error("vault key must be 32 bytes".into());
            return -100;
        };
        match crate::vault::vault_decrypt(key_arr, blob) {
            Ok(pt) => {
                let ptr = leak_bytes(pt, out_len);
                if !out.is_null() {
                    *out = ptr;
                }
                0
            }
            Err(e) => vault_code(&e),
        }
    }))
    .unwrap_or(-100)
}

// ── tx helpers ──────────────────────────────────────────────────────

/// parse_units -> raw-units string or null on bad input.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_parse_units(
    human_amount: *const c_char,
    decimals: u32,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(amount) = cstr(human_amount) else {
            return std::ptr::null_mut();
        };
        match crate::tx::parse_units(amount, decimals) {
            Some(raw) => leak_string(raw),
            None => std::ptr::null_mut(),
        }
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// bridge_back_approve_calldata -> calldata string ("" on bad
/// amount) or null on bad argument.
///
/// # Safety
/// Valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_bridge_back_approve_calldata(
    human_amount: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(amount) = cstr(human_amount) else {
            return std::ptr::null_mut();
        };
        leak_string(crate::tx::bridge_back_approve_calldata(amount))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// bridge_back_burn_calldata -> calldata string ("" on bad input)
/// or null on bad argument.
///
/// # Safety
/// Valid C strings or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_bridge_back_burn_calldata(
    octra_recipient: *const c_char,
    human_amount: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(recip), Ok(amount)) = (cstr(octra_recipient), cstr(human_amount))
        else {
            return std::ptr::null_mut();
        };
        leak_string(crate::tx::bridge_back_burn_calldata(recip, amount))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// circle_asset_fee_ou -> fee in ou for a raw asset size.
#[no_mangle]
pub extern "C" fn octra_core_circle_asset_fee_ou(raw_bytes: i64) -> i64 {
    catch_unwind(|| crate::tx::circle_asset_fee_ou(raw_bytes)).unwrap_or(640000)
}

/// program_deploy_base_ou -> base fee in ou for a payload size.
#[no_mangle]
pub extern "C" fn octra_core_program_deploy_base_ou(payload_size: i64) -> i64 {
    catch_unwind(|| crate::tx::program_deploy_base_ou(payload_size)).unwrap_or(200000)
}

/// circle_deploy_body -> descriptor JSON string.
#[no_mangle]
pub extern "C" fn octra_core_circle_deploy_body(sealed: i32) -> *mut c_char {
    catch_unwind(|| leak_string(crate::tx::circle_deploy_body(sealed != 0)))
        .unwrap_or(std::ptr::null_mut())
}

// ── derivation ──────────────────────────────────────────────────────

/// derive_master_key -> status; writes 32-byte private key and
/// chain code to caller-allocated outs.
///
/// # Safety
/// Seed valid for its length; outs writable for 32 bytes each.
#[no_mangle]
pub unsafe extern "C" fn octra_core_derive_master_key(
    seed: *const u8,
    seed_len: usize,
    out_private_key: *mut u8,
    out_chain_code: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(seed) = bytes(seed, seed_len) else {
            return -100;
        };
        if out_private_key.is_null() || out_chain_code.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let keys = crate::derivation::derive_master_key(seed);
        std::ptr::copy_nonoverlapping(keys.private_key.as_ptr(), out_private_key, 32);
        std::ptr::copy_nonoverlapping(keys.chain_code.as_ptr(), out_chain_code, 32);
        0
    }))
    .unwrap_or(-100)
}

/// derive_child_key -> status; parent key/chain are 32 bytes
/// each; outs caller-allocated 32 bytes each.
///
/// # Safety
/// Buffers valid for 32 bytes; outs writable for 32 bytes each.
#[no_mangle]
pub unsafe extern "C" fn octra_core_derive_child_key(
    parent_private_key: *const u8,
    parent_chain_code: *const u8,
    index: u32,
    out_private_key: *mut u8,
    out_chain_code: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Ok(priv_bytes), Ok(chain_bytes)) =
            (bytes(parent_private_key, 32), bytes(parent_chain_code, 32))
        else {
            return -100;
        };
        if out_private_key.is_null() || out_chain_code.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let parent = crate::derivation::Keys {
            private_key: priv_bytes.try_into().expect("32 bytes"),
            chain_code: chain_bytes.try_into().expect("32 bytes"),
        };
        let keys = crate::derivation::derive_child_key(&parent, index);
        std::ptr::copy_nonoverlapping(keys.private_key.as_ptr(), out_private_key, 32);
        std::ptr::copy_nonoverlapping(keys.chain_code.as_ptr(), out_chain_code, 32);
        0
    }))
    .unwrap_or(-100)
}

/// derive_path -> status; `path` is `path_len` u32 indices.
///
/// # Safety
/// Seed/path valid for their lengths; outs writable 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn octra_core_derive_path(
    seed: *const u8,
    seed_len: usize,
    path: *const u32,
    path_len: usize,
    out_private_key: *mut u8,
    out_chain_code: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(seed) = bytes(seed, seed_len) else {
            return -100;
        };
        if path_len > 0 && path.is_null() {
            set_last_error("null path argument".into());
            return -100;
        }
        if out_private_key.is_null() || out_chain_code.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let path_slice: &[u32] = if path_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(path, path_len)
        };
        let keys = crate::derivation::derive_path(seed, path_slice);
        std::ptr::copy_nonoverlapping(keys.private_key.as_ptr(), out_private_key, 32);
        std::ptr::copy_nonoverlapping(keys.chain_code.as_ptr(), out_chain_code, 32);
        0
    }))
    .unwrap_or(-100)
}

/// derive_for_network -> status; writes the 32-byte private key.
///
/// # Safety
/// Seed valid for its length; out writable for 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn octra_core_derive_for_network(
    seed: *const u8,
    seed_len: usize,
    network_type: u32,
    network: u32,
    contract: u32,
    account: u32,
    index: u32,
    token: u32,
    subnet: u32,
    out_private_key: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(seed) = bytes(seed, seed_len) else {
            return -100;
        };
        if out_private_key.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let key = crate::derivation::derive_for_network(
            seed,
            network_type,
            network,
            contract,
            account,
            index,
            token,
            subnet,
        );
        std::ptr::copy_nonoverlapping(key.as_ptr(), out_private_key, 32);
        0
    }))
    .unwrap_or(-100)
}

// ── ed25519 ─────────────────────────────────────────────────────────

/// ed25519 public_key -> status; seed 32 bytes, out 32 bytes.
///
/// # Safety
/// Seed valid for 32 bytes; out writable for 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn octra_core_ed25519_public_key(
    seed: *const u8,
    out_public_key: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(seed_bytes) = bytes(seed, 32) else {
            return -100;
        };
        if out_public_key.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let seed: &[u8; 32] = seed_bytes.try_into().expect("32 bytes");
        let pubkey = crate::ed25519::public_key(seed);
        std::ptr::copy_nonoverlapping(pubkey.as_ptr(), out_public_key, 32);
        0
    }))
    .unwrap_or(-100)
}

/// ed25519 sign -> status; seed 32 bytes, out 64 bytes.
///
/// # Safety
/// Seed valid for 32 bytes; message valid for its length; out
/// writable for 64 bytes.
#[no_mangle]
pub unsafe extern "C" fn octra_core_ed25519_sign(
    seed: *const u8,
    message: *const u8,
    message_len: usize,
    out_signature: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(seed_bytes) = bytes(seed, 32) else {
            return -100;
        };
        let Ok(message) = bytes(message, message_len) else {
            return -100;
        };
        if out_signature.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let seed: &[u8; 32] = seed_bytes.try_into().expect("32 bytes");
        let signature = crate::ed25519::sign(seed, message);
        std::ptr::copy_nonoverlapping(signature.as_ptr(), out_signature, 64);
        0
    }))
    .unwrap_or(-100)
}

// ── stealth ─────────────────────────────────────────────────────────

fn stealth_code(e: &crate::stealth::StealthError) -> i32 {
    set_last_error(e.to_string());
    match e {
        crate::stealth::StealthError::LowOrderPublicKey => -110,
        crate::stealth::StealthError::InvalidRecipientPublicKey => -111,
        crate::stealth::StealthError::InvalidEncAmountLength => -100,
        crate::stealth::StealthError::DecryptFailed => -100,
    }
}

/// # Safety
/// `ptr` must be valid for `len` bytes; `out` writable for `len`.
unsafe fn copy_out(ptr: *const u8, len: usize) -> Option<Vec<u8>> {
    bytes(ptr, len).ok().map(|b| b.to_vec())
}

/// stealth view keypair -> status; seed 32 bytes, outs 32+32.
///
/// # Safety
/// Seed valid for 32 bytes; outs writable for 32 bytes each.
#[no_mangle]
pub unsafe extern "C" fn octra_core_stealth_view_keypair(
    ed_seed: *const u8,
    out_view_sk: *mut u8,
    out_view_pk: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(seed) = copy_out(ed_seed, 32) else { return -100 };
        if out_view_sk.is_null() || out_view_pk.is_null() {
            set_last_error("null out argument".into());
            return -100;
        }
        let seed: &[u8; 32] = seed.as_slice().try_into().expect("32 bytes");
        let (sk, pk) = crate::stealth::derive_view_keypair(seed);
        std::ptr::copy_nonoverlapping(sk.as_ptr(), out_view_sk, 32);
        std::ptr::copy_nonoverlapping(pk.as_ptr(), out_view_pk, 32);
        0
    }))
    .unwrap_or(-100)
}

/// stealth send fields -> status. Inputs: ephemeral secret (32),
/// recipient Ed25519 public key (32), recipient address (C
/// string), amount, blinding (32), nonce (12). Outs: eph_pub
/// (32), stealth_tag (16), claim_pub (32), enc_amount (68).
///
/// # Safety
/// Buffers valid/writable for their stated lengths; address a
/// valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_stealth_send_fields(
    ephemeral_sk: *const u8,
    recipient_ed_pub: *const u8,
    recipient_addr: *const c_char,
    amount: u64,
    blinding: *const u8,
    nonce: *const u8,
    out_eph_pub: *mut u8,
    out_stealth_tag: *mut u8,
    out_claim_pub: *mut u8,
    out_enc_amount: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(eph_sk), Some(recipient_pub), Some(blinding), Some(nonce)) = (
            copy_out(ephemeral_sk, 32),
            copy_out(recipient_ed_pub, 32),
            copy_out(blinding, 32),
            copy_out(nonce, 12),
        ) else {
            return -100;
        };
        let addr = match cstr(recipient_addr) {
            Ok(a) => a,
            Err(code) => return code,
        };
        if out_eph_pub.is_null()
            || out_stealth_tag.is_null()
            || out_claim_pub.is_null()
            || out_enc_amount.is_null()
        {
            set_last_error("null out argument".into());
            return -100;
        }
        match crate::stealth::stealth_send_fields(
            eph_sk.as_slice().try_into().expect("32 bytes"),
            recipient_pub.as_slice().try_into().expect("32 bytes"),
            addr,
            amount,
            blinding.as_slice().try_into().expect("32 bytes"),
            nonce.as_slice().try_into().expect("12 bytes"),
        ) {
            Ok(fields) => {
                std::ptr::copy_nonoverlapping(
                    fields.eph_pub.as_ptr(), out_eph_pub, 32);
                std::ptr::copy_nonoverlapping(
                    fields.stealth_tag.as_ptr(), out_stealth_tag, 16);
                std::ptr::copy_nonoverlapping(
                    fields.claim_pub.as_ptr(), out_claim_pub, 32);
                std::ptr::copy_nonoverlapping(
                    fields.enc_amount.as_ptr(), out_enc_amount, 68);
                0
            }
            Err(e) => stealth_code(&e),
        }
    }))
    .unwrap_or(-100)
}

/// stealth scan one output -> 1 match (outs written), 0 no
/// match, negative on argument errors. Inputs: view secret
/// (32), eph_pub (32), stealth_tag (16), enc_amount (len).
/// Outs: amount (u64), blinding (32), claim_secret (32).
///
/// # Safety
/// Buffers valid/writable for their stated lengths.
#[no_mangle]
pub unsafe extern "C" fn octra_core_stealth_scan_one(
    view_sk: *const u8,
    eph_pub: *const u8,
    stealth_tag: *const u8,
    enc_amount: *const u8,
    enc_amount_len: usize,
    out_amount: *mut u64,
    out_blinding: *mut u8,
    out_claim_secret: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(view_sk), Some(eph_pub), Some(tag), Some(enc)) = (
            copy_out(view_sk, 32),
            copy_out(eph_pub, 32),
            copy_out(stealth_tag, 16),
            copy_out(enc_amount, enc_amount_len),
        ) else {
            return -100;
        };
        if out_amount.is_null()
            || out_blinding.is_null()
            || out_claim_secret.is_null()
        {
            set_last_error("null out argument".into());
            return -100;
        }
        match crate::stealth::stealth_scan_one(
            view_sk.as_slice().try_into().expect("32 bytes"),
            eph_pub.as_slice().try_into().expect("32 bytes"),
            tag.as_slice().try_into().expect("16 bytes"),
            &enc,
        ) {
            Some((amount, blinding, claim_secret)) => {
                *out_amount = amount;
                std::ptr::copy_nonoverlapping(
                    blinding.as_ptr(), out_blinding, 32);
                std::ptr::copy_nonoverlapping(
                    claim_secret.as_ptr(), out_claim_secret, 32);
                1
            }
            None => 0,
        }
    }))
    .unwrap_or(-100)
}

// ── pvac_ser parser/validator ─────────────────────────────────────

fn pvac_ser_code(e: &crate::pvac_ser::PvacSerError) -> i32 {
    use crate::pvac_ser::PvacSerError as E;
    set_last_error(e.to_string());
    match e {
        E::BadMagic => -120,
        E::BadVersion(_) => -121,
        E::WrongProfileVersion { .. } => -122,
        E::WrongTag { .. } => -123,
        E::Truncated | E::TrailingBytes => -124,
        E::CompressedBadHeader
        | E::CompressedTooLarge
        | E::CompressedExpansionRatio
        | E::CompressedSizeMismatch => -126,
        _ => -125,
    }
}

/// Validate a pvac_ser cipher for a profile (0 = legacy,
/// 1 = extended) -> status; writes the cipher version to
/// `out_version` on success. This is the Dec 5 gate: a legacy
/// v1/v2 cipher handed to the extended profile (or vice versa)
/// fails here with -122 instead of mis-decoding in C++.
///
/// # Safety
/// `data` valid for `len` bytes; `out_version` writable or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_pvac_validate_cipher(
    data: *const u8,
    len: usize,
    profile: i32,
    out_version: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(raw) = copy_out(data, len) else { return -100 };
        let profile = match profile {
            0 => crate::pvac_ser::PvacProfile::Legacy,
            1 => crate::pvac_ser::PvacProfile::Extended,
            _ => {
                set_last_error("unknown pvac profile code".into());
                return -100;
            }
        };
        match crate::pvac_ser::validate_cipher_for_profile(&raw, profile) {
            Ok(cipher) => {
                if !out_version.is_null() {
                    *out_version = cipher.version;
                }
                0
            }
            Err(e) => pvac_ser_code(&e),
        }
    }))
    .unwrap_or(-100)
}

/// Validate a pvac_ser pubkey (raw or compress-packed) ->
/// status; writes version / compressed flag on success.
///
/// # Safety
/// `data` valid for `len` bytes; outs writable or null.
#[no_mangle]
pub unsafe extern "C" fn octra_core_pvac_validate_pubkey(
    data: *const u8,
    len: usize,
    out_version: *mut u8,
    out_compressed: *mut u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(raw) = copy_out(data, len) else { return -100 };
        match crate::pvac_ser::parse_pubkey(&raw) {
            Ok(pk) => {
                if !out_version.is_null() {
                    *out_version = pk.version;
                }
                if !out_compressed.is_null() {
                    *out_compressed = pk.compressed as u8;
                }
                0
            }
            Err(e) => pvac_ser_code(&e),
        }
    }))
    .unwrap_or(-100)
}

// ── memory ──────────────────────────────────────────────────────────

/// Frees a string returned by this library.
///
/// # Safety
/// `ptr` must come from this library, freed at most once.
#[no_mangle]
pub unsafe extern "C" fn octra_core_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

/// Frees a byte buffer returned by this library.
///
/// # Safety
/// `ptr`/`len` must come from this library, freed at most once.
#[no_mangle]
pub unsafe extern "C" fn octra_core_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(Box::from_raw(slice::from_raw_parts_mut(ptr, len)));
    }
}
