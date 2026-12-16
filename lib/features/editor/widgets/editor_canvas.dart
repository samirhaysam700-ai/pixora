import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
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
import '../providers/custom_assets_provider.dart';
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
  final VoidCallback? onOpenPagesOverview;

  const EditorCanvas({
    super.key,
    required this.exportBoundaryKey,
    this.onEditSelectedText,
    this.onOpenPagesOverview,
  });

  @override
  ConsumerState<EditorCanvas> createState() => _EditorCanvasState();
}

class _EditorCanvasState extends ConsumerState<EditorCanvas> {
  final TransformationController _viewerController = TransformationController();
  final GlobalKey _artboardBoxKey = GlobalKey();
  ui.FragmentProgram? _shaderProgram;

  // Smart magnetic alignment guide lines (normalized 0..1 on the artboard)
  List<double> _snapGuideXs = const [];
  List<double> _snapGuideYs = const [];

  // Draggable mini-bar manual offset (resets cleanly when selection changes)
  String? _miniBarLayerId;
  Offset _miniBarDragOffset = Offset.zero;

  // Body / remote move drag scratch
  Offset _baseLayerPos = const Offset(0.5, 0.5);
  Map<String, Offset> _multiBasePositions = const {};
  Map<String, ({double x, double y, double scale, double rotation})>
      _multiBaseTransforms = const {};
  Offset _groupCenterCanvasPx = Offset.zero;
  Offset _startFocal = Offset.zero;

  // Inner crop drag/pinch scratch
  double _innerBaseScale = 1.0;
  Offset _innerBaseOffset = Offset.zero;

  // Handle move/resize/rotate scratch + live floating dimension tooltip state
  bool _isMovingLayer = false;
  bool _isResizingHandle = false;
  bool _isRotatingHandle = false;
  bool _showingPinchPagesHint = false;
  bool _pinchPagesReady = false;
  double _interactionStartZoom = 1.0;

  // Canva-style horizontal page swipe & zero-conflict raw multi-touch workspace zoom/pan state
  final Map<int, Offset> _activeTouchMap = <int, Offset>{};
  final Map<int, Offset> _activeGlobalTouchMap = <int, Offset>{};
  int _activePointers = 0;
  bool _multiTouchWorkspaceLatch = false;
  bool _pinchZoomActive = false;
  bool _pinchElementActive = false;
  bool _pinchElementIsGroup = false;
  String? _pinchElementId;
  double _pinchElementBaseScale = 1.0;
  double _pinchElementBaseRotation = 0.0;
  double _pinchPrevAngle = 0.0;
  double _pinchAccumAngle = 0.0;
  bool _pinchRotationUnlocked = false;
  double _pinchRotDeadzoneOffset = 0.0;
  int _lastBodyTapMs = 0;
  String? _lastBodyTapLayerId;

  // Direct on-canvas inline text editing controller & focus
  final TextEditingController _inlineTextController = TextEditingController();
  final FocusNode _inlineTextFocusNode = FocusNode();
  String? _boundEditingLayerId;
  Matrix4 _pinchBaseMatrix = Matrix4.identity();
  Offset _pinchStartCentroid = Offset.zero;
  double _pinchStartSpan = 1.0;
  Matrix4 _bgPanBaseMatrix = Matrix4.identity();
  Offset _bgPanStartGlobal = Offset.zero;
  Offset _swipeStartPos = Offset.zero;
  Offset _swipePrevPos = Offset.zero;
  int _swipeLastMs = 0;
  double _swipeVelX = 0.0;
  bool _swipeAxisDecided = false;
  double _pageSwipeOffsetX = 0.0;
  bool _isSwipingPage = false;
  int _pageEnterSlideDir = 0; // -1 or +1 for smooth glide-in after switching page
  int _pageEnterAnimSeq = 0;
  double _handleStartDist = 1.0;
  double _handleStartScale = 1.0;
  double _handleStartAngle = 0.0;
  double _handleStartRotation = 0.0;
  double _edgeStartWidth = 200.0;
  double _edgeStartHeight = 200.0;
  double _edgeStartExtraTextH = 0.0;
  double _edgeStartX = 0.5;
  double _edgeStartY = 0.5;
  Offset _edgeStartGlobalPos = Offset.zero;
  double _edgeStartDrawnW = 200.0;
  double _edgeStartDrawnH = 200.0;
  double _edgeStartDx = 0.0;
  double _edgeStartDy = 0.0;
  Offset _cornerAnchorCanvasPx = Offset.zero;
  Offset _cornerAnchorGlobalPx = Offset.zero;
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
    _inlineTextController.dispose();
    _inlineTextFocusNode.dispose();
    _viewerController.dispose();
    super.dispose();
  }

  void _syncInlineTextEditor(EditorState state) {
    final editId = state.editingTextLayerId;
    if (editId == _boundEditingLayerId) {
      if (editId != null) {
        EditorLayer? active;
        for (final l in state.layers) {
          if (l.id == editId) {
            active = l;
            break;
          }
        }
        final modelText = active?.text ?? '';
        if (active != null && _inlineTextController.text != modelText) {
          _inlineTextController.value = TextEditingValue(
            text: modelText,
            selection: TextSelection.collapsed(offset: modelText.length),
          );
        }
      }
      return;
    }

    _boundEditingLayerId = editId;
    if (editId != null) {
      EditorLayer? target;
      for (final l in state.layers) {
        if (l.id == editId) {
          target = l;
          break;
        }
      }
      final initial = target?.text ?? '';
      _inlineTextController.value = TextEditingValue(
        text: initial,
        selection: TextSelection.collapsed(offset: initial.length),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _boundEditingLayerId == editId &&
            !_inlineTextFocusNode.hasFocus) {
          _inlineTextFocusNode.requestFocus();
        }
      });
    } else {
      if (_inlineTextFocusNode.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _boundEditingLayerId == null) {
            _inlineTextFocusNode.unfocus();
          }
        });
      }
    }
  }

  /// Finds the visually topmost visible layer at [globalPos] in z-order (from front to back),
  /// accounting for every element's exact center, scale, box size, and rotation.
  ({EditorLayer layer, int index})? _findTopMostLayerAtGlobal({
    required Offset globalPos,
    required EditorState state,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final artboardRO =
        _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (artboardRO == null) return null;
    final localPt = artboardRO.globalToLocal(globalPos);

    for (int i = state.layers.length - 1; i >= 0; i--) {
      final cand = state.layers[i];
      if (!cand.visible) continue;
      final candBox = _layerBoxSize(cand, scaleFactor, canvasSize);
      final cx = cand.x * canvasSize.width;
      final cy = cand.y * canvasSize.height;
      final dx = localPt.dx - cx;
      final dy = localPt.dy - cy;
      final cosA = math.cos(-cand.rotation);
      final sinA = math.sin(-cand.rotation);
      final lx = dx * cosA - dy * sinA;
      final ly = dx * sinA + dy * cosA;
      final halfW = math.max(candBox.width * 0.5, 18.0);
      final halfH = math.max(candBox.height * 0.5, 18.0);
      if (lx.abs() <= halfW && ly.abs() <= halfH) {
        return (layer: cand, index: i);
      }
    }
    return null;
  }

  /// Returns true ONLY when the 2-finger gesture is actually placed ON the selected
  /// element (or group) — so pinching outside the element on the workspace zooms the page!
  bool _areTwoFingersOnSelection({
    required Offset g0,
    required Offset g1,
    required List<EditorLayer> selLayers,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    if (selLayers.isEmpty) return false;
    final artboardRO =
        _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (artboardRO == null) return false;

    final a0 = artboardRO.globalToLocal(g0);
    final a1 = artboardRO.globalToLocal(g1);
    final aMid = (a0 + a1) * 0.5;
    final double zoom =
        _viewerController.value.getMaxScaleOnAxis().clamp(0.4, 5.5);
    // Modest 18dp touch forgiveness around thin texts/small stickers, strict outside!
    final double padCanvas = 18.0 / zoom;

    bool pointHits(Offset pt) {
      if (selLayers.length >= 2) {
        final gRect = _computeGroupBounds(selLayers, canvasSize, scaleFactor);
        return gRect.inflate(padCanvas).contains(pt);
      }
      final target = selLayers.first;
      final box = _layerBoxSize(target, scaleFactor, canvasSize);
      final cx = target.x * canvasSize.width;
      final cy = target.y * canvasSize.height;
      final dx = pt.dx - cx;
      final dy = pt.dy - cy;
      final cosA = math.cos(-target.rotation);
      final sinA = math.sin(-target.rotation);
      final lx = dx * cosA - dy * sinA;
      final ly = dx * sinA + dy * cosA;
      return lx.abs() <= (box.width * 0.5 + padCanvas) &&
          ly.abs() <= (box.height * 0.5 + padCanvas);
    }

    return pointHits(aMid) || (pointHits(a0) && pointHits(a1));
  }

  /// If a visible unselected element sits ABOVE (or unoccluded inside) the current selection
  /// at [globalPos], selects that topmost element immediately and returns true!
  bool _trySelectTopUnselectedLayerAt({
    required Offset globalPos,
    required EditorState state,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final hit = _findTopMostLayerAtGlobal(
      globalPos: globalPos,
      state: state,
      canvasSize: canvasSize,
      scaleFactor: scaleFactor,
    );
    if (hit == null) return false;
    if (state.effectiveSelectedIds.contains(hit.layer.id)) return false;

    FocusScope.of(context).unfocus();
    final notifier = ref.read(editorProvider.notifier);
    if (state.multiSelectMode) {
      notifier.toggleLayerInSelection(hit.layer.id);
    } else {
      _lastBodyTapLayerId = hit.layer.id;
      _lastBodyTapMs = DateTime.now().millisecondsSinceEpoch;
      notifier.selectLayer(hit.layer.id);
      if (hit.layer.type == LayerType.image && hit.layer.imagePath == null) {
        _pickPhotoIntoLayer(hit.layer);
      }
    }
    return true;
  }

  void _clearSnapGuides() {
    if (_snapGuideXs.isNotEmpty || _snapGuideYs.isNotEmpty) {
      setState(() {
        _snapGuideXs = const [];
        _snapGuideYs = const [];
      });
    }
  }

  bool _sameGuideList(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.0005) return false;
    }
    return true;
  }

  List<double> _dedupeGuides(List<double> values) {
    final result = <double>[];
    for (final v in values) {
      final exists = result.any((e) => (e - v).abs() < 0.0025);
      if (!exists) result.add(v);
    }
    return result;
  }

  void _updateSnapGuides(List<double> rawXs, List<double> rawYs) {
    final xs = _dedupeGuides(rawXs);
    final ys = _dedupeGuides(rawYs);

    // Ultra-light haptic tick ONLY when snapping to the EXACT Horizontal or Vertical Center of the design!
    final hadCenterX = _snapGuideXs.any((x) => (x - 0.5).abs() < 0.003);
    final hadCenterY = _snapGuideYs.any((y) => (y - 0.5).abs() < 0.003);
    final hasCenterX = xs.any((x) => (x - 0.5).abs() < 0.003);
    final hasCenterY = ys.any((y) => (y - 0.5).abs() < 0.003);
    if ((hasCenterX && !hadCenterX) || (hasCenterY && !hadCenterY)) {
      HapticFeedback.selectionClick();
    }

    if (!_sameGuideList(xs, _snapGuideXs) || !_sameGuideList(ys, _snapGuideYs)) {
      setState(() {
        _snapGuideXs = xs;
        _snapGuideYs = ys;
      });
    }
  }

  /// Collects all normalized (0..1) alignment targets from the artboard edges,
  /// artboard center, AND every other visible layer's left/center/right & top/center/bottom!
  ({List<double> xs, List<double> ys}) _collectAlignmentTargets({
    required EditorState state,
    required Set<String> excludeIds,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final xs = <double>[0.0, 0.5, 1.0];
    final ys = <double>[0.0, 0.5, 1.0];
    final invW = 1.0 / math.max(1.0, canvasSize.width);
    final invH = 1.0 / math.max(1.0, canvasSize.height);

    for (final other in state.layers) {
      if (!other.visible || excludeIds.contains(other.id)) continue;
      final oBox = _layerBoxSize(other, scaleFactor, canvasSize);
      final oHalfW = (oBox.width * 0.5) * invW;
      final oHalfH = (oBox.height * 0.5) * invH;
      xs.add((other.x - oHalfW).clamp(0.0, 1.0).toDouble());
      xs.add(other.x.clamp(0.0, 1.0).toDouble());
      xs.add((other.x + oHalfW).clamp(0.0, 1.0).toDouble());
      ys.add((other.y - oHalfH).clamp(0.0, 1.0).toDouble());
      ys.add(other.y.clamp(0.0, 1.0).toDouble());
      ys.add((other.y + oHalfH).clamp(0.0, 1.0).toDouble());
    }
    return (xs: xs, ys: ys);
  }

  double _snapThresholdForTarget(double t) {
    if (t <= 0.002 || t >= 0.998) return 0.017; // Smooth Canva-light hold at artboard borders
    if ((t - 0.5).abs() < 0.002) return 0.011;  // Delicate center snap
    return 0.014;                                // Light, fluid element-to-element snap
  }

  /// Smart Magnetic Snapping for Move: snaps left/center/right & top/center/bottom
  /// against artboard borders (strong hold so elements don't slip out!), center,
  /// AND adjacent/aligned sibling photos with crisp guide lines & haptic tick.
  Offset _applyMagneticSnap({
    required EditorState state,
    required Set<String> excludeIds,
    required double rawX,
    required double rawY,
    required Size boxSize,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final halfW = (boxSize.width / 2.0) / math.max(1.0, canvasSize.width);
    final halfH = (boxSize.height / 2.0) / math.max(1.0, canvasSize.height);

    double nx = rawX.clamp(0.02, 0.98).toDouble();
    double ny = rawY.clamp(0.02, 0.98).toDouble();

    final targets = _collectAlignmentTargets(
      state: state,
      excludeIds: excludeIds,
      canvasSize: canvasSize,
      scaleFactor: scaleFactor,
    );

    // Horizontal best match across [left, center, right] (covers aligned & side-by-side touching!)
    double bestDx = double.infinity;
    double? snapXVal;
    for (final tx in targets.xs) {
      final thresh = _snapThresholdForTarget(tx);
      final dLeft = ((nx - halfW) - tx).abs();
      if (dLeft < thresh && dLeft < bestDx) {
        bestDx = dLeft;
        snapXVal = (tx + halfW).clamp(0.02, 0.98).toDouble();
      }
      final dCenter = (nx - tx).abs();
      if (dCenter < thresh && dCenter < bestDx) {
        bestDx = dCenter;
        snapXVal = tx.clamp(0.02, 0.98).toDouble();
      }
      final dRight = ((nx + halfW) - tx).abs();
      if (dRight < thresh && dRight < bestDx) {
        bestDx = dRight;
        snapXVal = (tx - halfW).clamp(0.02, 0.98).toDouble();
      }
    }
    if (snapXVal != null) {
      nx = snapXVal;
    }

    // Vertical best match across [top, center, bottom] (covers aligned & stacked touching!)
    double bestDy = double.infinity;
    double? snapYVal;
    for (final ty in targets.ys) {
      final thresh = _snapThresholdForTarget(ty);
      final dTop = ((ny - halfH) - ty).abs();
      if (dTop < thresh && dTop < bestDy) {
        bestDy = dTop;
        snapYVal = (ty + halfH).clamp(0.02, 0.98).toDouble();
      }
      final dCenter = (ny - ty).abs();
      if (dCenter < thresh && dCenter < bestDy) {
        bestDy = dCenter;
        snapYVal = ty.clamp(0.02, 0.98).toDouble();
      }
      final dBottom = ((ny + halfH) - ty).abs();
      if (dBottom < thresh && dBottom < bestDy) {
        bestDy = dBottom;
        snapYVal = (ty - halfH).clamp(0.02, 0.98).toDouble();
      }
    }
    if (snapYVal != null) {
      ny = snapYVal;
    }

    // Collect EVERY matching X/Y line so dual-edge matches (e.g. same width photo above) glow together!
    const double showTol = 0.004;
    final matchedXs = <double>[];
    for (final tx in targets.xs) {
      if (((nx - halfW) - tx).abs() < showTol ||
          (nx - tx).abs() < showTol ||
          ((nx + halfW) - tx).abs() < showTol) {
        matchedXs.add(tx);
      }
    }
    final matchedYs = <double>[];
    for (final ty in targets.ys) {
      if (((ny - halfH) - ty).abs() < showTol ||
          (ny - ty).abs() < showTol ||
          ((ny + halfH) - ty).abs() < showTol) {
        matchedYs.add(ty);
      }
    }

    _updateSnapGuides(matchedXs, matchedYs);
    return Offset(nx, ny);
  }

  Offset _computeLayerGlobalCenter(EditorLayer layer, Size canvasSize) {
    final box = _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return Offset.zero;
    return box.localToGlobal(
      Offset(layer.x * canvasSize.width, layer.y * canvasSize.height),
    );
  }

  /// Returns `null` when adjustments/filter/duotone are all default (identity),
  /// avoiding expensive GPU off-screen `ColorFiltered` saveLayer passes on every photo!
  List<double>? _buildCombinedColorMatrix(EditorState state) {
    final hasAdj = state.adjustments.hasColorMatrixAdjustments;
    final hasFilter = state.activeFilterId != 'original' && state.filterIntensity > 0.001;
    final hasDuotone = state.effects.duotoneEnabled && state.effects.duotoneStrength > 0.001;
    if (!hasAdj && !hasFilter && !hasDuotone) return null;

    var mat = hasAdj ? state.adjustments.toColorMatrix() : ColorMatrixUtils.identity();
    if (hasFilter) {
      final customFilters = ref.watch(customFiltersProvider);
      final f = FilterPresets.byId(state.activeFilterId, customFilters);
      mat = ColorMatrixUtils.multiply(f.matrixAt(state.filterIntensity), mat);
    }
    if (hasDuotone) {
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
      if (layer.curveAmount.abs() > 0.05) {
        rawW = layer.width + 60.0;
        rawH = layer.height + 60.0;
      } else {
        final measured = measureTextLayerBox(layer);
        rawW = measured.width;
        rawH = measured.height;
      }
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
    final isInlineEditingText = state.editingTextLayerId != null;

    _syncInlineTextEditor(state);

    if (_miniBarLayerId != state.selectedLayerId) {
      _miniBarLayerId = state.selectedLayerId;
      _miniBarDragOffset = Offset.zero;
    }

    void dismissCanvasFocusAndSelection() {
      FocusScope.of(context).unfocus();
      if (isInlineEditingText) {
        notifier.finishInlineTextEdit();
      } else if (isInnerCropActive) {
        notifier.exitInnerCrop();
      } else if (state.selectedLayerId != null) {
        notifier.selectLayer(null);
      }
    }

    return Stack(
      children: [
        // Full-bleed background tap catch -> tapping ANY empty grey workspace
        // outside the artboard immediately dismisses inline text edit / selection / mini-bar!
        if (!isDrawMode)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: dismissCanvasFocusAndSelection,
            ),
          ),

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
            // Exact integer logical artboard dimensions prevent sub-pixel fractional
            // edge slivers when exporting high-DPI PNG/JPG/PDF!
            canvasW = canvasW.floorToDouble().clamp(120.0, maxW);
            canvasH = canvasH.floorToDouble().clamp(120.0, maxH);
            final canvasSize = Size(canvasW, canvasH);
            final scaleFactor = canvasW / 360.0;

            final viewW = constraints.maxWidth;
            final viewH = constraints.maxHeight;
            final stageW = canvasW + workspacePad * 2;
            final stageH = canvasH + workspacePadY * 2;
            final stageOriginX = (viewW - stageW) / 2.0;
            final stageOriginY = (viewH - stageH) / 2.0;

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
            final hasAnySnap =
                _snapGuideXs.isNotEmpty || _snapGuideYs.isNotEmpty;

            final Widget stage = SizedBox(
              width: stageW,
              height: stageH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 1. Workspace margin tap -> deselect or exit inner crop / inline text edit
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () {
                        if (!isDrawMode) {
                          dismissCanvasFocusAndSelection();
                        }
                      },
                    ),
                  ),

                  // 2. Artboard (no inset border on parent Container so RepaintBoundary
                  // fills 100.0% of canvasSize with ZERO right/bottom white edge!)
                  Positioned(
                    left: workspacePad,
                    top: workspacePadY,
                    width: canvasW,
                    height: canvasH,
                    child: Container(
                      key: _artboardBoxKey,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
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

                          // Subtle visual frame border overlaid OUTSIDE RepaintBoundary
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.09)
                                      : Colors.black.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                          ),

                          // Tap ANY empty area inside the white artboard -> commit inline text or deselect immediately!
                          if (!isDrawMode)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: dismissCanvasFocusAndSelection,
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
                              child: CustomPaint(
                                painter: _GridRulerPainter(
                                  totalCmW: state.canvasWidth /
                                      CanvasPresets.pxPerCm300Dpi,
                                  totalCmH: state.canvasHeight /
                                      CanvasPresets.pxPerCm300Dpi,
                                  zoom: state.canvasZoom,
                                  selectedBoundsCanvas: selectedLayer != null &&
                                          selectedLayer.visible
                                      ? (state.selectedLayers.length >= 2
                                          ? _computeGroupBounds(
                                              state.selectedLayers,
                                              canvasSize,
                                              scaleFactor,
                                            )
                                          : Rect.fromCenter(
                                              center: Offset(
                                                selectedLayer.x * canvasW,
                                                selectedLayer.y * canvasH,
                                              ),
                                              width: _layerBoxSize(
                                                selectedLayer,
                                                scaleFactor,
                                                canvasSize,
                                              ).width,
                                              height: _layerBoxSize(
                                                selectedLayer,
                                                scaleFactor,
                                                canvasSize,
                                              ).height,
                                            ))
                                      : null,
                                ),
                              ),
                            ),

                          // Canva-style delicate hairline alignment & snap guides
                          if (hasAnySnap)
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _MagneticSnapGuidesPainter(
                                  guideXs: _snapGuideXs,
                                  guideYs: _snapGuideYs,
                                  zoom: state.canvasZoom,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // 3. Other layer tap targets (and individual member outlines inside a Group / Multi-Select!)
                  if (!isDrawMode)
                    for (final layer in state.layers)
                      if (layer.visible &&
                          ((state.selectedLayers.length >= 2 &&
                                  !state.multiSelectMode &&
                                  !isInnerCropActive)
                              ? true
                              : layer.id != state.selectedLayerId))
                        _buildOtherLayerTarget(
                          layer: layer,
                          isMultiSelected: state.effectiveSelectedIds.contains(layer.id),
                          multiSelectMode: state.multiSelectMode,
                          canvasSize: canvasSize,
                          scaleFactor: scaleFactor,
                          padX: workspacePad,
                          padY: workspacePadY,
                        ),

                  // 4. Unified Canva Group Bounding Box (when 2+ items are grouped/selected)
                  //    OR Single Selected Layer controls (corners + edges + rotate + remote move handle!)
                  if (!isDrawMode &&
                      !isInnerCropActive &&
                      !state.multiSelectMode &&
                      state.selectedLayers.length >= 2)
                    _buildSelectedGroupControls(
                      state: state,
                      members: state.selectedLayers,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      padX: workspacePad,
                      padY: workspacePadY,
                    )
                  else if (!isDrawMode &&
                      selectedLayer != null &&
                      selectedLayer.visible)
                    _buildSelectedLayerControls(
                      state: state,
                      layer: selectedLayer,
                      isInnerCrop: state.innerCropLayerId == selectedLayer.id,
                      canvasSize: canvasSize,
                      scaleFactor: scaleFactor,
                      padX: workspacePad,
                      padY: workspacePadY,
                    ),
                ],
              ),
            );

            final bool canSwipePages = !isDrawMode &&
                !isInnerCropActive &&
                state.selectedLayerId == null &&
                !_isMovingLayer &&
                !_isResizingHandle &&
                !_isRotatingHandle &&
                state.canvasZoom <= 1.05;
            final bool isRtl = Directionality.of(context) == TextDirection.rtl;
            final int curIdx = state.currentPageIndex.clamp(0, state.pageCount - 1);
            final bool hasPrevPage = curIdx > 0;
            final bool hasNextPage = curIdx < state.pageCount - 1;

            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (e) {
                _activeTouchMap[e.pointer] = e.localPosition;
                _activeGlobalTouchMap[e.pointer] = e.position;
                _activePointers = _activeTouchMap.length;

                if (_activeTouchMap.length == 1) {
                  _swipeStartPos = e.localPosition;
                  _swipePrevPos = e.localPosition;
                  _swipeLastMs = e.timeStamp.inMilliseconds;
                  _swipeVelX = 0.0;
                  _swipeAxisDecided = false;
                }

                // 2+ fingers: if placed ON the selected element/group -> scale & rotate THAT element smoothly!
                // Otherwise (on empty workspace / outside the selected element) -> zoom & pan the page!
                if (_activeTouchMap.length >= 2 &&
                    !isDrawMode &&
                    !isInnerCropActive) {
                  _multiTouchWorkspaceLatch = true;

                  if (state.editingTextLayerId != null) {
                    FocusScope.of(context).unfocus();
                    notifier.finishInlineTextEdit(removeIfEmpty: false);
                  }

                  // Cancel any accidental 1-finger layer move / resize / rotate / page swipe cleanly
                  if (_isMovingLayer && _multiBasePositions.isNotEmpty) {
                    notifier.moveSelectedLayersBy(
                      0.0,
                      0.0,
                      basePositions: _multiBasePositions,
                      commit: false,
                    );
                  }
                  if (_isMovingLayer ||
                      _isResizingHandle ||
                      _isRotatingHandle ||
                      _isSwipingPage ||
                      _pageSwipeOffsetX != 0.0 ||
                      _showingPinchPagesHint ||
                      _pinchPagesReady) {
                    setState(() {
                      _isMovingLayer = false;
                      _isResizingHandle = false;
                      _isRotatingHandle = false;
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                      _showingPinchPagesHint = false;
                      _pinchPagesReady = false;
                    });
                  }
                  _clearSnapGuides();

                  final ptrIds = _activeTouchMap.keys.take(2).toList();
                  final pts = [
                    _activeTouchMap[ptrIds[0]]!,
                    _activeTouchMap[ptrIds[1]]!,
                  ];
                  final gPts = [
                    _activeGlobalTouchMap[ptrIds[0]] ?? pts[0],
                    _activeGlobalTouchMap[ptrIds[1]] ?? pts[1],
                  ];

                  final curState = ref.read(editorProvider);
                  final selLayers = curState.selectedLayers;
                  final hasUnlockedSelection =
                      selLayers.isNotEmpty && selLayers.any((l) => !l.locked);
                  final fingersOnElement = hasUnlockedSelection &&
                      _areTwoFingersOnSelection(
                        g0: gPts[0],
                        g1: gPts[1],
                        selLayers: selLayers,
                        canvasSize: canvasSize,
                        scaleFactor: scaleFactor,
                      );

                  if (fingersOnElement) {
                    _pinchZoomActive = false;
                    _pinchElementActive = true;
                    _pinchStartSpan =
                        math.max(16.0, (pts[0] - pts[1]).distance);
                    _pinchPrevAngle = math.atan2(
                      pts[1].dy - pts[0].dy,
                      pts[1].dx - pts[0].dx,
                    );
                    _pinchAccumAngle = 0.0;
                    _pinchRotationUnlocked = false;
                    _pinchRotDeadzoneOffset = 0.0;
                    notifier.beginTransientEdit();
                    setState(() => _isResizingHandle = true);

                    if (selLayers.length >= 2) {
                      _pinchElementIsGroup = true;
                      _pinchElementId = null;
                      final gRect =
                          _computeGroupBounds(selLayers, canvasSize, scaleFactor);
                      _groupCenterCanvasPx = gRect.center;
                      _multiBaseTransforms = {
                        for (final m in selLayers)
                          m.id: (
                            x: m.x,
                            y: m.y,
                            scale: m.scale,
                            rotation: m.rotation,
                          ),
                      };
                    } else {
                      _pinchElementIsGroup = false;
                      final target = selLayers.first;
                      _pinchElementId = target.id;
                      _pinchElementBaseScale = target.scale;
                      _pinchElementBaseRotation = target.rotation;
                    }
                  } else {
                    _pinchElementActive = false;
                    _pinchZoomActive = true;
                    _pinchBaseMatrix = Matrix4.copy(_viewerController.value);
                    _pinchStartCentroid = (pts[0] + pts[1]) * 0.5;
                    _pinchStartSpan =
                        math.max(12.0, (pts[0] - pts[1]).distance);
                    _interactionStartZoom =
                        _pinchBaseMatrix.getMaxScaleOnAxis();
                  }
                }
              },
              onPointerMove: (e) {
                if (!_activeTouchMap.containsKey(e.pointer)) return;
                _activeTouchMap[e.pointer] = e.localPosition;
                _activeGlobalTouchMap[e.pointer] = e.position;
                _activePointers = _activeTouchMap.length;

                // A0. Canva-Smooth 2-Finger Scale + 360° Rotate ON Selected Element / Group!
                if (_pinchElementActive &&
                    _activeTouchMap.length >= 2 &&
                    !isDrawMode &&
                    !isInnerCropActive) {
                  final pts = _activeTouchMap.values.take(2).toList();
                  final span = math.max(16.0, (pts[0] - pts[1]).distance);
                  final ratio =
                      (span / _pinchStartSpan).clamp(0.15, 6.5).toDouble();

                  // Continuous cumulative 360° angle with gentle 4.5° deadzone so pure pinch stays straight!
                  final curAngle = math.atan2(
                    pts[1].dy - pts[0].dy,
                    pts[1].dx - pts[0].dx,
                  );
                  final stepAngle = math.atan2(
                    math.sin(curAngle - _pinchPrevAngle),
                    math.cos(curAngle - _pinchPrevAngle),
                  );
                  _pinchPrevAngle = curAngle;
                  _pinchAccumAngle += stepAngle;

                  const double rotDeadzone = 0.08; // ~4.5 degrees
                  if (!_pinchRotationUnlocked &&
                      _pinchAccumAngle.abs() >= rotDeadzone) {
                    _pinchRotationUnlocked = true;
                    _pinchRotDeadzoneOffset =
                        _pinchAccumAngle > 0 ? rotDeadzone : -rotDeadzone;
                  }
                  double deltaAngle = _pinchRotationUnlocked
                      ? (_pinchAccumAngle - _pinchRotDeadzoneOffset)
                      : 0.0;

                  if (_pinchElementIsGroup) {
                    if (_pinchRotationUnlocked) {
                      const snapStep = math.pi / 2;
                      final nearest =
                          (deltaAngle / snapStep).round() * snapStep;
                      if ((deltaAngle - nearest).abs() < 0.055) {
                        deltaAngle = nearest;
                      }
                    }
                    final cosA = math.cos(deltaAngle);
                    final sinA = math.sin(deltaAngle);
                    final invW = 1.0 / math.max(1.0, canvasSize.width);
                    final invH = 1.0 / math.max(1.0, canvasSize.height);
                    final nextMap = <String,
                        ({double x, double y, double scale, double rotation})>{};
                    _multiBaseTransforms.forEach((id, base) {
                      final relX = (base.x * canvasSize.width -
                              _groupCenterCanvasPx.dx) *
                          ratio;
                      final relY = (base.y * canvasSize.height -
                              _groupCenterCanvasPx.dy) *
                          ratio;
                      final rotX = relX * cosA - relY * sinA;
                      final rotY = relX * sinA + relY * cosA;
                      nextMap[id] = (
                        x: (_groupCenterCanvasPx.dx + rotX) * invW,
                        y: (_groupCenterCanvasPx.dy + rotY) * invH,
                        scale: (base.scale * ratio).clamp(0.12, 7.0).toDouble(),
                        rotation: base.rotation + deltaAngle,
                      );
                    });
                    notifier.transformSelectedLayers(nextMap, commit: false);
                  } else if (_pinchElementId != null) {
                    final targetId = _pinchElementId!;
                    final nextScale = (_pinchElementBaseScale * ratio)
                        .clamp(0.12, 7.0)
                        .toDouble();
                    double nextRot = _pinchElementBaseRotation + deltaAngle;
                    if (_pinchRotationUnlocked) {
                      const snapStep = math.pi / 2;
                      final nearest = (nextRot / snapStep).round() * snapStep;
                      if ((nextRot - nearest).abs() < 0.055) {
                        nextRot = nearest;
                      }
                    }
                    notifier.updateLayer(
                      targetId,
                      (l) => l.copyWith(scale: nextScale, rotation: nextRot),
                      commit: false,
                    );
                  }
                  return;
                }

                // A. Silky 60-120fps 2-Finger Workspace Pinch-Zoom & Pan
                if (_pinchZoomActive &&
                    _activeTouchMap.length >= 2 &&
                    !isDrawMode &&
                    !isInnerCropActive) {
                  final pts = _activeTouchMap.values.take(2).toList();
                  final centroid = (pts[0] + pts[1]) * 0.5;
                  final span = math.max(12.0, (pts[0] - pts[1]).distance);
                  final scaleDelta = span / _pinchStartSpan;

                  final inv = Matrix4.tryInvert(_pinchBaseMatrix);
                  if (inv == null) return;
                  final scenePt =
                      MatrixUtils.transformPoint(inv, _pinchStartCentroid);
                  final s0 = _pinchBaseMatrix.getMaxScaleOnAxis();
                  final rawScale = s0 * scaleDelta;
                  // Hard floor at 100% (1.0): artboard NEVER shrinks below default 100%!
                  final nextScale = rawScale.clamp(1.0, 5.5).toDouble();

                  if (nextScale <= 1.001) {
                    _viewerController.value = Matrix4.identity();
                  } else {
                    final double minTx =
                        math.min(0.0, viewW * 0.15 - nextScale * viewW);
                    final double maxTx = math.max(
                        viewW * 0.85, viewW - nextScale * viewW * 0.15);
                    final double minTy =
                        math.min(0.0, viewH * 0.15 - nextScale * viewH);
                    final double maxTy = math.max(
                        viewH * 0.85, viewH - nextScale * viewH * 0.15);

                    final double tx = (centroid.dx - nextScale * scenePt.dx)
                        .clamp(minTx, maxTx)
                        .toDouble();
                    final double ty = (centroid.dy - nextScale * scenePt.dy)
                        .clamp(minTy, maxTy)
                        .toDouble();

                    _viewerController.value = Matrix4.identity()
                      ..setEntry(0, 0, nextScale)
                      ..setEntry(1, 1, nextScale)
                      ..setEntry(0, 3, tx)
                      ..setEntry(1, 3, ty);
                  }

                  // During pinch-zoom, _viewerController already transforms at 120fps without
                  // rebuilding the widget tree! Only sync Riverpod state mid-pinch when
                  // rulers/grid are visible (final zoom always syncs on finger lift).
                  if (state.showGrid &&
                      (nextScale - ref.read(editorProvider).canvasZoom).abs() >=
                          0.25) {
                    notifier.setZoom(nextScale);
                  }

                  // Pinching inward at 100% keeps the artboard locked at 100% and opens Pages Overview on release!
                  if (widget.onOpenPagesOverview != null &&
                      _interactionStartZoom <= 1.15) {
                    final showHint = rawScale < 0.88;
                    final ready = _pinchPagesReady
                        ? rawScale <= 0.80
                        : rawScale <= 0.68;
                    if (showHint != _showingPinchPagesHint ||
                        ready != _pinchPagesReady) {
                      setState(() {
                        _showingPinchPagesHint = showHint;
                        _pinchPagesReady = ready;
                      });
                    }
                  }
                  return;
                }

                // B. Conflict-free 1-Finger Horizontal Page Swipe at 100% Zoom
                if (_activeTouchMap.length == 1 &&
                    !_multiTouchWorkspaceLatch &&
                    canSwipePages) {
                  final nowMs = e.timeStamp.inMilliseconds;
                  final dt = math.max(1, nowMs - _swipeLastMs);
                  final dxStep = e.localPosition.dx - _swipePrevPos.dx;
                  _swipeVelX = (dxStep / dt) * 1000.0;
                  _swipePrevPos = e.localPosition;
                  _swipeLastMs = nowMs;

                  if (!_swipeAxisDecided) {
                    final totalDx = (e.localPosition.dx - _swipeStartPos.dx).abs();
                    final totalDy = (e.localPosition.dy - _swipeStartPos.dy).abs();
                    if (totalDx > 14.0 || totalDy > 14.0) {
                      _swipeAxisDecided = true;
                      if (totalDx > totalDy * 1.25) {
                        setState(() {
                          _isSwipingPage = true;
                          _pageSwipeOffsetX = 0.0;
                        });
                      }
                    }
                  } else if (_isSwipingPage) {
                    final rawNext = _pageSwipeOffsetX + dxStep;
                    final goingNext = isRtl ? rawNext > 0 : rawNext < 0;
                    final hasTarget = goingNext ? hasNextPage : hasPrevPage;
                    final factor = hasTarget ? 0.88 : 0.30;
                    setState(() {
                      _pageSwipeOffsetX =
                          (_pageSwipeOffsetX + dxStep * factor)
                              .clamp(-180.0, 180.0);
                    });
                  }
                }
              },
              onPointerUp: (e) {
                _activeTouchMap.remove(e.pointer);
                _activeGlobalTouchMap.remove(e.pointer);
                _activePointers = _activeTouchMap.length;

                // Finish 2-finger selected-element scale/rotate cleanly
                if (_pinchElementActive && _activeTouchMap.length < 2) {
                  _pinchElementActive = false;
                  _pinchElementId = null;
                  _pinchRotationUnlocked = false;
                  if (_isResizingHandle) {
                    setState(() => _isResizingHandle = false);
                  }
                  notifier.commitTransientEdit('Transform Element');
                }

                // Finish 2-finger pinch-zoom cleanly
                if (_pinchZoomActive && _activeTouchMap.length < 2) {
                  _pinchZoomActive = false;
                  final zoom = _viewerController.value.getMaxScaleOnAxis();
                  final shouldOpenPages = _pinchPagesReady &&
                      _interactionStartZoom <= 1.15 &&
                      widget.onOpenPagesOverview != null &&
                      !isDrawMode &&
                      !isInnerCropActive;

                  if (_showingPinchPagesHint || _pinchPagesReady) {
                    setState(() {
                      _showingPinchPagesHint = false;
                      _pinchPagesReady = false;
                    });
                  }

                  if (zoom <= 1.02) {
                    _viewerController.value = Matrix4.identity();
                    notifier.setZoom(1.0);
                  } else {
                    notifier.setZoom(zoom);
                  }

                  if (shouldOpenPages) {
                    widget.onOpenPagesOverview!.call();
                  }
                }

                // Finish 1-finger page swipe cleanly
                if (_isSwipingPage && _activeTouchMap.isEmpty) {
                  final dx = _pageSwipeOffsetX;
                  final vx = _swipeVelX;
                  final bool triggered = dx.abs() > 54.0 || vx.abs() > 380.0;
                  final double dirSign = dx.abs() > 8.0 ? dx : vx;
                  final bool goingNext = isRtl ? dirSign > 0 : dirSign < 0;

                  if (triggered && goingNext && hasNextPage) {
                    notifier.switchToPage(curIdx + 1);
                    setState(() {
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                      _pageEnterSlideDir = isRtl ? -1 : 1;
                      _pageEnterAnimSeq++;
                    });
                  } else if (triggered && !goingNext && hasPrevPage) {
                    notifier.switchToPage(curIdx - 1);
                    setState(() {
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                      _pageEnterSlideDir = isRtl ? 1 : -1;
                      _pageEnterAnimSeq++;
                    });
                  } else if (goingNext && !hasNextPage && dx.abs() > 110.0) {
                    notifier.addBlankPage();
                    setState(() {
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                      _pageEnterSlideDir = isRtl ? -1 : 1;
                      _pageEnterAnimSeq++;
                    });
                  } else {
                    setState(() {
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                    });
                  }
                }

                if (_activeTouchMap.isEmpty) {
                  _multiTouchWorkspaceLatch = false;
                }
              },
              onPointerCancel: (e) {
                _activeTouchMap.remove(e.pointer);
                _activeGlobalTouchMap.remove(e.pointer);
                _activePointers = _activeTouchMap.length;
                if (_activeTouchMap.length < 2) {
                  if (_pinchElementActive) {
                    _pinchElementActive = false;
                    _pinchElementId = null;
                    _pinchRotationUnlocked = false;
                    if (_isResizingHandle) {
                      setState(() => _isResizingHandle = false);
                    }
                    notifier.commitTransientEdit('Transform Element');
                  }
                  if (_pinchZoomActive) {
                    _pinchZoomActive = false;
                    final zoom = _viewerController.value.getMaxScaleOnAxis();
                    if (zoom < 0.98) {
                      _viewerController.value = Matrix4.identity();
                      notifier.setZoom(1.0);
                    } else {
                      notifier.setZoom(zoom);
                    }
                  }
                }
                if (_activeTouchMap.isEmpty) {
                  _multiTouchWorkspaceLatch = false;
                  if (_isSwipingPage ||
                      _pageSwipeOffsetX != 0.0 ||
                      _showingPinchPagesHint ||
                      _pinchPagesReady) {
                    setState(() {
                      _isSwipingPage = false;
                      _pageSwipeOffsetX = 0.0;
                      _showingPinchPagesHint = false;
                      _pinchPagesReady = false;
                    });
                  }
                }
              },
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                // Keep the artboard at 100% EXACT full size when keyboard opens!
                // Only gently pan upward if the text being edited would sit behind the keyboard.
                Builder(
                  builder: (ctx) {
                    double kbShiftY = 0.0;
                    if (isInlineEditingText &&
                        selectedLayer != null &&
                        selectedLayer.type == LayerType.text) {
                      final double kbBottom = MediaQuery.viewInsetsOf(ctx).bottom;
                      if (kbBottom > 20.0) {
                        final txtBox =
                            _layerBoxSize(selectedLayer, scaleFactor, canvasSize);
                        final vBottom = MatrixUtils.transformPoint(
                          _viewerController.value,
                          Offset(
                            stageOriginX + workspacePad + selectedLayer.x * canvasW,
                            stageOriginY +
                                workspacePadY +
                                selectedLayer.y * canvasH +
                                txtBox.height * 0.5,
                          ),
                        ).dy;
                        final double dockHeight =
                            71.0 + MediaQuery.paddingOf(ctx).bottom;
                        final double coveredByKb =
                            math.max(0.0, (kbBottom + 58.0) - dockHeight) +
                                18.0;
                        final double safeLimitY =
                            (viewH - coveredByKb).clamp(72.0, viewH);
                        if (vBottom > safeLimitY) {
                          kbShiftY = (vBottom - safeLimitY)
                              .clamp(0.0, viewH * 0.65)
                              .toDouble();
                        }
                      }
                    }

                    return TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: kbShiftY),
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      builder: (_, shiftY, child) => Transform.translate(
                        offset: Offset(0, -shiftY),
                        child: child,
                      ),
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey('page_slide_$_pageEnterAnimSeq'),
                        tween: Tween<double>(
                          begin: _pageEnterSlideDir * 44.0,
                          end: 0.0,
                        ),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        builder: (_, animDx, child) => Transform.translate(
                          offset: Offset(_pageSwipeOffsetX + animDx, 0),
                          child: child,
                        ),
                        child: ClipRect(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () {
                              if (!isDrawMode) {
                                dismissCanvasFocusAndSelection();
                              }
                            },
                            // 1-finger pan on empty workspace whenever zoomed in (> 102%)
                            onPanStart: (!isDrawMode && !isInnerCropActive)
                                ? (d) {
                                    if (_multiTouchWorkspaceLatch ||
                                        _activePointers >= 2) {
                                      return;
                                    }
                                    _bgPanBaseMatrix =
                                        Matrix4.copy(_viewerController.value);
                                    _bgPanStartGlobal = d.globalPosition;
                                  }
                                : null,
                            onPanUpdate: (!isDrawMode && !isInnerCropActive)
                                ? (d) {
                                    if (_multiTouchWorkspaceLatch ||
                                        _activePointers >= 2) {
                                      return;
                                    }
                                    final sc =
                                        _bgPanBaseMatrix.getMaxScaleOnAxis();
                                    if (sc <= 1.02) return;
                                    final delta =
                                        d.globalPosition - _bgPanStartGlobal;
                                    final minTx =
                                        math.min(0.0, viewW * 0.15 - sc * viewW);
                                    final maxTx = math.max(
                                        viewW * 0.85, viewW - sc * viewW * 0.15);
                                    final minTy =
                                        math.min(0.0, viewH * 0.15 - sc * viewH);
                                    final maxTy = math.max(
                                        viewH * 0.85, viewH - sc * viewH * 0.15);

                                    final tx = (_bgPanBaseMatrix.entry(0, 3) +
                                            delta.dx)
                                        .clamp(minTx, maxTx)
                                        .toDouble();
                                    final ty = (_bgPanBaseMatrix.entry(1, 3) +
                                            delta.dy)
                                        .clamp(minTy, maxTy)
                                        .toDouble();

                                    _viewerController.value = Matrix4.identity()
                                      ..setEntry(0, 0, sc)
                                      ..setEntry(1, 1, sc)
                                      ..setEntry(0, 3, tx)
                                      ..setEntry(1, 3, ty);
                                  }
                                : null,
                            child: ValueListenableBuilder<Matrix4>(
                              valueListenable: _viewerController,
                              child: SizedBox(
                                width: viewW,
                                height: viewH,
                                child: Center(child: stage),
                              ),
                              builder: (_, matrix, child) => Transform(
                                transform: matrix,
                                alignment: Alignment.topLeft,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),

                // Full-viewport Inner Photo Crop gesture layer:
                // Lets the user pinch-to-zoom and drag the photo inside its frame
                // smoothly from ANYWHERE on screen — even outside the frame or design boundaries!
                if (isInnerCropActive &&
                    state.innerCropLayer != null &&
                    state.innerCropLayer!.type == LayerType.image &&
                    !state.innerCropLayer!.locked)
                  Positioned.fill(
                    child: Builder(
                      builder: (_) {
                        final cropLayer = state.innerCropLayer!;
                        final cropBox = _layerBoxSize(
                          cropLayer,
                          scaleFactor,
                          canvasSize,
                        );
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (details) {
                            // Only exit inner crop if tapping OUTSIDE the active photo frame
                            final inv =
                                Matrix4.tryInvert(_viewerController.value);
                            if (inv == null) {
                              notifier.exitInnerCrop();
                              return;
                            }
                            final childPt = MatrixUtils.transformPoint(
                              inv,
                              details.localPosition,
                            );
                            final cx = stageOriginX +
                                workspacePad +
                                cropLayer.x * canvasW;
                            final cy = stageOriginY +
                                workspacePadY +
                                cropLayer.y * canvasH;
                            final dx = childPt.dx - cx;
                            final dy = childPt.dy - cy;
                            final cosA = math.cos(-cropLayer.rotation);
                            final sinA = math.sin(-cropLayer.rotation);
                            final rx = dx * cosA - dy * sinA;
                            final ry = dx * sinA + dy * cosA;
                            if (rx.abs() > cropBox.width * 0.5 ||
                                ry.abs() > cropBox.height * 0.5) {
                              notifier.exitInnerCrop();
                            }
                          },
                          onDoubleTap: () => notifier.exitInnerCrop(),
                          onScaleStart: (details) {
                            notifier.beginTransientEdit();
                            _startFocal = details.focalPoint;
                            _innerBaseScale = cropLayer.imageScale;
                            _innerBaseOffset = Offset(
                              cropLayer.imageOffsetX,
                              cropLayer.imageOffsetY,
                            );
                          },
                          onScaleUpdate: (details) {
                            final viewZoom = _viewerController.value
                                .getMaxScaleOnAxis()
                                .clamp(0.4, 5.0);
                            final delta =
                                (details.focalPoint - _startFocal) / viewZoom;
                            final cosA = math.cos(-cropLayer.rotation);
                            final sinA = math.sin(-cropLayer.rotation);
                            final localDx = delta.dx * cosA - delta.dy * sinA;
                            final localDy = delta.dx * sinA + delta.dy * cosA;

                            final nextScale =
                                (_innerBaseScale * details.scale)
                                    .clamp(1.0, 5.0);
                            final geom = computeCanvaPhotoGeometry(
                              frameWidth: cropBox.width,
                              frameHeight: cropBox.height,
                              photoAspect: resolvedPhotoAspect(
                                cropLayer.imagePath,
                                cropLayer.imageAspectRatio,
                              ),
                              imageScale: nextScale,
                              imageOffsetX: _innerBaseOffset.dx +
                                  (cropBox.width > 0
                                      ? localDx / cropBox.width
                                      : 0.0),
                              imageOffsetY: _innerBaseOffset.dy +
                                  (cropBox.height > 0
                                      ? localDy / cropBox.height
                                      : 0.0),
                            );
                            final nextOx = cropBox.width > 0
                                ? (geom.dx / cropBox.width)
                                : 0.0;
                            final nextOy = cropBox.height > 0
                                ? (geom.dy / cropBox.height)
                                : 0.0;

                            notifier.updateLayer(
                              cropLayer.id,
                              (l) => l.copyWith(
                                imageScale: nextScale,
                                imageOffsetX: nextOx,
                                imageOffsetY: nextOy,
                              ),
                              commit: false,
                            );
                          },
                          onScaleEnd: (_) {
                            notifier.commitTransientEdit('Inner Photo Crop');
                          },
                        );
                      },
                    ),
                  ),

                // Subtle pull-past-last-page "+ New Page" cue while dragging deeply past end
                if (_isSwipingPage &&
                    !hasNextPage &&
                    (isRtl ? _pageSwipeOffsetX > 46 : _pageSwipeOffsetX < -46))
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: isRtl ? 14 : null,
                    right: isRtl ? null : 14,
                    child: IgnorePointer(
                      child: Center(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 120),
                          opacity:
                              (_pageSwipeOffsetX.abs() / 110.0).clamp(0.25, 1.0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 8),
                            decoration: BoxDecoration(
                              color: (_pageSwipeOffsetX.abs() > 110.0
                                      ? AppColors.primaryViolet
                                      : AppColors.cardSurface(isDark))
                                  .withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.45),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.16),
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  size: 16,
                                  color: _pageSwipeOffsetX.abs() > 110.0
                                      ? Colors.white
                                      : AppColors.primaryViolet,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  s.isAr ? 'صفحة جديدة' : 'New Page',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: _pageSwipeOffsetX.abs() > 110.0
                                        ? Colors.white
                                        : AppColors.primaryViolet,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // ZOOM-INVARIANT VIEWPORT OVERLAYS:
                // Always razor-sharp, constant readable size, and strictly inside the screen
                // even when zoomed in 4.5x!
                ValueListenableBuilder<Matrix4>(
                  valueListenable: _viewerController,
                  builder: (context, viewMatrix, _) {
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // 4b. Pro Physical Centimeter Rulers (Top + Left, Zoom-Invariant!) & Live Element Coordinate Tracker
                        if (state.showGrid && !isDrawMode)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _ViewportCmRulersPainter(
                                  isDark: isDark,
                                  unitLabel: s.isAr ? 'سم' : 'cm',
                                  artboardOriginInView:
                                      MatrixUtils.transformPoint(
                                    viewMatrix,
                                    Offset(
                                      stageOriginX + workspacePad,
                                      stageOriginY + workspacePadY,
                                    ),
                                  ),
                                  artboardSizeInView: Size(
                                    canvasW * viewMatrix.getMaxScaleOnAxis(),
                                    canvasH * viewMatrix.getMaxScaleOnAxis(),
                                  ),
                                  totalCmW: state.canvasWidth /
                                      CanvasPresets.pxPerCm300Dpi,
                                  totalCmH: state.canvasHeight /
                                      CanvasPresets.pxPerCm300Dpi,
                                  selectedBoundsNorm: selectedLayer != null &&
                                          selectedLayer.visible
                                      ? () {
                                          final Rect r = state
                                                      .selectedLayers.length >=
                                                  2
                                              ? _computeGroupBounds(
                                                  state.selectedLayers,
                                                  canvasSize,
                                                  scaleFactor,
                                                )
                                              : Rect.fromCenter(
                                                  center: Offset(
                                                    selectedLayer.x * canvasW,
                                                    selectedLayer.y * canvasH,
                                                  ),
                                                  width: _layerBoxSize(
                                                    selectedLayer,
                                                    scaleFactor,
                                                    canvasSize,
                                                  ).width,
                                                  height: _layerBoxSize(
                                                    selectedLayer,
                                                    scaleFactor,
                                                    canvasSize,
                                                  ).height,
                                                );
                                          return Rect.fromLTRB(
                                            r.left / math.max(1.0, canvasW),
                                            r.top / math.max(1.0, canvasH),
                                            r.right / math.max(1.0, canvasW),
                                            r.bottom / math.max(1.0, canvasH),
                                          );
                                        }()
                                      : null,
                                ),
                              ),
                            ),
                          ),

                        // 4c. Live Physical Centimeter Position HUD while Grid/Rulers are ON and an element is selected/moving!
                        if (state.showGrid &&
                            !isDrawMode &&
                            !isInlineEditingText &&
                            selectedLayer != null &&
                            selectedLayer.visible &&
                            !_isResizingHandle &&
                            !_isRotatingHandle)
                          _buildGridCoordinatesHud(
                            s: s,
                            state: state,
                            layer: selectedLayer,
                            canvasSize: canvasSize,
                            scaleFactor: scaleFactor,
                          ),

                        // 5. Minimal Canva-Style Floating Mini-Bar (hides automatically while inline-typing, moving, resizing, rotating, or swiping pages!)
                        if (!isDrawMode &&
                            !isInlineEditingText &&
                            selectedLayer != null &&
                            selectedLayer.visible &&
                            state.innerCropLayerId != selectedLayer.id &&
                            !_isMovingLayer &&
                            !_isSwipingPage &&
                            !_isResizingHandle &&
                            !_isRotatingHandle)
                          _buildFlexibleMiniBar(
                            state: state,
                            layer: selectedLayer,
                            canvasSize: canvasSize,
                            scaleFactor: scaleFactor,
                            padX: workspacePad,
                            padY: workspacePadY,
                            stageOriginX: stageOriginX,
                            stageOriginY: stageOriginY,
                            viewMatrix: viewMatrix,
                            viewW: viewW,
                            viewH: viewH,
                          ),

                        // 5b. Quick Floating Paste Pill whenever clipboard has cut/copied item(s) and nothing is selected
                        if (!isDrawMode &&
                            selectedLayer == null &&
                            notifier.hasClipboardLayers)
                          Positioned(
                            top: 12,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Material(
                                color: Colors.transparent,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: AppColors.cardSurface(
                                      Theme.of(context).brightness ==
                                          Brightness.dark,
                                    ).withValues(alpha: 0.96),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(
                                      color: AppColors.primaryViolet
                                          .withValues(alpha: 0.45),
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            Colors.black.withValues(alpha: 0.16),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        borderRadius: BorderRadius.circular(99),
                                        onTap: () {
                                          notifier.pasteClipboardLayers();
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.content_paste_rounded,
                                                size: 16,
                                                color: AppColors.primaryViolet,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                s.isAr ? 'لصق هنا' : 'Paste here',
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.primaryViolet,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        borderRadius: BorderRadius.circular(99),
                                        onTap: () {
                                          notifier.clearClipboard();
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 15,
                                            color: AppColors.textMuted(
                                              Theme.of(context).brightness ==
                                                  Brightness.dark,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // 6. Live Zoom-Free Floating Dimensions / Angle Tooltip while Resizing or Rotating!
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
                            stageOriginX: stageOriginX,
                            stageOriginY: stageOriginY,
                            viewMatrix: viewMatrix,
                            viewW: viewW,
                            viewH: viewH,
                          ),

                        // 7. Live Pinch-In Visual Cue for Pages Overview (arm -> release!)
                        if (_showingPinchPagesHint)
                          Positioned(
                            top: 12,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: (_pinchPagesReady
                                            ? AppColors.secondaryTeal
                                            : AppColors.primaryViolet)
                                        .withValues(alpha: 0.95),
                                    borderRadius: BorderRadius.circular(99),
                                    boxShadow: [
                                      BoxShadow(
                                        color: (_pinchPagesReady
                                                ? AppColors.secondaryTeal
                                                : AppColors.primaryViolet)
                                            .withValues(alpha: 0.35),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _pinchPagesReady
                                            ? Icons.check_circle_rounded
                                            : Icons.auto_awesome_motion_rounded,
                                        size: 15,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _pinchPagesReady
                                            ? (s.isAr
                                                ? 'افلت يدك الآن لفتح الصفحات'
                                                : 'Release now to open pages')
                                            : (s.isAr
                                                ? 'ضم أصابعك أكثر لفتح الصفحات'
                                                : 'Pinch in further for pages'),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
            );
          },
        ),

        // Multi-Select Active Banner (shows count + 1-tap Group / Done)
        if (state.multiSelectMode && !isInnerCropActive)
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                    Flexible(
                      child: Text(
                        state.selectedCount >= 2
                            ? (s.isAr
                                ? 'محدد (${state.selectedCount})'
                                : 'Selected (${state.selectedCount})')
                            : (s.isAr
                                ? 'اضغط على عناصر أخرى للتحديد'
                                : 'Tap more elements to select'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                    if (state.selectedCount >= 2) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          if (state.isSelectionGrouped) {
                            notifier.ungroupSelectedLayers();
                          } else {
                            notifier.groupSelectedLayers();
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 4),
                          decoration: BoxDecoration(
                            gradient: AppColors.primaryGradient,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.group_work_rounded,
                                  size: 13.5, color: Colors.white),
                              const SizedBox(width: 4),
                              Text(
                                state.isSelectionGrouped
                                    ? (s.isAr ? 'فك التجميع' : 'Ungroup')
                                    : (s.isAr ? 'تجميع' : 'Group'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () {
                        notifier.toggleMultiSelectMode();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          s.done,
                          style: TextStyle(
                            color: AppColors.textPrimary(isDark),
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

        // Modern Canva-Style Centered Pages Pill: Clear 1-Tap [🗂 1/N] Button + Dots + Quick Add (+)
        if (!isInnerCropActive &&
            !isInlineEditingText &&
            widget.onOpenPagesOverview != null)
          Positioned(
            bottom: 10,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: AppColors.borderSubtle(isDark).withValues(alpha: 0.8),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.34 : 0.10),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Dedicated 1-tap Pages Overview trigger pill
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        widget.onOpenPagesOverview!.call();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          gradient: AppColors.primaryGradient,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.auto_awesome_motion_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${state.currentPageIndex.clamp(0, state.pageCount - 1) + 1}/${state.pageCount}',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (state.pageCount > 1) ...[
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 165),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: List.generate(state.pageCount, (idx) {
                              final active = idx == state.currentPageIndex;
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  if (active) {
                                    widget.onOpenPagesOverview!.call();
                                  } else {
                                    final isRtl = Directionality.of(context) ==
                                        TextDirection.rtl;
                                    final goingNext =
                                        idx > state.currentPageIndex;
                                    notifier.switchToPage(idx);
                                    setState(() {
                                      _pageEnterSlideDir = goingNext
                                          ? (isRtl ? -1 : 1)
                                          : (isRtl ? 1 : -1);
                                      _pageEnterAnimSeq++;
                                    });
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 3, vertical: 5),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    width: active ? 18.0 : 6.5,
                                    height: 6.5,
                                    decoration: BoxDecoration(
                                      gradient: active
                                          ? AppColors.primaryGradient
                                          : null,
                                      color: active
                                          ? null
                                          : AppColors.textMuted(isDark)
                                              .withValues(alpha: 0.42),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 5),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        final isRtl =
                            Directionality.of(context) == TextDirection.rtl;
                        notifier.addBlankPage();
                        setState(() {
                          _pageEnterSlideDir = isRtl ? -1 : 1;
                          _pageEnterAnimSeq++;
                        });
                      },
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: AppColors.primaryViolet,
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
            if (multiSelectMode) {
              notifier.toggleLayerInSelection(layer.id);
              return;
            }
            _lastBodyTapLayerId = layer.id;
            _lastBodyTapMs = DateTime.now().millisecondsSinceEpoch;
            notifier.selectLayer(layer.id);
            if (layer.type == LayerType.image && layer.imagePath == null) {
              _pickPhotoIntoLayer(layer);
            }
          },
          onLongPress: () {
            // Long-press any other element to multi-select it immediately!
            notifier.toggleLayerInSelection(layer.id);
          },
          child: isMultiSelected
              ? Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: multiSelectMode
                          ? AppColors.secondaryTeal
                          : AppColors.primaryViolet.withValues(alpha: 0.45),
                      width: multiSelectMode ? 2.2 : 1.1,
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: multiSelectMode
                      ? Align(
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
                        )
                      : null,
                )
              : const SizedBox.expand(),
        ),
      ),
    );
  }

  /// Computes the tight axis-aligned bounding box in canvas pixels covering ALL rotated members of a Group.
  Rect _computeGroupBounds(
    List<EditorLayer> members,
    Size canvasSize,
    double scaleFactor,
  ) {
    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;

    for (final m in members) {
      final box = _layerBoxSize(m, scaleFactor, canvasSize);
      final cx = m.x * canvasSize.width;
      final cy = m.y * canvasSize.height;
      final hw = box.width * 0.5;
      final hh = box.height * 0.5;
      final cosR = math.cos(m.rotation);
      final sinR = math.sin(m.rotation);

      for (final sx in const [-1.0, 1.0]) {
        for (final sy in const [-1.0, 1.0]) {
          final lx = sx * hw;
          final ly = sy * hh;
          final px = cx + lx * cosR - ly * sinR;
          final py = cy + lx * sinR + ly * cosR;
          if (px < minX) minX = px;
          if (px > maxX) maxX = px;
          if (py < minY) minY = py;
          if (py > maxY) maxY = py;
        }
      }
    }

    if (!minX.isFinite || !minY.isFinite) {
      return Rect.fromCenter(
        center: Offset(canvasSize.width * 0.5, canvasSize.height * 0.5),
        width: 120,
        height: 120,
      );
    }
    return Rect.fromLTRB(
      minX,
      minY,
      math.max(maxX, minX + 24),
      math.max(maxY, minY + 24),
    );
  }

  /// Unified Canva-style Group Bounding Box with:
  /// - 1-finger drag anywhere inside to move ALL grouped items together (with magnetic snap!)
  /// - 4 forgiving 54x54 corner handles to proportionally scale ALL grouped items around the pinned opposite corner!
  /// - Bottom Rotate (↻) handle to rotate ALL grouped items smoothly around the group center!
  /// - Bottom Remote Move (✥) handle to move the entire group without covering it!
  Widget _buildSelectedGroupControls({
    required EditorState state,
    required List<EditorLayer> members,
    required Size canvasSize,
    required double scaleFactor,
    required double padX,
    required double padY,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    final groupRect = _computeGroupBounds(members, canvasSize, scaleFactor);
    final allLocked = members.every((m) => m.locked);
    final memberIds = members.map((m) => m.id).toSet();

    const double handlePadX = 48.0;
    const double handlePadTop = 44.0;
    const double handlePadBottom = 78.0;

    final boxW = groupRect.width;
    final boxH = groupRect.height;
    final totalW = math.max(boxW + handlePadX * 2, 136.0);
    final totalH = boxH + handlePadTop + handlePadBottom;
    final boxLeftInTotal = (totalW - boxW) / 2.0;

    final cx = padX + groupRect.center.dx;
    final cy = padY + groupRect.center.dy;
    final boxCenterOffsetY = handlePadTop + boxH / 2;
    final double invZoom =
        (1.0 / math.max(1.0, state.canvasZoom)).clamp(0.28, 1.0).toDouble();

    void startGroupMove(Offset globalPos) {
      if (allLocked || _multiTouchWorkspaceLatch || _activePointers >= 2) return;
      setState(() => _isMovingLayer = true);
      notifier.beginTransientEdit();
      _startFocal = globalPos;
      _baseLayerPos = Offset(
        groupRect.center.dx / math.max(1.0, canvasSize.width),
        groupRect.center.dy / math.max(1.0, canvasSize.height),
      );
      _multiBasePositions = {
        for (final m in members) m.id: Offset(m.x, m.y),
      };
    }

    void updateGroupMove(Offset globalPos) {
      if (allLocked ||
          !_isMovingLayer ||
          _multiTouchWorkspaceLatch ||
          _activePointers >= 2) {
        return;
      }
      final zoom =
          _viewerController.value.getMaxScaleOnAxis().clamp(0.4, 5.0);
      final delta = (globalPos - _startFocal) / zoom;
      final snapped = _applyMagneticSnap(
        state: ref.read(editorProvider),
        excludeIds: memberIds,
        rawX: _baseLayerPos.dx + delta.dx / math.max(1.0, canvasSize.width),
        rawY: _baseLayerPos.dy + delta.dy / math.max(1.0, canvasSize.height),
        boxSize: Size(boxW, boxH),
        canvasSize: canvasSize,
        scaleFactor: scaleFactor,
      );
      notifier.moveSelectedLayersBy(
        snapped.dx - _baseLayerPos.dx,
        snapped.dy - _baseLayerPos.dy,
        basePositions: _multiBasePositions,
        commit: false,
      );
    }

    void endGroupMove() {
      if (_isMovingLayer) setState(() => _isMovingLayer = false);
      if (allLocked) return;
      _clearSnapGuides();
      notifier.commitTransientEdit('Move Group');
    }

    return Positioned(
      left: cx - totalW / 2,
      top: cy - boxCenterOffsetY,
      width: totalW,
      height: totalH,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Unified Group Body Drag Area (tapping any unselected element visually above/inside selects it immediately!)
          Positioned(
            left: boxLeftInTotal,
            top: handlePadTop,
            width: boxW,
            height: boxH,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: (details) {
                _trySelectTopUnselectedLayerAt(
                  globalPos: details.globalPosition,
                  state: state,
                  canvasSize: canvasSize,
                  scaleFactor: scaleFactor,
                );
              },
              onPanStart: (d) => startGroupMove(d.globalPosition),
              onPanUpdate: (d) => updateGroupMove(d.globalPosition),
              onPanEnd: (_) => endGroupMove(),
              onPanCancel: () {
                if (_isMovingLayer) setState(() => _isMovingLayer = false);
                _clearSnapGuides();
              },
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: allLocked
                        ? AppColors.proGold
                        : AppColors.primaryViolet,
                    width: 2.0 * invZoom,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
          ),

          if (!allLocked) ...[
            // 4 Unified Group Corner Proportional Scale Handles (54x54 forgiving touch target!)
            Positioned(
              left: boxLeftInTotal - 27,
              top: handlePadTop - 27,
              child: Transform.scale(
                scale: invZoom,
                child: _buildGroupCornerHandle(
                  members: members,
                  groupRect: groupRect,
                  canvasSize: canvasSize,
                  cornerX: -1,
                  cornerY: -1,
                ),
              ),
            ),
            Positioned(
              left: boxLeftInTotal + boxW - 27,
              top: handlePadTop - 27,
              child: Transform.scale(
                scale: invZoom,
                child: _buildGroupCornerHandle(
                  members: members,
                  groupRect: groupRect,
                  canvasSize: canvasSize,
                  cornerX: 1,
                  cornerY: -1,
                ),
              ),
            ),
            Positioned(
              left: boxLeftInTotal - 27,
              top: handlePadTop + boxH - 27,
              child: Transform.scale(
                scale: invZoom,
                child: _buildGroupCornerHandle(
                  members: members,
                  groupRect: groupRect,
                  canvasSize: canvasSize,
                  cornerX: -1,
                  cornerY: 1,
                ),
              ),
            ),
            Positioned(
              left: boxLeftInTotal + boxW - 27,
              top: handlePadTop + boxH - 27,
              child: Transform.scale(
                scale: invZoom,
                child: _buildGroupCornerHandle(
                  members: members,
                  groupRect: groupRect,
                  canvasSize: canvasSize,
                  cornerX: 1,
                  cornerY: 1,
                ),
              ),
            ),

            // Bottom Group Remote Move (✥) + Rotate (↻) Handles (SWAPPED: Move first, Rotate second!)
            Positioned(
              left: totalW / 2 - 54,
              top: handlePadTop + boxH + 14 * invZoom,
              child: Transform.scale(
                scale: invZoom,
                alignment: Alignment.topCenter,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Group Remote Move Handle (Swapped into Rotate's old spot!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: (d) => startGroupMove(d.globalPosition),
                      onPanUpdate: (d) => updateGroupMove(d.globalPosition),
                      onPanEnd: (_) => endGroupMove(),
                      onPanCancel: () {
                        if (_isMovingLayer) {
                          setState(() => _isMovingLayer = false);
                        }
                        _clearSnapGuides();
                      },
                      child: Container(
                        width: 50,
                        height: 50,
                        alignment: Alignment.center,
                        child: Container(
                          width: 34,
                          height: 34,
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
                            size: 18,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Group Rotate Handle (Swapped into Move's old spot!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: (details) {
                        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
                        notifier.beginTransientEdit();
                        setState(() => _isRotatingHandle = true);
                        _groupCenterCanvasPx = groupRect.center;
                        final boxRO = _artboardBoxKey.currentContext
                            ?.findRenderObject() as RenderBox?;
                        _layerGlobalCenter = boxRO != null
                            ? boxRO.localToGlobal(_groupCenterCanvasPx)
                            : details.globalPosition;
                        final v = details.globalPosition - _layerGlobalCenter;
                        _handleStartAngle = math.atan2(v.dy, v.dx);
                        _multiBaseTransforms = {
                          for (final m in members)
                            m.id: (
                              x: m.x,
                              y: m.y,
                              scale: m.scale,
                              rotation: m.rotation,
                            ),
                        };
                      },
                      onPanUpdate: (details) {
                        if (!_isRotatingHandle ||
                            _multiTouchWorkspaceLatch ||
                            _activePointers >= 2) {
                          return;
                        }
                        final v = details.globalPosition - _layerGlobalCenter;
                        final curAngle = math.atan2(v.dy, v.dx);
                        double deltaAngle = curAngle - _handleStartAngle;
                        const snapStep = math.pi / 2;
                        final nearest =
                            (deltaAngle / snapStep).round() * snapStep;
                        if ((deltaAngle - nearest).abs() < 0.05) {
                          deltaAngle = nearest;
                        }
                        final cosA = math.cos(deltaAngle);
                        final sinA = math.sin(deltaAngle);
                        final invW = 1.0 / math.max(1.0, canvasSize.width);
                        final invH = 1.0 / math.max(1.0, canvasSize.height);

                        final nextMap = <String,
                            ({double x, double y, double scale, double rotation})>{};
                        _multiBaseTransforms.forEach((id, base) {
                          final relX =
                              base.x * canvasSize.width - _groupCenterCanvasPx.dx;
                          final relY =
                              base.y * canvasSize.height - _groupCenterCanvasPx.dy;
                          final rotX = relX * cosA - relY * sinA;
                          final rotY = relX * sinA + relY * cosA;
                          nextMap[id] = (
                            x: (_groupCenterCanvasPx.dx + rotX) * invW,
                            y: (_groupCenterCanvasPx.dy + rotY) * invH,
                            scale: base.scale,
                            rotation: base.rotation + deltaAngle,
                          );
                        });
                        notifier.transformSelectedLayers(nextMap, commit: false);
                      },
                      onPanEnd: (_) {
                        setState(() => _isRotatingHandle = false);
                        notifier.commitTransientEdit('Rotate Group');
                      },
                      onPanCancel: () =>
                          setState(() => _isRotatingHandle = false),
                      child: Container(
                        width: 50,
                        height: 50,
                        alignment: Alignment.center,
                        child: Container(
                          width: 34,
                          height: 34,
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
                            size: 18,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupCornerHandle({
    required List<EditorLayer> members,
    required Rect groupRect,
    required Size canvasSize,
    required int cornerX,
    required int cornerY,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: (details) {
        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
        notifier.beginTransientEdit();
        setState(() => _isResizingHandle = true);

        // Pin the OPPOSITE corner of the entire group box!
        _cornerAnchorCanvasPx = Offset(
          cornerX > 0 ? groupRect.left : groupRect.right,
          cornerY > 0 ? groupRect.top : groupRect.bottom,
        );
        final boxRO =
            _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
        _cornerAnchorGlobalPx = boxRO != null
            ? boxRO.localToGlobal(_cornerAnchorCanvasPx)
            : details.globalPosition;
        _handleStartDist = math.max(
          24.0,
          (details.globalPosition - _cornerAnchorGlobalPx).distance,
        );
        _multiBaseTransforms = {
          for (final m in members)
            m.id: (x: m.x, y: m.y, scale: m.scale, rotation: m.rotation),
        };
      },
      onPanUpdate: (details) {
        if (!_isResizingHandle ||
            _multiTouchWorkspaceLatch ||
            _activePointers >= 2) {
          return;
        }
        final dist = math.max(
          18.0,
          (details.globalPosition - _cornerAnchorGlobalPx).distance,
        );
        final ratio = (dist / _handleStartDist).clamp(0.20, 4.5).toDouble();
        final invW = 1.0 / math.max(1.0, canvasSize.width);
        final invH = 1.0 / math.max(1.0, canvasSize.height);

        final nextMap = <String,
            ({double x, double y, double scale, double rotation})>{};
        _multiBaseTransforms.forEach((id, base) {
          final basePx = Offset(
            base.x * canvasSize.width,
            base.y * canvasSize.height,
          );
          final nextPx =
              _cornerAnchorCanvasPx + (basePx - _cornerAnchorCanvasPx) * ratio;
          nextMap[id] = (
            x: nextPx.dx * invW,
            y: nextPx.dy * invH,
            scale: (base.scale * ratio).clamp(0.15, 6.0).toDouble(),
            rotation: base.rotation,
          );
        });
        notifier.transformSelectedLayers(nextMap, commit: false);
      },
      onPanEnd: (_) {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
        notifier.commitTransientEdit('Resize Group');
      },
      onPanCancel: () {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
      },
      child: Container(
        width: 54,
        height: 54,
        alignment: Alignment.center,
        child: Container(
          width: 16,
          height: 16,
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

    const double handlePadX = 48.0;
    const double handlePadTop = 44.0;
    const double handlePadBottom = 78.0;

    final totalW = math.max(box.width + handlePadX * 2, 136.0);
    final totalH = box.height + handlePadTop + handlePadBottom;
    final boxLeftInTotal = (totalW - box.width) / 2.0;

    final cx = padX + layer.x * canvasSize.width;
    final cy = padY + layer.y * canvasSize.height;
    final boxCenterOffsetY = handlePadTop + box.height / 2;

    final supportsEdgeResize = !isInnerCrop &&
        (layer.type == LayerType.image ||
            layer.type == LayerType.shape ||
            (layer.type == LayerType.text && layer.curveAmount.abs() <= 0.05));
    final isMulti = state.selectedCount > 1;
    final bool isEditingThisText =
        layer.type == LayerType.text && state.editingTextLayerId == layer.id;
    // Keep handles & selection outline sleek and constant visual size when zoomed in!
    final double invZoom = (1.0 / math.max(1.0, state.canvasZoom)).clamp(0.28, 1.0).toDouble();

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
          clipBehavior: Clip.none,
          children: [
            // Inner body: Direct On-Canvas Inline Text Field OR Canva Inner Crop OR Normal Move/Tap
            Positioned(
              left: boxLeftInTotal,
              top: handlePadTop,
              width: box.width,
              height: isEditingThisText ? null : box.height,
              child: isEditingThisText
                  ? _buildInlineCanvasTextEditor(
                      layer: layer,
                      boxWidth: box.width,
                      boxMinHeight: box.height,
                      invZoom: invZoom,
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onTapUp: (details) {
                        // 1) If an unselected element sits visually ON TOP of this selected element
                        //    at the tapped point, select that upper element immediately (0ms delay)!
                        if (!isInnerCrop &&
                            _trySelectTopUnselectedLayerAt(
                              globalPos: details.globalPosition,
                              state: state,
                              canvasSize: canvasSize,
                              scaleFactor: scaleFactor,
                            )) {
                          return;
                        }

                        // 2) Double-tapping a text element (whether newly or already selected) opens direct inline on-canvas typing!
                        if (!isInnerCrop &&
                            layer.type == LayerType.text &&
                            !layer.locked) {
                          final nowMs = DateTime.now().millisecondsSinceEpoch;
                          if (_lastBodyTapLayerId == layer.id &&
                              (nowMs - _lastBodyTapMs) <= 380) {
                            _lastBodyTapMs = 0;
                            _lastBodyTapLayerId = null;
                            widget.onEditSelectedText?.call();
                          } else {
                            _lastBodyTapMs = nowMs;
                            _lastBodyTapLayerId = layer.id;
                          }
                          return;
                        }

                        // 3) Empty photo frame -> pick photo; filled photo -> fast 0ms-lag double-tap detection for inner crop!
                        if (layer.type == LayerType.image) {
                          if (!isInnerCrop && layer.imagePath == null) {
                            _pickPhotoIntoLayer(layer);
                            return;
                          }
                          final nowMs = DateTime.now().millisecondsSinceEpoch;
                          if (_lastBodyTapLayerId == layer.id &&
                              (nowMs - _lastBodyTapMs) <= 380) {
                            _lastBodyTapMs = 0;
                            _lastBodyTapLayerId = null;
                            if (isInnerCrop) {
                              notifier.exitInnerCrop();
                            } else {
                              notifier.enterInnerCrop(layer.id);
                            }
                          } else {
                            _lastBodyTapMs = nowMs;
                            _lastBodyTapLayerId = layer.id;
                          }
                        }
                      },
                      onPanStart: isInnerCrop
                    ? null
                    : (details) {
                        if (layer.locked ||
                            _multiTouchWorkspaceLatch ||
                            _activePointers >= 2) {
                          return;
                        }
                        setState(() => _isMovingLayer = true);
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
                        if (layer.locked ||
                            !_isMovingLayer ||
                            _multiTouchWorkspaceLatch ||
                            _activePointers >= 2) {
                          return;
                        }
                        final zoom = _viewerController.value
                            .getMaxScaleOnAxis()
                            .clamp(0.4, 5.5);
                        final delta = (details.globalPosition - _startFocal) / zoom;
                        final snapped = _applyMagneticSnap(
                          state: ref.read(editorProvider),
                          excludeIds: state.effectiveSelectedIds,
                          rawX: _baseLayerPos.dx + delta.dx / canvasSize.width,
                          rawY: _baseLayerPos.dy + delta.dy / canvasSize.height,
                          boxSize: box,
                          canvasSize: canvasSize,
                          scaleFactor: scaleFactor,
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
                        if (_isMovingLayer) {
                          setState(() => _isMovingLayer = false);
                        }
                        if (layer.locked) return;
                        _clearSnapGuides();
                        notifier.commitTransientEdit('Move Layer');
                      },
                onPanCancel: isInnerCrop
                    ? null
                    : () {
                        if (_isMovingLayer) {
                          setState(() => _isMovingLayer = false);
                        }
                        _clearSnapGuides();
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
                          width: (isInnerCrop ? 2.6 : 1.8) * invZoom,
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
            if (!layer.locked && !isInnerCrop && !isEditingThisText) ...[
              // Corner Handles (Generous 54x54 forgiving touch target, sleek 16x16 visual dot!)
              Positioned(
                left: boxLeftInTotal - 27,
                top: handlePadTop - 27,
                child: Transform.scale(
                  scale: invZoom,
                  child: _buildCornerResizeHandle(
                    layer,
                    canvasSize,
                    scaleFactor,
                    cornerX: -1,
                    cornerY: -1,
                  ),
                ),
              ),
              Positioned(
                left: boxLeftInTotal + box.width - 27,
                top: handlePadTop - 27,
                child: Transform.scale(
                  scale: invZoom,
                  child: _buildCornerResizeHandle(
                    layer,
                    canvasSize,
                    scaleFactor,
                    cornerX: 1,
                    cornerY: -1,
                  ),
                ),
              ),
              Positioned(
                left: boxLeftInTotal - 27,
                top: handlePadTop + box.height - 27,
                child: Transform.scale(
                  scale: invZoom,
                  child: _buildCornerResizeHandle(
                    layer,
                    canvasSize,
                    scaleFactor,
                    cornerX: -1,
                    cornerY: 1,
                  ),
                ),
              ),
              Positioned(
                left: boxLeftInTotal + box.width - 27,
                top: handlePadTop + box.height - 27,
                child: Transform.scale(
                  scale: invZoom,
                  child: _buildCornerResizeHandle(
                    layer,
                    canvasSize,
                    scaleFactor,
                    cornerX: 1,
                    cornerY: 1,
                    primary: true,
                  ),
                ),
              ),

              // Anchored One-Sided Edge Handles (Generous touch targets; only shown when wide/tall enough not to crowd corners!)
              if (supportsEdgeResize && box.height > 54) ...[
                Positioned(
                  left: boxLeftInTotal + box.width - 23,
                  top: handlePadTop + box.height / 2 - 26,
                  child: Transform.scale(
                    scale: invZoom,
                    child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                        horizontal: true, sign: 1),
                  ),
                ),
                Positioned(
                  left: boxLeftInTotal - 23,
                  top: handlePadTop + box.height / 2 - 26,
                  child: Transform.scale(
                    scale: invZoom,
                    child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                        horizontal: true, sign: -1),
                  ),
                ),
              ],
              if (supportsEdgeResize && box.width > 54) ...[
                Positioned(
                  left: boxLeftInTotal + box.width / 2 - 26,
                  top: handlePadTop + box.height - 23,
                  child: Transform.scale(
                    scale: invZoom,
                    child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                        horizontal: false, sign: 1),
                  ),
                ),
                Positioned(
                  left: boxLeftInTotal + box.width / 2 - 26,
                  top: handlePadTop - 23,
                  child: Transform.scale(
                    scale: invZoom,
                    child: _buildEdgeHandle(layer, canvasSize, scaleFactor,
                        horizontal: false, sign: -1),
                  ),
                ),
              ],

              // ---- CANVA-STYLE BOTTOM HANDLES: ROTATE (↻) + REMOTE MOVE (✥) ----
              Positioned(
                left: totalW / 2 - 54,
                top: handlePadTop + box.height + 14 * invZoom,
                child: Transform.scale(
                  scale: invZoom,
                  alignment: Alignment.topCenter,
                  child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // CANVA-STYLE REMOTE MOVE HANDLE (✥ — Swapped into Rotate's old spot!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: (details) {
                        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
                        setState(() => _isMovingLayer = true);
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
                        if (!_isMovingLayer ||
                            _multiTouchWorkspaceLatch ||
                            _activePointers >= 2) {
                          return;
                        }
                        final zoom = _viewerController.value
                            .getMaxScaleOnAxis()
                            .clamp(0.4, 5.5);
                        final delta = (details.globalPosition - _startFocal) / zoom;
                        final snapped = _applyMagneticSnap(
                          state: ref.read(editorProvider),
                          excludeIds: state.effectiveSelectedIds,
                          rawX: _baseLayerPos.dx + delta.dx / canvasSize.width,
                          rawY: _baseLayerPos.dy + delta.dy / canvasSize.height,
                          boxSize: box,
                          canvasSize: canvasSize,
                          scaleFactor: scaleFactor,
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
                        if (_isMovingLayer) {
                          setState(() => _isMovingLayer = false);
                        }
                        _clearSnapGuides();
                        notifier.commitTransientEdit('Move Layer');
                      },
                      onPanCancel: () {
                        if (_isMovingLayer) {
                          setState(() => _isMovingLayer = false);
                        }
                        _clearSnapGuides();
                      },
                      child: Container(
                        width: 50,
                        height: 50,
                        alignment: Alignment.center,
                        child: Container(
                          width: 34,
                          height: 34,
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
                            size: 18,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Rotate Handle (↻ — Swapped into Move's old spot!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: (details) {
                        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
                        notifier.beginTransientEdit();
                        setState(() => _isRotatingHandle = true);
                        _layerGlobalCenter =
                            _computeLayerGlobalCenter(layer, canvasSize);
                        final v = details.globalPosition - _layerGlobalCenter;
                        _handleStartAngle = math.atan2(v.dy, v.dx);
                        _handleStartRotation = layer.rotation;
                      },
                      onPanUpdate: (details) {
                        if (!_isRotatingHandle ||
                            _multiTouchWorkspaceLatch ||
                            _activePointers >= 2) {
                          return;
                        }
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
                        width: 50,
                        height: 50,
                        alignment: Alignment.center,
                        child: Container(
                          width: 34,
                          height: 34,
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
                            size: 18,
                            color: AppColors.lightText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Direct on-canvas inline text editor (zero popup dialogs, zero clipping!):
  /// Computes exact on-screen font size directly (no nested Transform.scale crushing),
  /// disables system text-scaling inflation and internal TextField scrolling, and lets
  /// height expand freely so Arabic & Latin glyphs are NEVER clipped while typing!
  Widget _buildInlineCanvasTextEditor({
    required EditorLayer layer,
    required double boxWidth,
    required double boxMinHeight,
    required double invZoom,
  }) {
    final s = AppStrings.of(context);
    final notifier = ref.read(editorProvider.notifier);
    final rawBox = measureTextLayerBox(layer);
    final double effectiveScale = boxWidth / math.max(1.0, rawBox.width);
    final double scaledFontSize =
        (layer.fontSize * effectiveScale).clamp(8.0, 260.0).toDouble();
    final double hPad =
        (layer.backgroundColor != null ? 13.0 : 7.0) * effectiveScale;
    final double vPad = math.max(
      (layer.backgroundColor != null ? 7.0 : 5.0) * effectiveScale,
      scaledFontSize * 0.14,
    );

    final currentText = layer.text ?? '';
    final TextDirection textDir = layer.isRtl == null
        ? (RegExp(r'[\u0600-\u06FF]').hasMatch(
                currentText.isEmpty ? (s.isAr ? 'أ' : 'A') : currentText)
            ? TextDirection.rtl
            : TextDirection.ltr)
        : (layer.isRtl! ? TextDirection.rtl : TextDirection.ltr);

    final fx = layer.textEffect;
    final fxColor = Color(layer.effectColor);
    final intensity = layer.effectIntensity.clamp(0.1, 1.0);
    final bool isNeon = fx == 'neon' || layer.hasGlow;
    final bool isShadow = fx == 'shadow' || layer.hasShadow;

    final shadows = <Shadow>[
      if (isShadow)
        Shadow(
          color: (fx == 'shadow' ? fxColor : Colors.black)
              .withValues(alpha: (0.35 + intensity * 0.55).clamp(0.0, 1.0)),
          blurRadius: (4.0 + intensity * 16.0) * effectiveScale,
          offset: Offset(
            (1.5 + intensity * 3.0) * effectiveScale,
            (2.5 + intensity * 4.5) * effectiveScale,
          ),
        ),
      if (isNeon) ...[
        Shadow(
          color: fxColor.withValues(alpha: 0.95),
          blurRadius: (4.0 + intensity * 6.0) * effectiveScale,
        ),
        Shadow(
          color: fxColor.withValues(alpha: 0.65),
          blurRadius: (12.0 + intensity * 16.0) * effectiveScale,
        ),
      ],
    ];

    final textStyle = resolvePixoraFont(
      layer.fontFamily,
      fontSize: scaledFontSize,
      fontWeight: layer.flutterFontWeight,
      color: Color(layer.color),
      italic: layer.italic,
      underline: layer.underline,
      letterSpacing: layer.letterSpacing * effectiveScale,
      height: layer.lineHeight,
      shadows: shadows.isEmpty ? null : shadows,
    );

    return MediaQuery.withNoTextScaling(
      child: Container(
        width: boxWidth,
        constraints: BoxConstraints(minHeight: boxMinHeight),
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: layer.backgroundColor != null
              ? Color(layer.backgroundColor!)
              : null,
          border: Border.all(
            color: AppColors.primaryViolet,
            width: 2.0 * invZoom,
          ),
          borderRadius: BorderRadius.circular(
            layer.backgroundColor != null ? 12 * effectiveScale : 6,
          ),
        ),
        child: TextField(
          controller: _inlineTextController,
          focusNode: _inlineTextFocusNode,
          autofocus: true,
          minLines: 1,
          maxLines: null,
          expands: false,
          scrollPhysics: const NeverScrollableScrollPhysics(),
          scrollPadding: EdgeInsets.zero,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          textAlign: layer.flutterTextAlign,
          textAlignVertical: TextAlignVertical.center,
          textDirection: textDir,
          cursorColor: AppColors.primaryViolet,
          cursorWidth: 2.2,
          style: textStyle,
          decoration: InputDecoration(
            isDense: true,
            isCollapsed: true,
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(
              vertical: math.max(2.0, scaledFontSize * 0.08),
            ),
            hintText: s.isAr ? 'اكتب نصك هنا...' : 'Type here...',
            hintTextDirection: textDir,
            hintStyle: textStyle.copyWith(
              color: Color(layer.color).withValues(alpha: 0.36),
            ),
          ),
          onChanged: (val) {
            notifier.updateLayer(
              layer.id,
              (l) => l.copyWith(text: val),
              commit: false,
            );
          },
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
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: (d) {
        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
        notifier.beginTransientEdit();
        setState(() => _isResizingHandle = true);
        _edgeStartGlobalPos = d.globalPosition;
        if (layer.type == LayerType.text) {
          final startBox = measureTextLayerBox(layer);
          final naturalBox =
              measureTextLayerBox(layer, overrideHeight: 1.0);
          _edgeStartWidth = startBox.width;
          _edgeStartHeight = startBox.height;
          _edgeStartExtraTextH =
              math.max(0.0, startBox.height - naturalBox.height);
        } else {
          _edgeStartWidth = layer.width;
          _edgeStartHeight = layer.height;
          _edgeStartExtraTextH = 0.0;
        }
        _edgeStartX = layer.x;
        _edgeStartY = layer.y;
        // Snapshot exact uncropped photo geometry in layer units so dragging
        // ANY edge crops ONLY that side while keeping the opposite side frozen!
        if (layer.type == LayerType.image) {
          final pAspect = resolvedPhotoAspect(
            layer.imagePath,
            layer.imageAspectRatio,
          );
          final g0 = computeCanvaPhotoGeometry(
            frameWidth: layer.width,
            frameHeight: layer.height,
            photoAspect: pAspect,
            imageScale: layer.imageScale,
            imageOffsetX: layer.imageOffsetX,
            imageOffsetY: layer.imageOffsetY,
          );
          _edgeStartDrawnW = g0.drawnW;
          _edgeStartDrawnH = g0.drawnH;
          _edgeStartDx = g0.dx;
          _edgeStartDy = g0.dy;
        }
      },
      onPanUpdate: (d) {
        if (!_isResizingHandle ||
            _multiTouchWorkspaceLatch ||
            _activePointers >= 2) {
          return;
        }
        final zoom =
            _viewerController.value.getMaxScaleOnAxis().clamp(0.4, 5.5).toDouble();
        final denom = math.max(0.25, scaleFactor * layer.scale);
        final rawDelta = (d.globalPosition - _edgeStartGlobalPos) / zoom;
        final cosInv = math.cos(-layer.rotation);
        final sinInv = math.sin(-layer.rotation);
        final localDx = rawDelta.dx * cosInv - rawDelta.dy * sinInv;
        final localDy = rawDelta.dx * sinInv + rawDelta.dy * cosInv;

        final freshState = ref.read(editorProvider);
        final targets = _collectAlignmentTargets(
          state: freshState,
          excludeIds: {layer.id},
          canvasSize: canvasSize,
          scaleFactor: scaleFactor,
        );
        const double showTol = 0.004;
        final isUnrotated = layer.rotation.abs() < 0.03;

        double finalW = _edgeStartWidth;
        double finalH = _edgeStartHeight;
        double finalX = _edgeStartX;
        double finalY = _edgeStartY;

        if (horizontal) {
          final double minW = layer.type == LayerType.text
              ? math.max(36.0, layer.fontSize * 0.95 + 18.0)
              : 24.0;
          final rawW = (_edgeStartWidth + (localDx * sign) / denom)
              .clamp(minW, 1400.0)
              .toDouble();
          finalW = rawW;

          if (isUnrotated) {
            final startHalfW =
                (_edgeStartWidth * denom * 0.5) / math.max(1.0, canvasSize.width);
            final anchorEdge =
                sign > 0 ? (_edgeStartX - startHalfW) : (_edgeStartX + startHalfW);
            final rawSpanNorm = (rawW * denom) / math.max(1.0, canvasSize.width);
            final draggedEdge =
                sign > 0 ? (anchorEdge + rawSpanNorm) : (anchorEdge - rawSpanNorm);

            double bestDist = double.infinity;
            double? bestTarget;
            for (final tx in targets.xs) {
              final thresh = (tx <= 0.002 || tx >= 0.998) ? 0.024 : 0.019;
              final dist = (draggedEdge - tx).abs();
              if (dist < thresh && dist < bestDist) {
                final candSpan = sign > 0 ? (tx - anchorEdge) : (anchorEdge - tx);
                if (candSpan > 0.04) {
                  bestDist = dist;
                  bestTarget = tx;
                }
              }
            }
            if (bestTarget != null) {
              final candSpan =
                  sign > 0 ? (bestTarget - anchorEdge) : (anchorEdge - bestTarget);
              finalW = ((candSpan * canvasSize.width) / denom)
                  .clamp(minW, 1400.0)
                  .toDouble();
            }
          }

          // For Text layers: dynamically recompute wrapped line height as width narrows/widens!
          if (layer.type == LayerType.text) {
            final wrapped = measureTextLayerBox(
              layer,
              overrideWidth: finalW,
              overrideHeight: 1.0,
            );
            finalH = (wrapped.height + _edgeStartExtraTextH)
                .clamp(28.0, 2000.0)
                .toDouble();
          }

          final shiftLocalX = (finalW - _edgeStartWidth) * 0.5 * sign;
          final cosR = math.cos(layer.rotation);
          final sinR = math.sin(layer.rotation);
          finalX = (_edgeStartX + (shiftLocalX * cosR * denom) / canvasSize.width)
              .clamp(0.02, 0.98)
              .toDouble();
          finalY = (_edgeStartY + (shiftLocalX * sinR * denom) / canvasSize.height)
              .clamp(0.02, 0.98)
              .toDouble();

          if (isUnrotated) {
            final finalHalfW =
                (finalW * denom * 0.5) / math.max(1.0, canvasSize.width);
            final finalLeft = finalX - finalHalfW;
            final finalRight = finalX + finalHalfW;
            final matchedXs = <double>[];
            for (final tx in targets.xs) {
              if ((finalLeft - tx).abs() < showTol ||
                  (finalRight - tx).abs() < showTol) {
                matchedXs.add(tx);
              }
            }
            _updateSnapGuides(matchedXs, const []);
          }
        } else {
          final double minH = layer.type == LayerType.text
              ? measureTextLayerBox(
                  layer,
                  overrideWidth: _edgeStartWidth,
                  overrideHeight: 1.0,
                ).height
              : 24.0;
          final rawH = (_edgeStartHeight + (localDy * sign) / denom)
              .clamp(minH, 2000.0)
              .toDouble();
          finalH = rawH;

          if (isUnrotated) {
            final startHalfH =
                (_edgeStartHeight * denom * 0.5) / math.max(1.0, canvasSize.height);
            final anchorEdge =
                sign > 0 ? (_edgeStartY - startHalfH) : (_edgeStartY + startHalfH);
            final rawSpanNorm = (rawH * denom) / math.max(1.0, canvasSize.height);
            final draggedEdge =
                sign > 0 ? (anchorEdge + rawSpanNorm) : (anchorEdge - rawSpanNorm);

            double bestDist = double.infinity;
            double? bestTarget;
            for (final ty in targets.ys) {
              final thresh = (ty <= 0.002 || ty >= 0.998) ? 0.024 : 0.019;
              final dist = (draggedEdge - ty).abs();
              if (dist < thresh && dist < bestDist) {
                final candSpan = sign > 0 ? (ty - anchorEdge) : (anchorEdge - ty);
                if (candSpan > 0.04) {
                  bestDist = dist;
                  bestTarget = ty;
                }
              }
            }
            if (bestTarget != null) {
              final candSpan =
                  sign > 0 ? (bestTarget - anchorEdge) : (anchorEdge - bestTarget);
              finalH = ((candSpan * canvasSize.height) / denom)
                  .clamp(minH, 2000.0)
                  .toDouble();
            }
          }

          final shiftLocalY = (finalH - _edgeStartHeight) * 0.5 * sign;
          final cosR = math.cos(layer.rotation);
          final sinR = math.sin(layer.rotation);
          finalX = (_edgeStartX + (-shiftLocalY * sinR * denom) / canvasSize.width)
              .clamp(0.02, 0.98)
              .toDouble();
          finalY = (_edgeStartY + (shiftLocalY * cosR * denom) / canvasSize.height)
              .clamp(0.02, 0.98)
              .toDouble();

          if (isUnrotated) {
            final finalHalfH =
                (finalH * denom * 0.5) / math.max(1.0, canvasSize.height);
            final finalTop = finalY - finalHalfH;
            final finalBottom = finalY + finalHalfH;
            final matchedYs = <double>[];
            for (final ty in targets.ys) {
              if ((finalTop - ty).abs() < showTol ||
                  (finalBottom - ty).abs() < showTol) {
                matchedYs.add(ty);
              }
            }
            _updateSnapGuides(const [], matchedYs);
          }
        }

        // True Canva One-Sided Photo Crop Compensation:
        // Keep the photo pixels FROZEN on screen while the single dragged edge trims/reveals!
        if (layer.type == LayerType.image) {
          final pAspect = resolvedPhotoAspect(
            layer.imagePath,
            layer.imageAspectRatio,
          ).clamp(0.15, 6.0);
          final frameAspect1 = finalW / math.max(1.0, finalH);
          final coverW1 = pAspect > frameAspect1 ? finalH * pAspect : finalW;
          final coverH1 = pAspect > frameAspect1 ? finalH : finalW / pAspect;

          final scaleW = _edgeStartDrawnW / math.max(1.0, coverW1);
          final scaleH = _edgeStartDrawnH / math.max(1.0, coverH1);
          final nextImageScale = math
              .max(1.0, math.max(scaleW, scaleH))
              .clamp(1.0, 5.0)
              .toDouble();
          final drawnW1 = coverW1 * nextImageScale;
          final drawnH1 = coverH1 * nextImageScale;

          final shiftLocalX =
              horizontal ? (finalW - _edgeStartWidth) * 0.5 * sign : 0.0;
          final shiftLocalY =
              horizontal ? 0.0 : (finalH - _edgeStartHeight) * 0.5 * sign;

          final maxDx1 = math.max(0.0, (drawnW1 - finalW) / 2.0);
          final maxDy1 = math.max(0.0, (drawnH1 - finalH) / 2.0);
          final targetDx = (_edgeStartDx - shiftLocalX).clamp(-maxDx1, maxDx1).toDouble();
          final targetDy = (_edgeStartDy - shiftLocalY).clamp(-maxDy1, maxDy1).toDouble();

          final nextOffsetX = finalW > 0 ? targetDx / finalW : 0.0;
          final nextOffsetY = finalH > 0 ? targetDy / finalH : 0.0;

          notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(
              width: finalW,
              height: finalH,
              x: finalX,
              y: finalY,
              imageScale: nextImageScale,
              imageOffsetX: nextOffsetX,
              imageOffsetY: nextOffsetY,
            ),
            commit: false,
          );
        } else {
          notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(
              width: finalW,
              height: finalH,
              x: finalX,
              y: finalY,
            ),
            commit: false,
          );
        }
      },
      onPanEnd: (_) {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
        notifier.commitTransientEdit('Resize Frame');
      },
      onPanCancel: () {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
      },
      child: Container(
        width: horizontal ? 46 : 52,
        height: horizontal ? 52 : 46,
        alignment: Alignment.center,
        child: Container(
          width: horizontal ? 7 : 24,
          height: horizontal ? 24 : 7,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: AppColors.primaryViolet, width: 1.9),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCornerResizeHandle(
    EditorLayer layer,
    Size canvasSize,
    double scaleFactor, {
    required int cornerX,
    required int cornerY,
    bool primary = false,
  }) {
    final notifier = ref.read(editorProvider.notifier);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: (details) {
        if (_multiTouchWorkspaceLatch || _activePointers >= 2) return;
        notifier.beginTransientEdit();
        setState(() => _isResizingHandle = true);

        // Pin the OPPOSITE corner rock-solid on the canvas (Canva / Figma behavior!)
        final startBox = _layerBoxSize(layer, scaleFactor, canvasSize);
        final startHalfW = startBox.width * 0.5;
        final startHalfH = startBox.height * 0.5;
        final startCenterPx = Offset(
          layer.x * canvasSize.width,
          layer.y * canvasSize.height,
        );
        final localAnchor = Offset(-cornerX * startHalfW, -cornerY * startHalfH);
        final cosR = math.cos(layer.rotation);
        final sinR = math.sin(layer.rotation);
        final rotAnchor = Offset(
          localAnchor.dx * cosR - localAnchor.dy * sinR,
          localAnchor.dx * sinR + localAnchor.dy * cosR,
        );
        _cornerAnchorCanvasPx = startCenterPx + rotAnchor;

        final boxRO =
            _artboardBoxKey.currentContext?.findRenderObject() as RenderBox?;
        _cornerAnchorGlobalPx = boxRO != null
            ? boxRO.localToGlobal(_cornerAnchorCanvasPx)
            : _computeLayerGlobalCenter(layer, canvasSize);

        _handleStartDist = math.max(
          24.0,
          (details.globalPosition - _cornerAnchorGlobalPx).distance,
        );
        _handleStartScale = layer.scale;
      },
      onPanUpdate: (details) {
        if (!_isResizingHandle ||
            _multiTouchWorkspaceLatch ||
            _activePointers >= 2) {
          return;
        }
        final dist = math.max(
          16.0,
          (details.globalPosition - _cornerAnchorGlobalPx).distance,
        );
        final rawScale =
            (_handleStartScale * (dist / _handleStartDist)).clamp(0.15, 6.0).toDouble();

        final baseBox = _layerBoxSize(
          layer.copyWith(scale: 1.0),
          scaleFactor,
          canvasSize,
        );
        final invW = 1.0 / math.max(1.0, canvasSize.width);
        final invH = 1.0 / math.max(1.0, canvasSize.height);
        final cosR = math.cos(layer.rotation);
        final sinR = math.sin(layer.rotation);

        Offset centerNormForScale(double sc) {
          final b = _layerBoxSize(
            layer.copyWith(scale: sc),
            scaleFactor,
            canvasSize,
          );
          final hW = b.width * 0.5;
          final hH = b.height * 0.5;
          final localOff = Offset(cornerX * hW, cornerY * hH);
          final rotOff = Offset(
            localOff.dx * cosR - localOff.dy * sinR,
            localOff.dx * sinR + localOff.dy * cosR,
          );
          final cPx = _cornerAnchorCanvasPx + rotOff;
          return Offset(cPx.dx * invW, cPx.dy * invH);
        }

        double snappedScale = rawScale;
        final isUnrotated = layer.rotation.abs() < 0.03;

        if (isUnrotated) {
          final freshState = ref.read(editorProvider);
          final targets = _collectAlignmentTargets(
            state: freshState,
            excludeIds: {layer.id},
            canvasSize: canvasSize,
            scaleFactor: scaleFactor,
          );
          final anchorXNorm = _cornerAnchorCanvasPx.dx * invW;
          final anchorYNorm = _cornerAnchorCanvasPx.dy * invH;
          final rawSpanX = (baseBox.width * rawScale) * invW;
          final rawSpanY = (baseBox.height * rawScale) * invH;
          final movingX = cornerX > 0
              ? (anchorXNorm + rawSpanX)
              : (anchorXNorm - rawSpanX);
          final movingY = cornerY > 0
              ? (anchorYNorm + rawSpanY)
              : (anchorYNorm - rawSpanY);

          double bestErr = double.infinity;

          for (final tx in targets.xs) {
            final thresh = (tx <= 0.002 || tx >= 0.998) ? 0.022 : 0.018;
            final err = (movingX - tx).abs();
            if (err < thresh && err < bestErr) {
              final spanX = cornerX > 0 ? (tx - anchorXNorm) : (anchorXNorm - tx);
              if (spanX > 0.04) {
                final cand =
                    (spanX * canvasSize.width) / math.max(1.0, baseBox.width);
                if (cand >= 0.15 && cand <= 6.0) {
                  bestErr = err;
                  snappedScale = cand;
                }
              }
            }
          }
          for (final ty in targets.ys) {
            final thresh = (ty <= 0.002 || ty >= 0.998) ? 0.022 : 0.018;
            final err = (movingY - ty).abs();
            if (err < thresh && err < bestErr) {
              final spanY = cornerY > 0 ? (ty - anchorYNorm) : (anchorYNorm - ty);
              if (spanY > 0.04) {
                final cand =
                    (spanY * canvasSize.height) / math.max(1.0, baseBox.height);
                if (cand >= 0.15 && cand <= 6.0) {
                  bestErr = err;
                  snappedScale = cand;
                }
              }
            }
          }

          // Light up ALL aligned guide lines matching the final resized box edges!
          final finalCenter = centerNormForScale(snappedScale);
          final finalHalfW = (baseBox.width * snappedScale * 0.5) * invW;
          final finalHalfH = (baseBox.height * snappedScale * 0.5) * invH;
          const double showTol = 0.004;
          final matchedXs = <double>[];
          for (final tx in targets.xs) {
            if (((finalCenter.dx - finalHalfW) - tx).abs() < showTol ||
                ((finalCenter.dx + finalHalfW) - tx).abs() < showTol) {
              matchedXs.add(tx);
            }
          }
          final matchedYs = <double>[];
          for (final ty in targets.ys) {
            if (((finalCenter.dy - finalHalfH) - ty).abs() < showTol ||
                ((finalCenter.dy + finalHalfH) - ty).abs() < showTol) {
              matchedYs.add(ty);
            }
          }
          _updateSnapGuides(matchedXs, matchedYs);
        }

        final nextCenter = centerNormForScale(snappedScale);
        notifier.updateLayer(
          layer.id,
          (l) => l.copyWith(
            scale: snappedScale,
            x: nextCenter.dx.clamp(0.02, 0.98).toDouble(),
            y: nextCenter.dy.clamp(0.02, 0.98).toDouble(),
          ),
          commit: false,
        );
      },
      onPanEnd: (_) {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
        notifier.commitTransientEdit('Resize Layer');
      },
      onPanCancel: () {
        _clearSnapGuides();
        setState(() => _isResizingHandle = false);
      },
      child: Container(
        width: 54,
        height: 54,
        alignment: Alignment.center,
        child: Container(
          width: 16,
          height: 16,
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

  /// Live Physical Centimeter Coordinates HUD shown when Rulers & Grid are ON:
  /// Tells the designer the exact X / Y center and Left / Top margins in centimeters (سم)!
  Widget _buildGridCoordinatesHud({
    required AppStrings s,
    required EditorState state,
    required EditorLayer layer,
    required Size canvasSize,
    required double scaleFactor,
  }) {
    final bool isMulti = state.selectedLayers.length >= 2;
    final Rect bounds = isMulti
        ? _computeGroupBounds(state.selectedLayers, canvasSize, scaleFactor)
        : Rect.fromCenter(
            center: Offset(
              layer.x * canvasSize.width,
              layer.y * canvasSize.height,
            ),
            width: _layerBoxSize(layer, scaleFactor, canvasSize).width,
            height: _layerBoxSize(layer, scaleFactor, canvasSize).height,
          );
    final double totalCmW = state.canvasWidth / CanvasPresets.pxPerCm300Dpi;
    final double totalCmH = state.canvasHeight / CanvasPresets.pxPerCm300Dpi;
    final double invW = 1.0 / math.max(1.0, canvasSize.width);
    final double invH = 1.0 / math.max(1.0, canvasSize.height);

    final double cxCm = bounds.center.dx * invW * totalCmW;
    final double cyCm = bounds.center.dy * invH * totalCmH;
    final double leftCm = bounds.left * invW * totalCmW;
    final double topCm = bounds.top * invH * totalCmH;
    final double wCm = bounds.width * invW * totalCmW;
    final double hCm = bounds.height * invH * totalCmH;
    final String unit = s.isAr ? 'سم' : 'cm';

    return Positioned(
      top: 26,
      left: 28,
      right: 8,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
            decoration: BoxDecoration(
              color: const Color(0xFF161724).withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.secondaryTeal.withValues(alpha: 0.45),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'X: ${cxCm.toStringAsFixed(1)} $unit  •  Y: ${cyCm.toStringAsFixed(1)} $unit',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.2,
                    fontWeight: FontWeight.w900,
                    height: 1.15,
                  ),
                ),
                Text(
                  s.isAr
                      ? 'يسار ${leftCm.toStringAsFixed(1)} • أعلى ${topCm.toStringAsFixed(1)}  |  ${wCm.toStringAsFixed(1)}×${hCm.toStringAsFixed(1)} سم'
                      : 'L ${leftCm.toStringAsFixed(1)} • T ${topCm.toStringAsFixed(1)}  |  ${wCm.toStringAsFixed(1)}×${hCm.toStringAsFixed(1)} cm',
                  style: TextStyle(
                    color: AppColors.secondaryTeal.withValues(alpha: 0.92),
                    fontSize: 9.8,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ],
            ),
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
    required double stageOriginX,
    required double stageOriginY,
    required Matrix4 viewMatrix,
    required double viewW,
    required double viewH,
  }) {
    final bool isMulti = state.selectedLayers.length >= 2;
    final Rect targetBounds = isMulti
        ? _computeGroupBounds(state.selectedLayers, canvasSize, scaleFactor)
        : Rect.fromCenter(
            center: Offset(
              layer.x * canvasSize.width,
              layer.y * canvasSize.height,
            ),
            width: _layerBoxSize(layer, scaleFactor, canvasSize).width,
            height: _layerBoxSize(layer, scaleFactor, canvasSize).height,
          );
    final stageCx = padX + targetBounds.center.dx;
    final stageCy = padY + targetBounds.center.dy;
    final halfW = targetBounds.width * 0.5;
    final halfH = targetBounds.height * 0.5;

    final vCenter = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx, stageOriginY + stageCy),
    );
    final vTopLeft = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx - halfW, stageOriginY + stageCy - halfH),
    );
    final vBottomRight = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx + halfW, stageOriginY + stageCy + halfH),
    );

    final double realPxW = (targetBounds.width / math.max(1.0, canvasSize.width)) * state.canvasWidth;
    final double realPxH = (targetBounds.height / math.max(1.0, canvasSize.height)) * state.canvasHeight;
    final double realCmW = realPxW / CanvasPresets.pxPerCm300Dpi;
    final double realCmH = realPxH / CanvasPresets.pxPerCm300Dpi;

    final int deg = ((layer.rotation * 180 / math.pi) % 360).round();
    final String cmUnit = s.isAr ? 'سم' : 'cm';

    const double pillW = 206.0;
    const double pillH = 44.0;
    final double left = (vCenter.dx - pillW / 2)
        .clamp(8.0, math.max(8.0, viewW - pillW - 8.0))
        .toDouble();
    final double aboveTop = vTopLeft.dy - pillH - 14.0;
    final double belowTop = vBottomRight.dy + 16.0;
    final double preferredTop = aboveTop >= 10.0
        ? aboveTop
        : (belowTop + pillH <= viewH - 52.0 ? belowTop : 10.0);
    final double top = preferredTop
        .clamp(8.0, math.max(8.0, viewH - pillH - 8.0))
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
                      _pinchElementActive && _pinchRotationUnlocked
                          ? '${realPxW.round()} × ${realPxH.round()} px  •  $deg°'
                          : '${realPxW.round()} × ${realPxH.round()} px',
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
    required double stageOriginX,
    required double stageOriginY,
    required Matrix4 viewMatrix,
    required double viewW,
    required double viewH,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final notifier = ref.read(editorProvider.notifier);
    final isMulti = state.selectedLayers.length >= 2;
    final isGrouped = state.isSelectionGrouped;
    final allLocked = isMulti
        ? state.selectedLayers.every((m) => m.locked)
        : layer.locked;

    final Rect bounds = isMulti
        ? _computeGroupBounds(state.selectedLayers, canvasSize, scaleFactor)
        : Rect.fromCenter(
            center: Offset(
              layer.x * canvasSize.width,
              layer.y * canvasSize.height,
            ),
            width: _layerBoxSize(layer, scaleFactor, canvasSize).width,
            height: _layerBoxSize(layer, scaleFactor, canvasSize).height,
          );

    final stageCx = padX + bounds.center.dx;
    final stageCy = padY + bounds.center.dy;
    final halfW = bounds.width * 0.5;
    final halfH = bounds.height * 0.5;

    final vCenter = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx, stageOriginY + stageCy),
    );
    final vTopLeft = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx - halfW, stageOriginY + stageCy - halfH),
    );
    final vBottomRight = MatrixUtils.transformPoint(
      viewMatrix,
      Offset(stageOriginX + stageCx + halfW, stageOriginY + stageCy + halfH),
    );

    final iconDefault = AppColors.textPrimary(isDark);
    final s = AppStrings.of(context);

    // Compact Canva-style floating pill (+ 1-tap Group / Ungroup pill whenever 2+ items or a Group is selected!)
    final double barW = isMulti ? 248.0 : 160.0;
    const double barH = 42.0;

    final vTop = vTopLeft.dy;
    final vBottom = vBottomRight.dy;
    final vLeft = vTopLeft.dx;
    final vRight = vBottomRight.dx;

    // 1. Smart Vertical Opposite-Side Placement in live viewport pixels:
    final double abovePos = vTop - barH - 14.0;
    final double belowPos = vBottom + 56.0;
    final double safeBottomLimit = math.max(10.0, viewH - barH - 54.0);
    double autoTop;
    if ((layer.y < 0.40 || abovePos < 10.0) && belowPos <= safeBottomLimit) {
      autoTop = belowPos;
    } else if (abovePos >= 10.0 && abovePos <= safeBottomLimit) {
      autoTop = abovePos;
    } else if (vCenter.dy < viewH * 0.45) {
      autoTop = safeBottomLimit;
    } else {
      autoTop = 10.0;
    }

    // 2. Smart Horizontal Opposite-Side Flip in live viewport pixels:
    double autoLeft;
    if (layer.x > 0.62 || vRight > viewW - 22.0) {
      final clearLeft = vLeft - barW - 10.0;
      autoLeft = clearLeft >= 8.0 ? clearLeft : 8.0;
    } else if (layer.x < 0.38 || vLeft < 22.0) {
      final clearRight = vRight + 10.0;
      autoLeft = clearRight + barW <= viewW - 8.0
          ? clearRight
          : (viewW - barW - 8.0);
    } else {
      autoLeft = vCenter.dx - barW / 2;
    }

    final double left = (autoLeft + _miniBarDragOffset.dx)
        .clamp(8.0, math.max(8.0, viewW - barW - 8.0))
        .toDouble();
    final double top = (autoTop + _miniBarDragOffset.dy)
        .clamp(8.0, math.max(8.0, viewH - barH - 8.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {}, // Absorb taps on pill padding so empty-canvas tap doesn't fire through it
        onPanUpdate: (d) {
          setState(() => _miniBarDragOffset += d.delta);
        },
        child: Material(
          color: Colors.transparent,
          child: Container(
            height: barH,
            padding: const EdgeInsets.symmetric(horizontal: 6),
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
                // 0. 1-Tap Canva Group / Ungroup pill when 2+ items or a Group is selected!
                if (isMulti) ...[
                  GestureDetector(
                    onTap: () {
                      if (isGrouped) {
                        notifier.ungroupSelectedLayers();
                      } else {
                        notifier.groupSelectedLayers();
                      }
                    },
                    child: Container(
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      margin: const EdgeInsetsDirectional.only(end: 4),
                      decoration: BoxDecoration(
                        gradient: isGrouped ? null : AppColors.primaryGradient,
                        color: isGrouped
                            ? AppColors.primaryViolet.withValues(alpha: 0.14)
                            : null,
                        borderRadius: BorderRadius.circular(99),
                        border: isGrouped
                            ? Border.all(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.45),
                              )
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isGrouped
                                ? Icons.workspaces_outline
                                : Icons.group_work_rounded,
                            size: 14,
                            color: isGrouped
                                ? AppColors.primaryViolet
                                : Colors.white,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isGrouped
                                ? (s.isAr ? 'فك التجميع' : 'Ungroup')
                                : (s.isAr ? 'تجميع' : 'Group'),
                            style: TextStyle(
                              fontSize: 11.2,
                              fontWeight: FontWeight.w800,
                              color: isGrouped
                                  ? AppColors.primaryViolet
                                  : Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                // 1. Lock / Unlock
                _miniBarButton(
                  icon: allLocked
                      ? Icons.lock_rounded
                      : Icons.lock_open_rounded,
                  tooltip: s.isAr ? 'قفل' : 'Lock',
                  color: allLocked ? AppColors.proGold : iconDefault,
                  onTap: () {
                    notifier.toggleLockSelectedLayers();
                  },
                ),
                // 2. Duplicate (Copy)
                _miniBarButton(
                  icon: Icons.content_copy_rounded,
                  tooltip: s.isAr ? 'نسخ' : 'Duplicate',
                  color: iconDefault,
                  onTap: () {
                    if (isMulti) {
                      notifier.duplicateSelectedLayers();
                    } else {
                      notifier.duplicateLayer(layer.id);
                    }
                  },
                ),
                // 2b. Save Element / Group to Permanent Favorites ⭐
                _miniBarButton(
                  icon: Icons.star_border_rounded,
                  tooltip: s.isAr ? 'حفظ في المفضلة' : 'Save to Favorites',
                  color: AppColors.proGold,
                  onTap: () => _saveSelectedToFavorites(state, layer, s),
                ),
                // 3. Delete
                _miniBarButton(
                  icon: Icons.delete_outline_rounded,
                  tooltip: s.isAr ? 'حذف' : 'Delete',
                  color: AppColors.danger,
                  onTap: () {
                    if (isMulti) {
                      notifier.deleteSelectedLayers();
                    } else {
                      notifier.deleteLayer(layer.id);
                    }
                  },
                ),
                // 4. More (⋮ vertical 3 dots -> opens Canva-style full options menu)
                _miniBarButton(
                  icon: Icons.more_vert_rounded,
                  tooltip: s.isAr ? 'المزيد' : 'More',
                  color: iconDefault,
                  badge: isMulti ? '${state.selectedCount}' : null,
                  onTap: () {
                    _showLayerMoreSheet(layer, isMulti, s, isDark);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Canva-style "More (⋮)" bottom sheet with Copy, Cut, Paste, Duplicate,
  /// element-specific actions, Layer Order, Page Alignment, Multi-Select, Group, Hide, Lock & Delete.
  void _showLayerMoreSheet(
    EditorLayer layer,
    bool isMulti,
    AppStrings s,
    bool isDark,
  ) {
    final notifier = ref.read(editorProvider.notifier);
    final state = ref.read(editorProvider);
    final hasClip = notifier.hasClipboardLayers;

    void showToast(String msg) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(milliseconds: 1400),
        ),
      );
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
          decoration: BoxDecoration(
            color: AppColors.cardSurface(isDark),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle(isDark),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text(
                        s.isAr ? 'خيارات العنصر' : 'Element Options',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                      const Spacer(),
                      if (isMulti)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.primaryViolet
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            s.isAr
                                ? '${state.selectedCount} عناصر محددة'
                                : '${state.selectedCount} selected',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryViolet,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 1. CANVA QUICK CLIPBOARD ROW: Copy | Cut | Paste | Duplicate
                  Row(
                    children: [
                      Expanded(
                        child: _moreQuickCard(
                          icon: Icons.copy_rounded,
                          label: s.isAr ? 'نسخ' : 'Copy',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            notifier.copySelectedLayers();
                            showToast(
                                s.isAr ? 'تم النسخ للحافظة' : 'Copied');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _moreQuickCard(
                          icon: Icons.content_cut_rounded,
                          label: s.isAr ? 'قص' : 'Cut',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            notifier.cutSelectedLayers();
                            showToast(s.isAr ? 'تم القص' : 'Cut');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _moreQuickCard(
                          icon: Icons.content_paste_rounded,
                          label: s.isAr ? 'لصق' : 'Paste',
                          isDark: isDark,
                          enabled: hasClip,
                          accent: hasClip,
                          onTap: hasClip
                              ? () {
                                  Navigator.of(ctx).pop();
                                  notifier.pasteClipboardLayers();
                                  showToast(s.isAr ? 'تم اللصق' : 'Pasted');
                                }
                              : null,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _moreQuickCard(
                          icon: Icons.control_point_duplicate_rounded,
                          label: s.isAr ? 'تكرار' : 'Duplicate',
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            if (isMulti) {
                              notifier.duplicateSelectedLayers();
                            } else {
                              notifier.duplicateLayer(layer.id);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 2. LAYER ORDER SECTION (Front / Forward / Backward / Back)
                  if (!isMulti) ...[
                    Text(
                      s.isAr ? 'ترتيب الطبقة' : 'Layer Order',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _moreMiniChip(
                            icon: Icons.vertical_align_top_rounded,
                            label: s.isAr ? 'للمقدمة' : 'To Front',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.bringLayerToFront(layer.id);
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _moreMiniChip(
                            icon: Icons.arrow_upward_rounded,
                            label: s.isAr ? 'للأمام' : 'Forward',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.moveLayerForward(layer.id);
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _moreMiniChip(
                            icon: Icons.arrow_downward_rounded,
                            label: s.isAr ? 'للخلف' : 'Backward',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.moveLayerBackward(layer.id);
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _moreMiniChip(
                            icon: Icons.vertical_align_bottom_rounded,
                            label: s.isAr ? 'للأسفل' : 'To Back',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.sendLayerToBack(layer.id);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // 3. ALIGN TO PAGE SECTION
                    Text(
                      s.isAr ? 'محاذاة للصفحة' : 'Align to Page',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _moreIconBtn(
                          icon: Icons.align_horizontal_left_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(layer.id, LayerAlignment.left);
                          },
                        ),
                        _moreIconBtn(
                          icon: Icons.align_horizontal_center_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(
                                layer.id, LayerAlignment.centerH);
                          },
                        ),
                        _moreIconBtn(
                          icon: Icons.align_horizontal_right_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(layer.id, LayerAlignment.right);
                          },
                        ),
                        _moreIconBtn(
                          icon: Icons.align_vertical_top_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(layer.id, LayerAlignment.top);
                          },
                        ),
                        _moreIconBtn(
                          icon: Icons.align_vertical_center_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(
                                layer.id, LayerAlignment.centerV);
                          },
                        ),
                        _moreIconBtn(
                          icon: Icons.align_vertical_bottom_rounded,
                          isDark: isDark,
                          onTap: () {
                            notifier.alignLayer(
                                layer.id, LayerAlignment.bottom);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // 4. CONTEXTUAL & FULL ELEMENT SETTINGS LIST
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Column(
                      children: [
                        if (!isMulti && layer.type == LayerType.text)
                          _moreListTile(
                            icon: Icons.edit_rounded,
                            label: s.isAr ? 'تعديل النص' : 'Edit Text',
                            color: AppColors.primaryViolet,
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              widget.onEditSelectedText?.call();
                            },
                          ),
                        if (!isMulti && layer.type == LayerType.image) ...[
                          if (layer.imagePath != null &&
                              layer.imagePath!.trim().isNotEmpty)
                            _moreListTile(
                              icon: Icons.wallpaper_rounded,
                              label: s.isAr
                                  ? 'تعيين كخلفية للتصميم'
                                  : 'Set as Design Background',
                              color: AppColors.primaryViolet,
                              isDark: isDark,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                notifier.setLayerAsBackground(layer.id);
                                showToast(
                                  s.isAr
                                      ? 'تم تعيين الصورة كخلفية للتصميم ✓'
                                      : 'Image set as design background ✓',
                                );
                              },
                            ),
                          if (layer.imagePath != null)
                            _moreListTile(
                              icon: Icons.crop_rounded,
                              label: s.isAr
                                  ? 'ضبط الصورة داخل الإطار'
                                  : 'Adjust Inside Frame',
                              color: AppColors.primaryViolet,
                              isDark: isDark,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                notifier.enterInnerCrop(layer.id);
                              },
                            ),
                          _moreListTile(
                            icon: Icons.photo_library_outlined,
                            label: s.isAr ? 'استبدال الصورة' : 'Replace Photo',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _pickPhotoIntoLayer(layer);
                            },
                          ),
                        ],
                        _moreListTile(
                          icon: Icons.star_rounded,
                          label: isMulti
                              ? (s.isAr
                                  ? 'حفظ المجموعة في المفضلة ⭐'
                                  : 'Save Group to Favorites ⭐')
                              : (s.isAr
                                  ? 'حفظ العنصر في المفضلة ⭐'
                                  : 'Save to Favorites ⭐'),
                          color: AppColors.proGold,
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _saveSelectedToFavorites(state, layer, s);
                          },
                        ),
                        _moreListTile(
                          icon: Icons.checklist_rounded,
                          label: state.multiSelectMode
                              ? (s.isAr
                                  ? 'إنهاء التحديد المتعدد'
                                  : 'Exit Multi-Select')
                              : (s.isAr ? 'تحديد متعدد' : 'Select Multiple'),
                          color: state.multiSelectMode
                              ? AppColors.primaryViolet
                              : null,
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            notifier.toggleMultiSelectMode();
                          },
                        ),
                        if (state.isSelectionGrouped || layer.groupId != null)
                          _moreListTile(
                            icon: Icons.workspaces_outline,
                            label: s.isAr ? 'فك التجميع' : 'Ungroup Elements',
                            color: AppColors.primaryViolet,
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.ungroupSelectedLayers();
                            },
                          )
                        else if (isMulti || state.layers.length > 1)
                          _moreListTile(
                            icon: Icons.group_work_outlined,
                            label: isMulti
                                ? (s.isAr
                                    ? 'تجميع العناصر (${state.selectedCount})'
                                    : 'Group Elements (${state.selectedCount})')
                                : (s.isAr
                                    ? 'تحديد وتجميع عناصر'
                                    : 'Select & Group'),
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.groupSelectedLayers();
                            },
                          ),
                        if (!isMulti)
                          _moreListTile(
                            icon: Icons.visibility_off_outlined,
                            label: s.isAr ? 'إخفاء العنصر' : 'Hide Element',
                            isDark: isDark,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              notifier.updateLayer(
                                layer.id,
                                (l) => l.copyWith(visible: false),
                              );
                            },
                          ),
                        _moreListTile(
                          icon: layer.locked
                              ? Icons.lock_open_rounded
                              : Icons.lock_rounded,
                          label: layer.locked
                              ? (s.isAr ? 'فك القفل' : 'Unlock')
                              : (s.isAr ? 'قفل العنصر' : 'Lock Element'),
                          color: layer.locked ? AppColors.proGold : null,
                          isDark: isDark,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            notifier.updateLayer(
                              layer.id,
                              (l) => l.copyWith(locked: !l.locked),
                            );
                          },
                        ),
                        _moreListTile(
                          icon: Icons.delete_outline_rounded,
                          label: s.isAr ? 'حذف' : 'Delete',
                          color: AppColors.danger,
                          isDark: isDark,
                          showDivider: false,
                          onTap: () {
                            Navigator.of(ctx).pop();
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
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _moreQuickCard({
    required IconData icon,
    required String label,
    required bool isDark,
    VoidCallback? onTap,
    bool enabled = true,
    bool accent = false,
  }) {
    final fg = !enabled
        ? AppColors.textMuted(isDark).withValues(alpha: 0.4)
        : accent
            ? AppColors.primaryViolet
            : AppColors.textPrimary(isDark);
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        decoration: BoxDecoration(
          color: accent
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.18 : 0.10)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: accent
                ? AppColors.primaryViolet.withValues(alpha: 0.35)
                : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: fg),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _moreMiniChip({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: AppColors.textPrimary(isDark)),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _moreIconBtn({
    required IconData icon,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Icon(icon, size: 18, color: AppColors.textPrimary(isDark)),
      ),
    );
  }

  Widget _moreListTile({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    Color? color,
    bool showDivider = true,
  }) {
    final fg = color ?? AppColors.textPrimary(isDark);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(icon, size: 19, color: fg),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textMuted(isDark).withValues(alpha: 0.55),
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: 45,
            endIndent: 14,
            color: AppColors.borderSubtle(isDark).withValues(alpha: 0.6),
          ),
      ],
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
    final List<double>? matrix =
        state.comparingOriginal ? null : _buildCombinedColorMatrix(state);
    final hasBaseImage = cachedFileExistsSync(state.baseImagePath);
    final hasActiveEffectsOverlay = !state.comparingOriginal &&
        (totalVignette > 0.01 ||
            totalGrain > 0.01 ||
            state.effects.glitch > 0.01 ||
            state.effects.lightLeak > 0.01 ||
            state.effects.halftone > 0.01 ||
            state.effects.doubleExposure > 0.01 ||
            (state.effects.overlayType != OverlayEffectType.none &&
                state.effects.overlayOpacity > 0.01));

    Widget content = Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: _buildBackground(state.background),
        ),
        if (hasBaseImage)
          RepaintBoundary(
            child: matrix != null
                ? ColorFiltered(
                    colorFilter: ColorFilter.matrix(matrix),
                    child: _buildBasePhoto(state),
                  )
                : _buildBasePhoto(state),
          ),
        for (final layer in state.layers)
          if (layer.visible && state.editingTextLayerId != layer.id)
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
                  child: RepaintBoundary(
                    child: LayerContentWidget(
                      layer: layer,
                      canvasScale: scaleFactor,
                      photoColorMatrix:
                          layer.type == LayerType.image ? matrix : null,
                    ),
                  ),
                ),
              ),
            ),
        if (state.strokes.isNotEmpty)
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: DrawingStrokesPainter(state.strokes),
              ),
            ),
          ),
        if (hasActiveEffectsOverlay)
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: EffectsOverlayPainter(
                  vignette: totalVignette,
                  grain: totalGrain,
                  effects: state.effects,
                  shaderProgram: _shaderProgram,
                ),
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

    if (matrix != null && !hasPhotoLayers && !hasBaseImage) {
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

  Future<void> _saveSelectedToFavorites(
    EditorState state,
    EditorLayer fallbackLayer,
    AppStrings s,
  ) async {
    final ids = state.effectiveSelectedIds;
    final selected = ids.isNotEmpty
        ? state.layers.where((l) => ids.contains(l.id)).toList()
        : <EditorLayer>[fallbackLayer];
    if (selected.isEmpty) return;

    final saved = await ref
        .read(customAssetsProvider.notifier)
        .saveFavoriteLayers(selected);
    if (!mounted || saved == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Text(
          selected.length > 1
              ? (s.isAr
                  ? 'تم حفظ المجموعة (${selected.length} عناصر) في المفضلة ⭐'
                  : 'Group (${selected.length} items) saved to Favorites ⭐')
              : (s.isAr
                  ? 'تم حفظ العنصر في المفضلة ⭐ — يمكنك استدعاؤه في أي وقت'
                  : 'Element saved to Favorites ⭐'),
        ),
      ),
    );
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
        if (cachedFileExistsSync(bg.imagePath)) {
          return Image.file(
            File(bg.imagePath!),
            cacheWidth: 1400,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          );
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
      case BackgroundType.starryNight:
        return CustomPaint(
          painter: StarryNightPainter(
            baseColor: Color(bg.solidColor == 0xFFFFFFFF ? 0xFF06060A : bg.solidColor),
          ),
        );
    }
  }

  Widget _buildBasePhoto(EditorState state) {
    Widget photo = Image.file(
      File(state.baseImagePath!),
      cacheWidth: 1400,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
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

/// Real physical centimeter grid drawn inside the artboard (1 cm / adaptive step +
/// exact center crosshair + dotted projection rays from the selected element to the rulers!).
class _GridRulerPainter extends CustomPainter {
  final double totalCmW;
  final double totalCmH;
  final double zoom;
  final Rect? selectedBoundsCanvas;

  const _GridRulerPainter({
    required this.totalCmW,
    required this.totalCmH,
    required this.zoom,
    this.selectedBoundsCanvas,
  });

  static double _pickGridStepCm(double pxPerCm) {
    if (pxPerCm >= 44.0) return 0.5;
    if (pxPerCm >= 16.0) return 1.0;
    if (pxPerCm >= 8.0) return 2.0;
    if (pxPerCm >= 3.2) return 5.0;
    return 10.0;
  }

  void _drawDotted(Canvas canvas, Offset a, Offset b, Paint paint, double invZoom) {
    final dist = (b - a).distance;
    if (dist <= 0) return;
    final dir = (b - a) / dist;
    final step = 4.0 * invZoom;
    final gap = 3.0 * invZoom;
    double d = 0.0;
    while (d < dist) {
      final end = math.min(d + step, dist);
      canvas.drawLine(a + dir * d, a + dir * end, paint);
      d += step + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (totalCmW <= 0 || totalCmH <= 0) return;
    final double invZoom = (1.0 / math.max(1.0, zoom)).clamp(0.25, 1.0).toDouble();
    final double pxPerCmX = size.width / totalCmW;
    final double pxPerCmY = size.height / totalCmH;
    final double screenPxPerCm = math.min(pxPerCmX, pxPerCmY) * math.max(1.0, zoom);
    final double stepCm = _pickGridStepCm(screenPxPerCm);

    final minorGrid = Paint()
      ..color = const Color(0xFF7C5CFF).withValues(alpha: 0.14)
      ..strokeWidth = 0.7 * invZoom;
    final majorGrid = Paint()
      ..color = const Color(0xFF7C5CFF).withValues(alpha: 0.28)
      ..strokeWidth = 0.95 * invZoom;

    // Vertical centimeter grid lines
    int ix = 1;
    while (true) {
      final cm = ix * stepCm;
      if (cm >= totalCmW - 0.01) break;
      final x = cm * pxPerCmX;
      final isMajor = (cm % (stepCm * 5) < 0.01) || (stepCm < 1.0 && (cm - cm.round()).abs() < 0.01);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), isMajor ? majorGrid : minorGrid);
      ix++;
    }

    // Horizontal centimeter grid lines
    int iy = 1;
    while (true) {
      final cm = iy * stepCm;
      if (cm >= totalCmH - 0.01) break;
      final y = cm * pxPerCmY;
      final isMajor = (cm % (stepCm * 5) < 0.01) || (stepCm < 1.0 && (cm - cm.round()).abs() < 0.01);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), isMajor ? majorGrid : minorGrid);
      iy++;
    }

    // Exact physical centerlines (totalCmW/2 & totalCmH/2)
    final centerPaint = Paint()
      ..color = AppColors.secondaryTeal.withValues(alpha: 0.55)
      ..strokeWidth = 1.0 * invZoom;
    _drawDotted(
      canvas,
      Offset(size.width * 0.5, 0),
      Offset(size.width * 0.5, size.height),
      centerPaint,
      invZoom,
    );
    _drawDotted(
      canvas,
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      centerPaint,
      invZoom,
    );

    // Live dotted projection lines from the selected element straight to Top & Left rulers!
    final sel = selectedBoundsCanvas;
    if (sel != null) {
      final projEdge = Paint()
        ..color = AppColors.primaryViolet.withValues(alpha: 0.50)
        ..strokeWidth = 0.95 * invZoom;
      final projCenter = Paint()
        ..color = AppColors.secondaryTeal.withValues(alpha: 0.85)
        ..strokeWidth = 1.15 * invZoom;

      // Center rays to top & left borders
      _drawDotted(
        canvas,
        Offset(sel.center.dx, 0),
        Offset(sel.center.dx, sel.center.dy),
        projCenter,
        invZoom,
      );
      _drawDotted(
        canvas,
        Offset(0, sel.center.dy),
        Offset(sel.center.dx, sel.center.dy),
        projCenter,
        invZoom,
      );
      // Left & top edge rays to top & left borders
      if (sel.left > 0 && sel.left < size.width) {
        _drawDotted(
          canvas,
          Offset(sel.left, 0),
          Offset(sel.left, sel.top.clamp(0.0, size.height)),
          projEdge,
          invZoom,
        );
      }
      if (sel.top > 0 && sel.top < size.height) {
        _drawDotted(
          canvas,
          Offset(0, sel.top),
          Offset(sel.left.clamp(0.0, size.width), sel.top),
          projEdge,
          invZoom,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GridRulerPainter oldDelegate) =>
      oldDelegate.totalCmW != totalCmW ||
      oldDelegate.totalCmH != totalCmH ||
      (oldDelegate.zoom - zoom).abs() > 0.04 ||
      oldDelegate.selectedBoundsCanvas != selectedBoundsCanvas;
}

/// Zoom-Invariant Physical Centimeter Rulers pinned cleanly along the Top & Left viewport edges
/// (just like Photoshop / Illustrator / Canva Pro Rulers!), showing exact cm ticks + live
/// highlighted position & center markers for the currently selected / moving element!
class _ViewportCmRulersPainter extends CustomPainter {
  final bool isDark;
  final String unitLabel;
  final Offset artboardOriginInView;
  final Size artboardSizeInView;
  final double totalCmW;
  final double totalCmH;
  final Rect? selectedBoundsNorm;

  static const double rulerThickness = 21.0;

  const _ViewportCmRulersPainter({
    required this.isDark,
    required this.unitLabel,
    required this.artboardOriginInView,
    required this.artboardSizeInView,
    required this.totalCmW,
    required this.totalCmH,
    this.selectedBoundsNorm,
  });

  static ({double major, int subDiv}) _chooseRulerScale(double pxPerCm) {
    if (pxPerCm >= 75.0) return (major: 1.0, subDiv: 10); // 1 mm ticks!
    if (pxPerCm >= 28.0) return (major: 1.0, subDiv: 2);  // 0.5 cm ticks
    if (pxPerCm >= 13.0) return (major: 2.0, subDiv: 2);  // 1 cm ticks, label every 2 cm
    if (pxPerCm >= 5.5) return (major: 5.0, subDiv: 5);   // 1 cm ticks, label every 5 cm
    return (major: 10.0, subDiv: 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (totalCmW <= 0 || totalCmH <= 0 ||
        artboardSizeInView.width <= 1 ||
        artboardSizeInView.height <= 1) {
      return;
    }

    final bgColor = isDark
        ? const Color(0xFF161824).withValues(alpha: 0.94)
        : Colors.white.withValues(alpha: 0.95);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.12);
    final tickColor = isDark
        ? Colors.white.withValues(alpha: 0.55)
        : const Color(0xFF475569);
    final labelColor = isDark
        ? Colors.white.withValues(alpha: 0.84)
        : const Color(0xFF1E293B);

    final bgPaint = Paint()..color = bgColor;
    final borderPaint = Paint()
      ..color = borderColor
      ..strokeWidth = 1.0;

    // Ruler strips
    canvas.drawRect(Rect.fromLTWH(rulerThickness, 0, size.width - rulerThickness, rulerThickness), bgPaint);
    canvas.drawRect(Rect.fromLTWH(0, rulerThickness, rulerThickness, size.height - rulerThickness), bgPaint);
    canvas.drawRect(const Rect.fromLTWH(0, 0, rulerThickness, rulerThickness), bgPaint);

    final double pxPerCmX = artboardSizeInView.width / totalCmW;
    final double pxPerCmY = artboardSizeInView.height / totalCmH;

    // Highlight active artboard range on Top & Left rulers
    final artHighlight = Paint()
      ..color = AppColors.primaryViolet.withValues(alpha: isDark ? 0.16 : 0.08);
    final double topArtL = math.max(rulerThickness, artboardOriginInView.dx);
    final double topArtR = math.min(size.width, artboardOriginInView.dx + artboardSizeInView.width);
    if (topArtR > topArtL) {
      canvas.drawRect(Rect.fromLTRB(topArtL, 0, topArtR, rulerThickness), artHighlight);
    }
    final double leftArtT = math.max(rulerThickness, artboardOriginInView.dy);
    final double leftArtB = math.min(size.height, artboardOriginInView.dy + artboardSizeInView.height);
    if (leftArtB > leftArtT) {
      canvas.drawRect(Rect.fromLTRB(0, leftArtT, rulerThickness, leftArtB), artHighlight);
    }

    // Highlight selected element's exact span on Top & Left rulers!
    final sel = selectedBoundsNorm;
    if (sel != null) {
      final selBand = Paint()
        ..color = AppColors.primaryViolet.withValues(alpha: isDark ? 0.40 : 0.24);
      final double sxL =
          (artboardOriginInView.dx + sel.left * artboardSizeInView.width)
              .clamp(rulerThickness, size.width);
      final double sxR =
          (artboardOriginInView.dx + sel.right * artboardSizeInView.width)
              .clamp(rulerThickness, size.width);
      if (sxR > sxL) {
        canvas.drawRect(Rect.fromLTRB(sxL, 0, sxR, rulerThickness), selBand);
      }
      final double syT =
          (artboardOriginInView.dy + sel.top * artboardSizeInView.height)
              .clamp(rulerThickness, size.height);
      final double syB =
          (artboardOriginInView.dy + sel.bottom * artboardSizeInView.height)
              .clamp(rulerThickness, size.height);
      if (syB > syT) {
        canvas.drawRect(Rect.fromLTRB(0, syT, rulerThickness, syB), selBand);
      }
    }

    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 0.9;
    final subTickPaint = Paint()
      ..color = tickColor.withValues(alpha: 0.48)
      ..strokeWidth = 0.7;

    // ---- TOP HORIZONTAL RULER (cm) ----
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(rulerThickness, 0, size.width - rulerThickness, rulerThickness));
    final hScale = _chooseRulerScale(pxPerCmX);
    final double hSubStep = hScale.major / hScale.subDiv;
    final int hMaxSub = (totalCmW / hSubStep).ceil();
    for (int i = 0; i <= hMaxSub; i++) {
      final cm = i * hSubStep;
      if (cm > totalCmW + 0.001) break;
      final x = artboardOriginInView.dx + cm * pxPerCmX;
      if (x < rulerThickness - 10 || x > size.width + 10) continue;
      final isMajor = i % hScale.subDiv == 0;
      final isHalf = !isMajor && hScale.subDiv.isEven && (i % (hScale.subDiv ~/ 2) == 0);
      final double tickH = isMajor ? 8.5 : (isHalf ? 5.5 : 3.5);
      canvas.drawLine(
        Offset(x, rulerThickness - tickH),
        Offset(x, rulerThickness),
        isMajor ? tickPaint : subTickPaint,
      );
      if (isMajor) {
        final labelStr = cm == cm.roundToDouble() ? '${cm.round()}' : cm.toStringAsFixed(1);
        final tp = TextPainter(
          text: TextSpan(
            text: labelStr,
            style: TextStyle(
              fontSize: 8.2,
              fontWeight: FontWeight.w700,
              color: labelColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + 2.0, 2.0));
      }
    }
    // Live center indicator triangle on Top Ruler for selected element
    if (sel != null) {
      final cx = artboardOriginInView.dx + sel.center.dx * artboardSizeInView.width;
      if (cx >= rulerThickness && cx <= size.width) {
        final tri = Path()
          ..moveTo(cx, rulerThickness)
          ..lineTo(cx - 4.5, rulerThickness - 6.5)
          ..lineTo(cx + 4.5, rulerThickness - 6.5)
          ..close();
        canvas.drawPath(tri, Paint()..color = AppColors.secondaryTeal);
      }
    }
    canvas.restore();

    // ---- LEFT VERTICAL RULER (cm) ----
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, rulerThickness, rulerThickness, size.height - rulerThickness));
    final vScale = _chooseRulerScale(pxPerCmY);
    final double vSubStep = vScale.major / vScale.subDiv;
    final int vMaxSub = (totalCmH / vSubStep).ceil();
    for (int i = 0; i <= vMaxSub; i++) {
      final cm = i * vSubStep;
      if (cm > totalCmH + 0.001) break;
      final y = artboardOriginInView.dy + cm * pxPerCmY;
      if (y < rulerThickness - 10 || y > size.height + 10) continue;
      final isMajor = i % vScale.subDiv == 0;
      final isHalf = !isMajor && vScale.subDiv.isEven && (i % (vScale.subDiv ~/ 2) == 0);
      final double tickW = isMajor ? 8.5 : (isHalf ? 5.5 : 3.5);
      canvas.drawLine(
        Offset(rulerThickness - tickW, y),
        Offset(rulerThickness, y),
        isMajor ? tickPaint : subTickPaint,
      );
      if (isMajor) {
        final labelStr = cm == cm.roundToDouble() ? '${cm.round()}' : cm.toStringAsFixed(1);
        final tp = TextPainter(
          text: TextSpan(
            text: labelStr,
            style: TextStyle(
              fontSize: 8.2,
              fontWeight: FontWeight.w700,
              color: labelColor,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        canvas.save();
        canvas.translate(2.0, y + tp.width + 2.0);
        canvas.rotate(-math.pi / 2);
        tp.paint(canvas, Offset.zero);
        canvas.restore();
      }
    }
    // Live center indicator triangle on Left Ruler for selected element
    if (sel != null) {
      final cy = artboardOriginInView.dy + sel.center.dy * artboardSizeInView.height;
      if (cy >= rulerThickness && cy <= size.height) {
        final tri = Path()
          ..moveTo(rulerThickness, cy)
          ..lineTo(rulerThickness - 6.5, cy - 4.5)
          ..lineTo(rulerThickness - 6.5, cy + 4.5)
          ..close();
        canvas.drawPath(tri, Paint()..color = AppColors.secondaryTeal);
      }
    }
    canvas.restore();

    // Ruler inner separator borders + top-left unit badge ("سم" / "cm")
    canvas.drawLine(
      Offset(0, rulerThickness),
      Offset(size.width, rulerThickness),
      borderPaint,
    );
    canvas.drawLine(
      Offset(rulerThickness, 0),
      Offset(rulerThickness, size.height),
      borderPaint,
    );
    final unitTp = TextPainter(
      text: TextSpan(
        text: unitLabel,
        style: TextStyle(
          fontSize: 8.2,
          fontWeight: FontWeight.w900,
          color: AppColors.primaryViolet,
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    unitTp.paint(
      canvas,
      Offset(
        (rulerThickness - unitTp.width) * 0.5,
        (rulerThickness - unitTp.height) * 0.5,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _ViewportCmRulersPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.artboardOriginInView != artboardOriginInView ||
      oldDelegate.artboardSizeInView != artboardSizeInView ||
      oldDelegate.totalCmW != totalCmW ||
      oldDelegate.totalCmH != totalCmH ||
      oldDelegate.selectedBoundsNorm != selectedBoundsNorm;
}

class _MagneticSnapGuidesPainter extends CustomPainter {
  final List<double> guideXs;
  final List<double> guideYs;
  final double zoom;

  const _MagneticSnapGuidesPainter({
    required this.guideXs,
    required this.guideYs,
    this.zoom = 1.0,
  });

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dash = 4.5,
    double gap = 3.5,
  }) {
    final total = (end - start).distance;
    if (total <= 0) return;
    final dir = (end - start) / total;
    double d = 0.0;
    while (d < total) {
      final segEnd = math.min(d + dash, total);
      canvas.drawLine(start + dir * d, start + dir * segEnd, paint);
      d += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Keep Canva-style ultra-delicate hairline guides even when zoomed in!
    final double invZoom = (1.0 / math.max(1.0, zoom)).clamp(0.25, 1.0).toDouble();
    final double dashLen = 4.5 * invZoom;
    final double gapLen = 3.5 * invZoom;

    final borderPaint = Paint()
      ..color = const Color(0xFFFF3B9A).withValues(alpha: 0.78)
      ..strokeWidth = 1.15 * invZoom;
    final centerPaint = Paint()
      ..color = const Color(0xFFFF2E93).withValues(alpha: 0.82)
      ..strokeWidth = 0.95 * invZoom;
    final alignPaint = Paint()
      ..color = const Color(0xFFFF2E93).withValues(alpha: 0.78)
      ..strokeWidth = 0.9 * invZoom;

    for (final nx in guideXs) {
      final isBorder = nx <= 0.002 || nx >= 0.998;
      final isCenter = (nx - 0.5).abs() < 0.002;
      final x = isBorder
          ? (nx <= 0.002 ? 0.6 * invZoom : size.width - 0.6 * invZoom)
          : nx * size.width;
      final start = Offset(x, 0);
      final end = Offset(x, size.height);
      if (isBorder) {
        canvas.drawLine(start, end, borderPaint);
      } else if (isCenter) {
        _drawDashedLine(canvas, start, end, centerPaint,
            dash: dashLen, gap: gapLen);
      } else {
        _drawDashedLine(canvas, start, end, alignPaint,
            dash: dashLen, gap: gapLen);
      }
    }

    for (final ny in guideYs) {
      final isBorder = ny <= 0.002 || ny >= 0.998;
      final isCenter = (ny - 0.5).abs() < 0.002;
      final y = isBorder
          ? (ny <= 0.002 ? 0.6 * invZoom : size.height - 0.6 * invZoom)
          : ny * size.height;
      final start = Offset(0, y);
      final end = Offset(size.width, y);
      if (isBorder) {
        canvas.drawLine(start, end, borderPaint);
      } else if (isCenter) {
        _drawDashedLine(canvas, start, end, centerPaint,
            dash: dashLen, gap: gapLen);
      } else {
        _drawDashedLine(canvas, start, end, alignPaint,
            dash: dashLen, gap: gapLen);
      }
    }
  }

  bool _sameList(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.0005) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant _MagneticSnapGuidesPainter oldDelegate) =>
      !_sameList(oldDelegate.guideXs, guideXs) ||
      !_sameList(oldDelegate.guideYs, guideYs) ||
      (oldDelegate.zoom - zoom).abs() > 0.05;
}
