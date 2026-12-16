import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// One workbench palette. [Ide] delegates to the active palette,
/// so switching themes recolors every IDE surface that reads
/// through [Ide] (shell, editor, tabs) on the next rebuild.
class IdePalette {
  final String name;
  final String label;
  final Brightness brightness;
  final Color bg; // editor background
  final Color side; // side bar
  final Color activity; // activity bar
  final Color panel; // bottom panel
  final Color titlebar;
  final Color tabActive;
  final Color tabInactive;
  final Color statusbar;
  final Color line;
  final Color lineSoft;
  final Color text;
  final Color bright; // headings / active labels (white on dark)
  final Color muted;
  final Color faint;
  final Color accent;
  final Color violet;
  final Color green;
  final Color amber;
  final Color red;
  final Color hover;
  final Color selection;
  final Color raised; // dialogs, menus, find bar
  final Color field; // text-field fill
  final Color fieldAlt; // command center, find fields
  // AML syntax colors
  final Color synComment;
  final Color synString;
  final Color synNumber;
  final Color synKeyword;
  final Color synType;
  final Color synCall;

  const IdePalette({
    required this.name,
    required this.label,
    required this.brightness,
    required this.bg,
    required this.side,
    required this.activity,
    required this.panel,
    required this.titlebar,
    required this.tabActive,
    required this.tabInactive,
    required this.statusbar,
    required this.line,
    required this.lineSoft,
    required this.text,
    required this.bright,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.violet,
    required this.green,
    required this.amber,
    required this.red,
    required this.hover,
    required this.selection,
    required this.raised,
    required this.field,
    required this.fieldAlt,
    required this.synComment,
    required this.synString,
    required this.synNumber,
    required this.synKeyword,
    required this.synType,
    required this.synCall,
  });
}

/// The original OctraStudio look — the default, unchanged.
const ideDarkPalette = IdePalette(
  name: 'dark',
  label: 'Octra Dark',
  brightness: Brightness.dark,
  bg: Color(0xFF14141B),
  side: Color(0xFF1B1B26),
  activity: Color(0xFF23232F),
  panel: Color(0xFF181822),
  titlebar: Color(0xFF1F1F2A),
  tabActive: Color(0xFF14141B),
  tabInactive: Color(0xFF1E1E29),
  statusbar: Color(0xFF1B1B3A),
  line: Color(0xFF2E2E3E),
  lineSoft: Color(0xFF262633),
  text: Color(0xFFD7D7E0),
  bright: Colors.white,
  muted: Color(0xFF8B8B9E),
  faint: Color(0xFF5C5C70),
  accent: Color(0xFF0A84FF),
  violet: Color(0xFF7C6CFF),
  green: Color(0xFF30D158),
  amber: Color(0xFFFF9F0A),
  red: Color(0xFFFF453A),
  hover: Color(0x14FFFFFF),
  selection: Color(0x1F0A84FF),
  raised: Color(0xFF25252F),
  field: Color(0xFF23232F),
  fieldAlt: Color(0xFF2A2A38),
  synComment: Color(0xFF6A737D),
  synString: Color(0xFFCE9178),
  synNumber: Color(0xFFB5CEA8),
  synKeyword: Color(0xFFC792EA),
  synType: Color(0xFF82AAFF),
  synCall: Color(0xFFFFCB6B),
);

/// Deep-navy variant in the Octra blue identity.
const ideNavyPalette = IdePalette(
  name: 'navy',
  label: 'Octra Navy',
  brightness: Brightness.dark,
  bg: Color(0xFF0A1120),
  side: Color(0xFF0E1830),
  activity: Color(0xFF12203E),
  panel: Color(0xFF0C1526),
  titlebar: Color(0xFF101D38),
  tabActive: Color(0xFF0A1120),
  tabInactive: Color(0xFF0F1B33),
  statusbar: Color(0xFF0A2A5E),
  line: Color(0xFF1E3358),
  lineSoft: Color(0xFF182A4A),
  text: Color(0xFFD6E2F2),
  bright: Colors.white,
  muted: Color(0xFF8FA3C2),
  faint: Color(0xFF5E7396),
  accent: Color(0xFF0A84FF),
  violet: Color(0xFF8B7CFF),
  green: Color(0xFF30D158),
  amber: Color(0xFFFF9F0A),
  red: Color(0xFFFF453A),
  hover: Color(0x14FFFFFF),
  selection: Color(0x2E0A84FF),
  raised: Color(0xFF14264A),
  field: Color(0xFF12203E),
  fieldAlt: Color(0xFF182C52),
  synComment: Color(0xFF63748F),
  synString: Color(0xFFE8A87C),
  synNumber: Color(0xFFB5CEA8),
  synKeyword: Color(0xFFC792EA),
  synType: Color(0xFF82AAFF),
  synCall: Color(0xFFFFCB6B),
);

/// Light workbench for bright rooms; syntax colors darkened to
/// stay readable on white.
const ideLightPalette = IdePalette(
  name: 'light',
  label: 'Octra Light',
  brightness: Brightness.light,
  bg: Color(0xFFFFFFFF),
  side: Color(0xFFF3F3F6),
  activity: Color(0xFFE8E8EE),
  panel: Color(0xFFF7F7FA),
  titlebar: Color(0xFFECECF1),
  tabActive: Color(0xFFFFFFFF),
  tabInactive: Color(0xFFE4E4EB),
  statusbar: Color(0xFF1B1B3A),
  line: Color(0xFFD2D2DC),
  lineSoft: Color(0xFFDEDEE6),
  text: Color(0xFF2B2B36),
  bright: Color(0xFF12121A),
  muted: Color(0xFF5C5C70),
  faint: Color(0xFF8B8B9E),
  accent: Color(0xFF0066D6),
  violet: Color(0xFF5B4BD6),
  green: Color(0xFF128A43),
  amber: Color(0xFFB25E00),
  red: Color(0xFFD92D20),
  hover: Color(0x14000000),
  selection: Color(0x260A84FF),
  raised: Color(0xFFFFFFFF),
  field: Color(0xFFECECF1),
  fieldAlt: Color(0xFFE2E2EA),
  synComment: Color(0xFF6A737D),
  synString: Color(0xFFA63D00),
  synNumber: Color(0xFF2E7D32),
  synKeyword: Color(0xFF7B1FA2),
  synType: Color(0xFF1565C0),
  synCall: Color(0xFF8D6E00),
);

const idePalettes = [ideDarkPalette, ideNavyPalette, ideLightPalette];

IdePalette idePaletteByName(String? name) => idePalettes.firstWhere(
      (p) => p.name == name,
      orElse: () => ideDarkPalette,
    );

/// OctraStudio workbench palette — VS Code's layout language in
/// Octra's indigo/blue identity. Deliberately NOT the wallet's
/// Brand theme: the studio is a developer tool and looks like one.
/// Colors delegate to the active [IdePalette]; [applyTheme]
/// switches it (the shell rebuilds, recoloring every surface).
class Ide {
  static IdePalette _palette = ideDarkPalette;

  static IdePalette get palette => _palette;
  static String get themeName => _palette.name;

  static void applyTheme(String name) {
    _palette = idePaletteByName(name);
  }

  static Color get bg => _palette.bg;
  static Color get side => _palette.side;
  static Color get activity => _palette.activity;
  static Color get panel => _palette.panel;
  static Color get titlebar => _palette.titlebar;
  static Color get tabActive => _palette.tabActive;
  static Color get tabInactive => _palette.tabInactive;
  static Color get statusbar => _palette.statusbar;
  static Color get line => _palette.line;
  static Color get lineSoft => _palette.lineSoft;
  static Color get text => _palette.text;
  static Color get bright => _palette.bright;
  static Color get muted => _palette.muted;
  static Color get faint => _palette.faint;
  static Color get accent => _palette.accent;
  static Color get violet => _palette.violet;
  static Color get green => _palette.green;
  static Color get amber => _palette.amber;
  static Color get red => _palette.red;
  static Color get hover => _palette.hover;
  static Color get selection => _palette.selection;
  static Color get raised => _palette.raised;
  static Color get field => _palette.field;
  static Color get fieldAlt => _palette.fieldAlt;

  static TextStyle get ui =>
      GoogleFonts.outfit(color: text, fontSize: 13, height: 1.35);
  static TextStyle uiSize(double size, {Color? color, FontWeight? weight}) =>
      GoogleFonts.outfit(
          color: color ?? text, fontSize: size, fontWeight: weight, height: 1.35);
  static TextStyle get mono =>
      GoogleFonts.robotoMono(color: text, fontSize: 12.5, height: 1.55);
  static TextStyle monoSize(double size, {Color? color}) =>
      GoogleFonts.robotoMono(color: color ?? text, fontSize: size, height: 1.55);
}

/// The Material foundation the IDE stands on. The app root is a
/// CupertinoApp (the vault gate's design), so without this wrapper
/// the workbench's Material widgets fall back to the light
/// fallback theme — and without MaterialLocalizations (provided
/// at the app root) TextField and friends throw while building
/// and render as grey boxes in release builds, which is exactly
/// the "blank grey editor" bug this prevents. Theme in the
/// active workbench palette, a Material ancestor, and a
/// ScaffoldMessenger for snackbars.
class IdeMaterialRoot extends StatelessWidget {
  final Widget child;
  const IdeMaterialRoot({super.key, required this.child});

  static ThemeData get theme {
    final p = Ide.palette;
    final scheme = ColorScheme(
      brightness: p.brightness,
      primary: p.accent,
      onPrimary: Colors.white,
      secondary: p.violet,
      onSecondary: Colors.white,
      error: p.red,
      onError: Colors.white,
      surface: p.panel,
      onSurface: p.text,
    );
    return ThemeData(
      brightness: p.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.panel,
      dividerColor: p.lineSoft,
      textTheme: GoogleFonts.outfitTextTheme(
          ThemeData(brightness: p.brightness).textTheme),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.field,
        border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
            borderSide: BorderSide.none),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.raised,
        contentTextStyle: TextStyle(color: p.text),
      ),
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: theme,
      child: Material(
        type: MaterialType.transparency,
        child: ScaffoldMessenger(child: child),
      ),
    );
  }
}
