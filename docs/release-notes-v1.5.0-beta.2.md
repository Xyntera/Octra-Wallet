# Octra Wallet + OctraStudio — v1.5.0-beta.2 (beta)

The OctraStudio release. The studio grows from a wallet-style shell
into a complete, AI-ready development workbench — and the bridge
learns to go both ways. Beta software: test on devnet first.

## OctraStudio — the workbench

- **VS Code-style workbench, simplified**: title bar with command
  center, activity bar, sidebars (Explorer / Search / Circles /
  Contracts / Accounts), tabbed editor with breadcrumbs, panel
  (Problems / Output / RPC Console / Transactions) and a status
  bar. The Inspector stays hidden until you compile — the surface
  stays simple, the depth is one click away.
- **A real editor**: AML syntax highlighting with a line-number
  gutter and current-line marker, find & replace, go-to-line,
  zoom, Tab indentation, Enter auto-indent and bracket auto-close.
- **Programs IDE**: multi-file AML projects, the six official
  templates, node compilation, deploy with fee preview, source
  verification against deployed programs, and a program inspector
  with storage view.
- **Chain Tools**: one Bridge card with both directions —
  OCT → wOCT (lock + claim tracking) and **bridge back**
  wOCT → OCT (the studio builds the exact Ethereum approve/burn
  calldata, verifies the burn on Ethereum, and watches for the
  automatic unlock) — plus the devnet Swap card and the bridge
  activity list.
- **Privacy tab**: encrypt, decrypt and the stealth inbox
  (scan + claim) as three simple cards on the native PVAC core.
- **Built-in documentation**: seven pages inside the app — AML,
  circles, privacy & PVAC, bridge & swap, AI, shortcuts. Offline.

## AI — built in, with permission

- **Agent tools**: 22 tools give an AI control of the whole
  studio — project files, compile, deploy, program load/verify,
  node status, wallet info, network switch, views, send, bridge,
  swap, privacy, stealth.
- **Permission gates, exactly like agentic coding tools**: reads
  and edits run automatically; anything that signs or spends pops
  an approval card and waits. Denials are reported back to the
  agent. Trust modes: ask for signing (default), ask for
  everything, full auto.
- **Built-in AI chat** with native tool use (Anthropic or any
  OpenAI-compatible endpoint; key stored only on your machine).
- **Studio Bridge**: a local token-protected API so Claude,
  Muse or your own scripts can build through the studio —
  including the same agent tools with the same approval gates.
- **Connect Muse**: flip one switch and the bridge becomes
  reachable over your Tailscale network, so the Muse in your
  chat can code in your studio directly.

## Wallet

- Bridge core now supports **bridge back** (wOCT → OCT) with
  burn-receipt verification and unlock tracking.
- Everything from v1.5.0-beta.1: passcode upgrade, watch-only
  wallets, encrypted backup export/restore, Developer Tools,
  in-app activity alerts.

## Known limits

- Circle bridge coverage is 12 of the ~68 upstream methods; the
  deep object/member waves are still to come.
- The saved/offline transaction queue is not in yet.
- First live Studio deploy and bridge-back round trip are best
  done with small amounts on devnet/mainnet respectively.
