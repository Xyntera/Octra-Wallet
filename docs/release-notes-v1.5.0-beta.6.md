# Octra Wallet + OctraStudio — v1.5.0-beta.6 (beta)

The bridge + Studio + PVAC-routing release: the Circle bridge
grows from 12 to 61 answered methods, OctraStudio gains split
editors, live diagnostics, settings/themes, a saved transaction
queue, an FHE playground and 40 agent tools, and PVAC privacy
setup now follows the connected node's capability instead of
the network name — which matters now that mainnet runs the
v3.0.0 node generation. Wallet 1.5.0-beta.6+19, OctraStudio
1.1.0-beta.5+6.

## Circle bridge: 12 → 61 methods

Upstream webcli advertises 75 bridge methods; beta.5 answered
12. This release answers 61 (59 upstream + the local
`circle.info` / `wallet.address`), in three waves:

- **23 read-only runtime methods** — sealed slot/state
  ciphertext, slot/state policy + descriptor, balance/register
  cells, bindings and workflows, object detail/member/summary/
  members, transport/hfhe/key policy, outbox intent/claim/
  status, ingress packet, plus `wallet.keys` (address + Ed25519
  public key + stealth view *public* key only; the view private
  key never crosses the bridge). Reads run under per-circle,
  per-scope consent grants, now bound to the active wallet
  address and expiring after five minutes, mirroring webcli.
  Payloads are validated before the consent prompt, and
  circle_id/address target overrides are denied — a page stays
  pinned to the circle it opened.
- **3 signed writes** — `circle.asset_plain`, `circle.deploy`
  and `wallet.send`. No read scope and no cached grant for any
  write: every call is validated and frozen into a prepared
  value before the native confirmation dialog shows that exact
  value (requesting circle, signing wallet, network, target,
  path, content type, size, SHA-256, fee, amount and total
  debit, with upstream's >5x-reference fee warning), and
  execution signs the prepared value, never a re-read of page
  input. Denial is final for the call. `wallet.send` parses
  amounts exactly from decimal text (1.005 OCT signs 1005000 ou,
  never a double-drifted value). `program.call` moved onto the
  same model.
- **23 low-level runtime writes** — `sealed_slot.put`,
  `sealed_state.put`, the policy/descriptor puts
  (`slot_policy`, `state_policy`, `state_descriptor`,
  `transport_policy`, `hfhe_policy`, `key_policy`),
  `balance_cell.put`, `register_cell.put`, `key.grant` /
  `key.extend` / `key.revoke` / `key.erase`, `outbox.open`,
  `ingress.commit`, `relay.claim` / `relay.cancel`, and the
  five `object.*` writes (`policy.define`, `bind`,
  `member.attach`, `member.detach`, `transition.apply`).
  Semantics mirror webcli where safe: field allowlists (unknown
  fields dropped, never signed), required-field error shapes,
  op_types, relay subject framing, and postWrite default fees
  cross-checked read-only against devnet fee minimums. The
  confirmation dialog shows the full signed message/params JSON
  (refused pre-prompt past a 64 KiB display bound, never
  truncated), ciphertext length + SHA-256, and key-erase/revoke
  and outbox fee-budget warnings.

Watch-only wallets are refused before any prompt, the signing
wallet is re-checked after the dialog, and prompts serialize
behind a bounded gate (4 pending, then "wallet approval queue
full").

Still deferred (17, documented in the policy table):
`compute.request` (needs the full signed-intent port with
receipt verification before it can be answered safely), the
FHE surface (`fhe.decrypt` is plaintext disclosure — upstream
itself throws; the rest need CPU/confirmation design), the
relay membrane (no local service in this app), and
`program.abi` (upstream disables it).

## PVAC profile routing by node capability

Mainnet upgraded to the v3.0.0 node generation, so the old
network-name hardcode (devnet extended / mainnet legacy) sent
mainnet registration down the legacy RPC that v3 nodes refuse.
The profile now follows the connected node:
`octra_pvacMigrationStatus` first (wide proof math + current
target key class = extended), then `octra_runtimeVersion`
(node generation ≥3 = extended), with the historical
network-name answer only as a fallback when the node says
nothing. Extended nodes — mainnet included — register via the
canonical `key_switch` transaction; the legacy RPC remains
only for legacy nodes. `can_key_switch` is no longer a gate
(it reads false for fresh mainnet accounts while the route is
direct; the node stays final arbiter and its rejection
surfaces verbatim). Accounts holding legacy PVAC state get an
honest guided stop — funds not lost, private features paused,
migrate via the official webcli — instead of a raw error, and
nothing is submitted. The offline fee fallback table was
updated from the old ~5 OCT era to modest values (3,000 min /
10,000 recommended ou) so a fallback can be rejected but
never overcharge; live fee displays already read
`octra_recommendedFee` (mainnet encrypt recommended 3,375 ou
when probed).

## OctraStudio

- **Saved transaction queue** — failed deploy broadcasts land
  in a persisted queue automatically; "Queue current deploy"
  saves a compile without signing. Entries store public deploy
  material only (no keys, PINs or signed payloads). Retry
  requires native confirmation, re-signs fresh, and refuses
  when the active network or wallet differs from queue time.
- **Live compile diagnostics** — AML edits schedule a debounced
  node compile; errors render as red gutter markers and
  click-to-line Problems rows. Generation-guarded so a slow
  compile of older text can never overwrite newer diagnostics;
  transport failures keep the last diagnostics, labelled stale,
  and never block editing. The deploy artifact only changes on
  an explicit Compile.
- **Split editors** — a second tab group beside the primary
  with its own tab bar, draggable divider, Ctrl+\ to split,
  Ctrl+1/Ctrl+2 to switch focus. The same file in both groups
  shares one editor controller; layout persists in the project
  JSON and restores on open.
- **Settings, keybindings, themes** — Octra Dark (default,
  unchanged), Octra Navy and Octra Light themes with live
  previews; editor font size, tab size, word wrap and
  auto-save; a read-only keybindings reference (rebinding
  deferred). Preferences persist and merge with the AI
  settings instead of clobbering them.
- **FHE playground (read-only)** — node & profile card (wallet
  PVAC profile vs node runtime), an account inspector (balance,
  migration status, key_switch admission, registered key and
  encrypted-cipher presence — the cipher is never decrypted
  here), your private balance, and live recommended fees.
  Nothing signs or submits; it links to the Privacy tab's
  existing flows.
- **Agent tools 31 → 40** — new read tools for the tx queue,
  diagnostics, FHE inspection, bridge status and settings; new
  approval-gated tools to retry/remove/clear queued
  transactions and change settings (validated before anything
  mutates). In-app docs grow to 9 pages with a new Workbench
  page, and the Circles page documents the 61-method bridge.

## Also in this release

- Everything from v1.5.0-beta.5: circle-browser isolation and
  per-circle read consent, EIP-55 bridge-recipient checks, the
  chunked-upload fee fix, and Rust core slices 1–7 with
  identical Dart fallbacks.

## Verified

- Analyze clean in both the wallet and Studio at head; wallet
  tests 105/105, Studio tests 54/54.
- Bridge: policy tests 29/29 — 61 answered disjoint from 17
  deferred, writes confirm per call and hold no read scope,
  target pinning, traversal/reserved/MIME rejection, exact
  direct + chunked fees, exact amount parsing, canonical
  proof-receipt hash, relay subject framing, object params
  order, confirmation text carries every signed value.
- PVAC routing: capability tests 18/18 across both live node
  schema variants, extended/legacy/no-answer routing,
  guided-stop triggers, and the fresh-mainnet
  `can_key_switch=false` allowance. Live read-only probes
  confirmed mainnet and devnet schemas (both wide proof math,
  direct_key_switch route).
- Studio: queue, diagnostics, split-editor, settings, FHE and
  agent-tool tests all green locally.
- Commits on beta ([skip ci], as Xyntera) since beta.5:
  3c59cc7f (bridge reads), 1fc0d683 (tx queue), 34ad0df0
  (diagnostics), 2af89244 (split editors), 74ce0248
  (settings/themes), d1326829 (FHE playground), f9a006b8
  (bridge signed writes), 6b8581ce (agent + docs), e225bc31
  (PVAC capability routing), 899bdfaa (bridge runtime writes —
  beta head before this cut).

## Known limits

- Live mainnet `key_switch` registration is untested — no
  state-changing mainnet call was made from here, and
  `key_switch_admitted=false` on a fresh account may mean the
  lane rejects or drops it. The first real registration is the
  proof; a rejection surfaces verbatim in the app.
- Devnet's PVAC lane remains liveness-dead (since Dec 10), so
  devnet registration could not be exercised either.
- Bridge runtime writes are not live-verified against a node —
  no circle exercises them yet, and no devnet write was
  submitted. Confirmation dialogs and Studio rendering
  (split-editor drag, light-theme contrast, gutter markers,
  FHE panel, approval cards) ride the on-device install.
- Legacy PVAC accounts are guided to migrate via the official
  webcli; full cipher-proof migration inside the wallet is not
  implemented.
- Circles that hot-load remote resources break by design
  (beta.5 isolation), matching webcli.
