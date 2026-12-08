import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// Core interactive infinite canvas supporting:
/// - Pinch-to-zoom & two-finger pan (InteractiveViewer)
/// - Layer selection bounding box with corner scale & rotation handles + mini-bar
/// - Smart center/edge snap guides with haptic tick
/// - Grid & ruler overlays
/// - Freehand brush drawing when Draw tool is active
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
  ui.FragmentProgram? _shaderProgram;

  bool _snapCenterX = false;
  bool _snapCenterY = false;

  // Gesture scratch state for active layer manipulation
  double _baseScale = 1.0;
  double _baseRotation = 0.0;
  Offset _baseLayerPos = const Offset(0.5, 0.5);
  Offset _startFocal = Offset.zero;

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
      // Fallback CustomPainter automatically handles effects if shader unavailable
    }
  }

  @override
  void dispose() {
    _viewerController.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final isDrawMode = state.activeTool == EditorTool.draw;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = (constraints.maxWidth - 36).clamp(120.0, 560.0);
        final maxH = (constraints.maxHeight - 36).clamp(120.0, 680.0);
        final aspect = state.effectiveAspectRatio;

        double canvasW = maxW;
        double canvasH = canvasW / aspect;
        if (canvasH > maxH) {
          canvasH = maxH;
          canvasW = canvasH * aspect;
        }
        final canvasSize = Size(canvasW, canvasH);
        final scaleFactor = canvasW / 360.0;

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

        Widget artboard = Container(
          width: canvasW,
          height: canvasH,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.52),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Transparent checkerboard base
              const CustomPaint(painter: CheckerboardPainter()),

              // 2. Artboard content captured on Export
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

              // 3. Freehand Draw input layer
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

              // 4. Interactive layer touch targets + selection handles (excluded from export!)
              if (!isDrawMode)
                ...state.layers.where((l) => l.visible).map((layer) {
                  final selected = layer.id == state.selectedLayerId;
                  return _buildInteractiveLayerOverlay(
                    layer: layer,
                    selected: selected,
                    canvasSize: canvasSize,
                    scaleFactor: scaleFactor,
                  );
                }),

              // 5. Grid & rulers overlay
              if (state.showGrid)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _GridRulerPainter(),
                  ),
                ),

              // 6. Smart alignment snap guides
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
        );

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (!isDrawMode) notifier.selectLayer(null);
          },
          child: InteractiveViewer(
            transformationController: _viewerController,
            panEnabled: !isDrawMode && state.selectedLayerId == null,
            scaleEnabled: !isDrawMode,
            minScale: 0.5,
            maxScale: 4.5,
            boundaryMargin: const EdgeInsets.all(140),
            onInteractionUpdate: (_) {
              final zoom = _viewerController.value.getMaxScaleOnAxis();
              notifier.setZoom(zoom);
            },
            child: Center(child: artboard),
          ),
        );
      },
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
        // Background fill
        _buildBackground(state.background),

        // Base photo with mirror / cutout / filter
        if (state.baseImagePath != null && File(state.baseImagePath!).existsSync())
          _buildBasePhoto(state),

        // Rendered layers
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

        // Freehand strokes
        if (state.strokes.isNotEmpty)
          IgnorePointer(
            child: CustomPaint(
              painter: DrawingStrokesPainter(state.strokes),
            ),
          ),

        // GPU GLSL shader + creative overlays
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

    // Apply Blur (Gaussian / Motion / Radial approximation)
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

    // Apply 4x5 ColorFilter matrix
    content = ColorFiltered(
      colorFilter: ColorFilter.matrix(matrix),
      child: content,
    );

    // Apply Crop & Transform (rotate, flip, straighten, perspective)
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
            child: Container(color: Colors.black.withValues(alpha: 0.18)),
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
      // Soft radial subject-isolation vignette mask preview when BG Remover runs locally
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

  Widget _buildInteractiveLayerOverlay({
    required EditorLayer layer,
    required bool selected,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final boxW = (layer.type == LayerType.text
            ? math.max(120.0, (layer.text?.length ?? 6) * layer.fontSize * 0.42)
            : layer.width) *
        scaleFactor *
        layer.scale;
    final boxH = (layer.type == LayerType.text
            ? math.max(54.0, (layer.text?.split('\n').length ?? 1) * layer.fontSize * 1.45)
            : layer.height) *
        scaleFactor *
        layer.scale;

    return Positioned(
      left: layer.x * canvasSize.width,
      top: layer.y * canvasSize.height,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.rotate(
          angle: layer.rotation,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              HapticFeedback.selectionClick();
              notifier.selectLayer(layer.id);
            },
            onDoubleTap: () {
              if (layer.type == LayerType.text) {
                notifier.selectLayer(layer.id);
                widget.onEditSelectedText?.call();
              }
            },
            onScaleStart: (details) {
              if (layer.locked) return;
              notifier.selectLayer(layer.id);
              notifier.beginTransientEdit();
              _baseScale = layer.scale;
              _baseRotation = layer.rotation;
              _baseLayerPos = Offset(layer.x, layer.y);
              _startFocal = details.focalPoint;
            },
            onScaleUpdate: (details) {
              if (layer.locked) return;
              final delta = details.focalPoint - _startFocal;
              double nx =
                  (_baseLayerPos.dx + delta.dx / canvasSize.width).clamp(0.02, 0.98);
              double ny =
                  (_baseLayerPos.dy + delta.dy / canvasSize.height).clamp(0.02, 0.98);

              // Smart center snap with haptic tick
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

              final nextScale = (_baseScale * details.scale).clamp(0.25, 4.0);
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
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  width: boxW.clamp(56.0, canvasSize.width * 1.4),
                  height: boxH.clamp(44.0, canvasSize.height * 1.4),
                  decoration: selected
                      ? BoxDecoration(
                          border: Border.all(
                            color: layer.locked
                                ? AppColors.proGold
                                : AppColors.secondaryTeal,
                            width: 1.6,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        )
                      : null,
                ),
                // Corner scale handles
                if (selected && !layer.locked) ...[
                  Positioned(top: -6, left: -6, child: _cornerHandle()),
                  Positioned(top: -6, right: -6, child: _cornerHandle()),
                  Positioned(bottom: -6, left: -6, child: _cornerHandle()),
                  Positioned(
                    bottom: -6,
                    right: -6,
                    child: GestureDetector(
                      onPanStart: (_) {
                        notifier.beginTransientEdit();
                        _baseScale = layer.scale;
                      },
                      onPanUpdate: (d) {
                        final next =
                            (_baseScale + (d.delta.dx + d.delta.dy) * 0.008)
                                .clamp(0.25, 4.0);
                        _baseScale = next;
                        notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(scale: next),
                          commit: false,
                        );
                      },
                      onPanEnd: (_) => notifier.commitTransientEdit('Scale Layer'),
                      child: _cornerHandle(active: true),
                    ),
                  ),
                  // Floating mini-bar (Duplicate / Edit / Delete)
                  Positioned(
                    top: -42,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.darkElevated.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (layer.type == LayerType.text)
                            _miniBtn(Icons.edit_outlined, () {
                              widget.onEditSelectedText?.call();
                            }),
                          _miniBtn(Icons.content_copy_rounded, () {
                            HapticFeedback.lightImpact();
                            notifier.duplicateLayer(layer.id);
                          }),
                          _miniBtn(
                            Icons.delete_outline_rounded,
                            () {
                              HapticFeedback.mediumImpact();
                              notifier.deleteLayer(layer.id);
                            },
                            color: AppColors.danger,
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Rotation handle below box
                  Positioned(
                    bottom: -34,
                    child: GestureDetector(
                      onPanStart: (_) {
                        notifier.beginTransientEdit();
                        _baseRotation = layer.rotation;
                      },
                      onPanUpdate: (d) {
                        _baseRotation += d.delta.dx * 0.015;
                        notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(rotation: _baseRotation),
                          commit: false,
                        );
                      },
                      onPanEnd: (_) => notifier.commitTransientEdit('Rotate Layer'),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: const BoxDecoration(
                          gradient: AppColors.primaryGradient,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.rotate_right_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cornerHandle({bool active = false}) {
    return Container(
      width: 13,
      height: 13,
      decoration: BoxDecoration(
        color: active ? AppColors.primaryPink : Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.primaryViolet, width: 2),
      ),
    );
  }

  Widget _miniBtn(IconData icon, VoidCallback onTap, {Color color = Colors.white}) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}

class _GridRulerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 0.8;

    for (int i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Subtle edge ruler ticks
    final tickPaint = Paint()
      ..color = AppColors.secondaryTeal.withValues(alpha: 0.5)
      ..strokeWidth = 1.0;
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
      ..strokeWidth = 1.3;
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
