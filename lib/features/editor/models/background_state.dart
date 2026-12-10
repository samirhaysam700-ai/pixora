enum BackgroundType { transparent, solid, gradient, image, blur, starryNight }

class BackgroundState {
  final BackgroundType type;
  final int solidColor;
  final List<int> gradientColors;
  final double gradientAngle;
  final String? imagePath;
  final double blurSigma;
  final bool foregroundCutoutActive;

  const BackgroundState({
    this.type = BackgroundType.solid,
    this.solidColor = 0xFFFFFFFF,
    this.gradientColors = const [0xFF7C5CFF, 0xFFFF5CA8],
    this.gradientAngle = 45.0,
    this.imagePath,
    this.blurSigma = 14.0,
    this.foregroundCutoutActive = false,
  });

  BackgroundState copyWith({
    BackgroundType? type,
    int? solidColor,
    List<int>? gradientColors,
    double? gradientAngle,
    String? imagePath,
    double? blurSigma,
    bool? foregroundCutoutActive,
  }) {
    return BackgroundState(
      type: type ?? this.type,
      solidColor: solidColor ?? this.solidColor,
      gradientColors: gradientColors ?? this.gradientColors,
      gradientAngle: gradientAngle ?? this.gradientAngle,
      imagePath: imagePath ?? this.imagePath,
      blurSigma: blurSigma ?? this.blurSigma,
      foregroundCutoutActive: foregroundCutoutActive ?? this.foregroundCutoutActive,
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'solidColor': solidColor,
        'gradientColors': gradientColors,
        'gradientAngle': gradientAngle,
        'imagePath': imagePath,
        'blurSigma': blurSigma,
        'foregroundCutoutActive': foregroundCutoutActive,
      };

  factory BackgroundState.fromJson(Map<String, dynamic> json) {
    return BackgroundState(
      type: BackgroundType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => BackgroundType.solid,
      ),
      solidColor: (json['solidColor'] as int?) ?? 0xFFFFFFFF,
      gradientColors: (json['gradientColors'] as List?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          const [0xFF7C5CFF, 0xFFFF5CA8],
      gradientAngle: (json['gradientAngle'] as num?)?.toDouble() ?? 45.0,
      imagePath: json['imagePath'] as String?,
      blurSigma: (json['blurSigma'] as num?)?.toDouble() ?? 14.0,
      foregroundCutoutActive: (json['foregroundCutoutActive'] as bool?) ?? false,
    );
  }
}
