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
import '../../filters/data/filter_presets.dart';
import '../../templates/data/sample_templates.dart';
import '../models/ai_models.dart';
import '../providers/ai_provider.dart';
import 'editor_state_serializer.dart';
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

  const ToolExecutionContext({
    required this.editor,
    this.hooks = const EditorToolHooks(),
    this.isAr = false,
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

class RegisteredTool {
  final AiToolSpec spec;
  final bool isDestructive;
  final ToolLabelBuilder labelBuilder;
  final ToolExecutor executor;

  const RegisteredTool({
    required this.spec,
    this.isDestructive = false,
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

  ToolRegistry() {
    _registerAll();
  }

  List<AiToolSpec> get specs => _tools.values.map((t) => t.spec).toList();

  RegisteredTool? find(String name) => _tools[name];

  bool isDestructive(String name) => _tools[name]?.isDestructive ?? false;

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
              'Adds a new text layer at normalized canvas coordinates (x, y in 0..1; 0.5, 0.15 is top center).',
          parameters: {
            'type': 'object',
            'properties': {
              'text': {'type': 'string', 'minLength': 1},
              'x': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'y': {'type': 'number', 'minimum': 0.02, 'maximum': 0.98},
              'fontFamily': {'type': 'string'},
              'fontSize': {'type': 'number', 'minimum': 8, 'maximum': 240},
              'fontWeight': {'type': 'integer', 'minimum': 300, 'maximum': 900},
              'color': {'type': 'string', 'format': 'hex-color'},
              'hasShadow': {'type': 'boolean'},
              'strokeColor': {'type': 'string', 'format': 'hex-color'},
              'strokeWidth': {'type': 'number', 'minimum': 0, 'maximum': 16},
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
          final color = ToolValidator.parseHexColor(args['color']) ?? 0xFFFFFFFF;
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
          ctx.editor.updateLayer(
            layer.id,
            (l) => l.copyWith(
              color: color,
              x: (args['x'] as num?)?.toDouble() ?? l.x,
              y: (args['y'] as num?)?.toDouble() ?? l.y,
              fontSize: (args['fontSize'] as num?)?.toDouble() ?? l.fontSize,
              fontWeight: (args['fontWeight'] as num?)?.toInt() ?? l.fontWeight,
              hasShadow: (args['hasShadow'] as bool?) ?? l.hasShadow,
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
              'width': {'type': 'number', 'minimum': 20, 'maximum': 600},
              'height': {'type': 'number', 'minimum': 20, 'maximum': 600},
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
          ctx.editor.updateLayer(
            layer.id,
            (l) => l.copyWith(
              x: (args['x'] as num?)?.toDouble() ?? l.x,
              y: (args['y'] as num?)?.toDouble() ?? l.y,
              width: (args['width'] as num?)?.toDouble() ?? l.width,
              height: (args['height'] as num?)?.toDouble() ?? l.height,
              color: ToolValidator.parseHexColor(args['color']) ?? l.color,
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
          description: 'Resizes a layer by width, height, and/or scale factor.',
          parameters: {
            'type': 'object',
            'properties': {
              'layerId': {'type': 'string'},
              'width': {'type': 'number', 'minimum': 16, 'maximum': 800},
              'height': {'type': 'number', 'minimum': 16, 'maximum': 800},
              'scale': {'type': 'number', 'minimum': 0.1, 'maximum': 5.0},
            },
          },
        ),
        labelBuilder: (_, {required isAr}) =>
            isAr ? 'تغيير حجم طبقة' : 'Resize layer',
        executor: (ctx, id, args) async {
          final target = _resolveTargetLayer(ctx, args);
          if (target == null) return _err(id, 'resize', 'No layer selected or specified.');
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              width: (args['width'] as num?)?.toDouble() ?? l.width,
              height: (args['height'] as num?)?.toDouble() ?? l.height,
              scale: (args['scale'] as num?)?.toDouble() ?? l.scale,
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
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              fontFamily: args['fontFamily'] as String,
              fontWeight: (args['fontWeight'] as num?)?.toInt() ?? l.fontWeight,
              italic: (args['italic'] as bool?) ?? l.italic,
              underline: (args['underline'] as bool?) ?? l.underline,
            ),
            commit: true,
          );
          return _ok(id, 'set_font', 'Set font to ${args['fontFamily']}.');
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
          final col = args['effectColor'] != null
              ? ToolValidator.parseHexColor(args['effectColor'])
              : target.effectColor;
          ctx.editor.updateLayer(
            target.id,
            (l) => l.copyWith(
              hasShadow: en,
              hasGlow: glow,
              effectColor: col,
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
          final matched = FilterPresets.all.where((f) {
            return f.id.toLowerCase() == query ||
                f.name.toLowerCase() == query ||
                f.name.toLowerCase().contains(query) ||
                f.id.toLowerCase().contains(query);
          }).toList();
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
  }
}
