import 'package:flutter/material.dart';

enum LayerType { image, text, shape, sticker }

enum ShapeKind { rect, circle, star, arrow, polygon, line, frame, badge }

enum ImageMaskShape { rect, circle, arch, star, hexagon }

enum LayerBlendMode {
  normal,
  multiply,
  screen,
  overlay,
  softLight,
  darken,
  lighten,
  difference,
}

extension LayerBlendModeX on LayerBlendMode {
  BlendMode toFlutterBlendMode() {
    switch (this) {
      case LayerBlendMode.normal:
        return BlendMode.srcOver;
      case LayerBlendMode.multiply:
        return BlendMode.multiply;
      case LayerBlendMode.screen:
        return BlendMode.screen;
      case LayerBlendMode.overlay:
        return BlendMode.overlay;
      case LayerBlendMode.softLight:
        return BlendMode.softLight;
      case LayerBlendMode.darken:
        return BlendMode.darken;
      case LayerBlendMode.lighten:
        return BlendMode.lighten;
      case LayerBlendMode.difference:
        return BlendMode.difference;
    }
  }
}

/// Unified serializable layer model powering warda editor's multi-layer engine,
/// including Canva-style inner image pan/zoom/flip/mask framing and collage cells.
class EditorLayer {
  final String id;
  final String name;
  final LayerType type;

  // Spatial transform in normalized canvas coordinates (0.5, 0.5 = center)
  final double x;
  final double y;
  final double scale;
  final double rotation; // radians
  final double width; // base logical width on a 360px canvas reference
  final double height;

  // Layer controls
  final double opacity;
  final bool visible;
  final bool locked;
  final LayerBlendMode blendMode;
  final String? groupId;

  // Image payload & Canva-style inner crop/pan/zoom/mask + per-image adjustments
  final String? imagePath;
  final String? fullResImagePath;
  final double imageAspectRatio; // naturalWidth / naturalHeight of the photo
  final double imageScale; // 1.0 .. 5.0 zoom INSIDE the frame
  final double imageOffsetX; // pixel-normalized pan INSIDE the frame
  final double imageOffsetY;
  final bool imageFlipH;
  final bool imageFlipV;
  final ImageMaskShape imageMask;
  final bool isCollageCell;
  final double imageBrightness; // -1..1
  final double imageContrast; // -1..1
  final double imageSaturation; // -1..1
  final double imageSharpness; // 0..1
  final double imageBlur; // 0..1

  // Text payload
  final String? text;
  final String fontFamily;
  final double fontSize;
  final int fontWeight; // 300..900
  final bool italic;
  final bool underline;
  final double letterSpacing;
  final double lineHeight;
  final int textAlign; // 0 left, 1 center, 2 right
  final bool? isRtl; // null = auto, true = RTL, false = LTR
  final int color;
  final List<int>? gradientColors;
  final int? strokeColor;
  final double strokeWidth;
  final bool hasShadow;
  final bool hasGlow;
  final int? backgroundColor;
  final double curveAmount; // -1..1 curved text
  final bool extrude3d;
  final String textEffect; // none, neon, shadow, lift, hollow, splice, echo, glitch, extrude3d, retro, doubleOutline
  final int effectColor; // Customizable color for Neon glow, Shadow, Echo, 3D, Splice, Retro, Double Outline
  final double effectIntensity; // 0.1..1.0 intensity / spread / depth
  final String? textAnimation;

  // Shape payload
  final ShapeKind shapeKind;
  final double cornerRadius;

  // Sticker / emoji / icon payload
  final String? stickerGlyph;

  const EditorLayer({
    required this.id,
    required this.name,
    required this.type,
    this.x = 0.5,
    this.y = 0.5,
    this.scale = 1.0,
    this.rotation = 0.0,
    this.width = 220,
    this.height = 120,
    this.opacity = 1.0,
    this.visible = true,
    this.locked = false,
    this.blendMode = LayerBlendMode.normal,
    this.groupId,
    this.imagePath,
    this.fullResImagePath,
    this.imageAspectRatio = 1.0,
    this.imageScale = 1.0,
    this.imageOffsetX = 0.0,
    this.imageOffsetY = 0.0,
    this.imageFlipH = false,
    this.imageFlipV = false,
    this.imageMask = ImageMaskShape.rect,
    this.isCollageCell = false,
    this.imageBrightness = 0.0,
    this.imageContrast = 0.0,
    this.imageSaturation = 0.0,
    this.imageSharpness = 0.0,
    this.imageBlur = 0.0,
    this.text,
    this.fontFamily = 'Cairo',
    this.fontSize = 34,
    this.fontWeight = 700,
    this.italic = false,
    this.underline = false,
    this.letterSpacing = 0.0,
    this.lineHeight = 1.25,
    this.textAlign = 1,
    this.isRtl,
    this.color = 0xFF12121F,
    this.gradientColors,
    this.strokeColor,
    this.strokeWidth = 0.0,
    this.hasShadow = false,
    this.hasGlow = false,
    this.backgroundColor,
    this.curveAmount = 0.0,
    this.extrude3d = false,
    this.textEffect = 'none',
    this.effectColor = 0xFFFF2EE6,
    this.effectIntensity = 0.75,
    this.textAnimation,
    this.shapeKind = ShapeKind.rect,
    this.cornerRadius = 14.0,
    this.stickerGlyph,
  });

  TextAlign get flutterTextAlign {
    switch (textAlign) {
      case 0:
        return TextAlign.start;
      case 2:
        return TextAlign.end;
      default:
        return TextAlign.center;
    }
  }

  FontWeight get flutterFontWeight {
    if (fontWeight <= 300) return FontWeight.w300;
    if (fontWeight <= 400) return FontWeight.w400;
    if (fontWeight <= 500) return FontWeight.w500;
    if (fontWeight <= 600) return FontWeight.w600;
    if (fontWeight <= 700) return FontWeight.w700;
    if (fontWeight <= 800) return FontWeight.w800;
    return FontWeight.w900;
  }

  EditorLayer copyWith({
    String? id,
    String? name,
    LayerType? type,
    double? x,
    double? y,
    double? scale,
    double? rotation,
    double? width,
    double? height,
    double? opacity,
    bool? visible,
    bool? locked,
    LayerBlendMode? blendMode,
    String? groupId,
    bool clearGroupId = false,
    String? imagePath,
    bool clearImagePath = false,
    String? fullResImagePath,
    double? imageAspectRatio,
    double? imageScale,
    double? imageOffsetX,
    double? imageOffsetY,
    bool? imageFlipH,
    bool? imageFlipV,
    ImageMaskShape? imageMask,
    bool? isCollageCell,
    double? imageBrightness,
    double? imageContrast,
    double? imageSaturation,
    double? imageSharpness,
    double? imageBlur,
    String? text,
    String? fontFamily,
    double? fontSize,
    int? fontWeight,
    bool? italic,
    bool? underline,
    double? letterSpacing,
    double? lineHeight,
    int? textAlign,
    bool? isRtl,
    bool clearIsRtl = false,
    int? color,
    List<int>? gradientColors,
    bool clearGradient = false,
    int? strokeColor,
    bool clearStroke = false,
    double? strokeWidth,
    bool? hasShadow,
    bool? hasGlow,
    int? backgroundColor,
    bool clearBackground = false,
    double? curveAmount,
    bool? extrude3d,
    String? textEffect,
    int? effectColor,
    double? effectIntensity,
    String? textAnimation,
    ShapeKind? shapeKind,
    double? cornerRadius,
    String? stickerGlyph,
  }) {
    return EditorLayer(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      x: x ?? this.x,
      y: y ?? this.y,
      scale: scale ?? this.scale,
      rotation: rotation ?? this.rotation,
      width: width ?? this.width,
      height: height ?? this.height,
      opacity: opacity ?? this.opacity,
      visible: visible ?? this.visible,
      locked: locked ?? this.locked,
      blendMode: blendMode ?? this.blendMode,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      imagePath: clearImagePath ? null : (imagePath ?? this.imagePath),
      fullResImagePath: clearImagePath ? null : (fullResImagePath ?? this.fullResImagePath),
      imageAspectRatio: imageAspectRatio ?? this.imageAspectRatio,
      imageScale: imageScale ?? this.imageScale,
      imageOffsetX: imageOffsetX ?? this.imageOffsetX,
      imageOffsetY: imageOffsetY ?? this.imageOffsetY,
      imageFlipH: imageFlipH ?? this.imageFlipH,
      imageFlipV: imageFlipV ?? this.imageFlipV,
      imageMask: imageMask ?? this.imageMask,
      isCollageCell: isCollageCell ?? this.isCollageCell,
      imageBrightness: imageBrightness ?? this.imageBrightness,
      imageContrast: imageContrast ?? this.imageContrast,
      imageSaturation: imageSaturation ?? this.imageSaturation,
      imageSharpness: imageSharpness ?? this.imageSharpness,
      imageBlur: imageBlur ?? this.imageBlur,
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      fontWeight: fontWeight ?? this.fontWeight,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      letterSpacing: letterSpacing ?? this.letterSpacing,
      lineHeight: lineHeight ?? this.lineHeight,
      textAlign: textAlign ?? this.textAlign,
      isRtl: clearIsRtl ? null : (isRtl ?? this.isRtl),
      color: color ?? this.color,
      gradientColors: clearGradient ? null : (gradientColors ?? this.gradientColors),
      strokeColor: clearStroke ? null : (strokeColor ?? this.strokeColor),
      strokeWidth: strokeWidth ?? this.strokeWidth,
      hasShadow: hasShadow ?? this.hasShadow,
      hasGlow: hasGlow ?? this.hasGlow,
      backgroundColor: clearBackground ? null : (backgroundColor ?? this.backgroundColor),
      curveAmount: curveAmount ?? this.curveAmount,
      extrude3d: extrude3d ?? this.extrude3d,
      textEffect: textEffect ?? this.textEffect,
      effectColor: effectColor ?? this.effectColor,
      effectIntensity: effectIntensity ?? this.effectIntensity,
      textAnimation: textAnimation ?? this.textAnimation,
      shapeKind: shapeKind ?? this.shapeKind,
      cornerRadius: cornerRadius ?? this.cornerRadius,
      stickerGlyph: stickerGlyph ?? this.stickerGlyph,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'x': x,
        'y': y,
        'scale': scale,
        'rotation': rotation,
        'width': width,
        'height': height,
        'opacity': opacity,
        'visible': visible,
        'locked': locked,
        'blendMode': blendMode.name,
        'groupId': groupId,
        'imagePath': imagePath,
        'fullResImagePath': fullResImagePath,
        'imageAspectRatio': imageAspectRatio,
        'imageScale': imageScale,
        'imageOffsetX': imageOffsetX,
        'imageOffsetY': imageOffsetY,
        'imageFlipH': imageFlipH,
        'imageFlipV': imageFlipV,
        'imageMask': imageMask.name,
        'isCollageCell': isCollageCell,
        'imageBrightness': imageBrightness,
        'imageContrast': imageContrast,
        'imageSaturation': imageSaturation,
        'imageSharpness': imageSharpness,
        'imageBlur': imageBlur,
        'text': text,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'fontWeight': fontWeight,
        'italic': italic,
        'underline': underline,
        'letterSpacing': letterSpacing,
        'lineHeight': lineHeight,
        'textAlign': textAlign,
        'isRtl': isRtl,
        'color': color,
        'gradientColors': gradientColors,
        'strokeColor': strokeColor,
        'strokeWidth': strokeWidth,
        'hasShadow': hasShadow,
        'hasGlow': hasGlow,
        'backgroundColor': backgroundColor,
        'curveAmount': curveAmount,
        'extrude3d': extrude3d,
        'textEffect': textEffect,
        'effectColor': effectColor,
        'effectIntensity': effectIntensity,
        'textAnimation': textAnimation,
        'shapeKind': shapeKind.name,
        'cornerRadius': cornerRadius,
        'stickerGlyph': stickerGlyph,
      };

  factory EditorLayer.fromJson(Map<String, dynamic> json) {
    return EditorLayer(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Layer',
      type: LayerType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => LayerType.text,
      ),
      x: (json['x'] as num?)?.toDouble() ?? 0.5,
      y: (json['y'] as num?)?.toDouble() ?? 0.5,
      scale: (json['scale'] as num?)?.toDouble() ?? 1.0,
      rotation: (json['rotation'] as num?)?.toDouble() ?? 0.0,
      width: (json['width'] as num?)?.toDouble() ?? 220,
      height: (json['height'] as num?)?.toDouble() ?? 120,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      visible: (json['visible'] as bool?) ?? true,
      locked: (json['locked'] as bool?) ?? false,
      blendMode: LayerBlendMode.values.firstWhere(
        (e) => e.name == json['blendMode'],
        orElse: () => LayerBlendMode.normal,
      ),
      groupId: json['groupId'] as String?,
      imagePath: json['imagePath'] as String?,
      fullResImagePath: json['fullResImagePath'] as String?,
      imageAspectRatio: (json['imageAspectRatio'] as num?)?.toDouble() ?? 1.0,
      imageScale: (json['imageScale'] as num?)?.toDouble() ?? 1.0,
      imageOffsetX: (json['imageOffsetX'] as num?)?.toDouble() ?? 0.0,
      imageOffsetY: (json['imageOffsetY'] as num?)?.toDouble() ?? 0.0,
      imageFlipH: (json['imageFlipH'] as bool?) ?? false,
      imageFlipV: (json['imageFlipV'] as bool?) ?? false,
      imageMask: ImageMaskShape.values.firstWhere(
        (m) => m.name == json['imageMask'],
        orElse: () => ImageMaskShape.rect,
      ),
      isCollageCell: (json['isCollageCell'] as bool?) ?? false,
      imageBrightness: (json['imageBrightness'] as num?)?.toDouble() ?? 0.0,
      imageContrast: (json['imageContrast'] as num?)?.toDouble() ?? 0.0,
      imageSaturation: (json['imageSaturation'] as num?)?.toDouble() ?? 0.0,
      imageSharpness: (json['imageSharpness'] as num?)?.toDouble() ?? 0.0,
      imageBlur: (json['imageBlur'] as num?)?.toDouble() ?? 0.0,
      text: json['text'] as String?,
      fontFamily: (json['fontFamily'] as String?) ?? 'Cairo',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 34,
      fontWeight: (json['fontWeight'] as int?) ?? 700,
      italic: (json['italic'] as bool?) ?? false,
      underline: (json['underline'] as bool?) ?? false,
      letterSpacing: (json['letterSpacing'] as num?)?.toDouble() ?? 0.0,
      lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.25,
      textAlign: (json['textAlign'] as int?) ?? 1,
      isRtl: json['isRtl'] as bool?,
      color: (json['color'] as int?) ?? 0xFFFFFFFF,
      gradientColors: (json['gradientColors'] as List?)
          ?.map((e) => (e as num).toInt())
          .toList(),
      strokeColor: json['strokeColor'] as int?,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 0.0,
      hasShadow: (json['hasShadow'] as bool?) ?? false,
      hasGlow: (json['hasGlow'] as bool?) ?? false,
      backgroundColor: json['backgroundColor'] as int?,
      curveAmount: (json['curveAmount'] as num?)?.toDouble() ?? 0.0,
      extrude3d: (json['extrude3d'] as bool?) ?? false,
      textEffect: (json['textEffect'] as String?) ?? 'none',
      effectColor: (json['effectColor'] as int?) ?? 0xFFFF2EE6,
      effectIntensity: (json['effectIntensity'] as num?)?.toDouble() ?? 0.75,
      textAnimation: json['textAnimation'] as String?,
      shapeKind: ShapeKind.values.firstWhere(
        (e) => e.name == json['shapeKind'],
        orElse: () => ShapeKind.rect,
      ),
      cornerRadius: (json['cornerRadius'] as num?)?.toDouble() ?? 14.0,
      stickerGlyph: json['stickerGlyph'] as String?,
    );
  }
}
