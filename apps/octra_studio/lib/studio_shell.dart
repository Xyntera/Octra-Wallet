import 'package:flutter/material.dart';

import 'ide/ide_shell.dart';

/// OctraStudio's shell is the VS Code-style workbench (see
/// docs/octra-studio-vscode-plan.md). The wallet, circle studio,
/// circle manager and dev tools live inside it as editor tabs,
/// sharing the wallet app's vault.
class StudioShell extends StatelessWidget {
  const StudioShell({super.key});

  @override
  Widget build(BuildContext context) {
    // The studio app is a CupertinoApp; the workbench is Material.
    return const Material(
      color: Color(0xFF14141B),
      child: IdeShell(),
    );
  }
}
