import 'package:flutter/material.dart';

/// Clean, comfortable, Canva-inspired design palette for warda editor.
/// Light mode is serene, bright, and airy by default; Dark mode is calm and soft.
class AppColors {
  AppColors._();

  // Light palette (Canva-inspired default — airy, calm, high legibility)
  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color lightWorkspace = Color(0xFFF0F2F6);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightElevated = Color(0xFFF3F4F8);
  static const Color lightText = Color(0xFF181926);
  static const Color lightMutedText = Color(0xFF64687D);
  static const Color lightBorder = Color(0xFFE4E6EF);

  // Dark palette (soft slate — easy on the eyes)
  static const Color darkBackground = Color(0xFF111218);
  static const Color darkWorkspace = Color(0xFF181922);
  static const Color darkSurface = Color(0xFF1E202B);
  static const Color darkElevated = Color(0xFF272A38);
  static const Color darkText = Color(0xFFF5F6FA);
  static const Color darkMutedText = Color(0xFF989CB0);
  static const Color darkBorder = Color(0xFF303344);

  // Brand accents (Canva-inspired crisp cyan-teal + vibrant violet)
  static const Color primaryViolet = Color(0xFF7D2AE8);
  static const Color primaryBlue = Color(0xFF5E2BFF);
  static const Color primaryPink = Color(0xFF9333EA);
  static const Color secondaryTeal = Color(0xFF00C4CC);
  static const Color proGold = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFE11D48);
  static const Color success = Color(0xFF10B981);

  /// Signature Canva-style calm cyan-to-violet gradient for top bars & primary CTAs
  static const LinearGradient canvaHeaderGradient = LinearGradient(
    colors: [Color(0xFF00C4CC), Color(0xFF5E2BFF), Color(0xFF7D2AE8)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  /// Soft airy pastel wash for Home Screen top header (Light mode)
  static const LinearGradient homePastelWashLight = LinearGradient(
    colors: [Color(0xFFDDF7F6), Color(0xFFECE6FF), Color(0xFFFFFFFF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient homePastelWashDark = LinearGradient(
    colors: [Color(0xFF142730), Color(0xFF1D1833), Color(0xFF111218)],
    begin: Alignment.topLeft,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient primaryGradient = LinearGradient(
    colors: [Color(0xFF7D2AE8), Color(0xFF5E2BFF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient tealGradient = LinearGradient(
    colors: [Color(0xFF00C4CC), Color(0xFF5E2BFF)],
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
