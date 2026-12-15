import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/canvas_size_preview_box.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/collage_layout.dart';

/// Clean Canva-style modal sheet for picking exact px / cm (300 DPI) dimensions
/// and (when [collageMode] is true) a collage layout before opening the Editor.
class SizeAndCollageSheet extends ConsumerStatefulWidget {
  final bool collageMode;
  const SizeAndCollageSheet({super.key, required this.collageMode});

  @override
  ConsumerState<SizeAndCollageSheet> createState() => _SizeAndCollageSheetState();
}

class _SizeAndCollageSheetState extends ConsumerState<SizeAndCollageSheet> {
  static const double _pxPerCm = CanvasPresets.pxPerCm300Dpi;
  bool _useCm = true; // Centimeters (cm / سم) is the default unit!
  int _widthPx = 2480; // Default A4 (21.0 × 29.7 cm at 300 DPI)
  int _heightPx = 3508;
  CollageLayout _layout = CollageLayouts.all[11];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _wCtrl;
  late final TextEditingController _hCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _wCtrl = TextEditingController(text: (_widthPx / _pxPerCm).toStringAsFixed(1));
    _hCtrl = TextEditingController(text: (_heightPx / _pxPerCm).toStringAsFixed(1));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _wCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  void _syncFields() {
    if (_useCm) {
      _wCtrl.text = (_widthPx / _pxPerCm).toStringAsFixed(1);
      _hCtrl.text = (_heightPx / _pxPerCm).toStringAsFixed(1);
    } else {
      _wCtrl.text = '$_widthPx';
      _hCtrl.text = '$_heightPx';
    }
  }

  void _readFields() {
    final w = double.tryParse(_wCtrl.text.trim());
    final h = double.tryParse(_hCtrl.text.trim());
    if (w != null && w > 0) {
      _widthPx = (_useCm ? (w * _pxPerCm).round() : w.round()).clamp(200, 6000);
    }
    if (h != null && h > 0) {
      _heightPx = (_useCm ? (h * _pxPerCm).round() : h.round()).clamp(200, 6000);
    }
  }

  void _launchEditor() {
    _readFields();
    final s = AppStrings.of(context);
    final cmBadge = CanvasPresets.formatCm(_widthPx, _heightPx, s.isAr);
    final customName = _nameCtrl.text.trim();
    final notifier = ref.read(editorProvider.notifier);
    if (widget.collageMode) {
      notifier.startCollageProject(
        width: _widthPx,
        height: _heightPx,
        layout: _layout,
        name: customName.isNotEmpty
            ? customName
            : (s.isAr ? 'كولاج $cmBadge' : 'Collage $cmBadge'),
      );
    } else {
      notifier.startBlank(
        width: _widthPx,
        height: _heightPx,
        name: customName.isNotEmpty
            ? customName
            : (s.isAr ? 'تصميم $cmBadge' : 'Design $cmBadge'),
      );
    }
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final presets = [
      ('A4 • 21×29.7 cm', 2480, 3508),
      ('A5 • 14.8×21 cm', 1748, 2480),
      ('A3 • 29.7×42 cm', 3508, 4961),
      ('1:1 IG', 1080, 1080),
      ('4:5 IG', 1080, 1350),
      ('9:16 Story', 1080, 1920),
      ('10×15 cm', 1181, 1772),
      ('13×18 cm', 1535, 2126),
      ('5×5 cm', 591, 591),
      ('9×5 Card', 1063, 591),
      ('16:9 HD', 1920, 1080),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
                  Expanded(
                    child: Text(
                      widget.collageMode ? s.chooseSizeAndGrid : s.canvasSizeTitle,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  _unitToggle(s.isAr ? 'سم' : 'cm', _useCm, isDark, () {
                    _readFields();
                    setState(() => _useCm = true);
                    _syncFields();
                  }),
                  const SizedBox(width: 6),
                  _unitToggle('px', !_useCm, isDark, () {
                    _readFields();
                    setState(() => _useCm = false);
                    _syncFields();
                  }),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: s.isAr ? 'اسم المشروع (اختياري)' : 'Project Name (optional)',
                  prefixIcon: const Icon(Icons.edit_outlined, size: 19),
                  filled: true,
                  fillColor: AppColors.chipFill(isDark),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Live proportional artboard preview (morphs smoothly as you pick presets or type!)
              CanvasSizeLivePreviewCard(
                widthPx: _widthPx,
                heightPx: _heightPx,
                isAr: s.isAr,
                isDark: isDark,
                useCm: _useCm,
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _wCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(_readFields),
                      decoration: InputDecoration(
                        labelText: '${s.width} (${_useCm ? (s.isAr ? 'سم' : 'cm') : 'px'})',
                        filled: true,
                        fillColor: AppColors.chipFill(isDark),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.swap_horiz_rounded),
                    onPressed: () {
                      _readFields();
                      setState(() {
                        final tmp = _widthPx;
                        _widthPx = _heightPx;
                        _heightPx = tmp;
                      });
                      _syncFields();
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: _hCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(_readFields),
                      decoration: InputDecoration(
                        labelText: '${s.height} (${_useCm ? (s.isAr ? 'سم' : 'cm') : 'px'})',
                        filled: true,
                        fillColor: AppColors.chipFill(isDark),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: presets.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final p = presets[idx];
                    final active = _widthPx == p.$2 && _heightPx == p.$3;
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          _widthPx = p.$2;
                          _heightPx = p.$3;
                        });
                        _syncFields();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: active ? AppColors.primaryGradient : null,
                          color: active ? null : AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: active
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(isDark),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CanvasSizeMiniPreview(
                              widthPx: p.$2,
                              heightPx: p.$3,
                              boxSize: 28,
                              active: active,
                              isDark: isDark,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              p.$1,
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontSize: 10.8,
                                fontWeight: FontWeight.w800,
                                color: active ? Colors.white : AppColors.textPrimary(isDark),
                              ),
                            ),
                            Text(
                              _useCm
                                  ? CanvasPresets.formatCm(p.$2, p.$3, s.isAr)
                                  : '${p.$2}×${p.$3} px',
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontSize: 9,
                                color: active ? Colors.white70 : AppColors.textMuted(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              if (widget.collageMode) ...[
                const SizedBox(height: 16),
                Text(
                  s.collageTitle,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 62,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: CollageLayouts.all.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final lay = CollageLayouts.all[idx];
                      final active = lay.id == _layout.id;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _layout = lay);
                        },
                        child: Container(
                          width: 56,
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            gradient: active ? AppColors.primaryGradient : null,
                            color: active ? null : AppColors.chipFill(isDark),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: active
                                  ? AppColors.primaryViolet
                                  : AppColors.borderSubtle(isDark),
                            ),
                          ),
                          child: CustomPaint(
                            painter: _SheetGridPainter(
                              lay.cells,
                              color: active
                                  ? Colors.white
                                  : AppColors.textMuted(isDark).withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 20),

              GradientButton(
                label: s.openStudio,
                icon: Icons.brush_rounded,
                fullWidth: true,
                onTap: _launchEditor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unitToggle(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }
}

class _SheetGridPainter extends CustomPainter {
  final List<Rect> cells;
  final Color color;
  const _SheetGridPainter(this.cells, {required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (final c in cells) {
      final rect = Rect.fromLTWH(
        c.left * size.width + 1.5,
        c.top * size.height + 1.5,
        c.width * size.width - 3,
        c.height * size.height - 3,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SheetGridPainter oldDelegate) =>
      oldDelegate.cells != cells || oldDelegate.color != color;
}
