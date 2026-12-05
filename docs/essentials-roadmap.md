# Essentials Roadmap — what a mobile Octra wallet needs

Written 2026-12-05 for v1.3.0 planning. Two lenses: (1) essential for users
on mobile, (2) what gets Octra Wallet noticed inside the Octra ecosystem.
Status key: ✅ shipped · 🆕 in v1.3.0 · ⏭️ next · 🖥️ stays desktop for now

## 1. Trust & core correctness (the non-negotiables)

| Item | Status | Why it matters |
|---|---|---|
| PVAC core synced with official webcli, incl. security fixes | 🆕 | Stale crypto is the #1 risk; upstream fixed Ristretto/PVAC issues Jul–Aug 2026 |
| Correct network endpoints (HTTPS, retired IPs migrated) | 🆕 | Devnet default pointed at a dead plain-HTTP IP |
| RPC retry for reads, never for submissions | 🆕 | Busy-RPC failures were a top upstream fix in Nov 2026 |
| Pending stealth-claim persistence across network/wallet switches | 🆕 | Losing a scanned claim can mean losing funds |
| PIN rules aligned with upstream (8–64; <15 needs letter+digit+special) | ⏭️ | Current app PIN is a 4-digit-style flow; upstream moved to passphrase-grade PINs |
| Encrypted vault + biometric unlock | ✅ | Already shipped |
| Backup reminder until seed is confirmed saved | ⏭️ | Standard mobile-wallet safety net, cheap to add |

## 2. Essential mobile-wallet features

| Item | Status | Notes |
|---|---|---|
| Public + private (encrypted) balances, encrypt/decrypt | ✅ | Core Octra differentiator |
| Public send, bulk send (≤5), token send | ✅ | |
| Stealth send / scan / claim | ✅ | Now with claim persistence 🆕 |
| QR scan + QR receive | ✅ | |
| Multi-wallet + rename/colour | ✅ | |
| **HD derived accounts from one seed** | 🆕 | Upstream `/api/wallet/derive` parity |
| **Address book with quick-pick in Send** | 🆕 | Was on the open list in feature-wireup-status.md |
| **Swap (devnet OCT⇄tUSD)** | 🆕 | Same AMM as official client |
| **Bridge OCT→wOCT (Ethereum) with history + claim tracking** | 🆕 | Octra-side lock; claim in EVM wallet |
| Hide-balances toggle | ⏭️ | Privacy on shared screens; small |
| Auto-lock timeout + clipboard auto-clear after copy | ⏭️ | Mobile hygiene basics |
| Push/local notifications for incoming tx + claimable stealth | ⏭️ | Needs a polling/background design; high retention value |
| Watch-only wallets | ⏭️ | In the original mobile spec, not yet built |
| Fiat on-ramp link-out | ⏭️ | Only via partners; do not build custody |

## 3. What gets attention in the Octra space

1. **Be first/only on mobile for each upstream feature.** Circles and
   programs are the ecosystem's current frontier — a mobile *viewer* for
   Circles (`oct://` resources, read-only first) would be a headline
   feature no other mobile wallet has. 🖥️→⏭️ scoped as its own milestone.
2. **Ship in step with webcli releases.** A public "synced with webcli
   vX" note in every release (started in v1.3.0 notes) signals the wallet
   is maintained against the official client, not a fork drifting away.
3. **Privacy features front and centre.** Encrypted balances + stealth
   transfers on a phone, with on-device PVAC proofs, is Octra's story —
   demo clips of a private send landing are the most shareable asset.
4. **Devnet tooling for builders:** program view/call (read-first),
   transaction receipts with success/error, and testnet faucet links make
   developers keep the app installed. ⏭️
5. **Reproducible, public CI builds** ✅ — already a trust signal; keep
   every release APK produced by the public workflow with the workflow
   link in the release notes.
6. **OctraScan deep links everywhere** ✅/⏭️ — every tx, bridge entry and
   token should open its explorer page.

## 4. Deliberately NOT adding

- Circles creation/deployment, the full Programs IDE (compile/deploy/
  verify) and the ciphertext map — large desktop surfaces; mobile gets
  the read/view slice first if demand shows.
- An in-app EVM wallet for bridge claims — bridging hands off to the
  user's existing Ethereum wallet instead of custodying ETH keys.
- A local HTTP API server inside the APK (webcli's /api/*) — the app's
  no-server architecture is a security feature, not a gap.
- DApp browser / provider injection — stays on hold until there's a
  defined Octra dApp standard to inject; listed as open in the spec.
