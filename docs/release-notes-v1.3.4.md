# Release notes — Octra Wallet v1.3.4

Released 2026-12-06. GitHub release: https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.3.4 — all 8 assets (signed Android APK, Linux deb/tar.gz, macOS dmg/zip, Windows Setup.exe/zip, SHA256SUMS).

## Commits (as Xyntera)

- Build — 2026 UI refresh: `6eaf2af2` (branch `v1.3.4-ui-refresh`, version 1.3.4+10)
- Merge to main: `b401782a`
- Branch CI #124 green, main #125 green, Release run #10 green.

## What changed

Visual-only refresh — no behaviour changes. Same branding throughout (black, brand blue, PVAC green, Outfit).

- **Shared design-token layer** (`lib/ui/brand.dart`) — every colour, radius, gradient and text style now comes from one place; zero hard-coded card colours remain outside it.
- **Floating glass tab bar** — translucent blurred pill floating over the content, animated accent indicator, haptic ticks. The shell moved from `CupertinoTabScaffold` to an `IndexedStack`; all four tabs got raised scroll clearances so nothing hides behind the bar.
- **Cards & sheets** — balance and Portfolio hero cards at 28px radius with glass icon chips, eyebrow titles and deeper glows; sheets at 32px radius with slimmer handles; menu rows are grouped tiles with accent icon chips; quick actions are glass squircles; status chips are tint pills; history rows are individual glass cards instead of divider lines.
- **Everywhere else** — swap panels and inputs, network badge, contacts, lock screen, PIN pads, wallet setup and the success animation all sit on the same tokens. The legal pages were white-background Helvetica in an all-dark app — now dark and on-brand.
- `flutter analyze` clean.

## Worth checking on device

This refresh is verified by clean analysis + green builds on every platform, not by screenshots — worth a quick look on a phone, especially the floating tab bar over the History list.
