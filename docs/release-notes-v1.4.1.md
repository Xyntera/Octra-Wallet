# Release notes — Octra Wallet v1.4.1

Released 2026-12-06. GitHub release: https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.4.1 — all 8 assets (signed Android APK, Linux deb/tar.gz, macOS dmg/zip, Windows Setup.exe/zip, SHA256SUMS).

## Commits (as Xyntera)

- Build — hide-balances toggle + backup reminder: `a6e5a46c` (branch `v1.4.1-quick-wins`, version 1.4.1+12)
- Merge to main: PR #6, merge commit `5ba32a6c`
- Branch CI green (run 47654707423 — Flutter checks, native host PVAC build, Android APK, iOS static libraries), main Flutter Native Mobile + Flutter Desktop green, Release run green (47655811394).

## What changed

The two roadmap quick wins queued behind Circles (full detail in QA_FIXES.md §10).

**Hide-balances toggle** — a persisted privacy preference for shared screens. Toggle it from the eye button on the Home Public Balance card or in Settings → Security. While on, amounts render as `••••••` on both Home balance cards, the Portfolio total and per-wallet breakdown, and token balances in the token manager and pickers. The OCT/USD market price stays visible (it is not a balance), and transaction history amounts — records, not balances — stay visible. Display-only; no amount math changed.

**Backup reminder** — until a wallet's recovery backup is confirmed, an amber card on Home offers "Back up now" (opens the PIN-gated Export sheet) and "I've saved it" (records the confirmation behind an explicit warning dialog). Confirmation is tracked per address with seed semantics: confirming one wallet confirms every wallet sharing its seed phrase, derived accounts added later inherit a confirmed seed, imports are confirmed by construction (the user supplied the secret), and the first-run backup screen's "I have saved it" now records the confirmation it always implied. Wallets created before v1.4.1 start unconfirmed — that is the point of the safety net — and wallets holding no secret never show the reminder.

Verified: `flutter analyze` clean; no native changes.

## Worth checking on device

Both features are verified by analysis and green builds only (no device in the build environment). Quick checks: toggle the eye on Home and confirm Portfolio masks too; on a wallet whose backup was never confirmed, the amber card should sit under the balance cards and disappear permanently after "I've saved it".
