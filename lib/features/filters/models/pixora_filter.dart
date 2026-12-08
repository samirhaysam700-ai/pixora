import '../../../core/utils/color_matrix_utils.dart';

enum FilterCategory {
  popular,
  cinematic,
  vintage,
  portrait,
  bw,
  filmGrain,
  neonCyberpunk,
  pastel,
  moody,
  food,
  travel,
  custom,
}

extension FilterCategoryLabel on FilterCategory {
  String label(bool isAr) {
    switch (this) {
      case FilterCategory.popular:
        return isAr ? 'شائع' : 'Popular';
      case FilterCategory.cinematic:
        return isAr ? 'سينمائي' : 'Cinematic';
      case FilterCategory.vintage:
        return isAr ? 'كلاسيكي' : 'Vintage';
      case FilterCategory.portrait:
        return isAr ? 'بورتريه' : 'Portrait';
      case FilterCategory.bw:
        return isAr ? 'أبيض وأسود' : 'B&W';
      case FilterCategory.filmGrain:
        return isAr ? 'فيلم' : 'Film Grain';
      case FilterCategory.neonCyberpunk:
        return isAr ? 'نيون' : 'Neon';
      case FilterCategory.pastel:
        return isAr ? 'باستيل' : 'Pastel';
      case FilterCategory.moody:
        return isAr ? 'درامي' : 'Moody';
      case FilterCategory.food:
        return isAr ? 'طعام' : 'Food';
      case FilterCategory.travel:
        return isAr ? 'سفر' : 'Travel';
      case FilterCategory.custom:
        return isAr ? 'مخصص' : 'Custom';
    }
  }
}

/// Represents a Pixora filter backed by a 4x5 ColorFilter matrix + optional
/// shader vignette/grain hints and optional LUT asset identifier.
class PixoraFilter {
  final String id;
  final String name;
  final FilterCategory category;
  final List<double> matrix;
  final double defaultGrain;
  final double defaultVignette;
  final bool isCustom;

  const PixoraFilter({
    required this.id,
    required this.name,
    required this.category,
    required this.matrix,
    this.defaultGrain = 0.0,
    this.defaultVignette = 0.0,
    this.isCustom = false,
  });

  /// Returns matrix scaled by [intensity] (0.0 .. 1.0).
  List<double> matrixAt(double intensity) =>
      ColorMatrixUtils.blendWithIdentity(matrix, intensity);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category.name,
        'matrix': matrix,
        'defaultGrain': defaultGrain,
        'defaultVignette': defaultVignette,
        'isCustom': isCustom,
      };

  factory PixoraFilter.fromJson(Map<String, dynamic> json) {
    return PixoraFilter(
      id: json['id'] as String,
      name: json['name'] as String,
      category: FilterCategory.values.firstWhere(
        (c) => c.name == json['category'],
        orElse: () => FilterCategory.custom,
      ),
      matrix: (json['matrix'] as List).map((e) => (e as num).toDouble()).toList(),
      defaultGrain: (json['defaultGrain'] as num?)?.toDouble() ?? 0.0,
      defaultVignette: (json['defaultVignette'] as num?)?.toDouble() ?? 0.0,
      isCustom: (json['isCustom'] as bool?) ?? true,
    );
  }
}
