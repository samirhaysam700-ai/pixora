class CropState {
  final String ratioId; // free, 1:1, 4:5, 9:16, 16:9, 3:4
  final int quarterTurns; // 0..3
  final bool flipHorizontal;
  final bool flipVertical;
  final double straightenDegrees; // -45..45
  final double perspectiveX; // -0.35..0.35
  final double perspectiveY; // -0.35..0.35

  const CropState({
    this.ratioId = 'free',
    this.quarterTurns = 0,
    this.flipHorizontal = false,
    this.flipVertical = false,
    this.straightenDegrees = 0.0,
    this.perspectiveX = 0.0,
    this.perspectiveY = 0.0,
  });

  double? get targetAspectRatio {
    switch (ratioId) {
      case '1:1':
        return 1.0;
      case '4:5':
        return 4 / 5;
      case '9:16':
        return 9 / 16;
      case '16:9':
        return 16 / 9;
      case '3:4':
        return 3 / 4;
      default:
        return null;
    }
  }

  CropState copyWith({
    String? ratioId,
    int? quarterTurns,
    bool? flipHorizontal,
    bool? flipVertical,
    double? straightenDegrees,
    double? perspectiveX,
    double? perspectiveY,
  }) {
    return CropState(
      ratioId: ratioId ?? this.ratioId,
      quarterTurns: quarterTurns ?? this.quarterTurns,
      flipHorizontal: flipHorizontal ?? this.flipHorizontal,
      flipVertical: flipVertical ?? this.flipVertical,
      straightenDegrees: straightenDegrees ?? this.straightenDegrees,
      perspectiveX: perspectiveX ?? this.perspectiveX,
      perspectiveY: perspectiveY ?? this.perspectiveY,
    );
  }

  Map<String, dynamic> toJson() => {
        'ratioId': ratioId,
        'quarterTurns': quarterTurns,
        'flipHorizontal': flipHorizontal,
        'flipVertical': flipVertical,
        'straightenDegrees': straightenDegrees,
        'perspectiveX': perspectiveX,
        'perspectiveY': perspectiveY,
      };

  factory CropState.fromJson(Map<String, dynamic> json) {
    return CropState(
      ratioId: (json['ratioId'] as String?) ?? 'free',
      quarterTurns: (json['quarterTurns'] as int?) ?? 0,
      flipHorizontal: (json['flipHorizontal'] as bool?) ?? false,
      flipVertical: (json['flipVertical'] as bool?) ?? false,
      straightenDegrees: (json['straightenDegrees'] as num?)?.toDouble() ?? 0.0,
      perspectiveX: (json['perspectiveX'] as num?)?.toDouble() ?? 0.0,
      perspectiveY: (json['perspectiveY'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
