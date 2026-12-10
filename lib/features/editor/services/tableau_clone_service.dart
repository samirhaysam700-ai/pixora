import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../templates/models/template_model.dart';
import '../models/background_state.dart';
import '../models/editor_layer.dart';

enum DetectedRegionKind { photo, text, heart, moon }

class DetectedTableauRegion {
  final String id;
  final DetectedRegionKind kind;
  final double x; // normalized center 0..1
  final double y; // normalized center 0..1
  final double w; // normalized width 0..1
  final double h; // normalized height 0..1
  final double rotation; // radians
  final bool hasBorder;
  final int borderColor;
  final double borderWidth;
  final int color;
  final int? bgColor;

  const DetectedTableauRegion({
    required this.id,
    required this.kind,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.rotation = 0.0,
    this.hasBorder = true,
    this.borderColor = 0xFFFFFFFF,
    this.borderWidth = 3.5,
    this.color = 0xFFFFFFFF,
    this.bgColor,
  });

  DetectedTableauRegion copyWith({
    DetectedRegionKind? kind,
    double? x,
    double? y,
    double? w,
    double? h,
    double? rotation,
    bool? hasBorder,
    int? borderColor,
    double? borderWidth,
    int? color,
    int? bgColor,
  }) =>
      DetectedTableauRegion(
        id: id,
        kind: kind ?? this.kind,
        x: x ?? this.x,
        y: y ?? this.y,
        w: w ?? this.w,
        h: h ?? this.h,
        rotation: rotation ?? this.rotation,
        hasBorder: hasBorder ?? this.hasBorder,
        borderColor: borderColor ?? this.borderColor,
        borderWidth: borderWidth ?? this.borderWidth,
        color: color ?? this.color,
        bgColor: bgColor ?? this.bgColor,
      );
}

class TableauAnalysisResult {
  final int sourceWidth;
  final int sourceHeight;
  final BackgroundType backgroundType;
  final int backgroundColor;
  final List<int> gradientColors;
  final List<DetectedTableauRegion> regions;

  const TableauAnalysisResult({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.backgroundType,
    required this.backgroundColor,
    required this.gradientColors,
    required this.regions,
  });
}

/// On-device reference tableau / collage layout analyzer & empty-template generator.
class TableauCloneService {
  TableauCloneService._();

  static const MethodChannel _channel =
      MethodChannel('com.pixora.app/bg_remover');

  static Future<TableauAnalysisResult> analyzeReferenceImage({
    required String imagePath,
    double sensitivity = 0.50,
  }) async {
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'analyzeTableauLayout',
      {
        'imagePath': imagePath,
        'sensitivity': sensitivity,
      },
    );
    if (res == null) {
      throw Exception('Empty layout analysis result');
    }

    final sw = (res['sourceWidth'] as num?)?.toInt() ?? 1080;
    final sh = (res['sourceHeight'] as num?)?.toInt() ?? 1528;
    final bgTypeStr = (res['backgroundType'] as String?) ?? 'solid';
    final bgType = bgTypeStr == 'starryNight'
        ? BackgroundType.starryNight
        : bgTypeStr == 'gradient'
            ? BackgroundType.gradient
            : BackgroundType.solid;
    final bgColor =
        ((res['backgroundColor'] as num?)?.toInt() ?? 0xFF06060A) | 0xFF000000;
    final gradRaw = (res['gradientColors'] as List<dynamic>? ?? const [])
        .map((e) => ((e as num).toInt()) | 0xFF000000)
        .toList();

    final rawEls = (res['elements'] as List<dynamic>? ?? const []);
    final regions = <DetectedTableauRegion>[];
    for (final raw in rawEls) {
      if (raw is! Map) continue;
      final kindStr = (raw['kind'] as String?) ?? 'photo';
      final kind = switch (kindStr) {
        'text' => DetectedRegionKind.text,
        'heart' => DetectedRegionKind.heart,
        'moon' => DetectedRegionKind.moon,
        _ => DetectedRegionKind.photo,
      };
      regions.add(
        DetectedTableauRegion(
          id: const Uuid().v4(),
          kind: kind,
          x: ((raw['x'] as num?)?.toDouble() ?? 0.5).clamp(0.03, 0.97),
          y: ((raw['y'] as num?)?.toDouble() ?? 0.5).clamp(0.03, 0.97),
          w: ((raw['w'] as num?)?.toDouble() ?? 0.25).clamp(0.03, 0.96),
          h: ((raw['h'] as num?)?.toDouble() ?? 0.25).clamp(0.03, 0.96),
          rotation: (raw['rotation'] as num?)?.toDouble() ?? 0.0,
          hasBorder: (raw['hasBorder'] as bool?) ?? true,
          borderColor:
              ((raw['borderColor'] as num?)?.toInt() ?? 0xFFFFFFFF) | 0xFF000000,
          borderWidth: (raw['borderWidth'] as num?)?.toDouble() ?? 3.5,
          color:
              ((raw['color'] as num?)?.toInt() ?? 0xFFFFFFFF) | 0xFF000000,
          bgColor: raw['bgColor'] != null
              ? (((raw['bgColor'] as num).toInt()) | 0xFF000000)
              : null,
        ),
      );
    }

    return TableauAnalysisResult(
      sourceWidth: sw,
      sourceHeight: sh,
      backgroundType: bgType,
      backgroundColor: bgColor,
      gradientColors: gradRaw.length >= 2
          ? gradRaw
          : [bgColor, bgColor],
      regions: regions,
    );
  }

  /// Converts the analyzed/user-tuned regions into a ready-to-use empty photo-frame
  /// [TemplateModel] matching the exact proportions, borders, tilt angles, quotes & backdrop!
  static TemplateModel buildEmptyTemplate({
    required TableauAnalysisResult analysis,
    required List<DetectedTableauRegion> regions,
    required String titleAr,
    required bool includePhotos,
    required bool includeTexts,
    required bool includeDecor,
    required bool forceWhiteBorders,
    required BackgroundType backgroundTypeOverride,
  }) {
    final ratio = analysis.sourceWidth / math.max(1, analysis.sourceHeight);
    int canvasW;
    int canvasH;
    if (ratio >= 0.65 && ratio <= 0.78) {
      // Standard A4 / A3 Portrait print ratio (300 DPI)
      canvasW = 2480;
      canvasH = 3508;
    } else if (ratio >= 0.92 && ratio <= 1.08) {
      canvasW = 2000;
      canvasH = 2000;
    } else if (ratio >= 0.50 && ratio <= 0.62) {
      canvasW = 1080;
      canvasH = 1920;
    } else if (ratio > 1.08) {
      canvasW = 2480;
      canvasH = (2480 / ratio).round().clamp(1000, 3600);
    } else {
      canvasH = 3200;
      canvasW = (3200 * ratio).round().clamp(1000, 3200);
    }

    const double refW = 360.0;
    final double refH = refW / (canvasW / canvasH);

    final bg = BackgroundState(
      type: backgroundTypeOverride,
      solidColor: backgroundTypeOverride == BackgroundType.starryNight
          ? 0xFF06060A
          : analysis.backgroundColor,
      gradientColors: analysis.gradientColors,
      gradientAngle: 90.0,
    );

    final layers = <EditorLayer>[];
    int photoNum = 0;
    int textNum = 0;

    // 1. Empty interactive Photo Frames first (bottom z-order)
    if (includePhotos) {
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.photo)) {
        photoNum++;
        final useBorder = forceWhiteBorders || r.hasBorder;
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'إطار صورة $photoNum',
            type: LayerType.image,
            isCollageCell: true,
            imagePath: null,
            x: r.x,
            y: r.y,
            width: (r.w * refW).clamp(32.0, refW * 0.95),
            height: (r.h * refH).clamp(32.0, refH * 0.95),
            rotation: r.rotation,
            cornerRadius: r.rotation.abs() > 0.02 ? 2.5 : 4.0,
            strokeColor: useBorder ? r.borderColor : null,
            strokeWidth: useBorder ? (r.borderWidth > 0 ? r.borderWidth : 3.5) : 0.0,
            hasShadow: true,
          ),
        );
      }
    }

    // 2. Moon / circular accent stickers
    if (includeDecor) {
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.moon)) {
        final sz = (math.min(r.w * refW, r.h * refH) * 0.92).clamp(36.0, 90.0);
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'القمر',
            type: LayerType.sticker,
            stickerGlyph: '🌕',
            x: r.x,
            y: r.y,
            fontSize: sz,
            hasGlow: true,
            textEffect: 'neon',
            effectColor: 0xFFE2E8F0,
            effectIntensity: 0.6,
          ),
        );
      }
    }

    // 3. Editable Arabic Text / Quote Placeholders
    if (includeTexts) {
      const sampleQuotes = [
        'اكتب عبارتك هنا',
        'دمت لي شيئاً جميلاً لا ينتهي',
        'أجمل الذكريات',
        'لك قلبي وما بقلبي إلا أنت',
        'أغلى الغاليين',
      ];
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.text)) {
        final phrase = sampleQuotes[textNum % sampleQuotes.length];
        textNum++;
        final estFont = (r.h * refH * 0.42).clamp(11.0, 26.0);
        final isLightBg = r.bgColor != null;
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'نص $textNum',
            type: LayerType.text,
            text: phrase,
            x: r.x,
            y: r.y,
            rotation: r.rotation,
            fontFamily: 'Aref Ruqaa',
            fontSize: estFont,
            fontWeight: 700,
            color: r.color,
            backgroundColor: r.bgColor,
            hasGlow: !isLightBg && r.color == 0xFFFFFFFF,
            textEffect: (!isLightBg && r.color == 0xFFFFFFFF) ? 'neon' : 'none',
            effectColor: 0x99FFFFFF,
            effectIntensity: 0.4,
          ),
        );
      }
    }

    // 4. Decorative Hearts
    if (includeDecor) {
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.heart)) {
        final sz = (math.min(r.w * refW, r.h * refH) * 0.9).clamp(13.0, 24.0);
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'قلب',
            type: LayerType.sticker,
            stickerGlyph: '❤️',
            x: r.x,
            y: r.y,
            fontSize: sz,
            hasGlow: true,
            effectColor: 0xFFFF2E55,
            effectIntensity: 0.4,
          ),
        );
      }
    }

    final cleanTitle = titleAr.trim().isEmpty
        ? 'تابلوه مخصص ($photoNum صور)'
        : titleAr.trim();

    return TemplateModel(
      id: 'cloned_${const Uuid().v4()}',
      titleEn: cleanTitle,
      titleAr: cleanTitle,
      categoryId: 'custom_cloned',
      width: canvasW,
      height: canvasH,
      isPro: false,
      background: bg,
      layers: layers,
    );
  }
}
