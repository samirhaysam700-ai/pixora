import 'adjustment_state.dart';
import 'background_state.dart';
import 'crop_state.dart';
import 'draw_stroke.dart';
import 'editor_layer.dart';
import 'effect_state.dart';

/// Represents a single independent page inside a Canva-style multi-page project.
class EditorPage {
  final String id;
  final String name;
  final String? baseImagePath;
  final String? baseFullResPath;
  final BackgroundState background;
  final AdjustmentState adjustments;
  final String activeFilterId;
  final double filterIntensity;
  final EffectState effects;
  final CropState crop;
  final List<EditorLayer> layers;
  final List<DrawStroke> strokes;
  final String? activeCollageLayoutId;
  final double collageSpacing;
  final double collageRadius;

  const EditorPage({
    required this.id,
    this.name = 'Page',
    this.baseImagePath,
    this.baseFullResPath,
    this.background = const BackgroundState(
      type: BackgroundType.solid,
      solidColor: 0xFFFFFFFF,
    ),
    this.adjustments = const AdjustmentState(),
    this.activeFilterId = 'original',
    this.filterIntensity = 1.0,
    this.effects = const EffectState(),
    this.crop = const CropState(),
    this.layers = const [],
    this.strokes = const [],
    this.activeCollageLayoutId,
    this.collageSpacing = 8.0,
    this.collageRadius = 10.0,
  });

  EditorPage copyWith({
    String? id,
    String? name,
    String? baseImagePath,
    bool clearBaseImage = false,
    String? baseFullResPath,
    BackgroundState? background,
    AdjustmentState? adjustments,
    String? activeFilterId,
    double? filterIntensity,
    EffectState? effects,
    CropState? crop,
    List<EditorLayer>? layers,
    List<DrawStroke>? strokes,
    String? activeCollageLayoutId,
    bool clearCollageLayout = false,
    double? collageSpacing,
    double? collageRadius,
  }) {
    return EditorPage(
      id: id ?? this.id,
      name: name ?? this.name,
      baseImagePath:
          clearBaseImage ? null : (baseImagePath ?? this.baseImagePath),
      baseFullResPath:
          clearBaseImage ? null : (baseFullResPath ?? this.baseFullResPath),
      background: background ?? this.background,
      adjustments: adjustments ?? this.adjustments,
      activeFilterId: activeFilterId ?? this.activeFilterId,
      filterIntensity: filterIntensity ?? this.filterIntensity,
      effects: effects ?? this.effects,
      crop: crop ?? this.crop,
      layers: layers ?? this.layers,
      strokes: strokes ?? this.strokes,
      activeCollageLayoutId: clearCollageLayout
          ? null
          : (activeCollageLayoutId ?? this.activeCollageLayoutId),
      collageSpacing: collageSpacing ?? this.collageSpacing,
      collageRadius: collageRadius ?? this.collageRadius,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseImagePath': baseImagePath,
        'baseFullResPath': baseFullResPath,
        'background': background.toJson(),
        'adjustments': adjustments.toJson(),
        'activeFilterId': activeFilterId,
        'filterIntensity': filterIntensity,
        'effects': effects.toJson(),
        'crop': crop.toJson(),
        'layers': layers.map((l) => l.toJson()).toList(),
        'strokes': strokes.map((s) => s.toJson()).toList(),
        'activeCollageLayoutId': activeCollageLayoutId,
        'collageSpacing': collageSpacing,
        'collageRadius': collageRadius,
      };

  factory EditorPage.fromJson(Map<String, dynamic> json) {
    return EditorPage(
      id: (json['id'] as String?) ?? 'page_1',
      name: (json['name'] as String?) ?? 'Page',
      baseImagePath: json['baseImagePath'] as String?,
      baseFullResPath: json['baseFullResPath'] as String?,
      background: json['background'] is Map<String, dynamic>
          ? BackgroundState.fromJson(json['background'] as Map<String, dynamic>)
          : const BackgroundState(),
      adjustments: json['adjustments'] is Map<String, dynamic>
          ? AdjustmentState.fromJson(json['adjustments'] as Map<String, dynamic>)
          : const AdjustmentState(),
      activeFilterId: (json['activeFilterId'] as String?) ?? 'original',
      filterIntensity: (json['filterIntensity'] as num?)?.toDouble() ?? 1.0,
      effects: json['effects'] is Map<String, dynamic>
          ? EffectState.fromJson(json['effects'] as Map<String, dynamic>)
          : const EffectState(),
      crop: json['crop'] is Map<String, dynamic>
          ? CropState.fromJson(json['crop'] as Map<String, dynamic>)
          : const CropState(),
      layers: (json['layers'] as List? ?? const [])
          .map((e) => EditorLayer.fromJson(e as Map<String, dynamic>))
          .toList(),
      strokes: (json['strokes'] as List? ?? const [])
          .map((e) => DrawStroke.fromJson(e as Map<String, dynamic>))
          .toList(),
      activeCollageLayoutId: json['activeCollageLayoutId'] as String?,
      collageSpacing: (json['collageSpacing'] as num?)?.toDouble() ?? 8.0,
      collageRadius: (json['collageRadius'] as num?)?.toDouble() ?? 10.0,
    );
  }
}
