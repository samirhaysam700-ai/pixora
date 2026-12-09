import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/color_matrix_utils.dart';
import '../../../core/utils/image_helper.dart';
import '../../filters/data/filter_presets.dart';
import '../../filters/providers/custom_filters_provider.dart';
import '../models/background_state.dart';
import '../models/editor_layer.dart';
import '../models/editor_state.dart';
import '../models/effect_state.dart';
import '../providers/editor_provider.dart';
import 'layer_renderer.dart';

/// Core interactive canvas for warda editor:
/// - Default pure-white artboard with instant background customization
/// - Multi-selection (toggle multi-select or long-press any layer to add/remove)
/// - Canva-style Remote Move Handle (drag from a distance without covering the element)
/// - Smart flexible & draggable floating mini-bar (auto-docks away from design + draggable!)
/// - Full Magnetic Edge & Center Snapping (Left, Right, Top, Bottom edges + Center X/Y with haptic tick!)
/// - Canva-style double-tap Inner Photo Crop with uncropped ghost overflow preview
/// - 4 corner proportional scale handles + 4 anchored edge handles + 360° rotation handle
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

  // Magnetic snap guide flags
  bool _snapCenterX = false;
  bool _snapCenterY = false;
  bool _snapLeftEdge = false;
  bool _snapRightEdge = false;
  bool _snapTopEdge = false;
  bool _snapBottomEdge = false;

  // Draggable mini-bar manual offset (resets cleanly when selection changes)
  String? _miniBarLayerId;
  Offset _miniBarDragOffset = Offset.zero;

  // Body / remote move drag scratch
  Offset _baseLayerPos = const Offset(0.5, 0.5);
  Map<String, Offset> _multiBasePositions = const {};
  Offset _startFocal = Offset.zero;

  // Inner crop drag/pinch scratch
  double _innerBaseScale = 1.0;
  Offset _innerBaseOffset = Offset.zero;

  // Handle resize/rotate scratch + live floating dimension tooltip state
  bool _isResizingHandle = false;
  bool _isRotatingHandle = false;
  double _handleStartDist = 1.0;
  double _handleStartScale = 1.0;
  double _handleStartAngle = 0.0;
  double _handleStartRotation = 0.0;
  double _edgeStartWidth = 200.0;
  double _edgeStartHeight = 200.0;
  double _edgeStartX = 0.5;
  double _edgeStartY = 0.5;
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
    } catch (_) {}
  }

  @override
  void dispose() {
    _viewerController.dispose();
    super.dispose();
  }

  void _clearSnapGuides() {
    if (_snapCenterX ||
        _snapCenterY ||
        _snapLeftEdge ||
        _snapRightEdge ||
        _snapTopEdge ||
        _snapBottomEdge) {
      setState(() {
        _snapCenterX = false;
        _snapCenterY = false;
        _snapLeftEdge = false;
        _snapRightEdge = false;
        _snapTopEdge = false;
        _snapBottomEdge = false;
      });
    }
  }

  /// Magnetic Edge & Center Snapping with crisp haptic tick.
  Offset _applyMagneticSnap({
    required double rawX,
    required double rawY,
    required Size boxSize,
    required Size canvasSize,
  }) {
    const double threshold = 0.011;
    final halfW = (boxSize.width / 2.0) / math.max(1.0, canvasSize.width);
    final halfH = (boxSize.height / 2.0) / math.max(1.0, canvasSize.height);

    double nx = rawX.clamp(0.02, 0.98);
    double ny = rawY.clamp(0.02, 0.98);

    bool sLeft = false;
    bool sRight = false;
    bool sCenterX = false;
    bool sTop = false;
    bool sBottom = false;
    bool sCenterY = false;

    // Horizontal magnets: Left edge, Right edge, Center X
    if ((nx - halfW).abs() < threshold) {
      nx = halfW.clamp(0.02, 0.98);
      sLeft = true;
    } else if (((nx + halfW) - 1.0).abs() < threshold) {
      nx = (1.0 - halfW).clamp(0.02, 0.98);
      sRight = true;
    } else if ((nx - 0.5).abs() < threshold) {
      nx = 0.5;
      sCenterX = true;
    }

    // Vertical magnets: Top edge, Bottom edge, Center Y
    if ((ny - halfH).abs() < threshold) {
      ny = halfH.clamp(0.02, 0.98);
      sTop = true;
    } else if (((ny + halfH) - 1.0).abs() < threshold) {
      ny = (1.0 - halfH).clamp(0.02, 0.98);
      sBottom = true;
    } else if ((ny - 0.5).abs() < threshold) {
      ny = 0.5;
      sCenterY = true;
    }

    final newlySnapped = (sLeft && !_snapLeftEdge) ||
        (sRight && !_snapRightEdge) ||
        (sCenterX && !_snapCenterX) ||
        (sTop && !_snapTopEdge) ||
        (sBottom && !_snapBottomEdge) ||
        (sCenterY && !_snapCenterY);

    if (newlySnapped) {
      HapticFeedback.selectionClick();
    }

    if (sLeft != _snapLeftEdge ||
        sRight != _snapRightEdge ||
        sCenterX != _snapCenterX ||
        sTop != _snapTopEdge ||
        sBottom != _snapBottomEdge ||
        sCenterY != _snapCenterY) {
      setState(() {
        _snapLeftEdge = sLeft;
        _snapRightEdge = sRight;
        _snapCenterX = sCenterX;
        _snapTopEdge = sTop;
        _snapBottomEdge = sBottom;
        _snapCenterY = sCenterY;
      });
    }

    return Offset(nx, ny);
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

  Future<void> _pickPhotoIntoLayer(EditorLayer layer) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null) return;
      final ratio = await ImageHelper.readAspectRatio(picked.path);
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(
              imagePath: picked.path,
              fullResImagePath: picked.path,
              imageAspectRatio: ratio,
              imageScale: 1.0,
              imageOffsetX: 0.0,
              imageOffsetY: 0.0,
            ),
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

    final w = (rawW * scaleFactor * layer.scale).clamp(24.0, canvasSize.width * 2.5);
    final h = (rawH * scaleFactor * layer.scale).clamp(24.0, canvasSize.height * 2.5);
    return Size(w, h);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final isDrawMode = state.activeTool == EditorTool.draw;
    final isInnerCropActive = state.innerCropLayerId != null;

    if (_miniBarLayerId != state.selectedLayerId) {
      _miniBarLayerId = state.selectedLayerId;
      _miniBarDragOffset = Offset.zero;
    }

    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            const double workspacePad = 24.0;
            const double workspacePadY = 44.0;
            final maxW = (constraints.maxWidth - workspacePad * 2)
                .clamp(140.0, 560.0);
            final maxH = (constraints.maxHeight - workspacePadY * 2)
                .clamp(140.0, 680.0);
            final aspect = state.effectiveAspectRatio;

            double canvasW = maxW;
            double canvasH = canvasW / aspect;
            if (canvasH > maxH) {
              canvasH = maxH;
              canvasW = canvasH * aspect;
            }
            final canvasSize = Size(canvasW, canvasH);
            final scaleFactor = canvasW / 360.0;

            final stageW = canvasW + workspacePad * 2;
            final stageH = canvasH + workspacePadY * 2;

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
            final hasAnySnap = _snapCenterX ||
                _snapCenterY ||
                _snapLeftEdge ||
                _snapRightEdge ||
                _snapTopEdge ||
                _snapBottomEdge;

            final Widget stage = SizedBox(
              width: stageW,
              height: stageH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 1. Workspace margin tap -> deselect or exit inner crop
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () {
                        if (isInnerCropActive) {
                          notifier.exitInnerCrop();
                        } else if (!isDrawMode) {
                          notifier.selectLayer(null);
                        }
                      },
                    ),
                  ),

                  // 2. Artboard
                  Positioned(
                    left: workspacePad,
                    top: workspacePadY,
                    width: canvasW,
                    height: canvasH,
                    child: Container(
                      key: _artboardBoxKey,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.07),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                            blurRadius: isDark ? 24 : 18,
                            offset: Offset(0, isDark ? 10 : 6),
                          ),
                        ],
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (state.background.type == BackgroundType.transparent)
                            const CustomPaint(painter: CheckerboardPainter()),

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

                          // Tap ANY empty area inside the white artboard -> deselect immediately!
                          if (!isDrawMode)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: () {
                                  if (isInnerCropActive) {
                                    notifier.exitInnerCrop();
                                  } else if (state.selectedLayerId != null) {
                                    notifier.selectLayer(null);
                                  }
                                },
                              ),
                            ),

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

                          if (state.showGrid)
                            IgnorePointer(
                              child: CustomPaint(painter: _GridRulerPainter()),
                            ),

                          // Magnetic Edge + Center snap guides
                          if (hasAnySnap)
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _MagneticSnapGuidesPainter(
                                  centerX: _snapCenterX,
                                  centerY: _snapCenterY,
                                  leftEdge: _snapLeftEdge,
                                  rightEdge: _snapRightEdge,
                                  topEdge: _snapTopEdge,
                                  bottomEdge: _snapBottomEdge,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // 3. Other layer tap targets (plus teal outline for multi-selected siblings!)
                  if (!isDrawMode)
                    for (final layer in state.layers)
                      if (layer.visible && layer.id != state.selectedLayerId)
                        _buildOtherLayerTarget(
                          layer: layer,
                          isMultiSelected: state.selectedLayerIds.contains(layer.id),
                          multiSelectMode: state.multiSelectMode,
                          canvasSize: canvasSize,
                          scaleFactor: scaleFactor,
                          padX: workspacePad,
                          padY: workspacePadY,
                        ),

                  // 4. Primary Selected Layer controls (corners + edges + rotate + remote move handle!)
                  if (!isDrawMode && selectedLayer != null && selectedLayer.visible)
                    _buildSelectedLayerControls(
                      state: state,
                      layer: selectedLayer,
                      isInnerCrop: state.innerCropLayerId == selectedLayer.id,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      padX: workspacePad,
                      padY: workspacePadY,
                    ),

                  // 5. Flexible, Smart-Positioned, Draggable Floating Mini-Bar
                  if (!isDrawMode &&
                      selectedLayer != null &&
                      selectedLayer.visible &&
                      state.innerCropLayerId != selectedLayer.id &&
                      !_isResizingHandle &&
                      !_isRotatingHandle)
                    _buildFlexibleMiniBar(
                      state: state,
                      layer: selectedLayer,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      padX: workspacePad,
                      padY: workspacePadY,
                      stageW: stageW,
                      stageH: stageH,
                    ),

                  // 6. Live Floating Real Dimensions / Angle Tooltip while Resizing or Rotating!
                  if (!isDrawMode &&
                      selectedLayer != null &&
                      selectedLayer.visible &&
                      (_isResizingHandle || _isRotatingHandle))
                    _buildFloatingDimensionsPill(
                      s: s,
                      state: state,
                      layer: selectedLayer,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      padX: workspacePad,
                      padY: workspacePadY,
                      stageW: stageW,
                      stageH: stageH,
                    ),
                ],
              ),
            );

            return InteractiveViewer(
              transformationController: _viewerController,
              panEnabled: !isDrawMode && !isInnerCropActive,
              scaleEnabled: !isDrawMode && !isInnerCropActive,
              minScale: 0.5,
              maxScale: 4.5,
              boundaryMargin: const EdgeInsets.all(140),
              onInteractionUpdate: (_) {
                final zoom = _viewerController.value.getMaxScaleOnAxis();
                notifier.setZoom(zoom);
              },
              child: Center(child: stage),
            );
          },
        ),

        // Multi-Select Active Banner (shows count + quick Group / Done)
        if (state.multiSelectMode && !isInnerCropActive)
          Positioned(
            top: 8,
            left: 14,
            right: 14,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark).withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: AppColors.primaryViolet, width: 1.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.checklist_rounded,
                        size: 16, color: AppColors.primaryViolet),
                    const SizedBox(width: 6),
                    Text(
                      s.isAr
                          ? 'تحديد متعدد (${state.selectedCount}) — اضغط على عناصر أخرى'
                          : 'Multi-Select (${state.selectedCount}) — Tap more items',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.toggleMultiSelectMode();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          s.done,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Floating Zoom Indicator & 1-Tap Reset Pill (shown whenever zoomed != 100%)
        if ((state.canvasZoom - 1.0).abs() > 0.05)
          Positioned(
            bottom: 12,
            left: 14,
            child: GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                _viewerController.value = Matrix4.identity();
                notifier.setZoom(1.0);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: AppColors.borderSubtle(isDark)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.zoom_out_map_rounded,
                        size: 14, color: AppColors.primaryViolet),
                    const SizedBox(width: 5),
                    Text(
                      '${(state.canvasZoom * 100).round()}%',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Inner Photo Crop Banner
        if (isInnerCropActive)
          Positioned(
            top: 8,
            left: 14,
            right: 14,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark).withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: AppColors.secondaryTeal, width: 1.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.crop_rounded,
                        size: 16, color: AppColors.secondaryTeal),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        s.innerCropBanner,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.exitInnerCrop();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          s.done,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOtherLayerTarget({
    required EditorLayer layer,
    required bool isMultiSelected,
    required bool multiSelectMode,
    required Size canvasSize,
    required double scaleFactor,
    required double padX,
    required double padY,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);
    final cx = padX + layer.x * canvasSize.width;
    final cy = padY + layer.y * canvasSize.height;

    return Positioned(
      key: ValueKey('target_${layer.id}'),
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
            if (multiSelectMode) {
              notifier.toggleLayerInSelection(layer.id);
              return;
            }
            notifier.selectLayer(layer.id);
            if (layer.type == LayerType.image && layer.imagePath == null) {
              _pickPhotoIntoLayer(layer);
            }
          },
          onLongPress: () {
            // Long-press any other element to multi-select it immediately!
            HapticFeedback.mediumImpact();
            notifier.toggleLayerInSelection(layer.id);
          },
          onDoubleTap: () {
            notifier.selectLayer(layer.id);
            if (layer.type == LayerType.text) {
              widget.onEditSelectedText?.call();
            } else if (layer.type == LayerType.image) {
              if (layer.imagePath == null) {
                _pickPhotoIntoLayer(layer);
              } else {
                HapticFeedback.mediumImpact();
                notifier.enterInnerCrop(layer.id);
              }
            }
          },
          child: isMultiSelected
              ? Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: AppColors.secondaryTeal,
                      width: 2.2,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Container(
                      margin: const EdgeInsets.all(4),
                      width: 18,
                      height: 18,
                      decoration: const BoxDecoration(
                        color: AppColors.secondaryTeal,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.check_rounded,
                          size: 13, color: Colors.black),
                    ),
                  ),
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }

  Widget _buildSelectedLayerControls({
    required EditorState state,
    required EditorLayer layer,
    required bool isInnerCrop,
    required Size canvasSize,
    required double scaleFactor,
    required double padX,
    required double padY,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);

    const double handlePadX = 28.0;
    const double handlePadTop = 24.0;
    const double handlePadBottom = 60.0;

    final totalW = math.max(box.width + handlePadX * 2, 112.0);
    final totalH = box.height + handlePadTop + handlePadBottom;
    final boxLeftInTotal = (totalW - box.width) / 2.0;

    final cx = padX + layer.x * canvasSize.width;
    final cy = padY + layer.y * canvasSize.height;
    final boxCenterOffsetY = handlePadTop + box.height / 2;

    final supportsEdgeResize =
        !isInnerCrop && (layer.type == LayerType.image || layer.type == LayerType.shape);
    final isMulti = state.selectedCount > 1;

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
            // Inner body: Canva Inner Crop OR Normal Move/Pinch (supports multi-select!)
            Positioned(
              left: boxLeftInTotal,
              top: handlePadTop,
              width: box.width,
              height: box.height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!isInnerCrop &&
                      layer.type == LayerType.image &&
                      layer.imagePath == null) {
                    _pickPhotoIntoLayer(layer);
                  }
                },
                onDoubleTap: () {
                  if (layer.type == LayerType.text) {
                    widget.onEditSelectedText?.call();
                  } else if (layer.type == LayerType.image) {
                    if (layer.imagePath == null) {
                      _pickPhotoIntoLayer(layer);
                    } else if (isInnerCrop) {
                      notifier.exitInnerCrop();
                    } else {
                      HapticFeedback.mediumImpact();
                      notifier.enterInnerCrop(layer.id);
                    }
                  }
                },
                // In normal mode use onPan (1-finger only!) so 2-finger pinch-zoom
                // ALWAYS zooms the entire canvas smoothly even while an element is selected!
                onPanStart: isInnerCrop
                    ? null
                    : (details) {
                        if (layer.locked) return;
                        notifier.beginTransientEdit();
                        _startFocal = details.globalPosition;
                        _baseLayerPos = Offset(layer.x, layer.y);
                        _multiBasePositions = {
                          for (final l in state.layers)
                            if (state.effectiveSelectedIds.contains(l.id))
                              l.id: Offset(l.x, l.y),
                        };
                      },
                onPanUpdate: isInnerCrop
                    ? null
                    : (details) {
                        if (layer.locked) return;
                        final zoom = _viewerController.value
                            .getMaxScaleOnAxis()
                            .clamp(0.4, 5.0);
                        final delta = (details.globalPosition - _startFocal) / zoom;
                        final snapped = _applyMagneticSnap(
                          rawX: _baseLayerPos.dx + delta.dx / canvasSize.width,
                          rawY: _baseLayerPos.dy + delta.dy / canvasSize.height,
                          boxSize: box,
                          canvasSize: canvasSize,
                        );
                        if (isMulti) {
                          notifier.moveSelectedLayersBy(
                            snapped.dx - _baseLayerPos.dx,
                            snapped.dy - _baseLayerPos.dy,
                            basePositions: _multiBasePositions,
                            commit: false,
                          );
                        } else {
                          notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(x: snapped.dx, y: snapped.dy),
                            commit: false,
                          );
                        }
                      },
                onPanEnd: isInnerCrop
                    ? null
                    : (_) {
                        if (layer.locked) return;
                        _clearSnapGuides();
                        notifier.commitTransientEdit('Move Layer');
                      },
                onScaleStart: isInnerCrop
                    ? (details) {
                        if (layer.locked) return;
                        notifier.beginTransientEdit();
                        _startFocal = details.focalPoint;
                        _innerBaseScale = layer.imageScale;
                        _innerBaseOffset =
                            Offset(layer.imageOffsetX, layer.imageOffsetY);
                      }
                    : null,
                onScaleUpdate: isInnerCrop
                    ? (details) {
                        if (layer.locked) return;
                        final delta = details.focalPoint - _startFocal;
                        final cosA = math.cos(-layer.rotation);
                        final sinA = math.sin(-layer.rotation);
                        final localDx = delta.dx * cosA - delta.dy * sinA;
                        final localDy = delta.dx * sinA + delta.dy * cosA;

                        final nextScale =
                            (_innerBaseScale * details.scale).clamp(1.0, 5.0);
                        final geom = computeCanvaPhotoGeometry(
                          frameWidth: box.width,
                          frameHeight: box.height,
                          photoAspect: resolvedPhotoAspect(
                            layer.imagePath,
                            layer.imageAspectRatio,
                          ),
                          imageScale: nextScale,
                          imageOffsetX: _innerBaseOffset.dx + localDx / box.width,
                          imageOffsetY: _innerBaseOffset.dy + localDy / box.height,
                        );
                        final nextOx = box.width > 0 ? (geom.dx / box.width) : 0.0;
                        final nextOy = box.height > 0 ? (geom.dy / box.height) : 0.0;

                        notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(
                            imageScale: nextScale,
                            imageOffsetX: nextOx,
                            imageOffsetY: nextOy,
                          ),
                          commit: false,
                        );
                      }
                    : null,
                onScaleEnd: isInnerCrop
                    ? (_) {
                        if (layer.locked) return;
                        notifier.commitTransientEdit('Inner Photo Crop');
                      }
                    : null,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (isInnerCrop && layer.type == LayerType.image)
                      CanvaPhotoGhostPreview(
                        layer: layer,
                        frameWidth: box.width,
                        frameHeight: box.height,
                      ),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: isInnerCrop
                              ? AppColors.secondaryTeal
                              : layer.locked
                                  ? AppColors.proGold
                                  : AppColors.primaryViolet,
                          width: isInnerCrop ? 2.6 : 1.8,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: isInnerCrop
                          ? CustomPaint(painter: _InnerCropGridPainter())
                          : null,
                    ),
                  ],
                ),
              ),
            ),

            // 4 CORNER HANDLES + 4 ANCHORED EDGE HANDLES + ROTATE & REMOTE MOVE HANDLES
            if (!layer.locked && !isInnerCrop) ...[
              // Corner Handles
              Positioned(
                left: boxLeftInTotal - 18,
                top: handlePadTop - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              Positioned(
                left: boxLeftInTotal + box.width - 18,
                top: handlePadTop - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              Positioned(
                left: boxLeftInTotal - 18,
                top: handlePadTop + box.height - 18,
                child: _buildCornerResizeHandle(layer, canvasSize),
              ),
              Positioned(
                left: boxLeftInTotal + box.width - 18,
                top: handlePadTop + box.height - 18,
                child: _buildCornerResizeHandle(layer, canvasSize, primary: true),
              ),

              // Anchored Edge Handles
              if (supportsEdgeResize && box.width > 74 && box.height > 74) ...[
                Positioned(
                  left: boxLeftInTotal + box.width - 14,
                  top: handlePadTop + box.height / 2 - 18,
                  child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                      horizontal: true, sign: 1),
                ),
                Positioned(
                  left: boxLeftInTotal - 14,
                  top: handlePadTop + box.height / 2 - 18,
                  child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                      horizontal: true, sign: -1),
                ),
                Positioned(
                  left: boxLeftInTotal + box.width / 2 - 18,
                  top: handlePadTop + box.height - 14,
                  child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                      horizontal: false, sign: 1),
                ),
                Positioned(
                  left: boxLeftInTotal + box.width / 2 - 18,
                  top: handlePadTop - 14,
                  child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                      horizontal: false, sign: -1),
                ),
              ],

              // ---- CANVA-STYLE BOTTOM HANDLES: ROTATE (↻) + REMOTE MOVE (✥) ----
              Positioned(
                left: totalW / 2 - 46,
                top: handlePadTop + box.height + 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Rotate Handle
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (details) {
                        HapticFeedback.selectionClick();
                        notifier.beginTransientEdit();
                        setState(() => _isRotatingHandle = true);
                        _layerGlobalCenter =
                            _computeLayerGlobalCenter(layer, canvasSize);
                        final v = details.globalPosition - _layerGlobalCenter;
                        _handleStartAngle = math.atan2(v.dy, v.dx);
                        _handleStartRotation = layer.rotation;
                      },
                      onPanUpdate: (details) {
                        final v = details.globalPosition - _layerGlobalCenter;
                        final currentAngle = math.atan2(v.dy, v.dx);
                        double nextRot =
                            _handleStartRotation + (currentAngle - _handleStartAngle);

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
                      onPanEnd: (_) {
                        setState(() => _isRotatingHandle = false);
                        notifier.commitTransientEdit('Rotate Layer');
                      },
                      onPanCancel: () => setState(() => _isRotatingHandle = false),
                      child: Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.lightBorder,
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.16),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.sync_rounded,
                            size: 17,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // CANVA-STYLE REMOTE MOVE HANDLE (✥ — move from a distance!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (details) {
                        HapticFeedback.lightImpact();
                        notifier.beginTransientEdit();
                        _startFocal = details.globalPosition;
                        _baseLayerPos = Offset(layer.x, layer.y);
                        _multiBasePositions = {
                          for (final l in state.layers)
                            if (state.effectiveSelectedIds.contains(l.id))
                              l.id: Offset(l.x, l.y),
                        };
                      },
                      onPanUpdate: (details) {
                        final zoom = _viewerController.value
                            .getMaxScaleOnAxis()
                            .clamp(0.4, 5.0);
                        final delta = (details.globalPosition - _startFocal) / zoom;
                        final snapped = _applyMagneticSnap(
                          rawX: _baseLayerPos.dx + delta.dx / canvasSize.width,
                          rawY: _baseLayerPos.dy + delta.dy / canvasSize.height,
                          boxSize: box,
                          canvasSize: canvasSize,
                        );
                        if (isMulti) {
                          notifier.moveSelectedLayersBy(
                            snapped.dx - _baseLayerPos.dx,
                            snapped.dy - _baseLayerPos.dy,
                            basePositions: _multiBasePositions,
                            commit: false,
                          );
                        } else {
                          notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(x: snapped.dx, y: snapped.dy),
                            commit: false,
                          );
                        }
                      },
                      onPanEnd: (_) {
                        _clearSnapGuides();
                        notifier.commitTransientEdit('Move Layer');
                      },
                      child: Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.lightBorder,
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.16),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.open_with_rounded,
                            size: 17,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEdgeHandle(
    EditorLayer layer,
    Size canvasSize,
    double scaleFactor, {
    required bool horizontal,
    required double sign,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) {
        HapticFeedback.selectionClick();
        notifier.beginTransientEdit();
        setState(() => _isResizingHandle = true);
        _edgeStartWidth = layer.width;
        _edgeStartHeight = layer.height;
        _edgeStartX = layer.x;
        _edgeStartY = layer.y;
      },
      onPanUpdate: (d) {
        final denom = math.max(0.25, scaleFactor * layer.scale);
        if (horizontal) {
          final prevW = _edgeStartWidth;
          final nextW = (prevW + (d.delta.dx * sign) / denom).clamp(24.0, 1400.0);
          final actualDeltaPx = (nextW - prevW) * denom;
          _edgeStartWidth = nextW;
          _edgeStartX = (_edgeStartX + (actualDeltaPx * sign * 0.5) / canvasSize.width)
              .clamp(0.02, 0.98);
          notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(width: nextW, x: _edgeStartX),
            commit: false,
          );
        } else {
          final prevH = _edgeStartHeight;
          final nextH = (prevH + (d.delta.dy * sign) / denom).clamp(24.0, 1400.0);
          final actualDeltaPx = (nextH - prevH) * denom;
          _edgeStartHeight = nextH;
          _edgeStartY = (_edgeStartY + (actualDeltaPx * sign * 0.5) / canvasSize.height)
              .clamp(0.02, 0.98);
          notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(height: nextH, y: _edgeStartY),
            commit: false,
          );
        }
      },
      onPanEnd: (_) {
        setState(() => _isResizingHandle = false);
        notifier.commitTransientEdit('Resize Frame');
      },
      onPanCancel: () => setState(() => _isResizingHandle = false),
      child: Container(
        width: horizontal ? 28 : 36,
        height: horizontal ? 36 : 28,
        alignment: Alignment.center,
        child: Container(
          width: horizontal ? 6 : 22,
          height: horizontal ? 22 : 6,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: AppColors.primaryViolet, width: 1.8),
          ),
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
        setState(() => _isResizingHandle = true);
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
            (_handleStartScale * (dist / _handleStartDist)).clamp(0.15, 6.0);
        notifier.updateLayer(
          layer.id,
          (l) => l.copyWith(scale: nextScale),
          commit: false,
        );
      },
      onPanEnd: (_) {
        setState(() => _isResizingHandle = false);
        notifier.commitTransientEdit('Resize Layer');
      },
      onPanCancel: () => setState(() => _isResizingHandle = false),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        child: Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.primaryViolet, width: 2.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 5,
                offset: const Offset(0, 1),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Live Canva-Style Floating Dimensions / Rotation Badge while resizing or rotating:
  /// Displays real physical Width × Height (cm at 300 DPI + exact px) right above the element!
  Widget _buildFloatingDimensionsPill({
    required AppStrings s,
    required EditorState state,
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
    required double padX,
    required double padY,
    required double stageW,
    required double stageH,
  }) {
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);
    final cx = padX + layer.x * canvasSize.width;
    final cy = padY + layer.y * canvasSize.height;

    final double realPxW = (box.width / math.max(1.0, canvasSize.width)) * state.canvasWidth;
    final double realPxH = (box.height / math.max(1.0, canvasSize.height)) * state.canvasHeight;
    final double realCmW = realPxW / CanvasPresets.pxPerCm300Dpi;
    final double realCmH = realPxH / CanvasPresets.pxPerCm300Dpi;

    final int deg = ((layer.rotation * 180 / math.pi) % 360).round();
    final String cmUnit = s.isAr ? 'سم' : 'cm';

    const double pillW = 206.0;
    const double pillH = 44.0;
    final double left = (cx - pillW / 2)
        .clamp(6.0, math.max(6.0, stageW - pillW - 6.0))
        .toDouble();
    final double preferredTop = cy - box.height / 2 - pillH - 16;
    final double top = (preferredTop < 4.0 ? 4.0 : preferredTop)
        .clamp(4.0, math.max(4.0, stageH - pillH - 4.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: pillW,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF181926).withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: _isRotatingHandle
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.sync_rounded,
                        size: 14, color: AppColors.secondaryTeal),
                    const SizedBox(width: 6),
                    Text(
                      '$deg°',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${realCmW.toStringAsFixed(1)} × ${realCmH.toStringAsFixed(1)} $cmUnit',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${realPxW.round()} × ${realPxH.round()} px',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontWeight: FontWeight.w600,
                        fontSize: 10.5,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  /// Flexible Smart Floating Mini-Bar:
  /// - Auto-docks in the clean top margin outside the white artboard when the
  ///   element is near the top/center so it NEVER covers the design!
  /// - Can also be freely dragged anywhere by its grip handle.
  Widget _buildFlexibleMiniBar({
    required EditorState state,
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
    required double padX,
    required double padY,
    required double stageW,
    required double stageH,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final notifier = ref.read(editorProvider.notifier);
    final box = _layerBoxSize(layer, scaleFactor, canvasSize);
    final cx = padX + layer.x * canvasSize.width;
    final cy = padY + layer.y * canvasSize.height;
    final isMulti = state.selectedCount > 1;
    final iconDefault = AppColors.textPrimary(isDark);

    const double barW = 264.0;
    const double barH = 42.0;

    final halfH = box.height / 2;
    double autoTop;
    if (layer.y < 0.65 || (cy - halfH - barH - 14) < padY + 6) {
      autoTop = 2.0; // Cleanly outside the white canvas at the top!
    } else {
      autoTop = cy - halfH - barH - 14;
    }

    final double left = (cx - barW / 2 + _miniBarDragOffset.dx)
        .clamp(4.0, math.max(4.0, stageW - barW - 4.0))
        .toDouble();
    final double top = (autoTop + _miniBarDragOffset.dy)
        .clamp(2.0, math.max(2.0, stageH - barH - 2.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          height: barH,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: AppColors.cardSurface(isDark).withValues(alpha: 0.98),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: state.multiSelectMode
                  ? AppColors.primaryViolet
                  : AppColors.borderSubtle(isDark),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag grip to move the mini-bar anywhere out of the way
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) {
                  setState(() => _miniBarDragOffset += d.delta);
                },
                child: SizedBox(
                  width: 24,
                  height: 36,
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 16,
                    color: AppColors.textMuted(isDark).withValues(alpha: 0.6),
                  ),
                ),
              ),
              if (!isMulti && layer.type == LayerType.text)
                _miniBarButton(
                  icon: Icons.edit_rounded,
                  tooltip: 'Edit',
                  color: AppColors.primaryViolet,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onEditSelectedText?.call();
                  },
                ),
              if (!isMulti && layer.type == LayerType.image) ...[
                if (layer.imagePath != null)
                  _miniBarButton(
                    icon: Icons.crop_rounded,
                    tooltip: 'Inner Crop',
                    color: AppColors.primaryViolet,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      notifier.enterInnerCrop(layer.id);
                    },
                  ),
                _miniBarButton(
                  icon: Icons.photo_library_outlined,
                  tooltip: 'Replace',
                  color: iconDefault,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _pickPhotoIntoLayer(layer);
                  },
                ),
              ],
              // Multi-Select Toggle Button (with selected count!)
              _miniBarButton(
                icon: Icons.checklist_rounded,
                tooltip: 'Multi-Select',
                color: (state.multiSelectMode || isMulti)
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(isDark),
                badge: isMulti ? '${state.selectedCount}' : null,
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.toggleMultiSelectMode();
                },
              ),
              if (isMulti)
                _miniBarButton(
                  icon: Icons.group_work_outlined,
                  tooltip: 'Group',
                  color: AppColors.primaryPink,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    notifier.groupSelectedLayers();
                  },
                ),
              _miniBarButton(
                icon: Icons.content_copy_rounded,
                tooltip: 'Duplicate',
                color: iconDefault,
                onTap: () {
                  HapticFeedback.lightImpact();
                  if (isMulti) {
                    notifier.duplicateSelectedLayers();
                  } else {
                    notifier.duplicateLayer(layer.id);
                  }
                },
              ),
              _miniBarButton(
                icon: layer.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                tooltip: 'Lock',
                color: layer.locked ? AppColors.proGold : iconDefault,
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
                  if (isMulti) {
                    notifier.deleteSelectedLayers();
                  } else {
                    notifier.deleteLayer(layer.id);
                  }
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
    String? badge,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 35,
          height: 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 18, color: color),
              if (badge != null)
                Positioned(
                  top: 3,
                  right: 2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.secondaryTeal,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      badge,
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ),
            ],
          ),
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
    final hasPhotoLayers = state.layers.any((l) => l.type == LayerType.image);
    final matrix = state.comparingOriginal
        ? ColorMatrixUtils.identity()
        : _buildCombinedColorMatrix(state);

    Widget content = Stack(
      fit: StackFit.expand,
      children: [
        _buildBackground(state.background),
        if (state.baseImagePath != null && File(state.baseImagePath!).existsSync())
          ColorFiltered(
            colorFilter: ColorFilter.matrix(matrix),
            child: _buildBasePhoto(state),
          ),
        for (final layer in state.layers)
          if (layer.visible)
            Positioned(
              key: ValueKey('art_layer_${layer.id}'),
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
                    photoColorMatrix:
                        layer.type == LayerType.image ? matrix : null,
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

    if (!hasPhotoLayers && state.baseImagePath == null) {
      content = ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix),
        child: content,
      );
    }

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

class _InnerCropGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.65)
      ..strokeWidth = 0.9;
    for (int i = 1; i <= 2; i++) {
      canvas.drawLine(
        Offset(size.width * i / 3, 0),
        Offset(size.width * i / 3, size.height),
        p,
      );
      canvas.drawLine(
        Offset(0, size.height * i / 3),
        Offset(size.width, size.height * i / 3),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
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

class _MagneticSnapGuidesPainter extends CustomPainter {
  final bool centerX;
  final bool centerY;
  final bool leftEdge;
  final bool rightEdge;
  final bool topEdge;
  final bool bottomEdge;

  const _MagneticSnapGuidesPainter({
    required this.centerX,
    required this.centerY,
    required this.leftEdge,
    required this.rightEdge,
    required this.topEdge,
    required this.bottomEdge,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerPaint = Paint()
      ..color = AppColors.secondaryTeal
      ..strokeWidth = 1.6;
    final edgePaint = Paint()
      ..color = AppColors.primaryPink
      ..strokeWidth = 3.0;

    if (centerX) {
      canvas.drawLine(
        Offset(size.width / 2, 0),
        Offset(size.width / 2, size.height),
        centerPaint,
      );
    }
    if (centerY) {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        centerPaint,
      );
    }
    if (leftEdge) {
      canvas.drawLine(Offset(1.5, 0), Offset(1.5, size.height), edgePaint);
    }
    if (rightEdge) {
      canvas.drawLine(
        Offset(size.width - 1.5, 0),
        Offset(size.width - 1.5, size.height),
        edgePaint,
      );
    }
    if (topEdge) {
      canvas.drawLine(Offset(0, 1.5), Offset(size.width, 1.5), edgePaint);
    }
    if (bottomEdge) {
      canvas.drawLine(
        Offset(0, size.height - 1.5),
        Offset(size.width, size.height - 1.5),
        edgePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MagneticSnapGuidesPainter oldDelegate) =>
      oldDelegate.centerX != centerX ||
      oldDelegate.centerY != centerY ||
      oldDelegate.leftEdge != leftEdge ||
      oldDelegate.rightEdge != rightEdge ||
      oldDelegate.topEdge != topEdge ||
      oldDelegate.bottomEdge != bottomEdge;
}
