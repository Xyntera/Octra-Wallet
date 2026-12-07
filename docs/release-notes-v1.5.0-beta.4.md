# Octra Wallet + OctraStudio — v1.5.0-beta.4 (beta)

The consistency release: every surface inside OctraStudio now
speaks the same design language.

## One UI, everywhere

Beta.2/.3 embedded the phone wallet's pages inside the desktop
workbench — the Wallet tab, Developer Tools and Circle Studio
looked like a different app. Beta.4 rebuilds them natively in
the IDE's design language:

- **Wallet tab** — network and PVAC profile chips, account card
  (copyable address, public + private balances, refresh),
  receive card, a send form with inline results, and the
  account switcher with watch-only badges.
- **Developer Tools tab** — program console (circle and
  standalone view/call with the same confirmation flow),
  transaction inspector, PVAC migration checker, and the node
  panel with health-checked endpoints — same features, IDE
  presentation, color-coded node health.
- **Circle Studio tab** — public/sealed circle creation and
  publishing with the itemized fee dry-run, plus a new ability:
  pick binary files from disk (images, wasm, pdf) and publish
  them with correct content types.
- **Circle Manager** — restyled to IDE cards and fields; same
  flows, same dry-run.

The wallet app itself is unchanged — these surfaces are
Studio-only. The only wallet-styled screens left are the vault
lock/setup flow before the IDE loads, which is the shared
wallet vault by design.

## Also in this release

- Everything from v1.5.0-beta.3: the grey-box editor fix, the
  Windows circle-browser (WebView2) fix, and the 31-tool agent
  with circles end to end.

## Known limits

- Devnet's public gateway (devnet.octrascan.io) remains
  unreliable — Developer Tools → Node switches you to a
  health-checked peer endpoint in one tap.
- Circle bridge coverage remains 12 of ~68 upstream methods.
