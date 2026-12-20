# QA + Fix Pass — v1.3.2 (UNCOMMITTED — awaiting Abdurahman's commit call)

Rule for this pass: nothing is committed or pushed until Abdurahman says
"commit". All changes are local to this working copy; CI runs once, at the
end, on the final batched commit.

## 1. PVAC private features restored (Option A — legacy profile)

**Problem.** v1.3.0 synced the vendored PVAC to upstream webcli a9a6ce6.
That changed key generation (new "extended" profile: circuit-PRF material
added, H-matrix generation changed, serialization changed). The mainnet
node rejects the new profile (`pvac_ser: bad version`), so registration
always failed and Encrypt / Decrypt / Private Send were dead. Existing
users additionally hit a local-vs-remote key conflict. Full research:
docs/pvac-key-upgrade-cli.md.

**Fix.** The app-side bridge (native/cpp/octra_core.cpp) is byte-identical
to v1.2.0 — only the vendored tree under it changed. So:

- Added `native/vendor/webcli-legacy/` — the v1.2.0 vendored webcli tree
  (the exact PVAC + stealth stack mainnet runs: legacy v1 profile,
  hfhe_v1 ciphers).
- All six platform build scripts (host, Android, iOS, macOS, Linux,
  Windows) now default `WEBCLI_DIR` to `webcli-legacy`. The synced tree
  remains at `native/vendor/webcli`, ready to switch back when the node
  deploys the extended profile (tripwire: `octra_pvacMigrationStatus`
  going live).
- `octra_core_version` / `octra_core_health` now report
  `"pvac_profile": "legacy-v1"` so the backend is provable from the app.

**Verified locally (host build):**
- register_pubkey for a fixed test seed is **byte-identical** to the
  pristine v1.2.0 core (sha256 95f9e13083de…), AES KAT identical.
- smoke_test.py: register / encrypt / decrypt / view_keypair /
  stealth_scan — all true.
- Cross-core ciphers: new build encrypts → old core decrypts, and
  old → new, both directions correct.
- Node acceptance of this exact key format was proven live earlier
  (`octra_registerPvacPubkey` → status ok, format "compressed").

**Wrong private balance (same root incident, reported 2026-12-05):**
the app showed Private Balance 4,724,475,091,028.70 OCT where webcli
shows 90.04625 OCT. The extended core does not error on a legacy
cipher — it silently mis-decodes it into a ~1e18 garbage i64.
Reproduced locally with the exact amount: legacy-encrypted 90.04625
OCT decrypts under the extended core to 7,562,816,957,788,094,576
µOCT (ok: true!), and under the legacy core to exactly 90,046,250.
The legacy backend (§1) fixes the value itself. Defense in depth in
`_fetchEncryptedBalance`: a decode is now rejected as implausible
when field_hi ≠ 0 or the raw value is negative or above 1e11 OCT, so
a mis-decode can never again render as a balance (previously the only
guard was negative → 0). This also protects every consumer of the
cached `encryptedRaw` (Decrypt / Private Send amount validation).

**Dart-side registration fixes (same root incident):**
- The menu's "Register PVAC Key" showed its informational message through
  the error dialog (red ✗, heavy haptic) and never reported the outcome.
  It now awaits the real registration and reports success/failure
  truthfully.
- Registration attempts could race (background + Encrypt + menu each
  started their own). All callers now share one in-flight attempt per
  address (`ensurePvacRegisteredShared`); Encrypt, Decrypt, Private Send
  and Claim all use it.
- Failures were one generic "PVAC registration failed". Each failure
  point now records a specific reason (`lastPvacRegistrationError`) —
  notably the foreign-key case: an address whose on-chain key was
  registered from a different seed now says exactly that.

## 2. Swap page (Exchange tab) — rebuilt

Quote formula verified against upstream swap.js (constant product, no
pool fee — ours matched). Fees match upstream (swap 0.1 OCT, grant
0.001 OCT). Fixes and upgrades:

- **Two-panel layout**: You pay / You receive panels with balances, MAX
  button (fee-aware), token chips, animated flip button, animated
  receive amount.
- **Rate, price impact, fee, pool rows** — price impact (upstream shows
  it; we didn't) is color-coded with a warning at ≥10%.
- **Balance validation before the PIN**: insufficient amount+fee is
  caught inline and disables the button with the reason as its label —
  previously any amount passed the PIN prompt and failed on-chain.
- **Fresh pricing at submit**: reserves are re-fetched before the
  confirm dialog; the confirm now shows pay / receive / impact / fee /
  total debit (upstream's confirm shows the same breakdown; ours was a
  one-line question).
- **Crash/robustness**: the submit handler could leave the spinner stuck
  forever on an exception and called setState after dispose. Now
  try/finally + mounted checks throughout.
- **Stale data**: reserves older than 30 s are badged "stale";
  `loadSwapData` reports success/failure and the submit aborts cleanly
  when the pool can't be loaded.
- Amount parser hardened (strict format; malformed input like "1.2.3"
  was previously accepted as 1.2).

## 3. Bridge card — same treatment

- Pre-PIN validation: Ethereum address format, amount format, and
  balance + fee headroom — previously all errors surfaced only after
  the PIN prompt, some as on-chain failures.
- Confirm dialog now itemizes lock amount / recipient / fee / total
  debit.
- Submit extracted to a guarded method (try/finally, mounted checks) —
  same stuck-spinner and setState-after-dispose bugs fixed.

## 4. Full-app audit (all screens read end-to-end)

- **Contacts (Exchange)**: saving a contact with an empty name or an
  invalid address silently did nothing — and the form cleared anyway, so
  the user lost the input believing it saved. `addContact` now validates
  (same soft address check as the send flows) and returns success; the UI
  keeps the input and explains on failure, confirms with a haptic on save.
- **Clipboard**: the setup flow wiped copied secrets after 45 s, but the
  Home copy helper (used by the Export Wallet sheet for the seed phrase
  and private key!) never cleared. `_copyToClipboard` now schedules the
  same 45 s wipe for everything it copies.
- **Confirm dialogs**: `_confirmFeeAndSecurity` showed amount + fee but
  let hopeless spends through to fail at the node. It now blocks early
  with an "Insufficient Balance" dialog when amount + fee exceeds the
  public balance (Public Send, Encrypt, Bulk Send). Bulk Send also
  under-reported fees — it charged the standard fee **per recipient**
  but the confirm showed one fee; the dialog and the guard now multiply
  by the recipient count (`feeCount`).
- **Home balance cards**: the count-up animation restarted from 0 on
  every refresh. It now animates from the previously shown value (the
  Portfolio card already did this correctly).
- **Wallets sheet**: the selected-wallet checkmark compared Wallet
  objects by identity; Wallet has no `==` override and repaired wallets
  are new instances. Now compared by address, like Portfolio.
- **Portfolio chart**: a flat price series (min == max) produced a
  zero-height axis that breaks fl_chart scaling. The chart now keeps a
  minimum pad.
- **Transaction details**: if the full-details fetch threw, the loading
  spinner never stopped. Now try/catch/finally; list-level data remains
  on screen.
- **Stealth claims / Tokens sheets**: raw exception text (`Bad state: …`)
  shown to users; now routed through `_friendlyError` like everywhere
  else. Token transfer sheet now disposes its text controllers.
- **Wallet setup**: an exception during import or backup-save (e.g. a
  storage failure) left the spinner stuck and the button dead. Both
  handlers now catch, reset, and show what happened.
- **Lock screen**: if biometric unlock threw (secure-storage error), the
  busy flag stayed set and the PIN keypad — on a screen that cannot be
  dismissed — stayed dead. Now try/finally; PIN entry always recovers.
- **Settings → Network**: a malformed custom RPC/explorer URL was saved
  unchecked and then broke every RPC call in the app. URLs are now
  validated as absolute http(s) addresses before saving.
- **Amount parsers**: Swap and Bridge each grew their own near-identical
  parser; consolidated into one shared `_parseUnits6` in exchange.dart.

**Reviewed and deliberately left alone:**
- Bulk Send pops the sheet after a partial failure. Keeping it open
  would invite a full resubmit and double-pay the recipients that
  already succeeded (submission stops at the first error; succeeded
  ones are on-chain). The result message reports the counts.
- Sheet-local text controllers in the StatefulBuilder sheets are not
  disposed (only State-owned ones are, throughout the app). They are
  pure Dart objects with no listeners once unmounted; churn risk of
  restructuring five sheets outweighs the benefit.
- Startup retry screen says "Octra Wallet is locked" also when the
  vault merely needs its first PIN created. Copy nit, behavior correct.

**Domain question — resolved 2026-12-06:** the app linked to
`octrawallet.app` (setup footer + About share text) while the README
links to `octrawallet.com`. Abdurahman decided: **octrawallet.com is
canonical**. The setup footer, About dialog + link, and NOTICE.md now
all point to octrawallet.com.

## 5. Skill-based reviews of this change set

Reviewed with the code-review-and-quality, security-and-hardening, and
performance-optimization skills (five-axis pass):

- **Correctness**: new guards traced by hand (insufficient-balance
  guard fires only when the fee is known and amount + fee > balance;
  fee fetch failure skips the guard rather than blocking sends; swap
  MAX is fee-aware in both directions; parsers reject "1.2.3" and
  7-decimal input). No Dart test suite exists in the repo — verification
  is `flutter analyze` + native smoke tests (below).
- **Security**: threat boundary is user input + user-configured RPC.
  This pass *adds* validation at both boundaries (contact addresses,
  network URLs, amounts). Clipboard auto-clear now covers exported
  secrets. Accepted risk, documented in §1: the legacy PVAC profile
  lacks upstream's newer circuit-PRF hardening — forced by node
  compatibility, with a defined tripwire to switch back.
- **Performance**: no new hot-path work; the swap submit adds one
  reserves refresh before the PIN (deliberate — stale quotes were the
  bug). Balance tween change removes a visual restart, same cost.
- **Architecture**: fixes were pushed into the shared helpers
  (`_confirmFeeAndSecurity`, `_copyToClipboard`, `_parseUnits6`,
  `addContact`) instead of bolted onto individual screens, so every
  caller inherits them.

## 6. Private-flow production pass (2026-12-05, later)

Triggered by Abdurahman's devnet report: during a private transaction
the scanner "sticks" and a "PVAC register running" overlay haunts the
background. Root causes found by reading the flow + probing both live
nodes, and the production patterns taken from upstream webcli
(`lib/stealth_scan.hpp`, `stealth_scan_from_epoch`, the key_switch 409
model):

**Devnet facts (live-verified):** devnet runs the NEW node (v3.0.0):
`octra_runtimeVersion` and `octra_pvacMigrationStatus` answer there
(mainnet: method not found), the key_switch upgrade flow works, and
private transfers are active (~1,035 stealth outputs, latest near the
current epoch). The networks want opposite key profiles today —
legacy on mainnet, extended on devnet. The app-side consequences
below are fixed; the per-network core profile remains an open
decision for Abdurahman.

1. **Stealth scan could never work on devnet.** The scan made ONE
   unbounded `octra_stealthOutputs[0]` call; the devnet node rejects
   it ("RPC response exceeds byte limit", ~1,035 outputs) and the app
   silently treated the error as "no outputs" — while on mainnet the
   same call grows toward the same wall. Rebuilt as upstream does it:
   paged walk over `octra_stealthOutputsPage` (100/page, cursor must
   strictly advance, 1024-page cap), per-page native scanning,
   transient gateway errors retried per page, "method not found"
   falls back to the legacy single call for older nodes. Verified
   live: full devnet walk = 1,035 outputs / 11 pages.
2. **Resumable scan cursor.** Outputs arrive newest-first; the scan
   persists the highest output id seen per wallet+network and later
   scans stop as soon as they reach already-seen ids (usually one
   page). Found claims merge with persisted pending claims (dedupe by
   id) instead of replacing them, so an early-stop scan can't drop an
   older unclaimed transfer.
3. **Scan UX.** The scan no longer hijacks the full-screen PVAC
   overlay. The Claims sheet shows live progress ("Scanning… N
   outputs checked") with a Cancel button; closing the sheet cancels
   the walk (generation counter checked between pages).
4. **The stuck "PVAC register running" overlay.** Send flows wrapped
   registration in a 90 s timeout, but the busy overlay only cleared
   when the underlying key generation actually finished — so a
   timeout errored the send while the overlay stayed up for minutes.
   `_runPvacTask` now owns its timeout: on expiry the UI is released
   immediately and the native result drains silently in the
   background. Busy state is a counter, so overlapping tasks can't
   clear each other's overlay. Timeouts: register 240 s, encrypt /
   decrypt / stealth proofs 10 min, claim proof 5 min.
5. **Registration is a step, not a side effect.** Encrypt, Decrypt,
   Private Send and Claim now run a check-only registration pass
   (derive + compare, no write). If the key isn't set up on this
   network, the send stops before any proof work with: "Your
   encryption key is not set up on this network yet. Open the menu
   and tap Register PVAC Key once, then try again." — the same model
   as webcli (409 → run the upgrade as its own action). The overlay
   text is now stage-aware (key setup no longer claims to be
   "generating zero-knowledge proofs").
6. **Background registration backoff.** `registerCurrentPvacInBackground`
   runs on every refresh; a registration that cannot succeed on the
   current network re-ran the full keygen on every refresh forever.
   Failures now back off 30 minutes (the explicit menu action is
   never gated).

Verification: flutter analyze clean after each step; devnet page
walk + node methods probed live (above). On-device UI testing is not
possible in this environment — the flows are verified by code audit
against the live node behavior.

## 10. Circles viewer — read-only (2026-12-06, v1.4.0)

Abdurahman approved the tidy-up (five merged branches deleted;
release notes for v1.3.2–v1.3.4 committed to main) and delegated
the v1.4 direction ("do all, u choose"). Chosen: the roadmap's
headline milestone — **Circles viewer, read-only first**, the first
mobile Circles view. (Quick wins and the PIN passphrase upgrade
remain queued behind it.)

**Scope, from the upstream source.** webcli's Circles page is a
full IDE (deploy/compute/FHE asset flows) behind its local server;
the node-side reads split into unauthenticated and signed
(`...Auth`) variants. Verified live on devnet before building:
`circle_info` and `octra_circleProgramInfo` answer unauthenticated
(a bogus id returns code 112 "circle not found" — the methods
exist), while `octra_circleObjectList` requires an authenticated
member read. There is no circle discovery RPC in upstream — users
bring an id or an `oct://` URI, exactly as in webcli.

**Built.** Menu → EXPLORE → Circles (new `lib/ui/circles.dart`):
paste/scan an id or `oct://` URI; identity card rendering the
webcli field set (circle_id, owner, runtime, privacy_class,
browser/resource modes, version, code/stable/assets roots —
ids and hashes tap-to-copy); program card (scalar fields plus
entry counts); objects card that shows refs when a network serves
them and otherwise states plainly that object browsing needs an
authenticated member read (a later update, when the signed reads
are wired). Per-network recent circles (last 8, removable) persist
locally. Controller reads in wallet.dart (`fetchCircleInfo`,
`fetchCircleProgramInfo`, `fetchCircleObjectRefs`, recents
storage); errors map to honest states (not found / not supported
on this network / node message). Brand UI throughout.

Verified: flutter analyze clean; the three RPC methods probed live
against the devnet node in the app's exact request shape. A real
circle id was not available in this environment, so the found-case
renders from the documented webcli field schema; the not-found and
auth-required paths are live-verified.

## 9. 2026 UI refresh — same brand, modern system (2026-12-06, v1.3.4)

Abdurahman directed a full-UI modernization in the same branding.
No behavior changes; this is the visual system, applied everywhere:

**Design tokens (`lib/ui/brand.dart`, new).** One source of truth:
brand colors (accent #0A84FF, deep #03057C, PVAC green, surfaces,
glass, hairline strokes, text tiers), the public/private gradients,
radii (card 28 / panel 24 / row 20 / input 16 / sheet 32), motion
(240ms easeOutQuint), and an Outfit type scale (display/title/
headline/body/caption/eyebrow) plus shared glassCard / panel /
input / sheet decorations. Zero hard-coded card colors remain
outside this file.

**Floating glass tab bar.** The full-width tab bar is replaced by a
translucent pill floating over the content — blurred backdrop,
hairline border, soft shadow, animated accent pill behind the
active tab, haptic tick on switch. Tab hosting moved from
CupertinoTabScaffold to an IndexedStack shell; every tab's scroll
clearance was raised so content never hides behind the bar.

**Surfaces.** Balance cards: 28px radius, glass icon chips,
uppercase eyebrow titles, display-weight tabular balances, hairline
top highlight, deeper glows; Portfolio total card matches. Sheets:
32px top radius with a top hairline and a slimmer grab handle;
titles on the shared type scale. Menu rows: grouped style with
accent-tinted icon tiles. Quick actions: glass squircles instead of
circles. Status chips: translucent tint pills with colored dots.
History rows: individual glass cards instead of divider rows. Swap
asset panels and inputs, Exchange network badge, Contacts tiles:
token radii/colors throughout. Lock screen and PIN pads sit on
glassCard tokens (keypad keys on the fill tokens); wallet setup
cards match; the success check uses brand green.

**Legal pages were off-brand** — white background, black Helvetica
text in an all-dark app. Now dark brand pages (glass nav bar,
Outfit body text).

Verified: flutter analyze clean; no behavior or layout-structure
changes beyond the tab shell (all four tabs audited for the
IndexedStack move — sheets/dialogs use the root navigator as
before). Visual check on device isn't possible in this environment;
CI builds all platforms.

## 8. Dual-profile PVAC core (2026-12-06, v1.3.3)

Abdurahman approved building the dual core: the two networks run
different node generations and want opposite key profiles — mainnet
accepts only legacy-v1, devnet runs the extended profile (§6/§7).
Shipping only the legacy stack (v1.3.2) left in-app PVAC broken on
devnet; shipping only the extended stack (v1.3.x) broke mainnet.

**Design — both stacks in ONE library.** Each platform build compiles
the wrapper + PVAC C API twice: once from webcli-legacy (as in
v1.3.2) and once from the synced tree with every symbol renamed
(`native/cpp/ext_defs.sh`: `pvac_*` → `pvacx_*` generated from the
extended header, namespaces `pvac`/`pvac_ser`/`octra` → `pvacx`/
`pvacx_ser`/`octrax`, exports `octra_core_*` → `octra_core_ext_*`,
profile string via `-DOCTRA_PVAC_PROFILE`). The serializer namespace
`pvac_ser` was the one non-obvious collision: left unrenamed, the
linker merged the two stacks' wire formats and the extended stack
failed its own ciphers with "bad version" — caught by the host
verification below before it shipped. tweetnacl/randombytes are
byte-identical in both trees and linked once. No packaging changes:
one .so/.a/.dylib/.dll as before, both entry-point sets exported.

**Routing.** `OctraCoreBridge.executePrivacyOperation` takes a
`profile` argument; the FFI bridge looks the extended entry points
up optionally (an older single-profile library still loads and
answers extended requests with an explicit error). `PvacWorker`
stamps the active profile into every queued payload and the isolate
runner routes on it. `WalletController.activePvacProfile` is
`extended` on devnet, `legacy` otherwise, synced into the worker on
refresh and on network switch; the direct fhe_decrypt in the balance
fetch passes it explicitly. PVAC key state (§7 design) is already
scoped per wallet+network, so it reads correctly on both.

**Verified on the host build (script-built library):** both stacks
report their own profile; legacy keygen sha256 `95f9e130…` and
extended keygen sha256 `87ab83b3…` match their standalone builds
byte-for-byte; 90.04625 OCT encrypt/decrypt round-trips pass on
BOTH stacks in the same library; the original smoke test still
passes. All six platform build scripts carry the dual compile;
CI verifies Android/iOS/desktop builds.

## 7. Verification (all local, this pass)

- `flutter analyze` — **No issues found** (after every change batch).
- Native host build with the legacy backend — builds clean;
  smoke_test.py all green; pubkey byte-identical to v1.2.0 core;
  cross-core cipher round-trips both directions.
- CI has NOT run: per Abdurahman's rule, Actions run once, on the final
  batched commit, when he says "commit".

## 10. v1.4.1 — quick wins: hide-balances + backup reminder (2026-12-06)

The two roadmap quick wins queued behind Circles, shipped together.

**Hide-balances toggle.** A persisted controller preference
(`hide_balances`, default off) with three control points: the eye
button on the Home Public Balance card header, and a switch in
Settings → Security. When on, amounts render as `••••••` on: both
Home balance cards (public + private), the Portfolio total card
(USD + OCT; the OCT/USD market price line stays visible — it is not
a balance), the Portfolio per-wallet breakdown, and token balances
everywhere `_formatTokenBalance` is used (token manager + pickers).
Transaction history amounts are records, not balances, and stay
visible. Display-only; no amount math changes.

**Backup reminder.** The standard mobile-wallet safety net: until a
wallet's recovery backup is confirmed, an amber reminder card sits
on Home under the balance cards ("Back up now" opens the existing
PIN-gated Export sheet; "I've saved it" records the confirmation
behind an explicit warning dialog). Confirmation is tracked per
address (`backup_confirmed_addresses`) with seed semantics:
confirming one wallet confirms every wallet sharing its seed phrase
(derived accounts), a derived account added later inherits a
confirmed seed, imports are confirmed by construction (the user
supplied the secret), and the first-run backup screen's "I have
saved it" records the confirmation it always implied. Wallets that
predate v1.4.1 start unconfirmed — that is the point of the safety
net — and watch-only wallets (no secret) never show the reminder.

Verified: `flutter analyze` clean. No native changes.

## 11. v1.4.2 — node-direct endpoints, scanner reads, sealed Circles (2026-12-06)

Triggered by a live incident: on 2026-12-06 the devnet `/rpc`
gateway returned Cloudflare 502s for hours (and mainnet `/rpc`
rate-limited with nginx 429s) while the Octra founder confirmed the
network itself was up. Diagnosis, all verified live from the VM:
the devnet scanner service (`/scanner/rpc`) answered normally the
whole time, and the official client never needed the gateway for
history reads — it rewrites them to the scanner endpoint
(webcli `endpoint_policy.hpp` `history_url`).

**Scanner routing for reads (lib/rpc.dart).** `octra_transactionsByAddress`
and `octra_tokensByAddress` — verified against the scanner allowlist
(contractStorage, recommendedFee and circle_info are refused there)
— now go to `https://devnet.octrascan.io/scanner/rpc` whenever the
configured endpoint is on that host, with an automatic fallback to
the general endpoint if the scanner ever refuses a method. Devnet
history and token balances therefore keep working while the `/rpc`
gateway is down. Mainnet has no scanner split upstream and is
unchanged.

**Node-direct endpoints ("broadcast via a node").** The configured
RPC value now follows the webcli model — it IS the endpoint
(`RpcClient.endpointUrl`): a URL with a path (…/rpc) is used
verbatim, a bare node address with an explicit port
(http://IP:8080) is used verbatim (nodes serve JSON-RPC at their
root; the retired webcli defaults were exactly such addresses),
and only a bare gateway origin gets /rpc appended, so existing
stored profiles behave identically. Settings → Network's RPC field
documents all three forms. Any transaction, including
`octra_submit`, can now be broadcast through any node directly.

**Plain-language node errors.** `rpcError` now extracts the
`message` field of structured node errors and maps transport/HTTP
failures to plain language (unreachable / rate limited / node
unavailable / unreadable response) instead of leaking raw node
output — the two errors that prompted this release were the
mainnet node's "bootstrap-node-34-sync-rpc" banner shown during a
decrypt, and a raw 502 body behind Circles' "Unexpected response".

**Signed circle reads.** The Circles viewer now mirrors webcli's
read pattern: public read first, then the wallet-signed `...Auth`
variant (Ed25519 over the `octra_circle_auth_v2` length-prefixed
frame, upstream `sign_circle_read_request`) for circle info and —
the only form webcli attempts — the object list.

**Sealed read.** Circles in `sealed_read` mode can now be opened:
the viewer fetches the asset ciphertext by resource key
(hex SHA-256 over the `octra:circle_resource_key:v1` framing; the
node never sees the path), signed variant as fallback, and decrypts
locally with the sealed read passphrase (new
`lib/utils/circle_sealed.dart`): PBKDF2-HMAC-SHA256, 120k rounds,
salt `octra:circle:sealed_read:v1:<circle>:<key_id>` → AES-256-GCM
over the OCRS1 envelope, u32be length framing, then digest
verification accepting the plain SHA-256 and both keyed-HMAC salt
shapes webcli accepts. The passphrase is a local KDF input only and
never leaves the device. The page gains path + passphrase fields
(a pasted `oct://<id>/path` URI prefills the path) and renders text
and image resources; HTML shows as source (no webview).

**Verification.** `flutter analyze` clean. The sealed
implementation is byte-verified against the official client itself:
test vectors (resource keys, PBKDF2 read key, digest salt, and
keyed + compatible-mode envelopes) were generated by running
webcli's own circles.js functions under Node, and the Dart
implementation reproduced/decrypted all of them, with wrong
passphrases rejected. Live node verification of the sealed fetch is
still pending the devnet `/rpc` gateway's recovery (502 all
evening); the scanner-routing half is verified live (real history
and token data returned through `/scanner/rpc` during the outage).

## 14. Desktop app icons were the Flutter default (2026-12-06, v1.4.2)

Reported from a real Windows install: the app had no Octra icon.
Root cause: `windows/runner/resources/app_icon.ico` was still the
stock Flutter logo (verified by extracting its 256px frame), and
the macOS AppIcon set was the same Flutter default — the desktop
icons were never branded. Android was correct (white owl on brand
blue) and Linux ships `assets/icon.png` (black owl), so this was
desktop-only.

Fix: regenerated both from the brand mark (`assets/owl_logo.png`,
recolored white on the brand blue #02037A at the Android icon's
geometry). Windows gets a full .ico ladder (16–256); macOS gets
the full appiconset (16–1024). The NSIS installer also had no icon
of its own — `installer.nsi` now sets MUI_ICON / MUI_UNICON from
an ICONFILE define that the release workflow passes as an absolute
path, so Setup.exe and Uninstall.exe carry the owl too; Start-menu
and desktop shortcuts already point at the exe, whose embedded
icon is now the owl. Takes effect with the next release build —
already-installed copies keep the old icon until updated.

## 13. Mobile browser configs, desktop-only Studio, devnet key_switch registration (2026-12-06, v1.4.2)

Three follow-ups from the same evening:

1. **Circle browser on mobile.** The browser is an embedded webview
   (Android/iOS) over the loopback circle server. Android already
   allows the loopback HTTP traffic (`usesCleartextTraffic` was set);
   macOS release builds were missing the sandbox `network.server`
   entitlement the local server needs to accept connections — added
   to `macos/Runner/Release.entitlements` (DebugProfile already had
   it). Windows/Linux need no gate.
2. **Circle Studio is desktop-only.** Developer features do not
   belong on mobile: the Studio card now renders only on Windows /
   macOS / Linux. Mobile keeps the circle viewer and the circle
   browser.
3. **Devnet PVAC registration: canonical key_switch transaction.**
   The devnet node (v3) rejects the legacy `octra_registerPvacPubkey`
   RPC with "pvac pubkey registration must be submitted as a
   canonical key_switch transaction" (seen live on a real wallet).
   Registration now routes by PVAC profile, mirroring webcli:
   legacy (mainnet) keeps the RPC; extended (devnet) reads
   `octra_pvacMigrationStatus`, and for the direct route (no
   registered key, no encrypted balance) submits a signed
   `key_switch` tx to the wallet's own address — encrypted_data
   `{new_pubkey, aes_kat}` plus, when the node's proof_key policy
   is on, `owner_cipher` + `owner_proof` from the new native
   `key_switch_material` op (seeded encryption of 0 and its
   `pvac_prove_amount` bound proof, blind =
   sha256("octra:pvac:key_owner" || 0x00 || address); the wide
   scalar rule follows proof_math). Fee comes from
   `octra_recommendedFee("key_switch")`; message is
   `encryption key switch | new_key:<sha256(pubkey)[..16]>`.
   Accounts whose status requires the cipher-proof migration stop
   with a plain-language message — this build does not produce
   those proofs. Verified: host native build (both stacks) passes,
   the existing native smoke test stays green, the new op produces
   correctly prefixed owner material on the extended stack against
   the live-shaped inputs, `flutter analyze` clean, Dart tests pass.
   Not yet exercised: an actual devnet registration from the app
   (needs a wallet with devnet funds for the key_switch fee).

## 12. Circle browser + Circle Studio (2026-12-06, v1.4.2)

**Circle browser.** §11's viewer showed HTML as source; circles
now open as running apps. New `lib/circle_server.dart`: a local
HTTP server (127.0.0.1, per-session token on every route) that
mirrors webcli's model — `/oct/<id>/<path>` serves the circle's
resources through the node RPC (sealed resources decrypted before
serving; >2 MiB chunk-manifest assets reassembled), HTML gets the
bridge prelude injected (`window.OctraCircle`, the same postMessage
protocol as webcli's `circle_public_prelude.js`), `/view/<id>`
serves the host page with the bridge dispatcher, and the local API
subset apps call is implemented (`GET /api/circle/asset`,
`POST /api/program/call`, deploy/asset_plain posts). New
`lib/ui/circle_browser.dart` renders it in an in-app webview
(flutter_inappwebview; Linux falls back to the system browser,
which is also how webcli presents circles). Bridge scope in this
build: circle.context, circle.asset, program.info, program.view
(new `viewCircleProgram`, `octra_circleView` + signed Auth
fallback), program.call, wallet.info, wallet.balance,
object list/refs. Anything that signs goes through a native
confirmation dialog and a `circle_call` transaction (new
`callCircleProgram`, webcli's wire format) — a circle page never
sees a PIN or key material, and publish-style bridge methods are
refused with a pointer to Circle Studio.

**Circle Studio.** New `lib/ui/circle_studio.dart` (entry card on
the Circles page): create + publish a circle from the wallet.
Deploy mirrors webcli exactly — descriptor JSON from
`circleDeployBody`, circle id derived locally
(`deriveCircleId`: payload hash + owner/nonce seed, base58) so
the id is known before the `deploy_circle` transaction (0.2 OCT)
lands; the page polls circle_info until the node registers it,
then uploads each file: public via `circle_asset_put` (chunked
over 2 MiB with the `/.octra/chunks/` manifest layout), sealed
via `circle_asset_put_encrypted` with an on-device OCRS1
envelope (new `encryptSealedAsset`, the write side of §11's
decryptor; keyed digest, 16k padding class). Fees follow webcli's
size table (`circleAssetFeeOu`). Success screen hands the
oct:// address to the circle browser. Files are text-edited in
the page in this build (no binary file picker yet); sealed
uploads are capped at 2 MiB.

**Verification.** `flutter analyze` clean; `flutter test` green —
deploy body byte-shape, `deriveCircleId` against an independent
implementation of webcli's derivation (both profiles), and the
fee table. The circle server passed a 9-check live smoke test
against a public devnet node (178.63.189.154:8080 — a bootstrap
peer from lite_node's network.env, found while the devnet
gateway was 502ing): the archive circle's index.html served
with prelude + bridge injected and content intact, app.js
(103,646 bytes) served whole, token gate 403s, host page,
/api/circle/asset JSON and /bridge dispatch all verified. The
same node verified the §11 found-circle path end to end
(circle_info + the real 32,561-byte /index.html, resource key
matching). Not yet done: a live deploy from the app (needs the
founder's own wallet + 0.2 OCT devnet — the flow is byte-checked
against webcli but unexercised), webview rendering on a device,
and a live sealed_read circle fetch (still no sealed circle to
test against; crypto remains proven against webcli's own code).

## 15. The beta build-out (2026-12-06, v1.5.0-beta.1)

Everything from the app + OctraStudio audit that could be built
on verified ground, shipped as a beta on the `beta` branch:

- Passcode upgrade (upstream rules) with keypad/passcode lock
  modes; legacy PINs grandfathered (test/passcode_test.dart).
- Watch-only wallets with signing refused at the core signer,
  guarded sheets, hidden secret-bearing menu items, Home banner.
- Encrypted backup export/restore (vault KDF + AES-256-GCM
  envelope, mode 'backup').
- Developer Tools: program console, tx inspector, migration
  checker, node panel with endpoint health checks. Standalone
  program support in the core (compile/address/deploy/view/call)
  mirrors webcli /api/program/* and /api/contract/deploy;
  compile + address derivation verified live against a public
  devnet peer node before the UI was written.
- Circle bridge grows to 12 methods (circle.info,
  program.storage, wallet.address added).
- Activity alerts: incoming-payment detection on refresh with a
  per-wallet/network baseline; Home banner + History badge.
- Circle Studio publish confirmation is an itemized dry-run
  with cap checks (32 MiB / sealed 2 MiB) before signing.
- OctraStudio ships as a standalone desktop app
  (apps/octra_studio): Programs IDE (node-compiled AML, the
  official templates, project save/load), Circle Manager
  (existing circles, binary uploads via file picker, dry-run
  replaces), Dev Tools, and the full wallet — one vault shared
  with the wallet app. Release workflow gains three studio jobs
  and publishes both apps in one (pre)release.

Consciously not in this beta, with reasons recorded in the
audit doc §F: cipher-proof PVAC migration (needs cross-stack
proof operations; the app still detects the route and stops
cleanly), the deep circle-bridge surface (object state
machines / member ops), iOS release, system push notifications
(in-app alerts instead), per-token prices (no price source
exists on Octra today), and a public devnet faucet link (none
exists).

## 16. The studio completion + agent layer (2026-12-07, v1.5.0-beta.2)

OctraStudio completed on the beta branch: VS Code-style workbench
(simplified per the design direction — Inspector hidden until
compile), editor upgrades (find/replace, go-to-line, zoom, Tab
indent, auto-indent, bracket pairs), Chain Tools with bridge in
both directions (bridge-back calldata + burn tracking in the
wallet core), Privacy and Documentation tabs, program verify +
storage in the Inspector, and the AI layer: Studio Bridge API,
built-in chat with agent mode, the 22-tool agent engine with
approval gates and trust modes, and the Tailscale Muse
connection. Wallet 1.5.0-beta.2+15, Studio 1.1.0-beta+2.
Verified by flutter analyze on both packages; the release run is
the full-build check.

## 17. The grey-box editor (2026-12-07, v1.5.0-beta.3)

Reported live from the beta.2 build: the code editor and the
AI settings form rendered as solid grey boxes and took no
input. Root cause proven by a widget test in the app's real
context: the app root is a CupertinoApp, which provides no
MaterialLocalizations, so every Material TextField threw
while building ("No MaterialLocalizations found") and release
builds draw a thrown subtree as a grey box. Fix:
flutter_localizations delegates on the CupertinoApp, an
IdeMaterialRoot (dark Material theme + Material ancestor +
ScaffoldMessenger) wrapping the IDE shell, and an explicitly
unfilled editor field. Regression tests
(test/material_root_test.dart) pump the editor and a
settings-style form in the exact production context. The same
release carries the 31-tool agent (section 16's follow-up:
circles end to end). Also diagnosed live the same day: the
devnet gateway devnet.octrascan.io returns 502 — compiles
fail with "node unavailable" until the endpoint is switched
to a peer in Developer Tools → Node (78.47.214.204 verified
compiling through the node). Second live bug fixed in the
same release: opening a circle on Windows died with Edge's
"couldn't create the data directory" — WebView2's default
profile folder sits next to the exe, inside Program Files,
which is read-only. The circle browser now creates its
WebView2 environment once with a per-user data folder under
LOCALAPPDATA\OctraWallet\WebView2 (lib/ui/circle_browser.dart;
other platforms keep the plugin default).

## 18. The UI consistency pass (2026-12-07, v1.5.0-beta.4)

Reported from the live beta: the Studio's Wallet tab (and, on
audit, Developer Tools, Circle Studio and Circle Manager)
were the phone wallet's Cupertino/Brand pages embedded in the
desktop workbench — "shitty UI, not matching". All four are
now native IDE surfaces with feature parity: Wallet tab
(cb37b7b4), Circle Manager restyled in place (3f4fbb7c),
DevToolsTab + CircleStudioTab (0b1f0dc9; Circle Studio also
gained binary file picking with correct content types). The
wallet-package pages remain for the mobile app. The vault
lock/setup flow before the IDE loads stays wallet-styled by
design (shared vault).

## 19. Circle browser isolation + read consent (2026-12-09)

Wave-2 security audit findings W2-2 (Medium) and W2-5 (Low),
fixed in the wallet package (the Studio shares this webview):
- W2-2: circle pages are served with a webcli-equivalent CSP;
  the host iframe is sandboxed WITHOUT allow-same-origin, so
  circle script runs on an opaque origin and the token-checked
  postMessage protocol is the only bridge path; host-page
  substitutions are context-escaped (JS-string vs HTML
  attribute) and paths percent-encoded per segment; circle
  ids are validated (^oct[1-9A-HJ-NP-Za-km-z]{44}$) at the
  server routes, viewUrl, page init and oct:// navigation;
  shouldOverrideUrlLoading allows only the local server
  origin (external links get a native leave-dialog / system
  browser); bridge handlers are registered only while a
  local circle page is loaded.
- W2-5: bridge reads are gated per circle+scope for the
  browser session, mirroring webcli's ensureBridgeGrant
  (wallet.info / wallet.balance / circle.info / program.read /
  circle.read); denial returns webcli's refusal and no data.
  program.call keeps its per-call native confirmation;
  signing paths unchanged.
Verified: analyze clean (wallet + studio), studio tests 4/4,
headless CircleServer probe 18/18 (sandbox/CSP present, a
hostile path cannot inject markup, invalid ids 400). Not
device-verified: platform WebView sandbox/handler-removal
behavior rests on code + the navigation lockdown backstop.

## 20. Bridge lock recipient: EIP-55 checksum enforcement (2026-12-09)

Wave-3 audit item R-1 (low / hardening): both clients accepted
any `0x` + 40-hex string as the bridge lock recipient, so a
single-character typo in an all-lowercase or all-uppercase
address — spellings that carry no checksum — would lock OCT
whose wOCT only the mistyped address could ever claim.
- New `lib/utils/eth_address.dart`: pure-Dart Keccak-256 (no
  Dart dependency ships Keccak; the native PVAC core's is not
  exposed) plus EIP-55 `checkEthRecipient` /
  `toChecksumAddress`. Pinned by `test/eth_address_test.dart`
  against the canonical Keccak digests and the official EIP-55
  test vectors.
- `WalletController.bridgeLockToEth` hard-blocks a mixed-case
  recipient whose checksum fails ("This address has an invalid
  checksum — a character is likely wrong. Sending here could
  lock your OCT permanently.") — in the controller, so the
  Exchange card, Studio Chain Tools and the agent tools are
  all covered.
- The Exchange bridge card additionally warns once before
  proceeding when the recipient is un-checksummed (single-case),
  explaining the risk and offering the checksummed spelling of
  the same address as the default action.
- The website bridge page got the same validation
  (octrawallet-landing: `app/bridge/ethAddress.ts` + the
  EthWallet claim-recipient gate + a checksum-aware
  `isEthAddress`).
Verified: flutter analyze clean, eth_address tests pass
(Keccak + EIP-55 vectors). Not device-verified: the warning
dialog's presentation rests on code.

## 21. Circle asset fee: 2 MiB boundary + chunk size (2026-12-10)

Wave-6 live test against the deployed devnet build (side
finding, lab/wave6-devnet.md test 2): a circle asset put of
exactly 2 MiB (2,097,152 bytes) was rejected at admission with
code 113, "fee too low (min: 320000)" — the node's 160,000 ou
tier is strict (< 2 MiB), while our fee table (mirroring
webcli) priced <= 2 MiB at 160,000. Worse, the chunked-upload
path split chunks at exactly 2 MiB, so every full chunk of a
> 2 MiB file was underpriced and the first chunk put was
rejected.
- `WalletController.circleAssetFeeOu`: the 2 MiB boundary is
  now `<` — 2,097,151 B -> 160,000 ou; 2,097,152 B -> 320,000
  ou, matching the deployed node. The other tier boundaries
  keep webcli's `<=`: every recorded live put sat strictly
  inside its tier (12,345 B at 10,000 ou; hosting-run files
  <= 920 KB at their table tiers), so no evidence contradicts
  them; only the evidence-contradicted boundary changed.
- New `WalletController.circleAssetChunkBytes` = 2 MiB -
  64 KiB (2,031,616): `putCircleAsset` now splits chunks at
  this size, so a full chunk prices at the intended 160,000
  ou tier. The manifest/chunk protocol is unchanged — the
  manifest records each chunk's path/size/sha256 and readers
  concatenate in manifest order, so chunk boundaries are the
  uploader's choice. Studio's dry-run fee estimate counts
  chunks with the same constant.
- Pinned by test/circle_id_test.dart: fees at 2 MiB-1 /
  2 MiB / 2 MiB+1 and chunk-size < 2 MiB at the 160,000 tier.
Verified: flutter analyze clean (wallet + studio), fee/chunk
tests pass. Not live-verified: no > 2 MiB upload has been run
against devnet with the new chunk size yet (the wave-6 probe
itself re-put its chunk 0 at the node's 320,000 minimum).

## 22. Rust core integration, slice 1: hash-verified chunks (2026-12-14)

The `octra-core` Rust crate (standalone repo
Xyntera/octra-core-rust @ 05cb3605) is vendored into `native/rust/`,
replacing the dormant 149-line pvac-rs FFI scaffold (pvac-rs source
does not exist publicly; PVAC stays C++). See
`native/rust/VENDORED.md` for provenance and divergences — notably
the library builds as `liboctra_rust_core.*` so it cannot collide
with the C++ PVAC `liboctra_core.*` in jniLibs/bundles.
- Chunks only is wired: `lib/circle_server.dart` `_reassemble` now
  verifies chunk count, every chunk's size + SHA-256, total size
  and total SHA-256 before serving (security finding (c): the old
  length-only check passed a flipped-byte chunk under a
  correct-hash manifest — wave-6 case now rejected with a precise
  error, never partial output).
- Primary path: Rust core via FFI (`lib/native/octra_rust_core.dart`).
  Fallback: if the native library cannot load, the Dart
  implementation in `lib/utils/chunk_reassembly.dart` performs the
  SAME hash verification (package:crypto) and logs a warning — the
  security property does not depend on the native library loading.
  A native verification failure is final, never retried via fallback.
- Build wiring: `native/rust/build_{android,linux,macos,windows,
  ios}.sh`; Android Gradle task `buildOctraRustCore` (opt-in
  `-PoctraRustCore=true` locally; CI runs the script directly);
  Linux/Windows CMake (wallet + OctraStudio) bundles the library
  when present; release/desktop/mobile workflows build it beside
  the C++ core (macOS dylib copied into Frameworks + re-signed).
  Sealed/address/eip55 modules are in the crate but NOT wired —
  Dart call sites unchanged (next slices).
Verified locally: cargo test 20/20; host .so built; flutter
analyze clean; test/chunk_reassembly_test.dart 5/5 with the Rust
library loaded AND 5/5 with it forced absent (fallback parity),
incl. the wave-6 flipped-byte case through the Dart API.
NOT verified: CI builds per platform (this commit is [skip ci] per
standing discipline — CI verification is owed at the release pass,
especially the Windows MSYS2 cargo step and macOS bundle copy),
and on-device chunked-asset fetch. If a platform's library is
missing in a build, the Dart fallback keeps verification intact.

## 23. Rust core integration, slice 2: EIP-55 + address codec (2026-12-14)

EIP-55 and the address codec are wired to the Rust core behind
the existing Dart APIs; call sites (bridgeLockToEth, Exchange
card, agent tools via wallet core) are untouched. Crate
unchanged — every FFI symbol already existed.
- `checkEthRecipient`/`toChecksumAddress`
  (lib/utils/eth_address.dart): Rust primary, Dart fallback with
  identical classification semantics — the R-1 hard-block /
  warn / valid behaviour does not change by one case. Trimming
  happens in Dart first on both paths; inputs that cannot cross
  the C ABI without drift (NUL bytes, non-ASCII, interior
  whitespace — `isRustCoreSafeString`) always take the Dart path.
  Every address that could verify is printable ASCII.
- `base58Encode`/`octraAddressFromPubKey` (lib/address.dart):
  Rust primary, Dart fallback, quirks preserved (no leading-'1'
  padding, all-zero → '', empty input throws FormatException).
  New shared `isPlausibleOctraAddress` (trim + oct + 40..64,
  charset deliberately unverified) rewires the two call sites
  that already trimmed first (addWatchWallet, addContact) with
  identical behaviour; non-ASCII input takes the Dart path
  (byte vs UTF-16 length). Left unswapped, semantics differ:
  home.dart `_looksLikeOctraAddress` (no trim) and circles.dart
  `parseCircleId` (checks the post-`oct://`-strip value
  untrimmed). Base58 decode exists only in the binding + tests —
  the wallet has no Dart decoder call site.
- `isValidCircleId` (lib/circle_server.dart): Rust primary,
  regex fallback, identical accept/reject (W2-2 surface —
  differential table incl. 0/O/I/l, wrong length, trailing
  newline, NUL, non-ASCII).
- `WalletController.deriveCircleId`: Rust primary, Dart
  fallback. The Rust derivation is now cross-checked against a
  real on-chain deploy — source circle
  octB596DsJ5aBeKiQ3jmWKhq3pVqULc7jgVWfsEG76uPQLJ reproduced
  from owner + nonce 4 + descriptor body — closing the spike's
  "verified vs transcription only" gap. NUL-containing inputs
  take the Dart path.
- A stale library missing any expected symbol fails the whole
  load (all lookups in the constructor), so no surface can
  half-wire; fallback logging is once per surface per process.
Verified locally: cargo test 20/20 (crate unchanged); flutter
analyze clean (wallet + Studio); flutter test 34/34 with the
Rust library loaded AND 34/34 without it — new
test/rust_core_slice2_test.dart differential-tests both paths
(official EIP-55 vectors, classification table, base58 quirks +
200 random encodings + decode round-trips, circle-id table,
plausible-address table, on-chain deriveCircleId vector + 100
randomized derivations). Studio tests 4/4.
NOT verified: CI builds per platform (still owed at the release
pass, as §22) and on-device behaviour. Sealed module remains
unwired (next slice).

## 24. Rust core integration, slice 3: sealed-circle crypto (2026-12-14)

Sealed resource-key derivation, seal and unseal
(lib/utils/circle_sealed.dart) run in the Rust core when it
loads; Dart implementations remain the fallback with identical
semantics and plain-language error messages. Call sites
(wallet.dart sealed fetch/put) untouched. PBKDF2-120k is the
hot path (~29 ms native vs ~800 ms pure Dart); the Rust path
re-derives per call (the read-key cache stays Dart-side).
- circleResourceKey: path pre-normalized in Dart so trimming
  semantics are Dart's on both paths.
- decryptSealedAsset: metadata validated in Dart first
  (identical incomplete-metadata throw); ciphertext base64 is
  decoded in Dart (identical decoder FormatException) and
  canonically re-encoded for the stricter Rust decoder. Native
  failures map to FormatException with the same messages.
- encryptSealedAsset: Rust seal primary; digest deterministic
  and identical across paths; envelope lengths identical.
- NUL-containing circle/key/passphrase inputs always take the
  Dart path (C ABI truncation guard).
- deriveSealedReadKeyBytes / sealedDigestSalt /
  normalizeCircleResourcePath / isTextContentType stay Dart —
  no external call site needs them native.
- Crate change (mirrored in the local octra-core-rust copy;
  upstream sync commit pending Abdurahman's push approval):
  added test-only FFI octra_core_sealed_seal_with_nonce_and_
  padding so byte-compatibility is provable through the Dart
  API. Production seal stays random-nonce. See
  native/rust/VENDORED.md.
Verified locally: cargo test 20/20 both crate copies; flutter
analyze clean (wallet + Studio); flutter test 40/40 with the
Rust library loaded AND 40/40 without — new
test/rust_core_slice3_test.dart: resource-key parity,
fixed-nonce envelope byte-identical to an independent Dart
construction, cross-decrypt both directions (5 size/padding
cases), identical failure behaviour (wrong passphrase, tamper,
bad magic, incomplete metadata, integrity, bad base64), plain
SHA-256 and unescaped-DEL digest acceptance on both paths.
NOT verified: CI builds per platform (owed at release pass)
and on-device sealed circle open.

## 25. Rust core integration, slice 4: vault crypto (2026-12-14)

The most sensitive slice: deriveVaultKeyFromPin /
encryptTextWithKey / decryptTextWithKey (lib/utils/vault.dart)
run in the Rust core when it loads. Byte-compatibility with
existing user vaults was proven BEFORE wiring: known-answer
fixtures generated by running the real Dart code (pin/salt/
nonce -> derived key hex, fixed-nonce blob base64, unicode-PIN
key) are pinned in the crate's tests/vault_vectors.rs — Rust
derive matches, fixed-nonce encrypt is byte-identical, Dart
blobs decrypt in Rust. New crate module src/vault.rs + FFI
(octra_core_vault_derive_key/encrypt/decrypt), mirrored in the
local octra-core-rust copy; upstream sync pending Abdurahman's
push approval. Envelope format unchanged ({version, mode,
blob, salt?}, blob = base64(nonce||ct||tag)); call sites
(unlock, rekey, PIN verifier, encrypted backup) untouched.
Never-lock-out guards, runtime-enforced:
- Every Rust-produced blob is verified by Dart-decrypting it
  before encryptTextWithKey returns; mismatch/failure falls
  through to the Dart encrypt. A Rust encrypt bug cannot
  persist an unopenable vault.
- A Rust decrypt failure falls through to the Dart decrypt,
  whose result/error is authoritative (identical StateError /
  FormatException / auth-error behaviour, incl. pre-checks).
- Non-32-byte keys and NUL-containing PINs always take the
  Dart path.
Verified locally: cargo test 23/23 both crate copies (incl. 3
vault fixture tests); flutter analyze clean (wallet + Studio);
flutter test 46/46 with the Rust library loaded AND 46/46
without — new test/rust_core_slice4_test.dart: fixture key/
blob reproduction both paths, envelope written by one path
opens on the other (unlock-style derive from envelope salt),
failure parity (wrong key, tamper, truncated, bad base64),
empty/unicode/100k plaintext round-trips cross-path.
NOT verified: CI builds per platform (owed at release pass)
and on-device unlock with a real pre-existing vault.

## 26. Rust core integration, slice 5: tx-building helpers (2026-12-14)

Amount parsing (_parseUnits), bridge-back approve/burn
calldata, circle asset fee table, program deploy base fee and
the circle deploy descriptor body run in the Rust core when it
loads (new crate module src/tx.rs + FFI, mirrored in the local
octra-core-rust copy; upstream sync pending). Dart
implementations remain the fallback; call sites untouched.
Byte-critical surfaces, quirks preserved exactly:
- _parseUnits strips every non-digit ('1,000.5' and '1e3' parse
  as amounts), truncates excess fraction digits, rejects
  leading '-' and multiple '.', zero renders '0'. This feeds
  every send/swap/bridge amount. Pinned by Dart-generated
  fixtures in the crate's tx_vectors tests.
- Bridge calldata byte-identical, incl. Dart's 64-bit int
  overflow guard (raw > i64 max is a bad amount). Non-ASCII
  burn recipients always take the Dart path (Dart encodes
  UTF-16 code units, Rust UTF-8 bytes; identical for ASCII).
- Fee table incl. the wave-6 strict 2 MiB boundary; deploy
  body byte-identical (hashed into the circle id).
Assessed and left Dart: _canonicalTxJson (signing payload
assembly) — Dart double formatting of the timestamp is the
risk, Rust assembly would gain nothing; Ed25519 signing and
HD derivation are later slices (need dalek + fixture proof).
Verified locally: cargo test 26/26 both crate copies; flutter
analyze clean (wallet + Studio), Studio tests 4/4; flutter
test 51/51 with the Rust library loaded and 51/51 without
(one transient single-test failure in a no-lib run under
parallel PBKDF2 load, green on re-runs; slice 3/4 test files
now carry explicit 3-minute timeouts). New
test/rust_core_slice5_test.dart differential-tests calldata,
the parseUnits quirk table, fees and deploy body both paths.
NOT verified: CI builds per platform (owed at release pass),
on-device bridge-back with Rust-built calldata.

## 27. Rust core integration, slice 6: HD derivation (2026-12-14)

SLIP-0010-style Ed25519 derivation (lib/utils/derivation.dart:
deriveMasterKey / deriveChildKeyEd25519 / derivePath /
deriveForNetwork) runs in the Rust core when it loads; Dart
implementations remain the fallback; the three wallet.dart
call sites untouched. New crate module src/derivation.rs +
FFI, mirrored in the local octra-core-rust copy; upstream sync
pending. New dependency ed25519-dalek =2.2.0 (default-features
off, std only) for the non-hardened child's public-key
derivation — the crate's first new dep since vendoring;
library grows ~528 KB -> ~599 KB (Linux .so).
Byte-compatibility is existential (a different derived key is
a different wallet): pinned by Dart-generated fixtures in the
crate's derivation_vectors tests (master, hardened child,
non-hardened child, deriveForNetwork default/custom/32-byte
seed) and differential tests both paths incl. 20 randomized
seeds/parameter sets. Parameter ranges guarded for Dart
parity (path indices u32, network params 0..2^31-1); anything
outside takes the Dart path. On any native failure the Dart
path runs — never a guessed key.
Verified locally: cargo test 27/27 both crate copies; flutter
analyze clean (wallet + Studio), Studio tests 4/4; flutter
test 54/54 with the Rust library loaded and 54/54 without.
NOT verified: CI builds per platform with the new dependency
(owed at release pass — dalek pulls curve25519-dalek etc.,
all pure Rust, no build scripts beyond cfg), on-device
mnemonic import deriving through Rust.

## 28. Rust core integration, slice 7: Ed25519 signing (2026-12-14)

Ed25519 public-key derivation and signing run in the Rust core
(ed25519-dalek, added slice 6) when it loads; the Dart
cryptography package is the fallback. New crate module
src/ed25519.rs + FFI, mirrored in the local octra-core-rust
copy; upstream sync pending. New Dart helper
lib/utils/ed25519.dart (ed25519PublicKey / ed25519Sign) is now
the single entry point; rewired: signer.dart signTx,
wallet.dart _deriveAddressFromPrivateKey /
_walletPublicKeyBase64 / _signMessageBase64 and the three
inline derivations (import + HD account workers),
crypto.dart deriveSharedSecretForClaim. No Ed25519() call
sites remain outside the helper and derivation.dart's Dart
fallback. RFC 8032 signatures are deterministic, so both
paths are byte-identical — pinned by Dart-generated fixtures
in the crate's ed25519_vectors tests and differential tests
(25 random seeds/messages, empty message, bad-seed-length
ArgumentError preserved by routing non-32-byte seeds to Dart).
Assessed and left Dart: lib/utils/crypto.dart client-balance
crypto (encrypt/decryptClientBalance, decryptPrivateAmount)
has no call sites — dead legacy code, not wired;
_canonicalTxJson (slice 5 note); RPC/networking and UI per
the spike ranking; PVAC stays C++.
Verified locally: cargo test 28/28 vendored crate; flutter
analyze clean (wallet + Studio), Studio tests 4/4; flutter
test 58/58 with the Rust library loaded and 58/58 without.
NOT verified: CI builds per platform (owed at release pass),
on-device signing of a real transaction through Rust.

## 29. v1.5.0-beta.5 release cut (2026-12-16)

Wallet 1.5.0-beta.5+18, OctraStudio 1.1.0-beta.4+5. Ships
sections 19-28: W2-2/W2-5 circle-browser hardening, R-1
EIP-55 recipient checks, the chunk-fee boundary fix, and
Rust core slices 1-7 (chunks, EIP-55/address, sealed,
vault, tx helpers, HD derivation, Ed25519 signing), plus
the CI pre-flight patch (3f2e94af: Windows Rust PATH fix,
bundled-library assertions). This is the first Actions run
of the per-platform Rust build steps; results recorded in
the release run. Release notes in
docs/release-notes-v1.5.0-beta.5.md. Supersedes the
beta.4 install/test.

## 30. Circle bridge expansion: read-only runtime wave (2026-12-16)

Inventory vs upstream webcli a9a6ce6: upstream advertises 75
bridge methods; this build answered 12 (10 upstream + local
circle.info / wallet.address). This wave adds 23 read-only
methods — 22 circle-runtime reads (sealed slot/state ciphertext,
slot/state policy + descriptor, balance/register cells, bindings
and workflows, object detail/member/summary/members,
transport/hfhe/key policy, outbox intent/claim/status, ingress
packet) plus wallet.keys — for 35 answered methods (33 upstream
+ 2 local). New pure spec table lib/utils/circle_bridge_policy.dart
mirrors webcli's method names, grant scopes (circle.read /
circle.policy.read / wallet.keys), consent wording,
required-field error shapes, node RPC names and signed-read
op/subject framing. WalletController.fetchCircleBridgeRead tries
the public RPC first, then the wallet-signed Auth variant on
refusal (never for watch-only wallets). Payloads are validated
before the consent prompt; circle_id/address target overrides
are denied (page pinned to its opened circle). wallet.keys
returns address + Ed25519 public key + stealth view *public*
key only; the native derive op's view private key is dropped in
the controller and never crosses the bridge. Grants are now
bound to the active wallet address and expire after five
minutes, mirroring webcli's grant key + TTL (previously
session-long and wallet-agnostic).
Deferred with reasons (43 incl. program.abi, which upstream
itself disables): all signed writes (circle.deploy,
circle.asset_plain, wallet.send, compute.request, *.put,
object.* writes, key.grant/extend/revoke/erase, outbox.open,
ingress.commit, relay.claim/cancel) — each needs per-call native
confirmation UX at least as strong as program.call, not a
grant-cached session approval, and is a separate design pass;
the FHE surface (fhe.decrypt is plaintext disclosure; the rest
need CPU/confirmation design — upstream grant-caches most, which
we will not copy); the relay membrane (no equivalent local
service in this app).
Verified locally: flutter analyze clean (wallet), new
test/circle_bridge_policy_test.dart 7/7 (scope grouping,
deferred methods acquire no read scope, required-field errors,
target-override denial, params/subject framing, grant text).
NOT verified: live node responses for the new reads (no circle
exercising them on devnet yet), on-device grant dialogs.

## 31. OctraStudio saved transaction queue (2026-12-16)

The Transactions panel placeholder is now a persisted queue
(apps/octra_studio/lib/ide/tx_queue.dart, JSON at
~/.octra-studio-tx-queue.json, write-then-rename, capped at 100
entries with sent dropped first; corrupt files load as empty).
Entries store public deploy material only (bytecode, deploy
payload, params, project, network, wallet address) — no keys,
PINs or signed payloads, so nothing can broadcast itself after
a restart. Failed deploy broadcasts land in the queue
automatically (status failed, attempts, error); "Queue current
deploy" saves a compile without signing. Retry requires the
shell's native confirmation, re-signs fresh, and refuses when
the active network or wallet differs from queue time (a
devnet-queued deploy cannot land on mainnet after a toggle
flip). Panel shows status/attempts/error/result with Retry,
Remove and Clear-sent; tab badge counts waiting entries.
Queue load is idempotent and awaited by every mutation, so a
late load cannot overwrite entries added meanwhile.
Verified locally: Studio analyze clean, Studio tests 10/10
(new tx_queue_test.dart 6/6: disk round-trip/restart, corrupt
file, no-key-material fields, trim cap, queueDeploy capture +
persistence, clear-sent). NOT verified: on-device retry against
a live node (rides Abdurahman's Studio install).

## 32. OctraStudio live compile diagnostics (2026-12-16)

AML edits now schedule a debounced (900 ms) node compile
(octra_compileAml / octra_compileAmlMulti, same RPCs as manual
Compile). Results are generation-guarded — a slow compile of an
older snapshot can never overwrite diagnostics for newer text —
and manual Compile cancels any pending live run and syncs the
same diagnostic list. Node error text is parsed by
lib/ide/diagnostics.dart (file:line:col, line/column and paren
forms; multi-line errors keep every line; unlocated messages
stay unlocated rather than guessing). Diagnostics render as
red gutter markers + red line numbers in the editor and as
click-to-line rows in Problems (badge/status counts include
them). Transport failures degrade gracefully: diagnostics go
offline/stale (last real diagnostics kept, labelled stale, one
log line), editing is never blocked, and the next edit retries.
Live compiles do not overwrite compileResult — the deploy
artifact only changes on an explicit Compile.
Verified locally: Studio analyze clean, Studio tests 20/20
(new diagnostics_test.dart 10/10: parser forms, offline
classification, debounce-on-edit, clean-clears, offline-keeps-
stale, stale-generation discard). NOT verified: the deployed
node's exact error-text shapes (parser is defensive across
forms) and on-device gutter rendering.

## 33. OctraStudio split editors (2026-12-16)

Side-by-side editor groups: a second tab group beside the
primary with its own tab bar, draggable divider (ratio clamped
0.2–0.8), and focus switching by click, Ctrl+1/Ctrl+2;
Ctrl+\, the tab-bar split button, the Explorer row split icon,
the View menu and the command palette open the current tab or
file in the split. Opens route to the focused group while the
split is visible; the focused group's active tab carries the
accent marker, the other group's is muted. The same file can
live in both groups — both views share one AmlController, so
edits stay in sync. Closing the last split tab collapses the
split; Close Split merges its tabs back into the primary group
deduplicated, keeping the focused tab active. Deleting a file
removes it from both groups. Layout (split tabs, active tab,
focused group, ratio) persists in the project JSON and restores
on open, dropping file tabs that no longer exist and unknown
special-tab ids; garbage state collapses to the primary group.
Verified locally: Studio analyze clean, Studio tests 31/31
(new split_editors_test.dart 11/11: create/focus, open routing,
shared editor, collapse on last close, merge dedupe, ratio
clamp, delete from both, JSON round-trip, restore filtering).
NOT verified: on-device rendering/drag feel (rides
Abdurahman's Studio install).

## 34. OctraStudio settings, keybindings, themes (2026-12-16)

Settings surface (activity-bar gear, palette, quick open):
Appearance theme cards with live mini-previews, editor font
size / tab size (2/4/8) / word wrap / auto-save, and a
read-only keybindings reference (rebinding deferred: bindings
are hardcoded in the shell/editor key handlers and need a
keymap layer). Themes: Octra Dark (the original palette,
unchanged values, still the default), Octra Navy, Octra Light
(syntax colors darkened for white). Ide colors now delegate to
the active IdePalette, so a switch recolors shell, editor
(incl. AML syntax), tabs and Material foundation on rebuild;
headings/active labels read Ide.bright (white on dark, near-
black on light) while on-color icons/badges/status bar stay
white. The pre-IDE vault flow keeps the wallet look by design.
Preferences persist under the `ide` key of
~/.octra-studio.json; both writers (AI settings, IDE settings)
merge instead of clobbering, and the theme loads synchronously
so there is no dark flash. Editor: font size is the zoom base
(Ctrl+0 resets to it), tab size drives Tab/dedent/auto-indent,
word-wrap off scrolls sideways on a wide canvas (TextField has
no softWrap switch; lines beyond the canvas still wrap).
Auto-save writes the project 1.5 s after edits stop, only
after a first manual save/open — fresh templates never write
themselves to disk. Developer Tools activity icon is now a
construction glyph; the gear opens Settings.
Verified locally: Studio analyze clean, Studio tests 39/39
(new ide_settings_test.dart 8/8: defaults, validation/clamps,
merge-save preserving AI keys, corrupt-file defaults, dark
palette values pinned, theme switching, unknown-theme
fallback). NOT verified: on-device light-theme contrast pass
and wrap-off scroll feel (rides Abdurahman's Studio install).

## 35. OctraStudio FHE playground, read-only (2026-12-16)

New FHE Playground tab (activity bar, palette, quick open):
read-only exploration of the PVAC private layer. Node & profile
card: wallet PVAC profile vs node_status and
octra_runtimeVersion (method-not-answered on older builds is
reported as such — the profile-mismatch signal). Account
inspector for any address (empty = current wallet): public
balance/nonce, octra_pvacMigrationStatus (key/target/cipher
class, proof math, route, key_switch admission + reason),
registered PVAC public key (presence/size/prefix only), and
encrypted-cipher presence/size — the cipher is never decrypted
here. Your-private-balance card shows the wallet core's locally
decrypted balance (masked when hide-balances is on) and PVAC
key state. Live recommended fees for encrypt/decrypt/
key_switch. Nothing signs or submits: encrypt/decrypt/private
send/key_switch stay in the Privacy tab's existing flows (the
playground links there), and cipher-proof migration remains
unimplemented — the inspector shows whether an account needs
it. Summarizers in lib/ide/fhe_inspect.dart are defensive
across node-build schema differences.
Verified locally: Studio analyze clean, wallet analyze clean,
Studio tests 45/45 (new fhe_inspect_test.dart 6/6). NOT
verified: live node responses in the panel and on-device
rendering (rides Abdurahman's Studio install; devnet PVAC lane
state unchanged by this read-only surface).

## 36. Circle bridge signed writes: asset_plain / deploy / wallet.send (2026-12-16)

Wave 3 of the bridge expansion (§30 deferred set). Implemented
the three signed writes with an existing WalletController API to
reuse — circle.asset_plain (putCircleAsset), circle.deploy
(deployCircle), wallet.send (send path) — for 38 answered bridge
methods (36 upstream + 2 local). Confirmation model, stricter
than upstream webcli (session grant layered under a per-call PIN
prompt): no read scope and no cached grant for any write; every
write is validated and frozen into a prepared value in
lib/utils/circle_bridge_policy.dart BEFORE the prompt, the native
dialog shows that exact value (requesting circle, signing
wallet, network, target/path/content-type/size/SHA-256/tx-count,
profile, or recipient — plus exact fee, amount and total debit,
with upstream's >5x-reference fee warning), and execution signs
the prepared value, never a re-read of page input. Denial throws
upstream's cancellation shape ('circle deploy cancelled',
'circle asset upload cancelled', 'wallet.send cancelled') and is
final for the call. Prompts serialize on the existing dialog
chain behind a bounded gate (4 pending; past that,
'wallet approval queue full'). Watch-only / no wallet is refused
before any prompt; the signing wallet is re-checked after the
dialog ('wallet session changed' aborts). program.call moved
onto the same model: watch-only pre-check, target-override
denial, amount/params validation, exact fee resolved before the
dialog and signed as shown.
Per method: asset_plain mirrors upstream preparePlainAsset
(canonical path, traversal/reserved /.octra/ refusal, strict
MIME, identity encoding, canonical base64, 32 MiB cap), target
pinned to the opened circle or a circle this browser session
created via circle.deploy (upstream bridgeCreatedCircleIds;
ours resets with the page), owner-checked against circle_info
for the opened circle, sealed targets refuse plain uploads
up front; fee total is exact table math including chunk +
manifest puts (manifest length computed from a same-shape
manifest; 2,306,867 B = 245,000 ou, the wave-7 live total).
putCircleAsset now returns its put tx hashes (callers may
ignore). deploy: public/sealed profile only, fixed 200,000 ou,
created id recorded only on success. wallet.send: strict
oct+44 recipient, message refused (upstream), amount parsed
exactly from decimal text (never a double — 1.005 OCT signs
1005000 ou, not the double-drifted 1004999) via new
sendTransactionExact; page-chosen fee bounded 1..10,000,000 ou
(upstream paymentTerms), else node-recommended.
Still deferred (40, documented in the policy table):
compute.request (signed quote, no compute controller API);
low-level runtime writes (*.put, object.* writes,
key.grant/extend/revoke/erase, outbox.open, ingress.commit,
relay.claim/cancel — no controller API; each needs its own
signed-payload design, not a grant); the FHE surface
(fhe.decrypt is plaintext disclosure — upstream itself throws
'circle plaintext disclosure disabled'; the rest have no
controller API and need CPU/confirmation design); the relay
membrane (no local service); program.abi (upstream disables).
Verified locally: wallet analyze clean, Studio analyze clean,
wallet tests 75/75 (circle_bridge_policy_test.dart 17/17: write
classification holds no read scope, gate bounds, target pinning,
traversal/reserved/MIME/body rejection, exact direct+chunked
fees, deploy profile, exact amount parsing, fee bounds/warning,
confirmation text carries every signed value), Studio tests
45/45. NOT verified: live node writes through the bridge (no
circle exercising them yet; devnet spend needs Abdurahman's
go), on-device confirmation dialogs.

## 37. OctraStudio agent + docs sync with today's surfaces (2026-12-16)

Wave 4: the agent layer and in-app docs predated everything
shipped today (§30–§36). Agent tools 31 → 40. New AUTO (reads):
tx_queue_list (entries without payload material — no bytecode
crosses to the agent), diagnostics_status (diagnostics +
running/offline/stale), fhe_inspect (the FHE Playground's
read-only data: wallet profile vs node runtime, account
key/cipher class, key_switch admission, PVAC key + cipher
presence, live fees; cipher never decrypted), bridge_status
(answered surface from the policy table: grant-free reads,
consent reads + scopes, confirmed writes, deferred set; live
grants stay in the circle-browser session and are not exposed),
settings_get. New ASK: tx_queue_retry (re-signs fresh; network/
wallet mismatch refusal in retryQueuedTx still applies after
approval), tx_queue_remove, tx_queue_clear_sent, settings_set
(persistent user preferences incl. auto-save, so it asks;
validates everything before mutating anything — a rejected call
never half-applies; persists through the shell's apply path).
open_view now knows settings + fhe-playground. Denial shape
unchanged ("denied… Do not retry it unchanged"). The answered
bridge surface is now data in lib/utils/circle_bridge_policy.dart
(circleBridgeGrantFreeMethods / circleBridgeLocalReadMethods /
circleBridgeAnsweredMethods) so status surfaces cannot drift
from the dispatcher; tests pin 38 answered, disjoint from the
40 deferred, writes + grant-free holding no read scope.
In-app Docs 8 → 9 pages: new Workbench page (split editors,
live diagnostics, settings/themes/keybindings, saved tx queue);
Circles page now documents the 38-method bridge in plain
language (consent reads, per-call write confirmation, watch-only
refusal, deferred set); Privacy page gains the FHE Playground
and drops the stale "~1 OCT" fee claim for live-fee wording;
AML page points at live diagnostics; AI page + Agent guide
updated to 40 tools with AUTO/ASK lists and new example prompts;
shortcuts gain Ctrl+\ and Ctrl+1/Ctrl+2; Getting started drops
the stale "private transfers active on devnet" claim.
Verified locally: wallet analyze clean, Studio analyze clean,
wallet tests 76/76 (policy 18/18), Studio tests 54/54 (new
agent_tools_test.dart 9/9: catalog/classification, queue
list/retry-refusal/remove/clear + persistence, denial shape,
diagnostics, bridge status, settings validate-before-apply,
open_view). NOT verified: fhe_inspect against a live node
(read paths mirror the FHE Playground tab), on-device approval
cards for the new ASK tools and docs rendering (rides
Abdurahman's Studio install).

## 38. PVAC profile routing by node capability (2026-12-16)

Mainnet upgraded to the v3.0.0 node generation (runtime profile
16, activation epoch 2,632,742), so the network-name hardcode
(devnet extended / mainnet legacy) was wrong where it mattered:
mainnet registration still took the legacy
`octra_registerPvacPubkey` RPC that v3 nodes refuse. The profile
now follows the connected node. New `lib/pvac_capability.dart`
(pure, unit-tested): `pvacCapabilityFromNode` selects extended vs
legacy from `octra_pvacMigrationStatus` first (proof_math wide +
target_key_class current; legacy target/narrow proof = legacy),
then `octra_runtimeVersion` (node generation ≥3 or consensus
profile ≥16 = extended, pre-3 = legacy), else the historical
network-name fallback. `WalletController.refreshPvacCapability`
probes runtime first, migration status only when runtime is
missing/inconclusive, caches per endpoint (node answers for the
session, fallback answers 60 s), and is awaited by refresh (before
the encrypted-balance decode), ensurePvacRegistered and the
stealth scan, and fired on init/network switch — so
`activePvacProfile`, the PvacWorker injection and every Studio
surface inherit the capability answer. Registration-cache keys
are profile-scoped so a profile flip cannot reuse a stale
"ready". Extended nodes register via the existing canonical
key_switch (`_submitPvacKeySwitch`); the legacy RPC remains only
for legacy nodes. Live read-only probes 2026-12-16 confirmed both
schemas (mainnet: key_switch_admitted/can_keyed_migrate; devnet:
can_v3_migrate/entitlement_*; both proof_math wide, target
current, route direct_key_switch; mainnet encrypt recommended
3,375 ou).

Two decision fixes inside the key_switch route. (1)
`can_key_switch` is no longer a gate: it reads false on mainnet
for a fresh empty account (key_switch_admitted false alongside
direct_key_switch) while devnet reads true for the same shape,
and webcli submits the empty key_switch without consulting it —
the old gate would have blocked every fresh mainnet registration.
The node stays final arbiter; its rejection surfaces verbatim.
(2) Legacy accounts get an honest guided stop instead of a raw
error or a bogus different-seed conflict: legacy key/cipher class
or a non-direct migration route sets pvacKeyState 'migration'
(Home card footer + menu label), shows plain-language guidance
(funds not lost, private features paused, migrate via the
official webcli, wallet picks the new key up after), and submits
nothing. Full cipher-proof migration parity is deliberately NOT
attempted here — follow-up decision for Abdurahman: port webcli's
cipher-proof/history migration into the wallet, or keep pointing
legacy accounts at webcli. Fee audit: UI fee displays already
read octra_recommendedFee dynamically; the offline fallback table
still carried the ~5 OCT era (encrypt/decrypt/stealth recommended
5.3–5.5M ou) and is now modest (3,000 min / 10,000 recommended,
key_switch explicit) so a fallback can be rejected but never
overcharge. No re-vendor (webcli upstream unchanged a9a6ce6);
dual-profile core routing untouched.
Verified locally: wallet analyze clean, Studio analyze clean,
wallet tests 94/94 (new pvac_capability_test.dart 18/18: both
live schema variants, extended/legacy/no-answer routing, guided
-stop triggers, fresh-mainnet can_key_switch=false allowance),
Studio tests 54/54. NOT verified: live mainnet key_switch
submission (state-changing mainnet calls are never made from
here; key_switch_admitted=false may mean the lane rejects or
drops it — first real registration is the proof), devnet
key_switch landing (PVAC lane liveness-dead since Dec 10, no
submission attempted), legacy-account guided stop against a real
legacy account (decision logic unit-tested only), on-device
profile display after the mainnet flip.

## 39. Circle bridge runtime writes: *.put / object.* / key.* / outbox / ingress / relay (2026-12-16)

Wave 5 of the bridge expansion (§30/§36 deferred set). The 23
low-level runtime writes are answered — sealed_slot.put,
sealed_state.put, slot_policy.put, state_policy.put,
state_descriptor.put, balance_cell.put, register_cell.put,
transport_policy.put, hfhe_policy.put, key_policy.put,
key.grant, key.extend, key.revoke, key.erase, outbox.open,
ingress.commit, relay.claim, relay.cancel and the five
object.* writes (policy.define, bind, member.attach,
member.detach, transition.apply) — for 61 answered bridge
methods (59 upstream + 2 local), 17 deferred. Semantics mirror
webcli a9a6ce6 exactly where they are safe to mirror: field
allowlists (unknown fields dropped, never signed),
required-field error shapes, op_types, object native method
names and params order (callTerms field typing, method/amount
override refusals), relay subject framing
(octra_circle_relay_claim/cancel|...), cell proof payload
incl. proof_receipt_hash over the sorted-key canonical dump,
and postWrite default fees (1000 policy/key/object, 3000
outbox/ingress/relay, asset table by ciphertext size) —
cross-checked read-only against devnet octra_recommendedFee
minimums 2026-12-16 (1000/3000/5000-smallest-tier, matching).
Confirmation model unchanged and absolute (§36): no read
scope, no cached grant; payload validated and frozen into a
BridgeRuntimeWrite in lib/utils/circle_bridge_policy.dart
BEFORE the prompt (page pinned to its opened circle — no
session-created exception for runtime writes); the native
dialog shows requesting circle, signing wallet, network,
method, target, op_type/native method, the full signed
message/params JSON (refused pre-prompt past a 64 KiB display
bound, never truncated), ciphertext length + SHA-256, relay
signature subject, key erase/revoke and outbox fee-budget
warnings, exact fee/total debit and the >5x-reference fee
warning; execution (WalletController.submitCircleRuntimeWrite)
signs the prepared value at the confirmed fee, relay subject
signed at execution with the re-checked wallet. Watch-only
refused before any prompt; denial throws upstream's
'<method> cancelled'; prompts serialize behind the bounded
gate (4 pending, then 'wallet approval queue full'). Result
shape mirrors upstream: {tx_hash} only.
Still deferred (17, documented in the policy table):
compute.request — answering safely needs the whole upstream
flow ported (signed intent digest framing, node-status /
validator-proof binding, up to six minutes of signed status
polling, receipt verification of the finished result against
the validator set proof; webcli
lib/resource_compute_intent.hpp ~1000 lines); returning an
unverified result would be weaker than upstream and the
submit/poll shapes cannot be validated read-only (no executor
to test against, submit is state-changing) — deferred until
that port can be verified, never grant-cached. The FHE
surface (fhe.decrypt is plaintext disclosure — upstream
itself throws; the rest need CPU/confirmation design), the
relay membrane (no local service) and program.abi (upstream
disables) stay deferred untouched.
Verified locally: wallet analyze clean, Studio analyze clean,
wallet tests 105/105 (circle_bridge_policy_test.dart 29/29: 23 writes
confirm per call + hold no read scope, answered 61 disjoint
from deferred 17, target pinning, exactly-one-ref, allowlist
copy/drop, canonical proof-receipt hash + mismatch refusal,
key lifecycle shapes, outbox budget/ingress shapes, relay
subject framing + reason allowlist, object params order +
override refusals, fee bounds/5x warning/display limit,
confirmation text carries every signed value), Studio tests 54/54
(agent bridge_status derives from the policy table; counts
pinned 61/17; Docs Circles page updated to 61 methods).
NOT verified: live node acceptance of the 23 writes (no
circle exercising them yet; no devnet write submitted, no
mainnet state-changing call made), on-device confirmation
dialogs, proof_receipt canonical-hash acceptance by the node
for receipts containing non-integer numbers.

## 40. v1.5.0-beta.6 release cut (2026-12-16)

Wallet 1.5.0-beta.6+19, OctraStudio 1.1.0-beta.5+6. Ships
sections 30-39: the Circle bridge expansion 12 -> 61 answered
methods (23 reads, 3 signed writes, 23 runtime writes, all
writes under per-call native confirmation with no grant
caching; 17 deferred documented), Studio saved tx queue, live
compile diagnostics, split editors, settings/keybindings/
themes, read-only FHE playground, agent tools 31 -> 40 with
9-page in-app docs, and PVAC profile routing by node
capability (mainnet v3.0.0 registers via canonical key_switch;
legacy accounts get the guided stop). Wallet tests 105/105,
Studio tests 54/54 at head (899bdfaa). Release notes in
docs/release-notes-v1.5.0-beta.6.md. Supersedes the beta.5
install/test. Honest limits carried into the notes: live
mainnet key_switch untested (first real registration is the
proof), devnet PVAC lane dead, bridge runtime writes not
live-verified against a node, on-device dialogs/rendering
ride Abdurahman's install.

## 41. PVAC glue plan item 1: byte-compat vector harness (2026-12-16)

Abdurahman tapped "Build the glue plan after beta.6" (feasibility
verdict: port the glue, not the FHE core). Item 1 is the Dec 5
tripwire automated: `native/cpp/pvac_vectors.py` pins the
deterministic surface of both vendored stacks to fixed-seed
vectors generated from the C++ core itself
(`native/cpp/vectors/vectors.json` + `vectors/corpus/cipher_v1..v5.bin`,
provenance + regeneration documented in the script header).
Pinned per profile: keygen pubkey SHA-256/length (anchors
reproduced: legacy 95f9e13083de12050b231f27…, extended
87ab83b3a63846db47f70d7a… for seed 0..31), aes_kat
38ef214f42fc92da82c20dc20374ad63, seeded-encrypt cipher hashes
(90046250 µOCT; legacy v2 42017 B, extended v3 42097 B),
encrypt_balance Pedersen commitment + cipher hash, view keypair.
Corpus: v2/v3 are the stacks' native seeded ciphers; v1 is
derived from v2 by stripping layer PC sections, v4/v5 from v3 by
stripping R_com/R_PC/PC (pvac_serialize.hpp read_layer version
rules), each decrypt-verified at generation. Behaviour pins:
legacy reads v1/v2 and errors on v3+; extended reads v3/v4/v5 and
*silently mis-decodes* v1/v2 (ok:true, field_hi != 0) — pinned
deliberately so an upstream fix (or further drift) fails loudly
and forces a deliberate pin update. Malformed ciphers (bad
magic/version, truncated, empty) must error on both stacks.
Wired as a test step after the smoke test in
flutter-native-mobile, flutter-desktop and release workflows (no
new Actions triggers; [skip ci] commits do not run it — it runs
at the next release pass). Verified locally: --generate and
check mode both green against the host build. Runtime is
minutes-scale (keygen + zero proof per profile); that is the
price of pinning the real surface, paid only in CI.

## 42. PVAC glue plan item 2: stealth + wrapper glue in Rust, OpenSSL/TweetNaCl dropped (2026-12-16)

Stealth shared-secret/AES-GCM wrapper moved off the C++ core:
new crate module `src/stealth.rs` (x25519-dalek + aes-gcm +
curve25519-dalek Edwards->Montgomery conversion) behind three
FFI calls (view keypair / send fields / scan-one, typed errors
-110 low-order peer key, -111 invalid recipient Ed25519 key),
Dart helper `lib/utils/stealth.dart` with a full Dart fallback
(cryptography X25519/AES-GCM, BigInt Edwards validation +
conversion) retained on every path, same pattern as slices
1-7. Byte-compat proven against C++-generated fixtures
(vendored stealth.hpp/crypto_utils.hpp/TweetNaCl compiled
standalone for fixed inputs; crate tests/stealth_vectors.rs
8/8, Dart test/stealth_glue_test.dart 12/12 incl. decrypting a
C++-produced enc_amount blob and Rust-vs-Dart random parity).
Wire formats unchanged: view keypair clamp(SHA-512(seed)),
shared = SHA-256(X25519), OCTRA_STEALTH_TAG_V1 /
OCTRA_CLAIM_SECRET_V1 / OCTRA_CLAIM_BIND_V1 domains,
enc_amount = nonce||AES-256-GCM(amount_le64||blinding)||tag.
Two fail-closed divergences from the old C++ glue, identical on
Rust and Dart paths: low-order peer keys rejected (extended
tree already did; legacy silently hashed the zero secret), and
recipient Ed25519 keys that are not valid Edwards points
rejected (OpenSSL BN conversion derived an unclaimable
Montgomery coordinate for any 32 bytes).
Wiring: PvacWorker/PvacOperations deriveViewKeypair and
stealthScanOutputs now run in the glue layer (same result/claim
shapes, scan skips untrusted non-matches); stealthPrepareSend
computes eph_pub/tag/claim_pub/enc_amount in Dart/Rust and
passes them to the C++ op, which validates shapes and does only
the PVAC delta cipher + proofs (bad recipient keys now fail
before minutes of range proofs). C++ ops derive_view_keypair /
stealth_scan_outputs removed (smoke test asserts refusal);
bridge version 0.3.0 -> 0.4.0; pvac_vectors.py no longer pins
view keys from C++ (pinned in the stealth fixtures instead).
OpenSSL/TweetNaCl sole-consumer check: PVAC trees contain no
openssl include; the only consumers were stealth.hpp (EVP
AES-GCM) and crypto_utils.hpp (BN conversion, plus unused
inline PBKDF2/HMAC/wallet helpers) via the wrapper, and
TweetNaCl via wrapper scalarmult/sign/hash. No plugin or
platform file references libcrypto. Removed from all six
platform build scripts, build_android_openssl.sh deleted,
workflow OpenSSL build/install steps removed (Android verify
step now asserts libcrypto.so absent and unlinked). Host build
verified: ldd shows no libcrypto, liboctra_core.so
1,781,312 -> 1,466,392 bytes; smoke test green. APK delta
estimate (no APK built): -4.9 MB libcrypto.so (arm64, per
beta.5 measurement) plus TweetNaCl/randombytes objects leaving
liboctra_core.so, partly offset by x25519/curve25519 code
joining liboctra_rust_core.so (host release 653,032 bytes
total). Vendored stealth.hpp/crypto_utils.hpp/tweetnacl files
stay in the vendor trees (upstream sync surface) but are no
longer compiled. Verified: cargo test all suites green,
wallet 117/117 (105 + 12 stealth) with Rust loaded, Studio
54/54, analyze clean both. NOT verified: per-platform native
builds (Android/iOS/macOS/Windows scripts edited, only host
built locally; CI at next release pass is the proof), live
stealth send/scan against a node (devnet PVAC lane dead,
mainnet state-testing off-limits), on-device.

## 43. PVAC glue plan item 3: pvac_ser parser/validator gate in Rust (2026-12-16)

Read-only serialization parser in the Rust crate
(`src/pvac_ser.rs`, no FHE math; C++ still does all crypto):
full pvac_ser v1-v5 cipher parse mirroring the extended
pvac_serialize.hpp reader (slot/cell limits, layer layouts per
version, canonical Fp, Ristretto PC/R_PC validity, bitvec
bounds, structure rules, trailing bytes), pubkey parse raw or
compress-packed (faithful pvac_compress range-decoder unpack
port with the C++ size/ratio guards; dimensions, H widths,
UBK permutation pair, circuit-PRF profile), typed errors
throughout (FFI -120..-126), and byte-identical
re-serialization. The headline error is WrongProfileVersion:
legacy accepts v1/v2, extended v3-v5, so a legacy cipher can
no longer reach the extended stack that silently mis-decodes
it (Dec 5), nor an extended cipher the legacy stack.
Dart helper `lib/utils/pvac_ser.dart` with a full Dart fallback
parser for ciphers and raw pubkeys; documented fallback
shallowness: Ristretto point validity and compress-packed
pubkey unpack are Rust-side only (C++ still rejects downstream;
packed keys get header/declared-size checks in Dart).
Gate wiring (audit of chain PVAC read sites):
_fetchEncryptedBalance validates the RPC cipher for the active
profile before fhe_decrypt; _fetchEncryptedCipher validates
both return paths (cipher becomes current_cipher for
decrypt/stealth proofs); PvacWorker decryptBalance and
stealthPrepareSend re-validate currentCipher against the
worker profile (defense in depth); the registration flow
structurally validates a differing remote pvac_pubkey and
reports "registered key is malformed" instead of a seed
conflict (any version accepted — legacy keys legitimately
exist on extended nodes mid-migration). Stealth outputs were
already shape-checked in the scan loop (item 2); proofs are
only ever produced locally, never parsed from chain, so they
are out of scope.
Verified: corpus v1-v5 parse + byte-identical round-trip and
profile-gate matrix in crate tests (5/5, fixtures copied from
native/cpp/vectors/corpus with hash pinning in the Dart test),
malformed corpus rejected typed on both paths (bad
magic/version/tag, truncated, trailing, invalid Ristretto
point, slot limits, bad UBK permutation, bad circuit profile,
compressed guards), synthetic pubkeys v1-v5 round-trip both
paths, and — one-off locally, not committed as a fixture —
real C++ register_pubkey outputs for both profiles
(3,069,697 B legacy v2 / 3,074,426 B extended v5, compressed)
unpack, parse (B=337, m=8192, n=16384) and re-serialize
byte-identically through the Rust parser. Dart gate test 8/8,
cargo all suites green, wallet 125/125 Rust-loaded, Studio
54/54, analyze clean both. NOT verified: live chain cipher/
pubkey through the gate against a node (devnet PVAC lane
dead; mainnet read-only probe not attempted since local
real-key proof covers the format), on-device timing of the
3 MB packed-pubkey parse in release Rust.

## 44. Domain-separated transaction signing sync (webcli 0.07.00) (2026-12-20)

Upstream webcli moved a9a6ce6 -> 8788a535 (v0.07.00, 2026-12-16)
with domain-separated transaction signing (`lib/tx_signing.hpp`,
`lib/known_networks.hpp`); the wallet signed the historical raw
canonical JSON everywhere, which the flipped mainnet node rejects.
Studied upstream at 8788a535 in a separate copy (vendored
webcli-upstream untouched at a9a6ce6) and probed both networks
read-only 2026-12-20: mainnet `octra_runtimeVersion` reports
`chain_id: octra-mainnet`, `tx_signing: {mode: opening, domain:
octra-mainnet}`; devnet reports `chain_id:
octra-devnet-9871-cluster` and no `tx_signing`.

Format (upstream `tx_signing_bytes`): the Ed25519 signature covers
length-prefixed fields (u32be length + UTF-8) — operation label,
[chain id], signing domain, canonical signing JSON body. Labels:
program ops (call/program_deploy/program_exec/multi_exec/upgrade/
program_upgrade) `octra:transaction:program`, circle ops
(deploy_circle/circle_*) `octra:transaction:circle`, stealth,
claim — all with a chain-id field; everything else (standard,
encrypt, decrypt, key_switch, ...) `octra:transaction:network`
with no chain field when chain == domain (both known networks),
`octra:transaction:scope` with chain field when they differ.
Fee-order labels mirrored for completeness; the wallet does not
produce max_fee/vm_budget fee orders yet. Non-transaction
signatures (encrypted-balance, circle read auth, register_pvac,
relay subjects) are not domain-separated upstream and unchanged.

Implementation: new pure `lib/tx_signing.dart` (pins, decision,
byte construction) + capability probe in WalletController
mirroring PVAC profile routing (per endpoint+profile cache,
session-lived node answers, 60 s no-answer fallback, refusals
never cached). `_signTxPayload` is the single choke point for
every signed transaction (transfers, program deploy/exec, circle
deploy/asset puts, key_switch, bridge lock, swap, private ops,
bridge runtime writes, agent + Studio sends — audited, no bypass;
saved-tx queue re-signs fresh). Decision mirrors upstream
`tx_format`: opening+matching domain -> domain-separated; no
`tx_signing` off mainnet -> historical; mainnet without the
opening report -> refuse to sign historically; chain/domain/mode
mismatch -> refuse (wrong/hostile endpoint cannot rebind the
signature). One deliberate difference: a wholly absent runtime
report off mainnet falls back historical (old nodes keep working)
where upstream demands its user-configured settings be fixed.

Verified: 12 upstream vectors generated by compiling
`tx_signing.hpp` headlessly at 8788a535 (fixed seed/inputs;
standard/call/program_exec/deploy_circle/circle_asset_put/
stealth/claim/key_switch/encrypt/devnet/scope/empty-op) match
byte-for-byte and signature-for-signature in both modes, plus the
full decision matrix (test/tx_signing_test.dart, 24 tests).
Wallet suite 149/149 Rust-loaded (125 + 24), Studio 54/54,
analyze clean both.
Devnet live proof of the fallback path: 1,000 ou transfer
wallet #1 -> wallet #2, fee 1,000 ou, accepted and confirmed
epoch 2112202, tx
56d47df47c2e60bbd844b7246d5bce2d5127c9a878131987129b787c7417780d.
A domain-separated variant submitted to devnet was rejected
"invalid signature" (no charge) — devnet's verifier is still
historical-only, so capability gating is load-bearing, and the
opening path is vector-proven against upstream, not node-proven.
NOT verified: mainnet acceptance of opening signatures (needs a
state-changing mainnet call — off-limits; first real mainnet send
on beta.7 is the proof), whether mainnet still accepts historical
signatures in a transition window, on-device. Follow-ups from
0.07.00 not in this change: program/circle fee minimums under
opening, bridge deploy-class/fee-minimum policy, PVAC migration
gate tightening, fee orders. Beta.7 release notes must say:
mainnet sending restored via domain-separated signing; a send
against a mismatched/old mainnet endpoint now refuses with an
explanation instead of submitting a doomed transaction.

## 45. Beta.7 cut (2026-12-21)

Release commit bumps Wallet to 1.5.0-beta.7+20 and
OctraStudio to 1.1.0-beta.6+7, sets .github/release-version
to v1.5.0-beta.7 and adds
docs/release-notes-v1.5.0-beta.7.md covering the PVAC glue
plan (sections 41-43) and the signing-domain sync
(section 44). This is the release pass: the commit runs
Actions (no [skip ci]), the annotated v1.5.0-beta.7 tag
triggers the Release workflow, and CI is the per-platform
proof of the OpenSSL/TweetNaCl removal and the
vector-harness step. Mainnet acceptance of opening
signatures remains proven only by the first real mainnet
send; no state-changing mainnet call was made for this cut.
