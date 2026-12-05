<div align="center">
  <img src="https://capsule-render.vercel.app/api?type=rect&color=001f5b&height=250&section=header&text=Octra%20Wallet&fontSize=70&fontColor=ffffff&animation=fadeIn&desc=Secure.%20Fast.%20Private.&descSize=20&descAlignY=70&descAlign=50" width="100%" />

  <br/>


  <img src="https://github.com/user-attachments/assets/e158dd0f-1bc4-41f1-a0ce-110f58dcbe56" width="120" alt="Octra Logo" />

  <br/><br/>

  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white" />
  <img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white" />
  <img src="https://img.shields.io/badge/Security-Encrypted-green?style=for-the-badge" />

</div>

---

**Octra Wallet** is a Flutter mobile wallet for the **Octra Network** with a
native wallet-core bridge for privacy operations. PVAC crypto runs locally on
device through native libraries packaged in the app, not through a server.

## 🚀 Features

### 🔐 Security First
* **Non-Custodial**: You own your keys.
* **PIN Protection**: Local wallet access is protected with a custom PIN.
* **Biometric Auth**: Face ID / fingerprint unlock where the platform supports it.
* **Encrypted Storage**: Sensitive data is stored securely using device storage.

### 💸 Wallet Operations
* **Public Balance**: View the current public balance for the active wallet.
* **Private Balance**: Decrypt encrypted balance locally through native PVAC.
* **Transaction History**: Detailed OctraScan-backed history scoped to the active wallet.
* **Public Send**: Sign and submit normal OCT transfers from Flutter.
* **Bulk Public Send**: Submit up to 5 public transfers with sequential nonces.
* **Privacy Operations**: Register PVAC key, encrypt, decrypt, stealth send, scan, and claim with native PVAC.
* **Tokens**: Discover token contracts, import a token by address, delete imported tokens, and send token transfers.
* **Dynamic Fees**: Uses fee recommendations per operation type before submitting transactions.
* **Swap (v1.3.0)**: OCT ⇄ tUSD on the official devnet AMM pool, with live reserves and quote estimates (Exchange tab, devnet only).
* **Bridge (v1.3.0)**: Lock OCT for wOCT on Ethereum mainnet, with persistent history and bridge-header claim tracking.
* **HD Derived Accounts (v1.3.0)**: Derive additional accounts from the same seed phrase.
* **Address Book (v1.3.0)**: Saved contacts with one-tap quick picks in Public Send.
* **Upstream-Synced PVAC (v1.3.0)**: Native core synced with official octra-labs/webcli (Nov 2026), including its PVAC security fixes; scanned stealth claims persist across network and wallet switches, and read RPCs retry transient failures.
* **Refresh Support**: Pull to refresh for latest network state.

### 📊 Portfolio (v1.0.2+)
* **Live OCT/USD Price**: Fetches current price and 24h change from CoinGecko.
* **7-Day Price Chart**: Interactive line chart with touch-to-inspect values.
* **Per-Wallet Breakdown**: OCT balance and USD value for every wallet at a glance.

### 🎨 Customization & UX
* **Multiple Wallets**: Create and manage multiple wallets in one app.
* **Customization**: Rename wallets and assign custom colors for easy identification.
* **Smooth Animations**: A polished, premium native feel with 60fps animations.
* **Dark Mode**: Sleek, eye-friendly interface.

## Current Architecture

The chosen architecture is:

- Flutter UI in this repository
- native wallet core loaded through a Flutter FFI bridge
- vendored `native/vendor/webcli/pvac` C++ backend for PVAC privacy operations
- serialized background PVAC worker using Flutter isolates to avoid UI freezes
- `webcli` kept as the upstream behavior reference only
- no wallet server process inside the APK

The Android release APK packages `liboctra_core.so`, OpenSSL `libcrypto.so`, and
`libc++_shared.so` for supported ABIs. iOS native static archives are produced
by CI; a committed Flutter iOS app target is still required before App Store
packaging.

Technical docs live in [`docs/`](docs/).

GitHub Actions setup is documented in
[`docs/github-actions-build.md`](docs/github-actions-build.md).

Release notes:
- [v1.0.2](docs/release-notes-v1.0.2.md) — Portfolio tab, bug fixes
- [v1.0.1](docs/release-notes-v1.0.1.md) — First production APK release
- [v1.0.0](docs/release-notes-v1.0.0.md) — Initial release

## 📥 Download

Get the latest production APK from the
[Releases Page](https://github.com/Xyntera/Octra-Wallet/releases).

<p align="center">
  <img src="https://raw.githubusercontent.com/Xyntera/Octra-Wallet/main/assets/splash.png" width="300" alt="App Splash Screen" />
</p>

## 🛠️ Build from Source

### Prerequisites
* [Flutter SDK](https://flutter.dev/docs/get-started/install) (3.5+)
* Dart SDK (3.0+)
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
