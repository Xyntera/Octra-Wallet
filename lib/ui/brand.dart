import 'package:flutter/widgets.dart';
import 'package:google_fonts/google_fonts.dart';

/// Octra Wallet design tokens — the single source of truth for the
/// app's visual language (2026 refresh, same brand identity):
/// black base, brand blue accent, deep-blue brand gradient, PVAC
/// green, Outfit typeface. Every screen builds from these tokens so
/// the whole UI stays consistent; hard-coded colors/radii in widgets
/// are legacy and should migrate here when touched.
abstract final class Brand {
  // --- Color ---
  static const accent = Color(0xFF0A84FF);
  static const accentDeep = Color(0xFF03057C);
  static const green = Color(0xFF00A86B);
  static const greenBright = Color(0xFF30D158);
  static const greenDeep = Color(0xFF103B2F);
  static const amber = Color(0xFFFF9F0A);
  static const red = Color(0xFFFF453A);

  static const bg = Color(0xFF000000);
  static const surface = Color(0xFF121216);
  static const card = Color(0xFF1C1C1E);
  static const cardElevated = Color(0xFF242426);
  static const glass = Color(0xCC1C1C1E);
  static const fill = Color(0x0DFFFFFF); // white 5%
  static const fillStrong = Color(0x17FFFFFF); // white 9%
  static const stroke = Color(0x14FFFFFF); // white 8%
  static const strokeStrong = Color(0x24FFFFFF); // white 14%

  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0x99FFFFFF); // white 60%
  static const textTertiary = Color(0x61FFFFFF); // white 38%

  // --- Gradients ---
  static const publicGradient = LinearGradient(
    colors: [accent, Color(0xFF5E5CE6)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const privateGradient = LinearGradient(
    colors: [greenDeep, green],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // --- Radii ---
  static const radiusCard = 28.0;
  static const radiusPanel = 24.0;
  static const radiusRow = 20.0;
  static const radiusInput = 16.0;
  static const radiusSheet = 32.0;

  // --- Motion ---
  static const motionFast = Duration(milliseconds: 160);
  static const motion = Duration(milliseconds: 240);
  static const curve = Cubic(0.22, 1.0, 0.36, 1.0); // easeOutQuint-ish

  // --- Type (Outfit) ---
  static TextStyle display({Color color = textPrimary}) =>
      GoogleFonts.outfit(
        color: color,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle title({Color color = textPrimary}) => GoogleFonts.outfit(
        color: color,
        fontSize: 24,
        fontWeight: FontWeight.w700,
      );

  static TextStyle headline({Color color = textPrimary}) =>
      GoogleFonts.outfit(
        color: color,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      );

  static TextStyle body({Color color = textPrimary}) => GoogleFonts.outfit(
        color: color,
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.4,
      );

  static TextStyle caption({Color color = textSecondary}) =>
      GoogleFonts.outfit(
        color: color,
        fontSize: 13,
        fontWeight: FontWeight.w400,
      );

  /// Section eyebrow label ("PRIVACY · PVAC" style).
  static TextStyle eyebrow({Color color = textTertiary}) =>
      GoogleFonts.outfit(
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
      );

  // --- Shared decorations ---
  static const sheetDecoration = BoxDecoration(
    color: card,
    borderRadius: BorderRadius.vertical(top: Radius.circular(radiusSheet)),
    border: Border(top: BorderSide(color: strokeStrong, width: 0.5)),
  );

  static BoxDecoration glassCard({
    double radius = radiusCard,
    Color color = card,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: stroke),
      boxShadow: const [
        BoxShadow(
          color: Color(0x66000000),
          blurRadius: 24,
          offset: Offset(0, 10),
        ),
      ],
    );
  }

  static BoxDecoration panel({double radius = radiusPanel}) {
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: stroke),
    );
  }

  static BoxDecoration input({bool focused = false}) {
    return BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(radiusInput),
      border: Border.all(
        color: focused ? accent : stroke,
        width: focused ? 1.2 : 1,
      ),
    );
  }
}
