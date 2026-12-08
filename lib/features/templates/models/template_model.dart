import '../../editor/models/background_state.dart';
import '../../editor/models/editor_layer.dart';

/// JSON-driven graphic design template schema.
/// New templates can be fetched from a remote JSON endpoint without app updates.
class TemplateModel {
  final String id;
  final String titleEn;
  final String titleAr;
  final String categoryId; // ig_post, story, yt_thumb, logo, poster, cv, fb_cover, a4
  final int width;
  final int height;
  final bool isPro;
  final BackgroundState background;
  final List<EditorLayer> layers;

  const TemplateModel({
    required this.id,
    required this.titleEn,
    required this.titleAr,
    required this.categoryId,
    required this.width,
    required this.height,
    this.isPro = false,
    required this.background,
    required this.layers,
  });

  String title(bool isAr) => isAr ? titleAr : titleEn;
  double get aspectRatio => width / height;

  Map<String, dynamic> toJson() => {
        'id': id,
        'titleEn': titleEn,
        'titleAr': titleAr,
        'categoryId': categoryId,
        'width': width,
        'height': height,
        'isPro': isPro,
        'background': background.toJson(),
        'layers': layers.map((l) => l.toJson()).toList(),
      };

  factory TemplateModel.fromJson(Map<String, dynamic> json) {
    return TemplateModel(
      id: json['id'] as String,
      titleEn: json['titleEn'] as String,
      titleAr: json['titleAr'] as String,
      categoryId: json['categoryId'] as String,
      width: (json['width'] as int?) ?? 1080,
      height: (json['height'] as int?) ?? 1080,
      isPro: (json['isPro'] as bool?) ?? false,
      background: BackgroundState.fromJson(
        Map<String, dynamic>.from(json['background'] as Map),
      ),
      layers: (json['layers'] as List)
          .map((e) => EditorLayer.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }
}
