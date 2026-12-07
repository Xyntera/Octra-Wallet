<div align="center">
  <img src="https://capsule-render.vercel.app/api?type=rect&color=001f5b&height=250&section=header&text=Octra%20Wallet&fontSize=70&fontColor=ffffff&animation=fadeIn&desc=Secure.%20Fast.%20Private.&descSize=20&descAlignY=70&descAlign=50" width="100%" />

  <br/>


  <img src="https://github.com/user-attachments/assets/e158dd0f-1bc4-41f1-a0ce-110f58dcbe56" width="120" alt="Octra Logo" />

  <br/><br/>

  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white" />
  <img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white" />
  <img src="https://img.shields.io/badge/Security-Encrypted-green?style=for-the-badge" />
  <img src="https://img.shields.io/badge/Version-1.4.1-blue?style=for-the-badge" />

</div>

---

**Octra Wallet** is a Flutter wallet for the **Octra Network** — Android,
Windows, macOS and Linux — with a native wallet-core bridge for privacy
operations. PVAC crypto runs locally on device through native libraries
packaged in the app, not through a server. Its desktop companion,
[**OctraStudio**](#-octra-studio-beta), is a full developer studio for
building Octra programs and circles.

## 🚀 Features

### 🔐 Security First
* **Non-Custodial**: You own your keys.
* **PIN Protection**: Local wallet access is protected with a custom PIN.
* **Encrypted Vault**: Wallets live in an AES-256-GCM vault whose key is derived from the PIN with PBKDF2-HMAC-SHA256 (150k iterations). The PIN verifier uses the same KDF (v2) — legacy verifiers upgrade silently on unlock.
* **Biometric Auth (v1.3.1)**: Optional fingerprint / face unlock, offered after PIN unlock and toggleable in Security settings; the PIN always remains the fallback and root of trust.
* **Auto-Lock (v1.3.1)**: The vault locks after the app spends time in the background (Instant / 1 min / 5 min / Never).
* **Brute-Force Lockout (v1.3.1)**: 5 free PIN attempts, then escalating cooldowns up to 15 minutes, counted in secure storage.
* **Screenshot Protection (v1.3.1)**: App content is blocked from screenshots, screen recordings and the recent-apps preview (FLAG_SECURE).
* **Seed Recovery (v1.3.1)**: "Forgot PIN? Restore with seed phrase" on the lock screen wipes the device copy and restarts at setup.
* **Clipboard Hygiene (v1.3.1)**: Copied seed phrases and private keys auto-clear after 45 seconds.
* **Encrypted Storage**: Sensitive data is stored securely using device storage.

### 💸 Wallet Operations
* **Public Balance**: View the current public balance for the active wallet.
* **Private Balance**: Decrypt encrypted balance locally through native PVAC.
* **Transaction History**: Detailed OctraScan-backed history scoped to the active wallet.
* **Public Send**: Sign and submit normal OCT transfers from Flutter.
* **Bulk Public Send**: Submit up to 5 public transfers with sequential nonces.
* **Privacy Operations**: Register PVAC key, encrypt, decrypt, stealth send, scan, and claim with native PVAC.
* **Dual-Profile PVAC Core (v1.3.3)**: Mainnet and devnet run different node generations and expect different PVAC key formats — the wallet carries both key stacks in one native library and routes every privacy operation by network (legacy on mainnet, extended on devnet), so keys always match the network you are on.
* **Tokens**: Discover token contracts, import a token by address, delete imported tokens, and send token transfers.
* **Dynamic Fees**: Uses fee recommendations per operation type before submitting transactions.
* **Swap (v1.3.0)**: OCT ⇄ tUSD on the official devnet AMM pool, with live reserves and quote estimates (Exchange tab, devnet only).
* **Bridge (v1.3.0)**: Lock OCT for wOCT on Ethereum mainnet, with persistent history and bridge-header claim tracking.
* **HD Derived Accounts (v1.3.0)**: Derive additional accounts from the same seed phrase.
* **Address Book (v1.3.0)**: Saved contacts with one-tap quick picks in Public Send.
* **Upstream-Synced PVAC (v1.3.0)**: Native core synced with official octra-labs/webcli (Nov 2026), including its PVAC security fixes; scanned stealth claims persist across network and wallet switches, and read RPCs retry transient failures.
* **Refresh Support**: Pull to refresh for latest network state.

### ⭕ Circles (v1.4.0)
* **Circles Viewer**: Open any circle by id or `oct://` link — public identity, program info and object references, read-only.
* **Recents**: The last circles you opened, kept per network.

### 📊 Portfolio (v1.0.2+)
* **Live OCT/USD Price**: Fetches current price and 24h change from CoinGecko.
* **7-Day Price Chart**: Interactive line chart with touch-to-inspect values.
* **Per-Wallet Breakdown**: OCT balance and USD value for every wallet at a glance.

### 🎨 Customization & UX
* **Multiple Wallets**: Create and manage multiple wallets in one app.
* **Hide Balances (v1.4.1)**: One toggle masks balances across Home and Portfolio for privacy in public.
* **Backup Reminder (v1.4.1)**: A Home reminder stays until each wallet's backup is confirmed.
* **2026 UI Refresh (v1.3.4)**: A modern design system with a floating glass tab bar across the app.
* **Customization**: Rename wallets and assign custom colors for easy identification.
* **Smooth Animations**: A polished, premium native feel with 60fps animations.
* **Dark Mode**: Sleek, eye-friendly interface.

## 🧑‍💻 OctraStudio (Beta)

**OctraStudio** is the desktop developer studio for Octra, shipped in the
beta releases alongside the wallet. It shares the wallet's vault on the same
machine and is built as a code workbench — not a wallet skin:

* **Programs IDE**: Multi-file AML projects and the six official templates, compiled by the node itself, with constructor params, fee preview and one-click deploy.
* **Real editor**: Syntax highlighting, find & replace, go-to-line, zoom, auto-indent and bracket pairs.
* **Circle Studio & Manager**: Create and publish circles (public or sealed) with an itemized dry-run, and manage existing circles including binary uploads.
* **Circle Browser**: Run circle apps in-app with the native-confirmed bridge.
* **Developer Tools**: Program console, transaction inspector, PVAC migration checker and a node panel with endpoint health.
* **Verify & inspect**: Load any deployed program to see its info and storage, and verify published source against the deployed code.
* **Built-in documentation**: The studio explains itself — AML, circles, privacy, bridge and shortcuts, all offline.
* **AI-ready**: A built-in **Studio Bridge** API lets Claude, Muse or any AI read the project, write files and compile through the studio (deploys always stay a human click). A built-in AI chat (Anthropic or any OpenAI-compatible endpoint) and a Tailscale "Muse connection" are included, so you can build from a prompt in your chat and watch it happen in the studio.

👉 [octrawallet.com/studio](https://octrawallet.com/studio)

## 🧪 Beta Program

Beta builds ship wallet + OctraStudio together, ahead of stable:

- **v1.5.0-beta.1** — OctraStudio's first release, passcode upgrade, watch-only wallets, encrypted backup export/restore, Developer Tools and in-app activity alerts. [Release notes](https://github.com/Xyntera/Octra-Wallet/blob/beta/docs/release-notes-v1.5.0-beta.1.md) · [Download](https://github.com/Xyntera/Octra-Wallet/releases/tag/v1.5.0-beta.1)

Stable releases remain the recommended builds for real funds.

## Current Architecture

The chosen architecture is:

- Flutter UI in this repository
- native wallet core loaded through a Flutter FFI bridge
- vendored `native/vendor/webcli/pvac` C++ backend for PVAC privacy operations — two key profiles (legacy + extended) selected per network
- serialized background PVAC worker using Flutter isolates to avoid UI freezes
- `webcli` kept as the upstream behavior reference only
- no wallet server process inside the APK
- OctraStudio (`apps/octra_studio`) is a standalone desktop app with a path dependency on the wallet package, sharing the vault

The Android release APK packages `liboctra_core.so`, OpenSSL `libcrypto.so`, and
`libc++_shared.so` for supported ABIs. iOS native static archives are produced
by CI; a committed Flutter iOS app target is still required before App Store
packaging.

Technical docs live in [`docs/`](docs/). Start with the
[**code structure map**](docs/code-structure.md) — where everything lives,
how the layers talk, and where to make a change. The lock-screen and
startup security audit is in
[`docs/lock-screen.md`](docs/lock-screen.md).

GitHub Actions setup is documented in
[`docs/github-actions-build.md`](docs/github-actions-build.md).

Release notes:
- [v1.4.1](docs/release-notes-v1.4.1.md) — Hide balances, backup reminder
- [v1.4.0](docs/release-notes-v1.4.0.md) — Circles viewer
- [v1.3.4](docs/release-notes-v1.3.4.md) — 2026 UI refresh
- [v1.3.3](docs/release-notes-v1.3.3.md) — Dual-profile PVAC core (legacy mainnet / extended devnet)
- [v1.3.2](docs/release-notes-v1.3.2.md) — PVAC keygen compatibility fix
- [v1.3.1](docs/release-notes-v1.3.1.md) — Lock screen & startup: fingerprint unlock, auto-lock, brute-force lockout, seed recovery
- [v1.3.0](docs/release-notes-v1.3.0.md) — Upstream PVAC sync, Exchange tab (Swap/Bridge), HD accounts, address book
- [v1.2.0](docs/release-notes-v1.2.0.md)
- [v1.1.0](docs/release-notes-v1.1.0.md)
- [v1.0.2](docs/release-notes-v1.0.2.md) — Portfolio tab, bug fixes
- [v1.0.1](docs/release-notes-v1.0.1.md) — First production APK release
- [v1.0.0](docs/release-notes-v1.0.0.md) — Initial release

## 📥 Download

Get the latest release — Android APK plus Windows, macOS and Linux desktop
builds — from the
[Releases Page](https://github.com/Xyntera/Octra-Wallet/releases), or from
[octrawallet.com](https://octrawallet.com).

<p align="center">
  <img src="https://raw.githubusercontent.com/Xyntera/Octra-Wallet/main/assets/splash.png" width="300" alt="App Splash Screen" />
</p>

## 🛠️ Build from Source

### Prerequisites
* [Flutter SDK](https://flutter.dev/docs/get-started/install) **3.35.7** (the version CI is pinned to)
* Dart SDK (bundled with Flutter)
* Java 17 (Android builds)
* Android Studio / VS Code

### Steps

1.  **Clone the repository**
    ```bash
    git clone https://github.com/Xyntera/Octra-Wallet.git
    cd Octra-Wallet
    ```

2.  **Install dependencies**
    ```bash
    flutter pub get
    ```

3.  **Run the app**
    ```bash
    flutter run
    ```

4.  **Build Release APK**
    ```bash
    flutter build apk --release
    ```
    The output will be in `build/app/outputs/flutter-apk/app-release.apk`.

5.  **Run OctraStudio (desktop)**
    ```bash
    cd apps/octra_studio
    flutter run -d windows   # or macos / linux
    ```

## 🏗️ Tech Stack
* **Framework**: Flutter (Dart)
* **Cryptography**: `bip39`, `cryptography` (Ed25519, SHA256)
* **Native Privacy Core**: C++ PVAC backend exposed through a C ABI and Dart FFI
* **Storage**: `flutter_secure_storage`
* **State Management**: `Provider`
* **UI**: Cupertino (iOS-style) & Material

## Open Source

Octra Wallet is open source under GPL-2.0-or-later with an OpenSSL linking
permission. The repository includes vendored Octra `webcli` PVAC components with
their upstream notices preserved.

- License: [`LICENSE`](LICENSE)
- Notices: [`NOTICE.md`](NOTICE.md)
- Contributing: [`CONTRIBUTING.md`](CONTRIBUTING.md)
- Security: [`SECURITY.md`](SECURITY.md)
- Code of Conduct: [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)
- Governance: [`GOVERNANCE.md`](GOVERNANCE.md)

## 🤝 Contributing

Contributions are welcome. Please read [`CONTRIBUTING.md`](CONTRIBUTING.md)
before opening a pull request.

## 📄 License

GPL-2.0-or-later with an OpenSSL linking permission. See [`LICENSE`](LICENSE)
for details.

---
<div align="center">
  <sub>Octra Wallet | <a href="https://octrawallet.com">octrawallet.com</a> | By Glaqz</sub>
</div>
