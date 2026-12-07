import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// OctraStudio workbench palette — VS Code's layout language in
/// Octra's indigo/blue identity. Deliberately NOT the wallet's
/// Brand theme: the studio is a developer tool and looks like one.
class Ide {
  static const bg = Color(0xFF14141B); // editor background
  static const side = Color(0xFF1B1B26); // side bar
  static const activity = Color(0xFF23232F); // activity bar
  static const panel = Color(0xFF181822); // bottom panel
  static const titlebar = Color(0xFF1F1F2A);
  static const tabActive = Color(0xFF14141B);
  static const tabInactive = Color(0xFF1E1E29);
  static const statusbar = Color(0xFF1B1B3A); // Octra indigo
  static const line = Color(0xFF2E2E3E);
  static const lineSoft = Color(0xFF262633);
  static const text = Color(0xFFD7D7E0);
  static const muted = Color(0xFF8B8B9E);
  static const faint = Color(0xFF5C5C70);
  static const accent = Color(0xFF0A84FF);
  static const violet = Color(0xFF7C6CFF);
  static const green = Color(0xFF30D158);
  static const amber = Color(0xFFFF9F0A);
  static const red = Color(0xFFFF453A);
  static const hover = Color(0x14FFFFFF);
  static const selection = Color(0x1F0A84FF);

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
