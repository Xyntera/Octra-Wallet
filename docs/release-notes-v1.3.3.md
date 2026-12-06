# Release notes — Octra Wallet v1.3.3

Released 2026-12-06. GitHub release: https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.3.3 — all 8 assets (signed Android APK, Linux deb/tar.gz, macOS dmg/zip, Windows Setup.exe/zip, SHA256SUMS).

## Commits (as Xyntera)

- Build — dual-profile PVAC core: `803e98d2` (branch `v1.3.3-dual-core`, version 1.3.3+9)
- Merge to main: `93e9ecb7`

## What changed

- **Dual-profile PVAC core.** Both PVAC stacks now live in one native library on every platform. The extended stack compiles from the same source with all symbols renamed (`pvac_*` → `pvacx_*`, `pvac`/`pvac_ser`/`octra` namespaces renamed, exports as `octra_core_ext_*`), so the two stacks link side by side with zero packaging changes. All six build scripts (Android, iOS, macOS, Linux, Windows, host) carry the dual compile via a shared `ext_defs.sh`.
- **Routing by network:** mainnet → legacy profile, devnet → extended profile, stamped into every PVAC operation and routed inside the worker isolate. The key-state card reads correctly on both networks.
- **Verified:** legacy keygen hash `95f9e130…` and extended `87ab83b3…` both match their standalone builds byte-for-byte; 90.04625 OCT encrypt/decrypt round-trips pass on both stacks in the same library; original smoke test still green; `flutter analyze` clean.
- **Bug caught before shipping:** the serializer namespace `pvac_ser` was missing from the first rename pass, so the linker merged the two stacks' wire formats and the extended stack rejected its own ciphers. The host test caught it; renamed, rebuilt, clean.

## Why

Mainnet and devnet want opposite key formats right now: mainnet's node rejects the new extended format (`load_pubkey failed: pvac_ser: bad version`) and has no `octra_pvacMigrationStatus` endpoint, while devnet runs node v3.0.0 with the migration endpoints live and ~1,035 stealth outputs. v1.3.2 fixed mainnet only; v1.3.3 makes PVAC work on both networks.
