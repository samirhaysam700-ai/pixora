import 'dart:math' as math;

/// Pure-Dart 4x5 RGBA ColorMatrix math for real-time 60fps photo adjustments & filters.
class ColorMatrixUtils {
  ColorMatrixUtils._();

  static List<double> identity() => <double>[
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
      ];

  /// Multiplies two 4x5 color matrices (a * b).
  static List<double> multiply(List<double> a, List<double> b) {
    final out = List<double>.filled(20, 0.0);
    for (int row = 0; row < 4; row++) {
      final r = row * 5;
      for (int col = 0; col < 5; col++) {
        double sum = 0;
        for (int k = 0; k < 4; k++) {
          sum += a[r + k] * b[k * 5 + col];
        }
        if (col == 4) {
          sum += a[r + 4];
        }
        out[r + col] = sum;
      }
    }
    return out;
  }

  /// Linearly interpolates between identity and [target] by [intensity] (0..1).
  static List<double> blendWithIdentity(List<double> target, double intensity) {
    final t = intensity.clamp(0.0, 1.0);
    final id = identity();
    return List<double>.generate(20, (i) => id[i] + (target[i] - id[i]) * t);
  }

  /// Brightness (-1..1)
  static List<double> brightness(double v) {
    final offset = v * 255.0 * 0.45;
    return [
      1, 0, 0, 0, offset,
      0, 1, 0, 0, offset,
      0, 0, 1, 0, offset,
      0, 0, 0, 1, 0,
    ];
  }

  /// Exposure (-1..1) via multiplicative gain
  static List<double> exposure(double v) {
    final gain = math.pow(2.0, v * 1.1).toDouble();
    return [
      gain, 0, 0, 0, 0,
      0, gain, 0, 0, 0,
      0, 0, gain, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  /// Contrast (-1..1)
  static List<double> contrast(double v) {
    final c = 1.0 + v * 0.85;
    final t = 128.0 * (1.0 - c);
    return [
      c, 0, 0, 0, t,
      0, c, 0, 0, t,
      0, 0, c, 0, t,
      0, 0, 0, 1, 0,
    ];
  }

  /// Saturation (-1..1)
  static List<double> saturation(double v) {
    final s = (1.0 + v).clamp(0.0, 2.5);
    const rLum = 0.2126;
    const gLum = 0.7152;
    const bLum = 0.0722;
    final inv = 1.0 - s;
    final r = inv * rLum;
    final g = inv * gLum;
    final b = inv * bLum;
    return [
      r + s, g, b, 0, 0,
      r, g + s, b, 0, 0,
      r, g, b + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  /// Vibrance (-1..1) subtle chromatic boost
  static List<double> vibrance(double v) => saturation(v * 0.55);

  /// Warmth (-1 cool .. +1 warm)
  static List<double> warmth(double v) {
    return [
      1 + v * 0.14, 0, 0, 0, v * 14,
      0, 1 + v * 0.03, 0, 0, v * 4,
      0, 0, 1 - v * 0.16, 0, -v * 14,
      0, 0, 0, 1, 0,
    ];
  }

  /// Tint (-1 green .. +1 magenta)
  static List<double> tint(double v) {
    return [
      1 + v * 0.08, 0, 0, 0, v * 8,
      0, 1 - v * 0.12, 0, 0, -v * 10,
      0, 0, 1 + v * 0.08, 0, v * 8,
      0, 0, 0, 1, 0,
    ];
  }

  /// Fade (0..1) lifts blacks for matte film look
  static List<double> fade(double v) {
    final lift = v.clamp(0.0, 1.0) * 48.0;
    final scale = 1.0 - v.clamp(0.0, 1.0) * 0.22;
    return [
      scale, 0, 0, 0, lift,
      0, scale, 0, 0, lift,
      0, 0, scale, 0, lift,
      0, 0, 0, 1, 0,
    ];
  }

  /// Highlights & Shadows approximation via tonal curve gain + lift
  static List<double> highlightsAndShadows(double highlights, double shadows) {
    final gain = 1.0 + highlights * 0.18 - shadows * 0.08;
    final lift = shadows * 28.0 + highlights * 6.0;
    return [
      gain, 0, 0, 0, lift,
      0, gain, 0, 0, lift,
      0, 0, gain, 0, lift,
      0, 0, 0, 1, 0,
    ];
  }

  /// Clarity + Sharpness local micro-contrast boost
  static List<double> clarityAndSharpness(double clarity, double sharpness) {
    final amount = (clarity * 0.25 + sharpness * 0.15).clamp(-0.4, 0.5);
    return contrast(amount);
  }

  /// Duotone mapping matrix between dark & light RGB colors.
  static List<double> duotone(int darkArgb, int lightArgb, double strength) {
    final dr = ((darkArgb >> 16) & 0xFF) / 255.0;
    final dg = ((darkArgb >> 8) & 0xFF) / 255.0;
    final db = (darkArgb & 0xFF) / 255.0;
    final lr = ((lightArgb >> 16) & 0xFF) / 255.0;
    final lg = ((lightArgb >> 8) & 0xFF) / 255.0;
    final lb = (lightArgb & 0xFF) / 255.0;

    final rr = lr - dr;
    final gg = lg - dg;
    final bb = lb - db;

    const rL = 0.299;
    const gL = 0.587;
    const bL = 0.114;

    final mat = <double>[
      rL * rr, gL * rr, bL * rr, 0, dr * 255.0,
      rL * gg, gL * gg, bL * gg, 0, dg * 255.0,
      rL * bb, gL * bb, bL * bb, 0, db * 255.0,
      0, 0, 0, 1, 0,
    ];
    return blendWithIdentity(mat, strength);
  }
}
