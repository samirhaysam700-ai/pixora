enum BlurEffectType { none, gaussian, motion, radial }

enum OverlayEffectType { none, dust, bokeh, rain }

class EffectState {
  final BlurEffectType blurType;
  final double blurAmount; // 0..1
  final double glitch; // 0..1
  final bool duotoneEnabled;
  final int duotoneDarkColor;
  final int duotoneLightColor;
  final double duotoneStrength;
  final double halftone; // 0..1
  final double doubleExposure; // 0..1
  final double lightLeak; // 0..1
  final OverlayEffectType overlayType;
  final double overlayOpacity; // 0..1
  final bool mirrorHorizontal;
  final bool mirrorVertical;

  const EffectState({
    this.blurType = BlurEffectType.none,
    this.blurAmount = 0.0,
    this.glitch = 0.0,
    this.duotoneEnabled = false,
    this.duotoneDarkColor = 0xFF1A0B3B,
    this.duotoneLightColor = 0xFFFF5CA8,
    this.duotoneStrength = 0.75,
    this.halftone = 0.0,
    this.doubleExposure = 0.0,
    this.lightLeak = 0.0,
    this.overlayType = OverlayEffectType.none,
    this.overlayOpacity = 0.55,
    this.mirrorHorizontal = false,
    this.mirrorVertical = false,
  });

  EffectState copyWith({
    BlurEffectType? blurType,
    double? blurAmount,
    double? glitch,
    bool? duotoneEnabled,
    int? duotoneDarkColor,
    int? duotoneLightColor,
    double? duotoneStrength,
    double? halftone,
    double? doubleExposure,
    double? lightLeak,
    OverlayEffectType? overlayType,
    double? overlayOpacity,
    bool? mirrorHorizontal,
    bool? mirrorVertical,
  }) {
    return EffectState(
      blurType: blurType ?? this.blurType,
      blurAmount: blurAmount ?? this.blurAmount,
      glitch: glitch ?? this.glitch,
      duotoneEnabled: duotoneEnabled ?? this.duotoneEnabled,
      duotoneDarkColor: duotoneDarkColor ?? this.duotoneDarkColor,
      duotoneLightColor: duotoneLightColor ?? this.duotoneLightColor,
      duotoneStrength: duotoneStrength ?? this.duotoneStrength,
      halftone: halftone ?? this.halftone,
      doubleExposure: doubleExposure ?? this.doubleExposure,
      lightLeak: lightLeak ?? this.lightLeak,
      overlayType: overlayType ?? this.overlayType,
      overlayOpacity: overlayOpacity ?? this.overlayOpacity,
      mirrorHorizontal: mirrorHorizontal ?? this.mirrorHorizontal,
      mirrorVertical: mirrorVertical ?? this.mirrorVertical,
    );
  }

  Map<String, dynamic> toJson() => {
        'blurType': blurType.name,
        'blurAmount': blurAmount,
        'glitch': glitch,
        'duotoneEnabled': duotoneEnabled,
        'duotoneDarkColor': duotoneDarkColor,
        'duotoneLightColor': duotoneLightColor,
        'duotoneStrength': duotoneStrength,
        'halftone': halftone,
        'doubleExposure': doubleExposure,
        'lightLeak': lightLeak,
        'overlayType': overlayType.name,
        'overlayOpacity': overlayOpacity,
        'mirrorHorizontal': mirrorHorizontal,
        'mirrorVertical': mirrorVertical,
      };

  factory EffectState.fromJson(Map<String, dynamic> json) {
    return EffectState(
      blurType: BlurEffectType.values.firstWhere(
        (e) => e.name == json['blurType'],
        orElse: () => BlurEffectType.none,
      ),
      blurAmount: (json['blurAmount'] as num?)?.toDouble() ?? 0.0,
      glitch: (json['glitch'] as num?)?.toDouble() ?? 0.0,
      duotoneEnabled: (json['duotoneEnabled'] as bool?) ?? false,
      duotoneDarkColor: (json['duotoneDarkColor'] as int?) ?? 0xFF1A0B3B,
      duotoneLightColor: (json['duotoneLightColor'] as int?) ?? 0xFFFF5CA8,
      duotoneStrength: (json['duotoneStrength'] as num?)?.toDouble() ?? 0.75,
      halftone: (json['halftone'] as num?)?.toDouble() ?? 0.0,
      doubleExposure: (json['doubleExposure'] as num?)?.toDouble() ?? 0.0,
      lightLeak: (json['lightLeak'] as num?)?.toDouble() ?? 0.0,
      overlayType: OverlayEffectType.values.firstWhere(
        (e) => e.name == json['overlayType'],
        orElse: () => OverlayEffectType.none,
      ),
      overlayOpacity: (json['overlayOpacity'] as num?)?.toDouble() ?? 0.55,
      mirrorHorizontal: (json['mirrorHorizontal'] as bool?) ?? false,
      mirrorVertical: (json['mirrorVertical'] as bool?) ?? false,
    );
  }
}
