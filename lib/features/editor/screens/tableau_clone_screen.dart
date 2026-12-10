import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../templates/models/template_model.dart';
import '../models/background_state.dart';
import '../providers/custom_assets_provider.dart';
import '../services/tableau_clone_service.dart';

/// Full-Screen Interactive Reference Tableau Analyzer & Empty Photo-Frame Generator:
/// Lets the user inspect every detected photo frame, text zone & decoration overlaid on
/// their reference image, tweak sensitivity, tap to toggle/remove boxes, draw any extra
/// frame manually, save to «قوالبي ★», and convert into an editable empty photo-frame template!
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
  BackgroundType _bgTypeOverride = BackgroundType.solid;

  String? _selectedRegionId;
  bool _drawFrameMode = false;
  Offset? _drawStartNorm;
  Offset? _drawEndNorm;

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

  Offset? _toNorm(Offset globalPos) {
    final box = _imgBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final local = box.globalToLocal(globalPos);
    return Offset(
      (local.dx / math.max(1.0, box.size.width)).clamp(0.0, 1.0),
      (local.dy / math.max(1.0, box.size.height)).clamp(0.0, 1.0),
    );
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
    if (w < 0.05 || h < 0.05) return;

    HapticFeedback.lightImpact();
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

  void _updateRegionKind(String id, DetectedRegionKind nextKind) {
    HapticFeedback.selectionClick();
    setState(() {
      _regions = _regions
          .map((r) => r.id == id ? r.copyWith(kind: nextKind) : r)
          .toList();
    });
  }

  void _deleteRegion(String id) {
    HapticFeedback.mediumImpact();
    setState(() {
      _regions = _regions.where((r) => r.id != id).toList();
      if (_selectedRegionId == id) _selectedRegionId = null;
    });
  }

  Future<void> _convertAndReturn() async {
    final analysis = _analysis;
    if (analysis == null) return;
    HapticFeedback.mediumImpact();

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
                                  ? 'تم رصد $photoCount إطارات صور • $textCount نصوص • $decorCount زينة'
                                  : '$photoCount frames • $textCount texts • $decorCount decor',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: (_analyzing || _analysis == null)
                          ? null
                          : _convertAndReturn,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.auto_awesome_rounded,
                              size: 16,
                              color: AppColors.primaryViolet,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              s.isAr ? 'تحويل لقالب' : 'Create',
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

          // ---- INTERACTIVE REFERENCE IMAGE PREVIEW WITH DETECTED BOXES ----
          Expanded(
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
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
                          clipBehavior: Clip.antiAlias,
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
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(widget.imagePath),
                                    fit: BoxFit.fill,
                                  ),
                                  // Subtle dark scrim so detected boxes pop clearly
                                  Container(
                                    color: Colors.black.withValues(alpha: 0.22),
                                  ),
                                  // Detected overlay boxes
                                  ..._regions.where((r) {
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
                                  }).map((r) {
                                    final isSelected = r.id == _selectedRegionId;
                                    final left = (r.x - r.w / 2) * box.maxWidth;
                                    final top = (r.y - r.h / 2) * box.maxHeight;
                                    final w = r.w * box.maxWidth;
                                    final h = r.h * box.maxHeight;

                                    Color accent;
                                    String tag;
                                    switch (r.kind) {
                                      case DetectedRegionKind.photo:
                                        pIdx++;
                                        accent = const Color(0xFF9333EA);
                                        tag = s.isAr ? 'صورة $pIdx' : 'Pic $pIdx';
                                      case DetectedRegionKind.text:
                                        tIdx++;
                                        accent = const Color(0xFF00D2B8);
                                        tag = s.isAr ? 'نص $tIdx' : 'Text $tIdx';
                                      case DetectedRegionKind.heart:
                                        accent = const Color(0xFFFF3B5C);
                                        tag = '❤️';
                                      case DetectedRegionKind.moon:
                                        accent = const Color(0xFFE2E8F0);
                                        tag = '🌕';
                                    }

                                    return Positioned(
                                      left: left,
                                      top: top,
                                      width: math.max(22, w),
                                      height: math.max(20, h),
                                      child: Transform.rotate(
                                        angle: r.rotation,
                                        child: GestureDetector(
                                          onTap: _drawFrameMode
                                              ? null
                                              : () {
                                                  HapticFeedback.selectionClick();
                                                  setState(() => _selectedRegionId =
                                                      isSelected ? null : r.id);
                                                },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: accent.withValues(
                                                alpha: isSelected ? 0.36 : 0.22,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                              border: Border.all(
                                                color: isSelected
                                                    ? Colors.yellowAccent
                                                    : accent,
                                                width: isSelected ? 2.6 : 1.8,
                                              ),
                                            ),
                                            child: Center(
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.72),
                                                  borderRadius:
                                                      BorderRadius.circular(99),
                                                ),
                                                child: Text(
                                                  tag,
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
                                    );
                                  }),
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
                                    ? 'جاري تحليل أماكن الصور والنصوص...'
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
                              ? 'اسحب بإصبعك فوق الصورة لرسم إطار صورة جديد'
                              : 'Drag on the image to draw a new photo frame',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Selected region quick edit bar (Switch Photo / Text / Delete)
                if (selectedRegion != null && !_analyzing && !_drawFrameMode)
                  Positioned(
                    bottom: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _miniPill(
                              s.isAr ? 'إطار صورة' : 'Photo',
                              selectedRegion.kind == DetectedRegionKind.photo,
                              const Color(0xFF9333EA),
                              () => _updateRegionKind(
                                selectedRegion!.id,
                                DetectedRegionKind.photo,
                              ),
                            ),
                            const SizedBox(width: 6),
                            _miniPill(
                              s.isAr ? 'مكان نص' : 'Text',
                              selectedRegion.kind == DetectedRegionKind.text,
                              const Color(0xFF00D2B8),
                              () => _updateRegionKind(
                                selectedRegion!.id,
                                DetectedRegionKind.text,
                              ),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () => _deleteRegion(selectedRegion!.id),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 5),
                                decoration: BoxDecoration(
                                  color: AppColors.danger.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 14,
                                      color: Colors.redAccent,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      s.isAr ? 'حذف' : 'Delete',
                                      style: const TextStyle(
                                        color: Colors.redAccent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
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
                  // Action toggles row
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _toggleChip(
                          Icons.add_box_outlined,
                          _drawFrameMode
                              ? (s.isAr ? 'إلغاء الرسم' : 'Cancel Draw')
                              : (s.isAr ? '+ ارسم إطار' : '+ Draw Frame'),
                          _drawFrameMode,
                          isDark,
                          () => setState(() {
                            _drawFrameMode = !_drawFrameMode;
                            _selectedRegionId = null;
                          }),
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
                      ],
                    ),
                  ),

                  // Detection Sensitivity slider
                  Row(
                    children: [
                      Text(
                        s.isAr
                            ? 'حساسية الكشف (${(_sensitivity * 100).round()}%)'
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

  Widget _toggleChip(
    IconData icon,
    String label,
    bool active,
    bool isDark,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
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
