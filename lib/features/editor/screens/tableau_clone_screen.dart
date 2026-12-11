import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../templates/models/template_model.dart';
import '../models/background_state.dart';
import '../providers/custom_assets_provider.dart';
import '../services/tableau_clone_service.dart';
import '../widgets/layer_renderer.dart';

/// Full-Screen Interactive Reference Tableau Analyzer & Pre-Confirm Layout Editor:
/// - Automatically detects background, photo frames, tilt angles, text zones & decor
/// - Lets the user FULLY EDIT every detected box BEFORE confirming:
///   • Drag to move any box
///   • 4 corner + 4 edge resize handles for millimeter-accurate alignment
///   • Smooth rotation handle (with 0° magnetic snap)
///   • Duplicate, switch type (Photo / Text / Decor), straighten, delete
///   • Draw new frames manually OR 1-tap add / clear all
///   • Live "Preview Empty Template" toggle before converting!
class TableauCloneScreen extends ConsumerStatefulWidget {
  final String imagePath;

  const TableauCloneScreen({
    super.key,
    required this.imagePath,
  });

  @override
  ConsumerState<TableauCloneScreen> createState() => _TableauCloneScreenState();
}

class _TableauCloneScreenState extends ConsumerState<TableauCloneScreen> {
  final GlobalKey _imgBoxKey = GlobalKey();
  final TextEditingController _nameCtrl = TextEditingController();

  bool _analyzing = true;
  String? _error;
  TableauAnalysisResult? _analysis;
  List<DetectedTableauRegion> _regions = [];

  double _sensitivity = 0.50;
  bool _includePhotos = true;
  bool _includeTexts = true;
  bool _includeDecor = true;
  bool _forceWhiteBorders = true;
  bool _saveToMyTemplates = true;
  bool _previewEmptyMode = false;
  BackgroundType _bgTypeOverride = BackgroundType.solid;

  String? _selectedRegionId;
  bool _drawFrameMode = false;
  Offset? _drawStartNorm;
  Offset? _drawEndNorm;

  // Interactive transform scratch state (move / resize / rotate)
  DetectedTableauRegion? _dragBase;
  Offset _dragStartGlobal = Offset.zero;
  double _rotStartAngle = 0.0;
  double _rotBaseAngle = 0.0;

  @override
  void initState() {
    super.initState();
    _runAnalysis();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAnalysis() async {
    setState(() {
      _analyzing = true;
      _error = null;
      _selectedRegionId = null;
    });
    try {
      final result = await TableauCloneService.analyzeReferenceImage(
        imagePath: widget.imagePath,
        sensitivity: _sensitivity,
      );
      if (!mounted) return;
      setState(() {
        _analysis = result;
        _regions = List<DetectedTableauRegion>.from(result.regions);
        _bgTypeOverride = result.backgroundType;
        _analyzing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _analyzing = false;
      });
    }
  }

  RenderBox? get _stageBox =>
      _imgBoxKey.currentContext?.findRenderObject() as RenderBox?;

  Offset? _toNorm(Offset globalPos) {
    final box = _stageBox;
    if (box == null) return null;
    final local = box.globalToLocal(globalPos);
    return Offset(
      (local.dx / math.max(1.0, box.size.width)).clamp(0.0, 1.0),
      (local.dy / math.max(1.0, box.size.height)).clamp(0.0, 1.0),
    );
  }

  void _replaceRegion(DetectedTableauRegion updated) {
    setState(() {
      _regions = _regions
          .map((r) => r.id == updated.id ? updated : r)
          .toList();
    });
  }

  void _finishDrawFrame() {
    final a = _drawStartNorm;
    final b = _drawEndNorm;
    setState(() {
      _drawStartNorm = null;
      _drawEndNorm = null;
    });
    if (a == null || b == null) return;
    final left = math.min(a.dx, b.dx);
    final right = math.max(a.dx, b.dx);
    final top = math.min(a.dy, b.dy);
    final bottom = math.max(a.dy, b.dy);
    final w = right - left;
    final h = bottom - top;
    if (w < 0.04 || h < 0.04) return;

    final created = DetectedTableauRegion(
      id: const Uuid().v4(),
      kind: DetectedRegionKind.photo,
      x: left + w / 2,
      y: top + h / 2,
      w: w,
      h: h,
      rotation: 0.0,
      hasBorder: true,
      borderColor: 0xFFFFFFFF,
      borderWidth: 3.5,
    );
    setState(() {
      _regions = [..._regions, created];
      _selectedRegionId = created.id;
      _drawFrameMode = false;
    });
  }

  void _addQuickFrame() {
    final created = DetectedTableauRegion(
      id: const Uuid().v4(),
      kind: DetectedRegionKind.photo,
      x: 0.50,
      y: 0.50,
      w: 0.34,
      h: 0.28,
      rotation: 0.0,
      hasBorder: true,
      borderColor: 0xFFFFFFFF,
      borderWidth: 3.5,
    );
    setState(() {
      _regions = [..._regions, created];
      _selectedRegionId = created.id;
      _drawFrameMode = false;
    });
  }

  void _duplicateRegion(DetectedTableauRegion src) {
    final copy = DetectedTableauRegion(
      id: const Uuid().v4(),
      kind: src.kind,
      x: (src.x + 0.06).clamp(0.08, 0.92),
      y: (src.y + 0.06).clamp(0.08, 0.92),
      w: src.w,
      h: src.h,
      rotation: src.rotation,
      hasBorder: src.hasBorder,
      borderColor: src.borderColor,
      borderWidth: src.borderWidth,
      color: src.color,
      bgColor: src.bgColor,
    );
    setState(() {
      _regions = [..._regions, copy];
      _selectedRegionId = copy.id;
    });
  }

  void _updateRegionKind(String id, DetectedRegionKind nextKind) {
    setState(() {
      _regions = _regions
          .map((r) => r.id == id ? r.copyWith(kind: nextKind) : r)
          .toList();
    });
  }

  void _deleteRegion(String id) {
    setState(() {
      _regions = _regions.where((r) => r.id != id).toList();
      if (_selectedRegionId == id) _selectedRegionId = null;
    });
  }

  /// Resize selected box cleanly in its own local rotated frame along any edge/corner.
  void _applyResizeDrag({
    required Offset globalPos,
    required int dxSign, // -1 left, 0 none, +1 right
    required int dySign, // -1 top, 0 none, +1 bottom
  }) {
    final base = _dragBase;
    final box = _stageBox;
    if (base == null || box == null) return;
    final stageW = math.max(1.0, box.size.width);
    final stageH = math.max(1.0, box.size.height);

    final deltaPx = globalPos - _dragStartGlobal;
    // Rotate delta into box's local coordinate axes
    final cosA = math.cos(-base.rotation);
    final sinA = math.sin(-base.rotation);
    final localDxPx = deltaPx.dx * cosA - deltaPx.dy * sinA;
    final localDyPx = deltaPx.dx * sinA + deltaPx.dy * cosA;

    final baseWPx = base.w * stageW;
    final baseHPx = base.h * stageH;
    final minPx = 24.0;

    double nextWPx = baseWPx;
    double nextHPx = baseHPx;
    double shiftLocalX = 0.0;
    double shiftLocalY = 0.0;

    if (dxSign != 0) {
      final rawW = (baseWPx + dxSign * localDxPx).clamp(minPx, stageW * 0.98);
      final actualDeltaW = rawW - baseWPx;
      nextWPx = rawW;
      shiftLocalX = dxSign * (actualDeltaW * 0.5);
    }
    if (dySign != 0) {
      final rawH = (baseHPx + dySign * localDyPx).clamp(minPx, stageH * 0.98);
      final actualDeltaH = rawH - baseHPx;
      nextHPx = rawH;
      shiftLocalY = dySign * (actualDeltaH * 0.5);
    }

    // Rotate local center shift back into stage pixels
    final cosB = math.cos(base.rotation);
    final sinB = math.sin(base.rotation);
    final shiftStageX = shiftLocalX * cosB - shiftLocalY * sinB;
    final shiftStageY = shiftLocalX * sinB + shiftLocalY * cosB;

    final nextX = (base.x + shiftStageX / stageW).clamp(0.02, 0.98);
    final nextY = (base.y + shiftStageY / stageH).clamp(0.02, 0.98);

    _replaceRegion(
      base.copyWith(
        x: nextX,
        y: nextY,
        w: (nextWPx / stageW).clamp(0.04, 0.98),
        h: (nextHPx / stageH).clamp(0.04, 0.98),
      ),
    );
  }

  Future<void> _convertAndReturn() async {
    final analysis = _analysis;
    if (analysis == null) return;

    final tpl = TableauCloneService.buildEmptyTemplate(
      analysis: analysis,
      regions: _regions,
      titleAr: _nameCtrl.text,
      includePhotos: _includePhotos,
      includeTexts: _includeTexts,
      includeDecor: _includeDecor,
      forceWhiteBorders: _forceWhiteBorders,
      backgroundTypeOverride: _bgTypeOverride,
    );

    if (_saveToMyTemplates) {
      await ref.read(customAssetsProvider.notifier).saveCustomTemplate(tpl);
    }

    if (mounted) {
      Navigator.of(context).pop<TemplateModel>(tpl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final photoCount =
        _regions.where((r) => r.kind == DetectedRegionKind.photo).length;
    final textCount =
        _regions.where((r) => r.kind == DetectedRegionKind.text).length;
    final decorCount = _regions
        .where((r) =>
            r.kind == DetectedRegionKind.heart ||
            r.kind == DetectedRegionKind.moon)
        .length;

    DetectedTableauRegion? selectedRegion;
    if (_selectedRegionId != null) {
      for (final r in _regions) {
        if (r.id == _selectedRegionId) {
          selectedRegion = r;
          break;
        }
      }
    }

    final double aspect = _analysis != null
        ? (_analysis!.sourceWidth / math.max(1, _analysis!.sourceHeight))
        : 0.707;

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          // ---- TOP HEADER ----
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.isAr
                                ? 'محاكاة تابلوه من صورة'
                                : 'Clone Photo-Board Layout',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (!_analyzing && _analysis != null)
                            Text(
                              s.isAr
                                  ? 'اسحب وعدّل أي إطار قبل التحويل • $photoCount صور • $textCount نص'
                                  : 'Drag/resize boxes freely • $photoCount photos • $textCount texts',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    // Live Empty-Template Preview Toggle
                    IconButton(
                      tooltip: s.isAr ? 'معاينة القالب الفارغ' : 'Preview Empty Template',
                      onPressed: _analyzing
                          ? null
                          : () => setState(() => _previewEmptyMode = !_previewEmptyMode),
                      icon: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: _previewEmptyMode
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _previewEmptyMode
                              ? Icons.visibility_rounded
                              : Icons.visibility_outlined,
                          size: 18,
                          color: _previewEmptyMode
                              ? AppColors.primaryViolet
                              : Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: (_analyzing || _analysis == null)
                          ? null
                          : _convertAndReturn,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.auto_awesome_rounded,
                              size: 15,
                              color: AppColors.primaryViolet,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              s.isAr ? 'تأكيد القالب' : 'Confirm',
                              style: const TextStyle(
                                color: AppColors.primaryViolet,
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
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

          // ---- INTERACTIVE PREVIEW STAGE WITH FULL MOVE / RESIZE / ROTATE HANDLES ----
          Expanded(
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 52),
                    child: AspectRatio(
                      aspectRatio: aspect.clamp(0.45, 2.0),
                      child: GestureDetector(
                        onTap: () {
                          if (_selectedRegionId != null) {
                            setState(() => _selectedRegionId = null);
                          }
                        },
                        onPanStart: _drawFrameMode
                            ? (d) {
                                final p = _toNorm(d.globalPosition);
                                if (p != null) {
                                  setState(() {
                                    _drawStartNorm = p;
                                    _drawEndNorm = p;
                                  });
                                }
                              }
                            : null,
                        onPanUpdate: _drawFrameMode
                            ? (d) {
                                final p = _toNorm(d.globalPosition);
                                if (p != null) {
                                  setState(() => _drawEndNorm = p);
                                }
                              }
                            : null,
                        onPanEnd: _drawFrameMode ? (_) => _finishDrawFrame() : null,
                        child: Container(
                          key: _imgBoxKey,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: _drawFrameMode
                                  ? AppColors.secondaryTeal
                                  : AppColors.borderSubtle(isDark),
                              width: _drawFrameMode ? 2.2 : 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: LayoutBuilder(
                            builder: (_, box) {
                              int pIdx = 0;
                              int tIdx = 0;
                              final visibleRegions = _regions.where((r) {
                                if (r.kind == DetectedRegionKind.photo &&
                                    !_includePhotos) {
                                  return false;
                                }
                                if (r.kind == DetectedRegionKind.text &&
                                    !_includeTexts) {
                                  return false;
                                }
                                if ((r.kind == DetectedRegionKind.heart ||
                                        r.kind == DetectedRegionKind.moon) &&
                                    !_includeDecor) {
                                  return false;
                                }
                                return true;
                              }).toList();

                              return Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // Background layer (either Reference Image OR Live Empty Template Backdrop!)
                                  Positioned.fill(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: _previewEmptyMode
                                          ? _buildEmptyBackdropPreview()
                                          : Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                Image.file(
                                                  File(widget.imagePath),
                                                  fit: BoxFit.fill,
                                                ),
                                                Container(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.18),
                                                ),
                                              ],
                                            ),
                                    ),
                                  ),

                                  // Build labeled entries once, then render unselected boxes first
                                  // and the selected box LAST so its 8 handles + rotate knob stay on top!
                                  ...() {
                                    final entries = <({DetectedTableauRegion r, String label})>[];
                                    for (final r in visibleRegions) {
                                      final lbl = switch (r.kind) {
                                        DetectedRegionKind.photo => s.isAr ? 'صورة ${++pIdx}' : 'Pic ${++pIdx}',
                                        DetectedRegionKind.text => s.isAr ? 'نص ${++tIdx}' : 'Text ${++tIdx}',
                                        DetectedRegionKind.heart => '❤️',
                                        DetectedRegionKind.moon => '🌕',
                                      };
                                      entries.add((r: r, label: lbl));
                                    }
                                    entries.sort((a, b) {
                                      final aSel = a.r.id == _selectedRegionId ? 1 : 0;
                                      final bSel = b.r.id == _selectedRegionId ? 1 : 0;
                                      return aSel.compareTo(bSel);
                                    });
                                    return [
                                      for (final e in entries)
                                        _buildInteractiveRegionBox(
                                          r: e.r,
                                          box: box,
                                          s: s,
                                          isSelected: e.r.id == _selectedRegionId,
                                          label: e.label,
                                        ),
                                    ];
                                  }(),

                                  // Live manual frame drawing preview
                                  if (_drawStartNorm != null &&
                                      _drawEndNorm != null)
                                    Positioned(
                                      left: math.min(_drawStartNorm!.dx,
                                              _drawEndNorm!.dx) *
                                          box.maxWidth,
                                      top: math.min(_drawStartNorm!.dy,
                                              _drawEndNorm!.dy) *
                                          box.maxHeight,
                                      width: (_drawEndNorm!.dx -
                                                  _drawStartNorm!.dx)
                                              .abs() *
                                          box.maxWidth,
                                      height: (_drawEndNorm!.dy -
                                                  _drawStartNorm!.dy)
                                              .abs() *
                                          box.maxHeight,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: AppColors.secondaryTeal
                                              .withValues(alpha: 0.28),
                                          border: Border.all(
                                            color: AppColors.secondaryTeal,
                                            width: 2.2,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // Analyzing spinner
                if (_analyzing)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 16),
                          decoration: BoxDecoration(
                            color: AppColors.cardSurface(isDark),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: 12),
                              Text(
                                s.isAr
                                    ? 'جاري تحليل أماكن الصور والنصوص بدقة...'
                                    : 'Analyzing frames & text layout...',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // Draw-frame hint pill
                if (_drawFrameMode && !_analyzing)
                  Positioned(
                    top: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.secondaryTeal,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          s.isAr
                              ? 'اسحب بإصبعك فوق الصورة لرسم إطار جديد'
                              : 'Drag on image to draw a new frame',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Selected region rich edit bar (Photo / Text / Decor / Duplicate / Straighten / Delete)
                if (selectedRegion != null && !_analyzing && !_drawFrameMode)
                  _buildSelectedRegionBar(selectedRegion, s),

                if (_error != null)
                  Positioned(
                    bottom: 16,
                    left: 16,
                    right: 16,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.danger.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // ---- BOTTOM CONTROLS PANEL ----
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              border: Border(
                top: BorderSide(color: AppColors.borderSubtle(isDark)),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _toggleChip(
                          Icons.add_box_outlined,
                          _drawFrameMode
                              ? (s.isAr ? 'إلغاء الرسم' : 'Cancel')
                              : (s.isAr ? '+ ارسم إطار' : '+ Draw'),
                          _drawFrameMode,
                          isDark,
                          () => setState(() {
                            _drawFrameMode = !_drawFrameMode;
                            _selectedRegionId = null;
                          }),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.add_rounded,
                          s.isAr ? '+ إطار سريع' : '+ Quick Box',
                          false,
                          isDark,
                          _addQuickFrame,
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.photo_outlined,
                          s.isAr ? 'الصور ($photoCount)' : 'Photos ($photoCount)',
                          _includePhotos,
                          isDark,
                          () => setState(() => _includePhotos = !_includePhotos),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.text_fields_rounded,
                          s.isAr ? 'النصوص ($textCount)' : 'Texts ($textCount)',
                          _includeTexts,
                          isDark,
                          () => setState(() => _includeTexts = !_includeTexts),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.favorite_outline_rounded,
                          s.isAr ? 'زينة ($decorCount)' : 'Decor ($decorCount)',
                          _includeDecor,
                          isDark,
                          () => setState(() => _includeDecor = !_includeDecor),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.border_outer_rounded,
                          s.isAr ? 'إطار أبيض' : 'White Border',
                          _forceWhiteBorders,
                          isDark,
                          () => setState(
                              () => _forceWhiteBorders = !_forceWhiteBorders),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.auto_awesome_rounded,
                          _bgTypeOverride == BackgroundType.starryNight
                              ? (s.isAr ? 'سماء النجوم ✓' : 'Starry ✓')
                              : (s.isAr ? 'خلفية النجوم' : 'Starry BG'),
                          _bgTypeOverride == BackgroundType.starryNight,
                          isDark,
                          () => setState(() {
                            _bgTypeOverride =
                                _bgTypeOverride == BackgroundType.starryNight
                                    ? BackgroundType.solid
                                    : BackgroundType.starryNight;
                          }),
                        ),
                        const SizedBox(width: 6),
                        _toggleChip(
                          Icons.delete_sweep_outlined,
                          s.isAr ? 'مسح الكل' : 'Clear All',
                          false,
                          isDark,
                          () => setState(() {
                            _regions = [];
                            _selectedRegionId = null;
                          }),
                        ),
                      ],
                    ),
                  ),

                  // Sensitivity slider + Re-analyze button
                  Row(
                    children: [
                      Text(
                        s.isAr
                            ? 'دقة الكشف (${(_sensitivity * 100).round()}%)'
                            : 'Sensitivity (${(_sensitivity * 100).round()}%)',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: _sensitivity,
                          min: 0.15,
                          max: 0.85,
                          onChanged: (v) => setState(() => _sensitivity = v),
                          onChangeEnd: (_) => _runAnalysis(),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: s.isAr ? 'إعادة التحليل' : 'Re-analyze',
                        onPressed: _analyzing ? null : _runAnalysis,
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),

                  // Template Name + Save to "قوالبي" toggle
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameCtrl,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textPrimary(isDark),
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: s.isAr
                                ? 'اسم القالب (مثلاً: تابلوه عيد ميلاد)...'
                                : 'Template name (optional)...',
                            hintStyle: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textMuted(isDark),
                            ),
                            filled: true,
                            fillColor: AppColors.chipFill(isDark),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _toggleChip(
                        Icons.bookmark_added_outlined,
                        s.isAr ? 'حفظ بقوالبي' : 'Save Template',
                        _saveToMyTemplates,
                        isDark,
                        () => setState(
                            () => _saveToMyTemplates = !_saveToMyTemplates),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedRegionBar(DetectedTableauRegion sel, AppStrings s) {
    return Positioned(
      bottom: 8,
      left: 8,
      right: 8,
      child: Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _miniPill(
                  s.isAr ? 'صورة' : 'Photo',
                  sel.kind == DetectedRegionKind.photo,
                  const Color(0xFF9333EA),
                  () => _updateRegionKind(sel.id, DetectedRegionKind.photo),
                ),
                const SizedBox(width: 5),
                _miniPill(
                  s.isAr ? 'نص' : 'Text',
                  sel.kind == DetectedRegionKind.text,
                  const Color(0xFF00D2B8),
                  () => _updateRegionKind(sel.id, DetectedRegionKind.text),
                ),
                const SizedBox(width: 5),
                _miniPill(
                  '❤️',
                  sel.kind == DetectedRegionKind.heart,
                  const Color(0xFFFF3B5C),
                  () => _updateRegionKind(sel.id, DetectedRegionKind.heart),
                ),
                const SizedBox(width: 6),
                _miniIconPill(
                  Icons.copy_rounded,
                  s.isAr ? 'تكرار' : 'Copy',
                  Colors.white,
                  () => _duplicateRegion(sel),
                ),
                if (sel.rotation.abs() > 0.015) ...[
                  const SizedBox(width: 5),
                  _miniIconPill(
                    Icons.straighten_rounded,
                    '0°',
                    Colors.amberAccent,
                    () => _replaceRegion(sel.copyWith(rotation: 0.0)),
                  ),
                ],
                const SizedBox(width: 5),
                _miniIconPill(
                  Icons.delete_outline_rounded,
                  s.isAr ? 'حذف' : 'Del',
                  Colors.redAccent,
                  () => _deleteRegion(sel.id),
                  bg: AppColors.danger.withValues(alpha: 0.25),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyBackdropPreview() {
    if (_bgTypeOverride == BackgroundType.starryNight) {
      return const CustomPaint(
        painter: StarryNightPainter(baseColor: Color(0xFF06060A)),
      );
    }
    final analysis = _analysis;
    if (_bgTypeOverride == BackgroundType.gradient &&
        analysis != null &&
        analysis.gradientColors.length >= 2) {
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: analysis.gradientColors.map(Color.new).toList(),
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
      );
    }
    return Container(
      color: Color(analysis?.backgroundColor ?? 0xFF141220),
    );
  }

  Widget _buildInteractiveRegionBox({
    required DetectedTableauRegion r,
    required BoxConstraints box,
    required AppStrings s,
    required bool isSelected,
    required String label,
  }) {
    final w = math.max(26.0, r.w * box.maxWidth);
    final h = math.max(24.0, r.h * box.maxHeight);
    final left = r.x * box.maxWidth - w / 2;
    final top = r.y * box.maxHeight - h / 2;

    Color accent;
    switch (r.kind) {
      case DetectedRegionKind.photo:
        accent = const Color(0xFF9333EA);
      case DetectedRegionKind.text:
        accent = const Color(0xFF00D2B8);
      case DetectedRegionKind.heart:
        accent = const Color(0xFFFF3B5C);
      case DetectedRegionKind.moon:
        accent = const Color(0xFFE2E8F0);
    }

    const double pad = 16.0; // Extra room around box for touchable handles

    Widget resizeHandle({
      required Alignment alignment,
      required int dxSign,
      required int dySign,
      bool isCorner = true,
    }) {
      return Align(
        alignment: alignment,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            _dragBase = r;
            _dragStartGlobal = d.globalPosition;
          },
          onPanUpdate: (d) => _applyResizeDrag(
            globalPos: d.globalPosition,
            dxSign: dxSign,
            dySign: dySign,
          ),
          onPanEnd: (_) => _dragBase = null,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Center(
              child: Container(
                width: isCorner ? 14 : (dxSign == 0 ? 18 : 7),
                height: isCorner ? 14 : (dySign == 0 ? 18 : 7),
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: isCorner ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: isCorner ? null : BorderRadius.circular(99),
                  border: Border.all(color: AppColors.primaryViolet, width: 2.2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: left - pad,
      top: top - pad - (isSelected ? 22 : 0),
      width: w + pad * 2,
      height: h + pad * 2 + (isSelected ? 22 : 0),
      child: Transform.rotate(
        angle: r.rotation,
        alignment: Alignment(
          0,
          isSelected ? (22 / math.max(1.0, h + pad * 2 + 22)) : 0,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Main draggable body
            Positioned(
              left: pad,
              top: pad + (isSelected ? 22 : 0),
              width: w,
              height: h,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _drawFrameMode
                    ? null
                    : () => setState(() => _selectedRegionId = r.id),
                onPanStart: _drawFrameMode
                    ? null
                    : (d) {
                        if (_selectedRegionId != r.id) {
                          setState(() => _selectedRegionId = r.id);
                        }
                        _dragBase = r;
                        _dragStartGlobal = d.globalPosition;
                      },
                onPanUpdate: _drawFrameMode
                    ? null
                    : (d) {
                        final base = _dragBase;
                        final st = _stageBox;
                        if (base == null || st == null) return;
                        final delta = d.globalPosition - _dragStartGlobal;
                        _replaceRegion(
                          base.copyWith(
                            x: (base.x + delta.dx / math.max(1.0, st.size.width))
                                .clamp(0.03, 0.97),
                            y: (base.y + delta.dy / math.max(1.0, st.size.height))
                                .clamp(0.03, 0.97),
                          ),
                        );
                      },
                onPanEnd: (_) => _dragBase = null,
                child: Container(
                  decoration: BoxDecoration(
                    color: _previewEmptyMode && r.kind == DetectedRegionKind.photo
                        ? const Color(0xFFE6E1F5)
                        : accent.withValues(alpha: isSelected ? 0.34 : 0.22),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: isSelected
                          ? Colors.yellowAccent
                          : (_previewEmptyMode &&
                                  r.kind == DetectedRegionKind.photo &&
                                  (_forceWhiteBorders || r.hasBorder)
                              ? Colors.white
                              : accent),
                      width: isSelected ? 2.5 : 2.0,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        r.rotation.abs() > 0.02 && isSelected
                            ? '$label • ${(r.rotation * 180 / math.pi).round()}°'
                            : label,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Selected box handles: 4 corners + 4 edges + top rotation knob!
            if (isSelected && !_drawFrameMode) ...[
              Positioned(
                left: pad - 15,
                top: pad + 22 - 15,
                width: w + 30,
                height: h + 30,
                child: Stack(
                  children: [
                    resizeHandle(alignment: Alignment.topLeft, dxSign: -1, dySign: -1),
                    resizeHandle(alignment: Alignment.topRight, dxSign: 1, dySign: -1),
                    resizeHandle(alignment: Alignment.bottomLeft, dxSign: -1, dySign: 1),
                    resizeHandle(alignment: Alignment.bottomRight, dxSign: 1, dySign: 1),
                    resizeHandle(alignment: Alignment.topCenter, dxSign: 0, dySign: -1, isCorner: false),
                    resizeHandle(alignment: Alignment.bottomCenter, dxSign: 0, dySign: 1, isCorner: false),
                    resizeHandle(alignment: Alignment.centerLeft, dxSign: -1, dySign: 0, isCorner: false),
                    resizeHandle(alignment: Alignment.centerRight, dxSign: 1, dySign: 0, isCorner: false),
                  ],
                ),
              ),
              // Rotation knob above top edge
              Positioned(
                top: 0,
                left: (w + pad * 2) / 2 - 15,
                width: 30,
                height: 30,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) {
                    final st = _stageBox;
                    if (st == null) return;
                    final centerGlobal = st.localToGlobal(
                      Offset(r.x * st.size.width, r.y * st.size.height),
                    );
                    _rotStartAngle = math.atan2(
                      d.globalPosition.dy - centerGlobal.dy,
                      d.globalPosition.dx - centerGlobal.dx,
                    );
                    _rotBaseAngle = r.rotation;
                    _dragBase = r;
                  },
                  onPanUpdate: (d) {
                    final base = _dragBase;
                    final st = _stageBox;
                    if (base == null || st == null) return;
                    final centerGlobal = st.localToGlobal(
                      Offset(base.x * st.size.width, base.y * st.size.height),
                    );
                    final curAngle = math.atan2(
                      d.globalPosition.dy - centerGlobal.dy,
                      d.globalPosition.dx - centerGlobal.dx,
                    );
                    double nextRot = _rotBaseAngle + (curAngle - _rotStartAngle);
                    // Snap cleanly to 0° when within ±3°
                    if (nextRot.abs() < 3.0 * math.pi / 180.0) {
                      nextRot = 0.0;
                    }
                    _replaceRegion(base.copyWith(rotation: nextRot));
                  },
                  onPanEnd: (_) => _dragBase = null,
                  child: Center(
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: AppColors.primaryViolet,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 5,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.rotate_right_rounded,
                        size: 13,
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

  Widget _miniPill(
    String label,
    bool active,
    Color color,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? color : Colors.white12,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }

  Widget _miniIconPill(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap, {
    Color? bg,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: bg ?? Colors.white12,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: color),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggleChip(
    IconData icon,
    String label,
    bool active,
    bool isDark,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.primaryViolet : AppColors.chipFill(isDark),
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
              size: 14,
              color: active ? Colors.white : AppColors.textPrimary(isDark),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
