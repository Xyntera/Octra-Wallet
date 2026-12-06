# Octra Wallet v1.5.0-beta.1 + OctraStudio v1.0.0-beta

**Beta release.** Everything in this release is published as a
pre-release: the stable line remains v1.4.1. Beta builds are for
testing — devnet recommended, small amounts only on mainnet.

## Octra Wallet — what's new since v1.4.1

**Circles, finished**
- Circle Browser: full circle web apps run in an in-app browser
  (local loopback server, sealed decryption, chunk reassembly,
  bridge) on mobile and desktop; program calls ask for native
  confirmation first
- Sealed read: open sealed circle resources with the passphrase —
  decryption happens on-device (verified byte-for-byte against
  the official client's crypto)
- Signed authenticated reads for circles that require them

**Networks that heal themselves**
- Devnet history/token reads route through the scanner
  endpoint (the same policy the official client uses) when the
  gateway struggles
- Any node can be the endpoint: paste a node address
  (http://host:8080) or a gateway URL in Settings → Network
- Plain-language node errors — no more raw banners or 502 text
- Node panel with health checks for known endpoints

**Security upgrades**
- Passcode replaces the 4-digit PIN for new setups, aligned
  with the official client (8–64 characters; under 15 needs a
  letter, a digit and a symbol). Existing PINs keep working
- Devnet PVAC registration now uses the canonical key_switch
  transaction the v3 node requires (with owner proof)

**Everyday**
- Watch-only wallets: track any address with no keys on device
- Encrypted backup file: export/restore all wallets with a
  passphrase (the vault's own KDF + AES-256-GCM)
- Activity alerts: new incoming payments raise a Home banner
  and a History badge
- Brand desktop icons (the Windows/macOS builds no longer show
  the stock Flutter icon), installer icon included

**Developer Tools (desktop)**
- Program console (view/call any circle or standalone program)
- Transaction inspector, PVAC migration checker, node panel

## OctraStudio v1.0.0-beta — new app

The desktop developer studio for Octra, released as its own
app with its own installers (below). It shares the Octra Wallet
vault on the same machine — same wallets, passcode, networks.

- **Programs IDE** — multi-file AML projects, the official
  templates (empty, token, vault, escrow, multisig, amm),
  compilation through the node's own compiler, one-click deploy
- **Circle Studio** — create public or sealed circles and
  publish their files, with an itemized dry-run before signing
- **Circle Manager** — open existing circles, inspect and
  replace assets (text or binary) with fee dry-runs
- **Dev Tools** — program console, transaction inspector,
  migration checker, node panel
- **Wallet** — the full Octra Wallet, built in

## Downloads

- **Octra Wallet (beta)**: `Octra-Wallet-v1.5.0-beta.1-*`
  (Android APK, Windows setup/zip, macOS dmg/zip, Linux deb/tar.gz)
- **OctraStudio (beta)**: `OctraStudio-v1.5.0-beta.1-*`
  (Windows setup/zip, macOS dmg/zip, Linux deb/tar.gz)
- Verify with `SHA256SUMS.txt`.

## Known limits in this beta

- Accounts holding a historical PVAC key plus an encrypted
  balance on devnet still can't run the full cipher-proof
  migration in-app (fresh accounts register fine)
- Circle apps that use the deepest bridge surface (object
  state machines, member operations) may still ask for methods
  this build doesn't support — 12 bridge methods are in
- Sealed uploads are capped at 2 MiB per file
- OctraStudio is desktop-only (Windows/macOS/Linux)
