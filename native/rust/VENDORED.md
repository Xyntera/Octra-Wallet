# Vendored: octra-core-rust

This crate is vendored from the standalone repo
**Xyntera/octra-core-rust** at commit
`05cb3605530ba8c30bce7f952496c78bbfee563f` (2026-12-14).

It replaces the dormant 149-line FFI scaffold that previously lived
in `native/rust/` (a placeholder for a `pvac-rs` crate that does not
exist publicly — only browser WASM). PVAC remains the C++ core in
`native/cpp/`.

## Local divergences from upstream

- `Cargo.toml`: `[lib] name = "octra_rust_core"` (upstream default
  `octra_core`) so the built library is
  `liboctra_rust_core.so` / `.dylib` / `octra_rust_core.dll` and
  cannot collide with the C++ PVAC `liboctra_core.*` in Android
  jniLibs or desktop bundles. FFI symbol names are unchanged
  (`octra_core_*`); they are resolved per-library handle.
- `src/ffi.rs`: added `octra_core_sealed_seal_with_nonce_and_padding`
  (2026-12-14, slice 3) — deterministic seal for byte-compatibility
  tests only; production uses the random-nonce seal. Mirrored in
  the local octra-core-rust working copy; upstream repo needs a
  sync commit (pending Abdurahman's push approval).
- `src/vault.rs` + `tests/vault_vectors.rs` + vault FFI
  (2026-12-14, slice 4): vault crypto module, byte-compatible
  with existing user vaults (Dart-generated known-answer
  fixtures). Mirrored in the local octra-core-rust working copy;
  same pending upstream sync.
- Build scripts (`build_*.sh`) are wallet-repo glue, not upstream.
- `dart/octra_core.dart`, `examples/`, `tools/`, `SPIKE.md` from
  upstream are not vendored; the Dart binding lives in
  `lib/native/octra_rust_core.dart` (chunks surface only, for now).

## Syncing

Copy `src/`, `tests/`, `Cargo.toml`, `Cargo.lock` from the upstream
repo, re-apply the lib-name divergence, update the commit above,
and run `cargo test --release` here before committing.

- Slice 6 (2026-12-14): added `src/derivation.rs` (HD
  derivation) + FFI and the crate's first new dependency,
  `ed25519-dalek =2.2.0` (default-features off, std only).
  Mirrored in the local octra-core-rust copy; upstream sync
  pending his push approval.
