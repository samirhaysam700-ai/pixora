import 'package:flutter/material.dart';

/// Core brand and surface colors for Pixora's glassmorphic design language.
class AppColors {
  AppColors._();

  // Dark palette (default)
  static const Color darkBackground = Color(0xFF0B0B12);
  static const Color darkSurface = Color(0xFF14141F);
  static const Color darkElevated = Color(0xFF1C1C2B);
  static const Color darkText = Color(0xFFF5F5FA);
  static const Color darkMutedText = Color(0xFF8A8AA3);

  // Light palette
  static const Color lightBackground = Color(0xFFF4F4FA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightElevated = Color(0xFFECECF6);
  static const Color lightText = Color(0xFF12121F);
  static const Color lightMutedText = Color(0xFF666680);

  // Brand accents
  static const Color primaryViolet = Color(0xFF7C5CFF);
  static const Color primaryPink = Color(0xFFFF5CA8);
  static const Color secondaryTeal = Color(0xFF00E0C6);
  static const Color proGold = Color(0xFFFFC857);
  static const Color danger = Color(0xFFFF4D6D);
  static const Color success = Color(0xFF00E0C6);

  static const LinearGradient primaryGradient = LinearGradient(
    colors: [primaryViolet, primaryPink],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient tealGradient = LinearGradient(
    colors: [secondaryTeal, primaryViolet],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient proGradient = LinearGradient(
    colors: [Color(0xFFFFD166), Color(0xFFFF5CA8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static Color glassFill(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.72);

  static Color glassBorder(bool isDark) =>
      isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFF7C5CFF).withValues(alpha: 0.14);

  static List<BoxShadow> primaryGlow({double opacity = 0.42, double blur = 24}) => [
        BoxShadow(
          color: primaryViolet.withValues(alpha: opacity),
          blurRadius: blur,
          offset: const Offset(0, 8),
        ),
        BoxShadow(
          color: primaryPink.withValues(alpha: opacity * 0.65),
          blurRadius: blur * 0.8,
          offset: const Offset(4, 10),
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
