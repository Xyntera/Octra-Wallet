# Release notes — Octra Wallet v1.3.2

Released 2026-12-06. GitHub release: https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.3.2 — all 8 assets (signed Android APK, Linux deb/tar.gz, macOS dmg/zip, Windows Setup.exe/zip, SHA256SUMS).

## Commits (as Xyntera)

- Batch — PVAC restore + full QA pass (62 files): `60a868cf`
- PVAC design optimisation: `e5f567c4`
- Merge to main: `41ea747e`
- Branch CI run #119 fully green; Release run #8 green.

## What changed

- **PVAC restored on mainnet (Option A).** The native core now builds against the preserved legacy webcli tree (`webcli-legacy`); the derived pubkey is byte-identical to v1.2.0 for the same seed, smoke tests and cross-core cipher round-trips pass, and the core self-reports `pvac_profile: legacy-v1`. Registration, Encrypt, Decrypt and Private Send work again on mainnet. The synced upstream tree stays alongside for the future switch.
- **Wrong private balance fixed.** An encrypted balance of 90.04625 OCT created under the legacy format was mis-decoded by the extended core into a garbage ~10¹⁸ value. The legacy core reads it exactly, and a new guard rejects implausible decodes (negative, non-zero high field, or over 10¹¹ OCT) so a mis-decode can never display as a balance again.
- **PVAC key state is now always visible.** The Private Balance card shows green "Encryption key active", amber "not set up" with a one-tap Set up button, or a red warning on key conflict; the menu has a PRIVACY · PVAC section with a live status chip. A missing key is no longer discovered mid-transaction.
- **Swap rebuilt** — two-panel pay/receive layout with balances + MAX, live rate, colour-coded price impact with warnings, fee + total-debit breakdown in the PIN confirm, fresh reserves before confirming, and balance validation before the PIN.
- **Bridge** — pre-PIN validation (address, amount, balance + fee) and an itemised confirm.
- **Full QA pass** (full list in `QA_FIXES.md`): clipboard auto-clear now covers Export secrets; lock-screen biometric soft-lock fixed; insufficient-balance guards in Public Send / Encrypt / Bulk confirms (Bulk now shows the real per-recipient fee total); contacts and custom-RPC-URL validation; flat-chart fix; tx-details spinner and setup-import spinner can no longer hang; friendly error text replaces raw "Bad state:" errors.
- **Dart registration fixes:** one shared in-flight registration (no races), truthful per-point errors via `lastPvacRegistrationError`, and the menu item no longer shows an info message as a red error.

## Known limits

- This build is mainnet-correct (legacy profile). PVAC on devnet wants the extended profile — fixed in v1.3.3 (dual-profile core).
- The private layer on mainnet itself is dormant (463 stealth outputs ever, last 19 Oct 2026); the node still lacks `octra_pvacMigrationStatus`, so the official client's key-switch upgrade flow cannot run there either.
