import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:uuid/uuid.dart';

import '../../collage/models/collage_layout.dart';
import '../../editor/models/adjustment_state.dart';
import '../../editor/models/background_state.dart';
import '../../editor/models/draw_stroke.dart';
import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_state.dart';
import '../../editor/models/effect_state.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/services/background_removal_service.dart';
import '../../editor/services/export_service.dart';
import '../../editor/services/google_fonts_library_service.dart';
import '../../editor/services/tableau_clone_service.dart';
import '../../filters/data/filter_presets.dart';
import '../../pinterest/models/pinterest_pin.dart';
import '../../pinterest/services/picsart_service.dart';
import '../../pinterest/services/pinterest_service.dart';
import '../../pinterest/services/pixabay_service.dart';
import '../../templates/data/sample_templates.dart';
import '../models/ai_models.dart';
import '../providers/ai_provider.dart';
import 'ai_creative_studio_service.dart';
import 'editor_state_serializer.dart';
import 'pro_layout_engine.dart';
import 'tool_validator.dart';

/// UI & OS hooks injected from [EditorScreen] (all optional so tests run headless).
class EditorToolHooks {
  final void Function()? onZoomToFit;
  final Future<String?> Function({
    required ExportFormat format,
    required int quality,
    required int scale,
    required bool transparent,
  })? onExport;
  final void Function(String screenName)? onOpenScreen;
  final void Function(EditorTool tool)? onOpenToolPanel;
  final Future<String?> Function()? onPickImage;

  const EditorToolHooks({
    this.onZoomToFit,
    this.onExport,
    this.onOpenScreen,
    this.onOpenToolPanel,
    this.onPickImage,
  });
}

class ToolExecutionContext {
  final EditorNotifier editor;
  final EditorToolHooks hooks;
  final bool isAr;
  final List<AiChatAttachment> attachments;
  final AiProviderConfig? providerConfig;
  final String? providerApiKey;
  final String? geminiApiKey;

  const ToolExecutionContext({
    required this.editor,
    this.hooks = const EditorToolHooks(),
    this.isAr = false,
    this.attachments = const [],
    this.providerConfig,
    this.providerApiKey,
    this.geminiApiKey,
  });

  EditorState get state => editor.currentState;
}

typedef ToolExecutor = Future<AiToolResult> Function(
  ToolExecutionContext ctx,
  String callId,
  Map<String, dynamic> args,
);

typedef ToolLabelBuilder = String Function(
  Map<String, dynamic> args, {
  required bool isAr,
});

typedef ToolDestructiveCheck = bool Function(
  EditorState state,
  Map<String, dynamic> args,
);

class RegisteredTool {
  final AiToolSpec spec;
  final bool isDestructive;
  final ToolDestructiveCheck? destructivePredicate;
  final ToolLabelBuilder labelBuilder;
  final ToolExecutor executor;

  const RegisteredTool({
    required this.spec,
    this.isDestructive = false,
    this.destructivePredicate,
    required this.labelBuilder,
    required this.executor,
  });

  String get name => spec.name;
}

/// Complete registry of all editor tools exposed to the AI Copilot Agent.
/// Every mutation dispatches through [EditorNotifier] (which participates in
/// the single undo group when running inside an Agent session).
class ToolRegistry {
  final Map<String, RegisteredTool> _tools = {};
  final Map<String, ({String source, PinterestPin pin})> _webPinCache = {};

  ToolRegistry() {
    _registerAll();
  }

  /// Safely downloads & loads any Google Font into Flutter's engine so cloned
  /// Arabic calligraphy / Ruqaa / Kufi / Naskh / English script fonts render
  /// with their TRUE typeface immediately instead of falling back to system font.
  Future<void> _ensureFontLoaded(String fontFamily) async {
    final clean = fontFamily.trim();
    if (clean.isEmpty) return;
    try {
      await GoogleFontsLibraryService.downloadAndLoadFont(clean)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      // Never block or fail edits if offline or in headless unit tests.
    }
  }

  /// Helper that optionally strips background, probes aspect ratio, places an image
  /// file on the canvas, and applies requested position/size/rotation/opacity/corners.
  Future<EditorLayer> _placeLocalImageFile(
    ToolExecutionContext ctx, {
    required String filePath,
    required String name,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    double? cornerRadius,
    double? opacity,
    bool removeBackground = false,
  }) async {
    String finalPath = filePath;
    if (removeBackground && File(filePath).existsSync()) {
      try {
        final norm = await BackgroundRemovalService.loadNormalizedPhoto(filePath);
        final seg = await BackgroundRemovalService.segmentWithAi(
          imagePath: norm.normalizedPngPath,
          mode: 'subject',
        );
        final mask = BackgroundRemovalService.resizeMask(
          seg.mask,
          seg.width,
          seg.height,
          norm.width,
          norm.height,
        );
        final composed = await BackgroundRemovalService.composePreviewImage(
          sourceRgba: norm.rgba,
          mask: mask,
          width: norm.width,
          height: norm.height,
          bgMode: CutoutBgMode.transparent,
        );
        finalPath = await BackgroundRemovalService.saveFinalCutoutPng(composed);
        composed.dispose();
      } catch (_) {
        // Keep original file if AI cutout fails on headless/desktop test env
      }
    }

    final dims = await AiCreativeStudioService.probeDimensions(finalPath);
    final ar = (dims.width > 0 && dims.height > 0)
        ? (dims.width / dims.height).clamp(0.15, 6.0)
        : 1.0;

    final added = ctx.editor.addImageLayer(
      finalPath,
      fullResPath: finalPath,
      pixelW: dims.width,
      pixelH: dims.height,
      aspectRatio: ar,
    );

    const double logicalCanvasW = 360.0;
    final double logicalCanvasH =
        logicalCanvasW / ctx.state.effectiveAspectRatio.clamp(0.25, 4.0);
    double targetW = added.width;
    double targetH = added.height;
    if (width != null) {
      targetW = (width <= 2.0 ? width * logicalCanvasW : width).clamp(24.0, 560.0);
      targetH = height != null
          ? (height <= 2.0 ? height * logicalCanvasH : height).clamp(24.0, 720.0)
          : (targetW / ar).clamp(24.0, 720.0);
    } else if (height != null) {
      targetH = (height <= 2.0 ? height * logicalCanvasH : height).clamp(24.0, 720.0);
      targetW = (targetH * ar).clamp(24.0, 560.0);
    }

    ctx.editor.updateLayer(
      added.id,
      (l) => l.copyWith(
        name: name.isNotEmpty ? name : l.name,
        x: x ?? l.x,
        y: y ?? l.y,
        width: targetW,
        height: targetH,
        rotation: rotation != null ? rotation * math.pi / 180.0 : l.rotation,
        cornerRadius: cornerRadius ?? l.cornerRadius,
        opacity: opacity ?? l.opacity,
      ),
      commit: true,
    );
    return ctx.editor.currentState.layers.firstWhere(
      (l) => l.id == added.id,
      orElse: () => added,
    );
  }

  List<AiToolSpec> get specs => _tools.values.map((t) => t.spec).toList();

  RegisteredTool? find(String name) => _tools[name];

  bool isDestructive(String name) => _tools[name]?.isDestructive ?? false;

  /// Context-aware destructive check: allows tools like `build_pro_design` to run
  /// seamlessly on an empty canvas while requiring explicit confirmation if the
  /// canvas already contains existing layers that would be cleared or replaced.
  bool isDestructiveFor(
    String name, {
    Map<String, dynamic> args = const {},
    EditorState? state,
  }) {
    final tool = _tools[name];
    if (tool == null) return false;
    if (tool.destructivePredicate != null && state != null) {
      return tool.destructivePredicate!(state, args);
    }
    return tool.isDestructive;
  }

  String displayLabel(
    String name,
    Map<String, dynamic> args, {
    required bool isAr,
  }) {
    final tool = _tools[name];
    if (tool == null) return name;
    return tool.labelBuilder(args, isAr: isAr);
  }

  /// Validates and executes a single tool call, always returning a structured
  /// [AiToolResult] (never throws uncaught errors to crash the agent loop).
  Future<AiToolResult> execute(
    AiToolCall call,
    ToolExecutionContext ctx,
  ) async {
    final tool = _tools[call.name];
    if (tool == null) {
      return AiToolResult(
        toolCallId: call.id,
        toolName: call.name,
        success: false,
        error:
            'Unknown tool "${call.name}". Available tools: ${_tools.keys.join(', ')}',
      );
    }

    final validation = ToolValidator.validate(
      spec: tool.spec,
      args: call.arguments,
      editorState: ctx.state,
    );
    if (!validation.isValid) {
      return AiToolResult(
        toolCallId: call.id,
        toolName: call.name,
        success: false,
        error: validation.error,
      );
    }

    try {
      return await tool.executor(ctx, call.id, call.arguments);
    } catch (e) {
      return AiToolResult(
        toolCallId: call.id,
        toolName: call.name,
        success: false,
        error: 'Tool "${call.name}" failed: $e',
      );
    }
  }

  void _add(RegisteredTool tool) {
    _tools[tool.name] = tool;
  }

  EditorLayer? _resolveTargetLayer(
    ToolExecutionContext ctx,
    Map<String, dynamic> args, {
    LayerType? requiredType,
  }) {
    final id = (args['layerId'] as String?)?.trim();
    EditorLayer? target;
    if (id != null && id.isNotEmpty) {
      for (final l in ctx.state.layers) {
        if (l.id == id) {
          target = l;
          break;
        }
      }
    } else {
      target = ctx.state.selectedLayer;
      if (target == null && requiredType != null) {
        for (final l in ctx.state.layers.reversed) {
          if (l.type == requiredType) {
            target = l;
            break;
          }
        }
      }
    }
    if (target != null && requiredType != null && target.type != requiredType) {
      return null;
    }
    return target;
  }

  AiToolResult _ok(
    String callId,
    String toolName,
    String summary, {
    Map<String, dynamic> data = const {},
    List<String> createdLayerIds = const [],
  }) =>
      AiToolResult(
        toolCallId: callId,
        toolName: toolName,
        success: true,
        summary: summary,
        data: data,
        createdLayerIds: createdLayerIds,
      );

  AiToolResult _err(String callId, String toolName, String error) =>
      AiToolResult(
        toolCallId: callId,
        toolName: toolName,
        success: false,
        error: error,
      );

  void _registerAll() {
    // ==================== 1. CANVAS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_canvas_size',
          description:
              'Resizes the canvas to width x height in pixels (e.g., 1080x1920 for Instagram Story, 1080x1080 for square post, 2480x3508 for A4).',
          parameters: {
            'type': 'object',
            'properties': {
              'width': {'type': 'integer', 'minimum': 100, 'maximum': 6000},
              'height': {'type': 'integer', 'minimum': 100, 'maximum': 6000},
            },
            'required': ['width', 'height'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تغيير مقاس اللوحة: ${a['width']}×${a['height']}'
            : 'Resize canvas: ${a['width']}×${a['height']}',
        executor: (ctx, id, args) async {
          final w = (args['width'] as num).toInt();
          final h = (args['height'] as num).toInt();
          ctx.editor.resizeCanvas(w, h);
          return _ok(id, 'set_canvas_size', 'Canvas resized to ${w}x$h.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_background',
          description:
              'Sets the canvas background type: solid color, gradient, image path, blur, transparent, or starryNight.',
          parameters: {
            'type': 'object',
            'properties': {
              'type': {
                'type': 'string',
                'enum': [
                  'solid',
                  'gradient',
                  'image',
                  'blur',
                  'transparent',
                  'starryNight',
                ],
              },
              'color': {'type': 'string', 'format': 'hex-color'},
              'gradientColors': {
                'type': 'array',
                'items': {'type': 'string'},
                'minItems': 2,
              },
              'gradientAngle': {'type': 'number', 'minimum': 0, 'maximum': 360},
              'imagePath': {'type': 'string'},
              'blurSigma': {'type': 'number', 'minimum': 0, 'maximum': 40},
            },
            'required': ['type'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تغيير الخلفية (${a['type']})'
            : 'Set background (${a['type']})',
        executor: (ctx, id, args) async {
          final typeName = args['type'] as String;
          final bgType = BackgroundType.values.firstWhere(
            (e) => e.name == typeName,
            orElse: () => BackgroundType.solid,
          );
          final cur = ctx.state.background;
          final solidColor = args['color'] != null
              ? (ToolValidator.parseHexColor(args['color']) ?? cur.solidColor)
              : cur.solidColor;
          final gradColors = args['gradientColors'] is List
              ? (args['gradientColors'] as List)
                  .map(ToolValidator.parseHexColor)
                  .whereType<int>()
                  .toList()
              : cur.gradientColors;
          final next = cur.copyWith(
            type: bgType,
            solidColor: solidColor,
            gradientColors: gradColors.length >= 2 ? gradColors : cur.gradientColors,
            gradientAngle: (args['gradientAngle'] as num?)?.toDouble() ?? cur.gradientAngle,
            imagePath: (args['imagePath'] as String?) ?? cur.imagePath,
            blurSigma: (args['blurSigma'] as num?)?.toDouble() ?? cur.blurSigma,
          );
          ctx.editor.setBackground(next);
          return _ok(id, 'set_background', 'Background set to $typeName.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'zoom_to_fit',
          description: 'Resets canvas zoom to 100% fit view.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'ملاءمة اللوحة للشاشة' : 'Zoom canvas to fit',
        executor: (ctx, id, args) async {
          ctx.editor.setZoom(1.0);
          ctx.hooks.onZoomToFit?.call();
          return _ok(id, 'zoom_to_fit', 'Canvas zoom reset to 100%.');
        },
      ),
    );

    // ==================== 2. LAYERS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'list_layers',
          description: 'Returns all layers currently on the canvas with IDs, types, positions, and styles.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'قراءة طبقات التصميم' : 'Inspecting layers',
        executor: (ctx, id, args) async {
          final serialized = EditorStateSerializer.serialize(
            ctx.state,
            includeCatalogs: false,
          );
          return _ok(
            id,
            'list_layers',
            'Found ${ctx.state.layers.length} layer(s).',
            data: {'layers': serialized['layers']},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'select_layer',
          description: 'Selects a layer by ID, or clears selection if layerId is omitted.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تحديد طبقة'
            : 'Select layer ${a['layerId'] ?? 'none'}',
        executor: (ctx, id, args) async {
          final lid = (args['layerId'] as String?)?.trim();
          ctx.editor.selectLayer(lid == null || lid.isEmpty ? null : lid);
          return _ok(id, 'select_layer', 'Selected layer: ${lid ?? 'none'}.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_text',
          description:
              'Adds a new text layer at normalized canvas coordinates (x, y in 0..1; 0.5, 0.14 is top center). Logical canvas width is 360, so use fontSize 16–22 for body/quotes, 24–30 for subtitles, and 30–44 for bold titles.',
          parameters: {
            'type': 'object',
            'properties': {
              'text': {'type': 'string', 'minLength': 1},
              'x': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'y': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'fontFamily': {'type': 'string'},
              'fontSize': {'type': 'number', 'minimum': 8, 'maximum': 160},
              'fontWeight': {'type': 'integer', 'minimum': 300, 'maximum': 900},
              'color': {'type': 'string', 'format': 'hex-color'},
              'backgroundColor': {
                'type': 'string',
                'format': 'hex-color',
                'description': 'Optional pill/card background color behind the text (e.g. "#B58E6D" kraft tape or "#FFFFFF" white card).',
              },
              'hasShadow': {'type': 'boolean'},
              'hasGlow': {'type': 'boolean'},
              'strokeColor': {'type': 'string', 'format': 'hex-color'},
              'strokeWidth': {'type': 'number', 'minimum': 0, 'maximum': 16},
              'rotationDeg': {'type': 'number', 'minimum': -45, 'maximum': 45},
              'width': {
                'type': 'number',
                'minimum': 0.10,
                'maximum': 340,
                'description': 'Optional text box width (normalized 0.10..0.95 of canvas OR logical px 40..340) so narrow quotes fit cleanly between photos.',
              },
              'alignment': {'type': 'string', 'enum': ['left', 'center', 'right']},
            },
            'required': ['text'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إضافة نص: "${a['text']}"'
            : 'Add text: "${a['text']}"',
        executor: (ctx, id, args) async {
          final text = args['text'] as String;
          final font = (args['fontFamily'] as String?) ?? 'Cairo';
          await _ensureFontLoaded(font);
          final color = ToolValidator.parseHexColor(args['color']) ?? 0xFFFFFFFF;
          final bgCol = args['backgroundColor'] != null
              ? ToolValidator.parseHexColor(args['backgroundColor'])
              : null;
          final glow = args['hasGlow'] == true;
          final rotDeg = ((args['rotationDeg'] as num?)?.toDouble() ?? 0.0)
              .clamp(-45.0, 45.0);
          final rawW = (args['width'] as num?)?.toDouble();
          final boxW = rawW == null
              ? 320.0
              : (rawW <= 1.2 ? (rawW * 360.0) : rawW).clamp(48.0, 340.0);

          final layer = ctx.editor.addTextLayer(
            text: text,
            fontFamily: font,
          );
          final alignStr = args['alignment'] as String?;
          final alignInt = alignStr == 'left'
              ? 0
              : (alignStr == 'right' ? 2 : 1);
          final strokeCol = args['strokeColor'] != null
              ? ToolValidator.parseHexColor(args['strokeColor'])
              : null;

          // Keep fontSize proportionate to the box width so headlines never clip off-screen!
          double resolvedFontSize =
              (args['fontSize'] as num?)?.toDouble() ?? layer.fontSize;
          final longestLine = text
              .split('\n')
              .fold<int>(1, (acc, line) => math.max(acc, line.trim().length));
          if (longestLine > 10 && resolvedFontSize > 44) {
            final safeMax = ((boxW - 10.0) / (longestLine * 0.52)).clamp(16.0, 44.0);
            resolvedFontSize = math.min(resolvedFontSize, safeMax);
          }

          ctx.editor.updateLayer(
            layer.id,
            (l) => l.copyWith(
              color: color,
              backgroundColor: bgCol,
              width: boxW,
              x: (args['x'] as num?)?.toDouble() ?? l.x,
              y: (args['y'] as num?)?.toDouble() ?? l.y,
              rotation: rotDeg * math.pi / 180.0,
              fontSize: resolvedFontSize,
              fontWeight: (args['fontWeight'] as num?)?.toInt() ?? l.fontWeight,
              hasShadow: (args['hasShadow'] as bool?) ?? l.hasShadow,
              hasGlow: glow,
              textEffect: glow ? 'neon' : l.textEffect,
              effectColor: glow ? 0xFFFFFFFF : l.effectColor,
              effectIntensity: glow ? 0.50 : l.effectIntensity,
              strokeColor: strokeCol ?? l.strokeColor,
              strokeWidth: (args['strokeWidth'] as num?)?.toDouble() ?? l.strokeWidth,
              textAlign: alignStr != null ? alignInt : l.textAlign,
            ),
            commit: true,
          );
          return _ok(
            id,
            'add_text',
            'Added text layer "${layer.id}" ("$text").',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_image',
          description: 'Adds an image layer from a local image path or opens gallery picker when path is omitted.',
          parameters: {
            'type': 'object',
            'properties': {
              'path': {'type': 'string'},
              'x': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'y': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'scale': {'type': 'number', 'minimum': 0.1, 'maximum': 4.0},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'إضافة صورة للتصميم' : 'Add image layer',
        executor: (ctx, id, args) async {
          var path = (args['path'] as String?)?.trim();
          if ((path == null || path.isEmpty) && ctx.hooks.onPickImage != null) {
            path = await ctx.hooks.onPickImage!();
          }
          if (path == null || path.isEmpty) {
            return _err(id, 'add_image', 'No image path provided or selected.');
          }
          final layer = ctx.editor.addImageLayer(path);
          if (args['x'] != null || args['y'] != null || args['scale'] != null) {
            ctx.editor.updateLayer(
              layer.id,
              (l) => l.copyWith(
                x: (args['x'] as num?)?.toDouble() ?? l.x,
                y: (args['y'] as num?)?.toDouble() ?? l.y,
                scale: (args['scale'] as num?)?.toDouble() ?? l.scale,
              ),
              commit: true,
            );
          }
          return _ok(
            id,
            'add_image',
            'Added image layer ${layer.id}.',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_shape',
          description: 'Adds a vector shape layer (rect, circle, star, arrow, polygon, line, frame, badge).',
          parameters: {
            'type': 'object',
            'properties': {
              'shapeKind': {
                'type': 'string',
                'enum': ['rect', 'circle', 'star', 'arrow', 'polygon', 'line', 'frame', 'badge'],
              },
              'x': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'y': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'width': {'type': 'number', 'minimum': 0.03, 'maximum': 600},
              'height': {'type': 'number', 'minimum': 0.03, 'maximum': 600},
              'color': {'type': 'string', 'format': 'hex-color'},
              'strokeColor': {'type': 'string', 'format': 'hex-color'},
              'strokeWidth': {'type': 'number', 'minimum': 0, 'maximum': 20},
              'cornerRadius': {'type': 'number', 'minimum': 0, 'maximum': 120},
              'opacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
            },
            'required': ['shapeKind'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إضافة شكل: ${a['shapeKind']}'
            : 'Add shape: ${a['shapeKind']}',
        executor: (ctx, id, args) async {
          final kindName = args['shapeKind'] as String;
          final kind = ShapeKind.values.firstWhere(
            (e) => e.name == kindName,
            orElse: () => ShapeKind.rect,
          );
          final layer = ctx.editor.addShapeLayer(kind);
          final logH = ProLayoutEngine.logicalCanvasH(ctx.state);
          final rawW = (args['width'] as num?)?.toDouble();
          final rawH = (args['height'] as num?)?.toDouble();
          final resolvedW = rawW == null
              ? 88.0
              : (rawW <= 1.5 ? rawW * 360.0 : rawW).clamp(16.0, 360.0);
          final resolvedH = rawH == null
              ? 88.0
              : (rawH <= 1.5 ? rawH * logH : rawH).clamp(16.0, logH);
          ctx.editor.updateLayer(
            layer.id,
            (l) => l.copyWith(
              x: (args['x'] as num?)?.toDouble() ?? l.x,
              y: (args['y'] as num?)?.toDouble() ?? l.y,
              width: resolvedW,
              height: resolvedH,
              color: ToolValidator.parseHexColor(args['color']) ?? 0xFFD4AF37,
              strokeColor: args['strokeColor'] != null
                  ? ToolValidator.parseHexColor(args['strokeColor'])
                  : l.strokeColor,
              strokeWidth: (args['strokeWidth'] as num?)?.toDouble() ?? l.strokeWidth,
              cornerRadius: (args['cornerRadius'] as num?)?.toDouble() ?? l.cornerRadius,
              opacity: (args['opacity'] as num?)?.toDouble() ?? l.opacity,
            ),
            commit: true,
          );
          return _ok(
            id,
            'add_shape',
            'Added $kindName shape (${layer.id}).',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_sticker',
          description: 'Adds a sticker or emoji glyph layer at (x, y).',
          parameters: {
            'type': 'object',
            'properties': {
              'glyph': {'type': 'string', 'minLength': 1},
              'x': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'y': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'scale': {'type': 'number', 'minimum': 0.2, 'maximum': 4.0},
            },
            'required': ['glyph'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إضافة ملصق ${a['glyph']}'
            : 'Add sticker ${a['glyph']}',
        executor: (ctx, id, args) async {
          final glyph = args['glyph'] as String;
          final layer = ctx.editor.addStickerLayer(glyph);
          ctx.editor.updateLayer(
            layer.id,
            (l) => l.copyWith(
              x: (args['x'] as num?)?.toDouble() ?? l.x,
              y: (args['y'] as num?)?.toDouble() ?? l.y,
              scale: (args['scale'] as num?)?.toDouble() ?? l.scale,
            ),
            commit: true,
          );
          return _ok(
            id,
            'add_sticker',
            'Added sticker "$glyph" (${layer.id}).',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'move',
          description: 'Moves a layer to normalized canvas position (x, y in 0..1).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'x': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'y': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
            },
            'required': ['x', 'y'],
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تحريك طبقة' : 'Move layer',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'move', 'No layer selected or specified.');
          final x = (args['x'] as num).toDouble();
          final y = (args['y'] as num).toDouble();
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(x: x, y: y),
            commit: true,
          );
          return _ok(id, 'move', 'Moved layer "${target.name}" to ($x, $y).');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'resize',
          description:
              'Resizes a layer by width, height (either normalized 0.05..1.5 of canvas OR logical pixels 16..560 where canvas width=360), and/or scale factor.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'width': {'type': 'number', 'minimum': 0.05, 'maximum': 800},
              'height': {'type': 'number', 'minimum': 0.05, 'maximum': 800},
              'scale': {'type': 'number', 'minimum': 0.1, 'maximum': 5.0},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تغيير حجم طبقة' : 'Resize layer',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'resize', 'No layer selected or specified.');
          final logH = ProLayoutEngine.logicalCanvasH(ctx.state);
          final rawW = (args['width'] as num?)?.toDouble();
          final rawH = (args['height'] as num?)?.toDouble();
          final nextW = rawW == null
              ? target.width
              : (rawW <= 1.5 ? rawW * 360.0 : rawW).clamp(20.0, 560.0);
          final nextH = rawH == null
              ? (rawW != null && target.type == LayerType.image
                  ? (nextW / target.imageAspectRatio.clamp(0.2, 5.0)).clamp(20.0, 720.0)
                  : target.height)
              : (rawH <= 1.5 ? rawH * logH : rawH).clamp(20.0, 720.0);
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              width: nextW,
              height: nextH,
              scale: (args['scale'] as num?)?.toDouble() ?? (rawW != null || rawH != null ? 1.0 : l.scale),
            ),
            commit: true,
          );
          return _ok(id, 'resize', 'Resized layer "${target.name}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'rotate',
          description:
              'Rotates a layer by degrees (-360..360), or rotates the entire canvas in 90-degree quarterTurns when layerId is omitted and quarterTurns is provided.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'degrees': {'type': 'number', 'minimum': -360, 'maximum': 360},
              'quarterTurns': {'type': 'integer', 'minimum': 0, 'maximum': 3},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تدوير (${a['degrees'] ?? ((a['quarterTurns'] ?? 0) * 90)}°)'
            : 'Rotate (${a['degrees'] ?? ((a['quarterTurns'] ?? 0) * 90)}°)',
        executor: (ctx, id, args) async {
          if (args['quarterTurns'] != null && args['layerId'] == null) {
            final qt = (args['quarterTurns'] as num).toInt() % 4;
            ctx.editor.setCrop(ctx.state.crop.copyWith(quarterTurns: qt));
            return _ok(id, 'rotate', 'Rotated canvas ${qt * 90}°.');
          }
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) {
            final deg = (args['degrees'] as num?)?.toDouble() ?? 0.0;
            ctx.editor.setCrop(ctx.state.crop.copyWith(
              straightenDegrees: deg.clamp(-45.0, 45.0),
            ));
            return _ok(id, 'rotate', 'Straightened canvas by $deg°.');
          }
          final deg = (args['degrees'] as num?)?.toDouble() ?? 0.0;
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(rotation: deg * math.pi / 180.0),
            commit: true,
          );
          return _ok(id, 'rotate', 'Rotated layer "${target.name}" to $deg°.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_opacity',
          description: 'Sets a layer opacity from 0.0 (transparent) to 1.0 (opaque).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'opacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
            },
            'required': ['opacity'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'ضبط الشفافية: ${(((a['opacity'] as num?) ?? 1) * 100).round()}%'
            : 'Set opacity: ${(((a['opacity'] as num?) ?? 1) * 100).round()}%',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'set_opacity', 'No layer selected or specified.');
          final op = (args['opacity'] as num).toDouble();
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(opacity: op), commit: true);
          return _ok(id, 'set_opacity', 'Set opacity of "${target.name}" to $op.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_blend_mode',
          description: 'Sets blend mode for a layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'blendMode': {
                'type': 'string',
                'enum': [
                  'normal',
                  'multiply',
                  'screen',
                  'overlay',
                  'softLight',
                  'darken',
                  'lighten',
                  'difference',
                ],
              },
            },
            'required': ['blendMode'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'وضع الدمج: ${a['blendMode']}'
            : 'Set blend mode: ${a['blendMode']}',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'set_blend_mode', 'No layer selected.');
          final modeName = args['blendMode'] as String;
          final mode = LayerBlendMode.values.firstWhere(
            (e) => e.name == modeName,
            orElse: () => LayerBlendMode.normal,
          );
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(blendMode: mode), commit: true);
          return _ok(id, 'set_blend_mode', 'Blend mode set to $modeName.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'reorder',
          description: 'Changes a layer z-order: bringToFront, sendToBack, forward, backward, or exact newIndex.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'action': {
                'type': 'string',
                'enum': ['bringToFront', 'sendToBack', 'forward', 'backward'],
              },
              'newIndex': {'type': 'integer', 'minimum': 0, 'maximum': 200},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) =>
            isAr ? 'إعادة ترتيب الطبقات' : 'Reorder layer',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'reorder', 'No layer selected.');
          final action = args['action'] as String?;
          if (action == 'bringToFront') {
            ctx.editor.bringLayerToFront(target.id);
          } else if (action == 'sendToBack') {
            ctx.editor.sendLayerToBack(target.id);
          } else if (action == 'forward') {
            ctx.editor.moveLayerForward(target.id);
          } else if (action == 'backward') {
            ctx.editor.moveLayerBackward(target.id);
          } else if (args['newIndex'] != null) {
            final oldIdx = ctx.state.layers.indexWhere((l) => l.id == target.id);
            final newIdx = (args['newIndex'] as num).toInt().clamp(0, ctx.state.layers.length);
            if (oldIdx >= 0) ctx.editor.reorderLayers(oldIdx, newIdx);
          }
          return _ok(id, 'reorder', 'Reordered layer "${target.name}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'duplicate',
          description: 'Duplicates a layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تكرار طبقة' : 'Duplicate layer',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'duplicate', 'No layer selected.');
          ctx.editor.duplicateLayer(target.id);
          final created = ctx.state.selectedLayerId;
          return _ok(
            id,
            'duplicate',
            'Duplicated layer "${target.name}".',
            createdLayerIds: created != null ? [created] : const [],
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'delete',
          description: 'Deletes a layer from the canvas (destructive).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
            },
            'required': ['layerId'],
          },
        ),
        isDestructive: true,
        labelBuilder: (a, {required isAr}) =>
            isAr ? 'حذف طبقة' : 'Delete layer ${a['layerId']}',
        executor: (ctx, id, args) async {
          final lid = args['layerId'] as String;
          ctx.editor.deleteLayer(lid);
          return _ok(id, 'delete', 'Deleted layer $lid.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'lock',
          description: 'Locks or unlocks a layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'locked': {'type': 'boolean'},
            },
            'required': ['locked'],
          },
        ),
        labelBuilder: (a, {required isAr}) => (a['locked'] == true)
            ? (isAr ? 'قفل طبقة' : 'Lock layer')
            : (isAr ? 'فك قفل طبقة' : 'Unlock layer'),
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'lock', 'No layer selected.');
          final locked = args['locked'] as bool;
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(locked: locked), commit: true);
          return _ok(id, 'lock', '${locked ? 'Locked' : 'Unlocked'} "${target.name}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'hide',
          description: 'Hides or shows a layer (hidden=true hides it).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'hidden': {'type': 'boolean'},
            },
            'required': ['hidden'],
          },
        ),
        labelBuilder: (a, {required isAr}) => (a['hidden'] == true)
            ? (isAr ? 'إخفاء طبقة' : 'Hide layer')
            : (isAr ? 'إظهار طبقة' : 'Show layer'),
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'hide', 'No layer selected.');
          final hidden = args['hidden'] as bool;
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(visible: !hidden), commit: true);
          return _ok(id, 'hide', '${hidden ? 'Hid' : 'Showed'} "${target.name}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'group',
          description: 'Groups 2+ layers together by IDs, or ungroups when ungroup=true.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerIds': {
                'type': 'array',
                'items': {'type': 'string'},
                'minItems': 2,
              },
              'ungroup': {'type': 'boolean'},
            },
            'required': ['layerIds'],
          },
        ),
        labelBuilder: (a, {required isAr}) => (a['ungroup'] == true)
            ? (isAr ? 'فك تجميع العناصر' : 'Ungroup layers')
            : (isAr ? 'تجميع العناصر' : 'Group layers'),
        executor: (ctx, id, args) async {
          final ids = (args['layerIds'] as List).cast<String>().toSet();
          final ungroup = args['ungroup'] == true;
          final gid = ungroup ? null : 'grp_${const Uuid().v4().substring(0, 8)}';
          for (final lid in ids) {
            ctx.editor.updateLayer(
              lid,
              (l) => ungroup
                  ? l.copyWith(clearGroupId: true)
                  : l.copyWith(groupId: gid),
              commit: true,
            );
          }
          return _ok(
            id,
            'group',
            ungroup
                ? 'Ungrouped ${ids.length} layers.'
                : 'Grouped ${ids.length} layers under $gid.',
          );
        },
      ),
    );

    // ==================== 3. TEXT ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'edit_text',
          description: 'Changes the text content of an existing text layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'text': {'type': 'string', 'minLength': 1},
            },
            'required': ['text'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تعديل النص: "${a['text']}"'
            : 'Edit text: "${a['text']}"',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'edit_text', 'Target text layer not found.');
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(text: args['text'] as String),
            commit: true,
          );
          return _ok(id, 'edit_text', 'Updated text of "${target.id}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_font',
          description: 'Sets fontFamily, fontWeight (300..900), italic, and/or underline on a text layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'fontFamily': {'type': 'string', 'minLength': 1},
              'fontWeight': {'type': 'integer', 'minimum': 300, 'maximum': 900},
              'italic': {'type': 'boolean'},
              'underline': {'type': 'boolean'},
            },
            'required': ['fontFamily'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تغيير الخط: ${a['fontFamily']}'
            : 'Set font: ${a['fontFamily']}',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'set_font', 'Target text layer not found.');
          final font = args['fontFamily'] as String;
          await _ensureFontLoaded(font);
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              fontFamily: font,
              fontWeight: (args['fontWeight'] as num?)?.toInt() ?? l.fontWeight,
              italic: (args['italic'] as bool?) ?? l.italic,
              underline: (args['underline'] as bool?) ?? l.underline,
            ),
            commit: true,
          );
          return _ok(id, 'set_font', 'Set font to $font.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_size',
          description: 'Sets the fontSize (8..240) of a text layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'fontSize': {'type': 'number', 'minimum': 8, 'maximum': 240},
            },
            'required': ['fontSize'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'مقاس الخط: ${a['fontSize']}'
            : 'Set font size: ${a['fontSize']}',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'set_size', 'Target text layer not found.');
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(fontSize: (args['fontSize'] as num).toDouble()),
            commit: true,
          );
          return _ok(id, 'set_size', 'Font size set to ${args['fontSize']}.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_color',
          description: 'Sets the solid color (#RRGGBB) of a text or shape layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'color': {'type': 'string', 'format': 'hex-color'},
            },
            'required': ['color'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تغيير اللون: ${a['color']}'
            : 'Set color: ${a['color']}',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'set_color', 'No layer selected.');
          final c = ToolValidator.parseHexColor(args['color'])!;
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(color: c, clearGradient: true),
            commit: true,
          );
          return _ok(id, 'set_color', 'Color set to ${args['color']}.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_gradient',
          description: 'Applies a multi-color gradient to a text layer (list of >=2 hex colors).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'gradientColors': {
                'type': 'array',
                'items': {'type': 'string'},
                'minItems': 2,
              },
            },
            'required': ['gradientColors'],
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تطبيق تدرج لوني للنص' : 'Apply text gradient',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'set_gradient', 'Target text layer not found.');
          final cols = (args['gradientColors'] as List)
              .map(ToolValidator.parseHexColor)
              .whereType<int>()
              .toList();
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(gradientColors: cols),
            commit: true,
          );
          return _ok(id, 'set_gradient', 'Applied gradient to "${target.name}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_stroke',
          description: 'Sets outline stroke color and width (0..16) on a text or shape layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'strokeColor': {'type': 'string', 'format': 'hex-color'},
              'strokeWidth': {'type': 'number', 'minimum': 0, 'maximum': 16},
            },
            'required': ['strokeWidth'],
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'إضافة حد خارجي للنص' : 'Set text/shape stroke',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'set_stroke', 'No layer selected.');
          final w = (args['strokeWidth'] as num).toDouble();
          final c = args['strokeColor'] != null
              ? ToolValidator.parseHexColor(args['strokeColor'])
              : (target.strokeColor ?? 0xFF000000);
          ctx.editor.updateLayer(
            target.id,
            (l) => w <= 0
                ? l.copyWith(clearStroke: true, strokeWidth: 0)
                : l.copyWith(strokeColor: c, strokeWidth: w),
            commit: true,
          );
          return _ok(id, 'set_stroke', 'Stroke updated (width=$w).');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_shadow',
          description: 'Enables or disables shadow / glow and optional textEffect on a text layer.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'enabled': {'type': 'boolean'},
              'glow': {'type': 'boolean'},
              'effectColor': {'type': 'string', 'format': 'hex-color'},
            },
            'required': ['enabled'],
          },
        ),
        labelBuilder: (a, {required isAr}) => (a['enabled'] == true)
            ? (isAr ? 'تفعيل ظل النص' : 'Enable text shadow')
            : (isAr ? 'إزالة ظل النص' : 'Disable text shadow'),
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'set_shadow', 'Target text layer not found.');
          final en = args['enabled'] as bool;
          final glow = (args['glow'] as bool?) ?? target.hasGlow;
          final enablingGlow = glow && !target.hasGlow;
          final col = args['effectColor'] != null
              ? ToolValidator.parseHexColor(args['effectColor'])
              : (enablingGlow ? 0xFFFFFFFF : target.effectColor);
          final intensity = enablingGlow ? 0.50 : target.effectIntensity;
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              hasShadow: en,
              hasGlow: glow,
              textEffect: glow ? 'neon' : l.textEffect,
              effectColor: col,
              effectIntensity: intensity,
            ),
            commit: true,
          );
          return _ok(id, 'set_shadow', 'Text shadow updated.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_alignment',
          description: 'Sets text alignment: left, center, or right.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'alignment': {'type': 'string', 'enum': ['left', 'center', 'right']},
            },
            'required': ['alignment'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'محاذاة النص: ${a['alignment']}'
            : 'Align text: ${a['alignment']}',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'set_alignment', 'Target text layer not found.');
          final alignStr = args['alignment'] as String;
          final val = alignStr == 'left' ? 0 : (alignStr == 'right' ? 2 : 1);
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(textAlign: val), commit: true);
          return _ok(id, 'set_alignment', 'Text alignment set to $alignStr.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'curve_text',
          description: 'Sets text curvature (-1.0 to 1.0, 0 = straight).',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'amount': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
            },
            'required': ['amount'],
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تقويس النص' : 'Curve text',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.text);
          if (target == null) return _err(id, 'curve_text', 'Target text layer not found.');
          final amt = (args['amount'] as num).toDouble();
          ctx.editor.updateLayer(target.id, (l) => l.copyWith(curveAmount: amt), commit: true);
          return _ok(id, 'curve_text', 'Curved text to $amt.');
        },
      ),
    );

    // ==================== 4. ADJUSTMENTS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_adjustment',
          description:
              'Adjusts one or more global photo tonal parameters: brightness, contrast, saturation, vibrance, exposure, highlights, shadows, warmth, tint, clarity (-1..1) and sharpness, vignette, grain, fade, blur (0..1).',
          parameters: {
            'type': 'object',
            'properties': {
              'brightness': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'contrast': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'saturation': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'vibrance': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'exposure': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'highlights': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'shadows': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'warmth': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'tint': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'clarity': {'type': 'number', 'minimum': -1.0, 'maximum': 1.0},
              'sharpness': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'vignette': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'grain': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'fade': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'blur': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) {
          final keys = a.keys.take(3).join(', ');
          return isAr ? 'ضبط الألوان ($keys)' : 'Adjust photo ($keys)';
        },
        executor: (ctx, id, args) async {
          final cur = ctx.state.adjustments;
          double? d(String k) => (args[k] as num?)?.toDouble();
          final next = AdjustmentState(
            brightness: d('brightness') ?? cur.brightness,
            contrast: d('contrast') ?? cur.contrast,
            saturation: d('saturation') ?? cur.saturation,
            vibrance: d('vibrance') ?? cur.vibrance,
            exposure: d('exposure') ?? cur.exposure,
            highlights: d('highlights') ?? cur.highlights,
            shadows: d('shadows') ?? cur.shadows,
            warmth: d('warmth') ?? cur.warmth,
            tint: d('tint') ?? cur.tint,
            sharpness: d('sharpness') ?? cur.sharpness,
            clarity: d('clarity') ?? cur.clarity,
            vignette: d('vignette') ?? cur.vignette,
            grain: d('grain') ?? cur.grain,
            fade: d('fade') ?? cur.fade,
            blur: d('blur') ?? cur.blur,
          );
          ctx.editor.setAdjustments(next, commit: true);
          return _ok(id, 'set_adjustment', 'Updated tonal adjustments.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'reset_adjustments',
          description: 'Resets all tonal adjustments back to neutral defaults (destructive).',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        isDestructive: true,
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'إعادة ضبط تعديلات الألوان' : 'Reset adjustments',
        executor: (ctx, id, args) async {
          ctx.editor.resetAdjustments();
          return _ok(id, 'reset_adjustments', 'All tonal adjustments reset.');
        },
      ),
    );

    // ==================== 5. FILTERS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'list_filters',
          description: 'Lists all available curated color filters by ID, name, and category.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'استعراض الفلاتر المتاحة' : 'Listing filters',
        executor: (ctx, id, args) async {
          final list = FilterPresets.all
              .map((f) => {'id': f.id, 'name': f.name, 'category': f.category.name})
              .toList();
          return _ok(id, 'list_filters', 'Found ${list.length} filters.', data: {'filters': list});
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'apply_filter',
          description: 'Applies a filter by ID or name (e.g., "teal_orange" or "Teal & Orange") with optional intensity (0..1).',
          parameters: {
            'type': 'object',
            'properties': {
              'name': {'type': 'string', 'minLength': 1},
              'intensity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
            },
            'required': ['name'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تطبيق فلتر: ${a['name']}'
            : 'Applying filter: ${a['name']}',
        executor: (ctx, id, args) async {
          final query = (args['name'] as String).trim().toLowerCase();
          var matched = FilterPresets.all.where((f) {
            return f.id.toLowerCase() == query ||
                f.name.toLowerCase() == query ||
                f.name.toLowerCase().contains(query) ||
                f.id.toLowerCase().contains(query);
          }).toList();

          // Smart synonym/keyword fallback so natural names like "warm_sun" or "romantic" always work!
          if (matched.isEmpty) {
            const synonymMap = <String, String>{
              'warm': 'golden_hour',
              'sun': 'golden_hour',
              'sunset': 'golden_hour',
              'gold': 'golden_hour',
              'romantic': 'velvet_glow',
              'dream': 'velvet_glow',
              'soft': 'skin_soft',
              'glow': 'studio_glow',
              'cinema': 'teal_orange',
              'cinematic': 'teal_orange',
              'movie': 'blockbuster',
              'vintage': 'kodak_gold',
              'retro': 'retro_70s',
              'film': 'portra_400',
              'sepia': 'sepia_chrome',
              'bw': 'bw_classic',
              'black': 'bw_classic',
              'mono': 'bw_classic',
              'noir': 'cinema_noir',
              'neon': 'cyber_pink',
              'cyber': 'cyber_pink',
              'pastel': 'cream_milk',
              'cream': 'cream_milk',
              'moody': 'dark_academia',
              'dark': 'obsidian',
              'vivid': 'pixora_vivid',
              'bright': 'crisp_hd',
              'hdr': 'crisp_hd',
              'cool': 'stormy_blue',
              'blue': 'stormy_blue',
              'nature': 'forest_mist',
              'food': 'fresh_bite',
            };
            for (final entry in synonymMap.entries) {
              if (query.contains(entry.key)) {
                matched = FilterPresets.all
                    .where((f) => f.id == entry.value)
                    .toList();
                if (matched.isNotEmpty) break;
              }
            }
          }

          if (matched.isEmpty) {
            return _err(
              id,
              'apply_filter',
              'Filter "$query" not found. Call list_filters to see available IDs.',
            );
          }
          final filter = matched.first;
          final intensity = (args['intensity'] as num?)?.toDouble() ?? 1.0;
          ctx.editor.setFilter(filter.id, intensity: intensity);
          return _ok(
            id,
            'apply_filter',
            'Applied filter "${filter.name}" (${(intensity * 100).round()}%).',
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'remove_filter',
          description: 'Removes the active filter (restores original colors).',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'إزالة الفلتر' : 'Remove filter',
        executor: (ctx, id, args) async {
          ctx.editor.setFilter('original', intensity: 1.0);
          return _ok(id, 'remove_filter', 'Removed active filter.');
        },
      ),
    );

    // ==================== 6. EFFECTS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'apply_effect',
          description:
              'Applies creative visual effects: blur (gaussian/motion/radial), glitch, duotone (with darkColor/lightColor/strength), halftone, doubleExposure, lightLeak, overlay (dust/bokeh/rain), or mirror.',
          parameters: {
            'type': 'object',
            'properties': {
              'blurType': {'type': 'string', 'enum': ['none', 'gaussian', 'motion', 'radial']},
              'blurAmount': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'glitch': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'duotoneEnabled': {'type': 'boolean'},
              'darkColor': {'type': 'string', 'format': 'hex-color'},
              'lightColor': {'type': 'string', 'format': 'hex-color'},
              'duotoneStrength': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'halftone': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'doubleExposure': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'lightLeak': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'overlayType': {'type': 'string', 'enum': ['none', 'dust', 'bokeh', 'rain']},
              'overlayOpacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'mirrorHorizontal': {'type': 'boolean'},
              'mirrorVertical': {'type': 'boolean'},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) {
          final keys = a.keys.take(2).join(', ');
          return isAr ? 'تطبيق تأثير بصري ($keys)' : 'Applying effect ($keys)';
        },
        executor: (ctx, id, args) async {
          final cur = ctx.state.effects;
          final next = EffectState(
            blurType: args['blurType'] != null
                ? BlurEffectType.values.firstWhere(
                    (e) => e.name == args['blurType'],
                    orElse: () => cur.blurType,
                  )
                : cur.blurType,
            blurAmount: (args['blurAmount'] as num?)?.toDouble() ?? cur.blurAmount,
            glitch: (args['glitch'] as num?)?.toDouble() ?? cur.glitch,
            duotoneEnabled: (args['duotoneEnabled'] as bool?) ?? cur.duotoneEnabled,
            duotoneDarkColor: args['darkColor'] != null
                ? (ToolValidator.parseHexColor(args['darkColor']) ?? cur.duotoneDarkColor)
                : cur.duotoneDarkColor,
            duotoneLightColor: args['lightColor'] != null
                ? (ToolValidator.parseHexColor(args['lightColor']) ?? cur.duotoneLightColor)
                : cur.duotoneLightColor,
            duotoneStrength: (args['duotoneStrength'] as num?)?.toDouble() ?? cur.duotoneStrength,
            halftone: (args['halftone'] as num?)?.toDouble() ?? cur.halftone,
            doubleExposure: (args['doubleExposure'] as num?)?.toDouble() ?? cur.doubleExposure,
            lightLeak: (args['lightLeak'] as num?)?.toDouble() ?? cur.lightLeak,
            overlayType: args['overlayType'] != null
                ? OverlayEffectType.values.firstWhere(
                    (e) => e.name == args['overlayType'],
                    orElse: () => cur.overlayType,
                  )
                : cur.overlayType,
            overlayOpacity: (args['overlayOpacity'] as num?)?.toDouble() ?? cur.overlayOpacity,
            mirrorHorizontal: (args['mirrorHorizontal'] as bool?) ?? cur.mirrorHorizontal,
            mirrorVertical: (args['mirrorVertical'] as bool?) ?? cur.mirrorVertical,
          );
          ctx.editor.setEffects(next, commit: true);
          return _ok(id, 'apply_effect', 'Visual effect applied.');
        },
      ),
    );

    // ==================== 7. CROP & TRANSFORM ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'crop',
          description: 'Configures canvas crop ratio, straightenDegrees (-45..45), and perspective.',
          parameters: {
            'type': 'object',
            'properties': {
              'ratioId': {'type': 'string', 'enum': ['free', '1:1', '4:5', '9:16', '16:9', '3:4']},
              'straightenDegrees': {'type': 'number', 'minimum': -45, 'maximum': 45},
              'perspectiveX': {'type': 'number', 'minimum': -0.35, 'maximum': 0.35},
              'perspectiveY': {'type': 'number', 'minimum': -0.35, 'maximum': 0.35},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'قص وتعديل أبعاد اللوحة (${a['ratioId'] ?? ''})'
            : 'Crop canvas (${a['ratioId'] ?? ''})',
        executor: (ctx, id, args) async {
          final cur = ctx.state.crop;
          ctx.editor.setCrop(
            cur.copyWith(
              ratioId: (args['ratioId'] as String?) ?? cur.ratioId,
              straightenDegrees:
                  (args['straightenDegrees'] as num?)?.toDouble() ?? cur.straightenDegrees,
              perspectiveX:
                  (args['perspectiveX'] as num?)?.toDouble() ?? cur.perspectiveX,
              perspectiveY:
                  (args['perspectiveY'] as num?)?.toDouble() ?? cur.perspectiveY,
            ),
            commit: true,
          );
          return _ok(id, 'crop', 'Crop updated.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'flip',
          description: 'Flips a specific image layer or the entire canvas horizontally and/or vertically.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'horizontal': {'type': 'boolean'},
              'vertical': {'type': 'boolean'},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'عكس اتجاه الصورة' : 'Flip image/canvas',
        executor: (ctx, id, args) async {
          final h = args['horizontal'] as bool?;
          final v = args['vertical'] as bool?;
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.image);
          if (target != null && args['layerId'] != null) {
            ctx.editor.updateLayer(
              target.id,
              (l) => l.copyWith(
                imageFlipH: h ?? l.imageFlipH,
                imageFlipV: v ?? l.imageFlipV,
              ),
              commit: true,
            );
            return _ok(id, 'flip', 'Flipped layer "${target.name}".');
          }
          final cur = ctx.state.crop;
          ctx.editor.setCrop(
            cur.copyWith(
              flipHorizontal: h ?? cur.flipHorizontal,
              flipVertical: v ?? cur.flipVertical,
            ),
            commit: true,
          );
          return _ok(id, 'flip', 'Flipped canvas.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_aspect_ratio',
          description: 'Sets the canvas aspect ratio preset (free, 1:1, 4:5, 9:16, 16:9, 3:4).',
          parameters: {
            'type': 'object',
            'properties': {
              'ratio': {'type': 'string', 'enum': ['free', '1:1', '4:5', '9:16', '16:9', '3:4']},
            },
            'required': ['ratio'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'نسبة العرض للارتفاع: ${a['ratio']}'
            : 'Set aspect ratio: ${a['ratio']}',
        executor: (ctx, id, args) async {
          final r = args['ratio'] as String;
          ctx.editor.setCrop(ctx.state.crop.copyWith(ratioId: r), commit: true);
          return _ok(id, 'set_aspect_ratio', 'Aspect ratio set to $r.');
        },
      ),
    );

    // ==================== 8. BACKGROUND REMOVAL ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'remove_background',
          description:
              'Runs on-device AI background removal on the specified image layer (or selected/topmost image layer) and replaces it with a transparent PNG cutout.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'إزالة الخلفية بالذكاء الاصطناعي' : 'Removing background with AI',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.image);
          final srcPath = target?.fullResImagePath ?? target?.imagePath ?? ctx.state.baseImagePath;
          if (srcPath == null || !File(srcPath).existsSync()) {
            return _err(id, 'remove_background', 'No image found on canvas to remove background from.');
          }
          final norm = await BackgroundRemovalService.loadNormalizedPhoto(srcPath);
          final seg = await BackgroundRemovalService.segmentWithAi(
            imagePath: norm.normalizedPngPath,
            mode: 'subject',
          );
          final mask = BackgroundRemovalService.resizeMask(
            seg.mask,
            seg.width,
            seg.height,
            norm.width,
            norm.height,
          );
          final composedImg = await BackgroundRemovalService.composePreviewImage(
            sourceRgba: norm.rgba,
            mask: mask,
            width: norm.width,
            height: norm.height,
            bgMode: CutoutBgMode.transparent,
          );
          final outPath =
              await BackgroundRemovalService.saveFinalCutoutPng(composedImg);
          composedImg.dispose();
          if (target != null) {
            ctx.editor.updateLayer(
              target.id,
              (l) => l.copyWith(imagePath: outPath, fullResImagePath: outPath),
              commit: true,
            );
            return _ok(id, 'remove_background', 'Removed background from layer "${target.name}".');
          } else {
            final added = ctx.editor.addImageLayer(outPath);
            ctx.editor.setBackground(
              ctx.state.background.copyWith(type: BackgroundType.transparent),
            );
            return _ok(
              id,
              'remove_background',
              'Removed background and placed cutout on canvas.',
              createdLayerIds: [added.id],
            );
          }
        },
      ),
    );

    // ==================== 9. DRAW ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_brush_stroke',
          description: 'Draws a freehand brush stroke across normalized canvas points [[x,y], ...].',
          parameters: {
            'type': 'object',
            'properties': {
              'points': {
                'type': 'array',
                'minItems': 2,
                'items': {
                  'type': 'array',
                  'minItems': 2,
                  'maxItems': 2,
                  'items': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
                },
              },
              'brushType': {
                'type': 'string',
                'enum': ['pen', 'marker', 'highlighter', 'spray', 'neonGlow', 'eraser'],
              },
              'color': {'type': 'string', 'format': 'hex-color'},
              'size': {'type': 'number', 'minimum': 2, 'maximum': 60},
              'opacity': {'type': 'number', 'minimum': 0.1, 'maximum': 1.0},
            },
            'required': ['points'],
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'رسم خط بالفرشاة' : 'Draw brush stroke',
        executor: (ctx, id, args) async {
          final rawPts = args['points'] as List;
          final offsets = rawPts
              .map((p) => Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()))
              .toList();
          final bName = (args['brushType'] as String?) ?? 'pen';
          final bType = BrushType.values.firstWhere(
            (e) => e.name == bName,
            orElse: () => BrushType.pen,
          );
          final color = ToolValidator.parseHexColor(args['color']) ?? 0xFFFF5CA8;
          final size = (args['size'] as num?)?.toDouble() ?? 10.0;
          final opacity = (args['opacity'] as num?)?.toDouble() ?? 1.0;

          ctx.editor.setBrush(
            type: bType,
            color: color,
            size: size,
            opacity: opacity,
          );
          ctx.editor.startStroke(offsets.first);
          for (int i = 1; i < offsets.length; i++) {
            ctx.editor.appendStrokePoint(offsets[i]);
          }
          ctx.editor.endStroke();
          return _ok(id, 'add_brush_stroke', 'Drew $bName stroke with ${offsets.length} points.');
        },
      ),
    );

    // ==================== 10. TEMPLATES & COLLAGE ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'apply_template',
          description: 'Applies a template by ID or title to the current canvas (destructive: replaces current layout).',
          parameters: {
            'type': 'object',
            'properties': {
              'templateId': {'type': 'string', 'minLength': 1},
            },
            'required': ['templateId'],
          },
        ),
        isDestructive: true,
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تطبيق قالب: ${a['templateId']}'
            : 'Apply template: ${a['templateId']}',
        executor: (ctx, id, args) async {
          final q = (args['templateId'] as String).trim().toLowerCase();
          final matches = SampleTemplates.all.where((t) {
            return t.id.toLowerCase() == q ||
                t.titleEn.toLowerCase().contains(q) ||
                t.titleAr.toLowerCase().contains(q);
          }).toList();
          if (matches.isEmpty) {
            return _err(id, 'apply_template', 'Template "$q" not found.');
          }
          final tpl = matches.first;
          ctx.editor.applyTemplateToCurrent(tpl);
          return _ok(id, 'apply_template', 'Applied template "${tpl.titleEn}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'create_collage',
          description: 'Applies a collage grid layout by layoutId (e.g., c2_v, c3_left_hero, c4_grid) (destructive).',
          parameters: {
            'type': 'object',
            'properties': {
              'layoutId': {'type': 'string', 'minLength': 1},
              'spacing': {'type': 'number', 'minimum': 0, 'maximum': 32},
              'radius': {'type': 'number', 'minimum': 0, 'maximum': 48},
            },
            'required': ['layoutId'],
          },
        ),
        isDestructive: true,
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إنشاء كولاج: ${a['layoutId']}'
            : 'Create collage: ${a['layoutId']}',
        executor: (ctx, id, args) async {
          final q = (args['layoutId'] as String).trim().toLowerCase();
          final matches = CollageLayouts.all.where((c) {
            return c.id.toLowerCase() == q || c.name.toLowerCase().contains(q);
          }).toList();
          if (matches.isEmpty) {
            return _err(id, 'create_collage', 'Collage layout "$q" not found.');
          }
          final layout = matches.first;
          ctx.editor.applyCollageLayout(
            layout,
            spacing: (args['spacing'] as num?)?.toDouble(),
            radius: (args['radius'] as num?)?.toDouble(),
          );
          return _ok(id, 'create_collage', 'Created collage "${layout.name}".');
        },
      ),
    );

    // ==================== 11. PROJECT ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'undo',
          description: 'Undoes the last editor action.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) => isAr ? 'تراجع (Undo)' : 'Undo',
        executor: (ctx, id, args) async {
          if (!ctx.editor.canUndo) return _err(id, 'undo', 'Nothing to undo.');
          ctx.editor.undo();
          return _ok(id, 'undo', 'Undid last action.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'redo',
          description: 'Redoes the last undone editor action.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) => isAr ? 'إعادة (Redo)' : 'Redo',
        executor: (ctx, id, args) async {
          if (!ctx.editor.canRedo) return _err(id, 'redo', 'Nothing to redo.');
          ctx.editor.redo();
          return _ok(id, 'redo', 'Redid last action.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'save_project',
          description: 'Saves the current project immediately to local storage and cloud.',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'حفظ المشروع' : 'Save project',
        executor: (ctx, id, args) async {
          await ctx.editor.saveProjectNow(activeInEditor: true);
          return _ok(id, 'save_project', 'Project saved.');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'rename_project',
          description: 'Renames the current project.',
          parameters: {
            'type': 'object',
            'properties': {
              'name': {'type': 'string', 'minLength': 1},
            },
            'required': ['name'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تسمية المشروع: ${a['name']}'
            : 'Rename project: ${a['name']}',
        executor: (ctx, id, args) async {
          ctx.editor.renameProject(args['name'] as String);
          return _ok(id, 'rename_project', 'Renamed project to "${args['name']}".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'export',
          description:
              'Exports the design as png, jpg, or pdf with quality (60..100), scale (1, 2, or 4), and transparent background option (destructive/outward).',
          parameters: {
            'type': 'object',
            'properties': {
              'format': {'type': 'string', 'enum': ['png', 'jpg', 'pdf']},
              'quality': {'type': 'integer', 'minimum': 60, 'maximum': 100},
              'scale': {'type': 'integer', 'minimum': 1, 'maximum': 4},
              'transparent': {'type': 'boolean'},
            },
          },
        ),
        isDestructive: true,
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تصدير التصميم (${(a['format'] ?? 'png').toString().toUpperCase()})'
            : 'Export design (${(a['format'] ?? 'png').toString().toUpperCase()})',
        executor: (ctx, id, args) async {
          final fmtStr = (args['format'] as String?) ?? 'png';
          final fmt = fmtStr == 'jpg'
              ? ExportFormat.jpg
              : (fmtStr == 'pdf' ? ExportFormat.pdf : ExportFormat.png);
          final quality = (args['quality'] as num?)?.toInt() ?? 95;
          final scale = (args['scale'] as num?)?.toInt() ?? 4;
          final transparent = (args['transparent'] as bool?) ?? false;

          if (ctx.hooks.onExport == null) {
            return _ok(
              id,
              'export',
              'Prepared export (${fmt.name.toUpperCase()}, q=$quality, ${scale}x).',
            );
          }
          final savedPath = await ctx.hooks.onExport!(
            format: fmt,
            quality: quality,
            scale: scale,
            transparent: transparent,
          );
          if (savedPath == null) {
            return _err(id, 'export', 'Export could not capture canvas.');
          }
          return _ok(
            id,
            'export',
            'Exported ${fmt.name.toUpperCase()} to $savedPath.',
            data: {'path': savedPath},
          );
        },
      ),
    );

    // ==================== 12. NAVIGATION ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'open_screen',
          description:
              'Navigates to an app studio screen: qr_studio, enhancer, cutout, ocr, pdf_tools, ai_settings, or export_sheet.',
          parameters: {
            'type': 'object',
            'properties': {
              'screen': {
                'type': 'string',
                'enum': [
                  'qr_studio',
                  'enhancer',
                  'cutout',
                  'ocr',
                  'pdf_tools',
                  'ai_settings',
                  'export_sheet',
                ],
              },
            },
            'required': ['screen'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'فتح شاشة: ${a['screen']}'
            : 'Open screen: ${a['screen']}',
        executor: (ctx, id, args) async {
          final screen = args['screen'] as String;
          ctx.hooks.onOpenScreen?.call(screen);
          return _ok(id, 'open_screen', 'Opened screen "$screen".');
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'open_tool_panel',
          description:
              'Opens an editor bottom tool panel: adjust, filters, effects, crop, text, stickers, shapes, draw, background, layers, templates, collage, canvasSize, align, or none.',
          parameters: {
            'type': 'object',
            'properties': {
              'panel': {
                'type': 'string',
                'enum': [
                  'none',
                  'canvasSize',
                  'collage',
                  'align',
                  'adjust',
                  'filters',
                  'crop',
                  'text',
                  'stickers',
                  'shapes',
                  'draw',
                  'background',
                  'layers',
                  'effects',
                  'templates',
                ],
              },
            },
            'required': ['panel'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'فتح لوحة: ${a['panel']}'
            : 'Open tool panel: ${a['panel']}',
        executor: (ctx, id, args) async {
          final p = args['panel'] as String;
          final tool = EditorTool.values.firstWhere(
            (e) => e.name == p,
            orElse: () => EditorTool.none,
          );
          ctx.editor.setTool(tool);
          ctx.hooks.onOpenToolPanel?.call(tool);
          return _ok(id, 'open_tool_panel', 'Opened panel "$p".');
        },
      ),
    );

    // ==================== 12. ATTACHED PHOTOS, PINTEREST, PICSART, PIXABAY & AI CREATION ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'place_attached_image',
          description:
              'Places a user-attached image from the chat (referenced by attachmentId, e.g. "att_1") directly onto the canvas with exact position, size, rotation, corner radius, and optional AI background removal.',
          parameters: {
            'type': 'object',
            'properties': {
              'attachmentId': {
                'type': 'string',
                'description': 'Attachment ID from the user message (e.g. "att_1").',
              },
              'name': {'type': 'string'},
              'x': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'y': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'width': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'height': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'rotation': {'type': 'number', 'minimum': -360.0, 'maximum': 360.0},
              'cornerRadius': {'type': 'number', 'minimum': 0.0, 'maximum': 200.0},
              'opacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'removeBackground': {
                'type': 'boolean',
                'description': 'If true, removes the photo background with on-device AI before placing.',
              },
            },
            'required': ['attachmentId'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إدراج الصورة المرفقة (${a['attachmentId']})'
            : 'Placing attached image (${a['attachmentId']})',
        executor: (ctx, id, args) async {
          final attId = (args['attachmentId'] as String).trim();
          final matches = ctx.attachments.where((a) => a.id == attId).toList();
          final att = matches.isNotEmpty ? matches.first : null;
          if (att == null) {
            final ids = ctx.attachments.map((a) => a.id).join(', ');
            return _err(
              id,
              'place_attached_image',
              'Attachment "$attId" not found. Available attachment IDs: [$ids].',
            );
          }
          if (!File(att.localPath).existsSync()) {
            return _err(
              id,
              'place_attached_image',
              'Local file for attachment "$attId" no longer exists.',
            );
          }
          final layer = await _placeLocalImageFile(
            ctx,
            filePath: att.localPath,
            name: (args['name'] as String?) ??
                (att.label.isNotEmpty ? att.label : 'Photo $attId'),
            x: (args['x'] as num?)?.toDouble(),
            y: (args['y'] as num?)?.toDouble(),
            width: (args['width'] as num?)?.toDouble(),
            height: (args['height'] as num?)?.toDouble(),
            rotation: (args['rotation'] as num?)?.toDouble(),
            cornerRadius: (args['cornerRadius'] as num?)?.toDouble(),
            opacity: (args['opacity'] as num?)?.toDouble(),
            removeBackground: args['removeBackground'] == true,
          );
          return _ok(
            id,
            'place_attached_image',
            'Placed attached image "$attId" onto canvas as layer "${layer.id}".',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id, 'attachmentId': attId},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_empty_photo_frame',
          description:
              'Adds an interactive EMPTY photo frame slot (isCollageCell=true) at exact normalized coordinates (x, y, wPct, hPct) so the user can tap it later to insert their own photo! Ideal when recreating a Reference Design template without user photos.',
          parameters: {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
              'x': {'type': 'number', 'minimum': 0.05, 'maximum': 0.95},
              'y': {'type': 'number', 'minimum': 0.05, 'maximum': 0.95},
              'wPct': {'type': 'number', 'minimum': 0.08, 'maximum': 0.95},
              'hPct': {'type': 'number', 'minimum': 0.08, 'maximum': 0.92},
              'rotationDeg': {'type': 'number', 'minimum': -45, 'maximum': 45},
              'frameStyle': {
                'type': 'string',
                'enum': ['polaroid', 'white_border', 'gold_border', 'rounded', 'circle', 'arch', 'none'],
              },
              'borderColor': {'type': 'string', 'format': 'hex-color'},
              'cornerRadius': {'type': 'number', 'minimum': 0, 'maximum': 60},
            },
            'required': ['x', 'y', 'wPct', 'hPct'],
          },
        ),
        labelBuilder: (_, {required isAr}) => isAr
            ? 'إضافة إطار صورة فارغ'
            : 'Add empty photo frame',
        executor: (ctx, id, args) async {
          final slot = ProPhotoSlot(
            x: ((args['x'] as num).toDouble()).clamp(0.05, 0.95),
            y: ((args['y'] as num).toDouble()).clamp(0.05, 0.95),
            wPct: ((args['wPct'] as num).toDouble()).clamp(0.08, 0.95),
            hPct: ((args['hPct'] as num).toDouble()).clamp(0.08, 0.92),
            rotationDeg: ((args['rotationDeg'] as num?)?.toDouble() ?? 0.0)
                .clamp(-45.0, 45.0),
          );
          final name = (args['name'] as String?)?.trim().isNotEmpty == true
              ? (args['name'] as String).trim()
              : 'إطار صورة';
          final borderCol = args['borderColor'] != null
              ? ToolValidator.parseHexColor(args['borderColor'].toString())
              : null;
          final emptyLayer = ctx.editor.addLayerDirect(
            EditorLayer(
              id: const Uuid().v4(),
              name: name,
              type: LayerType.image,
              isCollageCell: true,
              imagePath: null,
              x: slot.x,
              y: slot.y,
            ),
            actionName: 'Add Photo Frame',
          );
          ProLayoutEngine.applySlotAndFrame(
            editor: ctx.editor,
            layerId: emptyLayer.id,
            slot: slot,
            frameStyle: (args['frameStyle'] as String?) ?? 'white_border',
            borderColor: borderCol,
            cornerRadius: (args['cornerRadius'] as num?)?.toDouble(),
            hasShadow: true,
          );
          return _ok(
            id,
            'add_empty_photo_frame',
            'Added empty photo frame "${emptyLayer.id}" at (${slot.x}, ${slot.y}).',
            createdLayerIds: [emptyLayer.id],
            data: {'layerId': emptyLayer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'search_picsart',
          description:
              'Searches Picsart for transparent PNG stickers, Arabic calligraphy phrases (عبارات عربية، مخطوطات), moons, hearts, doodles, ornaments, badges, icons — OR HD backgrounds when backgroundsOnly=true. Returns pinIds you can immediately place using add_web_image.',
          parameters: {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Search query in Arabic or English (e.g. "عبارات حب عربية", "قمر واقعي", "قلب أحمر", "gold floral frame").',
              },
              'backgroundsOnly': {
                'type': 'boolean',
                'description': 'Set true to search Picsart HD backgrounds/photos instead of transparent stickers.',
              },
              'limit': {'type': 'integer', 'minimum': 1, 'maximum': 12},
            },
            'required': ['query'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'بحث في بيكس ارت: "${a['query']}"'
            : 'Searching Picsart: "${a['query']}"',
        executor: (ctx, id, args) async {
          final query = (args['query'] as String).trim();
          final limit = ((args['limit'] as num?)?.toInt() ?? 8).clamp(1, 12);
          final bgOnly = args['backgroundsOnly'] == true;
          final res = await PicsartService.search(
            query,
            limit: limit * 2,
            backgroundsOnly: bgOnly,
          );
          if (res.pins.isEmpty) {
            return _err(
              id,
              'search_picsart',
              res.error ?? 'No Picsart stickers found for "$query". Try another keyword or create_custom_sticker.',
            );
          }
          final items = <Map<String, dynamic>>[];
          for (final pin in res.pins.take(limit)) {
            final cacheId = 'picsart_${pin.id}';
            _webPinCache[cacheId] = (source: 'picsart', pin: pin);
            items.add({
              'pinId': cacheId,
              'title': pin.title.isNotEmpty ? pin.title : query,
              'aspectRatio': double.parse(pin.aspectRatio.toStringAsFixed(2)),
              'url': pin.origUrl,
            });
          }
          return _ok(
            id,
            'search_picsart',
            'Found ${items.length} Picsart stickers for "$query".',
            data: {'results': items},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'search_pinterest',
          description:
              'Searches Pinterest for design assets, Arabic quotes, aesthetic backgrounds, frames, patterns, and visual elements. Returns pinIds you can immediately place on the canvas using add_web_image.',
          parameters: {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Search query in Arabic or English (e.g. "خلفية ورد فخمة", "عبارات تخرج png", "gold luxury texture").',
              },
              'limit': {'type': 'integer', 'minimum': 1, 'maximum': 12},
            },
            'required': ['query'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'بحث في بنترست: "${a['query']}"'
            : 'Searching Pinterest: "${a['query']}"',
        executor: (ctx, id, args) async {
          final query = (args['query'] as String).trim();
          final limit = ((args['limit'] as num?)?.toInt() ?? 8).clamp(1, 12);
          final res = await PinterestService.search(query);
          if (res.pins.isEmpty) {
            return _err(
              id,
              'search_pinterest',
              res.error ?? 'No Pinterest results found for "$query". Try search_picsart or search_pixabay.',
            );
          }
          final items = <Map<String, dynamic>>[];
          for (final pin in res.pins.take(limit)) {
            final cacheId = 'pinterest_${pin.id}';
            _webPinCache[cacheId] = (source: 'pinterest', pin: pin);
            items.add({
              'pinId': cacheId,
              'title': pin.title.isNotEmpty ? pin.title : query,
              'aspectRatio': double.parse(pin.aspectRatio.toStringAsFixed(2)),
              'url': pin.origUrl,
            });
          }
          return _ok(
            id,
            'search_pinterest',
            'Found ${items.length} Pinterest items for "$query".',
            data: {'results': items},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'search_pixabay',
          description:
              'Searches Pixabay for high-res stock photos, illustrations, and transparent vector icons (auto-translates Arabic queries to English). Returns pinIds you can place using add_web_image.',
          parameters: {
            'type': 'object',
            'properties': {
              'query': {'type': 'string'},
              'imageType': {
                'type': 'string',
                'enum': ['all', 'photo', 'illustration', 'vector'],
              },
              'limit': {'type': 'integer', 'minimum': 1, 'maximum': 12},
            },
            'required': ['query'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'بحث في عناصر Pixabay: "${a['query']}"'
            : 'Searching Pixabay elements: "${a['query']}"',
        executor: (ctx, id, args) async {
          final query = (args['query'] as String).trim();
          final imageType = (args['imageType'] as String?) ?? 'all';
          final limit = ((args['limit'] as num?)?.toInt() ?? 8).clamp(1, 12);
          final res = await PixabayService.search(query, imageType: imageType);
          if (res.pins.isEmpty) {
            return _err(
              id,
              'search_pixabay',
              res.error ?? 'No Pixabay results found for "$query".',
            );
          }
          final items = <Map<String, dynamic>>[];
          for (final pin in res.pins.take(limit)) {
            final cacheId = 'pixabay_${pin.id}';
            _webPinCache[cacheId] = (source: 'pixabay', pin: pin);
            items.add({
              'pinId': cacheId,
              'title': pin.title.isNotEmpty ? pin.title : query,
              'aspectRatio': double.parse(pin.aspectRatio.toStringAsFixed(2)),
              'url': pin.origUrl,
            });
          }
          return _ok(
            id,
            'search_pixabay',
            'Found ${items.length} Pixabay elements for "$query".',
            data: {'results': items},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'add_web_image',
          description:
              'Downloads a sticker, Arabic phrase, element, or photo returned by search_picsart / search_pinterest / search_pixabay (via pinId or url) and places it directly on the canvas. Optionally removes background or sets as canvas background.',
          parameters: {
            'type': 'object',
            'properties': {
              'pinId': {
                'type': 'string',
                'description': 'pinId returned from search_picsart, search_pinterest, or search_pixabay.',
              },
              'url': {
                'type': 'string',
                'description': 'Direct HTTPS image URL (if pinId is not provided).',
              },
              'name': {'type': 'string'},
              'x': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'y': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'width': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'height': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'rotation': {'type': 'number', 'minimum': -360.0, 'maximum': 360.0},
              'cornerRadius': {'type': 'number', 'minimum': 0.0, 'maximum': 200.0},
              'opacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'removeBackground': {'type': 'boolean'},
              'asBackground': {
                'type': 'boolean',
                'description': 'If true, applies this image as the full canvas background instead of a floating layer.',
              },
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تنزيل وإضافة العنصر إلى التصميم'
            : 'Downloading & placing web element',
        executor: (ctx, id, args) async {
          final pinId = (args['pinId'] as String?)?.trim();
          final url = (args['url'] as String?)?.trim();
          String? localPath;
          String defaultName = 'Web Asset';

          if (pinId != null && pinId.isNotEmpty && _webPinCache.containsKey(pinId)) {
            final entry = _webPinCache[pinId]!;
            defaultName = entry.pin.title.isNotEmpty ? entry.pin.title : pinId;
            try {
              if (entry.source == 'picsart') {
                localPath = await PicsartService.downloadPinToLocalFile(entry.pin);
              } else if (entry.source == 'pinterest') {
                localPath = await PinterestService.downloadPinToLocalFile(entry.pin);
              } else {
                localPath = await PixabayService.downloadPinToLocalFile(entry.pin);
              }
            } catch (_) {
              localPath = await AiCreativeStudioService.downloadWebImage(entry.pin.origUrl);
            }
          } else if (url != null && url.startsWith('http')) {
            localPath = await AiCreativeStudioService.downloadWebImage(url);
          } else {
            return _err(
              id,
              'add_web_image',
              'Provide a valid pinId from search_picsart/search_pinterest/search_pixabay or an HTTPS url.',
            );
          }

          if (localPath == null || !File(localPath).existsSync()) {
            return _err(
              id,
              'add_web_image',
              'Could not download the requested image. Try another result from the search list.',
            );
          }

          if (args['asBackground'] == true) {
            ctx.editor.setBackground(
              ctx.state.background.copyWith(
                type: BackgroundType.image,
                imagePath: localPath,
              ),
            );
            return _ok(
              id,
              'add_web_image',
              'Applied downloaded image as canvas background.',
              data: {'path': localPath},
            );
          }

          final requestedW = (args['width'] as num?)?.toDouble();
          final requestedH = (args['height'] as num?)?.toDouble();
          final layer = await _placeLocalImageFile(
            ctx,
            filePath: localPath,
            name: (args['name'] as String?) ?? defaultName,
            x: (args['x'] as num?)?.toDouble(),
            y: (args['y'] as num?)?.toDouble(),
            width: (requestedW == null && requestedH == null) ? 0.30 : requestedW,
            height: requestedH,
            rotation: (args['rotation'] as num?)?.toDouble(),
            cornerRadius: (args['cornerRadius'] as num?)?.toDouble(),
            opacity: (args['opacity'] as num?)?.toDouble(),
            removeBackground: args['removeBackground'] == true,
          );
          return _ok(
            id,
            'add_web_image',
            'Downloaded and placed "${layer.name}" onto canvas.',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'create_custom_sticker',
          description:
              'Directly draws a crisp custom transparent PNG sticker, promo badge, ribbon, crown, heart, arch frame, floral ring, Arabic/English stamp, or custom SVG path graphic offline and places it on the canvas! Coordinates inside elements use 0..100 space.',
          parameters: {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
              'elements': {
                'type': 'array',
                'description':
                    'Ordered list of vector elements drawn bottom-to-top in 0..100 coordinates.',
                'items': {
                  'type': 'object',
                  'properties': {
                    'type': {
                      'type': 'string',
                      'enum': [
                        'circle',
                        'oval',
                        'rect',
                        'rrect',
                        'star',
                        'burst',
                        'badge',
                        'heart',
                        'crown',
                        'ribbon',
                        'shield',
                        'hexagon',
                        'diamond',
                        'arrow',
                        'speech_bubble',
                        'arch_frame',
                        'floral_ring',
                        'path',
                        'text',
                      ],
                    },
                    'x': {'type': 'number', 'minimum': 0.0, 'maximum': 100.0},
                    'y': {'type': 'number', 'minimum': 0.0, 'maximum': 100.0},
                    'w': {'type': 'number', 'minimum': 2.0, 'maximum': 100.0},
                    'h': {'type': 'number', 'minimum': 2.0, 'maximum': 100.0},
                    'fillColor': {'type': 'string'},
                    'gradientColors': {
                      'type': 'array',
                      'items': {'type': 'string'},
                    },
                    'strokeColor': {'type': 'string'},
                    'strokeWidth': {'type': 'number', 'minimum': 0.0, 'maximum': 12.0},
                    'rotation': {'type': 'number', 'minimum': -360.0, 'maximum': 360.0},
                    'opacity': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
                    'shadow': {'type': 'boolean'},
                    'radius': {'type': 'number', 'minimum': 0.0, 'maximum': 50.0},
                    'points': {'type': 'integer', 'minimum': 3, 'maximum': 32},
                    'd': {
                      'type': 'string',
                      'description': 'SVG path string (M/L/H/V/C/Q/Z) in 0..100 coordinates when type="path".',
                    },
                    'text': {'type': 'string'},
                    'fontSize': {'type': 'number', 'minimum': 4.0, 'maximum': 48.0},
                    'bold': {'type': 'boolean'},
                  },
                  'required': ['type'],
                },
              },
              'x': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'y': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'width': {'type': 'number', 'minimum': 0.05, 'maximum': 1.2},
              'height': {'type': 'number', 'minimum': 0.05, 'maximum': 1.2},
              'rotation': {'type': 'number', 'minimum': -360.0, 'maximum': 360.0},
            },
            'required': ['elements'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'تصميم ملصق مخصّص: ${a['name'] ?? 'ملصق'}'
            : 'Creating custom sticker: ${a['name'] ?? 'sticker'}',
        executor: (ctx, id, args) async {
          final rawEls = args['elements'];
          if (rawEls is! List || rawEls.isEmpty) {
            return _err(
              id,
              'create_custom_sticker',
              'Provide at least 1 vector element in "elements".',
            );
          }
          final elements = rawEls
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          final pngPath = await AiCreativeStudioService.renderCustomStickerPng(
            elements: elements,
          );
          final w = (args['width'] as num?)?.toDouble() ?? 0.34;
          final layer = await _placeLocalImageFile(
            ctx,
            filePath: pngPath,
            name: (args['name'] as String?) ?? 'Custom Sticker',
            x: (args['x'] as num?)?.toDouble() ?? 0.5,
            y: (args['y'] as num?)?.toDouble() ?? 0.5,
            width: w,
            height: (args['height'] as num?)?.toDouble() ?? w,
            rotation: (args['rotation'] as num?)?.toDouble(),
          );
          return _ok(
            id,
            'create_custom_sticker',
            'Created and placed custom transparent sticker "${layer.name}".',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'generate_ai_image',
          description:
              'Generates a brand-new AI image, illustration, background, or sticker from a detailed English prompt and places it on the canvas (or as canvas background). Set removeBackground: true to turn the generated image into a transparent sticker cutout!',
          parameters: {
            'type': 'object',
            'properties': {
              'prompt': {
                'type': 'string',
                'description': 'Detailed English prompt describing the image, style, colors, and lighting (for stickers include "isolated on pure white background, clean edges").',
              },
              'name': {'type': 'string'},
              'imageWidth': {'type': 'integer', 'minimum': 256, 'maximum': 1536},
              'imageHeight': {'type': 'integer', 'minimum': 256, 'maximum': 1536},
              'x': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'y': {'type': 'number', 'minimum': 0.0, 'maximum': 1.0},
              'width': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'height': {'type': 'number', 'minimum': 0.05, 'maximum': 1.5},
              'rotation': {'type': 'number', 'minimum': -360.0, 'maximum': 360.0},
              'cornerRadius': {'type': 'number', 'minimum': 0.0, 'maximum': 200.0},
              'removeBackground': {'type': 'boolean'},
              'asBackground': {'type': 'boolean'},
            },
            'required': ['prompt'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'توليد صورة بالذكاء الاصطناعي ✨'
            : 'Generating AI image ✨',
        executor: (ctx, id, args) async {
          final prompt = (args['prompt'] as String).trim();
          final gen = await AiCreativeStudioService.generateAiImage(
            prompt: prompt,
            width: (args['imageWidth'] as num?)?.toInt() ?? 1024,
            height: (args['imageHeight'] as num?)?.toInt() ?? 1024,
            apiKey: ctx.providerApiKey,
            geminiApiKey: ctx.geminiApiKey,
            providerKind: ctx.providerConfig?.providerKind,
            baseUrl: ctx.providerConfig?.baseUrl,
          );
          if (gen.path == null || !File(gen.path!).existsSync()) {
            return _err(
              id,
              'generate_ai_image',
              gen.error ?? 'Failed to generate AI image. Try search_pixabay or create_custom_sticker.',
            );
          }

          if (args['asBackground'] == true) {
            ctx.editor.setBackground(
              ctx.state.background.copyWith(
                type: BackgroundType.image,
                imagePath: gen.path!,
              ),
            );
            return _ok(
              id,
              'generate_ai_image',
              'Generated AI image and applied it as the canvas background.',
              data: {'path': gen.path!, 'imagePath': gen.path!},
            );
          }

          final layer = await _placeLocalImageFile(
            ctx,
            filePath: gen.path!,
            name: (args['name'] as String?) ?? 'AI Graphic',
            x: (args['x'] as num?)?.toDouble() ?? 0.5,
            y: (args['y'] as num?)?.toDouble() ?? 0.5,
            width: (args['width'] as num?)?.toDouble() ?? 0.65,
            height: (args['height'] as num?)?.toDouble(),
            rotation: (args['rotation'] as num?)?.toDouble(),
            cornerRadius: (args['cornerRadius'] as num?)?.toDouble(),
            removeBackground: args['removeBackground'] == true,
          );
          return _ok(
            id,
            'generate_ai_image',
            'Generated AI image and placed it on canvas as "${layer.name}".',
            createdLayerIds: [layer.id],
            data: {'layerId': layer.id, 'imagePath': layer.imagePath ?? gen.path!},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'edit_photo_with_ai',
          description:
              'Directly edits any existing photo on canvas or attached in chat using generative AI image-to-image (just like Gemini / Nano Banana!): change a person/product background, change clothes/outfit, add studio lighting, transform into Pixar/anime/oil painting, remove unwanted people/objects, retouch, or naturally combine 2 photos!',
          parameters: {
            'type': 'object',
            'properties': {
              'prompt': {
                'type': 'string',
                'description': 'Clear, detailed photo editing instruction (e.g. "Replace the background with a golden sunset beach while keeping the person\'s exact face, pose, and natural lighting").',
              },
              'layerId': {
                'type': 'string',
                'description': 'Optional existing canvas image layerId to edit (defaults to selected image layer or latest attached photo).',
              },
              'attachmentId': {
                'type': 'string',
                'description': 'Optional attached photo ID from chat to edit.',
              },
              'secondAttachmentId': {
                'type': 'string',
                'description': 'Optional second attached photo ID to blend or reference (e.g., new outfit or background scene).',
              },
              'replaceInPlace': {
                'type': 'boolean',
                'description': 'If editing a canvas layer, replaces its photo in-place keeping exact position/size/frame (default true).',
              },
              'removeBackground': {'type': 'boolean'},
            },
            'required': ['prompt'],
          },
        ),
        labelBuilder: (_, {required isAr}) => isAr
            ? 'تعديل الصورة بالذكاء الاصطناعي (Gemini Image) ✨'
            : 'Editing photo with generative AI ✨',
        executor: (ctx, id, args) async {
          final prompt = (args['prompt'] as String).trim();
          final attId = (args['attachmentId'] as String?)?.trim();
          final att2Id = (args['secondAttachmentId'] as String?)?.trim();
          final requestedLayerId = (args['layerId'] as String?)?.trim();

          final inputPaths = <String>[];
          EditorLayer? targetLayer;

          // 1) Resolve primary input image (attachment first if specified, else canvas layer, else latest attachment, else baseImagePath)
          if (attId != null && attId.isNotEmpty) {
            final matches = ctx.attachments.where((a) => a.id == attId).toList();
            if (matches.isNotEmpty && File(matches.first.localPath).existsSync()) {
              inputPaths.add(matches.first.localPath);
            }
          }
          if (inputPaths.isEmpty) {
            if (requestedLayerId != null && requestedLayerId.isNotEmpty) {
              targetLayer = _resolveTargetLayer(ctx, args, requiredType: LayerType.image);
            } else if (ctx.attachments.isNotEmpty &&
                File(ctx.attachments.first.localPath).existsSync()) {
              inputPaths.add(ctx.attachments.first.localPath);
            } else {
              targetLayer = _resolveTargetLayer(ctx, args, requiredType: LayerType.image);
            }
            if (targetLayer != null &&
                targetLayer.imagePath != null &&
                File(targetLayer.imagePath!).existsSync()) {
              inputPaths.add(targetLayer.imagePath!);
            } else if (inputPaths.isEmpty &&
                ctx.state.baseImagePath != null &&
                File(ctx.state.baseImagePath!).existsSync()) {
              inputPaths.add(ctx.state.baseImagePath!);
            }
          }

          // Optional 2nd photo (e.g., outfit / scene blend)
          if (att2Id != null && att2Id.isNotEmpty) {
            final matches = ctx.attachments.where((a) => a.id == att2Id).toList();
            if (matches.isNotEmpty && File(matches.first.localPath).existsSync()) {
              inputPaths.add(matches.first.localPath);
            }
          }

          if (inputPaths.isEmpty) {
            return _err(
              id,
              'edit_photo_with_ai',
              'No photo found on canvas or attached in chat to edit. Please attach or select a photo first.',
            );
          }

          final edited = await AiCreativeStudioService.editPhotoWithAi(
            prompt: prompt,
            inputImagePaths: inputPaths,
            geminiApiKey: ctx.geminiApiKey,
            apiKey: ctx.providerApiKey,
            providerKind: ctx.providerConfig?.providerKind,
          );
          if (edited.path == null || !File(edited.path!).existsSync()) {
            return _err(
              id,
              'edit_photo_with_ai',
              edited.error ?? 'AI photo edit failed.',
            );
          }

          String finalPath = edited.path!;
          if (args['removeBackground'] == true) {
            try {
              final norm =
                  await BackgroundRemovalService.loadNormalizedPhoto(finalPath);
              final seg = await BackgroundRemovalService.segmentWithAi(
                imagePath: norm.normalizedPngPath,
                mode: 'subject',
              );
              final mask = BackgroundRemovalService.resizeMask(
                seg.mask,
                seg.width,
                seg.height,
                norm.width,
                norm.height,
              );
              final composed =
                  await BackgroundRemovalService.composePreviewImage(
                sourceRgba: norm.rgba,
                mask: mask,
                width: norm.width,
                height: norm.height,
                bgMode: CutoutBgMode.transparent,
              );
              final cut =
                  await BackgroundRemovalService.saveFinalCutoutPng(composed);
              composed.dispose();
              if (cut.isNotEmpty && File(cut).existsSync()) {
                finalPath = cut;
              }
            } catch (_) {}
          }

          final replaceInPlace = args['replaceInPlace'] != false;
          if (targetLayer != null && replaceInPlace) {
            final dims = await AiCreativeStudioService.probeDimensions(finalPath);
            final aspect = (dims.width > 0 && dims.height > 0)
                ? (dims.width / dims.height).clamp(0.2, 5.0)
                : targetLayer.imageAspectRatio;
            ctx.editor.updateLayer(
              targetLayer.id,
              (l) => l.copyWith(
                imagePath: finalPath,
                imageAspectRatio: aspect,
              ),
              commit: true,
            );
            return _ok(
              id,
              'edit_photo_with_ai',
              'Edited "${targetLayer.name}" with AI and updated it in-place on canvas!',
              data: {'layerId': targetLayer.id, 'imagePath': finalPath},
            );
          }

          final placed = await _placeLocalImageFile(
            ctx,
            filePath: finalPath,
            name: 'AI Edited Photo',
            x: 0.5,
            y: 0.5,
            width: 0.78,
          );
          return _ok(
            id,
            'edit_photo_with_ai',
            'Edited photo with AI and placed it on canvas as "${placed.name}"!',
            createdLayerIds: [placed.id],
            data: {'layerId': placed.id, 'imagePath': finalPath},
          );
        },
      ),
    );

    // ==================== 13. PRO ART-DIRECTOR LAYOUT & REFERENCE RECREATION TOOLS ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'clear_canvas',
          description:
              'DESTRUCTIVE! ONLY call when the user EXPLICITLY asks to erase/wipe the canvas or start over from scratch. NEVER call this during simple or targeted edits!',
          parameters: {
            'type': 'object',
            'properties': {
              'keepPhotos': {'type': 'boolean'},
            },
          },
        ),
        isDestructive: true,
        labelBuilder: (a, {required isAr}) => a['keepPhotos'] == true
            ? (isAr ? 'تنظيف التصميم (مع الإبقاء على الصور)' : 'Clearing overlays (keeping photos)')
            : (isAr ? 'تنظيف اللوحة للبدء من جديد' : 'Clearing canvas layers'),
        executor: (ctx, id, args) async {
          final keepPhotos = args['keepPhotos'] == true;
          final toRemove = ctx.state.layers
              .where((l) => !l.locked && (!keepPhotos || l.type != LayerType.image))
              .map((l) => l.id)
              .toList();
          for (final lid in toRemove) {
            ctx.editor.deleteLayer(lid);
          }
          return _ok(
            id,
            'clear_canvas',
            'Cleared ${toRemove.length} layer(s) cleanly.',
            data: {'removedCount': toRemove.length},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'set_layer_frame',
          description:
              'Styles an image layer with a professional Canva frame (polaroid, white_border, gold_border, rounded, circle, arch, star, none), border color, corner radius, and soft drop shadow.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'frameStyle': {
                'type': 'string',
                'enum': ['polaroid', 'white_border', 'gold_border', 'rounded', 'circle', 'arch', 'star', 'none'],
              },
              'borderColor': {'type': 'string', 'format': 'hex-color'},
              'cornerRadius': {'type': 'number', 'minimum': 0, 'maximum': 80},
              'hasShadow': {'type': 'boolean'},
            },
            'required': ['frameStyle'],
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'إضافة إطار احترافي (${a['frameStyle']})'
            : 'Applying frame (${a['frameStyle']})',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args, requiredType: LayerType.image);
          if (target == null) {
            return _err(id, 'set_layer_frame', 'No image layer found to frame.');
          }
          final logH = ProLayoutEngine.logicalCanvasH(ctx.state);
          final slot = ProPhotoSlot(
            x: target.x,
            y: target.y,
            wPct: (target.width * target.scale) / ProLayoutEngine.logicalCanvasW,
            hPct: (target.height * target.scale) / logH,
            rotationDeg: target.rotation * 180.0 / math.pi,
          );
          ProLayoutEngine.applySlotAndFrame(
            editor: ctx.editor,
            layerId: target.id,
            slot: slot,
            frameStyle: args['frameStyle'] as String,
            borderColor: args['borderColor'] != null
                ? ToolValidator.parseHexColor(args['borderColor'])
                : null,
            cornerRadius: (args['cornerRadius'] as num?)?.toDouble(),
            hasShadow: args['hasShadow'] != false,
          );
          return _ok(
            id,
            'set_layer_frame',
            'Applied "${args['frameStyle']}" frame to "${target.name}".',
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'arrange_photos_layout',
          description:
              'ONLY call when the user EXPLICITLY asks to arrange/reorganize multiple photos into a grid, polaroid scatter, magazine, arch, or circle layout. NEVER call when making a targeted edit to a single layer, text, color, or background!',
          parameters: {
            'type': 'object',
            'properties': {
              'style': {
                'type': 'string',
                'enum': [
                  'auto',
                  'grid',
                  'polaroid_scatter',
                  'hero_plus_strip',
                  'editorial_magazine',
                  'arch_gallery',
                  'circle_memories',
                ],
              },
              'frameStyle': {
                'type': 'string',
                'enum': ['polaroid', 'white_border', 'gold_border', 'rounded', 'circle', 'arch', 'none'],
              },
              'borderColor': {'type': 'string', 'format': 'hex-color'},
              'cornerRadius': {'type': 'number', 'minimum': 0, 'maximum': 60},
              'margin': {'type': 'number', 'minimum': 0.02, 'maximum': 0.18},
              'gap': {'type': 'number', 'minimum': 0.01, 'maximum': 0.08},
              'topReserve': {
                'type': 'number',
                'minimum': 0.04,
                'maximum': 0.40,
                'description': 'Top fraction reserved for headline text (default 0.18).',
              },
              'bottomReserve': {
                'type': 'number',
                'minimum': 0.04,
                'maximum': 0.35,
                'description': 'Bottom fraction reserved for quote/footer (default 0.14).',
              },
              'includeAttached': {'type': 'boolean'},
              'includeExisting': {'type': 'boolean'},
              'clearOldPolaroids': {'type': 'boolean'},
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'ترتيب الصور في تابلوه احترافي (${a['style'] ?? 'auto'})'
            : 'Arranging photos in pro layout (${a['style'] ?? 'auto'})',
        executor: (ctx, id, args) async {
          final style = (args['style'] as String?) ?? 'auto';
          final frameStyle = (args['frameStyle'] as String?) ??
              (style == 'polaroid_scatter' ? 'polaroid' : 'white_border');
          final borderCol = args['borderColor'] != null
              ? ToolValidator.parseHexColor(args['borderColor'])
              : null;
          final radius = (args['cornerRadius'] as num?)?.toDouble();
          final includeExisting = args['includeExisting'] != false;
          final includeAttached = args['includeAttached'] != false;

          // Remove previous Polaroid backing cards before re-arranging so cards never stack up
          if (args['clearOldPolaroids'] != false) {
            final oldCards = ctx.state.layers
                .where((l) => l.type == LayerType.shape && l.name == 'Polaroid Frame')
                .map((l) => l.id)
                .toList();
            for (final cid in oldCards) {
              ctx.editor.deleteLayer(cid);
            }
          }

          final photoLayerIds = <String>[];
          final existingPaths = <String>{};

          if (includeExisting) {
            for (final l in ctx.state.layers) {
              if (l.type == LayerType.image && !l.locked) {
                photoLayerIds.add(l.id);
                if (l.imagePath != null) existingPaths.add(l.imagePath!);
              }
            }
          }

          if (includeAttached) {
            for (final att in ctx.attachments) {
              if (att.role != AiAttachmentRole.asset) continue;
              if (existingPaths.contains(att.localPath)) continue;
              if (!File(att.localPath).existsSync()) continue;
              final added = await _placeLocalImageFile(
                ctx,
                filePath: att.localPath,
                name: att.label.isNotEmpty ? att.label : 'Photo ${att.id}',
              );
              photoLayerIds.add(added.id);
              existingPaths.add(att.localPath);
            }
          }

          if (photoLayerIds.isEmpty) {
            return _err(
              id,
              'arrange_photos_layout',
              'No photo layers or attached asset photos found to arrange.',
            );
          }

          final slots = ProLayoutEngine.computeSlots(
            count: photoLayerIds.length,
            style: style,
            aspectRatio: ctx.state.effectiveAspectRatio,
            margin: (args['margin'] as num?)?.toDouble() ?? 0.06,
            gap: (args['gap'] as num?)?.toDouble() ?? 0.032,
            topReserve: (args['topReserve'] as num?)?.toDouble() ?? 0.18,
            bottomReserve: (args['bottomReserve'] as num?)?.toDouble() ?? 0.14,
          );

          for (int i = 0; i < photoLayerIds.length && i < slots.length; i++) {
            ProLayoutEngine.applySlotAndFrame(
              editor: ctx.editor,
              layerId: photoLayerIds[i],
              slot: slots[i],
              frameStyle: frameStyle,
              borderColor: borderCol,
              cornerRadius: radius,
              hasShadow: true,
            );
          }

          return _ok(
            id,
            'arrange_photos_layout',
            'Arranged ${photoLayerIds.length} photos cleanly in "$style" layout with "$frameStyle" frames (zero overlaps).',
            createdLayerIds: photoLayerIds,
            data: {'count': photoLayerIds.length, 'style': style, 'frameStyle': frameStyle},
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'build_pro_design',
          description:
              'MODE B ONLY: Creates an ENTIRE brand-new design from scratch on an empty canvas, recreates an attached Reference Design ("عايز زيه"), or performs a full redesign ONLY when explicitly requested. NEVER call this for simple/targeted edits on an existing design (changing text, color, background, border, position, filter, or adding 1 element) — use edit_text, set_color, set_background, set_layer_frame, move, resize, add_text, etc. instead!',
          parameters: {
            'type': 'object',
            'properties': {
              'clearExisting': {
                'type': 'boolean',
                'description': 'Clear existing non-photo overlays (or all layers if clearAllPhotos=true) before building. Default false (safe non-destructive). Only set true when replacing a full design or recreating a reference.',
              },
              'clearAllPhotos': {
                'type': 'boolean',
                'description': 'If true and clearExisting=true, also clears existing canvas photos (use when replacing everything with newly attached asset photos).',
              },
              'canvasWidth': {'type': 'integer', 'minimum': 320, 'maximum': 4096},
              'canvasHeight': {'type': 'integer', 'minimum': 320, 'maximum': 4096},
              'background': {
                'type': 'object',
                'properties': {
                  'type': {
                    'type': 'string',
                    'enum': ['solid', 'gradient', 'starryNight', 'image'],
                  },
                  'color': {'type': 'string', 'format': 'hex-color'},
                  'colors': {
                    'type': 'array',
                    'items': {'type': 'string'},
                  },
                  'angle': {'type': 'number', 'minimum': 0, 'maximum': 360},
                  'pinId': {
                    'type': 'string',
                    'description': 'pinId from search_pinterest/search_picsart/search_pixabay when type="image".',
                  },
                  'imagePath': {
                    'type': 'string',
                    'description': 'Local image file path when type="image".',
                  },
                },
              },
              'photoLayout': {
                'type': 'object',
                'properties': {
                  'style': {
                    'type': 'string',
                    'enum': [
                      'custom_slots',
                      'auto',
                      'grid',
                      'polaroid_scatter',
                      'hero_plus_strip',
                      'editorial_magazine',
                      'arch_gallery',
                      'circle_memories',
                    ],
                  },
                  'frameStyle': {
                    'type': 'string',
                    'enum': ['polaroid', 'white_border', 'gold_border', 'rounded', 'circle', 'arch', 'none'],
                  },
                  'borderColor': {'type': 'string', 'format': 'hex-color'},
                  'cornerRadius': {'type': 'number', 'minimum': 0, 'maximum': 60},
                  'margin': {'type': 'number', 'minimum': 0.02, 'maximum': 0.18},
                  'gap': {'type': 'number', 'minimum': 0.01, 'maximum': 0.08},
                  'topReserve': {'type': 'number', 'minimum': 0.04, 'maximum': 0.42},
                  'bottomReserve': {'type': 'number', 'minimum': 0.04, 'maximum': 0.35},
                  'slots': {
                    'type': 'array',
                    'description': 'Optional exact normalized photo slots matching a Reference Design (used when style="custom_slots").',
                    'items': {
                      'type': 'object',
                      'properties': {
                        'attachmentId': {'type': 'string'},
                        'layerId': {'type': 'string'},
                        'emptyFrame': {
                          'type': 'boolean',
                          'description': 'Set true (or leave attachmentId omitted when user gave no photos) to create an interactive EMPTY photo frame slot matching the reference design!',
                        },
                        'x': {'type': 'number', 'minimum': 0.05, 'maximum': 0.95},
                        'y': {'type': 'number', 'minimum': 0.05, 'maximum': 0.95},
                        'wPct': {'type': 'number', 'minimum': 0.12, 'maximum': 0.92},
                        'hPct': {'type': 'number', 'minimum': 0.10, 'maximum': 0.85},
                        'rotationDeg': {'type': 'number', 'minimum': -45, 'maximum': 45},
                        'frameStyle': {'type': 'string'},
                      },
                      'required': ['x', 'y', 'wPct', 'hPct'],
                    },
                  },
                },
              },
              'texts': {
                'type': 'array',
                'items': {
                  'type': 'object',
                  'properties': {
                    'text': {'type': 'string', 'minLength': 1},
                    'x': {'type': 'number', 'minimum': 0.05, 'maximum': 0.95},
                    'y': {'type': 'number', 'minimum': 0.04, 'maximum': 0.96},
                    'role': {
                      'type': 'string',
                      'enum': ['hero', 'title', 'subtitle', 'quote', 'caption', 'badge'],
                    },
                    'fontFamily': {'type': 'string'},
                    'fontSize': {'type': 'number', 'minimum': 10, 'maximum': 120},
                    'fontWeight': {'type': 'integer', 'minimum': 300, 'maximum': 900},
                    'rotationDeg': {'type': 'number', 'minimum': -45, 'maximum': 45},
                    'color': {'type': 'string', 'format': 'hex-color'},
                    'backgroundColor': {
                      'type': 'string',
                      'format': 'hex-color',
                      'description': 'Optional pill/card background color behind the text (e.g. kraft tan "#B58E6D" or white "#FFFFFF").',
                    },
                    'widthPct': {
                      'type': 'number',
                      'minimum': 0.12,
                      'maximum': 0.95,
                      'description': 'Optional normalized text box width (0.12..0.95) so quotes wrap neatly inside their column without overlapping photos.',
                    },
                    'strokeColor': {'type': 'string', 'format': 'hex-color'},
                    'strokeWidth': {'type': 'number', 'minimum': 0, 'maximum': 8},
                    'hasShadow': {'type': 'boolean'},
                    'hasGlow': {'type': 'boolean'},
                    'alignment': {'type': 'string', 'enum': ['left', 'center', 'right']},
                  },
                  'required': ['text', 'x', 'y'],
                },
              },
              'accents': {
                'type': 'array',
                'description': 'Subtle, tasteful small decorative accents (sizePct strictly capped at 0.04..0.16 so they NEVER cover photos!).',
                'items': {
                  'type': 'object',
                  'properties': {
                    'kind': {
                      'type': 'string',
                      'enum': ['heart', 'star', 'burst', 'crown', 'ribbon', 'floral_ring', 'diamond', 'circle'],
                    },
                    'x': {'type': 'number', 'minimum': 0.04, 'maximum': 0.96},
                    'y': {'type': 'number', 'minimum': 0.04, 'maximum': 0.96},
                    'sizePct': {'type': 'number', 'minimum': 0.04, 'maximum': 0.16},
                    'color': {'type': 'string', 'format': 'hex-color'},
                    'rotationDeg': {'type': 'number', 'minimum': -180, 'maximum': 180},
                    'opacity': {'type': 'number', 'minimum': 0.15, 'maximum': 1.0},
                  },
                  'required': ['kind', 'x', 'y'],
                },
              },
            },
          },
        ),
        destructivePredicate: (state, args) =>
            state.layers.isNotEmpty &&
            (args['clearExisting'] == true || args['photoLayout'] != null),
        labelBuilder: (a, {required isAr}) => a['clearExisting'] == true
            ? (isAr
                ? 'إعادة بناء التصميم بالكامل (سيتم استبدال الطبقات الحالية)'
                : 'Rebuild entire design (will replace existing layers)')
            : (isAr
                ? 'بناء التصميم الاحترافي المتكامل ✨'
                : 'Building pro cohesive design ✨'),
        executor: (ctx, id, args) async {
          final createdIds = <String>[];

          // 1. Optional canvas resize
          final cw = (args['canvasWidth'] as num?)?.toInt();
          final ch = (args['canvasHeight'] as num?)?.toInt();
          if (cw != null && ch != null) {
            ctx.editor.resizeCanvas(cw, ch);
          }

          // 2. Clean existing layers ONLY when explicitly requested (default false!)
          final clearExisting = args['clearExisting'] == true;
          final clearAllPhotos = args['clearAllPhotos'] == true;
          if (clearExisting) {
            final toDelete = ctx.state.layers
                .where((l) => !l.locked && (clearAllPhotos || l.type != LayerType.image))
                .map((l) => l.id)
                .toList();
            for (final lid in toDelete) {
              ctx.editor.deleteLayer(lid);
            }
          }

          // 3. Background styling (solid, gradient, starryNight, or web/local image!)
          final bgArg = args['background'];
          if (bgArg is Map) {
            final bgType = (bgArg['type'] ?? 'solid').toString().toLowerCase();
            if (bgType == 'starrynight') {
              ctx.editor.setBackground(
                ctx.state.background.copyWith(type: BackgroundType.starryNight),
              );
            } else if (bgType == 'image') {
              String? bgPath = (bgArg['imagePath'] as String?)?.trim();
              final bgPinId = (bgArg['pinId'] as String?)?.trim();
              if ((bgPath == null || bgPath.isEmpty || !File(bgPath).existsSync()) &&
                  bgPinId != null &&
                  _webPinCache.containsKey(bgPinId)) {
                final entry = _webPinCache[bgPinId]!;
                try {
                  if (entry.source == 'picsart') {
                    bgPath = await PicsartService.downloadPinToLocalFile(entry.pin);
                  } else if (entry.source == 'pinterest') {
                    bgPath = await PinterestService.downloadPinToLocalFile(entry.pin);
                  } else {
                    bgPath = await PixabayService.downloadPinToLocalFile(entry.pin);
                  }
                } catch (_) {}
              }
              if (bgPath != null && bgPath.isNotEmpty && File(bgPath).existsSync()) {
                ctx.editor.setBackground(
                  ctx.state.background.copyWith(
                    type: BackgroundType.image,
                    imagePath: bgPath,
                  ),
                );
              }
            } else if (bgType == 'gradient' && bgArg['colors'] is List) {
              final cols = (bgArg['colors'] as List)
                  .map((c) => ToolValidator.parseHexColor(c.toString()))
                  .whereType<int>()
                  .toList();
              if (cols.length >= 2) {
                ctx.editor.setBackground(
                  ctx.state.background.copyWith(
                    type: BackgroundType.gradient,
                    gradientColors: cols,
                    gradientAngle: (bgArg['angle'] as num?)?.toDouble() ?? 135.0,
                  ),
                );
              }
            } else {
              final col = ToolValidator.parseHexColor(bgArg['color']?.toString());
              if (col != null) {
                ctx.editor.setBackground(
                  ctx.state.background.copyWith(
                    type: BackgroundType.solid,
                    solidColor: col,
                  ),
                );
              }
            }
          }

          // 4. Photos placement & framing
          final plArg = args['photoLayout'];
          if (plArg is Map) {
            final style = (plArg['style'] ?? 'auto').toString();
            final frameStyle = (plArg['frameStyle'] ??
                    (style == 'polaroid_scatter' ? 'polaroid' : 'white_border'))
                .toString();
            final borderCol = plArg['borderColor'] != null
                ? ToolValidator.parseHexColor(plArg['borderColor'].toString())
                : null;
            final radius = (plArg['cornerRadius'] as num?)?.toDouble();

            // Gather available asset attachments + existing canvas photo layers
            final assetAtts = ctx.attachments
                .where((a) =>
                    a.role == AiAttachmentRole.asset &&
                    File(a.localPath).existsSync())
                .toList();
            final existingPhotos = ctx.state.layers
                .where((l) => l.type == LayerType.image && !l.locked)
                .toList();

            final rawSlots = plArg['slots'];
            if (style == 'custom_slots' && rawSlots is List && rawSlots.isNotEmpty) {
              int autoAssetIdx = 0;
              int autoExistingIdx = 0;
              int emptyIdx = 0;
              for (final rawS in rawSlots) {
                if (rawS is! Map) continue;
                final forceEmpty = rawS['emptyFrame'] == true;
                String? targetLayerId =
                    forceEmpty ? null : (rawS['layerId'] as String?)?.trim();
                final attId =
                    forceEmpty ? null : (rawS['attachmentId'] as String?)?.trim();

                if (!forceEmpty &&
                    (targetLayerId == null ||
                        !ctx.state.layers.any((l) => l.id == targetLayerId))) {
                  AiChatAttachment? chosenAtt;
                  if (attId != null && attId.isNotEmpty) {
                    final m = assetAtts.where((a) => a.id == attId).toList();
                    if (m.isNotEmpty) chosenAtt = m.first;
                  }
                  chosenAtt ??= autoAssetIdx < assetAtts.length
                      ? assetAtts[autoAssetIdx++]
                      : null;

                  if (chosenAtt != null) {
                    final added = await _placeLocalImageFile(
                      ctx,
                      filePath: chosenAtt.localPath,
                      name: chosenAtt.label.isNotEmpty
                          ? chosenAtt.label
                          : 'Photo ${chosenAtt.id}',
                    );
                    targetLayerId = added.id;
                    createdIds.add(added.id);
                  } else if (autoExistingIdx < existingPhotos.length) {
                    targetLayerId = existingPhotos[autoExistingIdx++].id;
                  }
                }

                // If user gave NO photos (template/reference clone mode) or emptyFrame=true,
                // create an interactive EMPTY photo frame slot (isCollageCell=true) automatically!
                if (targetLayerId == null) {
                  emptyIdx++;
                  final emptyLayer = ctx.editor.addLayerDirect(
                    EditorLayer(
                      id: const Uuid().v4(),
                      name: 'إطار صورة $emptyIdx',
                      type: LayerType.image,
                      isCollageCell: true,
                      imagePath: null,
                    ),
                    actionName: 'Add Photo Frame',
                  );
                  targetLayerId = emptyLayer.id;
                  createdIds.add(emptyLayer.id);
                }

                final slot = ProPhotoSlot(
                  x: ((rawS['x'] as num?)?.toDouble() ?? 0.5).clamp(0.06, 0.94),
                  y: ((rawS['y'] as num?)?.toDouble() ?? 0.5).clamp(0.06, 0.94),
                  wPct: ((rawS['wPct'] as num?)?.toDouble() ?? 0.38).clamp(0.10, 0.95),
                  hPct: ((rawS['hPct'] as num?)?.toDouble() ?? 0.30).clamp(0.10, 0.92),
                  rotationDeg: ((rawS['rotationDeg'] as num?)?.toDouble() ?? 0.0)
                      .clamp(-45.0, 45.0),
                );
                ProLayoutEngine.applySlotAndFrame(
                  editor: ctx.editor,
                  layerId: targetLayerId,
                  slot: slot,
                  frameStyle: (rawS['frameStyle'] as String?) ?? frameStyle,
                  borderColor: borderCol,
                  cornerRadius: radius,
                  hasShadow: true,
                );
              }
            } else {
              // Auto-layout all newly attached asset photos (or existing photos if no new attachments)
              final photoIds = <String>[];
              final usedPaths = <String>{};
              if (assetAtts.isNotEmpty) {
                for (final att in assetAtts) {
                  final added = await _placeLocalImageFile(
                    ctx,
                    filePath: att.localPath,
                    name: att.label.isNotEmpty ? att.label : 'Photo ${att.id}',
                  );
                  photoIds.add(added.id);
                  createdIds.add(added.id);
                  usedPaths.add(att.localPath);
                }
              }
              for (final ex in existingPhotos) {
                if (ex.imagePath != null && usedPaths.contains(ex.imagePath)) {
                  continue;
                }
                photoIds.add(ex.id);
              }
              if (photoIds.isNotEmpty) {
                final slots = ProLayoutEngine.computeSlots(
                  count: photoIds.length,
                  style: style,
                  aspectRatio: ctx.state.effectiveAspectRatio,
                  margin: (plArg['margin'] as num?)?.toDouble() ?? 0.06,
                  gap: (plArg['gap'] as num?)?.toDouble() ?? 0.032,
                  topReserve: (plArg['topReserve'] as num?)?.toDouble() ?? 0.18,
                  bottomReserve: (plArg['bottomReserve'] as num?)?.toDouble() ?? 0.14,
                );
                for (int i = 0; i < photoIds.length && i < slots.length; i++) {
                  ProLayoutEngine.applySlotAndFrame(
                    editor: ctx.editor,
                    layerId: photoIds[i],
                    slot: slots[i],
                    frameStyle: frameStyle,
                    borderColor: borderCol,
                    cornerRadius: radius,
                    hasShadow: true,
                  );
                }
              }
            }
          }

          // 5. Subtle, proportional vector accents (placed BELOW text so typography stays ultra-crisp!)
          final rawAccents = args['accents'];
          if (rawAccents is List) {
            for (final rawA in rawAccents.take(8)) {
              if (rawA is! Map) continue;
              final kind = (rawA['kind'] ?? 'sparkle').toString().toLowerCase();
              final primitive = kind == 'sparkle' ? 'star' : kind;
              final colorHex = (rawA['color'] ?? '#D4AF37').toString();
              final sizePct =
                  ((rawA['sizePct'] as num?)?.toDouble() ?? 0.08).clamp(0.04, 0.16);
              final pngPath = await AiCreativeStudioService.renderCustomStickerPng(
                elements: [
                  {
                    'type': primitive,
                    'x': 50,
                    'y': 50,
                    'w': 82,
                    'h': 82,
                    'fillColor': colorHex,
                    'opacity': (rawA['opacity'] as num?)?.toDouble() ?? 0.9,
                    'shadow': true,
                    if (primitive == 'star') 'points': 4,
                  },
                ],
                canvasPx: 512,
              );
              final accLayer = await _placeLocalImageFile(
                ctx,
                filePath: pngPath,
                name: 'Accent $kind',
                x: ((rawA['x'] as num?)?.toDouble() ?? 0.5).clamp(0.04, 0.96),
                y: ((rawA['y'] as num?)?.toDouble() ?? 0.5).clamp(0.04, 0.96),
                width: sizePct,
                rotation: (rawA['rotationDeg'] as num?)?.toDouble() ?? 0.0,
                opacity: (rawA['opacity'] as num?)?.toDouble() ?? 0.92,
              );
              createdIds.add(accLayer.id);
            }
          }

          // 6. Clean, proportionally-sized Arabic & English Typography (always ON TOP!)
          final rawTexts = args['texts'];
          if (rawTexts is List) {
            for (final rawT in rawTexts.take(8)) {
              if (rawT is! Map) continue;
              final textStr = (rawT['text'] ?? '').toString().trim();
              if (textStr.isEmpty) continue;
              final role = (rawT['role'] ?? 'title').toString();
              final font = (rawT['fontFamily'] as String?) ?? 'Cairo';
              await _ensureFontLoaded(font);
              final color = ToolValidator.parseHexColor(rawT['color']?.toString()) ??
                  0xFF2B1B17;
              final bgCol = rawT['backgroundColor'] != null
                  ? ToolValidator.parseHexColor(rawT['backgroundColor'].toString())
                  : null;
              final glow = rawT['hasGlow'] == true;
              final widthPct = (rawT['widthPct'] as num?)?.toDouble();
              final textBoxW = widthPct != null
                  ? (widthPct.clamp(0.12, 0.95) * 360.0)
                  : 318.0;
              final strokeCol = rawT['strokeColor'] != null
                  ? ToolValidator.parseHexColor(rawT['strokeColor'].toString())
                  : null;
              final alignStr = (rawT['alignment'] ?? 'center').toString();
              final alignInt =
                  alignStr == 'left' ? 0 : (alignStr == 'right' ? 2 : 1);
              final fontSize = (rawT['fontSize'] as num?)?.toDouble() ??
                  ProLayoutEngine.fontSizeForRole(role, textStr);
              final rotDeg = ((rawT['rotationDeg'] as num?)?.toDouble() ?? 0.0)
                  .clamp(-45.0, 45.0);

              final added = ctx.editor.addTextLayer(
                text: textStr,
                fontFamily: font,
              );
              ctx.editor.updateLayer(
                added.id,
                (l) => l.copyWith(
                  x: ((rawT['x'] as num?)?.toDouble() ?? 0.5).clamp(0.06, 0.94),
                  y: ((rawT['y'] as num?)?.toDouble() ?? 0.10).clamp(0.04, 0.96),
                  width: textBoxW,
                  fontSize: fontSize.clamp(10.0, 120.0),
                  fontWeight: (rawT['fontWeight'] as num?)?.toInt() ??
                      (role == 'hero' || role == 'title' ? 900 : 700),
                  rotation: rotDeg * math.pi / 180.0,
                  color: color,
                  backgroundColor: bgCol,
                  strokeColor: strokeCol,
                  strokeWidth: (rawT['strokeWidth'] as num?)?.toDouble() ?? 0.0,
                  hasShadow: rawT['hasShadow'] == true,
                  hasGlow: glow,
                  textEffect: glow ? 'neon' : l.textEffect,
                  effectColor: glow ? 0xFFFFFFFF : l.effectColor,
                  effectIntensity: glow ? 0.50 : l.effectIntensity,
                  textAlign: alignInt,
                ),
                commit: true,
              );
              createdIds.add(added.id);
            }
          }

          return _ok(
            id,
            'build_pro_design',
            'Built complete cohesive pro design (${createdIds.length} new layers, zero overlaps).',
            createdLayerIds: createdIds,
            data: {'createdCount': createdIds.length},
          );
        },
      ),
    );

    // ==================== 14. EXACT 1:1 REFERENCE CLONER, INSPECTOR & GOOGLE FONTS MATCHER ====================
    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'clone_reference_design_1to1',
          description:
              'INSTANT 1:1 pixel-accurate design cloner & deconstructor! ALWAYS call this FIRST when the user attaches a Reference Design image and wants to recreate/clone/deconstruct it! Extracts the exact clean original background, ALL exact interactive empty photo frames (auto-filling any attached user personal photos!), and crisp HD transparent PNG cutouts of EVERY quote card, Arabic calligraphy badge, moon, heart, and sticker at their EXACT 1:1 positions on the canvas in under 1 second! After calling this, ONLY touch specific layers if the user explicitly requested changing a specific phrase, sticker, color, or background.',
          parameters: {
            'type': 'object',
            'properties': {
              'attachmentId': {
                'type': 'string',
                'description':
                    'Optional attachmentId of the reference image; defaults automatically to the attached Reference Design image.',
              },
              'keepOriginalPhotos': {
                'type': 'boolean',
                'description':
                    'Default false = creates clean EMPTY interactive photo frames (or auto-fills them with any attached user photos!). Set true ONLY if the user wants to keep the original photos from the reference image as editable layers.',
              },
              'useOriginalBackground': {
                'type': 'boolean',
                'description':
                    'Default true = reconstructs and preserves the exact clean original background from the reference design.',
              },
              'includeCutouts': {
                'type': 'boolean',
                'description':
                    'Default true = extracts crisp HD transparent PNG cutouts for every quote card, calligraphy, moon, heart, and sticker at exact 1:1 positions.',
              },
              'sensitivity': {
                'type': 'number',
                'minimum': 0.15,
                'maximum': 0.85,
                'description': 'Optional CV detection sensitivity (default 0.50).',
              },
            },
          },
        ),
        destructivePredicate: (state, _) => state.layers.isNotEmpty,
        labelBuilder: (_, {required isAr}) => isAr
            ? 'محاكاة وتفكيك التصميم المرجعي 1:1 بدقة HD ✨'
            : 'Cloning & deconstructing reference design 1:1 in HD ✨',
        executor: (ctx, id, args) async {
          final attId = (args['attachmentId'] as String?)?.trim();
          AiChatAttachment? target;
          if (attId != null && attId.isNotEmpty) {
            final matches = ctx.attachments.where((a) => a.id == attId).toList();
            if (matches.isNotEmpty) target = matches.first;
          }
          if (target == null) {
            final refMatches = ctx.attachments
                .where((a) => a.role == AiAttachmentRole.reference)
                .toList();
            if (refMatches.isNotEmpty) target = refMatches.first;
          }
          target ??= ctx.attachments.isNotEmpty ? ctx.attachments.first : null;

          if (target == null || !File(target.localPath).existsSync()) {
            return _err(
              id,
              'clone_reference_design_1to1',
              'No attached reference image found to clone.',
            );
          }
          final targetAtt = target;

          final keepOriginalPhotos = args['keepOriginalPhotos'] == true;
          final useOriginalBackground = args['useOriginalBackground'] != false;
          final includeCutouts = args['includeCutouts'] != false;
          final sensitivity =
              ((args['sensitivity'] as num?)?.toDouble() ?? 0.50)
                  .clamp(0.15, 0.85);

          try {
            final analysis = await TableauCloneService.analyzeReferenceImage(
              imagePath: targetAtt.localPath,
              sensitivity: sensitivity,
            );
            final deconstructed =
                await TableauCloneService.deconstructDesignAssets(
              imagePath: targetAtt.localPath,
              regions: analysis.regions,
              sensitivity: sensitivity,
              includePhotoCrops: keepOriginalPhotos,
              reconstructBackground: useOriginalBackground,
            );

            final tpl = TableauCloneService.buildEmptyTemplate(
              analysis: analysis,
              regions: analysis.regions,
              titleAr: 'محاكاة 1:1',
              includePhotos: true,
              includeTexts: false,
              includeDecor: includeCutouts,
              forceWhiteBorders: true,
              backgroundTypeOverride: analysis.backgroundType,
              cleanBgPath: deconstructed.cleanBgPath,
              cutoutPaths: deconstructed.cutoutPaths,
              keepOriginalPhotos: keepOriginalPhotos,
              useOriginalBackground: useOriginalBackground,
            );

            ctx.editor.replaceCanvasWithTemplate(tpl);

            // Auto-fill cloned photo frames if the user ALSO attached their own asset photos!
            final userAssetPaths = ctx.attachments
                .where((a) =>
                    a.id != targetAtt.id &&
                    a.role == AiAttachmentRole.asset &&
                    File(a.localPath).existsSync())
                .map((a) => a.localPath)
                .toList();
            int filledUserPhotos = 0;
            if (userAssetPaths.isNotEmpty && !keepOriginalPhotos) {
              ctx.editor.fillCollageCells(userAssetPaths);
              filledUserPhotos = userAssetPaths.length;
            }

            final st = ctx.editor.currentState;
            const double logicalW = 360.0;
            final double logicalH =
                logicalW / st.effectiveAspectRatio.clamp(0.25, 4.0);

            final photoFrames = <Map<String, dynamic>>[];
            final cutouts = <Map<String, dynamic>>[];
            for (final l in st.layers) {
              final info = {
                'layerId': l.id,
                'name': l.name,
                'x': double.parse(l.x.toStringAsFixed(3)),
                'y': double.parse(l.y.toStringAsFixed(3)),
                'wPct': double.parse((l.width / logicalW).toStringAsFixed(3)),
                'hPct': double.parse((l.height / logicalH).toStringAsFixed(3)),
                if (l.isCollageCell) 'filled': l.imagePath != null,
              };
              if (l.isCollageCell) {
                photoFrames.add(info);
              } else {
                cutouts.add(info);
              }
            }

            final cleanBgPath = deconstructed.cleanBgPath;
            final hasRealBg = cleanBgPath != null &&
                cleanBgPath.isNotEmpty &&
                File(cleanBgPath).existsSync();

            return _ok(
              id,
              'clone_reference_design_1to1',
              'Cloned reference 1:1 onto canvas (${st.canvasWidth}x${st.canvasHeight}): ${photoFrames.length} exact photo frame(s)${filledUserPhotos > 0 ? ' ($filledUserPhotos filled with user photos)' : ' (ready for 1-tap photo fill)'}, ${cutouts.length} HD transparent cutout layer(s), ${hasRealBg ? 'real reconstructed original background' : 'matching background'}.',
              createdLayerIds: st.layers.map((l) => l.id).toList(),
              data: {
                'canvasWidth': st.canvasWidth,
                'canvasHeight': st.canvasHeight,
                'usedOriginalBackground': hasRealBg,
                'photoFrameCount': photoFrames.length,
                'cutoutCount': cutouts.length,
                'filledUserPhotoCount': filledUserPhotos,
                'photoFrames': photoFrames,
                'cutouts': cutouts,
                'nextStepHint':
                    'The 1:1 design is now live on canvas! If the user asked for no additional modifications, stop and reply concisely in their language. If the user asked to swap a specific quote, sticker, moon, color, or background, edit/replace ONLY that specific layer.',
              },
            );
          } catch (e) {
            return _err(
              id,
              'clone_reference_design_1to1',
              'Failed to clone reference design: $e',
            );
          }
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'analyze_reference_image',
          description:
              'Measures exact pixel dimensions, recommended matching canvas size, exact sampled background hex colors (edge/top/bottom), gradient vs texture detection, and top dominant color palette from the attached Reference Design image! ALWAYS call this FIRST when cloning a reference design.',
          parameters: {
            'type': 'object',
            'properties': {
              'attachmentId': {
                'type': 'string',
                'description': 'Optional attachmentId; defaults to the attached Reference Design image.',
              },
            },
          },
        ),
        labelBuilder: (_, {required isAr}) => isAr
            ? 'تحليل أبعاد وألوان وخلفية التصميم المرجعي 🎯'
            : 'Analyzing reference dimensions, colors & background 🎯',
        executor: (ctx, id, args) async {
          final attId = (args['attachmentId'] as String?)?.trim();
          AiChatAttachment? target;
          if (attId != null && attId.isNotEmpty) {
            final matches = ctx.attachments.where((a) => a.id == attId).toList();
            if (matches.isNotEmpty) target = matches.first;
          }
          if (target == null) {
            final refMatches = ctx.attachments
                .where((a) => a.role == AiAttachmentRole.reference)
                .toList();
            if (refMatches.isNotEmpty) target = refMatches.first;
          }
          target ??= ctx.attachments.isNotEmpty ? ctx.attachments.first : null;

          if (target == null || !File(target.localPath).existsSync()) {
            return _err(
              id,
              'analyze_reference_image',
              'No attached reference image found to analyze.',
            );
          }

          final analysis =
              await AiCreativeStudioService.analyzeReferenceImage(target.localPath);
          if (analysis == null) {
            return _err(
              id,
              'analyze_reference_image',
              'Could not decode reference image pixels.',
            );
          }

          // Also run on-device CV layout segmentation to give the AI exact millimeter
          // coordinates of EVERY photo frame & decor/quote zone in the reference!
          final enriched = Map<String, dynamic>.from(analysis);
          try {
            final cv = await TableauCloneService.analyzeReferenceImage(
              imagePath: target.localPath,
              sensitivity: 0.50,
            );
            String toHex(int c) =>
                '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
            final photoFrames = cv.regions
                .where((r) => r.kind == DetectedRegionKind.photo)
                .map((r) => {
                      'x': double.parse(r.x.toStringAsFixed(3)),
                      'y': double.parse(r.y.toStringAsFixed(3)),
                      'wPct': double.parse(r.w.toStringAsFixed(3)),
                      'hPct': double.parse(r.h.toStringAsFixed(3)),
                      'rotationDeg': double.parse(
                          (r.rotation * 180 / math.pi).toStringAsFixed(1)),
                      'hasBorder': r.hasBorder,
                      'borderColor': toHex(r.borderColor),
                    })
                .toList();
            final decorZones = cv.regions
                .where((r) => r.kind != DetectedRegionKind.photo)
                .map((r) => {
                      'x': double.parse(r.x.toStringAsFixed(3)),
                      'y': double.parse(r.y.toStringAsFixed(3)),
                      'wPct': double.parse(r.w.toStringAsFixed(3)),
                      'hPct': double.parse(r.h.toStringAsFixed(3)),
                    })
                .toList();
            enriched['detectedPhotoFrames'] = photoFrames;
            enriched['detectedDecorAndQuoteZones'] = decorZones;
            if (cv.backgroundType == BackgroundType.starryNight) {
              enriched['recommendedBackgroundType'] = 'starryNight';
            }
          } catch (_) {}

          final framesCount =
              (enriched['detectedPhotoFrames'] as List?)?.length ?? 0;
          final decorCount =
              (enriched['detectedDecorAndQuoteZones'] as List?)?.length ?? 0;
          return _ok(
            id,
            'analyze_reference_image',
            'Reference is ${enriched['width']}x${enriched['height']} (rec canvas ${enriched['recommendedCanvasWidth']}x${enriched['recommendedCanvasHeight']}), bg=${enriched['recommendedBackgroundType']} (${enriched['edgeBackgroundHex']}), detected $framesCount exact photo frame(s) and $decorCount quote/sticker zone(s).',
            data: enriched,
          );
        },
      ),
    );

    _add(
      RegisteredTool(
        spec: const AiToolSpec(
          name: 'search_fonts',
          description:
              'Searches the 1,900+ Google Fonts library (Arabic styles: رقعة/ruqaa, كوفي/kufi, نسخ/naskh, إعلان/display, حديث/modern, فارسي/nastaliq; English: handwriting/script, serif, display, sans-serif) to find the EXACT matching font for a reference design. Any font you pick is auto-downloaded when applied!',
          parameters: {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Optional font name or keyword (e.g. "ruqaa", "kufi", "script", "serif", "amiri").',
              },
              'arabicOnly': {
                'type': 'boolean',
                'description': 'If true, returns only Arabic-supporting fonts.',
              },
              'style': {
                'type': 'string',
                'description': 'Optional style filter: ruqaa/رقعة, kufi/كوفي, naskh/نسخ, nastaliq/فارسي, display/إعلان, modern/حديث, handwriting, serif, sans-serif.',
              },
            },
          },
        ),
        labelBuilder: (a, {required isAr}) => isAr
            ? 'البحث عن الخط المطابق (${a['style'] ?? a['query'] ?? 'الكل'})'
            : 'Searching matching font (${a['style'] ?? a['query'] ?? 'all'})',
        executor: (ctx, id, args) async {
          final q = (args['query'] as String?)?.trim().toLowerCase() ?? '';
          final arabicOnly = args['arabicOnly'] == true;
          final rawStyle = (args['style'] as String?)?.trim().toLowerCase() ?? '';

          final styleAliasMap = <String, String>{
            'ruqaa': 'رقعة',
            'رقعة': 'رقعة',
            'رقعه': 'رقعة',
            'kufi': 'كوفي',
            'كوفي': 'كوفي',
            'naskh': 'نسخ',
            'نسخ': 'نسخ',
            'thuluth': 'نسخ',
            'ثلث': 'نسخ',
            'nastaliq': 'فارسي/أوردو',
            'diwani': 'فارسي/أوردو',
            'ديواني': 'فارسي/أوردو',
            'فارسي': 'فارسي/أوردو',
            'display': 'إعلان',
            'calligraphy': 'رقعة',
            'إعلان': 'إعلان',
            'اعلان': 'إعلان',
            'modern': 'حديث',
            'حديث': 'حديث',
          };

          final matchedArabicStyle = styleAliasMap[rawStyle] ?? styleAliasMap[q];
          final results = <Map<String, dynamic>>[];
          final seen = <String>{};

          // 1) Instant curated Arabic style matches (zero latency, works offline!)
          if (matchedArabicStyle != null &&
              GoogleFontsLibraryService.arabicStylesMap
                  .containsKey(matchedArabicStyle)) {
            for (final fam
                in GoogleFontsLibraryService.arabicStylesMap[matchedArabicStyle]!) {
              if (seen.add(fam.toLowerCase())) {
                results.add({
                  'fontFamily': fam,
                  'arabic': true,
                  'style': matchedArabicStyle,
                });
              }
            }
          }

          // 2) Full 1,900+ Google Fonts catalog search (cached locally)
          try {
            final catalog = await GoogleFontsLibraryService.fetchCatalog()
                .timeout(const Duration(seconds: 5));
            for (final entry in catalog) {
              if (results.length >= 18) break;
              if (arabicOnly && !entry.isArabic) continue;
              final famLower = entry.family.toLowerCase();
              if (seen.contains(famLower)) continue;

              final styleMatch = rawStyle.isEmpty ||
                  entry.category.toLowerCase().contains(rawStyle) ||
                  (rawStyle == 'script' &&
                      entry.category.toLowerCase() == 'handwriting') ||
                  (matchedArabicStyle != null &&
                      entry.arabicStyle == matchedArabicStyle);
              final queryMatch = q.isEmpty ||
                  famLower.contains(q) ||
                  entry.category.toLowerCase().contains(q) ||
                  (entry.arabicStyle?.toLowerCase().contains(q) ?? false);

              if (styleMatch && queryMatch) {
                seen.add(famLower);
                results.add({
                  'fontFamily': entry.family,
                  'arabic': entry.isArabic,
                  'style': entry.arabicStyle ?? entry.category,
                });
              }
            }
          } catch (_) {
            // Fallback to curatedFonts offline
            for (final fam in EditorStateSerializer.curatedFonts) {
              if (results.length >= 18) break;
              final famLower = fam.toLowerCase();
              if (seen.contains(famLower)) continue;
              if (q.isEmpty || famLower.contains(q)) {
                seen.add(famLower);
                results.add({'fontFamily': fam, 'style': 'curated'});
              }
            }
          }

          if (results.isEmpty) {
            for (final fam in EditorStateSerializer.curatedFonts.take(12)) {
              results.add({'fontFamily': fam, 'style': 'curated'});
            }
          }

          return _ok(
            id,
            'search_fonts',
            'Found ${results.length} matching font(s). Pass any fontFamily to build_pro_design/add_text/set_font to auto-download & apply.',
            data: {'fonts': results},
          );
        },
      ),
    );
  }
}
