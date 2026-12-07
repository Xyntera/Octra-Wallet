# OctraStudio — VS Code Interface + Full webcli Port: The Complete List

_Compiled 2026-12-07 at Abdurahman's direction: rebuild OctraStudio's whole
interface in VS Code format (not the wallet's style), port the complete
webcli into it, and be better than the webcli. Sources: webcli-upstream
(a9a6ce6) file-by-file inventory + the current apps/octra_studio code._

## 1. The interface — VS Code chrome, mapped 1:1

| VS Code element | OctraStudio equivalent |
|---|---|
| Custom title bar | Window controls + project name + **command-center box in the middle** (acts as network switcher + global search, like VS Code's title search) |
| Activity Bar (far left) | Explorer, Search, Circles, Contracts, Chain Tools (Bridge/Swap), Deploy (Run icon), Accounts (bottom), Settings gear (bottom) |
| Primary Side Bar | Per-activity panels: project file tree / search results / circle explorer / contract explorer / wallet & account list |
| Editor area | Real tabs (dirty dot, pinned, preview), split right/down, breadcrumbs, minimap, line numbers, AML syntax highlighting, error squiggles, gutter markers |
| Panel (bottom) | **Problems** (compile diagnostics, click-to-line), **Output** (channels: Compile / Deploy / RPC / Circle Publish / PVAC), **Octra Console** (interactive RPC REPL + tx log), **Transactions** (pending/saved tx queue) |
| Secondary Side Bar (right) | Inspector: contract ABI + storage viewer + view/call forms; circle inspector (descriptor, objects, members) |
| Status Bar | Network + node health dot + latency, active wallet + balance, PVAC profile (legacy/extended), epoch, compile state, notifications bell |
| Command Palette (Ctrl+Shift+P) | Every action as a command: `Octra: Compile Project`, `Octra: Deploy…`, `Circle: Publish…`, `PVAC: Encrypt…`, `Bridge: Lock OCT…` |
| Quick Open (Ctrl+P) | Jump to any file, circle, contract or account |
| Welcome tab | Recents, templates, walkthroughs ("Build your first token", "Publish a circle") |
| Settings | Settings editor (UI + JSON), keybindings editor, color themes (dark variants + light), layout/zoom controls |
| Notifications | VS Code-style toasts bottom-right; signing confirmations as modal sheets |
| Hot exit | Unsaved editor buffers survive a crash/restart, restored like VS Code |

## 2. Editor & IDE features (webcli parity + beyond)

Webcli's editor already has: live compile on type, error marking, multi-file
projects, a project picker, deploy preview, source verification with levels
and a report. Studio must match all of it, then exceed it:

- [ ] AML language support: highlighting, bracket matching, auto-indent, snippets
- [ ] Live compile (debounced) with inline squiggles → Problems panel
- [ ] Multi-file projects on the **real filesystem** (folders on disk, not only JSON blobs)
- [ ] Project picker + recent projects + "Open Folder"
- [ ] Deploy preview: computed contract address + full fee breakdown before signing
- [ ] **Verify contract / verify project** — source verification, levels, report view (webcli: `doVerifyContract`, `doVerifyProject`, `renderVerificationReport`)
- [ ] Contract interaction: ABI-driven view/call forms, receipts viewer
- [ ] **Storage viewer** for deployed programs (`updateStorageView` in webcli)
- [ ] Compile Output channel with full node responses

## 3. The full webcli port — module by module

### 3.1 Wallet core (webcli `index.html` + `wallet.js`, 5,330 lines)
- [~] Dashboard, balances, history (webcli: paged + cached + persisted pages) — wallet package has it; needs Studio-native views in the IDE frame
- [~] Accounts: create, HD derive, rename, switch, import (seed / private key / watch), account picker — mostly in the package; Studio shows them in the Accounts view
- [~] Public send, token transfer, token list with per-token history
- [ ] **Saved / offline transaction queue** — webcli persists failed/pending txs and offers retry/discard (`retrySavedTx`, `discardSavedTx`). Missing in both our apps

### 3.2 Privacy suite (webcli wallet + `cipher.html`)
- [ ] Encrypt / decrypt with **operation logs** (webcli keeps encrypt/decrypt logs)
- [ ] Stealth: send, **background scan**, pending-claim polling, claim identity capture, claim flow
- [ ] **FHE playground** — `doFheEncrypt` / `doFheDecrypt` (encrypt values, decrypt, verify proofs)
- [ ] **Ciphertext Map** (`cipher.html`) — visualize and compute over encrypted balances
- [ ] key_switch registration + **PVAC upgrade status** view (`readPvacUpgradeStatus`)
- [~] Dual-profile routing exists in the core; no Studio UI surfaces any of the above today

### 3.3 Circles (webcli `circles.js`, 2,501 lines)
- [~] Circle browser + sealed read + publish — shipped in the wallet; Studio needs them as editor-adjacent views, not phone-style pages
- [ ] **The full bridge — 68 methods.** Today: 12. Missing by namespace:
  `binding.read`, `cell.put/read`, `circle.asset_plain`, `circle.context`,
  `descriptor.put/read`, `fhe.*` (commit, decrypt, encrypt, load_pk, pedersen,
  serialize/deserialize, verify_bound, verify_zero), `ingress.*` (commit, packet),
  `key.*` (erase, extend, grant, revoke), `object.*` (bind, detail, list, member
  attach/detach/read, members, policy.define, refs, summary, transition.apply),
  `octra.circle.navigate`, `outbox.*` (claim, intent, open, status), `policy.*`
  (put, read), `program.abi`, `relay.*` (cancel, claim, health, ingress, receipt,
  request, response, status), `slot.put/read`, `state.put/read`,
  `wallet.balance/info/keys/send`, `workflow.read`

### 3.4 Bridge (webcli `bridge.html` + `bridge.js`, 1,503 lines)
- [ ] OCT → wOCT lock with **EVM wallet connect** (chain detection, provider connect), unlock, claim calldata builder, forward/reverse, full history with signer tracking
- [~] The wallet has a devnet OCT→wOCT lock + history; the EVM side and Studio view are missing

### 3.5 Swap (webcli `swap.html`, devnet demo)
- [ ] AMM swap view: buy/sell, price-impact calculation, reserves view, cancel — devnet-gated like upstream

### 3.6 Settings & network (webcli)
- [ ] Fee defaults editor with validation (`applyFeeDefaults`, `validateFee`)
- [ ] Network manager: add/edit/remove endpoints, health, notices
- [~] Node panel exists (Dev Tools); fee editor does not

### 3.7 Console (webcli has an in-app console)
- [ ] Octra Console: streaming log of RPC calls, tx submissions and PVAC ops, with clear/filter — Studio's Dev Tools are forms today, not a console

## 4. What's lacking in OctraStudio right now (honest list)

1. Wallet-style shell and phone-style pages — no IDE chrome at all (no activity bar, tabs, panel, status bar, palette)
2. The "IDE" editor is a plain text field: no line numbers, no highlighting, no live compile, no diagnostics, no splits
3. No source verification, no deploy preview, no storage viewer, no receipts
4. No console/output/problems infrastructure — errors appear as dialogs
5. No privacy UI: stealth, FHE, ciphertext map, key_switch status all absent
6. Circle bridge at 12 of 68 methods; no object/member/state/policy/key tooling
7. No Bridge or Swap views
8. Projects stored as JSON blobs, not real folders; no file tree, no search, no quick open
9. No settings editor, no keybindings, no themes, no welcome tab
10. No saved-tx queue UI

## 5. Better than webcli — the differentiators

1. **A real native IDE** — VS Code-grade editing (tabs, splits, minimap, palette, hot exit) vs a browser page with a textarea
2. **No server, no browser** — webcli needs its local C++ server running; Studio is one app, keys in the vault
3. **Real project folders + Git** — version your AML projects like real code
4. **Integrated RPC REPL console** — run node calls interactively with history
5. **One-click devnet** — built-in peer-node discovery/health instead of hand-typed RPC URLs
6. **Deploy pipeline view** — compile → verify → deploy → confirm as a tracked pipeline with artifacts saved
7. **Problems panel** — every diagnostic from every tool in one clickable list
8. **Offline tx queue** — compose and sign offline, broadcast later, retry saved txs
9. **Everything searchable** — files, circles, contracts, accounts, commands from one box
10. **Keyboard-first** — the whole studio usable without a mouse; themes incl. light

## 6. Build order

- **P0 — The shell**: VS Code chrome (title/activity/side bars, tabs+splits, panel, status bar, palette, quick open, welcome) + file-tree projects on real folders + AML editor (highlighting, line numbers)
- **P1 — IDE completeness**: live compile + Problems, deploy preview + pipeline, verify, storage viewer, contract inspector, Octra Console (RPC REPL)
- **P2 — Privacy suite**: encrypt/decrypt with logs, stealth scan/claim, FHE playground, ciphertext map, key_switch + migration status
- **P3 — Circles deep**: bridge namespaces in waves (descriptor/policy/state/slot/cell → objects/members → keys/ingress/outbox/relay/workflow)
- **P4 — Chain tools**: Bridge (EVM connect) + Swap views; saved-tx queue
- **P5 — Polish**: settings/keybindings editors, themes, walkthroughs, notifications, update checks
