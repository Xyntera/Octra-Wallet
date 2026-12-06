# App + OctraStudio audit — what we have, what's missing

Written 2026-12-06 (v1.4.2 branch state). Researched against the app
source, the official webcli (a9a6ce6) feature surface, and the
2026-12-05 essentials roadmap. "OctraStudio" is the name for the
desktop developer studio (today: Circle Studio + Circle Browser
inside the wallet; dev features are desktop-only as of v1.4.2).

## A. Octra Wallet — in the app today

**Core wallet**
- Multi-wallet vault (AES-256-GCM + PBKDF2), create / import /
  export, rename, switch; HD derived accounts from one seed
- Public send, bulk send (≤5), token discovery + custom token
  import + token send
- QR scan + QR receive, address book (Contacts) with Send
  quick-picks
- History with RPC retry for reads; scanner-endpoint routing for
  devnet history/token reads; node-direct RPC (any node address
  or gateway URL); plain-language node errors
- Portfolio: OCT/USD price, 24h change, 7-day chart, per-wallet
  breakdown, hide-balances toggle

**Privacy (PVAC)**
- Dual-profile native core: legacy keys on mainnet, extended on
  devnet (v3 node), selected by network
- Encrypted balance: encrypt / decrypt with live dynamic fees
- Register PVAC key — legacy RPC on mainnet, canonical
  key_switch transaction on devnet (with owner proof)
- Stealth send / scan / claim, with pending-claim persistence
  across network and wallet switches
- Implausible-decode guard on encrypted balances

**Exchange**
- Swap (devnet OCT⇄tUSD, same AMM as the official client)
- Bridge OCT→wOCT (Ethereum) with lock history + signer tracking

**Circles (user side, all platforms)**
- Viewer: paste/scan a circle id or oct:// URI, public identity,
  program info, object refs, recents (8 per network)
- Resource opening: public assets + sealed-read assets
  (passphrase, decrypted on-device; crypto verified byte-for-byte
  against webcli)
- Signed authenticated reads (circle info / object list fallback)
- Circle Browser: full circle web apps in a webview over a local
  loopback server (sealed decryption, chunk reassembly, bridge
  prelude), program calls behind a native confirmation

**Security**
- Brand lock screen, PIN verifier v2 (PBKDF2 150k, constant-time),
  brute-force lockout, opt-in fingerprint/face unlock,
  configurable auto-lock, forgot-PIN seed recovery, FLAG_SECURE,
  clipboard auto-clear, backup reminder until seed confirmed

**Platforms** — Android, Windows, macOS, Linux; brand icons on
all (desktop sets fixed in v1.4.2); signed release pipeline with
8 assets per release

## B. Octra Wallet — missing

**Parity gaps vs the official webcli**
1. **Cipher-proof PVAC migration** — accounts holding a historical
   key + encrypted balance on devnet need migration proofs
   (pvac_prove_amount HISTORY/RANGE set) to switch keys. The app
   detects the route and stops with a plain message; it cannot
   migrate such an account yet. (Fresh accounts work — direct
   key_switch shipped in v1.4.2.)
2. **Circle bridge coverage: 9 of ~70 methods.** Circle apps that
   call object writes, sealed slot/state reads+writes, member
   operations, FHE methods, or relay/outbox will fail in our
   browser. Implemented: circle.context, circle.asset,
   program.info, program.view, program.call, wallet.info,
   wallet.balance, object.list.read, object.refs.read.
3. **Programs from the wallet UI** — no standalone program
   explorer (view any program by address, read its storage, call
   it) outside circle pages.
4. **API access / local API keys** — webcli exposes a local API
   with access control (api_access); the wallet has no equivalent
   developer API surface on desktop.
5. **Cipher explorer** — webcli's cipher page (inspect encrypted
   payloads) has no counterpart.

**Wallet-standard gaps**
6. **PIN passphrase upgrade** — upstream rule is 8–64 chars
   (under 15 needs letter+digit+special); the app still uses a
   short PIN. Queued since v1.4.1 planning.
7. **Notifications** — no incoming-transaction or claimable-
   stealth alerts; needs a polling/background design. Queued last
   by decision.
8. **Watch-only wallets** — in the original mobile spec, never
   built.
9. **Encrypted backup file** — export/import of an encrypted
   vault file; today backup is seed-phrase only.
10. **Per-token prices/charts** — only OCT has price data; custom
    tokens show balances without values.
11. **Devnet faucet links** — no in-app path to get devnet funds
    (matters for testing everything devnet, incl. key_switch
    fees and Studio publishes).
12. **iOS release** — no iOS build in the release pipeline
    (no TestFlight/App Store path); iOS exists only as a build
    target in CI checks.
13. **dApp browser / WalletConnect** — exists only in the
    unmerged PR #5 beta (marked do-not-merge); no supported
    dApp connection flow.

**Unfinished / unverified**
14. **Sealed circle, live** — sealed read crypto is proven
    against webcli's own code, but no real sealed_read circle has
    been opened end-to-end (none available yet).
15. **Circle Studio deploy, live** — the full create+publish flow
    is built and unit-verified; the first real deploy (0.2 OCT
    devnet) has not been run.
16. **Circle discovery** — no list/browse RPC exists upstream, so
    circles can only be opened by id/URI. Protocol limit, not an
    app gap; noted so it isn't re-litigated.
17. **On-device verification** — v1.3.4 UI refresh and the circle
    browser webview layer are verified by analysis/builds, not
    device screenshots.

## C. OctraStudio — in it today (desktop)

- **Circle Studio**: create a circle (public or sealed profile),
  multi-file text editor with an /index.html starter that calls
  the bridge, fee estimation, publish = deploy tx (0.2 OCT) +
  per-file asset puts with 2 MiB chunking + manifest, sealed
  uploads (OCRS1 encryption on-device), progress log, open the
  result in the Circle Browser
- **Circle Browser** (shared with mobile): local loopback server,
  sealed decryption, chunk reassembly, bridge subset, program
  calls with native confirmation
- Circle id derivation verified against an independent
  implementation; asset fee table matches webcli

## D. OctraStudio — missing (the build list)

1. **Programs IDE — the biggest gap.** webcli ships a full IDE:
   write, compile to WASM, deploy, verify, with templates
   (amm, empty, escrow, multisig, token, vault). OctraStudio has
   no program authoring at all — circles can carry a program only
   if it was built elsewhere.
2. **Circle manager** — Studio is create-only. Missing: open an
   existing circle you own, list/replace/delete its assets, see
   what's published, re-publish only changed files (diff vs the
   on-chain state), update settings.
3. **Binary uploads** — the editor is text-only; no file picker
   for images, WASM, or any binary asset (the publish pipeline
   already handles bytes + chunking; the UI doesn't).
4. **Project workspace** — no on-disk project: file tree, save/
   open a project folder, import/export. Files exist only as
   in-memory text fields and are lost when the page closes.
5. **Program console** — a Postman-style caller: pick any
   program/circle, method, JSON params, view/call, see the raw
   result. Today calls are possible only from inside a circle
   page.
6. **Node panel** — run/connect a lite node from the Studio:
   start/stop, sync status (epoch, lag), RPC readiness, one-click
   "use my node" as the wallet endpoint. (Researched 2026-12-06
   as the "Octra Dev Wallet" bundle; feasible, Linux-first.)
7. **Tx inspector** — decode any transaction: op type, payloads,
   receipts, node errors in plain language, staging state.
8. **Dev account tools** — devnet faucet links, migration-status
   checker (the registration flow already queries it), message
   sign/verify, address/key utilities.
9. **Templates gallery** — starter circles (landing page, file
   archive like the live example, sealed vault) plus webcli's
   six program templates, one-click into a project.
10. **Publish safety** — pre-publish dry run: total fees itemized
    per file, size/limit checks against the circle descriptor
    caps, wrong-network guardrails beyond the current confirm
    dialog.

## E. Open decisions

- **Shape**: OctraStudio as the desktop section of the wallet
  (current) vs a standalone app (the node-bundled "Octra Dev
  Wallet" research points standalone for the node use case).
- **Name**: "OctraStudio" uses the Octra name like "Octra
  Wallet" does; a one-line blessing from the Octra founder is
  the same gate noted for the dev-wallet bundle.

## F. Better than webcli — and the beta outcome (2026-12-06)

Where this build deliberately goes past the official client:

1. **One vault, every surface** — webcli is a desktop browser
   app. Here the same wallet runs on Android and desktop, and
   OctraStudio is a native app next to it, not a web page.
2. **Circles on mobile** — the circle browser works on the
   phone, with sealed decryption and program-call confirmations
   native to the wallet.
3. **Networks that heal themselves** — scanner routing,
   node-direct endpoints, endpoint health checks, and
   plain-language errors. webcli shows the node's raw text;
   this app translates it.
4. **Dual-profile PVAC, automatic** — mainnet legacy keys and
   devnet extended keys coexist; the profile follows the
   network. webcli makes the user manage the key switch by
   hand; registration here submits the canonical key_switch
   transaction itself.
5. **Passcode-grade vault lock** with biometrics, lockout and
   auto-lock — matched to upstream's own rules.
6. **Dry-run publishing** — circle publishes and asset
   replaces itemize sizes, chunking and fees before anything
   is signed. webcli's flows confirm after the fact.
7. **Watch-only wallets, encrypted backup files, activity
   alerts** — none exist in webcli.
8. **Reproducible public builds** — every asset comes from
   the public CI pipeline with checksums.

Shipped in v1.5.0-beta.1 (see the release notes): audit items
B6 (passcode), B8 (watch-only), B9 (backup file), B3 (program
explorer/console), D1 (Programs IDE — compile/deploy via the
node's compiler; verify endpoint not yet wired), D2 (circle
manager), D3 (binary uploads), D4 (projects, IDE), D5
(console), D6 (node panel — connect/health; bundling a node
remains the separate dev-wallet project), D7 (tx inspector),
D8 (migration checker; faucet links dropped — no public
faucet exists), D9 (templates gallery, IDE), D10 (dry-run).

Still open after the beta: B1 (cipher-proof migration), B2
(deep bridge surface beyond the 12 shipped methods), B4
(local API keys), B5 (cipher explorer), B7 (system push
notifications — in-app alerts shipped), B10 (per-token
prices — no source exists), B12 (iOS release). The shape
decision in §E is resolved: OctraStudio is a standalone app.
The name-blessing note in §E still stands.
