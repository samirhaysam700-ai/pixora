import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/utils/color_matrix_utils.dart';
import '../../../core/utils/image_helper.dart';
import '../models/draw_stroke.dart';
import '../models/editor_layer.dart';
import '../models/effect_state.dart';
import '../providers/custom_fonts_provider.dart';

/// Positive file-existence cache to avoid synchronous POSIX `stat()` syscalls
/// on every single 60fps canvas drag/zoom frame.
final Set<String> _existingFilePathCache = <String>{};

bool cachedFileExistsSync(String? path) {
  if (path == null || path.isEmpty) return false;
  if (_existingFilePathCache.contains(path)) return true;
  if (File(path).existsSync()) {
    if (_existingFilePathCache.length > 256) {
      _existingFilePathCache.clear();
    }
    _existingFilePathCache.add(path);
    return true;
  }
  return false;
}

void invalidateCachedFilePath(String path) {
  _existingFilePathCache.remove(path);
}

/// Bounded LRU cache for [measureTextLayerBox] so dragging/zooming never runs
/// redundant HarfBuzz/Skia TextPainter.layout() calls on untouched text layers!
final Map<String, Size> _textMeasureCache = <String, Size>{};
final RegExp _arabicScriptRegex = RegExp(r'[\u0600-\u06FF]');

/// Resolves any of warda editor's built-in 96 Google Fonts OR user-imported TTF/OTF fonts.
TextStyle resolvePixoraFont(
  String fontFamily, {
  required double fontSize,
  required FontWeight fontWeight,
  required Color color,
  bool italic = false,
  bool underline = false,
  double letterSpacing = 0.0,
  double height = 1.25,
  List<Shadow>? shadows,
  Paint? foreground,
}) {
  final base = TextStyle(
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: foreground == null ? color : null,
    foreground: foreground,
    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
    decoration: underline ? TextDecoration.underline : TextDecoration.none,
    decorationColor: color,
    letterSpacing: letterSpacing,
    height: height,
    shadows: shadows,
  );
  if (CustomFontsNotifier.loadedFamilies.contains(fontFamily)) {
    return base.copyWith(fontFamily: fontFamily);
  }
  try {
    return GoogleFonts.getFont(fontFamily, textStyle: base);
  } catch (_) {
    return base;
  }
}

/// 34 verified Arabic Google Fonts
const List<String> arabicFontCatalog = [
  'Cairo',
  'Tajawal',
  'Amiri',
  'Almarai',
  'Changa',
  'El Messiri',
  'Harmattan',
  'IBM Plex Sans Arabic',
  'Lalezar',
  'Lateef',
  'Lemonada',
  'Mada',
  'Markazi Text',
  'Mirza',
  'Noto Kufi Arabic',
  'Noto Naskh Arabic',
  'Noto Sans Arabic',
  'Readex Pro',
  'Reem Kufi',
  'Rubik',
  'Scheherazade New',
  'Vazirmatn',
  'Aref Ruqaa',
  'Baloo Bhaijaan 2',
  'Cairo Play',
  'Gulzar',
  'Kufam',
  'Marhey',
  'Qahiri',
  'Rakkas',
  'Ruwudu',
  'Amiri Quran',
  'Blaka',
  'Alexandria',
];

/// 62 verified Latin Display, Script, Calligraphy, Modern Sans & Serif Google Fonts
const List<String> latinFontCatalog = [
  'Inter',
  'Poppins',
  'Montserrat',
  'Playfair Display',
  'Space Grotesk',
  'Oswald',
  'Bebas Neue',
  'Orbitron',
  'Raleway',
  'Lato',
  'Open Sans',
  'Roboto',
  'Merriweather',
  'Lora',
  'Cinzel',
  'Abril Fatface',
  'Righteous',
  'Pacifico',
  'Dancing Script',
  'Great Vibes',
  'Satisfy',
  'Lobster',
  'Permanent Marker',
  'Bangers',
  'Anton',
  'Archivo Black',
  'Syne',
  'Outfit',
  'Plus Jakarta Sans',
  'DM Sans',
  'JetBrains Mono',
  'Alex Brush',
  'Allura',
  'Caveat',
  'Sacramento',
  'Courgette',
  'Kaushan Script',
  'Shadows Into Light',
  'Indie Flower',
  'Patrick Hand',
  'Amatic SC',
  'Comfortaa',
  'Fredoka',
  'Quicksand',
  'Nunito',
  'Ubuntu',
  'Manrope',
  'Sora',
  'Urbanist',
  'Bricolage Grotesque',
  'Cormorant Garamond',
  'DM Serif Display',
  'Bodoni Moda',
  'Yeseva One',
  'Ultra',
  'Staatliches',
  'Black Ops One',
  'Monoton',
  'Press Start 2P',
  'Audiowide',
  'Cinzel Decorative',
  'Prata',
];

const List<String> pixoraFontCatalog = [
  ...arabicFontCatalog,
  ...latinFontCatalog,
];

/// Renders a single [EditorLayer] (Image with true uncropped Canva pan/zoom/mask, Text, Shape, Sticker).
class LayerContentWidget extends StatelessWidget {
  final EditorLayer layer;
  final double canvasScale;
  final bool hidePlaceholders;
  final List<double>? photoColorMatrix;

  const LayerContentWidget({
    super.key,
    required this.layer,
    this.canvasScale = 1.0,
    this.hidePlaceholders = false,
    this.photoColorMatrix,
  });

  @override
  Widget build(BuildContext context) {
    Widget child;
    switch (layer.type) {
      case LayerType.image:
        child = _buildImage();
      case LayerType.text:
        child = _buildText();
      case LayerType.shape:
        child = _buildShape();
      case LayerType.sticker:
        child = _buildSticker();
    }

    if (layer.blendMode != LayerBlendMode.normal) {
      child = ColorFiltered(
        colorFilter: ColorFilter.mode(
          Colors.white.withValues(alpha: layer.opacity),
          layer.blendMode.toFlutterBlendMode(),
        ),
        child: child,
      );
    }

    final clampedOpacity = layer.opacity.clamp(0.0, 1.0);
    if (clampedOpacity >= 0.999) {
      return child;
    }
    return Opacity(
      opacity: clampedOpacity,
      child: child,
    );
  }

  List<double>? _composePerLayerImageMatrix() {
    final hasPerLayer = layer.imageBrightness != 0 ||
        layer.imageContrast != 0 ||
        layer.imageSaturation != 0 ||
        layer.imageSharpness != 0;
    if (!hasPerLayer && photoColorMatrix == null) return null;

    var mat = photoColorMatrix ?? ColorMatrixUtils.identity();
    if (layer.imageBrightness != 0) {
      mat = ColorMatrixUtils.multiply(
          ColorMatrixUtils.brightness(layer.imageBrightness), mat);
    }
    if (layer.imageContrast != 0) {
      mat = ColorMatrixUtils.multiply(
          ColorMatrixUtils.contrast(layer.imageContrast), mat);
    }
    if (layer.imageSaturation != 0) {
      mat = ColorMatrixUtils.multiply(
          ColorMatrixUtils.saturation(layer.imageSaturation), mat);
    }
    if (layer.imageSharpness != 0) {
      mat = ColorMatrixUtils.multiply(
          ColorMatrixUtils.clarityAndSharpness(0, layer.imageSharpness), mat);
    }
    return mat;
  }

  Widget _buildImage() {
    final path = layer.imagePath;
    final w = layer.width * canvasScale;
    final h = layer.height * canvasScale;

    Widget inner;
    if (cachedFileExistsSync(path)) {
      inner = _CanvaUncroppedPhoto(
        path: path!,
        frameWidth: w,
        frameHeight: h,
        hintAspectRatio: layer.imageAspectRatio,
        imageScale: layer.imageScale,
        imageOffsetX: layer.imageOffsetX,
        imageOffsetY: layer.imageOffsetY,
        flipH: layer.imageFlipH,
        flipV: layer.imageFlipV,
      );
      if (layer.imageBlur > 0.01) {
        final sigma = layer.imageBlur * 14.0;
        inner = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: inner,
        );
      }
      final combinedMat = _composePerLayerImageMatrix();
      if (combinedMat != null) {
        inner = ColorFiltered(
          colorFilter: ColorFilter.matrix(combinedMat),
          child: inner,
        );
      }
    } else {
      inner = Container(
        width: w,
        height: h,
        decoration: hidePlaceholders
            ? null
            : const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFECEAF8), Color(0xFFDDD8F3)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
        child: hidePlaceholders
            ? null
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: EdgeInsets.all(
                          (math.min(w, h) * 0.08).clamp(5.0, 12.0)),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.78),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.add_photo_alternate_rounded,
                        color: const Color(0xFF7C3AED),
                        size: (math.min(w, h) * 0.24).clamp(16.0, 34.0),
                      ),
                    ),
                    if (w > 64 && h > 56) ...[
                      const SizedBox(height: 5),
                      Text(
                        'اضغط لإضافة صورة',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: (w * 0.085).clamp(7.5, 11.5),
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF4C3A7A),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      );
    }

    final double outerRadius = layer.cornerRadius * canvasScale;
    final bool hasBorder = layer.strokeWidth > 0 && layer.strokeColor != null;
    final double borderW = hasBorder ? layer.strokeWidth * canvasScale : 0.0;
    final bool isCircle = layer.imageMask == ImageMaskShape.circle;
    final bool isCustomMask = layer.imageMask == ImageMaskShape.arch ||
        layer.imageMask == ImageMaskShape.star ||
        layer.imageMask == ImageMaskShape.hexagon;

    // Apply Frame Mask Shape (rect with cornerRadius, circle, arch, star, hexagon)
    // and paint border as a FOREGROUND overlay so the image sits 100% flush under
    // the border with ZERO corner rounding gap or sub-pixel hairline!
    Widget framed;
    switch (layer.imageMask) {
      case ImageMaskShape.rect:
        framed = ClipRRect(
          borderRadius: BorderRadius.circular(outerRadius),
          child: inner,
        );
      case ImageMaskShape.circle:
        framed = ClipOval(child: inner);
      case ImageMaskShape.arch:
      case ImageMaskShape.star:
      case ImageMaskShape.hexagon:
        framed = ClipPath(
          clipper: _ImageMaskClipper(layer.imageMask),
          child: hasBorder
              ? CustomPaint(
                  foregroundPainter: _ImageMaskBorderPainter(
                    shape: layer.imageMask,
                    color: Color(layer.strokeColor!),
                    strokeWidth: borderW * 2.0,
                  ),
                  child: inner,
                )
              : inner,
        );
    }

    // Crisp flush foreground border for rect/circle
    if (hasBorder && !isCustomMask) {
      final radiusObj = isCircle ? null : BorderRadius.circular(outerRadius);
      framed = Container(
        foregroundDecoration: BoxDecoration(
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: radiusObj,
          border: Border.all(
            color: Color(layer.strokeColor!),
            width: borderW,
          ),
        ),
        child: framed,
      );
    }

    // Pro Alpha-Aware Image Effects (Neon, Sticker Outline, Shadow, Lift, 3D, Echo, Glitch)
    // Works seamlessly on BOTH solid framed photos AND transparent PNG cutouts/stickers!
    final fx = layer.textEffect;
    final fxColor = Color(layer.effectColor);
    final intensity = layer.effectIntensity.clamp(0.1, 1.0);
    final bool isNeon = fx == 'neon' || layer.hasGlow;
    final bool isShadow = fx == 'shadow' || (fx == 'none' && !isNeon && layer.hasShadow);
    final bool isLift = fx == 'lift';
    final bool is3d = fx == 'extrude3d' || layer.extrude3d;
    final bool isEcho = fx == 'echo';
    final bool isGlitch = fx == 'glitch';
    final bool isStickerOutline =
        fx == 'stickerOutline' || fx == 'doubleOutline';

    if (!isNeon &&
        !isShadow &&
        !isLift &&
        !is3d &&
        !isEcho &&
        !isGlitch &&
        !isStickerOutline) {
      return framed;
    }

    Widget tintedSilhouette(Color tint, {double blurSigma = 0.0}) {
      Widget s = ColorFiltered(
        colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
        child: framed,
      );
      if (blurSigma > 0.2) {
        s = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
            sigmaX: blurSigma,
            sigmaY: blurSigma,
            tileMode: ui.TileMode.decal,
          ),
          child: s,
        );
      }
      return IgnorePointer(child: s);
    }

    final behind = <Widget>[];

    if (isNeon) {
      final outerSigma = 22.0 * canvasScale * intensity;
      final innerSigma = 8.5 * canvasScale * intensity;
      behind.add(
        tintedSilhouette(
          fxColor.withValues(alpha: (0.65 * intensity).clamp(0.12, 0.90)),
          blurSigma: outerSigma,
        ),
      );
      behind.add(
        tintedSilhouette(
          fxColor.withValues(alpha: (0.95 * intensity).clamp(0.20, 1.0)),
          blurSigma: innerSigma,
        ),
      );
    } else if (isLift) {
      behind.add(
        Transform.translate(
          offset: Offset(0, 7.0 * canvasScale),
          child: tintedSilhouette(
            Colors.black.withValues(alpha: (0.38 * intensity).clamp(0.10, 0.55)),
            blurSigma: 16.0 * canvasScale,
          ),
        ),
      );
    } else if (isShadow) {
      final shadowTint = fx == 'shadow' ? fxColor : Colors.black;
      behind.add(
        Transform.translate(
          offset: Offset(4.0 * canvasScale, 5.5 * canvasScale),
          child: tintedSilhouette(
            shadowTint.withValues(alpha: (0.65 * intensity).clamp(0.18, 0.85)),
            blurSigma: 10.0 * canvasScale * (0.5 + intensity * 0.7),
          ),
        ),
      );
    }

    if (isStickerOutline) {
      final d = 3.2 * canvasScale * (0.55 + intensity * 1.05);
      final outlineSilhouette = tintedSilhouette(fxColor);
      for (final off in [
        Offset(-d, 0),
        Offset(d, 0),
        Offset(0, -d),
        Offset(0, d),
        Offset(-d * 0.72, -d * 0.72),
        Offset(d * 0.72, -d * 0.72),
        Offset(-d * 0.72, d * 0.72),
        Offset(d * 0.72, d * 0.72),
      ]) {
        behind.add(Transform.translate(offset: off, child: outlineSilhouette));
      }
    }

    if (is3d) {
      final depth = (4 + (intensity * 4)).round();
      for (int i = depth; i >= 1; i--) {
        behind.add(
          Transform.translate(
            offset: Offset(i * 2.0 * canvasScale, i * 2.2 * canvasScale),
            child: tintedSilhouette(
              fxColor.withValues(alpha: (0.85 - i * 0.08).clamp(0.22, 0.88)),
            ),
          ),
        );
      }
    }

    if (isEcho) {
      final step = 7.5 * canvasScale * intensity;
      behind.add(
        Transform.translate(
          offset: Offset(step * 2, step * 2),
          child: tintedSilhouette(fxColor.withValues(alpha: 0.25)),
        ),
      );
      behind.add(
        Transform.translate(
          offset: Offset(step, step),
          child: tintedSilhouette(fxColor.withValues(alpha: 0.50)),
        ),
      );
    }

    if (isGlitch) {
      final off = 5.0 * canvasScale * intensity;
      behind.add(
        Transform.translate(
          offset: Offset(-off, -off * 0.2),
          child: tintedSilhouette(
            const Color(0xFF00F0FF).withValues(alpha: 0.78),
          ),
        ),
      );
      behind.add(
        Transform.translate(
          offset: Offset(off, off * 0.2),
          child: tintedSilhouette(
            const Color(0xFFFF2E93).withValues(alpha: 0.78),
          ),
        ),
      );
    }

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        ...behind,
        framed,
      ],
    );
  }

  Widget _buildSticker() {
    final glyph = layer.stickerGlyph ?? '✨';
    final scaledSize = layer.fontSize * canvasScale;
    final fx = layer.textEffect;
    final fxColor = Color(layer.effectColor);
    final intensity = layer.effectIntensity.clamp(0.1, 1.0);

    final bool isNeon = fx == 'neon' || layer.hasGlow;
    final bool isShadow = fx == 'shadow' || layer.hasShadow;
    final bool isLift = fx == 'lift';
    final bool is3d = fx == 'extrude3d' || layer.extrude3d;
    final bool isEcho = fx == 'echo';
    final bool isGlitch = fx == 'glitch';
    final bool isStickerOutline = fx == 'stickerOutline' || fx == 'doubleOutline';

    final shadows = <Shadow>[];
    if (isNeon) {
      shadows.addAll([
        Shadow(
          color: fxColor.withValues(alpha: 0.98),
          blurRadius: 10 * canvasScale * intensity,
        ),
        Shadow(
          color: fxColor.withValues(alpha: 0.85),
          blurRadius: 22 * canvasScale * intensity,
        ),
        Shadow(
          color: fxColor.withValues(alpha: 0.55),
          blurRadius: 38 * canvasScale * intensity,
        ),
      ]);
    } else if (isLift) {
      shadows.add(
        Shadow(
          color: Colors.black.withValues(alpha: 0.36 * intensity),
          blurRadius: 18 * canvasScale,
          offset: Offset(0, 6 * canvasScale),
        ),
      );
    } else if (isShadow) {
      shadows.add(
        Shadow(
          color: fxColor.withValues(alpha: 0.65 * intensity),
          blurRadius: 10 * canvasScale,
          offset: Offset(3.5 * canvasScale, 4.5 * canvasScale),
        ),
      );
    }

    if (isStickerOutline) {
      final d = 2.8 * canvasScale * (0.7 + intensity * 0.8);
      final outlineColor = fxColor;
      for (final off in [
        Offset(-d, 0),
        Offset(d, 0),
        Offset(0, -d),
        Offset(0, d),
        Offset(-d * 0.72, -d * 0.72),
        Offset(d * 0.72, -d * 0.72),
        Offset(-d * 0.72, d * 0.72),
        Offset(d * 0.72, d * 0.72),
      ]) {
        shadows.add(Shadow(color: outlineColor, offset: off, blurRadius: 1.5 * canvasScale));
      }
    }

    if (is3d) {
      final depth = (4 + (intensity * 5)).round();
      for (int i = 1; i <= depth; i++) {
        shadows.add(
          Shadow(
            color: fxColor.withValues(alpha: (0.88 - i * 0.07).clamp(0.25, 0.9)),
            offset: Offset(i * 1.3 * canvasScale, i * 1.4 * canvasScale),
            blurRadius: 0.6,
          ),
        );
      }
    }

    if (isEcho) {
      final step = 5.5 * canvasScale * intensity;
      shadows.addAll([
        Shadow(color: fxColor.withValues(alpha: 0.55), offset: Offset(step, step)),
        Shadow(color: fxColor.withValues(alpha: 0.28), offset: Offset(step * 2, step * 2)),
      ]);
    }

    if (isGlitch) {
      final off = 4.0 * canvasScale * intensity;
      shadows.addAll([
        Shadow(color: const Color(0xFF00F0FF).withValues(alpha: 0.92), offset: Offset(-off, -off * 0.2)),
        Shadow(color: const Color(0xFFFF2E93).withValues(alpha: 0.92), offset: Offset(off, off * 0.2)),
      ]);
    }

    final bool hasGradient =
        layer.gradientColors != null && layer.gradientColors!.length >= 2;
    final bool hasCustomSolidTint = !hasGradient && layer.color != 0xFFFFFFFF;

    Widget glyphWidget = Text(
      glyph,
      style: TextStyle(
        fontSize: scaledSize,
        color: hasCustomSolidTint ? Color(layer.color) : null,
        shadows: shadows.isEmpty ? null : shadows,
      ),
    );

    if (hasGradient) {
      final colors = layer.gradientColors!.map(Color.new).toList();
      glyphWidget = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(bounds),
        child: glyphWidget,
      );
    } else if (hasCustomSolidTint) {
      // Recolor both monochrome symbols AND full-color emojis cleanly!
      glyphWidget = ColorFiltered(
        colorFilter: ColorFilter.mode(Color(layer.color), BlendMode.srcIn),
        child: glyphWidget,
      );
    }

    // Re-apply outer neon / sticker glow AFTER tinting so glow color stays independent of fill tint!
    if ((hasGradient || hasCustomSolidTint) && shadows.isNotEmpty) {
      glyphWidget = Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Text(
            glyph,
            style: TextStyle(
              fontSize: scaledSize,
              color: Colors.transparent,
              shadows: shadows,
            ),
          ),
          glyphWidget,
        ],
      );
    }

    if (layer.imageFlipH || layer.imageFlipV) {
      glyphWidget = Transform.scale(
        scaleX: layer.imageFlipH ? -1.0 : 1.0,
        scaleY: layer.imageFlipV ? -1.0 : 1.0,
        child: glyphWidget,
      );
    }

    if (layer.imageBlur > 0.01) {
      final sigma = layer.imageBlur * 10.0 * canvasScale;
      glyphWidget = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: glyphWidget,
      );
    }

    return Container(
      padding: EdgeInsets.all((layer.backgroundColor != null ? 10 : 6) * canvasScale),
      decoration: layer.backgroundColor != null
          ? BoxDecoration(
              color: Color(layer.backgroundColor!),
              shape: BoxShape.circle,
              boxShadow: isShadow || isLift
                  ? [
                      BoxShadow(
                        color: fxColor.withValues(alpha: 0.35),
                        blurRadius: 12 * canvasScale,
                        offset: Offset(0, 4 * canvasScale),
                      ),
                    ]
                  : null,
            )
          : null,
      child: glyphWidget,
    );
  }

  Widget _buildShape() {
    Widget shape = SizedBox(
      width: layer.width * canvasScale,
      height: layer.height * canvasScale,
      child: CustomPaint(
        painter: _VectorShapePainter(layer: layer, scale: canvasScale),
      ),
    );

    if (layer.imageFlipH || layer.imageFlipV) {
      shape = Transform.scale(
        scaleX: layer.imageFlipH ? -1.0 : 1.0,
        scaleY: layer.imageFlipV ? -1.0 : 1.0,
        child: shape,
      );
    }

    if (layer.imageBlur > 0.01) {
      final sigma = layer.imageBlur * 12.0 * canvasScale;
      shape = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: shape,
      );
    }

    return shape;
  }

  Widget _buildText() {
    final content = layer.text ?? 'warda editor';
    final scaledSize = layer.fontSize * canvasScale;

    if (layer.curveAmount.abs() > 0.05) {
      return SizedBox(
        width: (layer.width + 60) * canvasScale,
        height: (layer.height + 60) * canvasScale,
        child: CustomPaint(
          painter: _CurvedTextPainter(
            text: content.replaceAll('\n', ' '),
            layer: layer,
            fontSize: scaledSize,
          ),
        ),
      );
    }

    final box = measureTextLayerBox(layer);
    final double hPad = (layer.backgroundColor != null ? 13.0 : 7.0) * canvasScale;
    final double vPad = (layer.backgroundColor != null ? 7.0 : 5.0) * canvasScale;
    final double innerTextW = math.max(12.0, box.width * canvasScale - hPad * 2);

    final textDir = layer.isRtl == null
        ? (RegExp(r'[\u0600-\u06FF]').hasMatch(content)
            ? TextDirection.rtl
            : TextDirection.ltr)
        : (layer.isRtl! ? TextDirection.rtl : TextDirection.ltr);
    final fx = layer.textEffect;
    final fxColor = Color(layer.effectColor);
    final intensity = layer.effectIntensity.clamp(0.1, 1.0);

    final bool isNeon = fx == 'neon' || layer.hasGlow;
    final bool isShadow = fx == 'shadow' || layer.hasShadow;
    final bool is3d = fx == 'extrude3d' || layer.extrude3d;
    final bool isLift = fx == 'lift';
    final bool isHollow = fx == 'hollow';
    final bool isSplice = fx == 'splice';
    final bool isEcho = fx == 'echo';
    final bool isGlitch = fx == 'glitch';
    final bool isRetro = fx == 'retro';
    final bool isDoubleOutline = fx == 'doubleOutline';

    final shadows = <Shadow>[
      if (isShadow)
        Shadow(
          color: (fx == 'shadow' ? fxColor : Colors.black)
              .withValues(alpha: (0.35 + intensity * 0.55).clamp(0.0, 1.0)),
          blurRadius: (4.0 + intensity * 18.0) * canvasScale,
          offset: Offset(
            (1.5 + intensity * 3.5) * canvasScale,
            (2.5 + intensity * 5.5) * canvasScale,
          ),
        ),
      if (isLift)
        Shadow(
          color: Colors.black.withValues(alpha: (0.3 + intensity * 0.45).clamp(0.0, 1.0)),
          blurRadius: (12.0 + intensity * 24.0) * canvasScale,
          offset: Offset(0, 2.0 * canvasScale),
        ),
      if (isNeon) ...[
        Shadow(
          color: fxColor.withValues(alpha: 0.98),
          blurRadius: (4.0 + intensity * 6.0) * canvasScale,
        ),
        Shadow(
          color: fxColor.withValues(alpha: (0.65 + intensity * 0.30).clamp(0.0, 1.0)),
          blurRadius: (12.0 + intensity * 18.0) * canvasScale,
        ),
        Shadow(
          color: fxColor.withValues(alpha: (0.35 + intensity * 0.45).clamp(0.0, 1.0)),
          blurRadius: (24.0 + intensity * 32.0) * canvasScale,
        ),
      ],
      if (is3d)
        for (int i = 1; i <= (3 + (intensity * 5).round()); i++)
          Shadow(
            color: (fx == 'extrude3d' ? fxColor : Colors.black)
                .withValues(alpha: 0.72),
            offset: Offset(i * 1.3 * canvasScale, i * 1.5 * canvasScale),
          ),
      if (isRetro)
        for (int i = 1; i <= (3 + (intensity * 4).round()); i++)
          Shadow(
            color: fxColor.withValues(alpha: 0.92),
            offset: Offset(-i * 1.2 * canvasScale, i * 1.4 * canvasScale),
          ),
    ];

    TextStyle buildStyle({
      Color? overrideColor,
      List<Shadow>? overrideShadows,
      Paint? foreground,
    }) {
      return resolvePixoraFont(
        layer.fontFamily,
        fontSize: scaledSize,
        fontWeight: layer.flutterFontWeight,
        color: overrideColor ?? Color(layer.color),
        italic: layer.italic,
        underline: layer.underline,
        letterSpacing: layer.letterSpacing * canvasScale,
        height: layer.lineHeight,
        shadows: overrideShadows,
        foreground: foreground,
      );
    }

    final double offsetUnit = (2.5 + intensity * 5.5) * canvasScale;

    final stackChildren = <Widget>[
      // Echo: two cascading soft offset copies behind main text
      if (isEcho) ...[
        Transform.translate(
          offset: Offset(offsetUnit * 1.8, offsetUnit * 1.8),
          child: Text(
            content,
            textAlign: layer.flutterTextAlign,
            textDirection: textDir,
            style: buildStyle(overrideColor: fxColor.withValues(alpha: 0.32)),
          ),
        ),
        Transform.translate(
          offset: Offset(offsetUnit * 0.9, offsetUnit * 0.9),
          child: Text(
            content,
            textAlign: layer.flutterTextAlign,
            textDirection: textDir,
            style: buildStyle(overrideColor: fxColor.withValues(alpha: 0.60)),
          ),
        ),
      ],

      // Glitch: opposing Cyan + Magenta chromatic split
      if (isGlitch) ...[
        Transform.translate(
          offset: Offset(-offsetUnit * 0.75, -offsetUnit * 0.2),
          child: Text(
            content,
            textAlign: layer.flutterTextAlign,
            textDirection: textDir,
            style: buildStyle(overrideColor: const Color(0xFF00F0FF)),
          ),
        ),
        Transform.translate(
          offset: Offset(offsetUnit * 0.75, offsetUnit * 0.2),
          child: Text(
            content,
            textAlign: layer.flutterTextAlign,
            textDirection: textDir,
            style: buildStyle(overrideColor: const Color(0xFFFF006E)),
          ),
        ),
      ],

      // Splice: shifted solid shadow fill behind crisp outline
      if (isSplice)
        Transform.translate(
          offset: Offset(offsetUnit * 0.85, offsetUnit * 0.85),
          child: Text(
            content,
            textAlign: layer.flutterTextAlign,
            textDirection: textDir,
            style: buildStyle(overrideColor: fxColor),
          ),
        ),

      // Double Outline: wide outer sticker stroke + crisp contrasting inner stroke
      if (isDoubleOutline) ...[
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (6.0 + intensity * 10.0) * canvasScale
              ..color = fxColor,
          ),
        ),
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (2.5 + intensity * 4.0) * canvasScale
              ..color = Colors.white,
          ),
        ),
      ],

      // Retro outer crisp border
      if (isRetro)
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (2.4 + intensity * 2.4) * canvasScale
              ..color = const Color(0xFF1A1625),
          ),
        ),

      // Standard customizable stroke
      if (layer.strokeWidth > 0 && layer.strokeColor != null)
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            overrideColor: Color(layer.strokeColor!),
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = layer.strokeWidth * canvasScale
              ..color = Color(layer.strokeColor!),
          ),
        ),

      // Main Text Fill (or Hollow/Splice crisp outline)
      if (isHollow || isSplice)
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = (1.8 + intensity * 3.8) * canvasScale
              ..color = Color(layer.color),
            overrideShadows: shadows.isEmpty ? null : shadows,
          ),
        )
      else
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          textDirection: textDir,
          style: buildStyle(
            overrideColor: isNeon && layer.gradientColors == null
                ? Color.lerp(Color(layer.color), Colors.white, 0.35 * intensity)
                : Color(layer.color),
            overrideShadows: shadows.isEmpty ? null : shadows,
          ),
        ),
    ];

    Widget wrapText(Text t) => SizedBox(width: innerTextW, child: t);

    Widget textCore = Stack(
      alignment: Alignment.center,
      children: stackChildren.map((w) {
        if (w is Text) return wrapText(w);
        if (w is Transform && w.child is Text) {
          return Transform(
            transform: w.transform,
            alignment: w.alignment,
            child: wrapText(w.child! as Text),
          );
        }
        return w;
      }).toList(),
    );

    if (layer.gradientColors != null &&
        layer.gradientColors!.length >= 2 &&
        !isHollow &&
        !isSplice) {
      textCore = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          colors: layer.gradientColors!.map(Color.new).toList(),
        ).createShader(Rect.fromLTWH(0, 0, bounds.width, bounds.height)),
        child: textCore,
      );
    }

    return MediaQuery.withNoTextScaling(
      child: Container(
        width: box.width * canvasScale,
        constraints: BoxConstraints(minHeight: box.height * canvasScale),
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
        alignment: Alignment.center,
        decoration: layer.backgroundColor != null
            ? BoxDecoration(
                color: Color(layer.backgroundColor!),
                borderRadius: BorderRadius.circular(12 * canvasScale),
              )
            : null,
        child: textCore,
      ),
    );
  }
}

/// Measures the exact Canva-style wrapped text box dimensions in design-space units
/// (before `canvasScale * layer.scale`) using Flutter's real [TextPainter].
///
/// - Dragging Left/Right handles changes `layer.width`, wrapping text word-by-word
///   (all the way down to 1 word per line) and dynamically growing height as lines wrap!
/// - Dragging Top/Bottom handles adjusts `layer.height` (never smaller than the wrapped text).
Size measureTextLayerBox(
  EditorLayer layer, {
  double? overrideWidth,
  double? overrideHeight,
}) {
  final raw =
      (layer.text == null || layer.text!.isEmpty) ? 'اكتب نصك هنا' : layer.text!;
  final content = raw.endsWith('\n') ? '$raw\u200B' : raw;
  final double hPad = layer.backgroundColor != null ? 28.0 : 16.0;
  final double vPad = math.max(
    layer.backgroundColor != null ? 18.0 : 14.0,
    layer.fontSize * 0.26,
  );

  final double targetW =
      (overrideWidth ?? layer.width).clamp(36.0, 1400.0).toDouble();
  final double innerMaxW = math.max(12.0, targetW - hPad);
  final double requestedH = overrideHeight ?? layer.height;
  final bool isCustomLoaded =
      CustomFontsNotifier.loadedFamilies.contains(layer.fontFamily);

  // Fast O(1) cache lookup (avoids repeated TextPainter.layout() during 60fps gestures!)
  final cacheKey =
      '$content|${layer.fontFamily}|$isCustomLoaded|${layer.fontSize.toStringAsFixed(2)}|'
      '${layer.fontWeight}|${layer.italic}|${layer.underline}|'
      '${layer.letterSpacing.toStringAsFixed(2)}|${layer.lineHeight.toStringAsFixed(2)}|'
      '${layer.textAlign}|${layer.isRtl}|${layer.backgroundColor != null}|'
      '${targetW.toStringAsFixed(1)}|${requestedH.toStringAsFixed(1)}';
  final cached = _textMeasureCache[cacheKey];
  if (cached != null) return cached;

  final textDir = layer.isRtl == null
      ? (_arabicScriptRegex.hasMatch(content)
          ? TextDirection.rtl
          : TextDirection.ltr)
      : (layer.isRtl! ? TextDirection.rtl : TextDirection.ltr);

  final style = resolvePixoraFont(
    layer.fontFamily,
    fontSize: layer.fontSize,
    fontWeight: layer.flutterFontWeight,
    color: Color(layer.color),
    italic: layer.italic,
    underline: layer.underline,
    letterSpacing: layer.letterSpacing,
    height: layer.lineHeight,
  );

  final tp = TextPainter(
    text: TextSpan(text: content, style: style),
    textAlign: layer.flutterTextAlign,
    textDirection: textDir,
  )..layout(minWidth: 0, maxWidth: innerMaxW);

  final double naturalH = math.max(layer.fontSize * 1.2 + vPad, tp.height + vPad);
  final double effectiveH =
      requestedH > naturalH ? requestedH : naturalH;

  final result = Size(targetW, effectiveH.clamp(28.0, 2000.0).toDouble());
  if (_textMeasureCache.length >= 160) {
    _textMeasureCache.clear();
  }
  _textMeasureCache[cacheKey] = result;
  return result;
}

/// Static cache of true natural width/height aspect ratios per image file path.
final Map<String, double> _photoAspectCache = {};

double resolvedPhotoAspect(String? path, double fallback) {
  if (path != null && _photoAspectCache.containsKey(path)) {
    return _photoAspectCache[path]!;
  }
  return fallback;
}

/// Helper computing exact uncropped Canva photo cover dimensions & max pan bounds.
({double drawnW, double drawnH, double dx, double dy, double maxDx, double maxDy})
    computeCanvaPhotoGeometry({
  required double frameWidth,
  required double frameHeight,
  required double photoAspect,
  required double imageScale,
  required double imageOffsetX,
  required double imageOffsetY,
}) {
  final safeW = math.max(1.0, frameWidth);
  final safeH = math.max(1.0, frameHeight);
  final frameAspect = safeW / safeH;
  final pAspect = photoAspect.clamp(0.15, 6.0);

  final coverW = pAspect > frameAspect ? safeH * pAspect : safeW;
  final coverH = pAspect > frameAspect ? safeH : safeW / pAspect;

  final scale = imageScale.clamp(1.0, 5.0);
  final drawnW = coverW * scale;
  final drawnH = coverH * scale;

  final maxDx = math.max(0.0, (drawnW - safeW) / 2.0);
  final maxDy = math.max(0.0, (drawnH - safeH) / 2.0);
  final dx = (imageOffsetX * safeW).clamp(-maxDx, maxDx).toDouble();
  final dy = (imageOffsetY * safeH).clamp(-maxDy, maxDy).toDouble();

  return (
    drawnW: drawnW,
    drawnH: drawnH,
    dx: dx,
    dy: dy,
    maxDx: maxDx,
    maxDy: maxDy,
  );
}

/// Renders the FULL uncropped photo at its true natural aspect ratio inside
/// a frame viewport using OverflowBox, so panning reveals 100% of the hidden
/// photo area with ZERO pre-cropping and ZERO empty white gaps!
class _CanvaUncroppedPhoto extends StatefulWidget {
  final String path;
  final double frameWidth;
  final double frameHeight;
  final double hintAspectRatio;
  final double imageScale;
  final double imageOffsetX;
  final double imageOffsetY;
  final bool flipH;
  final bool flipV;

  const _CanvaUncroppedPhoto({
    required this.path,
    required this.frameWidth,
    required this.frameHeight,
    required this.hintAspectRatio,
    required this.imageScale,
    required this.imageOffsetX,
    required this.imageOffsetY,
    required this.flipH,
    required this.flipV,
  });

  @override
  State<_CanvaUncroppedPhoto> createState() => _CanvaUncroppedPhotoState();
}

class _CanvaUncroppedPhotoState extends State<_CanvaUncroppedPhoto> {
  double? _resolvedAspect;

  @override
  void initState() {
    super.initState();
    _resolveIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _CanvaUncroppedPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _resolvedAspect = null;
      _resolveIfNeeded();
    }
  }

  void _resolveIfNeeded() {
    final cached = _photoAspectCache[widget.path];
    if (cached != null) {
      _resolvedAspect = cached;
      return;
    }
    ImageHelper.readAspectRatio(widget.path).then((ratio) {
      _photoAspectCache[widget.path] = ratio;
      if (mounted) {
        setState(() => _resolvedAspect = ratio);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _resolvedAspect ??
        _photoAspectCache[widget.path] ??
        widget.hintAspectRatio;

    final geom = computeCanvaPhotoGeometry(
      frameWidth: widget.frameWidth,
      frameHeight: widget.frameHeight,
      photoAspect: aspect,
      imageScale: widget.imageScale,
      imageOffsetX: widget.imageOffsetX,
      imageOffsetY: widget.imageOffsetY,
    );

    return SizedBox(
      width: widget.frameWidth,
      height: widget.frameHeight,
      child: OverflowBox(
        minWidth: geom.drawnW,
        maxWidth: geom.drawnW,
        minHeight: geom.drawnH,
        maxHeight: geom.drawnH,
        child: Transform.translate(
          offset: Offset(geom.dx, geom.dy),
          child: Transform.scale(
            scaleX: widget.flipH ? -1.0 : 1.0,
            scaleY: widget.flipV ? -1.0 : 1.0,
            child: Image.file(
              File(widget.path),
              width: geom.drawnW,
              height: geom.drawnH,
              cacheWidth: 1400,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) {
                invalidateCachedFilePath(widget.path);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Semi-transparent ghost overflow preview shown around the teal crop frame
/// while in Canva-style Inner Crop mode so you can see the hidden parts of the photo!
class CanvaPhotoGhostPreview extends StatelessWidget {
  final EditorLayer layer;
  final double frameWidth;
  final double frameHeight;

  const CanvaPhotoGhostPreview({
    super.key,
    required this.layer,
    required this.frameWidth,
    required this.frameHeight,
  });

  @override
  Widget build(BuildContext context) {
    final path = layer.imagePath;
    if (!cachedFileExistsSync(path)) {
      return const SizedBox.shrink();
    }
    final resolvedPath = path!;
    final aspect = _photoAspectCache[resolvedPath] ?? layer.imageAspectRatio;
    final geom = computeCanvaPhotoGeometry(
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      photoAspect: aspect,
      imageScale: layer.imageScale,
      imageOffsetX: layer.imageOffsetX,
      imageOffsetY: layer.imageOffsetY,
    );

    return IgnorePointer(
      child: Opacity(
        opacity: 0.34,
        child: SizedBox(
          width: frameWidth,
          height: frameHeight,
          child: OverflowBox(
            minWidth: geom.drawnW,
            maxWidth: geom.drawnW,
            minHeight: geom.drawnH,
            maxHeight: geom.drawnH,
            child: Transform.translate(
              offset: Offset(geom.dx, geom.dy),
              child: Transform.scale(
                scaleX: layer.imageFlipH ? -1.0 : 1.0,
                scaleY: layer.imageFlipV ? -1.0 : 1.0,
                child: Image.file(
                  File(resolvedPath),
                  width: geom.drawnW,
                  height: geom.drawnH,
                  cacheWidth: 900,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageMaskClipper extends CustomClipper<Path> {
  final ImageMaskShape shape;
  const _ImageMaskClipper(this.shape);

  @override
  Path getClip(Size size) {
    final path = Path();
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy);

    switch (shape) {
      case ImageMaskShape.arch:
        path.moveTo(0, size.height);
        path.lineTo(0, size.height * 0.42);
        path.arcToPoint(
          Offset(size.width, size.height * 0.42),
          radius: Radius.circular(size.width / 2),
          clockwise: true,
        );
        path.lineTo(size.width, size.height);
        path.close();
      case ImageMaskShape.star:
        const points = 5;
        final inner = r * 0.46;
        for (int i = 0; i < points * 2; i++) {
          final rad = i.isEven ? r : inner;
          final a = (i * math.pi / points) - math.pi / 2;
          final x = cx + rad * math.cos(a);
          final y = cy + rad * math.sin(a);
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        path.close();
      case ImageMaskShape.hexagon:
        for (int i = 0; i < 6; i++) {
          final a = (i * 2 * math.pi / 6) - math.pi / 2;
          final x = cx + r * math.cos(a);
          final y = cy + r * math.sin(a);
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        path.close();
      case ImageMaskShape.rect:
      case ImageMaskShape.circle:
        path.addRect(Offset.zero & size);
    }
    return path;
  }

  @override
  bool shouldReclip(covariant _ImageMaskClipper oldClipper) => oldClipper.shape != shape;
}

class _ImageMaskBorderPainter extends CustomPainter {
  final ImageMaskShape shape;
  final Color color;
  final double strokeWidth;

  const _ImageMaskBorderPainter({
    required this.shape,
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final path = _ImageMaskClipper(shape).getClip(size);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ImageMaskBorderPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _CurvedTextPainter extends CustomPainter {
  final String text;
  final EditorLayer layer;
  final double fontSize;

  _CurvedTextPainter({
    required this.text,
    required this.layer,
    required this.fontSize,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (text.isEmpty) return;
    final radius = (size.width * 0.42) / layer.curveAmount.abs().clamp(0.25, 1.0);
    final downward = layer.curveAmount < 0;
    final cx = size.width / 2;
    final cy = downward ? size.height / 2 - radius * 0.6 : size.height / 2 + radius * 0.6;

    final chars = text.characters.toList();
    final sweep = (chars.length * fontSize * 0.62) / radius;
    final startAngle = (downward ? math.pi / 2 : -math.pi / 2) - sweep / 2;

    final style = resolvePixoraFont(
      layer.fontFamily,
      fontSize: fontSize,
      fontWeight: layer.flutterFontWeight,
      color: Color(layer.color),
      italic: layer.italic,
    );

    for (int i = 0; i < chars.length; i++) {
      final t = chars.length == 1 ? 0.5 : i / (chars.length - 1);
      final angle = startAngle + sweep * t;
      final x = cx + radius * math.cos(angle);
      final y = cy + radius * math.sin(angle);

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle + (downward ? -math.pi / 2 : math.pi / 2));
      final tp = TextPainter(
        text: TextSpan(text: chars[i], style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _CurvedTextPainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.layer != layer ||
      oldDelegate.fontSize != fontSize;
}

class _VectorShapePainter extends CustomPainter {
  final EditorLayer layer;
  final double scale;

  _VectorShapePainter({required this.layer, required this.scale});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fx = layer.textEffect;
    final fxColor = Color(layer.effectColor);
    final intensity = layer.effectIntensity.clamp(0.1, 1.0);

    final bool isNeon = fx == 'neon' || layer.hasGlow;
    final bool isShadow = fx == 'shadow' || layer.hasShadow;
    final bool isLift = fx == 'lift';
    final bool is3d = fx == 'extrude3d' || layer.extrude3d;
    final bool isEcho = fx == 'echo';
    final bool isGlitch = fx == 'glitch';
    final bool isHollow = fx == 'hollow';
    final bool isDoubleOutline = fx == 'doubleOutline';

    final fillPaint = Paint()..style = PaintingStyle.fill;
    if (layer.gradientColors != null && layer.gradientColors!.length >= 2) {
      fillPaint.shader = LinearGradient(
        colors: layer.gradientColors!.map(Color.new).toList(),
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(rect);
    } else {
      fillPaint.color = Color(layer.color);
    }

    final strokePaint = (layer.strokeWidth > 0 && layer.strokeColor != null)
        ? (Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth * scale
          ..strokeJoin = StrokeJoin.round
          ..color = Color(layer.strokeColor!))
        : null;

    Path path;
    switch (layer.shapeKind) {
      case ShapeKind.rect:
        path = Path()
          ..addRRect(RRect.fromRectAndRadius(
            rect,
            Radius.circular(layer.cornerRadius * scale),
          ));
      case ShapeKind.circle:
        path = Path()..addOval(rect);
      case ShapeKind.line:
        final lineW = math.max(4 * scale, size.height * 0.6);
        final p = Paint()
          ..color = Color(layer.color)
          ..strokeWidth = lineW
          ..strokeCap = StrokeCap.round;
        if (layer.gradientColors != null && layer.gradientColors!.length >= 2) {
          p.shader = LinearGradient(
            colors: layer.gradientColors!.map(Color.new).toList(),
          ).createShader(rect);
        }
        if (isNeon) {
          final gPaint = Paint()
            ..color = fxColor.withValues(alpha: 0.78 * intensity)
            ..strokeWidth = lineW * 2.1
            ..strokeCap = StrokeCap.round
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 14 * scale * intensity);
          canvas.drawLine(
            Offset(0, size.height / 2),
            Offset(size.width, size.height / 2),
            gPaint,
          );
        } else if (isShadow || isLift) {
          final sPaint = Paint()
            ..color = (isLift ? Colors.black : fxColor).withValues(alpha: 0.42 * intensity)
            ..strokeWidth = lineW
            ..strokeCap = StrokeCap.round
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale);
          canvas.drawLine(
            Offset(2 * scale, size.height / 2 + 4 * scale),
            Offset(size.width + 2 * scale, size.height / 2 + 4 * scale),
            sPaint,
          );
        }
        canvas.drawLine(
          Offset(0, size.height / 2),
          Offset(size.width, size.height / 2),
          p,
        );
        return;
      case ShapeKind.star:
        path = _starPath(size, 5);
      case ShapeKind.badge:
        path = _starPath(size, 12, innerRatio: 0.84);
      case ShapeKind.polygon:
        path = _polygonPath(size, 6);
      case ShapeKind.arrow:
        path = Path()
          ..moveTo(0, size.height * 0.30)
          ..lineTo(size.width * 0.60, size.height * 0.30)
          ..lineTo(size.width * 0.60, 0)
          ..lineTo(size.width, size.height * 0.50)
          ..lineTo(size.width * 0.60, size.height)
          ..lineTo(size.width * 0.60, size.height * 0.70)
          ..lineTo(0, size.height * 0.70)
          ..close();
      case ShapeKind.frame:
        final outer = RRect.fromRectAndRadius(
          rect,
          Radius.circular(layer.cornerRadius * scale),
        );
        final framePaint = strokePaint ??
            (Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3 * scale
              ..color = Color(layer.strokeColor ?? layer.color));
        if (isNeon) {
          final glowP = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = framePaint.strokeWidth * 2.4
            ..color = fxColor.withValues(alpha: 0.75 * intensity)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12 * scale * intensity);
          canvas.drawRRect(outer, glowP);
        }
        canvas.drawRRect(outer, framePaint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.deflate(8 * scale),
            Radius.circular((layer.cornerRadius - 4).clamp(0, 60) * scale),
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = framePaint.strokeWidth * 0.45
            ..color = framePaint.color,
        );
        return;
    }

    // ---- BEHIND-SHAPE PRO EFFECTS (Never blur the crisp shape itself!) ----
    if (isNeon) {
      for (final blurMult in [2.2, 1.0]) {
        final glowPaint = Paint()
          ..style = isHollow ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = (layer.strokeWidth > 0 ? layer.strokeWidth : 5.0) * scale * 1.8
          ..color = fxColor.withValues(alpha: (blurMult > 1.5 ? 0.52 : 0.85) * intensity)
          ..maskFilter =
              MaskFilter.blur(BlurStyle.normal, 12 * blurMult * scale * intensity);
        canvas.drawPath(path, glowPaint);
      }
    }

    if (isShadow || isLift) {
      final shadowPaint = Paint()
        ..style = isHollow ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = (layer.strokeWidth > 0 ? layer.strokeWidth : 4.0) * scale
        ..color = (isLift ? Colors.black : fxColor)
            .withValues(alpha: (isLift ? 0.34 : 0.52) * intensity)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          (isLift ? 14.0 : 9.0) * scale * (0.6 + intensity * 0.5),
        );
      canvas.save();
      canvas.translate(
        (isLift ? 0.0 : 4.0) * scale,
        (isLift ? 7.0 : 6.0) * scale,
      );
      canvas.drawPath(path, shadowPaint);
      canvas.restore();
    }

    if (is3d) {
      final steps = (5 + (intensity * 6)).round();
      for (int i = steps; i >= 1; i--) {
        canvas.save();
        canvas.translate(i * 1.5 * scale, i * 1.6 * scale);
        final p3d = Paint()
          ..style = PaintingStyle.fill
          ..color = fxColor.withValues(alpha: (0.92 - i * 0.05).clamp(0.25, 0.95));
        canvas.drawPath(path, p3d);
        canvas.restore();
      }
    }

    if (isEcho) {
      final step = 7.0 * scale * intensity;
      for (int i = 2; i >= 1; i--) {
        canvas.save();
        canvas.translate(step * i, step * i);
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.fill
            ..color = fxColor.withValues(alpha: i == 1 ? 0.45 : 0.22),
        );
        canvas.restore();
      }
    }

    if (isGlitch) {
      final off = 4.5 * scale * intensity;
      canvas.save();
      canvas.translate(-off, -off * 0.25);
      canvas.drawPath(
        path,
        Paint()..color = const Color(0xFF00F0FF).withValues(alpha: 0.78),
      );
      canvas.restore();
      canvas.save();
      canvas.translate(off, off * 0.25);
      canvas.drawPath(
        path,
        Paint()..color = const Color(0xFFFF2E93).withValues(alpha: 0.78),
      );
      canvas.restore();
    }

    // ---- FOREGROUND CRISP SHAPE FILL & STROKES ----
    if (!isHollow && (layer.color != 0 || layer.gradientColors != null)) {
      canvas.drawPath(path, fillPaint);
    }

    if (isHollow) {
      final hollowPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(3.5, layer.strokeWidth) * scale
        ..strokeJoin = StrokeJoin.round
        ..color = Color(layer.strokeColor ?? layer.color);
      canvas.drawPath(path, hollowPaint);
    } else if (strokePaint != null) {
      canvas.drawPath(path, strokePaint);
    }

    if (isDoubleOutline) {
      final outerP = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (layer.strokeWidth > 0 ? layer.strokeWidth + 6.0 : 7.0) * scale * (0.7 + intensity * 0.5)
        ..strokeJoin = StrokeJoin.round
        ..color = fxColor;
      final innerP = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (layer.strokeWidth > 0 ? layer.strokeWidth + 2.0 : 3.0) * scale
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white;
      canvas.drawPath(path, outerP);
      canvas.drawPath(path, innerP);
      if (!isHollow && (layer.color != 0 || layer.gradientColors != null)) {
        canvas.drawPath(path, fillPaint);
      }
    }
  }

  Path _starPath(Size size, int points, {double innerRatio = 0.46}) {
    final path = Path();
    final cx = size.width / 2;
    final cy = size.height / 2;
    final outer = math.min(cx, cy);
    final inner = outer * innerRatio;
    for (int i = 0; i < points * 2; i++) {
      final r = i.isEven ? outer : inner;
      final angle = (i * math.pi / points) - math.pi / 2;
      final x = cx + r * math.cos(angle);
      final y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path..close();
  }

  Path _polygonPath(Size size, int sides) {
    final path = Path();
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy);
    for (int i = 0; i < sides; i++) {
      final angle = (i * 2 * math.pi / sides) - math.pi / 2;
      final x = cx + r * math.cos(angle);
      final y = cy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path..close();
  }

  @override
  bool shouldRepaint(covariant _VectorShapePainter oldDelegate) =>
      oldDelegate.layer != layer || oldDelegate.scale != scale;
}

class DrawingStrokesPainter extends CustomPainter {
  final List<DrawStroke> strokes;
  const DrawingStrokesPainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final scaled = stroke.points
          .map((p) => Offset(p.dx * size.width, p.dy * size.height))
          .toList();

      if (stroke.brushType == BrushType.spray) {
        final rand = math.Random(stroke.id.hashCode);
        final dotPaint = Paint()
          ..color = Color(stroke.color).withValues(alpha: stroke.opacity * 0.65);
        for (final pt in scaled) {
          for (int k = 0; k < 10; k++) {
            final a = rand.nextDouble() * math.pi * 2;
            final dist = rand.nextDouble() * stroke.size * 1.4;
            canvas.drawCircle(
              pt + Offset(math.cos(a) * dist, math.sin(a) * dist),
              1.4,
              dotPaint,
            );
          }
        }
        continue;
      }

      final path = Path()..moveTo(scaled.first.dx, scaled.first.dy);
      if (scaled.length == 1) {
        path.lineTo(scaled.first.dx + 0.5, scaled.first.dy + 0.5);
      } else {
        for (int i = 1; i < scaled.length; i++) {
          final prev = scaled[i - 1];
          final curr = scaled[i];
          if (stroke.smoothing > 0.1) {
            final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
            path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
          } else {
            path.lineTo(curr.dx, curr.dy);
          }
        }
      }

      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = stroke.brushType == BrushType.marker
            ? StrokeCap.square
            : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = stroke.size;

      switch (stroke.brushType) {
        case BrushType.pen:
          paint.color = Color(stroke.color).withValues(alpha: stroke.opacity);
        case BrushType.marker:
          paint.color = Color(stroke.color).withValues(alpha: stroke.opacity * 0.85);
          paint.strokeWidth = stroke.size * 1.4;
        case BrushType.highlighter:
          paint.color = Color(stroke.color).withValues(alpha: stroke.opacity * 0.36);
          paint.strokeWidth = stroke.size * 2.1;
          paint.blendMode = BlendMode.screen;
        case BrushType.neonGlow:
          final glow = Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = stroke.size * 2.2
            ..color = Color(stroke.color).withValues(alpha: stroke.opacity * 0.75)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
          canvas.drawPath(path, glow);
          paint.color = Colors.white.withValues(alpha: stroke.opacity);
          paint.strokeWidth = stroke.size * 0.55;
        case BrushType.eraser:
          paint.blendMode = BlendMode.clear;
          paint.strokeWidth = stroke.size * 1.8;
        case BrushType.spray:
          break;
      }

      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant DrawingStrokesPainter oldDelegate) =>
      !identical(oldDelegate.strokes, strokes);
}

class EffectsOverlayPainter extends CustomPainter {
  final double vignette;
  final double grain;
  final EffectState effects;
  final ui.FragmentProgram? shaderProgram;

  const EffectsOverlayPainter({
    required this.vignette,
    required this.grain,
    required this.effects,
    this.shaderProgram,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    if (shaderProgram != null &&
        (vignette > 0.01 ||
            grain > 0.01 ||
            effects.glitch > 0.01 ||
            effects.lightLeak > 0.01)) {
      try {
        final shader = shaderProgram!.fragmentShader()
          ..setFloat(0, size.width)
          ..setFloat(1, size.height)
          ..setFloat(2, 1.0)
          ..setFloat(3, vignette.clamp(0.0, 1.0))
          ..setFloat(4, grain.clamp(0.0, 1.0))
          ..setFloat(5, effects.glitch.clamp(0.0, 1.0))
          ..setFloat(6, effects.lightLeak.clamp(0.0, 1.0));
        canvas.drawRect(rect, Paint()..shader = shader);
      } catch (_) {
        _paintFallbackVignetteAndLeak(canvas, size);
      }
    } else {
      _paintFallbackVignetteAndLeak(canvas, size);
    }

    if (effects.halftone > 0.01) {
      final spacing = (14 - effects.halftone * 6).clamp(6.0, 14.0);
      final dotPaint = Paint()
        ..color = Colors.black.withValues(alpha: effects.halftone * 0.35);
      for (double y = spacing / 2; y < size.height; y += spacing) {
        for (double x = spacing / 2; x < size.width; x += spacing) {
          canvas.drawCircle(Offset(x, y), effects.halftone * 2.3, dotPaint);
        }
      }
    }

    if (effects.doubleExposure > 0.01) {
      final veil = Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xFF7C5CFF).withValues(alpha: effects.doubleExposure * 0.38),
            const Color(0xFF00E0C6).withValues(alpha: effects.doubleExposure * 0.25),
            const Color(0xFFFF5CA8).withValues(alpha: effects.doubleExposure * 0.35),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect)
        ..blendMode = BlendMode.screen;
      canvas.drawRect(rect, veil);
    }

    if (effects.overlayType != OverlayEffectType.none && effects.overlayOpacity > 0.01) {
      final rand = math.Random(2026);
      final op = effects.overlayOpacity;
      switch (effects.overlayType) {
        case OverlayEffectType.dust:
          final p = Paint()..color = Colors.white.withValues(alpha: op * 0.65);
          for (int i = 0; i < 80; i++) {
            canvas.drawCircle(
              Offset(rand.nextDouble() * size.width, rand.nextDouble() * size.height),
              0.8 + rand.nextDouble() * 1.8,
              p,
            );
          }
        case OverlayEffectType.bokeh:
          final colors = [
            const Color(0xFFFF5CA8),
            const Color(0xFF7C5CFF),
            const Color(0xFF00E0C6),
            const Color(0xFFFFD166),
          ];
          for (int i = 0; i < 24; i++) {
            final c = colors[i % colors.length];
            final r = 10 + rand.nextDouble() * 28;
            final p = Paint()
              ..color = c.withValues(alpha: op * 0.32)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
            canvas.drawCircle(
              Offset(rand.nextDouble() * size.width, rand.nextDouble() * size.height),
              r,
              p,
            );
          }
        case OverlayEffectType.rain:
          final p = Paint()
            ..color = Colors.white.withValues(alpha: op * 0.45)
            ..strokeWidth = 1.2
            ..strokeCap = StrokeCap.round;
          for (int i = 0; i < 65; i++) {
            final x = rand.nextDouble() * size.width;
            final y = rand.nextDouble() * size.height;
            final len = 14 + rand.nextDouble() * 24;
            canvas.drawLine(Offset(x, y), Offset(x - len * 0.25, y + len), p);
          }
        case OverlayEffectType.none:
          break;
      }
    }
  }

  void _paintFallbackVignetteAndLeak(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (vignette > 0.01) {
      final vigPaint = Paint()
        ..shader = RadialGradient(
          radius: 0.85,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: vignette * 0.78),
          ],
          stops: const [0.45, 1.0],
        ).createShader(rect);
      canvas.drawRect(rect, vigPaint);
    }
    if (effects.lightLeak > 0.01) {
      final leakPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.85, -0.75),
          radius: 0.9,
          colors: [
            const Color(0xFFFF5CA8).withValues(alpha: effects.lightLeak * 0.55),
            const Color(0xFFFFC857).withValues(alpha: effects.lightLeak * 0.25),
            Colors.transparent,
          ],
        ).createShader(rect)
        ..blendMode = BlendMode.screen;
      canvas.drawRect(rect, leakPaint);
    }
    if (effects.glitch > 0.01) {
      final p1 = Paint()
        ..color = const Color(0xFF00E0C6).withValues(alpha: effects.glitch * 0.35);
      final p2 = Paint()
        ..color = const Color(0xFFFF5CA8).withValues(alpha: effects.glitch * 0.35);
      for (int i = 0; i < 6; i++) {
        final y = size.height * (0.1 + i * 0.16);
        canvas.drawRect(Rect.fromLTWH(0, y, size.width, 4 + i * 1.2), i.isEven ? p1 : p2);
      }
    }
  }

  @override
  bool shouldRepaint(covariant EffectsOverlayPainter oldDelegate) =>
      oldDelegate.vignette != vignette ||
      oldDelegate.grain != grain ||
      oldDelegate.effects != effects ||
      oldDelegate.shaderProgram != shaderProgram;
}

class CheckerboardPainter extends CustomPainter {
  final Color light;
  final Color dark;
  const CheckerboardPainter({
    this.light = const Color(0xFF232336),
    this.dark = const Color(0xFF171726),
  });

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 12.0;
    final pLight = Paint()..color = light;
    final pDark = Paint()..color = dark;
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final even = ((x ~/ cell) + (y ~/ cell)).isEven;
        canvas.drawRect(
          Rect.fromLTWH(x, y, cell, cell),
          even ? pLight : pDark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CheckerboardPainter oldDelegate) => false;
}

/// Crisp resolution-independent starry night / stardust glitter background painter
/// matching popular A3/A4 Arabic photo-collage posters (scales sharply to 300 DPI print!).
class StarryNightPainter extends CustomPainter {
  final Color baseColor;
  final int seed;

  const StarryNightPainter({
    this.baseColor = const Color(0xFF06060A),
    this.seed = 42,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Deep night base with subtle cosmic depth
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.0, -0.15),
          radius: 1.15,
          colors: [
            Color.lerp(baseColor, const Color(0xFF151522), 0.35)!,
            baseColor,
          ],
        ).createShader(rect),
    );

    final rng = math.Random(seed);
    final unit = math.min(size.width, size.height) / 360.0;
    final starPaint = Paint()..style = PaintingStyle.fill;

    // 260 crisp multi-size starlight speckles & subtle dust bokeh
    for (int i = 0; i < 260; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      final kind = rng.nextDouble();
      if (kind < 0.72) {
        // Fine stardust pinpoint
        final r = (0.45 + rng.nextDouble() * 0.9) * unit;
        starPaint.color =
            Colors.white.withValues(alpha: 0.28 + rng.nextDouble() * 0.55);
        canvas.drawCircle(Offset(x, y), r.clamp(0.4, 8.0), starPaint);
      } else if (kind < 0.94) {
        // Medium bright star with soft halo
        final r = (1.1 + rng.nextDouble() * 1.3) * unit;
        starPaint.color =
            Colors.white.withValues(alpha: 0.14 + rng.nextDouble() * 0.14);
        canvas.drawCircle(Offset(x, y), (r * 2.1).clamp(1.0, 16.0), starPaint);
        starPaint.color =
            Colors.white.withValues(alpha: 0.65 + rng.nextDouble() * 0.32);
        canvas.drawCircle(Offset(x, y), r.clamp(0.7, 10.0), starPaint);
      } else {
        // Delicate 4-point sparkle glint
        final r = (2.2 + rng.nextDouble() * 2.0) * unit;
        starPaint.color =
            Colors.white.withValues(alpha: 0.78 + rng.nextDouble() * 0.2);
        final path = Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r, y)
          ..quadraticBezierTo(x, y, x, y - r)
          ..close();
        canvas.drawPath(path, starPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant StarryNightPainter oldDelegate) =>
      oldDelegate.baseColor != baseColor || oldDelegate.seed != seed;
}
