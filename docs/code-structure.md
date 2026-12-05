# Code Structure

The map of the Octra Wallet codebase: what lives where, how the layers talk,
and where to make a change. Line counts are approximate (Dec 2026, v1.3.1).

## Repository tree

```
Octra-Wallet/
├── lib/                        # Dart application code (~11,100 lines)
│   ├── main.dart               # App entry, startup security gate, auto-lock
│   ├── wallet.dart             # WalletController — the single source of truth
│   ├── rpc.dart                # Octra JSON-RPC client (+ bridge signer calls)
│   ├── signer.dart             # Transaction signing entry points
│   ├── address.dart            # Address helpers
│   ├── models.dart             # Shared data models
│   ├── native/                 # Dart side of the PVAC FFI bridge
│   ├── ui/                     # Screens (Cupertino design language)
│   └── utils/                  # Vault crypto, key derivation, misc crypto
├── native/
│   ├── cpp/                    # C++ core: octra_core.cpp + per-platform build scripts
│   ├── vendor/webcli/          # Vendored upstream PVAC (octra-labs/webcli)
│   │   ├── pvac/include/pvac/  #   core / crypto / ops / utils headers
│   │   └── lib/                #   stealth + supporting headers
│   └── rust/                   # Experimental Rust scaffolding (not in the build)
├── android/                    # Android host app (Gradle, Kotlin MainActivity)
├── ios/ macos/ windows/ linux/ # Desktop/mobile host apps (Flutter-generated)
├── assets/                     # Logo, splash, icon sources
├── docs/                       # Design docs, audits, release notes
└── .github/workflows/          # CI + release automation
```

## Dart layer, file by file

| File | Lines | Role |
| --- | ---: | --- |
| `lib/main.dart` | ~250 | Entry point. Builds `WalletController`, runs `init()`, then `StartupCheck` gates entry: set PIN → unlock vault → Home or wallet setup. Owns the app-lifecycle **auto-lock** (relock after the configured background delay) via a global navigator key. |
| `lib/wallet.dart` | ~2,650 | `WalletController` (Provider `ChangeNotifier`). Everything stateful: vault encryption/decryption, PIN verifier + brute-force lockout, biometric key copy, wallet list, balances, history, tokens, network profiles (mainnet/devnet RPC + explorer), pending stealth claims, bridge history, address book, HD derived accounts, swap/bridge operations. UI never touches storage or RPC directly. |
| `lib/rpc.dart` | ~525 | JSON-RPC client for Octra nodes (`octra_*` methods). Read calls retry transient failures; submissions never auto-retry. Also talks to the bridge signer/relayer. |
| `lib/signer.dart` | ~15 | Thin signing facade over the core bridge. |
| `lib/address.dart` | ~25 | Address validation/formatting helpers. |
| `lib/models.dart` | ~45 | Small shared models. |
| `lib/utils/vault.dart` | ~110 | Vault format: AES-256-GCM + PBKDF2-HMAC-SHA256 (150k iterations) key derivation, envelope encode/decode. |
| `lib/utils/derivation.dart` | ~105 | Seed → key derivation, including HD account indices. |
| `lib/utils/crypto.dart` | ~190 | Ed25519 / hashing helpers used by Dart-side flows. |
| `lib/native/octra_core_bridge.dart` | ~325 | FFI bindings to `liboctra_core` (C ABI): PVAC encrypt/decrypt, stealth ops, key ops. |
| `lib/native/pvac_operations.dart` | ~155 | Typed Dart API over the bridge. |
| `lib/native/pvac_worker.dart` | ~275 | Runs PVAC ops on background isolates so heavy crypto never blocks the UI; ops are serialized. |

## UI layer

Four-tab scaffold (`HomeTabScaffold`): **Home / Exchange / Portfolio /
History**, cross-fading on tab change.

| File | Lines | Role |
| --- | ---: | --- |
| `lib/ui/home.dart` | ~3,175 | Home tab (balances, actions, send flows incl. public/bulk/stealth, tokens) plus shared widgets used across tabs. |
| `lib/ui/pin_screen.dart` | ~1,450 | The lock screen (`PinScreen`: set/verify PIN, fingerprint unlock, lockout countdown, seed recovery) **and** `SecuritySettingsPage` (change PIN, fingerprint toggle, auto-lock, lock now, network settings). |
| `lib/ui/exchange.dart` | ~685 | Exchange tab: Swap (devnet AMM), Bridge (OCT → wOCT), Contacts/address book. PIN-confirms every value-moving action. |
| `lib/ui/portfolio.dart` | ~475 | Portfolio tab: CoinGecko price, 7-day chart, per-wallet breakdown. |
| `lib/ui/wallet_setup.dart` | ~395 | First-run create/import + seed backup screen (clipboard auto-clear). |
| `lib/ui/scanner.dart` | ~70 | QR scanner for addresses. |
| `lib/ui/success_animation.dart` | ~55 | Post-setup success animation. |
| `lib/ui/legal_pages.dart` | ~95 | Terms/privacy pages. |
| `lib/ui/owl_logo.dart` | ~30 | Brand logo widget. |

## Native layer

- `native/cpp/octra_core.cpp` — the C ABI implementation linked into
  `liboctra_core.so` / `.dll` / static libs. Build scripts per platform sit
  beside it (`build_android.sh`, `build_host.sh`, `build_ios.sh`,
  `build_macos.sh`, `build_linux_release.sh`, `build_windows_msys2.sh`,
  `build_android_openssl.sh`), plus `smoke_test.py`, which round-trips the
  core's operations on the host.
- `native/vendor/webcli/` — PVAC headers vendored from the official
  **octra-labs/webcli** client and kept in sync with it (v1.3.0 sync:
  upstream `a9a6ce6`, Nov 2026, including its PVAC security fixes). One
  deliberate local patch: `pvac/include/pvac/core/random.hpp` uses
  `/dev/urandom` on Android (bionic has no `getrandom` at this API level).
- Amounts are integer micro-OCT (`kMicro = 1,000,000`) end to end; the
  canonical transaction JSON field order is fixed and the recipient field
  is `to_` — both are consensus-critical, do not reorder.

## Data flow

```
UI screens ──Provider──▶ WalletController ──┬─▶ RpcClient ──▶ Octra node (mainnet/devnet)
                                            ├─▶ PvacWorker (isolates) ──▶ FFI ──▶ liboctra_core (PVAC)
                                            └─▶ flutter_secure_storage ──▶ encrypted vault blob
```

- **Unlock**: PIN → PBKDF2 verifier → derive vault key → AES-GCM decrypt
  vault blob → wallets in memory. Biometric unlock releases a stored copy
  of the same key after a successful system prompt. See
  [lock-screen.md](lock-screen.md).
- **Private ops**: UI → controller → `PvacWorker` → native core; results
  return as futures, the UI thread never runs PVAC itself.
- **Swap/Bridge**: controller calls contracts through `callContract` /
  dedicated flows in `wallet.dart`; the bridge's Ethereum claim happens in
  the user's own EVM wallet (no ETH keys in the app, by design).

## CI / release layout

| Workflow | Trigger | Jobs |
| --- | --- | --- |
| `flutter-native-mobile.yml` | any branch push | Flutter checks (analyze), host PVAC build + smoke test, Android APK, iOS static libs. Concurrency cancels superseded runs per branch. |
| `flutter-desktop.yml` | any branch push | Linux / Windows / macOS desktop builds. |
| `release.yml` | push to `main` changing `.github/release-version`, or a tag | Builds Android (signed), Linux, Windows, macOS and publishes the GitHub release with all artifacts + SHA256SUMS. |

Toolchain pins that matter: Flutter **3.35.7** (newer Flutter changes the
Windows VS generator detection and Gradle expectations), Gradle 8.10.2 /
AGP 8.7.3 / Kotlin 1.8.22 / Java 17, `windows-2022` runners for Windows
jobs (Flutter 3.35 only knows VS 2022), `macos-15` for macOS jobs, and
Google's Maven Central mirror ahead of `mavenCentral()` in Gradle
(Maven Central rate-limits GitHub-hosted runners with HTTP 429).

## Where to change what

| I want to… | Go to |
| --- | --- |
| Change a screen / flow | `lib/ui/<screen>.dart` |
| Add wallet behavior or state | `WalletController` in `lib/wallet.dart` |
| Add an RPC method | `lib/rpc.dart` (+ caller in `wallet.dart`) |
| Touch vault/PIN/biometric security | `lib/wallet.dart` + `lib/utils/vault.dart` + `lib/ui/pin_screen.dart`; read [lock-screen.md](lock-screen.md) first |
| Change PVAC behavior | Sync from upstream webcli into `native/vendor/webcli/`, keep the Android `random.hpp` patch, re-run `native/cpp/smoke_test.py` |
| Change networks/endpoints | Defaults at the top of `lib/wallet.dart`; per-profile overrides live in secure storage |
| Ship a release | Bump `pubspec.yaml` version + `.github/release-version`, merge to `main`, watch `release.yml` |
