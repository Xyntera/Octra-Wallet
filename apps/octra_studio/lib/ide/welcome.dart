import 'package:flutter/material.dart';

import 'ide_state.dart';
import 'ide_theme.dart';

/// The Welcome tab — VS Code's start page, Octra-flavored:
/// start actions, templates, recent projects, walkthroughs.
class WelcomeTab extends StatelessWidget {
  final IdeController ide;
  final VoidCallback onOpenProject;
  final VoidCallback onOpenDevTools;
  const WelcomeTab({
    super.key,
    required this.ide,
    required this.onOpenProject,
    required this.onOpenDevTools,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Ide.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(56, 44, 56, 44),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('OctraStudio',
                style: Ide.uiSize(40, weight: FontWeight.w300, color: Colors.white)),
            const SizedBox(height: 6),
            Text('The developer studio for the Octra Network',
                style: Ide.uiSize(16, color: Ide.muted)),
            const SizedBox(height: 38),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _start(context)),
                const SizedBox(width: 48),
                Expanded(child: _walkthroughs(context)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _link(String label, IconData icon, VoidCallback run) {
    return InkWell(
      onTap: run,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Ide.accent),
            const SizedBox(width: 9),
            Text(label, style: Ide.uiSize(13.5, color: Ide.accent)),
          ],
        ),
      ),
    );
  }

  Widget _start(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Start', style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        _link('New Project', Icons.create_new_folder_outlined, ide.newProject),
        _link('Open Project…', Icons.folder_open_outlined, onOpenProject),
        const SizedBox(height: 18),
        Text('Templates', style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final name in IdeController.templates.keys)
          _link('New from "$name" template', Icons.description_outlined,
              () => ide.loadTemplate(name)),
        const SizedBox(height: 18),
        Text('Recent projects', style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
        const SizedBox(height: 8),
        FutureBuilder<List<String>>(
          future: ide.savedProjectNames(),
          builder: (_, snap) {
            final names = snap.data ?? const <String>[];
            if (names.isEmpty) {
              return Text('No saved projects yet — they live in ~/OctraStudioProjects',
                  style: Ide.uiSize(12.5, color: Ide.faint));
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final n in names)
                  _link(n.replaceAll('.json', ''), Icons.history,
                      () => ide.openProjectFile(n)),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _walkthroughs(BuildContext context) {
    Widget row(String title, String desc, VoidCallback run) {
      return InkWell(
        onTap: run,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: Ide.side,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Ide.lineSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Ide.uiSize(13.5, color: Colors.white, weight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(desc, style: Ide.uiSize(12.5, color: Ide.muted)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Get started', style: Ide.uiSize(15, color: Colors.white, weight: FontWeight.w600)),
        const SizedBox(height: 10),
        row('Build your first token',
            'Load the token template, compile it on the node, deploy to devnet.',
            () => ide.loadTemplate('token')),
        row('Compile & deploy a program',
            'The node compiles your AML — bytecode, ABI and deploy payload come back before you sign.',
            () => ide.setSideView(SideView.contracts)),
        row('Publish a circle',
            'Circle Studio creates public or sealed circles with an itemized fee dry-run.',
            () => ide.openTab(const IdeTab.special('circle-studio'))),
        row('Inspect the chain',
            'Developer Tools: program console, transaction inspector, migration checker, node panel.',
            onOpenDevTools),
      ],
    );
  }
}
