import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../templates/models/template_model.dart';
import '../models/background_state.dart';
import '../models/editor_layer.dart';

enum DetectedRegionKind { photo, cutout, text, heart, moon }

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
    if (!kIsWeb && !Platform.isAndroid) {
      return _analyzeDesktopFallback(
        imagePath: imagePath,
        sensitivity: sensitivity,
      );
    }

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
        'cutout' => DetectedRegionKind.cutout,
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

  static Future<TableauAnalysisResult> _analyzeDesktopFallback({
    required String imagePath,
    required double sensitivity,
  }) async {
    final raw = await File(imagePath).readAsBytes();
    final analyzed = await Isolate.run(() {
      final dec = img.decodeImage(raw);
      if (dec == null) return null;
      final oriented = img.bakeOrientation(dec);
      final sw = oriented.width;
      final sh = oriented.height;
      final work = img.copyResize(oriented, width: 220);
      final w = work.width;
      final h = work.height;

      // Sample top/bottom background color
      int topR = 0, topG = 0, topB = 0, botR = 0, botG = 0, botB = 0;
      for (int x = 0; x < w; x++) {
        final tp = work.getPixel(x, 2);
        final bp = work.getPixel(x, h - 3);
        topR += tp.r.toInt(); topG += tp.g.toInt(); topB += tp.b.toInt();
        botR += bp.r.toInt(); botG += bp.g.toInt(); botB += bp.b.toInt();
      }
      topR ~/= w; topG ~/= w; topB ~/= w;
      botR ~/= w; botG ~/= w; botB ~/= w;
      final bgColor = 0xFF000000 | (topR << 16) | (topG << 8) | topB;
      final botColor = 0xFF000000 | (botR << 16) | (botG << 8) | botB;
      final bgDiff = (topR - botR).abs() + (topG - botG).abs() + (topB - botB).abs();

      // Connected components differing from background
      final thresh = (42 - sensitivity * 20).clamp(18.0, 50.0);
      final fg = Uint8List(w * h);
      for (int y = 0; y < h; y++) {
        final t = y / math.max(1, h - 1);
        final er = (topR * (1 - t) + botR * t).round();
        final eg = (topG * (1 - t) + botG * t).round();
        final eb = (topB * (1 - t) + botB * t).round();
        for (int x = 0; x < w; x++) {
          final p = work.getPixel(x, y);
          final d = (p.r.toInt() - er).abs() +
              (p.g.toInt() - eg).abs() +
              (p.b.toInt() - eb).abs();
          if (d > thresh * 2.2) fg[y * w + x] = 1;
        }
      }

      final visited = Uint8List(w * h);
      final boxes = <({double x, double y, double w, double h})>[];
      for (int sy = 0; sy < h; sy++) {
        for (int sx = 0; sx < w; sx++) {
          final sIdx = sy * w + sx;
          if (fg[sIdx] == 0 || visited[sIdx] != 0) continue;
          final q = <int>[sIdx];
          visited[sIdx] = 1;
          int head = 0;
          int minX = sx, maxX = sx, minY = sy, maxY = sy;
          while (head < q.length) {
            final cur = q[head++];
            final cx = cur % w;
            final cy = cur ~/ w;
            if (cx < minX) minX = cx;
            if (cx > maxX) maxX = cx;
            if (cy < minY) minY = cy;
            if (cy > maxY) maxY = cy;
            for (int dy = -1; dy <= 1; dy++) {
              final ny = cy + dy;
              if (ny < 0 || ny >= h) continue;
              for (int dx = -1; dx <= 1; dx++) {
                final nx = cx + dx;
                if (nx < 0 || nx >= w) continue;
                final nIdx = ny * w + nx;
                if (fg[nIdx] == 1 && visited[nIdx] == 0) {
                  visited[nIdx] = 1;
                  q.add(nIdx);
                }
              }
            }
          }
          final bw = (maxX - minX + 1) / w;
          final bh = (maxY - minY + 1) / h;
          if (bw >= 0.08 && bh >= 0.06 && bw * bh < 0.78) {
            boxes.add((
              x: ((minX + maxX) * 0.5) / w,
              y: ((minY + maxY) * 0.5) / h,
              w: bw,
              h: bh,
            ));
          }
        }
      }

      return (
        sw: sw,
        sh: sh,
        bgColor: bgColor,
        botColor: botColor,
        isGradient: bgDiff > 45,
        boxes: boxes,
      );
    });
    if (analyzed == null) throw Exception('Cannot decode reference image');
    final regions = analyzed.boxes
        .map(
          (b) => DetectedTableauRegion(
            id: const Uuid().v4(),
            kind: DetectedRegionKind.photo,
            x: b.x.clamp(0.05, 0.95),
            y: b.y.clamp(0.05, 0.95),
            w: b.w.clamp(0.06, 0.92),
            h: b.h.clamp(0.06, 0.92),
          ),
        )
        .toList();
    return TableauAnalysisResult(
      sourceWidth: analyzed.sw,
      sourceHeight: analyzed.sh,
      backgroundType:
          analyzed.isGradient ? BackgroundType.gradient : BackgroundType.solid,
      backgroundColor: analyzed.bgColor,
      gradientColors: [analyzed.bgColor, analyzed.botColor],
      regions: regions,
    );
  }

  /// Extracts crisp HD transparent PNG cutouts for every detected non-photo element
  /// (Arabic/English quote cards, calligraphy badges, moon, hearts, stickers) plus
  /// optionally the photo crops AND a clean reconstructed copy of the original background!
  static Future<({String? cleanBgPath, Map<String, String> cutoutPaths})>
      deconstructDesignAssets({
    required String imagePath,
    required List<DetectedTableauRegion> regions,
    double sensitivity = 0.50,
    bool includePhotoCrops = false,
    bool reconstructBackground = true,
  }) async {
    Directory docs;
    try {
      docs = await getApplicationDocumentsDirectory();
    } catch (_) {
      docs = Directory.systemTemp;
    }
    final sessionId = const Uuid().v4().substring(0, 12);
    final outDir = Directory('${docs.path}/warda_deconstruct/$sessionId');
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }

    if (!kIsWeb && Platform.isAndroid) {
      final rawRegions = regions
          .map(
            (r) => {
              'id': r.id,
              'kind': r.kind.name,
              'x': r.x,
              'y': r.y,
              'w': r.w,
              'h': r.h,
              'rotation': r.rotation,
            },
          )
          .toList();

      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'deconstructTableauAssets',
        {
          'imagePath': imagePath,
          'outputDir': outDir.path,
          'sensitivity': sensitivity,
          'includePhotoCrops': includePhotoCrops,
          'reconstructBackground': reconstructBackground,
          'regions': rawRegions,
        },
      );
      if (res != null) {
        final cleanBg = res['cleanBgPath'] as String?;
        final rawMap = res['cutouts'] as Map<dynamic, dynamic>? ?? const {};
        final map = <String, String>{};
        rawMap.forEach((k, v) {
          if (k is String && v is String && v.isNotEmpty) {
            map[k] = v;
          }
        });
        return (cleanBgPath: cleanBg, cutoutPaths: map);
      }
    }

    // Pure-Dart fallback for Windows/Desktop/iOS
    final rawBytes = await File(imagePath).readAsBytes();
    final regionSpecs = regions
        .map((r) => (
              id: r.id,
              kind: r.kind.name,
              x: r.x,
              y: r.y,
              w: r.w,
              h: r.h,
            ))
        .toList();
    final outPathStr = outDir.path;
    final map = await Isolate.run(() {
      final dec = img.decodeImage(rawBytes);
      if (dec == null) return <String, String>{};
      final oriented = img.bakeOrientation(dec);
      final ow = oriented.width;
      final oh = oriented.height;
      final out = <String, String>{};
      int idx = 0;
      for (final r in regionSpecs) {
        if (r.kind == 'photo' && !includePhotoCrops) continue;
        if (r.kind == 'text') continue;
        final x0 = ((r.x - r.w * 0.5) * ow).round().clamp(0, ow - 1);
        final y0 = ((r.y - r.h * 0.5) * oh).round().clamp(0, oh - 1);
        final cw = (r.w * ow).round().clamp(4, ow - x0);
        final ch = (r.h * oh).round().clamp(4, oh - y0);
        final cropped = img.copyCrop(oriented, x: x0, y: y0, width: cw, height: ch);
        final file = File('$outPathStr/el_${idx++}.png');
        file.writeAsBytesSync(img.encodePng(cropped));
        out[r.id] = file.path;
      }
      return out;
    });
    return (cleanBgPath: null, cutoutPaths: map);
  }

  /// Converts the analyzed/user-tuned regions into a 1:1 deconstructed [TemplateModel]:
  /// - Preserves the REAL clean original background when [useOriginalBackground] is true
  /// - Preserves EVERY quote card, calligraphy badge, moon, heart & sticker as crisp HD
  ///   transparent PNG cutout layers (`DetectedRegionKind.cutout`) at exact 1:1 positions!
  /// - Turns photo frames into either empty interactive slots (Template mode) OR pre-filled
  ///   cropped original photos (Full Edit / Deconstruct mode when [keepOriginalPhotos] is true)!
  static TemplateModel buildEmptyTemplate({
    required TableauAnalysisResult analysis,
    required List<DetectedTableauRegion> regions,
    required String titleAr,
    required bool includePhotos,
    required bool includeTexts,
    required bool includeDecor,
    required bool forceWhiteBorders,
    required BackgroundType backgroundTypeOverride,
    String? cleanBgPath,
    Map<String, String> cutoutPaths = const {},
    bool keepOriginalPhotos = false,
    bool useOriginalBackground = true,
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

    final hasCleanRealBg = useOriginalBackground &&
        cleanBgPath != null &&
        cleanBgPath.isNotEmpty &&
        File(cleanBgPath).existsSync();

    final bg = hasCleanRealBg
        ? BackgroundState(
            type: BackgroundType.image,
            imagePath: cleanBgPath,
            solidColor: analysis.backgroundColor,
            gradientColors: analysis.gradientColors,
          )
        : BackgroundState(
            type: backgroundTypeOverride,
            solidColor: backgroundTypeOverride == BackgroundType.starryNight
                ? 0xFF06060A
                : analysis.backgroundColor,
            gradientColors: analysis.gradientColors,
            gradientAngle: 90.0,
          );

    final layers = <EditorLayer>[];
    int photoNum = 0;
    int cutoutNum = 0;
    int textNum = 0;

    // 1. Photo Frames (bottom z-order: empty template slots OR cropped original photos!)
    if (includePhotos) {
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.photo)) {
        photoNum++;
        final useBorder = !keepOriginalPhotos && (forceWhiteBorders || r.hasBorder);
        final croppedPhoto = keepOriginalPhotos ? cutoutPaths[r.id] : null;
        final wPx = (r.w * refW).clamp(32.0, refW * 0.98);
        final hPx = (r.h * refH).clamp(32.0, refH * 0.98);
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'إطار صورة $photoNum',
            type: LayerType.image,
            isCollageCell: true,
            imagePath: croppedPhoto,
            fullResImagePath: croppedPhoto,
            imageAspectRatio: wPx / math.max(1.0, hPx),
            x: r.x,
            y: r.y,
            width: wPx,
            height: hPx,
            rotation: r.rotation,
            cornerRadius: keepOriginalPhotos
                ? 3.0
                : (r.rotation.abs() > 0.02 ? 2.5 : 4.5),
            strokeColor: useBorder ? r.borderColor : null,
            strokeWidth: useBorder ? (r.borderWidth > 0 ? r.borderWidth : 3.5) : 0.0,
            hasShadow: !keepOriginalPhotos,
          ),
        );
      }
    }

    // 2. Real HD Transparent Cutouts (exact quotes, calligraphy badges, moon, hearts, stickers!)
    if (includeDecor) {
      for (final r in regions.where((e) => e.kind == DetectedRegionKind.cutout)) {
        final path = cutoutPaths[r.id];
        if (path == null || path.isEmpty) continue;
        cutoutNum++;
        // Match the slight padding used during transparent cutout extraction
        final padFrac = 0.008;
        final wPx = ((r.w + padFrac) * refW).clamp(16.0, refW * 0.98);
        final hPx = ((r.h + padFrac) * refH).clamp(14.0, refH * 0.98);
        layers.add(
          EditorLayer(
            id: const Uuid().v4(),
            name: 'عنصر مقصوص $cutoutNum',
            type: LayerType.image,
            isCollageCell: false,
            imagePath: path,
            fullResImagePath: path,
            imageAspectRatio: wPx / math.max(1.0, hPx),
            x: r.x,
            y: r.y,
            width: wPx,
            height: hPx,
            rotation: r.rotation,
            cornerRadius: 0.0,
            strokeWidth: 0.0,
            hasShadow: false,
          ),
        );
      }
    }

    // 3. Optional Moon / Heart Stickers (if user explicitly switched a box to emoji decor)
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
            effectColor: 0xFFFFFFFF,
            effectIntensity: 0.50,
          ),
        );
      }
    }

    // 4. Optional Editable Typed Text (only if user explicitly switches a box to editable text!)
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
            effectColor: 0xFFFFFFFF,
            effectIntensity: 0.50,
          ),
        );
      }
    }

    // 5. Optional Decorative Hearts (if user explicitly switched a box to heart sticker)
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
            effectColor: 0xFFFFFFFF,
            effectIntensity: 0.50,
          ),
        );
      }
    }

    final cleanTitle = titleAr.trim().isEmpty
        ? (keepOriginalPhotos
            ? 'تصميم مفكك ($photoNum صور • $cutoutNum عنصر)'
            : 'قالب محاكاة ($photoNum صور • $cutoutNum عنصر)')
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
