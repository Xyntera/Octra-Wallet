# Octra Wallet v1.3.0 — Release Notes

Sync release: the Android wallet is brought up to date with the official
Octra client (octra-labs/webcli @ a9a6ce6, 2026-11-19).

## Security — PVAC core updated

- Vendored PVAC replaced with the current upstream implementation,
  including the July/August 2026 security fixes (noncanonical Ristretto
  rejection, PVAC security updates, circle policy hardening) and the
  November 2026 private-proof speedups. ~25 new upstream files added
  (recrypt suite, lpn_v2, prover suite, and more).
- Stealth helpers updated to the upstream version.
- Verified: host native build + smoke test (register, encrypt, decrypt
  round-trip, view keypair, stealth scan) all pass on the new core.

## New features

- **Exchange tab** — new bottom-tab home for Swap, Bridge and Contacts.
- **Swap (devnet)** — OCT <-> tUSD against the same AMM pool the official
  client ships, with live reserves, a constant-product quote estimate and
  the upstream grant-then-swap flow. Hard-gated to devnet so mainnet funds
  can never be used by mistake.
- **Bridge (mainnet)** — lock OCT into the official bridge vault for wOCT
  on Ethereum, with persistent bridge history, signer/header status
  tracking, and a "claimable" state once the bridge header lands. The
  Ethereum claim itself runs in the user's EVM wallet, as upstream.
- **HD derived accounts** — add further accounts derived from the same seed
  phrase from the Wallets sheet ("Add Derived Account (HD)"), matching
  upstream's wallet derivation. Each account is stored with its derivation
  index.
- **Address book** — save named addresses in the Exchange tab; they appear
  as one-tap quick picks in Public Send.

## Reliability

- **RPC retry** — read calls now retry transient failures (transport, 429,
  5xx) with backoff, mirroring upstream's Nov 2026 retry behaviour.
  Submissions are never auto-retried, so a transaction can't be duplicated.
- **Pending-claim protection** — scanned stealth claims are persisted per
  wallet and per network; switching networks or wallets no longer loses an
  unclaimed output (upstream Nov 2026 behaviour).
- **Devnet endpoint fixed** — the retired plain-HTTP IP default
  (165.227.225.79:8080) is replaced by https://devnet.octrascan.io/rpc,
  and stored copies of the old endpoint are migrated on load, exactly as
  upstream webcli does.

## Not in this release (by design)

Circles, the Programs IDE and the ciphertext map remain desktop-client
surfaces for now; see docs/essentials-roadmap.md for the prioritised list.
