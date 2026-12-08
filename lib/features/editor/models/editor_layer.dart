import 'package:flutter/material.dart';

enum LayerType { image, text, shape, sticker }

enum ShapeKind { rect, circle, star, arrow, polygon, line, frame, badge }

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

/// Unified serializable layer model powering Pixora's multi-layer graphic design engine.
class EditorLayer {
  final String id;
  final String name;
  final LayerType type;

  // Spatial transform in normalized canvas coordinates (0.5, 0.5 = center)
  final double x;
  final double y;
  final double scale;
  final double rotation; // radians
  final double width; // base logical width on a 400px canvas reference
  final double height;

  // Layer controls
  final double opacity;
  final bool visible;
  final bool locked;
  final LayerBlendMode blendMode;
  final String? groupId;

  // Image payload
  final String? imagePath;
  final String? fullResImagePath;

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
  final int color;
  final List<int>? gradientColors;
  final int? strokeColor;
  final double strokeWidth;
  final bool hasShadow;
  final bool hasGlow;
  final int? backgroundColor;
  final double curveAmount; // -1..1 curved text
  final bool extrude3d;
  final String? textAnimation; // none, pulse, shimmer, float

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
    this.text,
    this.fontFamily = 'Cairo',
    this.fontSize = 34,
    this.fontWeight = 700,
    this.italic = false,
    this.underline = false,
    this.letterSpacing = 0.0,
    this.lineHeight = 1.25,
    this.textAlign = 1,
    this.color = 0xFFFFFFFF,
    this.gradientColors,
    this.strokeColor,
    this.strokeWidth = 0.0,
    this.hasShadow = false,
    this.hasGlow = false,
    this.backgroundColor,
    this.curveAmount = 0.0,
    this.extrude3d = false,
    this.textAnimation,
    this.shapeKind = ShapeKind.rect,
    this.cornerRadius = 18.0,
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
    String? fullResImagePath,
    String? text,
    String? fontFamily,
    double? fontSize,
    int? fontWeight,
    bool? italic,
    bool? underline,
    double? letterSpacing,
    double? lineHeight,
    int? textAlign,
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
      imagePath: imagePath ?? this.imagePath,
      fullResImagePath: fullResImagePath ?? this.fullResImagePath,
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      fontWeight: fontWeight ?? this.fontWeight,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      letterSpacing: letterSpacing ?? this.letterSpacing,
      lineHeight: lineHeight ?? this.lineHeight,
      textAlign: textAlign ?? this.textAlign,
      color: color ?? this.color,
      gradientColors: clearGradient ? null : (gradientColors ?? this.gradientColors),
      strokeColor: clearStroke ? null : (strokeColor ?? this.strokeColor),
      strokeWidth: strokeWidth ?? this.strokeWidth,
      hasShadow: hasShadow ?? this.hasShadow,
      hasGlow: hasGlow ?? this.hasGlow,
      backgroundColor: clearBackground ? null : (backgroundColor ?? this.backgroundColor),
      curveAmount: curveAmount ?? this.curveAmount,
      extrude3d: extrude3d ?? this.extrude3d,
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
        'text': text,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'fontWeight': fontWeight,
        'italic': italic,
        'underline': underline,
        'letterSpacing': letterSpacing,
        'lineHeight': lineHeight,
        'textAlign': textAlign,
        'color': color,
        'gradientColors': gradientColors,
        'strokeColor': strokeColor,
        'strokeWidth': strokeWidth,
        'hasShadow': hasShadow,
        'hasGlow': hasGlow,
        'backgroundColor': backgroundColor,
        'curveAmount': curveAmount,
        'extrude3d': extrude3d,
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
      text: json['text'] as String?,
      fontFamily: (json['fontFamily'] as String?) ?? 'Cairo',
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 34,
      fontWeight: (json['fontWeight'] as int?) ?? 700,
      italic: (json['italic'] as bool?) ?? false,
      underline: (json['underline'] as bool?) ?? false,
      letterSpacing: (json['letterSpacing'] as num?)?.toDouble() ?? 0.0,
      lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.25,
      textAlign: (json['textAlign'] as int?) ?? 1,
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
      textAnimation: json['textAnimation'] as String?,
      shapeKind: ShapeKind.values.firstWhere(
        (e) => e.name == json['shapeKind'],
        orElse: () => ShapeKind.rect,
      ),
      cornerRadius: (json['cornerRadius'] as num?)?.toDouble() ?? 18.0,
      stickerGlyph: json['stickerGlyph'] as String?,
    );
  }
}
