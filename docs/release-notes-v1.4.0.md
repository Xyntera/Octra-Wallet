# Release notes — Octra Wallet v1.4.0

Released 2026-12-06. GitHub release: https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.4.0 — all 8 assets (signed Android APK, Linux deb/tar.gz, macOS dmg/zip, Windows Setup.exe/zip, SHA256SUMS).

## Commits (as Xyntera)

- Build — Circles viewer (read-only): `6bf683c9` (branch `v1.4.0-circles`, version 1.4.0+11)
- Merge to main: `9b85bb93`
- Branch CI #126 green (Flutter checks, native host PVAC build, Android APK, iOS static libraries), main #127 green, Desktop #15 green, Release run #11 green.
- Tidy-up alongside this release: the five merged branches (`v1.3.4-ui-refresh`, `v1.3.3-dual-core`, `v1.3.2-pvac-qa`, `v1.3.1-lock-screen`, `sync-v1.3.0`) were deleted, and the v1.3.2–v1.3.4 release-notes docs were committed to main (`9ab792f1`).

## What changed

**Circles viewer (read-only)** — the roadmap's headline v1.4 milestone, and the first mobile Circles view. Menu > EXPLORE > Circles.

- Paste or scan a circle id or `oct://` URI and inspect the circle's public identity, program info and object references — the same unauthenticated reads the official web client uses (`circle_info`, `octra_circleProgramInfo`, `octra_circleObjectList`).
- Identity card with the webcli field set (circle id, owner, runtime, privacy class, browser/resource modes, version, code/stable/assets roots; ids and hashes tap-to-copy), program card, objects card, and per-network recently-viewed circles (last 8, removable).
- Object browsing requires an authenticated member read on the node today; the page says so plainly instead of failing. Signed object reads are a later update.
- `flutter analyze` clean. Verified live on devnet: the methods answer, a bogus id returns a clean "circle not found", and the auth-required path for object lists was seen firsthand.

## Worth checking on device

No public devnet circle id was available when building, so the found-circle screen renders from webcli's documented field schema — the not-found and auth-required paths are the ones live-verified. A real circle id (or a test circle from a devnet wallet) is the one to try first on devnet.
