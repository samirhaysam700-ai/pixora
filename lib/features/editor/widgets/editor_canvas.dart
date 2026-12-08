import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/color_matrix_utils.dart';
import '../../filters/data/filter_presets.dart';
import '../../filters/providers/custom_filters_provider.dart';
import '../models/background_state.dart';
import '../models/editor_layer.dart';
import '../models/editor_state.dart';
import '../models/effect_state.dart';
import '../providers/editor_provider.dart';
import 'layer_renderer.dart';

/// Core interactive canvas for warda editor:
/// - Default crisp white artboard (fully customizable solid/gradient/image/transparent)
/// - Unclipped interactive selection overlay with 4 working corner resize handles,
///   360-degree rotation handle, and always-upright floating mini-bar (Edit / Duplicate / Delete)
/// - Zero gesture conflict between canvas zoom/pan and layer drag/scale/rotate
/// - Smart center alignment snap guides with haptic feedback + grid/rulers
/// - GPU GLSL fragment shader + 4x5 ColorFilter matrix pipeline
class EditorCanvas extends ConsumerStatefulWidget {
  final GlobalKey exportBoundaryKey;
  final VoidCallback? onEditSelectedText;

  const EditorCanvas({
    super.key,
    required this.exportBoundaryKey,
    this.onEditSelectedText,
  });

  @override
  ConsumerState<EditorCanvas> createState() => _EditorCanvasState();
}

class _EditorCanvasState extends ConsumerState<EditorCanvas> {
  final TransformationController _viewerController = TransformationController();
  final GlobalKey _artboardBoxKey = GlobalKey();
  ui.FragmentProgram? _shaderProgram;

  bool _snapCenterX = false;
  bool _snapCenterY = false;

  // Gesture scratch state for body drag / pinch-scale / rotate
  double _baseScale = 1.0;
  double _baseRotation = 0.0;
  Offset _baseLayerPos = const Offset(0.5, 0.5);
  Offset _startFocal = Offset.zero;

  // Gesture scratch state for corner resize & rotation handles
  double _handleStartDist = 1.0;
  double _handleStartScale = 1.0;
  double _handleStartAngle = 0.0;
  double _handleStartRotation = 0.0;
  Offset _layerGlobalCenter = Offset.zero;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/pixora_effects.frag');
      if (mounted) {
        setState(() => _shaderProgram = program);
      }
    } catch (_) {
      // Fallback painter handles effects gracefully
    }
  }

  @override
  void dispose() {
    _viewerController.dispose();
    super.dispose();
  }

  Offset _computeLayerGlobalCenter(EditorLayer layer, Size canvasSize) {
    final box = _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    return box.localToGlobal(
      Offset(layer.x * canvasSize.width, layer.y * canvasSize.height),
    );
  }

  List<double> _buildCombinedColorMatrix(EditorState state) {
    final customFilters = ref.watch(customFiltersProvider);
    var mat = state.adjustments.toColorMatrix();
    if (state.activeFilterId != 'original') {
      final f = FilterPresets.byId(state.activeFilterId, customFilters);
      mat = ColorMatrixUtils.multiply(f.matrixAt(state.filterIntensity), mat);
    }
    if (state.effects.duotoneEnabled) {
      mat = ColorMatrixUtils.multiply(
        ColorMatrixUtils.duotone(
          state.effects.duotoneDarkColor,
          state.effects.duotoneLightColor,
          state.effects.duotoneStrength,
        ),
        mat,
      );
    }
    return mat;
  }

  Future<void> _replaceSelectedImage(EditorLayer layer) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null) return;
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(imagePath: picked.path, fullResImagePath: picked.path),
          );
    } catch (_) {}
  }

  Size _layerBoxSize(EditorLayer layer, double scaleFactor, Size canvasSize) {
    double rawW;
    double rawH;
    if (layer.type == LayerType.text) {
      final lines = (layer.text ?? 'Text').split('\n');
      final maxChars = lines.fold<int>(4, (m, line) => math.max(m, line.length));
      rawW = math.max(120.0, maxChars * layer.fontSize * 0.56 + 24);
      rawH = math.max(54.0, lines.length * layer.fontSize * 1.45 + 16);
    } else if (layer.type == LayerType.sticker) {
      rawW = math.max(72.0, layer.fontSize * 1.45);
      rawH = math.max(72.0, layer.fontSize * 1.45);
    } else {
      rawW = layer.width;
      rawH = layer.height;
    }

    final w = (rawW * scaleFactor * layer.scale).clamp(58.0, canvasSize.width * 1.8);
    final h = (rawH * scaleFactor * layer.scale).clamp(48.0, canvasSize.height * 1.8);
    return Size(w, h);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final isDrawMode = state.activeTool == EditorTool.draw;
    final hasSelection = state.selectedLayerId != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = (constraints.maxWidth - 44).clamp(140.0, 560.0);
        final maxH = (constraints.maxHeight - 56).clamp(140.0, 680.0);
        final aspect = state.effectiveAspectRatio;

        double canvasW = maxW;
        double canvasH = canvasW / aspect;
        if (canvasH > maxH) {
          canvasH = maxH;
          canvasW = canvasH * aspect;
        }
        final canvasSize = Size(canvasW, canvasH);
        final scaleFactor = canvasW / 360.0;

        // Extra margin around the artboard so selection handles & mini-bar
        // stay 100% inside the hit-test area even near canvas edges!
        const double workspacePad = 64.0;
        final stageW = canvasW + workspacePad * 2;
        final stageH = canvasH + workspacePad * 2;

        final filterInfo = FilterPresets.byId(
          state.activeFilterId,
          ref.watch(customFiltersProvider),
        );
        final totalVignette = (state.adjustments.vignette +
                filterInfo.defaultVignette * state.filterIntensity)
            .clamp(0.0, 1.0);
        final totalGrain = (state.adjustments.grain +
                filterInfo.defaultGrain * state.filterIntensity)
            .clamp(0.0, 1.0);
        final totalBlurSigma = state.comparingOriginal
            ? 0.0
            : (state.adjustments.blur * 16.0 +
                (state.effects.blurType != BlurEffectType.none
                    ? state.effects.blurAmount * 18.0
                    : 0.0));

        final selectedLayer = state.selectedLayer;

        final Widget stage = SizedBox(
          width: stageW,
          height: stageH,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Tap anywhere on workspace margin to deselect
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (!isDrawMode) notifier.selectLayer(null);
                  },
                ),
              ),

              // 2. The Artboard itself (centered inside workspacePad)
              Positioned(
                left: workspacePad,
                top: workspacePad,
                width: canvasW,
                height: canvasH,
                child: Container(
                  key: _artboardBoxKey,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.50),
                        blurRadius: 26,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Checkerboard visible only when background is transparent
                      if (state.background.type == BackgroundType.transparent)
                        const CustomPaint(painter: CheckerboardPainter()),

                      // Exported RepaintBoundary (clean artboard without handles)
                      RepaintBoundary(
                        key: widget.exportBoundaryKey,
                        child: _buildTransformedArtboard(
                          state: state,
                          canvasSize: canvasSize,
                          scaleFactor: scaleFactor,
                          totalVignette: totalVignette,
                          totalGrain: totalGrain,
                          totalBlurSigma: totalBlurSigma,
                        ),
                      ),

                      // Freehand Draw input layer
                      if (isDrawMode)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (d) {
                            final norm = Offset(
                              (d.localPosition.dx / canvasW).clamp(0.0, 1.0),
                              (d.localPosition.dy / canvasH).clamp(0.0, 1.0),
                            );
                            notifier.startStroke(norm);
                          },
                          onPanUpdate: (d) {
                            final norm = Offset(
                              (d.localPosition.dx / canvasW).clamp(0.0, 1.0),
                              (d.localPosition.dy / canvasH).clamp(0.0, 1.0),
                            );
                            notifier.appendStrokePoint(norm);
                          },
                          onPanEnd: (_) => notifier.endStroke(),
                          child: const SizedBox.expand(),
                        ),

                      // Grid & rulers overlay
                      if (state.showGrid)
                        IgnorePointer(
                          child: CustomPaint(painter: _GridRulerPainter()),
                        ),

                      // Smart snap guides
                      if (_snapCenterX || _snapCenterY)
                        IgnorePointer(
                          child: CustomPaint(
                            painter: _SnapGuidesPainter(
                              centerX: _snapCenterX,
                              centerY: _snapCenterY,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // 3. Unselected layer tap targets (placed in stage coordinates)
              if (!isDrawMode)
                for (final layer in state.layers)
                  if (layer.visible && layer.id != state.selectedLayerId)
                    _buildUnselectedHitTarget(
                      layer: layer,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      pad: workspacePad,
                    ),

              // 4. Selected layer bounding box + ALL 4 working corner resize handles + working rotation handle
              if (!isDrawMode && selectedLayer != null && selectedLayer.visible)
                _buildSelectedLayerControls(
                  layer: selectedLayer,
                  canvasSize: canvasSize,
                  scaleFactor: scaleFactor,
                  pad: workspacePad,
                ),

              // 5. Always-upright Floating Mini-Bar (Edit / Duplicate / Delete)
              // Positioned cleanly outside rotation so buttons are ALWAYS upright & tappable!
              if (!isDrawMode && selectedLayer != null && selectedLayer.visible)
                _buildFloatingMiniBar(
                  layer: selectedLayer,
                  canvasSize: canvasSize,
                  scaleFactor: scaleFactor,
                  pad: workspacePad,
                  stageW: stageW,
                  stageH: stageH,
                ),
            ],
          ),
        );

        return InteractiveViewer(
          transformationController: _viewerController,
          panEnabled: !isDrawMode && !hasSelection,
          scaleEnabled: !isDrawMode && !hasSelection,
          minScale: 0.5,
          maxScale: 4.5,
          boundaryMargin: const EdgeInsets.all(120),
          onInteractionUpdate: (_) {
            final zoom = _viewerController.value.getMaxScaleOnAxis();
            notifier.setZoom(zoom);
          },
          child: Center(child: stage),
        );
      },
    );
  }

  Widget _buildUnselectedHitTarget({
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
    required double pad,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);
    final cx = pad + layer.x * canvasSize.width;
    final cy = pad + layer.y * canvasSize.height;

    return Positioned(
      left: cx - box.width / 2,
      top: cy - box.height / 2,
      width: box.width,
      height: box.height,
      child: Transform.rotate(
        angle: layer.rotation,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            notifier.selectLayer(layer.id);
          },
          onDoubleTap: () {
            notifier.selectLayer(layer.id);
            if (layer.type == LayerType.text) {
              widget.onEditSelectedText?.call();
            }
          },
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  Widget _buildSelectedLayerControls({
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
    required double pad,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);

    // Generous internal padding so ALL 4 corner handles + bottom rotate knob
    // live 100% INSIDE the widget's hit-testable rectangle!
    const double handlePadX = 22.0;
    const double handlePadTop = 22.0;
    const double handlePadBottom = 52.0;

    final totalW = box.width + handlePadX * 2;
    final totalH = box.height + handlePadTop + handlePadBottom;

    // Align the bounding box center (NOT totalH center) with (cx, cy)
    final cx = pad + layer.x * canvasSize.width;
    final cy = pad + layer.y * canvasSize.height;
    final boxCenterOffsetY = handlePadTop + box.height / 2;

    return Positioned(
      left: cx - totalW / 2,
      top: cy - boxCenterOffsetY,
      width: totalW,
      height: totalH,
      child: Transform.rotate(
        angle: layer.rotation,
        alignment: Alignment(
          0.0,
          ((boxCenterOffsetY / totalH) * 2.0) - 1.0,
        ),
        child: Stack(
          children: [
            // Inner body: drag to move + two-finger pinch to scale/rotate
            Positioned(
              left: handlePadX,
              top: handlePadTop,
              width: box.width,
              height: box.height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () {
                  if (layer.type == LayerType.text) {
                    widget.onEditSelectedText?.call();
                  }
                },
                onScaleStart: (details) {
                  if (layer.locked) return;
                  notifier.beginTransientEdit();
                  _baseScale = layer.scale;
                  _baseRotation = layer.rotation;
                  _baseLayerPos = Offset(layer.x, layer.y);
                  _startFocal = details.focalPoint;
                },
                onScaleUpdate: (details) {
                  if (layer.locked) return;
                  final delta = details.focalPoint - _startFocal;
                  double nx = (_baseLayerPos.dx + delta.dx / canvasSize.width)
                      .clamp(0.02, 0.98);
                  double ny = (_baseLayerPos.dy + delta.dy / canvasSize.height)
                      .clamp(0.02, 0.98);

                  bool snapX = false;
                  bool snapY = false;
                  if ((nx - 0.5).abs() < 0.022) {
                    nx = 0.5;
                    snapX = true;
                  }
                  if ((ny - 0.5).abs() < 0.022) {
                    ny = 0.5;
                    snapY = true;
                  }
                  if ((snapX && !_snapCenterX) || (snapY && !_snapCenterY)) {
                    HapticFeedback.selectionClick();
                  }
                  if (snapX != _snapCenterX || snapY != _snapCenterY) {
                    setState(() {
                      _snapCenterX = snapX;
                      _snapCenterY = snapY;
                    });
                  }

                  final nextScale = (_baseScale * details.scale).clamp(0.2, 5.0);
                  final nextRot = _baseRotation + details.rotation;

                  notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(
                      x: nx,
                      y: ny,
                      scale: nextScale,
                      rotation: nextRot,
                    ),
                    commit: false,
                  );
                },
                onScaleEnd: (_) {
                  if (layer.locked) return;
                  setState(() {
                    _snapCenterX = false;
                    _snapCenterY = false;
                  });
                  notifier.commitTransientEdit('Transform Layer');
                },
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: layer.locked
                          ? AppColors.proGold
                          : AppColors.primaryViolet,
                      width: 1.8,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            ),

            // ALL 4 WORKING CORNER RESIZE HANDLES
            if (!layer.locked) ...[
              // Top-Left
              Positioned(
                left: handlePadX - 18,
                top: handlePadTop - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              // Top-Right
              Positioned(
                right: handlePadX - 18,
                top: handlePadTop - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              // Bottom-Left
              Positioned(
                left: handlePadX - 18,
                top: handlePadTop + box.height - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              // Bottom-Right
              Positioned(
                right: handlePadX - 18,
                top: handlePadTop + box.height - 18,
                child: _buildCornerResizeHandle(layer, canvasSize, primary: true),
              ),

              // Connector stem to rotation knob
              Positioned(
                left: totalW / 2 - 1,
                top: handlePadTop + box.height,
                width: 2,
                height: 16,
                child: Container(color: AppColors.primaryViolet),
              ),

              // WORKING 360-DEGREE ROTATION HANDLE
              Positioned(
                left: totalW / 2 - 20,
                top: handlePadTop + box.height + 12,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (details) {
                    HapticFeedback.selectionClick();
                    notifier.beginTransientEdit();
                    _layerGlobalCenter = _computeLayerGlobalCenter(layer, canvasSize);
                    final v = details.globalPosition - _layerGlobalCenter;
                    _handleStartAngle = math.atan2(v.dy, v.dx);
                    _handleStartRotation = layer.rotation;
                  },
                  onPanUpdate: (details) {
                    final v = details.globalPosition - _layerGlobalCenter;
                    final currentAngle = math.atan2(v.dy, v.dx);
                    double nextRot =
                        _handleStartRotation + (currentAngle - _handleStartAngle);

                    // Subtle snap at 0°, 90°, 180°, -90°
                    const snapStep = math.pi / 2;
                    final nearest = (nextRot / snapStep).round() * snapStep;
                    if ((nextRot - nearest).abs() < 0.06) {
                      nextRot = nearest;
                    }

                    notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(rotation: nextRot),
                      commit: false,
                    );
                  },
                  onPanEnd: (_) => notifier.commitTransientEdit('Rotate Layer'),
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: AppColors.primaryGlow(opacity: 0.45, blur: 10),
                      ),
                      child: const Icon(
                        Icons.rotate_right_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCornerResizeHandle(
    EditorLayer layer,
    Size canvasSize, {
    bool primary = false,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (details) {
        HapticFeedback.selectionClick();
        notifier.beginTransientEdit();
        _layerGlobalCenter = _computeLayerGlobalCenter(layer, canvasSize);
        _handleStartDist = math.max(
          20.0,
          (details.globalPosition - _layerGlobalCenter).distance,
        );
        _handleStartScale = layer.scale;
      },
      onPanUpdate: (details) {
        final dist = math.max(
          14.0,
          (details.globalPosition - _layerGlobalCenter).distance,
        );
        final nextScale =
            (_handleStartScale * (dist / _handleStartDist)).clamp(0.2, 5.0);
        notifier.updateLayer(
          layer.id,
          (l) => l.copyWith(scale: nextScale),
          commit: false,
        );
      },
      onPanEnd: (_) => notifier.commitTransientEdit('Resize Layer'),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        child: Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            color: primary ? AppColors.primaryPink : Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.primaryViolet, width: 2.4),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 4,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingMiniBar({
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
    required double pad,
    required double stageW,
    required double stageH,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);
    final cx = pad + layer.x * canvasSize.width;
    final cy = pad + layer.y * canvasSize.height;

    // Place bar above the rotated layer, clamped cleanly inside the stage
    const double barW = 196.0;
    const double barH = 40.0;
    final halfExtent = math.max(box.width, box.height) / 2;
    final double left = (cx - barW / 2).clamp(6.0, math.max(6.0, stageW - barW - 6.0)).toDouble();
    final double top = (cy - halfExtent - barH - 14).clamp(4.0, math.max(4.0, stageH - barH - 4.0)).toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          height: barH,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: AppColors.darkElevated.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Colors.white24, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.42),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (layer.type == LayerType.text)
                _miniBarButton(
                  icon: Icons.edit_rounded,
                  tooltip: 'Edit',
                  color: AppColors.secondaryTeal,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onEditSelectedText?.call();
                  },
                ),
              if (layer.type == LayerType.image)
                _miniBarButton(
                  icon: Icons.photo_library_outlined,
                  tooltip: 'Replace',
                  color: AppColors.secondaryTeal,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _replaceSelectedImage(layer);
                  },
                ),
              _miniBarButton(
                icon: Icons.content_copy_rounded,
                tooltip: 'Duplicate',
                onTap: () {
                  HapticFeedback.lightImpact();
                  notifier.duplicateLayer(layer.id);
                },
              ),
              _miniBarButton(
                icon: layer.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                tooltip: 'Lock',
                color: layer.locked ? AppColors.proGold : Colors.white,
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(locked: !l.locked),
                  );
                },
              ),
              _miniBarButton(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete',
                color: AppColors.danger,
                onTap: () {
                  HapticFeedback.mediumImpact();
                  notifier.deleteLayer(layer.id);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniBarButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color color = Colors.white,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 38,
          height: 36,
          child: Icon(icon, size: 19, color: color),
        ),
      ),
    );
  }

  Widget _buildTransformedArtboard({
    required EditorState state,
    required Size canvasSize,
    required double scaleFactor,
    required double totalVignette,
    required double totalGrain,
    required double totalBlurSigma,
  }) {
    final matrix = state.comparingOriginal
        ? ColorMatrixUtils.identity()
        : _buildCombinedColorMatrix(state);

    Widget content = Stack(
      fit: StackFit.expand,
      children: [
        _buildBackground(state.background),
        if (state.baseImagePath != null && File(state.baseImagePath!).existsSync())
          _buildBasePhoto(state),
        for (final layer in state.layers)
          if (layer.visible)
            Positioned(
              left: layer.x * canvasSize.width,
              top: layer.y * canvasSize.height,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..rotateZ(layer.rotation)
                    ..scale(layer.scale),
                  child: LayerContentWidget(
                    layer: layer,
                    canvasScale: scaleFactor,
                  ),
                ),
              ),
            ),
        if (state.strokes.isNotEmpty)
          IgnorePointer(
            child: CustomPaint(
              painter: DrawingStrokesPainter(state.strokes),
            ),
          ),
        if (!state.comparingOriginal)
          IgnorePointer(
            child: CustomPaint(
              painter: EffectsOverlayPainter(
                vignette: totalVignette,
                grain: totalGrain,
                effects: state.effects,
                shaderProgram: _shaderProgram,
              ),
            ),
          ),
      ],
    );

    if (totalBlurSigma > 0.1) {
      final sigmaX = state.effects.blurType == BlurEffectType.motion
          ? totalBlurSigma * 1.8
          : totalBlurSigma;
      final sigmaY = state.effects.blurType == BlurEffectType.motion
          ? totalBlurSigma * 0.25
          : totalBlurSigma;
      content = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigmaX, sigmaY: sigmaY),
        child: content,
      );
    }

    content = ColorFiltered(
      colorFilter: ColorFilter.matrix(matrix),
      child: content,
    );

    final crop = state.crop;
    if (crop.flipHorizontal ||
        crop.flipVertical ||
        crop.straightenDegrees != 0 ||
        crop.perspectiveX != 0 ||
        crop.perspectiveY != 0) {
      final m = Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..rotateX(crop.perspectiveY)
        ..rotateY(crop.perspectiveX)
        ..rotateZ(crop.straightenDegrees * math.pi / 180.0)
        ..scale(
          crop.flipHorizontal ? -1.0 : 1.0,
          crop.flipVertical ? -1.0 : 1.0,
        );
      content = Transform(
        alignment: Alignment.center,
        transform: m,
        child: content,
      );
    }

    return content;
  }

  Widget _buildBackground(BackgroundState bg) {
    switch (bg.type) {
      case BackgroundType.transparent:
        return const SizedBox.shrink();
      case BackgroundType.solid:
        return Container(color: Color(bg.solidColor));
      case BackgroundType.gradient:
        final colors = bg.gradientColors.length >= 2
            ? bg.gradientColors.map(Color.new).toList()
            : const [AppColors.primaryViolet, AppColors.primaryPink];
        final rad = bg.gradientAngle * math.pi / 180.0;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: colors,
              begin: Alignment(-math.cos(rad), -math.sin(rad)),
              end: Alignment(math.cos(rad), math.sin(rad)),
            ),
          ),
        );
      case BackgroundType.image:
        if (bg.imagePath != null && File(bg.imagePath!).existsSync()) {
          return Image.file(File(bg.imagePath!), fit: BoxFit.cover);
        }
        return Container(color: Color(bg.solidColor));
      case BackgroundType.blur:
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: bg.gradientColors.map(Color.new).toList(),
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(
              sigmaX: bg.blurSigma,
              sigmaY: bg.blurSigma,
            ),
            child: Container(color: Colors.black.withValues(alpha: 0.12)),
          ),
        );
    }
  }

  Widget _buildBasePhoto(EditorState state) {
    Widget photo = Image.file(
      File(state.baseImagePath!),
      fit: BoxFit.cover,
    );

    if (state.background.foregroundCutoutActive) {
      photo = ShaderMask(
        shaderCallback: (bounds) => const RadialGradient(
          radius: 0.56,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.72, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: photo,
      );
    }

    if (state.effects.mirrorHorizontal) {
      return Row(
        children: [
          Expanded(child: ClipRect(child: photo)),
          Expanded(
            child: ClipRect(
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(-1, 1, 1),
                child: photo,
              ),
            ),
          ),
        ],
      );
    }
    if (state.effects.mirrorVertical) {
      return Column(
        children: [
          Expanded(child: ClipRect(child: photo)),
          Expanded(
            child: ClipRect(
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(1, -1, 1),
                child: photo,
              ),
            ),
          ),
        ],
      );
    }
    return photo;
  }
}

class _GridRulerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFF7C5CFF).withValues(alpha: 0.35)
      ..strokeWidth = 0.9;

    for (int i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final tickPaint = Paint()
      ..color = AppColors.secondaryTeal.withValues(alpha: 0.65)
      ..strokeWidth = 1.1;
    for (double x = 0; x < size.width; x += 24) {
      canvas.drawLine(Offset(x, 0), Offset(x, 5), tickPaint);
    }
    for (double y = 0; y < size.height; y += 24) {
      canvas.drawLine(Offset(0, y), Offset(5, y), tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SnapGuidesPainter extends CustomPainter {
  final bool centerX;
  final bool centerY;
  const _SnapGuidesPainter({required this.centerX, required this.centerY});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = AppColors.secondaryTeal
      ..strokeWidth = 1.5;
    if (centerX) {
      canvas.drawLine(
        Offset(size.width / 2, 0),
        Offset(size.width / 2, size.height),
        p,
      );
    }
    if (centerY) {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SnapGuidesPainter oldDelegate) =>
      oldDelegate.centerX != centerX || oldDelegate.centerY != centerY;
}
