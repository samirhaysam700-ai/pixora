import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/draw_stroke.dart';
import '../models/editor_layer.dart';
import '../models/effect_state.dart';

/// Resolves any of Pixora's 50+ Arabic & Latin font families safely via GoogleFonts.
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
  try {
    return GoogleFonts.getFont(fontFamily, textStyle: base);
  } catch (_) {
    return base;
  }
}

/// 52 curated Arabic & Latin typography families supported by Pixora.
const List<String> pixoraFontCatalog = [
  // Arabic-first families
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
  'Readex Pro',
  'Reem Kufi',
  'Rubik',
  'Scheherazade New',
  'Vazirmatn',
  // Latin display, serif, sans & script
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
];

/// Renders a single [EditorLayer] (Image, Text, Vector Shape, or Sticker).
class LayerContentWidget extends StatelessWidget {
  final EditorLayer layer;
  final double canvasScale;

  const LayerContentWidget({
    super.key,
    required this.layer,
    this.canvasScale = 1.0,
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

  Widget _buildImage() {
    final path = layer.imagePath;
    final w = layer.width * canvasScale;
    final h = layer.height * canvasScale;
    if (path != null && File(path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(layer.cornerRadius * canvasScale),
        child: Image.file(
          File(path),
          width: w,
          height: h,
          fit: BoxFit.cover,
        ),
      );
    }
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: Colors.white12,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Icon(Icons.image_outlined, color: Colors.white54, size: 36),
    );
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
    final content = layer.text ?? 'Pixora';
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

    final shadows = <Shadow>[
      if (layer.hasShadow)
        Shadow(
          color: Colors.black.withValues(alpha: 0.65),
          blurRadius: 12 * canvasScale,
          offset: Offset(0, 4 * canvasScale),
        ),
      if (layer.hasGlow) ...[
        Shadow(
          color: Color(layer.color).withValues(alpha: 0.85),
          blurRadius: 18 * canvasScale,
        ),
        Shadow(
          color: const Color(0xFFFF5CA8).withValues(alpha: 0.7),
          blurRadius: 30 * canvasScale,
        ),
      ],
      if (layer.extrude3d)
        for (int i = 1; i <= 5; i++)
          Shadow(
            color: Colors.black.withValues(alpha: 0.45),
            offset: Offset(i * 1.4 * canvasScale, i * 1.6 * canvasScale),
          ),
    ];

    Widget textCore = Stack(
      alignment: Alignment.center,
      children: [
        if (layer.strokeWidth > 0 && layer.strokeColor != null)
          Text(
            content,
            textAlign: layer.flutterTextAlign,
            style: resolvePixoraFont(
              layer.fontFamily,
              fontSize: scaledSize,
              fontWeight: layer.flutterFontWeight,
              color: Color(layer.strokeColor!),
              italic: layer.italic,
              underline: layer.underline,
              letterSpacing: layer.letterSpacing * canvasScale,
              height: layer.lineHeight,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = layer.strokeWidth * canvasScale
                ..color = Color(layer.strokeColor!),
            ),
          ),
        Text(
          content,
          textAlign: layer.flutterTextAlign,
          style: resolvePixoraFont(
            layer.fontFamily,
            fontSize: scaledSize,
            fontWeight: layer.flutterFontWeight,
            color: Color(layer.color),
            italic: layer.italic,
            underline: layer.underline,
            letterSpacing: layer.letterSpacing * canvasScale,
            height: layer.lineHeight,
            shadows: shadows.isEmpty ? null : shadows,
          ),
        ),
      ],
    );

    if (layer.gradientColors != null && layer.gradientColors!.length >= 2) {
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

    if (layer.textAnimation != null &&
        layer.textAnimation!.isNotEmpty &&
        layer.textAnimation != 'none') {
      return _AnimatedTextPreset(
        preset: layer.textAnimation!,
        child: textCore,
      );
    }

    return textCore;
  }
}

class _AnimatedTextPreset extends StatefulWidget {
  final String preset;
  final Widget child;
  const _AnimatedTextPreset({required this.preset, required this.child});

  @override
  State<_AnimatedTextPreset> createState() => _AnimatedTextPresetState();
}

class _AnimatedTextPresetState extends State<_AnimatedTextPreset>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final v = Curves.easeInOutSine.transform(_ctrl.value);
        switch (widget.preset) {
          case 'pulse':
            return Transform.scale(scale: 0.96 + 0.08 * v, child: child);
          case 'float':
            return Transform.translate(offset: Offset(0, -6 + 12 * v), child: child);
          case 'glow':
            return Opacity(opacity: 0.75 + 0.25 * v, child: child);
          default:
            return child!;
        }
      },
      child: widget.child,
    );
  }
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

/// Paints freehand strokes across all 6 brushes (pen, marker, highlighter, spray, neon, eraser).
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
          // Outer neon halo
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

/// Renders GPU GLSL FragmentShader effects (vignette, grain, glitch, light leak)
/// plus procedural creative overlays (halftone, dust, bokeh, rain, double exposure).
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

    // 1. Real GLSL Fragment Shader pass when loaded
    if (shaderProgram != null &&
        (vignette > 0.01 ||
            grain > 0.01 ||
            effects.glitch > 0.01 ||
            effects.lightLeak > 0.01)) {
      try {
        final shader = shaderProgram!.fragmentShader()
          ..setFloat(0, size.width)
          ..setFloat(1, size.height)
          ..setFloat(2, 1.0) // uTime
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

    // 2. Halftone dots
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

    // 3. Double exposure soft chromatic veil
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

    // 4. Overlays (Dust, Bokeh, Rain)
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

/// Paints a classic subtle checkerboard behind transparent canvases.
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
