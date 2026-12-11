import '../../../core/utils/color_matrix_utils.dart';

/// All 15 tonal & creative adjustment controls with JSON persistence.
class AdjustmentState {
  final double brightness; // -1..1
  final double contrast; // -1..1
  final double saturation; // -1..1
  final double vibrance; // -1..1
  final double exposure; // -1..1
  final double highlights; // -1..1
  final double shadows; // -1..1
  final double warmth; // -1..1
  final double tint; // -1..1
  final double sharpness; // 0..1
  final double clarity; // -1..1
  final double vignette; // 0..1
  final double grain; // 0..1
  final double fade; // 0..1
  final double blur; // 0..1

  const AdjustmentState({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.vibrance = 0,
    this.exposure = 0,
    this.highlights = 0,
    this.shadows = 0,
    this.warmth = 0,
    this.tint = 0,
    this.sharpness = 0,
    this.clarity = 0,
    this.vignette = 0,
    this.grain = 0,
    this.fade = 0,
    this.blur = 0,
  });

  bool get hasColorMatrixAdjustments =>
      brightness != 0 ||
      contrast != 0 ||
      saturation != 0 ||
      vibrance != 0 ||
      exposure != 0 ||
      highlights != 0 ||
      shadows != 0 ||
      warmth != 0 ||
      tint != 0 ||
      sharpness != 0 ||
      clarity != 0 ||
      fade != 0;

  bool get isDefault => !hasColorMatrixAdjustments && vignette == 0 && grain == 0 && blur == 0;

  /// Builds the combined 4x5 ColorFilter matrix from all tonal adjustments.
  List<double> toColorMatrix() {
    var m = ColorMatrixUtils.identity();
    if (exposure != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.exposure(exposure), m);
    if (brightness != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.brightness(brightness), m);
    if (contrast != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.contrast(contrast), m);
    if (highlights != 0 || shadows != 0) {
      m = ColorMatrixUtils.multiply(
          ColorMatrixUtils.highlightsAndShadows(highlights, shadows), m);
    }
    if (saturation != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.saturation(saturation), m);
    if (vibrance != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.vibrance(vibrance), m);
    if (warmth != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.warmth(warmth), m);
    if (tint != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.tint(tint), m);
    if (clarity != 0 || sharpness != 0) {
      m = ColorMatrixUtils.multiply(
          ColorMatrixUtils.clarityAndSharpness(clarity, sharpness), m);
    }
    if (fade != 0) m = ColorMatrixUtils.multiply(ColorMatrixUtils.fade(fade), m);
    return m;
  }

  AdjustmentState copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? vibrance,
    double? exposure,
    double? highlights,
    double? shadows,
    double? warmth,
    double? tint,
    double? sharpness,
    double? clarity,
    double? vignette,
    double? grain,
    double? fade,
    double? blur,
  }) {
    return AdjustmentState(
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      vibrance: vibrance ?? this.vibrance,
      exposure: exposure ?? this.exposure,
      highlights: highlights ?? this.highlights,
      shadows: shadows ?? this.shadows,
      warmth: warmth ?? this.warmth,
      tint: tint ?? this.tint,
      sharpness: sharpness ?? this.sharpness,
      clarity: clarity ?? this.clarity,
      vignette: vignette ?? this.vignette,
      grain: grain ?? this.grain,
      fade: fade ?? this.fade,
      blur: blur ?? this.blur,
    );
  }

  Map<String, dynamic> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'vibrance': vibrance,
        'exposure': exposure,
        'highlights': highlights,
        'shadows': shadows,
        'warmth': warmth,
        'tint': tint,
        'sharpness': sharpness,
        'clarity': clarity,
        'vignette': vignette,
        'grain': grain,
        'fade': fade,
        'blur': blur,
      };

  factory AdjustmentState.fromJson(Map<String, dynamic> json) {
    double d(String k) => (json[k] as num?)?.toDouble() ?? 0.0;
    return AdjustmentState(
      brightness: d('brightness'),
      contrast: d('contrast'),
      saturation: d('saturation'),
      vibrance: d('vibrance'),
      exposure: d('exposure'),
      highlights: d('highlights'),
      shadows: d('shadows'),
      warmth: d('warmth'),
      tint: d('tint'),
      sharpness: d('sharpness'),
      clarity: d('clarity'),
      vignette: d('vignette'),
      grain: d('grain'),
      fade: d('fade'),
      blur: d('blur'),
    );
  }
}
