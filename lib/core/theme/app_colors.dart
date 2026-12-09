import 'package:flutter/material.dart';

/// Signature Royal Violet & Floral Lavender palette for warda editor.
/// Bright, calm, airy Light mode by default; soft violet-tinted Dark mode optional.
class AppColors {
  AppColors._();

  // Light palette (bright, serene, razor-sharp legibility)
  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color lightWorkspace = Color(0xFFF3F1F8);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightElevated = Color(0xFFF5F3FA);
  static const Color lightText = Color(0xFF1A1625);
  static const Color lightMutedText = Color(0xFF6B657E);
  static const Color lightBorder = Color(0xFFE7E2F2);

  // Dark palette (soft violet-slate — easy on the eyes)
  static const Color darkBackground = Color(0xFF110F18);
  static const Color darkWorkspace = Color(0xFF181523);
  static const Color darkSurface = Color(0xFF1E1B2B);
  static const Color darkElevated = Color(0xFF282438);
  static const Color darkText = Color(0xFFF6F4FB);
  static const Color darkMutedText = Color(0xFF9E98B3);
  static const Color darkBorder = Color(0xFF332D47);

  // warda editor Brand Accents (Signature Royal Violet & Orchid — NO blue/cyan!)
  static const Color primaryViolet = Color(0xFF7C3AED);
  static const Color primaryBlue = Color(0xFF6D28D9);
  static const Color primaryPink = Color(0xFFC026D3);
  static const Color secondaryTeal = Color(0xFF9333EA);
  static const Color proGold = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFE11D48);
  static const Color success = Color(0xFF10B981);

  /// Signature Royal Violet header gradient for warda editor
  static const LinearGradient canvaHeaderGradient = LinearGradient(
    colors: [Color(0xFF5B21B6), Color(0xFF7C3AED), Color(0xFFA855F7)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  /// Soft floral lavender-orchid top wash for Home Screen (Light mode)
  static const LinearGradient homePastelWashLight = LinearGradient(
    colors: [Color(0xFFF3E8FF), Color(0xFFFAF5FF), Color(0xFFFFFFFF)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient homePastelWashDark = LinearGradient(
    colors: [Color(0xFF231740), Color(0xFF181326), Color(0xFF110F18)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient primaryGradient = LinearGradient(
    colors: [Color(0xFF6D28D9), Color(0xFF9333EA)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient tealGradient = LinearGradient(
    colors: [Color(0xFF9333EA), Color(0xFFC026D3)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static Color workspaceBg(bool isDark) => isDark ? darkWorkspace : lightWorkspace;
  static Color cardSurface(bool isDark) => isDark ? darkSurface : lightSurface;
  static Color chipFill(bool isDark) => isDark ? darkElevated : lightElevated;
  static Color borderSubtle(bool isDark) => isDark ? darkBorder : lightBorder;
  static Color textPrimary(bool isDark) => isDark ? darkText : lightText;
  static Color textMuted(bool isDark) => isDark ? darkMutedText : lightMutedText;

  static Color glassFill(bool isDark) =>
      isDark ? darkSurface.withValues(alpha: 0.94) : lightSurface.withValues(alpha: 0.97);

  static Color glassBorder(bool isDark) => isDark ? darkBorder : lightBorder;

  static List<BoxShadow> primaryGlow({double opacity = 0.28, double blur = 18}) => [
        BoxShadow(
          color: primaryViolet.withValues(alpha: opacity),
          blurRadius: blur,
          offset: const Offset(0, 6),
        ),
      ];
}

/// Non-deprecated ARGB32 packing helper compatible with Flutter 3.27+ and 3.29+.
extension ColorArgb32X on Color {
  int toArgbInt() {
    final alpha = (a * 255.0).round().clamp(0, 255);
    final red = (r * 255.0).round().clamp(0, 255);
    final green = (g * 255.0).round().clamp(0, 255);
    final blue = (b * 255.0).round().clamp(0, 255);
    return (alpha << 24) | (red << 16) | (green << 8) | blue;
  }
}
