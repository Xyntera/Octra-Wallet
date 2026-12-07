import 'package:flutter/material.dart';

import 'ide_theme.dart';

/// Built-in documentation — the studio explains itself, offline.
/// Pages are small structured blocks rendered natively.
class DocsTab extends StatefulWidget {
  const DocsTab({super.key});

  @override
  State<DocsTab> createState() => _DocsTabState();
}

typedef _Block = (String kind, String text);

class _Page {
  final String title;
  final List<_Block> blocks;
  const _Page(this.title, this.blocks);
}

const _pages = <_Page>[
  _Page('Getting started', [
    ('p', 'OctraStudio is the developer studio for the Octra Network. It shares one vault with Octra Wallet on this machine — same wallets, same passcode, same networks. Keys never leave the device.'),
    ('h', 'Your first program'),
    ('li', 'Open the Explorer (first icon in the activity bar) and load a template — "token" is a complete example.'),
    ('li', 'Press Compile in the Contracts view. The node itself compiles your AML and returns bytecode, an ABI and a deploy payload.'),
    ('li', 'Press Deploy, confirm the fee and network, and the program is on-chain. Its address appears in the Contracts view.'),
    ('li', 'Save the project with Ctrl+S — projects live as JSON in ~/OctraStudioProjects.'),
    ('h', 'Networks'),
    ('p', 'The status bar (bottom) shows the active network. Click it to switch between mainnet and devnet. Build on devnet first: it runs the current node generation and private transfers are active there.'),
  ]),
  _Page('AML & programs', [
    ('p', 'Octra programs are written in AML and compiled by the node — there is no local toolchain. Compilation uses the same RPCs as the official web IDE (octra_compileAml for one file, octra_compileAmlMulti for projects).'),
    ('h', 'Project shape'),
    ('code', 'Program Token {\n  state { total_supply: u64, balances: map<address, u64> }\n  constructor(supply: u64) { ... }\n  pub fn transfer(to: address, amt: u64) { ... }\n}'),
    ('li', 'The file marked "main" is the project entry point; multi-file projects compile together.'),
    ('li', 'Constructor params are passed as JSON in the Contracts view at deploy time.'),
    ('li', 'Deploy fee: 200,000 ou base + 1,000 ou per KiB of deploy payload (the node minimum applies when it is a sanctioned multiple).'),
    ('h', 'Verify your source'),
    ('p', 'Load a deployed program in the Inspector (right side) and press Verify: the studio compiles your current project and compares its code with what is deployed. A match means anyone can trust that the published source is the running program.'),
    ('h', 'Templates'),
    ('p', 'Six official templates are bundled: token (with its IOCS01 interface), vault, escrow, multisig, amm and empty. Load one from the Explorer or the Welcome tab.'),
  ]),
  _Page('Circles', [
    ('p', 'Circles are Octra\'s app spaces — web apps and programs published under an oct:// address, opened in the built-in circle browser.'),
    ('h', 'Create & publish'),
    ('li', 'Circle Studio creates a circle (public or sealed) and publishes its files in one flow, chunking large files automatically.'),
    ('li', 'Every publish starts with an itemized dry-run: per-file fees, chunk counts and the total, before anything is signed.'),
    ('li', 'Circle Manager keeps working on circles that already exist — fetch, preview and replace assets, binary files included.'),
    ('h', 'Sealed circles'),
    ('p', 'Sealed files are encrypted on this device (AES-256-GCM under a passphrase-derived key, the OCRS1 envelope) before they are published. Readers decrypt locally with the passphrase — the node only ever stores ciphertext.'),
    ('h', 'Inside a circle'),
    ('p', 'Circle apps talk to the wallet through a bridge (program calls are confirmed natively before signing). The browser is available on desktop and in the mobile wallet.'),
  ]),
  _Page('Privacy & PVAC', [
    ('p', 'PVAC is Octra\'s privacy system: encrypt your public balance into a private one, decrypt it back, and send stealth transfers that only the recipient can discover and claim. All proving runs natively on this device.'),
    ('h', 'Two key profiles'),
    ('p', 'Mainnet and devnet currently run different node generations and expect different PVAC key formats (legacy on mainnet, extended on devnet). The studio routes every privacy operation to the right profile automatically — the status bar shows which is active.'),
    ('h', 'Registering on devnet'),
    ('p', 'Devnet registration is a key_switch transaction (the canonical flow the v3 node requires). The wallet handles it when you set up privacy on devnet; accounts that need a cipher-proof migration are told plainly instead of failing.'),
    ('h', 'Fees'),
    ('p', 'Privacy fees are dynamic — the app reads the node\'s recommended fee at the time of the operation (encrypt/decrypt are around 1 OCT; transfers are far cheaper).'),
  ]),
  _Page('Bridge & swap', [
    ('h', 'Bridge — OCT → wOCT'),
    ('li', 'In Chain Tools, choose "Bridge →", enter the Ethereum recipient and amount, and lock the OCT on Octra.'),
    ('li', 'When the entry shows "claimable", claim the wOCT in your Ethereum wallet — the mint happens there.'),
    ('h', 'Bridge back — wOCT → OCT'),
    ('li', 'Choose "← Bridge back". The studio builds the exact Ethereum calldata for the two steps: approve the bridge to spend your wOCT, then burn it naming your Octra address.'),
    ('li', 'Send both from your Ethereum wallet, paste the burn tx hash into step 3, and the studio verifies the burn on Ethereum and watches for the unlock — it lands automatically in about two minutes.'),
    ('h', 'Swap'),
    ('p', 'The swap is a devnet demo pool (OCT ⇄ tUSD) — switch to devnet in the status bar to use it.'),
  ]),
  _Page('AI & extensions', [
    ('p', 'OctraStudio is built to be driven by AI. Two ways in:'),
    ('h', 'Studio Bridge (any AI, local)'),
    ('p', 'The AI view starts a small loopback API on this machine (127.0.0.1, token-protected). Any assistant that can make HTTP calls — Claude, Muse, or your own scripts — can read the open project, write files and trigger compiles through it. Deploying is never exposed: a human always confirms a deploy.'),
    ('code', 'GET  /status          app, network, wallet\nGET  /project         name, main file, all sources\nPOST /project/file    {path, content} — create or replace a file\nPOST /project/compile compile through the node\nGET  /project/output  compile problems + logs'),
    ('p', 'Header: X-Studio-Token: <token from the AI view>. The AI view also has a "Copy connection prompt" button — paste it into your assistant and it knows the whole protocol.'),
    ('h', 'Built-in AI chat'),
    ('p', 'The AI view also has a chat that talks to a model provider you configure (Anthropic, or any OpenAI-compatible endpoint). It sees your project files and answers with code blocks marked per file. In agent mode (on by default) it goes further: it applies its files, compiles through the node, reads the problems and fixes them itself, round after round (up to 4) until the project builds clean — you just watch, then deploy. Your API key stays on this machine. This is the strongest fully-inbuilt workflow: no network setup, no second tool, the whole build loop inside the studio.'),
    ('h', 'Full agent access — with permission'),
    ('p', 'The studio\'s agent layer works exactly like the agentic coding tools: the AI calls named tools (31 of them — project files, compile, deploy, program load/verify, circles end-to-end, node status, wallet info, network switch, views, send, bridge both ways, swap, privacy, stealth) and does the work itself. Tools are classified: reads and project edits run automatically, while anything that signs, spends, deploys or switches networks pops an approval card in the AI view and waits for your Approve / Deny — a denial is reported back to the agent so it can adapt. The trust mode sets the default: ask for signing (default), ask for everything, or full auto. External agents over the Studio Bridge (POST /agent/tool) get the same tools and the same gates. The full catalog is on the Agent guide page.'),
    ('h', 'Connect Muse from your chat'),
    ('p', 'Turn on "Muse connection" in the AI view and the bridge also listens on your Tailscale network (the token is still required). Your Muse joins the tailnet as the device "muse"; approve it once in Tailscale, copy the details for Muse from the AI view, and paste them into your Muse chat — from then on you can ask Muse to build in the studio right from the chat, and watch the files and compiles happen live. Turn the switch off and the bridge is loopback-only again.'),
  ]),
  _Page('Agent guide', [
    ('p', 'The agent is the AI with hands: it calls tools, reads results, and keeps working until the job is done — the same loop as agentic coding tools, pointed at the whole studio. This page is its built-in manual: the tool catalog, the permission rules, and prompts that work well.'),
    ('h', 'Permissions'),
    ('li', 'AUTO — reads and project edits run immediately: project_read, project_write_file, project_load_template, project_save, compile, program_load, program_verify, node_status, wallet_info, open_view, bridge_back_calldata, bridge_back_record, circle_info, circle_recents, circle_open, circle_publish_plan, circle_program_view, stealth_scan.'),
    ('li', 'ASK — anything that signs or spends waits for your approval card: deploy_program, send_oct, bridge_lock, swap, privacy_encrypt, privacy_decrypt, stealth_claim, network_switch, project_delete_file, circle_create, circle_publish, circle_publish_sealed, circle_program_call.'),
    ('li', 'Trust modes: "Ask for signing & spending" (default), "Ask for everything", "Full auto". Deny an action and the agent is told — it will not retry it unchanged.'),
    ('h', 'Circles, end to end'),
    ('li', 'circle_create → a new circle owned by your wallet (0.2 OCT).'),
    ('li', 'circle_publish_plan → the dry-run: per-file fees and chunking, nothing signed. Good agents always plan before they publish.'),
    ('li', 'circle_publish / circle_publish_sealed → signed per-file transactions; sealed files are encrypted with a passphrase you provide (the agent must ask you for it and never echoes it).'),
    ('li', 'circle_program_view is a free read; circle_program_call is a signed transaction.'),
    ('h', 'Prompts that work well'),
    ('code', '"Write an escrow program for two parties and compile it."\n"Create a circle and publish a landing page — show me the plan first."\n"Check my wallet and node status, then scan for stealth claims."\n"Verify the source of the program at oct… against my project."\n"Prepare bridge-back for 2 wOCT to my wallet and tell me the steps."\n"Load the token template, add a pause function, compile, deploy to devnet."'),
    ('p', 'The agent narrates amounts and networks as it goes and stops at every approval gate. Deploying from an external agent (Studio Bridge) passes through the same cards — there is no path around the human for money movement unless you deliberately choose Full auto.'),
  ]),
  _Page('Keyboard shortcuts', [
    ('code', 'Ctrl+Shift+P   Command palette\nCtrl+P         Quick open (files & tabs)\nCtrl+B         Toggle sidebar\nCtrl+J         Toggle panel\nCtrl+S         Save project\nCtrl+F         Find in file\nCtrl+H         Replace\nCtrl+G         Go to line\nCtrl+= / Ctrl+-  Editor zoom\nCtrl+0         Reset zoom\nTab / Shift+Tab  Indent / dedent\nEnter          Auto-indent (extra after {)\n( { [ "        Auto-close pairs'),
    ('p', 'On macOS, Cmd works wherever Ctrl does.'),
  ]),
];

class _DocsTabState extends State<DocsTab> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final page = _pages[_page];
    return Container(
      color: Ide.bg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 220,
            decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: Ide.lineSoft)),
            ),
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
              children: [
                for (var i = 0; i < _pages.length; i++)
                  ListTile(
                    dense: true,
                    selected: i == _page,
                    selectedTileColor: Ide.selection,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7)),
                    title: Text(_pages[i].title, style: Ide.uiSize(13)),
                    onTap: () => setState(() => _page = i),
                  ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(44, 34, 60, 44),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(page.title,
                      style: Ide.uiSize(26, color: Colors.white, weight: FontWeight.w700)),
                  const SizedBox(height: 18),
                  for (final b in page.blocks) _block(b),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _block(_Block b) {
    switch (b.$1) {
      case 'h':
        return Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: Text(b.$2,
              style: Ide.uiSize(16, color: Colors.white, weight: FontWeight.w600)),
        );
      case 'code':
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1B1B26),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Ide.lineSoft),
          ),
          child: SelectableText(b.$2, style: Ide.monoSize(12, color: Ide.muted)),
        );
      case 'li':
        return Padding(
          padding: const EdgeInsets.only(bottom: 7, left: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('•  ', style: Ide.uiSize(13.5, color: Ide.accent)),
              Expanded(
                child: Text(b.$2, style: Ide.uiSize(13.5, color: Ide.muted)),
              ),
            ],
          ),
        );
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(b.$2, style: Ide.uiSize(13.5, color: Ide.muted)),
        );
    }
  }
}
