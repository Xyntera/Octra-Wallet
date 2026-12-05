# Lock screen & startup — audit, fixes, roadmap

Audit of the full start-of-app path (`main.dart` → `wallet_setup.dart` →
`pin_screen.dart` → vault in `wallet.dart`) on 2026-12-05. Shipped in
v1.3.1 unless marked otherwise.

## Brand / UI (lock screen)

The lock screen uses the app's identity: deep-blue `#03057C → black`
gradient, `#0A84FF` accent, `#1C1C1E / #121216` cards, Outfit type.

- [x] Brand wordmark ("OCTRA WALLET") + hex logo mark in a glowing ring
  (replaced the generic shield icon)
- [x] Soft brand-blue radial ambience at the top, matching Home
- [x] Wallet identity chip: last-used wallet's short address shown before
  unlock (addresses are public data)
- [x] Staggered fade + rise entrance for both cards, matching Home/Exchange
- [x] PIN dots pop (scale + glow) as they fill; error shake retained
- [x] Keypad keys have real press feedback (scale-down + brighten + haptic)
- [x] Pulsing fingerprint key in the keypad's empty corner (iOS layout)
- [x] Animated status line: hint → error → lockout countdown
- [x] "Secured by PVAC • Octra Network" footer

## Security mechanism

- [x] **Fingerprint / face unlock (opt-in)** — offered once after a
  successful PIN unlock; toggle in Security settings. Stores a copy of the
  vault key in secure storage, released only after a successful biometric
  prompt (same protection class as device vault mode). PIN remains the
  root of trust; changing the PIN refreshes the copy; a stale copy is
  dropped automatically.
- [x] **Auto-lock** — vault locks when the app returns from the background
  after a configurable delay (Security settings: Instant / 1 min /
  5 min / Never; default 1 min) and the lock screen covers the current
  screen. Previously the lifecycle handler was an empty comment and the
  vault never re-locked.
- [x] **PIN verifier v2** — PBKDF2-HMAC-SHA256 at 150k iterations (same
  KDF as the vault) with constant-time comparison. The v1 verifier was a
  single fast SHA-256 — brute-forceable offline. Legacy verifiers upgrade
  silently on the next successful unlock.
- [x] **Brute-force lockout** — attempts counted in secure storage (an app
  restart does not reset them): 5 free attempts, then escalating cooldowns
  30s → 60s → 120s → 300s → 900s, with a live countdown on the lock screen
  and "attempts left" warnings from the third miss.
- [x] **Screenshot / recording protection** — `FLAG_SECURE` on Android:
  app content is blocked from screenshots, screen recordings and the
  recent-apps preview.
- [x] **Clipboard hygiene** — seed phrase / private key copies on the
  backup screen auto-clear after 45s, with copy confirmation feedback.

## Bugs found & fixed

- [x] Startup could fall through to wallet setup while a stored vault was
  still locked (PIN route returning without success). StartupCheck now
  loops on the lock screen and never proceeds wallet-less.
- [x] Dead-spinner splash if a security step bailed out — replaced with a
  locked state + "Unlock" retry button.
- [x] No recovery path for a forgotten PIN — the lock screen now offers
  "Forgot PIN? Restore with seed phrase": explicit destructive confirm,
  full local wipe (`wipeAllData`), restart at wallet setup. Shown only in
  true lock contexts, never on in-app action confirmations.
- [x] `MainActivity` was `FlutterActivity`; biometrics require
  `FlutterFragmentActivity`.

## Deliberately not done / future

- [ ] Longer PIN or passphrase (upstream webcli uses 8–64 chars). Needs a
  careful migration: existing users' 4-digit PINs must keep working and
  re-key on change. Candidate for v1.4.0 with an upgrade prompt.
- [ ] Root / jailbreak detection and Play Integrity attestation.
- [ ] Decoy / duress PIN (plausible-deniability wallet).
- [ ] Scoped screenshot protection (allow screenshots outside secret
  screens) if the app-wide block proves annoying in support.
- [ ] Biometric re-enrollment invalidation (detect newly added
  fingerprints and require PIN once) — needs Keystore key invalidation
  wiring beyond `local_auth`.
