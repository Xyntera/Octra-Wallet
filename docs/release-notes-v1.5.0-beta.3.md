# Octra Wallet + OctraStudio — v1.5.0-beta.3 (beta)

A critical fix release, plus the agent grows to full control.

## Fixed — the grey-box editor (critical)

In beta.2 the code editor and several form fields rendered as
solid grey boxes and accepted no input. Root cause: the app root
is a CupertinoApp, which provides no Material localizations —
every Material text field in the IDE threw while building, and
release builds draw a thrown widget as a grey box.

beta.3 gives the app the Material localization delegates and
wraps the IDE in a proper dark Material foundation
(`IdeMaterialRoot`). The editor, the AI settings form, dropdowns,
switches and snackbars now build and behave correctly. A
regression test pumps the editor in the app's exact production
context so this cannot silently return.

## The agent goes everywhere (31 tools)

- **Circles end to end**: circle_info, circle_recents,
  circle_open, circle_create, circle_publish_plan (dry-run with
  the core's real fee table), circle_publish,
  circle_publish_sealed, circle_program_view, circle_program_call.
- With programs, bridge (both ways), swap, privacy and stealth,
  the agent can now perform **every transaction type in the
  app** — behind the same approval gates: reads and plans are
  automatic, anything that signs or spends waits for your card.
- Rebuilt agent system prompt with real workflows, prompt
  starter chips in the chat, and a new in-app **Agent guide**
  documentation page with the full catalog.

## Also

- Everything from v1.5.0-beta.2 (the completed workbench,
  bridge back, Connect Muse over Tailscale).

## Known limits

- Devnet's public gateway (devnet.octrascan.io) is currently
  unreliable — if compiles report "node unavailable", open
  Developer Tools → Node and switch to a peer endpoint
  (e.g. http://78.47.214.204:8080), which the panel health-checks
  for you.
- Circle bridge coverage remains 12 of ~68 upstream methods.
