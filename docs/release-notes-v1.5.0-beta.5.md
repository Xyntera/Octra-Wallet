# Octra Wallet + OctraStudio — v1.5.0-beta.5 (beta)

The security + Rust-core release: the two wallet findings from
the Wave-2 audit are fixed and ship here, plus bridge-recipient
checksum checks, a chunked-upload fee fix, and the new Rust
core wired through chunk verification, address/EIP-55 checks,
sealed-circle crypto, the vault, tx-building helpers, HD
derivation and Ed25519 signing — each with an identical Dart
fallback if the native library cannot load.

## Circle browser isolation (W2-2, Medium)

Circle pages are now served with a webcli-equivalent
Content-Security-Policy, and the host iframe is sandboxed
WITHOUT `allow-same-origin` — circle script runs on an opaque
origin and can no longer touch the host page or call bridge
handlers directly; the token-checked postMessage protocol is
the only path, exactly like webcli.

- Host-page substitutions are context-escaped and paths
  percent-encoded — a hostile path cannot inject markup.
- Circle ids are validated against the strict pattern at every
  route and navigation.
- Navigation is locked to the local server origin — external
  links get a native "leave this circle?" dialog and open in
  the system browser, never in the WebView.
- Bridge handlers exist only while a circle page is loaded.

## Per-circle read consent (W2-5, Low)

Bridge reads (wallet info/balance, circle info, program reads)
now require a one-time per-circle, per-scope approval per
session, with webcli's exact grant wording and refusal.
`program.call` keeps its per-call confirmation; signing paths
are untouched.

## Bridge recipient checksum checks (R-1)

Ethereum recipients for bridge locks are now EIP-55
checksum-checked in the wallet: an address with a bad checksum
is hard-blocked before anything is signed, and an
un-checksummed address gets a warning in the Exchange card.
Catches the classic mistyped-recipient loss before it happens.

## Chunked upload fee fix

Uploads over 2 MiB to a Circle were priced wrong at the exact
2 MiB boundary — the node demands 320,000 ou there while the
wallet quoted 160,000, so full chunks failed. Chunk size is
now 2 MiB − 64 KiB with correct boundary pricing, in the wallet
and Studio's dry-run estimate. Live-verified on devnet: a
2.3 MB file uploaded in chunks and fetched back byte-exact.

## Rust core, slices 1–7

The security-critical core logic now runs in Rust
(`octra-core`, vendored in `native/rust/` as
`liboctra_rust_core`), with the Flutter UI unchanged and PVAC
still the vendored C++ core. Every wired path keeps a Dart
implementation with identical behaviour if the native library
can't load on a platform — degraded speed, not degraded
security — and a native verification failure is final, never
retried through the fallback to sneak bad data past.

- **Hash-verified chunk reassembly** — chunked Circle assets
  are verified before a single byte is served: chunk count,
  every chunk's size and SHA-256, total size and total hash.
  There is no length-only path left.
- **EIP-55 + address codec** — bridge-recipient classification
  is unchanged case-for-case (checksummed OK, unchecksummed
  warning, bad checksum hard-block); Octra address derivation,
  circle-id validation and `deriveCircleId` (cross-checked
  against the real on-chain source circle) run through the
  same core.
- **Sealed-circle crypto** — resource keys and sealed-asset
  encrypt/decrypt, byte-identical envelopes.
- **Vault** — byte-compatibility with existing Dart-produced
  vaults was proven against fixtures before wiring; Rust
  encrypt is verified by Dart-decrypt before returning, and
  any Rust decrypt failure falls through to the authoritative
  Dart decrypt, so existing vaults remain openable.
- **Tx-building helpers** — amount parsing, bridge-back
  approve/burn calldata, circle asset/program/circle-deploy
  fee and descriptor logic.
- **HD derivation + Ed25519 signing** — master/child/path
  derivation and deterministic RFC 8032 signing,
  byte-identical to the Dart implementation.

Deliberately left in Dart, documented in QA_FIXES: canonical
tx-JSON assembly, RPC/networking, UI, and dead legacy
client-balance crypto (no call sites).

## Also in this release

- Everything from v1.5.0-beta.4: the Studio UI consistency
  pass (native IDE Wallet, Developer Tools, Circle Studio and
  Circle Manager surfaces), the grey-box editor fix, the
  Windows circle-browser (WebView2) fix, and the 31-tool agent
  with circles end to end.

## Verified

- Analyze clean in both the wallet and Studio; Studio tests
  4/4; headless CircleServer probe 18/18.
- EIP-55 eth-address tests 8/8; chunk-fee boundary tests pass.
- Chunk-fee fix live-verified on devnet (2.3 MB upload,
  fetched back byte-exact, per-chunk hashes matching).
- Rust core: cargo test 28/28 in both crate copies; Android
  builds proven locally for all three ABIs; differential
  flutter tests 58/58 final, every slice run with Rust loaded
  and forced absent (fallback parity), incl.
  flipped-byte/missing/truncated/swapped-chunk rejection,
  vault fixtures, randomized HD-derivation cases and
  byte-identical signatures. Analyze clean in wallet + Studio
  every slice; Studio tests 4/4.
- Commits on beta ([skip ci], as Xyntera): c07c4a06
  (W2-2/W2-5), 5edfa52e (R-1), 6cb92007 (chunk-fee),
  31c5c67f (Rust slice 1, chunks), 3d5a0529 (slice 2,
  EIP-55/address), 9b3483ed (slice 3, sealed), 0ad4881f
  (slice 4, vault), f6f9b890 (slice 5, tx helpers),
  e5bdcad9 (slice 6, HD derivation), 469f3685 (slice 7,
  Ed25519 signing — beta head). The crate is synced to the
  private Xyntera/octra-core-rust repo at 0e6dffff.

## Known limits

- Not device-verified yet — this is the beta.5 install
  checklist, and it is wider than the earlier slice-1 draft
  implied: unlock a pre-existing vault, mnemonic import, real
  tx signing, bridge-back calldata, chunked-asset fetch,
  platform WebView sandbox behaviour (code plus the navigation
  lockdown backstop), and the R-1 warning dialog on a physical
  device. Per-platform Rust CI builds run for the first time in
  this release pass (highest risk was the Windows MSYS2
  cargo step and macOS bundle/codesign); if a platform
  library ever goes missing, the Dart fallback keeps
  behaviour and verification intact.
- Circles that hot-load remote resources will now break, by
  design, matching webcli.
- Devnet's public gateway (devnet.octrascan.io) remains
  unreliable — Developer Tools → Node switches you to a
  health-checked peer endpoint in one tap.
- Circle bridge coverage remains 12 of ~68 upstream methods.
