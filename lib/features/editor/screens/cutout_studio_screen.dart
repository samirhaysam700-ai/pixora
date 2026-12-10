import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/color_picker_sheet.dart';
import '../services/background_removal_service.dart';
import '../widgets/layer_renderer.dart';

enum _CutoutTool { aiAuto, smartSelect, magicWand, brush, outline, background }

/// Full-Screen Pro Cutout & Background Removal Studio for warda editor:
/// 1. On-Device AI Auto Removal (ML Kit Subject Segmentation + Offline Portrait Mode)
/// 2. Magic Wand Color Remover (Connected Flood-Fill or Global Color Key + Tolerance)
/// 3. Manual Magic Eraser & Restore Brush (Adjustable Size + Softness + Pinch/Zoom)
/// 4. Die-Cut Sticker Outline (White/Neon/Custom Color + Thickness)
/// 5. Output Background: Transparent PNG, DSLR Portrait Blur, or Solid Color!
class CutoutStudioScreen extends StatefulWidget {
  final String imagePath;

  const CutoutStudioScreen({
    super.key,
    required this.imagePath,
  });

  @override
  State<CutoutStudioScreen> createState() => _CutoutStudioScreenState();
}

class _CutoutStudioScreenState extends State<CutoutStudioScreen> {
  final TransformationController _viewerCtrl = TransformationController();
  final GlobalKey _imageBoxKey = GlobalKey();

  NormalizedPhotoData? _photo;
  ui.Image? _originalUiImage;
  ui.Image? _previewUiImage;
  Uint8List? _initialAlpha;
  Uint8List? _mask;

  final List<Uint8List> _undoStack = [];
  final List<Uint8List> _redoStack = [];

  bool _loadingPhoto = true;
  bool _busy = false;
  String? _busyMessage;
  double? _busyProgress;
  String? _busySubtext;
  bool _isnetReady = false;
  bool _rmbgReady = false;
  String? _statusBadge;
  bool _comparingOriginal = false;

  _CutoutTool _activeTool = _CutoutTool.aiAuto;

  // Magic Wand settings
  double _wandTolerance = 0.20;
  bool _wandConnectedOnly = true;

  // Smart Edge-Aware Selection & Magic Object Removal state
  Uint8List? _edgeMap;
  Uint8List? _smartSelectionMask;
  ui.Image? _selectionOverlayImage;
  bool _smartInstantErase = true; // true = Magic Instant Remove, false = Smart Select Preview
  bool _smartAddMode = true;
  double _smartSensitivity = 0.46;
  double _smartPointerSize = 26.0;

  // Manual Brush settings + Floating Precision Magnifying Loupe (2.6x zoom away from finger!)
  bool _brushEraseMode = true; // true = Erase, false = Restore
  bool _panZoomMode = false; // optional 1-finger hand tool (pinch-zoom always works anywhere!)

  // Free pinch-zoom / pan stage (2 fingers ALWAYS zoom & pan, even while a brush tool is active)
  final GlobalKey _stageKey = GlobalKey();
  int _ptrCount = 0;
  bool _multiTouchLatch = false;
  bool _directActive = false;
  Matrix4 _zoomBase = Matrix4.identity();
  Offset _zoomFocalStart = Offset.zero;
  double _zoomScaleStart = 1.0;
  bool _zoomActive = false;
  double _brushSizePx = 30.0;
  double _brushSoftness = 0.35;
  List<Offset> _liveStrokeNorm = const [];
  Offset? _loupeNormPoint; // non-null while finger is tracing in Brush or Magic Wand mode
  Offset? _wandAimGlobalPos;

  // Edge Shift + Feather + Color Decontamination (De-fringe) + Die-Cut Sticker Outline
  int _edgeShift = 0; // -3 (tighten/contract) .. +3 (expand)
  int _edgeFeather = 0;
  Timer? _previewDebounce;
  bool _defringe = true;
  int _outlineRadius = 0;
  int _outlineColor = 0xFFFFFFFF;

  // Background output mode
  CutoutBgMode _bgMode = CutoutBgMode.transparent;
  int _bgSolidColor = 0xFFFFFFFF;
  int _bgBlurRadius = 12;

  @override
  void initState() {
    super.initState();
    _initStudio();
    BackgroundRemovalService.isRmbgModelReady().then((ready) {
      if (mounted) setState(() => _rmbgReady = ready);
    });
    BackgroundRemovalService.isIsnetModelReady().then((ready) {
      if (mounted) setState(() => _isnetReady = ready);
    });
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    BackgroundRemovalService.cancelModelDownload();
    _viewerCtrl.dispose();
    _originalUiImage?.dispose();
    _previewUiImage?.dispose();
    _selectionOverlayImage?.dispose();
    super.dispose();
  }

  Future<void> _initStudio() async {
    try {
      final photo = await BackgroundRemovalService.loadNormalizedPhoto(
        widget.imagePath,
      );
      final origCompleter = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        photo.rgba,
        photo.width,
        photo.height,
        ui.PixelFormat.rgba8888,
        origCompleter.complete,
      );
      final origImg = await origCompleter.future;

      // Preserve existing PNG transparency when re-editing an already-cutout image!
      final total = photo.width * photo.height;
      final initialAlpha = Uint8List(total);
      for (int i = 0; i < total; i++) {
        initialAlpha[i] = photo.rgba[i * 4 + 3];
      }

      if (!mounted) {
        origImg.dispose();
        return;
      }
      _photo = photo;
      _originalUiImage = origImg;
      _initialAlpha = initialAlpha;
      _mask = Uint8List.fromList(initialAlpha);
      await _rebuildPreview();
      if (mounted) {
        setState(() => _loadingPhoto = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingPhoto = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo: $e')),
        );
        Navigator.of(context).pop();
      }
    }
  }

  void _pushUndo() {
    if (_mask == null) return;
    _undoStack.add(Uint8List.fromList(_mask!));
    if (_undoStack.length > 15) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _mask == null) return;
    HapticFeedback.selectionClick();
    _redoStack.add(Uint8List.fromList(_mask!));
    _mask = _undoStack.removeLast();
    await _rebuildPreview();
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty || _mask == null) return;
    HapticFeedback.selectionClick();
    _undoStack.add(Uint8List.fromList(_mask!));
    _mask = _redoStack.removeLast();
    await _rebuildPreview();
  }

  Future<void> _resetMask() async {
    final photo = _photo;
    if (photo == null) return;
    HapticFeedback.mediumImpact();
    _pushUndo();
    if (_initialAlpha != null) {
      _mask = Uint8List.fromList(_initialAlpha!);
    } else {
      _mask = Uint8List(photo.width * photo.height)
        ..fillRange(0, photo.width * photo.height, 255);
    }
    _outlineRadius = 0;
    _edgeShift = 0;
    _edgeFeather = 0;
    _defringe = true;
    _bgMode = CutoutBgMode.transparent;
    _statusBadge = null;
    _clearSmartSelection();
    await _rebuildPreview();
  }

  Uint8List _ensureEdgeMap(NormalizedPhotoData photo) {
    return _edgeMap ??= BackgroundRemovalService.computeSobelEdgeMap(
      photo.rgba,
      photo.width,
      photo.height,
    );
  }

  void _clearSmartSelection() {
    final old = _selectionOverlayImage;
    _smartSelectionMask = null;
    _selectionOverlayImage = null;
    old?.dispose();
  }

  Future<void> _refreshSmartSelectionOverlay() async {
    final photo = _photo;
    final sel = _smartSelectionMask;
    if (photo == null || sel == null) {
      final old = _selectionOverlayImage;
      if (mounted) setState(() => _selectionOverlayImage = null);
      old?.dispose();
      return;
    }
    final img = await BackgroundRemovalService.buildSelectionOverlayImage(
      sel,
      photo.width,
      photo.height,
    );
    if (!mounted) {
      img.dispose();
      return;
    }
    final old = _selectionOverlayImage;
    setState(() => _selectionOverlayImage = img);
    old?.dispose();
  }

  Future<void> _handleSmartSelectPoints(
    List<Offset> normPoints,
    AppStrings s,
  ) async {
    final photo = _photo;
    final mask = _mask;
    if (photo == null || mask == null || normPoints.isEmpty || _busy) return;
    HapticFeedback.lightImpact();

    final edgeMap = _ensureEdgeMap(photo);
    final boxRO = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final displayW = boxRO?.size.width ?? photo.width.toDouble();
    final zoom = _viewerCtrl.value.getMaxScaleOnAxis().clamp(0.3, 10.0);
    final radiusImgPx =
        (_smartPointerSize * 0.5 / zoom) * (photo.width / math.max(1.0, displayW));

    final detected = BackgroundRemovalService.computeSmartEdgeSelection(
      rgba: photo.rgba,
      edgeMap: edgeMap,
      width: photo.width,
      height: photo.height,
      strokePointsNorm: normPoints,
      brushRadiusPx: radiusImgPx.clamp(4.0, 64.0),
      sensitivity: _smartSensitivity,
    );

    if (_smartInstantErase) {
      _pushUndo();
      _mask = BackgroundRemovalService.applySmartSelectionToMask(
        currentMask: mask,
        selectionMask: detected,
        width: photo.width,
        height: photo.height,
        action: 'erase',
      );
      _statusBadge = s.isAr
          ? 'تمت الإزالة السحرية باكتشاف الحواف ✓'
          : 'Magic edge-aware removal applied ✓';
      await _rebuildPreview();
      return;
    }

    // Smart Select Preview mode: accumulate (+ add or - subtract) and display glowing edge contour
    final total = photo.width * photo.height;
    final currentSel = _smartSelectionMask ?? Uint8List(total);
    bool anySelected = false;
    if (_smartAddMode) {
      for (int i = 0; i < total; i++) {
        if (detected[i] != 0) currentSel[i] = 255;
        if (currentSel[i] != 0) anySelected = true;
      }
    } else {
      for (int i = 0; i < total; i++) {
        if (detected[i] != 0) currentSel[i] = 0;
        if (currentSel[i] != 0) anySelected = true;
      }
    }
    if (anySelected) {
      _smartSelectionMask = currentSel;
      _statusBadge = s.isAr
          ? 'تم اكتشاف الحواف • اختر «حذف المحدد» أو أضف المزيد'
          : 'Edges detected • Tap Delete Selected or refine';
      await _refreshSmartSelectionOverlay();
    } else {
      setState(() {
        _clearSmartSelection();
        _statusBadge = null;
      });
    }
  }

  Future<void> _applySmartSelectionAction(String action, AppStrings s) async {
    final photo = _photo;
    final mask = _mask;
    final sel = _smartSelectionMask;
    if (photo == null || mask == null || sel == null || _busy) return;
    HapticFeedback.mediumImpact();
    _pushUndo();
    final nextMask = BackgroundRemovalService.applySmartSelectionToMask(
      currentMask: mask,
      selectionMask: sel,
      width: photo.width,
      height: photo.height,
      action: action,
    );
    _clampMaskToInitialAlpha(nextMask);
    _mask = nextMask;
    _clearSmartSelection();
    _statusBadge = action == 'erase'
        ? (s.isAr ? 'تم حذف العنصر المحدد ✓' : 'Selected object removed ✓')
        : action == 'keepOnly'
            ? (s.isAr ? 'تم عزل العنصر المحدد فقط ✓' : 'Kept selected object ✓')
            : (s.isAr ? 'تم استرجاع الجزء المحدد ✓' : 'Selected area restored ✓');
    await _rebuildPreview();
  }

  void _clampMaskToInitialAlpha(Uint8List targetMask) {
    final initA = _initialAlpha;
    if (initA == null || initA.length != targetMask.length) return;
    for (int i = 0; i < targetMask.length; i++) {
      final cap = initA[i];
      if (cap == 0) {
        targetMask[i] = 0;
      } else if (cap < 255) {
        targetMask[i] = ((targetMask[i] * cap) + 127) ~/ 255;
      }
    }
  }

  void _scheduleRebuildPreview() {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 90), () {
      if (mounted) _rebuildPreview();
    });
  }

  Future<void> _rebuildPreview() async {
    final photo = _photo;
    final mask = _mask;
    if (photo == null || mask == null) return;
    final nextImg = await BackgroundRemovalService.composePreviewImage(
      sourceRgba: photo.rgba,
      mask: mask,
      width: photo.width,
      height: photo.height,
      edgeShift: _edgeShift,
      edgeFeather: _edgeFeather,
      defringe: _defringe,
      outlineRadius: _outlineRadius,
      outlineColor: _outlineColor,
      bgMode: _bgMode,
      bgSolidColor: _bgSolidColor,
      bgBlurRadius: _bgBlurRadius,
    );
    if (!mounted) {
      nextImg.dispose();
      return;
    }
    final old = _previewUiImage;
    setState(() => _previewUiImage = nextImg);
    old?.dispose();
  }

  Future<void> _runAiRemoval(String mode, AppStrings s) async {
    final photo = _photo;
    if (photo == null || _busy) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = true;
      _busyProgress = null;
      _busySubtext = null;
      _busyMessage = mode == 'rmbg14'
          ? (s.isAr
              ? 'جاري العزل الاحترافي فائق الدقة (RMBG Pro)...'
              : 'Running BRIA RMBG Pro Cutout...')
          : mode == 'isnet'
              ? (s.isAr
                  ? 'جاري العزل الاحترافي (ISNet HD)...'
                  : 'Running Studio HD AI Cutout...')
              : mode == 'person'
                  ? (s.isAr
                      ? 'جاري عزل الشخص بالذكاء الاصطناعي...'
                      : 'Isolating person...')
                  : (s.isAr
                      ? 'جاري إزالة الخلفية بالذكاء الاصطناعي...'
                      : 'AI removing background...');
    });
    try {
      String effectiveMode = mode;
      String? modelPath;

      if (mode == 'rmbg14') {
        final alreadyReady = await BackgroundRemovalService.isRmbgModelReady();
        if (!alreadyReady) {
          if (mounted) {
            setState(() {
              _busyMessage = s.isAr
                  ? 'جاري تحميل محرك العزل الاحترافي RMBG Pro (مرة واحدة)...'
                  : 'Downloading RMBG Pro AI model (one-time)...';
              _busyProgress = 0.0;
              _busySubtext = s.isAr
                  ? '44 ميجا • يُحفظ على هاتفك ويعمل بعدها بدون نت'
                  : '44 MB • Saved permanently for 100% offline use';
            });
          }
          try {
            modelPath = await BackgroundRemovalService.ensureRmbgModelDownloaded(
              onProgress: (p, rec, tot) {
                if (!mounted) return;
                final rMb = (rec / (1024 * 1024)).toStringAsFixed(1);
                final tMb = (tot / (1024 * 1024)).toStringAsFixed(1);
                setState(() {
                  _busyProgress = p;
                  _busySubtext = '${(p * 100).round()}% • $rMb / $tMb MB';
                });
              },
            );
            if (mounted) {
              setState(() {
                _rmbgReady = true;
                _busyProgress = null;
                _busySubtext = null;
                _busyMessage = s.isAr
                    ? 'جاري العزل الاحترافي فائق الدقة (RMBG Pro)...'
                    : 'Running BRIA RMBG Pro Cutout...';
              });
            }
          } catch (_) {
            // Offline -> try cached ISNet first, otherwise ML Kit!
            if (await BackgroundRemovalService.isIsnetModelReady()) {
              effectiveMode = 'isnet';
              modelPath =
                  await BackgroundRemovalService.ensureIsnetModelDownloaded();
            } else {
              effectiveMode = 'subject';
            }
            if (mounted) {
              setState(() {
                _busyProgress = null;
                _busySubtext = null;
                _busyMessage = s.isAr
                    ? 'لا يوجد إنترنت — جاري العزل المحلي...'
                    : 'Offline — running local AI cutout...';
              });
            }
          }
        } else {
          modelPath = await BackgroundRemovalService.ensureRmbgModelDownloaded();
        }
      } else if (mode == 'isnet') {
        final alreadyReady = await BackgroundRemovalService.isIsnetModelReady();
        if (!alreadyReady) {
          if (mounted) {
            setState(() {
              _busyMessage = s.isAr
                  ? 'جاري تحميل نموذج العزل ISNet HD (مرة واحدة فقط)...'
                  : 'Downloading Studio HD AI model (one-time)...';
              _busyProgress = 0.0;
              _busySubtext = s.isAr
                  ? '44 ميجا • يُحفظ على هاتفك ويعمل بعدها بدون إنترنت'
                  : '44 MB • Saved permanently for 100% offline use';
            });
          }
          try {
            modelPath = await BackgroundRemovalService.ensureIsnetModelDownloaded(
              onProgress: (p, rec, tot) {
                if (!mounted) return;
                final rMb = (rec / (1024 * 1024)).toStringAsFixed(1);
                final tMb = (tot / (1024 * 1024)).toStringAsFixed(1);
                setState(() {
                  _busyProgress = p;
                  _busySubtext = '${(p * 100).round()}% • $rMb / $tMb MB';
                });
              },
            );
            if (mounted) {
              setState(() {
                _isnetReady = true;
                _busyProgress = null;
                _busySubtext = null;
                _busyMessage = s.isAr
                    ? 'جاري العزل الاحترافي (ISNet HD)...'
                    : 'Running Studio HD AI Cutout...';
              });
            }
          } catch (_) {
            // Offline on first try -> gracefully fall back to built-in ML Kit!
            effectiveMode = 'subject';
            if (mounted) {
              setState(() {
                _busyProgress = null;
                _busySubtext = null;
                _busyMessage = s.isAr
                    ? 'لا يوجد إنترنت — جاري العزل السريع المحلي...'
                    : 'Offline — running fast built-in AI cutout...';
              });
            }
          }
        } else {
          modelPath = await BackgroundRemovalService.ensureIsnetModelDownloaded();
        }
      }

      if (!mounted) return;
      final res = await BackgroundRemovalService.segmentWithAi(
        imagePath: photo.normalizedPngPath,
        mode: effectiveMode,
        modelPath: modelPath,
      );
      final alignedMask = BackgroundRemovalService.resizeMask(
        res.mask,
        res.width,
        res.height,
        photo.width,
        photo.height,
      );
      _clampMaskToInitialAlpha(alignedMask);
      _pushUndo();
      _mask = alignedMask;
      _statusBadge = res.engine == 'rmbg14'
          ? (s.isAr ? 'عزل احترافي RMBG Pro + إزالة الهالة ✓' : 'RMBG Pro Cutout ✓')
          : res.engine == 'isnet'
              ? (s.isAr ? 'عزل احترافي ISNet HD (بدون نت) ✓' : 'Studio HD Cutout ✓')
              : res.engine == 'subject'
                  ? (s.isAr ? 'تم العزل السريع ✓' : 'Fast AI Cutout ✓')
                  : (s.isAr ? 'تم عزل البورتريه ✓' : 'AI Portrait Cutout ✓');
      await _rebuildPreview();
      if (mounted) {
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'تعذر العزل التلقائي، جرب «خلفية سادة» أو «إزالة لون»'
                  : 'AI segmentation unavailable — try Solid BG or Color tool',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
          _busyProgress = null;
          _busySubtext = null;
        });
      }
    }
  }

  Future<void> _runAutoSolidBgRemoval(AppStrings s) async {
    final photo = _photo;
    if (photo == null || _busy) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = true;
      _busyMessage = s.isAr ? 'جاري إزالة الخلفية السادة...' : 'Removing solid background...';
    });
    await Future<void>.delayed(const Duration(milliseconds: 24));
    try {
      final nextMask = BackgroundRemovalService.removeSolidBackgroundAuto(
        rgba: photo.rgba,
        width: photo.width,
        height: photo.height,
        tolerance: _wandTolerance,
      );
      _clampMaskToInitialAlpha(nextMask);
      _pushUndo();
      _mask = nextMask;
      _statusBadge = s.isAr ? 'تم حذف الخلفية السادة ✓' : 'Solid BG Removed ✓';
      await _rebuildPreview();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _runInvertMask(AppStrings s) async {
    if (_mask == null) return;
    HapticFeedback.selectionClick();
    _pushUndo();
    _mask = BackgroundRemovalService.invertMask(
      _mask!,
      maxAlpha: _initialAlpha,
    );
    _statusBadge = s.isAr ? 'تم عكس التحديد' : 'Mask Inverted';
    await _rebuildPreview();
  }

  Offset? _globalToNormalizedImagePoint(Offset globalPos) {
    final box = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final local = box.globalToLocal(globalPos);
    if (local.dx < 0 ||
        local.dy < 0 ||
        local.dx > box.size.width ||
        local.dy > box.size.height) {
      return null;
    }
    return Offset(
      (local.dx / math.max(1.0, box.size.width)).clamp(0.0, 1.0),
      (local.dy / math.max(1.0, box.size.height)).clamp(0.0, 1.0),
    );
  }

  Future<void> _handleMagicWandTap(Offset globalPos, AppStrings s) async {
    final photo = _photo;
    final mask = _mask;
    if (photo == null || mask == null || _busy) return;
    final norm = _globalToNormalizedImagePoint(globalPos);
    if (norm == null) return;

    HapticFeedback.selectionClick();
    final sx = (norm.dx * photo.width).round().clamp(0, photo.width - 1);
    final sy = (norm.dy * photo.height).round().clamp(0, photo.height - 1);

    _pushUndo();
    _mask = BackgroundRemovalService.applyMagicWand(
      rgba: photo.rgba,
      currentMask: mask,
      width: photo.width,
      height: photo.height,
      seedX: sx,
      seedY: sy,
      tolerance: _wandTolerance,
      connectedOnly: _wandConnectedOnly,
    );
    _statusBadge = s.isAr ? 'تم حذف اللون المحدد ✓' : 'Color Erased ✓';
    await _rebuildPreview();
  }

  Future<void> _finishBrushStroke() async {
    final photo = _photo;
    final mask = _mask;
    if (photo == null || mask == null || _liveStrokeNorm.isEmpty) {
      setState(() => _liveStrokeNorm = const []);
      return;
    }
    final pts = List<Offset>.from(_liveStrokeNorm);
    setState(() => _liveStrokeNorm = const []);
    _pushUndo();
    // Scale brush size relative to photo resolution so stroke matches visual screen size!
    final box = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final displayW = box?.size.width ?? 320.0;
    final zoom = _viewerCtrl.value.getMaxScaleOnAxis().clamp(0.3, 10.0);
    final radiusInPhotoPx =
        (_brushSizePx * 0.5 / zoom) * (photo.width / math.max(1.0, displayW));

    BackgroundRemovalService.paintBrushStroke(
      mask: mask,
      maxAlpha: _initialAlpha,
      width: photo.width,
      height: photo.height,
      normalizedPoints: pts,
      radiusPx: radiusInPhotoPx,
      softness: _brushSoftness,
      erase: _brushEraseMode,
    );
    await _rebuildPreview();
  }

  Future<void> _applyAndReturn(AppStrings s) async {
    final img = _previewUiImage;
    if (img == null || _busy) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = true;
      _busyMessage = s.isAr ? 'جاري حفظ الصورة المفرّغة...' : 'Saving cutout PNG...';
    });
    try {
      final savedPath = await BackgroundRemovalService.saveFinalCutoutPng(img);
      if (mounted) {
        Navigator.of(context).pop<String>(savedPath);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save cutout: $e')),
        );
      }
    }
  }

  bool get _isPaintTool => !_panZoomMode && _activeTool == _CutoutTool.brush;
  bool get _isWandTool =>
      !_panZoomMode && _activeTool == _CutoutTool.magicWand;
  bool get _isSmartTool =>
      !_panZoomMode && _activeTool == _CutoutTool.smartSelect;
  bool get _isDirectTool => _isPaintTool || _isWandTool || _isSmartTool;

  // ---- Raw pointer handling: 1 finger = brush / wand / smart select, 2 fingers = pinch-zoom & pan ----
  void _onStagePointerDown(PointerDownEvent e) {
    _ptrCount++;
    if (_ptrCount >= 2) {
      _multiTouchLatch = true;
      _cancelDirectStroke();
      return;
    }
    if (_multiTouchLatch || !_isDirectTool || _busy) return;
    _directActive = true;
    final pt = _globalToNormalizedImagePoint(e.position);
    setState(() {
      if (pt != null) {
        _loupeNormPoint = pt;
        if (_isPaintTool || _isSmartTool) {
          _liveStrokeNorm = [pt];
        } else {
          _wandAimGlobalPos = e.position;
        }
      } else {
        _liveStrokeNorm = const [];
      }
    });
  }

  void _onStagePointerMove(PointerMoveEvent e) {
    if (!_directActive || _ptrCount != 1 || _multiTouchLatch) return;
    final pt = _globalToNormalizedImagePoint(e.position);
    if (pt == null) return;
    setState(() {
      _loupeNormPoint = pt;
      if (_isPaintTool || _isSmartTool) {
        _liveStrokeNorm = [..._liveStrokeNorm, pt];
      } else {
        _wandAimGlobalPos = e.position;
      }
    });
  }

  void _onStagePointerUp(PointerUpEvent e) {
    _ptrCount = math.max(0, _ptrCount - 1);
    if (_ptrCount > 0) return;
    final latched = _multiTouchLatch;
    _multiTouchLatch = false;
    if (_directActive && !latched) {
      _finishDirectStroke();
    } else {
      _cancelDirectStroke();
    }
  }

  void _onStagePointerCancel(PointerCancelEvent e) {
    _ptrCount = math.max(0, _ptrCount - 1);
    if (_ptrCount == 0) _multiTouchLatch = false;
    _cancelDirectStroke();
  }

  void _cancelDirectStroke() {
    if (!_directActive && _liveStrokeNorm.isEmpty && _loupeNormPoint == null) {
      return;
    }
    _directActive = false;
    if (!mounted) return;
    setState(() {
      _loupeNormPoint = null;
      _wandAimGlobalPos = null;
      _liveStrokeNorm = const [];
    });
  }

  void _finishDirectStroke() {
    final s = AppStrings.of(context);
    final wandPos = _wandAimGlobalPos;
    final stroke = List<Offset>.from(_liveStrokeNorm);
    final paint = _isPaintTool;
    final smart = _isSmartTool;
    final wand = _isWandTool;
    _directActive = false;
    setState(() {
      _loupeNormPoint = null;
      _wandAimGlobalPos = null;
      if (!paint) _liveStrokeNorm = const [];
    });
    if (paint) {
      _finishBrushStroke();
    } else if (smart) {
      if (stroke.isNotEmpty) _handleSmartSelectPoints(stroke, s);
    } else if (wand && wandPos != null) {
      _handleMagicWandTap(wandPos, s);
    }
  }

  // ---- Free pinch-zoom + pan (works in EVERY tool without pressing any zoom button!) ----
  void _onZoomScaleStart(ScaleStartDetails d) {
    _zoomActive = false;
    if (!_isDirectTool || d.pointerCount >= 2) {
      _zoomActive = true;
      _zoomBase = Matrix4.copy(_viewerCtrl.value);
      _zoomFocalStart = d.localFocalPoint;
      _zoomScaleStart = 1.0;
    }
  }

  void _onZoomScaleUpdate(ScaleUpdateDetails d) {
    // A single finger belongs to the brush / wand / smart tool until a 2nd finger touches the screen.
    final allowPanZoom = !_isDirectTool || d.pointerCount >= 2;
    if (!allowPanZoom) {
      // If user lifted from 2 fingers back to 1 while multi-touch latched, pause pan instead of jumping!
      _zoomActive = false;
      return;
    }
    // Latch focal point at the exact moment 2nd finger lands -> ZERO viewport jump!
    if (!_zoomActive) {
      _zoomActive = true;
      _zoomBase = Matrix4.copy(_viewerCtrl.value);
      _zoomFocalStart = d.localFocalPoint;
      _zoomScaleStart = d.scale <= 0.01 ? 1.0 : d.scale;
      return;
    }
    final inv = Matrix4.tryInvert(_zoomBase);
    if (inv == null) return;
    final p = MatrixUtils.transformPoint(inv, _zoomFocalStart);
    final s0 = _zoomBase.getMaxScaleOnAxis();
    final relScale = d.scale / math.max(0.01, _zoomScaleStart);
    final sc = (s0 * relScale).clamp(0.8, 10.0).toDouble();
    final box = _stageKey.currentContext?.findRenderObject() as RenderBox?;
    final w = box?.size.width ?? 360.0;
    final h = box?.size.height ?? 520.0;
    final tx = (d.localFocalPoint.dx - sc * p.dx)
        .clamp(w * 0.20 - sc * w, w * 0.80)
        .toDouble();
    final ty = (d.localFocalPoint.dy - sc * p.dy)
        .clamp(h * 0.20 - sc * h, h * 0.80)
        .toDouble();
    final m = Matrix4.identity()
      ..setEntry(0, 0, sc)
      ..setEntry(1, 1, sc)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
    setState(() => _viewerCtrl.value = m);
  }

  void _onZoomScaleEnd(ScaleEndDetails d) {
    _zoomActive = false;
  }

  void _resetZoomView() {
    HapticFeedback.selectionClick();
    setState(() => _viewerCtrl.value = Matrix4.identity());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool interactivePaint = _isPaintTool;
    final bool interactiveSmart = _isSmartTool;

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          // ---- TOP HEADER BAR ----
          Container(
            decoration: BoxDecoration(
              gradient: isDark ? null : AppColors.canvaHeaderGradient,
              color: isDark ? AppColors.darkSurface : null,
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 10, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.undo_rounded,
                        color: _undoStack.isNotEmpty
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.35),
                      ),
                      onPressed: _undoStack.isNotEmpty ? _undo : null,
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.redo_rounded,
                        color: _redoStack.isNotEmpty
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.35),
                      ),
                      onPressed: _redoStack.isNotEmpty ? _redo : null,
                    ),
                    // Press-and-hold Compare Original
                    GestureDetector(
                      onTapDown: (_) => setState(() => _comparingOriginal = true),
                      onTapUp: (_) => setState(() => _comparingOriginal = false),
                      onTapCancel: () => setState(() => _comparingOriginal = false),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.compare_rounded,
                          size: 21,
                          color: _comparingOriginal
                              ? AppColors.secondaryTeal
                              : Colors.white,
                        ),
                      ),
                    ),
                    const Spacer(),
                    // Reset view to fit (pinch to zoom & drag with 2 fingers anywhere, any tool!)
                    GestureDetector(
                      onTap: _resetZoomView,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        margin: const EdgeInsetsDirectional.only(end: 6),
                        decoration: BoxDecoration(
                          color: _viewerCtrl.value.getMaxScaleOnAxis() > 1.02
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.fit_screen_rounded,
                              size: 18,
                              color: _viewerCtrl.value.getMaxScaleOnAxis() > 1.02
                                  ? AppColors.primaryViolet
                                  : Colors.white,
                            ),
                            if (_viewerCtrl.value.getMaxScaleOnAxis() > 1.02) ...[
                              const SizedBox(width: 4),
                              Text(
                                '${(_viewerCtrl.value.getMaxScaleOnAxis() * 100).round()}%',
                                style: const TextStyle(
                                  color: AppColors.primaryViolet,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    // Apply button
                    GestureDetector(
                      onTap: _busy ? null : () => _applyAndReturn(s),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_rounded,
                                size: 17, color: AppColors.primaryViolet),
                            const SizedBox(width: 4),
                            Text(
                              s.isAr ? 'تطبيق' : 'Apply',
                              style: const TextStyle(
                                color: AppColors.primaryViolet,
                                fontWeight: FontWeight.w900,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ---- INTERACTIVE CHECKERBOARD CUTOUT STAGE ----
          Expanded(
            child: Stack(
              children: [
                if (_loadingPhoto)
                  const Center(child: CircularProgressIndicator())
                else if (_photo != null && _previewUiImage != null)
                  Positioned.fill(
                    child: ClipRect(
                      key: _stageKey,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _onStagePointerDown,
                        onPointerMove: _onStagePointerMove,
                        onPointerUp: _onStagePointerUp,
                        onPointerCancel: _onStagePointerCancel,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onScaleStart: _onZoomScaleStart,
                          onScaleUpdate: _onZoomScaleUpdate,
                          onScaleEnd: _onZoomScaleEnd,
                          child: Transform(
                            transform: _viewerCtrl.value,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(18),
                                child: AspectRatio(
                                  aspectRatio:
                                      _photo!.width / math.max(1, _photo!.height),
                            child: Container(
                              key: _imageBoxKey,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.borderSubtle(isDark),
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  const CustomPaint(
                                    painter: CheckerboardPainter(
                                      light: Color(0xFFF3F4F6),
                                      dark: Color(0xFFDCDCE6),
                                    ),
                                  ),
                                  RawImage(
                                    image: _comparingOriginal
                                        ? _originalUiImage
                                        : _previewUiImage,
                                    fit: BoxFit.fill,
                                  ),
                                  if (_selectionOverlayImage != null &&
                                      !_comparingOriginal)
                                    IgnorePointer(
                                      child: RawImage(
                                        image: _selectionOverlayImage,
                                        fit: BoxFit.fill,
                                      ),
                                    ),
                                  if (_liveStrokeNorm.isNotEmpty)
                                    CustomPaint(
                                      painter: _LiveCutoutStrokePainter(
                                        points: _liveStrokeNorm,
                                        strokeWidth: (interactiveSmart
                                                ? _smartPointerSize
                                                : _brushSizePx) /
                                            _viewerCtrl.value
                                                .getMaxScaleOnAxis()
                                                .clamp(0.3, 10.0),
                                        erase: interactiveSmart
                                            ? _smartInstantErase
                                            : _brushEraseMode,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // ---- PRO 2.6× FLOATING PRECISION MAGNIFYING LOUPE (AWAY FROM FINGER!) ----
                if (_loupeNormPoint != null &&
                    _previewUiImage != null &&
                    _photo != null &&
                    !_busy)
                  _buildPrecisionLoupe(
                    s: s,
                    isDark: isDark,
                    normPoint: _loupeNormPoint!,
                    isBrush: interactivePaint || interactiveSmart,
                  ),

                // Floating Status / Hint Pill
                if (_statusBadge != null && !_busy && _loupeNormPoint == null)
                  Positioned(
                    top: 10,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF181926).withValues(alpha: 0.86),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            _comparingOriginal
                                ? (s.isAr ? 'الصورة الأصلية' : 'Original Photo')
                                : _statusBadge!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // AI Processing Overlay
                if (_busy)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.42),
                      child: Center(
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 290),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 22, vertical: 18),
                          decoration: BoxDecoration(
                            color: AppColors.cardSurface(isDark),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_busyProgress != null) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(99),
                                  child: LinearProgressIndicator(
                                    value: _busyProgress! > 0
                                        ? _busyProgress
                                        : null,
                                    minHeight: 7,
                                    backgroundColor: AppColors.chipFill(isDark),
                                    valueColor:
                                        const AlwaysStoppedAnimation<Color>(
                                      AppColors.primaryViolet,
                                    ),
                                  ),
                                ),
                              ] else
                                const CircularProgressIndicator(
                                  color: AppColors.primaryViolet,
                                ),
                              const SizedBox(height: 12),
                              Text(
                                _busyMessage ?? '',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                              if (_busySubtext != null) ...[
                                const SizedBox(height: 5),
                                Text(
                                  _busySubtext!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.2,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textMuted(isDark),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // ---- BOTTOM CONTEXTUAL CONTROLS PANEL ----
          Container(
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
              border: Border(
                top: BorderSide(color: AppColors.borderSubtle(isDark)),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                    child: _buildToolControls(s, isDark),
                  ),
                  Divider(height: 1, color: AppColors.borderSubtle(isDark)),
                  // 6 Studio Tool Tabs (incl. dedicated Smart Edge-Aware Select & Magic Remove!)
                  SizedBox(
                    height: 62,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _toolTab(
                          _CutoutTool.aiAuto,
                          Icons.auto_fix_high_rounded,
                          s.isAr ? 'ذكاء AI' : 'AI Auto',
                          isDark,
                        ),
                        _toolTab(
                          _CutoutTool.smartSelect,
                          Icons.gesture_rounded,
                          s.isAr ? 'تحديد ذكي' : 'Smart',
                          isDark,
                        ),
                        _toolTab(
                          _CutoutTool.magicWand,
                          Icons.colorize_rounded,
                          s.isAr ? 'إزالة لون' : 'Color',
                          isDark,
                        ),
                        _toolTab(
                          _CutoutTool.brush,
                          Icons.cleaning_services_rounded,
                          s.isAr ? 'ممحاة' : 'Brush',
                          isDark,
                        ),
                        _toolTab(
                          _CutoutTool.outline,
                          Icons.border_style_rounded,
                          s.isAr ? 'إطار' : 'Outline',
                          isDark,
                        ),
                        _toolTab(
                          _CutoutTool.background,
                          Icons.blur_on_rounded,
                          s.isAr ? 'خلفية' : 'Backdrop',
                          isDark,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolTab(
    _CutoutTool tool,
    IconData icon,
    String label,
    bool isDark,
  ) {
    final active = _activeTool == tool;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _activeTool = tool;
          if (tool == _CutoutTool.brush || tool == _CutoutTool.magicWand) {
            _panZoomMode = false;
          }
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 21,
              color: active
                  ? AppColors.primaryViolet
                  : AppColors.textMuted(isDark),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolControls(AppStrings s, bool isDark) {
    switch (_activeTool) {
      case _CutoutTool.aiAuto:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _primaryChip(
                    Icons.auto_awesome_rounded,
                    _rmbgReady
                        ? (s.isAr ? 'عزل احترافي Pro ✓' : 'RMBG Pro ✓')
                        : (s.isAr ? 'عزل احترافي Pro' : 'RMBG Pro AI'),
                    () => _runAiRemoval('rmbg14', s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.hd_rounded,
                    _isnetReady
                        ? (s.isAr ? 'محرك HD ✓' : 'ISNet HD ✓')
                        : (s.isAr ? 'محرك HD' : 'ISNet HD'),
                    false,
                    isDark,
                    () => _runAiRemoval('isnet', s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.bolt_rounded,
                    s.isAr ? 'عزل سريع' : 'Fast AI',
                    false,
                    isDark,
                    () => _runAiRemoval('subject', s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.person_outline_rounded,
                    s.isAr ? 'أشخاص (بدون نت)' : 'Person (Offline)',
                    false,
                    isDark,
                    () => _runAiRemoval('person', s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.format_color_reset_rounded,
                    s.isAr ? 'خلفية سادة' : 'Solid BG',
                    false,
                    isDark,
                    () => _runAutoSolidBgRemoval(s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.auto_fix_high_rounded,
                    s.isAr
                        ? (_defringe ? 'إزالة الهالة ✓' : 'إزالة الهالة')
                        : (_defringe ? 'De-fringe ✓' : 'De-fringe'),
                    _defringe,
                    isDark,
                    () {
                      HapticFeedback.selectionClick();
                      setState(() => _defringe = !_defringe);
                      _rebuildPreview();
                    },
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.invert_colors_rounded,
                    s.isAr ? 'عكس التحديد' : 'Invert',
                    false,
                    isDark,
                    () => _runInvertMask(s),
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.restart_alt_rounded,
                    s.isAr ? 'إعادة للأصل' : 'Reset',
                    false,
                    isDark,
                    _resetMask,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  s.isAr
                      ? 'الحواف (${_edgeShift > 0 ? '+$_edgeShift' : '$_edgeShift'})'
                      : 'Edge (${_edgeShift > 0 ? '+$_edgeShift' : '$_edgeShift'})',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _edgeShift.toDouble(),
                    min: -3,
                    max: 3,
                    divisions: 6,
                    onChanged: (v) => setState(() => _edgeShift = v.round()),
                    onChangeEnd: (_) => _rebuildPreview(),
                  ),
                ),
                Text(
                  s.isAr ? 'النعومة ($_edgeFeather)' : 'Soft ($_edgeFeather)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _edgeFeather > 0
                        ? AppColors.primaryViolet
                        : AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _edgeFeather.toDouble().clamp(0.0, 24.0),
                    min: 0,
                    max: 24,
                    divisions: 24,
                    onChanged: (v) {
                      final next = v.round();
                      if (next != _edgeFeather) {
                        setState(() => _edgeFeather = next);
                        _scheduleRebuildPreview();
                      }
                    },
                    onChangeEnd: (_) {
                      _previewDebounce?.cancel();
                      _rebuildPreview();
                    },
                  ),
                ),
              ],
            ),
          ],
        );

      case _CutoutTool.smartSelect:
        final hasSelection = _smartSelectionMask != null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _actionChip(
                    Icons.auto_fix_normal_rounded,
                    s.isAr ? 'إزالة سحرية فورية' : 'Magic Instant Erase',
                    _smartInstantErase,
                    isDark,
                    () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _smartInstantErase = true;
                        _clearSmartSelection();
                        _statusBadge = s.isAr
                            ? 'اضغط أو اسحب فوق أي شيء لإزالته فوراً باكتشاف حوافه'
                            : 'Tap or swipe over any object to erase along its exact edges';
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  _actionChip(
                    Icons.select_all_rounded,
                    s.isAr ? 'تحديد ذكي (معاينة)' : 'Smart Select',
                    !_smartInstantErase,
                    isDark,
                    () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _smartInstantErase = false;
                        _statusBadge = s.isAr
                            ? 'حدد أي عنصر لاكتشاف حوافه بدقة ثم اختر حذف أو عزل'
                            : 'Tap or brush an object to snap to its edges, then delete or keep';
                      });
                    },
                  ),
                  if (!_smartInstantErase) ...[
                    const SizedBox(width: 8),
                    _actionChip(
                      _smartAddMode ? Icons.add_circle_outline : Icons.remove_circle_outline,
                      _smartAddMode
                          ? (s.isAr ? '+ إضافة للتحديد' : '+ Add')
                          : (s.isAr ? '- طرح من التحديد' : '- Subtract'),
                      false,
                      isDark,
                      () {
                        HapticFeedback.selectionClick();
                        setState(() => _smartAddMode = !_smartAddMode);
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (hasSelection && !_smartInstantErase) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _primaryChip(
                      Icons.delete_outline_rounded,
                      s.isAr ? 'حذف المحدد' : 'Delete Selected',
                      () => _applySmartSelectionAction('erase', s),
                    ),
                    const SizedBox(width: 8),
                    _actionChip(
                      Icons.crop_free_rounded,
                      s.isAr ? 'إبقاء المحدد فقط' : 'Keep Only',
                      false,
                      isDark,
                      () => _applySmartSelectionAction('keepOnly', s),
                    ),
                    const SizedBox(width: 8),
                    _actionChip(
                      Icons.restore_rounded,
                      s.isAr ? 'استرجاع' : 'Restore',
                      false,
                      isDark,
                      () => _applySmartSelectionAction('restore', s),
                    ),
                    const SizedBox(width: 8),
                    _actionChip(
                      Icons.close_rounded,
                      s.isAr ? 'إلغاء التحديد' : 'Clear',
                      false,
                      isDark,
                      () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _clearSmartSelection();
                          _statusBadge = null;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  s.isAr
                      ? 'دقة الحواف (${(_smartSensitivity * 100).round()}%)'
                      : 'Edge Smart (${(_smartSensitivity * 100).round()}%)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _smartSensitivity,
                    min: 0.12,
                    max: 0.88,
                    onChanged: (v) => setState(() => _smartSensitivity = v),
                  ),
                ),
                Text(
                  s.isAr
                      ? 'المؤشر ${_smartPointerSize.round()}'
                      : 'Size ${_smartPointerSize.round()}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                SizedBox(
                  width: 88,
                  child: Slider(
                    value: _smartPointerSize,
                    min: 12,
                    max: 64,
                    onChanged: (v) => setState(() => _smartPointerSize = v),
                  ),
                ),
              ],
            ),
          ],
        );

      case _CutoutTool.magicWand:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.isAr
                        ? 'اضغط على أي لون في الخلفية لحذفه فورًا'
                        : 'Tap any background color on the photo to erase it',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _actionChip(
                  _wandConnectedOnly
                      ? Icons.grain_rounded
                      : Icons.select_all_rounded,
                  _wandConnectedOnly
                      ? (s.isAr ? 'منطقة متصلة' : 'Connected')
                      : (s.isAr ? 'كل اللون' : 'All Color'),
                  !_wandConnectedOnly,
                  isDark,
                  () => setState(() => _wandConnectedOnly = !_wandConnectedOnly),
                ),
              ],
            ),
            Row(
              children: [
                Text(
                  s.isAr
                      ? 'الحساسية ${(_wandTolerance * 100).round()}%'
                      : 'Tolerance ${(_wandTolerance * 100).round()}%',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _wandTolerance,
                    min: 0.05,
                    max: 0.55,
                    onChanged: (v) => setState(() => _wandTolerance = v),
                  ),
                ),
              ],
            ),
          ],
        );

      case _CutoutTool.brush:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _actionChip(
                  Icons.cleaning_services_rounded,
                  s.isAr ? 'ممحاة' : 'Erase',
                  _brushEraseMode && !_panZoomMode,
                  isDark,
                  () => setState(() {
                    _brushEraseMode = true;
                    _panZoomMode = false;
                  }),
                ),
                const SizedBox(width: 8),
                _actionChip(
                  Icons.brush_rounded,
                  s.isAr ? 'استرجاع' : 'Restore',
                  !_brushEraseMode && !_panZoomMode,
                  isDark,
                  () => setState(() {
                    _brushEraseMode = false;
                    _panZoomMode = false;
                  }),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet
                        .withValues(alpha: isDark ? 0.2 : 0.09),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.pinch_rounded,
                        size: 13,
                        color: AppColors.primaryViolet,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        s.isAr ? 'قرّب بإصبعين بحرية' : 'Pinch 2 fingers to zoom',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryViolet,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Text(
                  s.isAr
                      ? 'الحجم ${_brushSizePx.round()}'
                      : 'Size ${_brushSizePx.round()}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _brushSizePx.clamp(4.0, 90.0),
                    min: 4,
                    max: 90,
                    onChanged: (v) => setState(() => _brushSizePx = v),
                  ),
                ),
                Text(
                  s.isAr ? 'النعومة' : 'Soft',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                SizedBox(
                  width: 96,
                  child: Slider(
                    value: _brushSoftness,
                    min: 0.0,
                    max: 0.9,
                    onChanged: (v) => setState(() => _brushSoftness = v),
                  ),
                ),
              ],
            ),
          ],
        );

      case _CutoutTool.outline:
        const outlineSwatches = <Color>[
          Color(0xFFFFFFFF),
          Color(0xFF181926),
          Color(0xFFFF2EE6),
          Color(0xFF00F0FF),
          Color(0xFFFFD60A),
          Color(0xFF7C3AED),
          Color(0xFF39FF14),
          Color(0xFFFF3B30),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  s.isAr
                      ? 'سُمك إطار الملصق ($_outlineRadius)'
                      : 'Sticker Outline ($_outlineRadius)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _outlineRadius.toDouble(),
                    min: 0,
                    max: 16,
                    divisions: 16,
                    onChanged: (v) => setState(() => _outlineRadius = v.round()),
                    onChangeEnd: (_) => _rebuildPreview(),
                  ),
                ),
              ],
            ),
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  GestureDetector(
                    onTap: () {
                      showModalBottomSheet(
                        context: context,
                        backgroundColor: Colors.transparent,
                        builder: (_) => ColorPickerSheet(
                          initialColor: Color(_outlineColor),
                          onColorSelected: (c) {
                            setState(() {
                              _outlineColor = c.toArgbInt();
                              if (_outlineRadius == 0) _outlineRadius = 6;
                            });
                            _rebuildPreview();
                          },
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      margin: const EdgeInsetsDirectional.only(end: 8),
                      decoration: BoxDecoration(
                        color: AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: AppColors.primaryViolet),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.palette_outlined,
                              size: 14, color: AppColors.primaryViolet),
                          const SizedBox(width: 4),
                          Text(
                            s.isAr ? 'مخصص' : 'Custom',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryViolet,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ...outlineSwatches.map((c) {
                    final sel = _outlineColor == c.toArgbInt();
                    return Padding(
                      padding: const EdgeInsetsDirectional.only(end: 7),
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _outlineColor = c.toArgbInt();
                            if (_outlineRadius == 0) _outlineRadius = 6;
                          });
                          _rebuildPreview();
                        },
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: sel
                                  ? AppColors.primaryViolet
                                  : AppColors.borderSubtle(isDark),
                              width: sel ? 2.6 : 1.2,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        );

      case _CutoutTool.background:
        const bgSwatches = <Color>[
          Color(0xFFFFFFFF),
          Color(0xFF14141F),
          Color(0xFF7C3AED),
          Color(0xFFEC4899),
          Color(0xFF0EA5E9),
          Color(0xFF10B981),
          Color(0xFFF59E0B),
          Color(0xFFF3E8FF),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _actionChip(
                  Icons.grid_on_rounded,
                  s.isAr ? 'شفاف (PNG)' : 'Transparent',
                  _bgMode == CutoutBgMode.transparent,
                  isDark,
                  () {
                    setState(() => _bgMode = CutoutBgMode.transparent);
                    _rebuildPreview();
                  },
                ),
                const SizedBox(width: 7),
                _actionChip(
                  Icons.blur_on_rounded,
                  s.isAr ? 'طمس الخلفية' : 'Blur BG',
                  _bgMode == CutoutBgMode.blurOriginal,
                  isDark,
                  () {
                    setState(() => _bgMode = CutoutBgMode.blurOriginal);
                    _rebuildPreview();
                  },
                ),
                const SizedBox(width: 7),
                _actionChip(
                  Icons.palette_outlined,
                  s.isAr ? 'لون خلفية' : 'Solid Color',
                  _bgMode == CutoutBgMode.solidColor,
                  isDark,
                  () {
                    setState(() => _bgMode = CutoutBgMode.solidColor);
                    _rebuildPreview();
                  },
                ),
              ],
            ),
            if (_bgMode == CutoutBgMode.blurOriginal)
              Row(
                children: [
                  Text(
                    s.isAr
                        ? 'شدة الطمس ($_bgBlurRadius)'
                        : 'Blur Strength ($_bgBlurRadius)',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _bgBlurRadius.toDouble(),
                      min: 3,
                      max: 24,
                      divisions: 21,
                      onChanged: (v) => setState(() => _bgBlurRadius = v.round()),
                      onChangeEnd: (_) => _rebuildPreview(),
                    ),
                  ),
                ],
              ),
            if (_bgMode == CutoutBgMode.solidColor) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    GestureDetector(
                      onTap: () {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          builder: (_) => ColorPickerSheet(
                            initialColor: Color(_bgSolidColor),
                            onColorSelected: (c) {
                              setState(() => _bgSolidColor = c.toArgbInt());
                              _rebuildPreview();
                            },
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        margin: const EdgeInsetsDirectional.only(end: 8),
                        decoration: BoxDecoration(
                          color: AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: AppColors.primaryViolet),
                        ),
                        child: Center(
                          child: Text(
                            s.isAr ? 'مخصص' : 'Custom',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryViolet,
                            ),
                          ),
                        ),
                      ),
                    ),
                    ...bgSwatches.map((c) {
                      final sel = _bgSolidColor == c.toArgbInt();
                      return Padding(
                        padding: const EdgeInsetsDirectional.only(end: 7),
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _bgSolidColor = c.toArgbInt());
                            _rebuildPreview();
                          },
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: sel
                                    ? AppColors.primaryViolet
                                    : AppColors.borderSubtle(isDark),
                                width: sel ? 2.6 : 1.2,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          ],
        );
    }
  }

  Widget _primaryChip(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          gradient: AppColors.primaryGradient,
          borderRadius: BorderRadius.circular(99),
          boxShadow: [
            BoxShadow(
              color: AppColors.primaryViolet.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionChip(
    IconData icon,
    String label,
    bool active,
    bool isDark,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: 0.16)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active
                  ? AppColors.primaryViolet
                  : AppColors.textPrimary(isDark),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: active
                    ? AppColors.primaryViolet
                    : AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Pro 2.6× Floating Magnifying Loupe:
  /// Automatically stays in the top corner OPPOSITE your finger so you can see
  /// exact pixel edges, brush circle, and crosshair while erasing or selecting!
  Widget _buildPrecisionLoupe({
    required AppStrings s,
    required bool isDark,
    required Offset normPoint,
    required bool isBrush,
  }) {
    const double loupeSize = 126.0;
    const double magnification = 2.6;

    final bool isSmart = _activeTool == _CutoutTool.smartSelect;
    // Auto-dodge finger: if finger is on the left half, dock loupe on top-right; else top-left!
    final bool placeOnRight = normPoint.dx < 0.5;
    final Color accentColor = isSmart
        ? (_smartInstantErase ? const Color(0xFFFF3B30) : const Color(0xFF00E0C6))
        : !isBrush
            ? AppColors.primaryViolet
            : (_brushEraseMode
                ? const Color(0xFFFF3B30)
                : const Color(0xFF10B981));

    final box = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final displayW = box?.size.width ?? 320.0;
    final zoom = _viewerCtrl.value.getMaxScaleOnAxis().clamp(0.3, 10.0);
    final double activeSizePx = isSmart ? _smartPointerSize : _brushSizePx;
    // Compute exact pointer diameter in photo pixels so the loupe ring matches 1:1!
    final double brushDiameterInPhotoPx =
        (activeSizePx / zoom) * (_photo!.width / math.max(1.0, displayW));

    final String modeLabel = isSmart
        ? (_smartInstantErase
            ? (s.isAr ? 'إزالة سحرية • 2.6×' : 'Magic Erase • 2.6×')
            : (s.isAr ? 'تحديد ذكي • 2.6×' : 'Smart Select • 2.6×'))
        : !isBrush
            ? (s.isAr ? 'عصا سحرية • 2.6×' : 'Wand • 2.6×')
            : _brushEraseMode
                ? (s.isAr ? 'ممحاة • 2.6×' : 'Erase • 2.6×')
                : (s.isAr ? 'استرجاع • 2.6×' : 'Restore • 2.6×');

    return Positioned(
      top: 14,
      left: placeOnRight ? null : 14,
      right: placeOnRight ? 14 : null,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: loupeSize,
              height: loupeSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.34),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                  BoxShadow(
                    color: accentColor.withValues(alpha: 0.45),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: ClipOval(
                child: CustomPaint(
                  size: const Size(loupeSize, loupeSize),
                  painter: _MagnifierLoupePainter(
                    image: _previewUiImage!,
                    normCenter: normPoint,
                    magnification: magnification,
                    liveStrokeNorm: isBrush ? _liveStrokeNorm : const [],
                    brushDiameterInPhotoPx:
                        isBrush ? brushDiameterInPhotoPx : 0.0,
                    accentColor: accentColor,
                    isBrush: isBrush,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF181926).withValues(alpha: 0.90),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: accentColor.withValues(alpha: 0.7),
                  width: 1,
                ),
              ),
              child: Text(
                modeLabel,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MagnifierLoupePainter extends CustomPainter {
  final ui.Image image;
  final Offset normCenter;
  final double magnification;
  final List<Offset> liveStrokeNorm;
  final double brushDiameterInPhotoPx;
  final Color accentColor;
  final bool isBrush;

  const _MagnifierLoupePainter({
    required this.image,
    required this.normCenter,
    required this.magnification,
    required this.liveStrokeNorm,
    required this.brushDiameterInPhotoPx,
    required this.accentColor,
    required this.isBrush,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Crisp checkerboard transparency backdrop inside the loupe
    const double cell = 9.0;
    final pLight = Paint()..color = const Color(0xFFF3F4F6);
    final pDark = Paint()..color = const Color(0xFFDCDCE6);
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final even = ((x ~/ cell) + (y ~/ cell)).isEven;
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), even ? pLight : pDark);
      }
    }

    // 2. Compute zoomed photo patch centered on finger's exact pixel
    final double imgW = image.width.toDouble();
    final double imgH = image.height.toDouble();
    final double pxX = normCenter.dx * imgW;
    final double pxY = normCenter.dy * imgH;

    // Show a window of (minDim / 3.2 / magnification) photo pixels across the loupe
    final double patchSpanPx = (math.min(imgW, imgH) / 1.45) / magnification;
    final double halfSpan = patchSpanPx * 0.5;
    final srcRect = Rect.fromLTRB(
      pxX - halfSpan,
      pxY - halfSpan,
      pxX + halfSpan,
      pxY + halfSpan,
    );
    final dstRect = Offset.zero & size;

    canvas.drawImageRect(
      image,
      srcRect,
      dstRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final double pxToLoupe = size.width / math.max(1.0, patchSpanPx);

    // 3. Draw the active live brush stroke inside the loupe too!
    if (isBrush && liveStrokeNorm.isNotEmpty) {
      final strokePaint = Paint()
        ..color = accentColor.withValues(alpha: 0.42)
        ..strokeWidth = (brushDiameterInPhotoPx * pxToLoupe).clamp(4.0, size.width * 0.9)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      Offset toLoupePt(Offset norm) {
        final lx = (norm.dx * imgW - srcRect.left) * pxToLoupe;
        final ly = (norm.dy * imgH - srcRect.top) * pxToLoupe;
        return Offset(lx, ly);
      }

      final path = Path();
      final p0 = toLoupePt(liveStrokeNorm.first);
      path.moveTo(p0.dx, p0.dy);
      if (liveStrokeNorm.length == 1) {
        path.lineTo(p0.dx + 0.5, p0.dy + 0.5);
      } else {
        for (int i = 1; i < liveStrokeNorm.length; i++) {
          final p = toLoupePt(liveStrokeNorm[i]);
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, strokePaint);
    }

    // 4. Exact scaled brush preview circle (when in Brush mode)
    final center = Offset(size.width / 2, size.height / 2);
    if (isBrush && brushDiameterInPhotoPx > 0) {
      final r = (brushDiameterInPhotoPx * 0.5 * pxToLoupe)
          .clamp(4.0, size.width * 0.44);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }

    // 5. Razor-sharp precision center crosshair (+)
    final crossHalo = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    final crossLine = Paint()
      ..color = accentColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    const double arm = 8.0;
    canvas.drawLine(center + const Offset(-arm, 0), center + const Offset(arm, 0), crossHalo);
    canvas.drawLine(center + const Offset(0, -arm), center + const Offset(0, arm), crossHalo);
    canvas.drawLine(center + const Offset(-arm, 0), center + const Offset(arm, 0), crossLine);
    canvas.drawLine(center + const Offset(0, -arm), center + const Offset(0, arm), crossLine);

    // Subtle inner rim highlight
    canvas.drawCircle(
      center,
      size.width / 2 - 1.5,
      Paint()
        ..color = accentColor.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _MagnifierLoupePainter oldDelegate) => true;
}

class _LiveCutoutStrokePainter extends CustomPainter {
  final List<Offset> points;
  final double strokeWidth;
  final bool erase;

  const _LiveCutoutStrokePainter({
    required this.points,
    required this.strokeWidth,
    required this.erase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = (erase ? const Color(0xFFFF3B30) : const Color(0xFF10B981))
          .withValues(alpha: 0.45)
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(points.first.dx * size.width, points.first.dy * size.height);
    if (points.length == 1) {
      path.lineTo(
        points.first.dx * size.width + 0.5,
        points.first.dy * size.height + 0.5,
      );
    } else {
      for (int i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx * size.width, points[i].dy * size.height);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _LiveCutoutStrokePainter oldDelegate) => true;
}
