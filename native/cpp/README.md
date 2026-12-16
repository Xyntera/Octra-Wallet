# Octra Native C++ Core

This native core wraps the vendored `native/vendor/webcli/pvac` implementation and exports the
same C ABI consumed by Flutter through `lib/native/octra_core_bridge.dart`.

## Why C++ Here

The wallet repository vendors the required native PVAC implementation under:

```text
native/vendor/webcli/pvac
```

That implementation exposes a C API:

```text
native/vendor/webcli/pvac/pvac_c_api.h
native/vendor/webcli/pvac/pvac_c_api.cpp
```

It is not Rust, but it is native and can be loaded by Flutter through the same
Dart FFI bridge. The language behind the ABI is invisible to Dart.

## Implemented Operations

Call `octra_core_execute_privacy_operation` with JSON:

```json
{
  "op": "register_pubkey",
  "private_key_b64": "..."
}
```

Supported `op` values:

- `register_pubkey`
- `fhe_encrypt`
- `fhe_decrypt`
- `encrypt_balance`
- `decrypt_balance`
- `stealth_prepare_send` (stealth fields precomputed by the
  Rust/Dart glue in `lib/utils/stealth.dart` and passed in:
  `eph_pub_b64`, `stealth_tag_hex`, `claim_pub_hex`,
  `enc_amount_b64`)
- `stealth_prepare_claim`

`derive_view_keypair` and `stealth_scan_outputs` are no longer
C++ ops: stealth glue (X25519/SHA-256/AES-256-GCM) lives in the
Rust core + Dart fallback since the PVAC glue plan, which is
what lets every platform build drop OpenSSL libcrypto and
TweetNaCl. Byte-compat is pinned by `pvac_vectors.py` (this
core) and the crate/Dart stealth fixture tests.

`fhe_encrypt`, `encrypt_balance`, and `decrypt_balance` require caller-provided
secure random values:

- `seed_b64`: 32 bytes
- `blinding_b64`: 32 bytes for balance operations

The Flutter layer should generate these values with platform secure randomness.

## Host Build

```bash
native/cpp/build_host.sh
```

Output:

```text
native/cpp/target/local/liboctra_core.so
```

## Android Build

Requires the Android NDK only (no OpenSSL since the PVAC glue
plan):

```bash
export ANDROID_NDK_HOME=/path/to/android-ndk
native/cpp/build_android.sh
```

Outputs:

```text
android/app/src/main/jniLibs/arm64-v8a/liboctra_core.so
android/app/src/main/jniLibs/armeabi-v7a/liboctra_core.so
android/app/src/main/jniLibs/x86_64/liboctra_core.so
```

## iOS Build

Requires macOS and Xcode (no OpenSSL since the PVAC glue plan):

```bash
native/cpp/build_ios.sh
```

Outputs:

```text
native/cpp/target/ios/iphoneos-arm64/liboctra_core.a
native/cpp/target/ios/iphonesimulator-arm64/liboctra_core.a
```
