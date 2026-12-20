# Octra Wallet + OctraStudio — v1.5.0-beta.7 (beta)

The signing-domain + PVAC-glue release: mainnet sending is
restored via domain-separated transaction signing synced from
upstream webcli 0.07.00, and the PVAC glue plan lands — a
byte-compat vector harness in CI, stealth/wrapper glue moved
into the Rust core with OpenSSL and TweetNaCl dropped from
every platform build, and a Rust pvac_ser parser gate in front
of chain PVAC data. Wallet 1.5.0-beta.7+20, OctraStudio
1.1.0-beta.6+7.

## Mainnet sending restored: domain-separated signing

Upstream webcli 0.07.00 (8788a535) moved to domain-separated
transaction signing, and the flipped mainnet node rejects the
historical raw-canonical-JSON signatures earlier betas
produced. Beta.7 implements the upstream format
capability-based, following the connected node's own report
rather than the network name:

- Mainnet was raw-captured on 2026-12-20 reporting
  `chain_id: octra-mainnet` and `tx_signing: {mode: opening,
  domain: octra-mainnet}`. An opening report with a matching
  domain signs domain-separated: the Ed25519 signature covers
  length-prefixed fields (operation label, chain id where the
  operation class carries one, signing domain, canonical
  signing JSON body), with upstream's per-class labels
  (network / scope / program / circle / stealth / claim).
- Devnet reports no `tx_signing` and its verifier is still
  historical-only — a domain-separated variant submitted there
  was rejected "invalid signature" (no charge), while the
  historical fallback transfer confirmed at epoch 2112202. So
  capability gating is load-bearing: no `tx_signing` off
  mainnet keeps historical signing, and old nodes keep
  working.
- A send against a mismatched or old mainnet endpoint now
  refuses with an explanation instead of submitting a doomed
  transaction: mainnet without the opening report, or any
  chain/domain/mode mismatch, stops before signing. A wrong
  or hostile endpoint cannot rebind your signature to another
  chain or domain.
- Every signed transaction goes through the one choke point —
  transfers, program deploy/exec, circle deploy and asset
  puts, key_switch, bridge lock, swap, private ops, bridge
  runtime writes, agent and Studio sends; the saved-tx queue
  re-signs fresh under the current capability. Non-transaction
  signatures (encrypted-balance, circle read auth,
  register_pvac, relay subjects) are not domain-separated
  upstream and are unchanged.

Honest limit: mainnet acceptance of opening signatures is
proven only by the first real mainnet send. The format is
vector-proven against upstream (below) and devnet behaviour
is node-proven, but no state-changing mainnet test was made
from here — that first small mainnet send on beta.7 is the
proof, and any rejection surfaces verbatim in the app.

## PVAC glue plan

- **Vector harness (QA §41)** — `native/cpp/pvac_vectors.py`
  pins the deterministic surface of both vendored PVAC stacks
  to fixed-seed vectors generated from the C++ core itself:
  per-profile keygen pubkey hashes, the AES known-answer
  vector, seeded-encrypt cipher hashes, the encrypt_balance
  Pedersen commitment, and a pvac_ser v1–v5 cipher corpus.
  Behaviour is pinned too, including the Dec 5 hazard: the
  extended stack silently mis-decodes legacy v1/v2 ciphers —
  pinned deliberately so an upstream fix or further drift
  fails CI loudly and forces a deliberate pin update.
  Malformed ciphers must error on both stacks. The harness
  runs as a test step in the mobile, desktop and release
  workflows; this release pass is its first CI run.
- **Stealth/wrapper glue in Rust (QA §42)** — the stealth
  shared-secret and AES-GCM wrapper moved off the C++ core
  into the Rust crate (x25519-dalek + aes-gcm +
  Edwards→Montgomery conversion) behind three FFI calls, with
  a full Dart fallback retained on every path. Wire formats
  are unchanged (view-keypair clamp, SHA-256 shared secret,
  OCTRA_STEALTH_TAG_V1 / CLAIM domains, nonce‖AES-256-GCM‖tag
  enc_amount), proven byte-compatible against C++-generated
  fixtures, including decrypting a C++-produced enc_amount
  blob. Two fail-closed hardenings, identical on Rust and
  Dart paths: low-order peer keys are rejected, and recipient
  Ed25519 keys that are not valid Edwards points are rejected
  instead of deriving an unclaimable stealth address. Bad
  recipient keys now fail before minutes of range proofs.
  OpenSSL and TweetNaCl — whose only consumers were this
  glue — are removed from all six platform build scripts;
  the Android verify step asserts libcrypto.so is absent and
  unlinked. The APK is expected to shrink by roughly 4.9 MB
  (beta.5 libcrypto measurement); this build is the proof.
  The vendored stealth/crypto/TweetNaCl sources stay in the
  vendor trees as upstream sync surface but are no longer
  compiled. PVAC itself stays vendored C++.
- **pvac_ser parser gate (QA §43)** — a read-only Rust parser
  for pvac_ser v1–v5 ciphers and pubkeys (raw or
  compress-packed, with a faithful range-decoder unpack port)
  validates chain PVAC data before the C++ core touches it.
  The headline check is profile version: legacy accepts
  v1/v2, extended v3–v5, so a legacy cipher can no longer
  reach the extended stack that silently mis-decodes it, nor
  an extended cipher the legacy stack. The gate covers the
  encrypted-balance and encrypted-cipher fetches, the worker
  decrypt/stealth paths, and structural validation of a
  differing registered pubkey ("registered key is malformed"
  instead of a seed conflict). A full Dart fallback parser
  covers ciphers and raw pubkeys; Ristretto point validity
  and packed-pubkey unpack are Rust-side only (the C++ core
  still rejects downstream).

## Also in this release

- Everything from v1.5.0-beta.6: the 61-method Circle bridge
  under per-call native confirmation, Studio split editors /
  live diagnostics / settings and themes / saved tx queue /
  FHE playground / 40 agent tools, and PVAC profile routing
  by node capability.

## Verified

- Signing: 12 vectors generated by compiling upstream
  `tx_signing.hpp` headlessly at 8788a535 (standard, call,
  program_exec, deploy_circle, circle_asset_put, stealth,
  claim, key_switch, encrypt, devnet, scope, empty-op) match
  byte-for-byte and signature-for-signature in both modes,
  plus the full capability decision matrix (24 tests).
  Devnet live: historical fallback transfer confirmed epoch
  2112202; domain-separated variant rejected "invalid
  signature", no charge. Mainnet capability raw-captured
  read-only 2026-12-20.
- Glue: stealth fixtures 8/8 in the crate and 12/12 in Dart
  (including C++-blob decryption and Rust-vs-Dart parity);
  pvac_ser corpus v1–v5 parse + byte-identical round-trip,
  profile-gate matrix, malformed corpus rejected typed on
  both paths, synthetic pubkeys v1–v5 round-trip, and real
  C++ register_pubkey outputs for both profiles (~3.07 MB
  compressed) unpack/parse/re-serialize byte-identically
  through the Rust parser. Host native build links no
  libcrypto; smoke test green.
- Analyze clean in both the wallet and Studio at head;
  wallet tests 149/149 with the Rust core loaded, Studio
  tests 54/54.
- This release pass is the per-platform proof of the
  OpenSSL/TweetNaCl removal across Android, iOS, Linux,
  Windows and macOS builds, and of the vector-harness CI
  step.
- Commits on beta ([skip ci], as Xyntera) since beta.6:
  c9792b8c (vector harness, QA §41), 89338469 (stealth glue
  in Rust, QA §42), 8a55331a (pvac_ser gate, QA §43),
  2601f7c6 (signing-domain sync, QA §44 — beta head before
  this cut).

## Known limits

- Mainnet acceptance of opening (domain-separated) signatures
  is not yet node-proven — it needs a state-changing mainnet
  send, which is off-limits for our testing; the first real
  mainnet send on beta.7 is the proof. Whether mainnet still
  accepts historical signatures in a transition window is
  likewise unverified; beta.7 refuses to sign historically
  against mainnet rather than find out with your funds.
- Live mainnet `key_switch` registration remains untested
  (carried from beta.6), and devnet's PVAC lane remains
  liveness-dead (since Dec 10), so live stealth send/scan
  and devnet registration could not be exercised. Stealth
  is fixture-proven; the first live stealth round trip rides
  the on-device install.
- Follow-ups from webcli 0.07.00 not in this change:
  program/circle fee minimums under opening, bridge
  deploy-class/fee-minimum policy, PVAC migration gate
  tightening, and fee orders (the wallet does not produce
  max_fee/vm_budget fee orders yet).
- Bridge runtime writes are still not live-verified against
  a node (carried from beta.6); confirmation dialogs and
  Studio rendering ride the on-device install.
- Legacy PVAC accounts are guided to migrate via the official
  webcli; full cipher-proof migration inside the wallet is
  not implemented. Circles that hot-load remote resources
  break by design (beta.5 isolation), matching webcli.
