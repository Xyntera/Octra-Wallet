# Upstream Sync Plan — v1.3.0

Prepared 2026-12-05. Compares this repo (Octra-Wallet, Flutter Android,
v1.2.0+5, last commit 2026-06-18, `9fa8a5c`) against the official client
[octra-labs/webcli](https://github.com/octra-labs/webcli) at `a9a6ce6`
(2026-11-19, "Speed up private proofs, fix claims and retry busy RPC").

## Why this sync matters

Upstream shipped ~5 months of changes after this repo's last commit,
including **security fixes to the PVAC crypto core**. The vendored PVAC in
`native/vendor/webcli/pvac` differs from upstream in essentially every file.

## Slice 1 — PVAC core + stealth (security, do first)

- Replace `native/vendor/webcli/pvac` with upstream `pvac/` at `a9a6ce6`.
  ~25 upstream files are missing here, including:
  `core/lanes.hpp`, `crypto/lpn_v2.hpp`, `crypto/toeplitz_full.hpp`,
  `crypto/legacy_profile.hpp`, `crypto/circuit_prf_profile.hpp`,
  the `bulletproofs/prover_*` suite, `r1cs_limits.hpp`, `ready_points.hpp`,
  and the full `ops/recrypt_*` suite, `layer_coeffs.hpp`,
  `sha256_trace.hpp`, `tape_verify.hpp`.
- Upstream changes included in this range:
  - 2026-07-24 `6c090cc` reject noncanonical ristretto encodings
  - 2026-07-24/28 PVAC security updates
  - 2026-08-07 circle policy rules + PVAC improvements
  - 2026-11-19 faster private proofs
- Replace `native/vendor/webcli/lib/stealth.hpp` with upstream version
  (upstream split out `stealth_claim.hpp` / `stealth_scan.hpp` — evaluate
  wiring those into `octra_core.cpp`).
- Verify: `native/cpp/build_host.sh` + `native/cpp/smoke_test.py`
  (register / encrypt / decrypt round-trip / view keypair / stealth scan),
  then CI Android native build.

## Slice 2 — Network defaults + claim safety (correctness)

- **Devnet RPC default is retired.** This repo still defaults devnet to
  `http://165.227.225.79:8080` (`lib/wallet.dart`). Upstream explicitly
  migrates that exact value to `https://devnet.octrascan.io/rpc`
  (`wallet.hpp`) and requires HTTPS for remote RPC. Fix the default and
  add the same legacy-value migration for stored settings.
- Mainnet RPC: upstream uses `https://octra.network/rpc`.
- Port upstream Nov 2026 behaviour:
  - network switching that **protects pending stealth claims**
    (`7bd7c89`, merged #27, fixes `cfe9d91`)
  - claim recovery + search for lost transactions
    (upstream `lib/tx_journal.hpp`, `lib/pvac_tx_state.hpp`)
  - retry busy / temporarily failing RPC (`lib/rpc_retry.hpp`, `a9a6ce6`,
    `7679127`)
- PIN rules (upstream Oct 2026): 8–64 chars; under 15 chars must include a
  letter, a digit and a special character. Audit `lib/ui/pin_screen.dart`
  and wallet setup against this.

## Slice 3 — Missing upstream features (product)

Present in official webcli, absent in this app:

| Upstream feature | Upstream surface | Android scope |
|---|---|---|
| Circles (HFHE apps, `oct://` resources) | `static/circles.*`, ~30 `octra_circle_*` RPCs, `lib/circle_*` | Large — own milestone |
| Programs IDE: compile / deploy / verify, templates (AMM, escrow, multisig, token, vault) | `lib/program_*`, `static/templates/`, `/api/contract/*`, `/api/program/*` | Large — start with program view/call + token program |
| Bridge | `static/bridge.*`, `/api/bridge/signer` | Medium |
| Swap (devnet demo) | `static/swap.*` | Small/medium, devnet only upstream |
| Ciphertext map | `static/cipher.*`, `/api/pvac/cipher` | Small |
| PVAC upgrade | `/api/pvac/upgrade`, `lib/pvac_upgrade_policy.hpp`, `lib/pvac_migration.hpp` | Tie to Slice 1 |
| HD derived accounts | `/api/wallet/derive`, `/api/wallet/accounts` | Medium |
| Tx retry / discard for staged txs | `/api/tx/retry`, `/api/tx/discard` | Small |

Not applicable to Android (webcli is a local server; this app has no server
process by design): the local `/api/*` HTTP API, API keys, browser login.

Already present here (verified): mainnet/devnet profile switching UI,
public/private balances, encrypt/decrypt, stealth send/scan/claim, public +
bulk send (≤5), token discovery/import/transfer, portfolio, multi-wallet.

## Build & release path

- No local Flutter SDK: Android APK is built by GitHub Actions
  (`.github/workflows/release.yml`, `flutter-native-mobile.yml`).
- Bump `pubspec.yaml` to `1.3.0` and `.github/release-version` to `v1.3.0`
  with Slice 1+2, push, verify the CI APK, then publish the release.

## Verification log

- 2026-12-05: Slice 1 applied in the working copy — vendored PVAC and
  `stealth.hpp` replaced with upstream `a9a6ce6`. Host build
  (`native/cpp/build_host.sh`) succeeded and `smoke_test.py` passed all
  checks: register, encrypt, decrypt round-trip, view keypair, stealth scan.
- 2026-12-05: Slice 2 (partial) applied — devnet default changed to
  `https://devnet.octrascan.io` (RPC path `/rpc` appended by `RpcClient`,
  matching upstream), stored legacy devnet IP now migrated on load, and the
  settings placeholder corrected. Remaining Slice 2 items (pending-claim
  protection, claim recovery, RPC retry) are not yet ported.
