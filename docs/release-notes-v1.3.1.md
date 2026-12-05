# Octra Wallet v1.3.1 — Release Notes

Lock screen & startup release: the start of the app rebuilt to the same
bar as the rest of the product — brand-matched UI, a stronger security
mechanism, and the bugs in the unlock path fixed. Full audit:
[docs/lock-screen.md](lock-screen.md). Codebase map:
[docs/code-structure.md](code-structure.md).

## Lock screen, in brand

- OCTRA WALLET wordmark + hex logo in a glowing ring, brand-blue ambience
  glow, dark cards and the `#03057C → black` gradient — the same identity
  as Home and Exchange.
- The last-used wallet's short address is shown before unlock.
- PIN dots pop with scale + glow as they fill; keypad keys have real press
  feedback (scale, brighten, haptic); staggered fade + rise entrance.
- "Secured by PVAC • Octra Network" footer.

## Security upgrades

- **Fingerprint / face unlock (opt-in)** — offered once after a successful
  PIN unlock, toggleable in Security settings. Pulsing fingerprint key on
  the lock screen with automatic prompt. The PIN remains the root of
  trust; changing it refreshes the biometric key copy automatically.
- **Auto-lock** — the vault now actually locks when the app leaves the
  foreground (previously the lifecycle handler was an empty stub).
  Configurable: Instant / 1 min / 5 min / Never (default 1 min).
- **PIN verifier v2** — PBKDF2-HMAC-SHA256 at 150k iterations with
  constant-time comparison, replacing a single fast SHA-256. Existing
  verifiers upgrade silently on the next successful unlock.
- **Brute-force lockout** — 5 free attempts, then escalating cooldowns
  (30s → 60s → 120s → 300s → 900s) counted in secure storage, with a live
  countdown on the lock screen.
- **Screenshot / screen-recording protection** (FLAG_SECURE) — wallet
  content no longer appears in screenshots, recordings, or the
  recent-apps preview.
- **Clipboard hygiene** — copied seed phrases and private keys clear
  themselves after 45 seconds.

## Fixes

- Startup can no longer fall through to wallet setup while a stored vault
  is still locked; the splash shows a locked state with an Unlock retry
  instead of a dead spinner.
- **Forgotten-PIN recovery**: "Forgot PIN? Restore with seed phrase" on
  the lock screen — explicit destructive confirmation, full local wipe,
  restart at wallet setup. Only shown on true lock screens.
- `MainActivity` migrated to `FlutterFragmentActivity` (required for
  biometric prompts).

## CI / platform fixes

- Windows release builds pinned to `windows-2022` runners: current
  `windows-latest` images ship Visual Studio 2026, which Flutter 3.35
  cannot target (it fell back to requesting VS 2019 and failed).
- macOS jobs moved from `macos-14` to `macos-15` (the old label was being
  cancelled instantly), unblocking the iOS and macOS builds — and with
  them the all-platform release publish.
