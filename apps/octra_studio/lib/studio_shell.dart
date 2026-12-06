import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:ouqro_wallet/ui/brand.dart';
import 'package:ouqro_wallet/ui/circle_studio.dart';
import 'package:ouqro_wallet/ui/dev_tools.dart';
import 'package:ouqro_wallet/ui/home.dart';
import 'package:ouqro_wallet/wallet.dart';

import 'pages/circle_manager.dart';
import 'pages/programs_ide.dart';

/// OctraStudio shell: a desktop sidebar over the studio tools.
/// The wallet itself is one section (the full wallet UI), so the
/// studio signs with the same vault the wallet app uses.
class StudioShell extends StatefulWidget {
  const StudioShell({super.key});

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  int _section = 0;

  static const _sections = [
    (CupertinoIcons.square_grid_2x2, 'Overview'),
    (CupertinoIcons.hammer, 'Programs IDE'),
    (CupertinoIcons.circle_grid_hex, 'Circle Studio'),
    (CupertinoIcons.folder, 'Circle Manager'),
    (CupertinoIcons.wrench, 'Dev Tools'),
    (CupertinoIcons.creditcard, 'Wallet'),
  ];

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    return CupertinoPageScaffold(
      backgroundColor: Brand.bg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 232,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              border: Border(
                right: BorderSide(
                    color: Colors.white.withValues(alpha: 0.07)),
              ),
            ),
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('OCTRA STUDIO',
                            style: GoogleFonts.outfit(
                                color: CupertinoColors.systemBlue,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2.4)),
                        const SizedBox(height: 6),
                        Text(
                          ctrl.currentWallet?.address == null
                              ? 'No wallet'
                              : '${ctrl.currentWallet!.address.substring(0, 10)}…',
                          style: GoogleFonts.robotoMono(
                              color: Colors.white54, fontSize: 11.5),
                        ),
                        Text(
                          ctrl.isDevnetSync ? 'Devnet' : 'Mainnet',
                          style: GoogleFonts.outfit(
                              color: ctrl.isDevnetSync
                                  ? const Color(0xFFFF9F0A)
                                  : const Color(0xFF30D158),
                              fontSize: 12,
                              fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < _sections.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 2),
                      child: CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        color: i == _section
                            ? CupertinoColors.systemBlue
                                .withValues(alpha: 0.22)
                            : null,
                        borderRadius: BorderRadius.circular(10),
                        onPressed: () => setState(() => _section = i),
                        child: Row(
                          children: [
                            Icon(_sections[i].$1,
                                size: 17,
                                color: i == _section
                                    ? Colors.white
                                    : Colors.white54),
                            const SizedBox(width: 10),
                            Text(_sections[i].$2,
                                style: GoogleFonts.outfit(
                                    color: i == _section
                                        ? Colors.white
                                        : Colors.white70,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                    ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Beta — devnet recommended.\nStudio v1.0.0-beta',
                      style: GoogleFonts.outfit(
                          color: Colors.white24, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              child: switch (_section) {
                0 => const _Overview(),
                1 => const ProgramsIdePage(),
                2 => CircleStudioPage(controller: ctrl),
                3 => const CircleManagerPage(),
                4 => const DevToolsPage(),
                _ => const HomeTabScaffold(),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview();

  @override
  Widget build(BuildContext context) {
    final ctrl = context.watch<WalletController>();
    Widget card(IconData icon, String title, String body) => Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border:
                Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: CupertinoColors.systemBlue, size: 22),
              const SizedBox(height: 10),
              Text(title,
                  style: GoogleFonts.outfit(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(body,
                  style: GoogleFonts.outfit(
                      color: Colors.white54, fontSize: 13, height: 1.35)),
            ],
          ),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 30),
      children: [
        Text('Build on Octra',
            style: GoogleFonts.outfit(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
          'Wallet ${ctrl.currentWallet?.address ?? '—'} · '
          '${ctrl.isDevnetSync ? 'Devnet' : 'Mainnet'} · '
          'Public balance ${ctrl.publicBalance.toStringAsFixed(4)} OCT',
          style: GoogleFonts.outfit(color: Colors.white54, fontSize: 13.5),
        ),
        const SizedBox(height: 20),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 14,
          crossAxisSpacing: 14,
          childAspectRatio: 2.4,
          children: [
            card(CupertinoIcons.hammer, 'Programs IDE',
                'Write AML, compile it on the node, deploy programs — with the official templates.'),
            card(CupertinoIcons.circle_grid_hex, 'Circle Studio',
                'Create a circle (public or sealed) and publish its files in one flow.'),
            card(CupertinoIcons.folder, 'Circle Manager',
                'Open existing circles, inspect assets, replace them with an itemized dry-run.'),
            card(CupertinoIcons.wrench, 'Dev Tools',
                'Program console, transaction inspector, PVAC migration checker, node panel.'),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          'OctraStudio shares the Octra Wallet vault on this '
          'machine: same wallets, same passcode, same networks. '
          'Everything signs locally; keys never leave the device.',
          style: GoogleFonts.outfit(color: Colors.white38, fontSize: 12.5),
        ),
      ],
    );
  }
}
