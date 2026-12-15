import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import '../../collage/models/collage_layout.dart';
import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_state.dart';
import '../../filters/data/filter_presets.dart';
import '../../templates/data/sample_templates.dart';

/// Serializes the active [EditorState] into compact JSON for the AI Agent
/// and optionally captures a downscaled (max 1024px) canvas preview JPEG
/// without blocking the UI thread.
class EditorStateSerializer {
  EditorStateSerializer._();

  static const List<String> curatedFonts = [
    // Arabic Ruqaa & Calligraphy
    'Aref Ruqaa',
    'Aref Ruqaa Ink',
    'Rakkas',
    // Arabic Kufi
    'Reem Kufi',
    'Reem Kufi Ink',
    'Noto Kufi Arabic',
    'Kufam',
    'Qahiri',
    // Arabic Naskh / Classic / Literary
    'Amiri',
    'Amiri Quran',
    'Scheherazade New',
    'Lateef',
    'Katibeh',
    // Arabic Nastaliq / Persian / Diwani feel
    'Gulzar',
    'Noto Nastaliq Urdu',
    // Arabic Display / Handwritten / Promo
    'El Messiri',
    'Marhey',
    'Lemonada',
    'Lalezar',
    'Vibes',
    'Changa',
    'Baloo Bhaijaan 2',
    'Jomhuria',
    // Arabic Modern Sans
    'Cairo',
    'Tajawal',
    'Almarai',
    'Readex Pro',
    'Alexandria',
    'IBM Plex Sans Arabic',
    // English Script / Calligraphy / Handwriting
    'Great Vibes',
    'Dancing Script',
    'Alex Brush',
    'Allura',
    'Sacramento',
    'Pacifico',
    'Caveat',
    'Lobster',
    // English Luxury Serif / Display / Modern
    'Playfair Display',
    'Cinzel',
    'Cormorant Garamond',
    'Abril Fatface',
    'Bebas Neue',
    'Oswald',
    'Montserrat',
    'Poppins',
    'Lora',
    'Inter',
    'Roboto',
  ];

  static String colorToHex(int argb) {
    final hex = (argb & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0').toUpperCase();
    if (hex.startsWith('FF')) {
      return '#${hex.substring(2)}';
    }
    return '#$hex';
  }

  /// Builds a compact JSON-encodable snapshot of the current editor state +
  /// available filters, templates, collage layouts, and fonts.
  static Map<String, dynamic> serialize(
    EditorState state, {
    List<String> extraFonts = const [],
    bool includeCatalogs = true,
  }) {
    final adj = state.adjustments;
    final activeAdj = <String, double>{
      if (adj.brightness != 0) 'brightness': _r(adj.brightness),
      if (adj.contrast != 0) 'contrast': _r(adj.contrast),
      if (adj.saturation != 0) 'saturation': _r(adj.saturation),
      if (adj.vibrance != 0) 'vibrance': _r(adj.vibrance),
      if (adj.exposure != 0) 'exposure': _r(adj.exposure),
      if (adj.highlights != 0) 'highlights': _r(adj.highlights),
      if (adj.shadows != 0) 'shadows': _r(adj.shadows),
      if (adj.warmth != 0) 'warmth': _r(adj.warmth),
      if (adj.tint != 0) 'tint': _r(adj.tint),
      if (adj.sharpness != 0) 'sharpness': _r(adj.sharpness),
      if (adj.clarity != 0) 'clarity': _r(adj.clarity),
      if (adj.vignette != 0) 'vignette': _r(adj.vignette),
      if (adj.grain != 0) 'grain': _r(adj.grain),
      if (adj.fade != 0) 'fade': _r(adj.fade),
      if (adj.blur != 0) 'blur': _r(adj.blur),
    };

    final eff = state.effects;
    final activeEff = <String, dynamic>{
      if (eff.blurAmount > 0) 'blurType': eff.blurType.name,
      if (eff.blurAmount > 0) 'blurAmount': _r(eff.blurAmount),
      if (eff.glitch > 0) 'glitch': _r(eff.glitch),
      if (eff.duotoneEnabled)
        'duotone': {
          'darkColor': colorToHex(eff.duotoneDarkColor),
          'lightColor': colorToHex(eff.duotoneLightColor),
          'strength': _r(eff.duotoneStrength),
        },
      if (eff.halftone > 0) 'halftone': _r(eff.halftone),
      if (eff.doubleExposure > 0) 'doubleExposure': _r(eff.doubleExposure),
      if (eff.lightLeak > 0) 'lightLeak': _r(eff.lightLeak),
      if (eff.overlayType.name != 'none') 'overlayType': eff.overlayType.name,
      if (eff.overlayType.name != 'none')
        'overlayOpacity': _r(eff.overlayOpacity),
      if (eff.mirrorHorizontal) 'mirrorHorizontal': true,
      if (eff.mirrorVertical) 'mirrorVertical': true,
    };

    final bg = state.background;
    final bgJson = <String, dynamic>{
      'type': bg.type.name,
      'solidColor': colorToHex(bg.solidColor),
      if (bg.type.name == 'gradient')
        'gradientColors': bg.gradientColors.map(colorToHex).toList(),
      if (bg.type.name == 'gradient') 'gradientAngle': _r(bg.gradientAngle),
      if (bg.type.name == 'blur') 'blurSigma': _r(bg.blurSigma),
      if (bg.imagePath != null) 'hasImage': true,
    };

    const double logicalW = 360.0;
    final double logicalH =
        logicalW / state.effectiveAspectRatio.clamp(0.25, 4.0);

    final layersJson = <Map<String, dynamic>>[];
    for (int i = 0; i < state.layers.length; i++) {
      final layer = state.layers[i];
      layersJson.add(
        _serializeLayer(
          layer,
          index: i,
          logicalW: logicalW,
          logicalH: logicalH,
          isSelected: layer.id == state.selectedLayerId,
        ),
      );
    }

    final fonts = <String>{...curatedFonts, ...extraFonts}.toList();

    final map = <String, dynamic>{
      'projectId': state.projectId,
      'projectName': state.projectName,
      'canvas': {
        'width': state.canvasWidth,
        'height': state.canvasHeight,
        'logicalWidth': logicalW,
        'logicalHeight': _r(logicalH),
        'aspectRatio': _r(state.effectiveAspectRatio),
        'zoom': _r(state.canvasZoom),
        'hasBasePhoto': state.baseImagePath != null,
        'pageCount': state.pageCount,
        'currentPageIndex': state.currentPageIndex,
        'strokeCount': state.strokes.length,
      },
      'background': bgJson,
      'filter': {
        'id': state.activeFilterId,
        'intensity': _r(state.filterIntensity),
      },
      'adjustments': activeAdj.isEmpty ? {'default': true} : activeAdj,
      'effects': activeEff.isEmpty ? {'none': true} : activeEff,
      'crop': {
        'ratioId': state.crop.ratioId,
        'quarterTurns': state.crop.quarterTurns,
        'flipHorizontal': state.crop.flipHorizontal,
        'flipVertical': state.crop.flipVertical,
        'straightenDegrees': _r(state.crop.straightenDegrees),
      },
      'selectedLayerId': state.selectedLayerId,
      'layers': layersJson,
    };

    if (includeCatalogs) {
      map['availableFilters'] = FilterPresets.all
          .map((f) => {'id': f.id, 'name': f.name, 'category': f.category.name})
          .toList();
      map['availableTemplates'] = SampleTemplates.all
          .take(24)
          .map((t) => {
                'id': t.id,
                'titleEn': t.titleEn,
                'titleAr': t.titleAr,
                'size': '${t.width}x${t.height}',
              })
          .toList();
      map['availableCollages'] = CollageLayouts.all
          .map((c) => {'id': c.id, 'name': c.name, 'cells': c.cells.length})
          .toList();
      map['availableFonts'] = fonts;
    }

    return map;
  }

  static Map<String, dynamic> _serializeLayer(
    EditorLayer l, {
    required int index,
    required double logicalW,
    required double logicalH,
    bool isSelected = false,
  }) {
    final wPct = ((l.width * l.scale) / logicalW).clamp(0.0, 3.0);
    final hPct = ((l.height * l.scale) / logicalH).clamp(0.0, 3.0);
    final m = <String, dynamic>{
      'index': index,
      'id': l.id,
      'type': l.type.name,
      'name': l.name,
      if (isSelected) 'isSelected': true,
      'x': _r(l.x),
      'y': _r(l.y),
      'widthPct': _r(wPct),
      'heightPct': _r(hPct),
      'bounds': {
        'left': _r(l.x - wPct / 2),
        'top': _r(l.y - hPct / 2),
        'right': _r(l.x + wPct / 2),
        'bottom': _r(l.y + hPct / 2),
      },
      'width': _r(l.width),
      'height': _r(l.height),
      'scale': _r(l.scale),
      'rotationDeg': _r(l.rotation * 180.0 / math.pi),
      'opacity': _r(l.opacity),
      'visible': l.visible,
      'locked': l.locked,
      if (l.blendMode != LayerBlendMode.normal) 'blendMode': l.blendMode.name,
      if (l.groupId != null) 'groupId': l.groupId,
    };

    if (l.type == LayerType.text) {
      m['text'] = l.text ?? '';
      m['fontFamily'] = l.fontFamily;
      m['fontSize'] = _r(l.fontSize);
      m['fontWeight'] = l.fontWeight;
      m['color'] = colorToHex(l.color);
      if (l.gradientColors != null && l.gradientColors!.length >= 2) {
        m['gradientColors'] = l.gradientColors!.map(colorToHex).toList();
      }
      if (l.strokeColor != null && l.strokeWidth > 0) {
        m['strokeColor'] = colorToHex(l.strokeColor!);
        m['strokeWidth'] = _r(l.strokeWidth);
      }
      if (l.hasShadow) m['hasShadow'] = true;
      if (l.hasGlow) m['hasGlow'] = true;
      if (l.curveAmount != 0) m['curveAmount'] = _r(l.curveAmount);
      m['textAlign'] = l.textAlign == 0
          ? 'left'
          : (l.textAlign == 2 ? 'right' : 'center');
    } else if (l.type == LayerType.shape) {
      m['shapeKind'] = l.shapeKind.name;
      m['color'] = colorToHex(l.color);
      if (l.strokeColor != null && l.strokeWidth > 0) {
        m['strokeColor'] = colorToHex(l.strokeColor!);
        m['strokeWidth'] = _r(l.strokeWidth);
      }
      m['cornerRadius'] = _r(l.cornerRadius);
    } else if (l.type == LayerType.sticker) {
      m['stickerGlyph'] = l.stickerGlyph ?? '';
    } else if (l.type == LayerType.image) {
      m['hasImage'] = l.imagePath != null && l.imagePath!.isNotEmpty;
      m['imageAspectRatio'] = _r(l.imageAspectRatio);
      m['imageMask'] = l.imageMask.name;
      if (l.cornerRadius > 0) m['cornerRadius'] = _r(l.cornerRadius);
      if (l.strokeColor != null && l.strokeWidth > 0) {
        m['borderColor'] = colorToHex(l.strokeColor!);
        m['borderWidth'] = _r(l.strokeWidth);
      }
      if (l.hasShadow) m['hasShadow'] = true;
      if (l.imageFlipH) m['flipH'] = true;
      if (l.imageFlipV) m['flipV'] = true;
      if (l.imageBrightness != 0) m['brightness'] = _r(l.imageBrightness);
      if (l.imageContrast != 0) m['contrast'] = _r(l.imageContrast);
      if (l.imageSaturation != 0) m['saturation'] = _r(l.imageSaturation);
    }
    return m;
  }

  static double _r(double v) => double.parse(v.toStringAsFixed(3));

  /// Captures a downscaled JPEG preview (max [maxDim] px on longest edge) of
  /// the live editor canvas. Pixel encoding runs in a background isolate so
  /// large canvases never jank or block the UI thread.
  static Future<String?> captureCanvasPreviewBase64(
    GlobalKey? boundaryKey, {
    int maxDim = 1024,
    int jpegQuality = 80,
  }) async {
    try {
      final ctx = boundaryKey?.currentContext;
      if (ctx == null) return null;
      final ro = ctx.findRenderObject();
      if (ro is! RenderRepaintBoundary) return null;
      final logicalLongest = math.max(1.0, math.max(ro.size.width, ro.size.height));
      final ratio = (maxDim / logicalLongest).clamp(0.5, 2.0);
      final uiImage = await ro.toImage(pixelRatio: ratio);
      final w = uiImage.width;
      final h = uiImage.height;
      final rawRgba = await uiImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      uiImage.dispose();
      if (rawRgba == null) return null;

      final bytes = rawRgba.buffer.asUint8List();
      final b64 = await Isolate.run(() {
        var decoded = img.Image.fromBytes(
          width: w,
          height: h,
          bytes: bytes.buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        final longest = math.max(decoded.width, decoded.height);
        if (longest > maxDim) {
          decoded = decoded.width >= decoded.height
              ? img.copyResize(decoded, width: maxDim, interpolation: img.Interpolation.linear)
              : img.copyResize(decoded, height: maxDim, interpolation: img.Interpolation.linear);
        }
        final jpg = img.encodeJpg(decoded, quality: jpegQuality);
        return base64Encode(jpg);
      });
      return b64;
    } catch (_) {
      return null;
    }
  }
}
