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

    return Opacity(
      opacity: layer.opacity.clamp(0.0, 1.0),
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
    if (path != null && File(path).existsSync()) {
      inner = _CanvaUncroppedPhoto(
        path: path,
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
        color: hidePlaceholders ? Colors.transparent : const Color(0xFFEAEAF5),
        child: hidePlaceholders
            ? null
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_photo_alternate_rounded,
                      color: const Color(0xFF7C5CFF),
                      size: (math.min(w, h) * 0.28).clamp(20.0, 40.0),
                    ),
                    if (w > 78 && h > 64) ...[
                      const SizedBox(height: 4),
                      const Text(
                        'اضغط لإضافة صورة',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF565672),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      );
    }

    // Apply Frame Mask Shape (rect with cornerRadius, circle, arch, star, hexagon)
    Widget framed;
    switch (layer.imageMask) {
      case ImageMaskShape.rect:
        framed = ClipRRect(
          borderRadius: BorderRadius.circular(layer.cornerRadius * canvasScale),
          child: inner,
        );
      case ImageMaskShape.circle:
        framed = ClipOval(child: inner);
      case ImageMaskShape.arch:
      case ImageMaskShape.star:
      case ImageMaskShape.hexagon:
        framed = ClipPath(
          clipper: _ImageMaskClipper(layer.imageMask),
          child: inner,
        );
    }

    // Optional frame border & drop shadow for images
    final hasBorder = layer.strokeWidth > 0 && layer.strokeColor != null;
    if (hasBorder || layer.hasShadow) {
      final isCircle = layer.imageMask == ImageMaskShape.circle;
      framed = Container(
        decoration: BoxDecoration(
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle
              ? null
              : BorderRadius.circular(layer.cornerRadius * canvasScale),
          border: hasBorder
              ? Border.all(
                  color: Color(layer.strokeColor!),
                  width: layer.strokeWidth * canvasScale,
                )
              : null,
          boxShadow: layer.hasShadow
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.38),
                    blurRadius: 16 * canvasScale,
                    offset: Offset(0, 6 * canvasScale),
                  ),
                ]
              : null,
        ),
        child: framed,
      );
    }

    return framed;
  }

  Widget _buildSticker() {
    final glyph = layer.stickerGlyph ?? '✨';
    return Container(
      padding: const EdgeInsets.all(6),
      child: Text(
        glyph,
        style: TextStyle(
          fontSize: layer.fontSize * canvasScale,
          shadows: layer.hasGlow
              ? [
                  const Shadow(color: Color(0xFF7C5CFF), blurRadius: 18),
                  const Shadow(color: Color(0xFFFF5CA8), blurRadius: 28),
                ]
              : layer.hasShadow
                  ? [
                      Shadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
        ),
      ),
    );
  }

  Widget _buildShape() {
    return SizedBox(
      width: layer.width * canvasScale,
      height: layer.height * canvasScale,
      child: CustomPaint(
        painter: _VectorShapePainter(layer: layer, scale: canvasScale),
      ),
    );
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

    final textDir = layer.isRtl == null
        ? null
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

    Widget textCore = Stack(
      alignment: Alignment.center,
      children: stackChildren,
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

    if (layer.backgroundColor != null) {
      textCore = Container(
        padding: EdgeInsets.symmetric(
          horizontal: 14 * canvasScale,
          vertical: 6 * canvasScale,
        ),
        decoration: BoxDecoration(
          color: Color(layer.backgroundColor!),
          borderRadius: BorderRadius.circular(12 * canvasScale),
        ),
        child: textCore,
      );
    }

    return textCore;
  }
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
              fit: BoxFit.fill,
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
    if (path == null || !File(path).existsSync()) {
      return const SizedBox.shrink();
    }
    final aspect = _photoAspectCache[path] ?? layer.imageAspectRatio;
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
                  File(path),
                  width: geom.drawnW,
                  height: geom.drawnH,
                  fit: BoxFit.fill,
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

    if (layer.hasShadow) {
      fillPaint.maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * scale);
    }

    final strokePaint = (layer.strokeWidth > 0 && layer.strokeColor != null)
        ? (Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth * scale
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
        final p = Paint()
          ..color = Color(layer.color)
          ..strokeWidth = math.max(4 * scale, size.height * 0.6)
          ..strokeCap = StrokeCap.round;
        if (layer.gradientColors != null && layer.gradientColors!.length >= 2) {
          p.shader = LinearGradient(
            colors: layer.gradientColors!.map(Color.new).toList(),
          ).createShader(rect);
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
              ..color = Color(layer.strokeColor ?? 0xFFFFD166));
        canvas.drawRRect(outer, framePaint);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.deflate(8 * scale),
            Radius.circular((layer.cornerRadius - 4).clamp(0, 60) * scale),
          ),
          framePaint..strokeWidth = framePaint.strokeWidth * 0.45,
        );
        return;
    }

    if (layer.color != 0 || layer.gradientColors != null) {
      canvas.drawPath(path, fillPaint);
    }
    if (strokePaint != null) {
      canvas.drawPath(path, strokePaint);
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
  bool shouldRepaint(covariant DrawingStrokesPainter oldDelegate) => true;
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
