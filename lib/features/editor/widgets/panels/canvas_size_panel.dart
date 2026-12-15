import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/canvas_presets.dart';
import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/canvas_size_preview_box.dart';
import '../../providers/editor_provider.dart';

class CanvasSizePanel extends ConsumerStatefulWidget {
  const CanvasSizePanel({super.key});

  @override
  ConsumerState<CanvasSizePanel> createState() => _CanvasSizePanelState();
}

class _CanvasSizePanelState extends ConsumerState<CanvasSizePanel> {
  bool _useCm = true; // Centimeters (cm / سم) is the default unit (300 DPI)
  static const double _pxPerCm = CanvasPresets.pxPerCm300Dpi;

  late final TextEditingController _wCtrl;
  late final TextEditingController _hCtrl;

  @override
  void initState() {
    super.initState();
    final st = ref.read(editorProvider);
    _wCtrl = TextEditingController(text: (st.canvasWidth / _pxPerCm).toStringAsFixed(1));
    _hCtrl = TextEditingController(text: (st.canvasHeight / _pxPerCm).toStringAsFixed(1));
  }

  @override
  void dispose() {
    _wCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  void _syncControllers(int wPx, int hPx) {
    if (_useCm) {
      _wCtrl.text = (wPx / _pxPerCm).toStringAsFixed(1);
      _hCtrl.text = (hPx / _pxPerCm).toStringAsFixed(1);
    } else {
      _wCtrl.text = '$wPx';
      _hCtrl.text = '$hPx';
    }
  }

  void _applyTypedSize() {
    final rawW = double.tryParse(_wCtrl.text.trim());
    final rawH = double.tryParse(_hCtrl.text.trim());
    if (rawW == null || rawH == null || rawW <= 0 || rawH <= 0) return;

    final wPx = _useCm ? (rawW * _pxPerCm).round() : rawW.round();
    final hPx = _useCm ? (rawH * _pxPerCm).round() : rawH.round();
    ref.read(editorProvider.notifier).resizeCanvas(wPx, hPx);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    // Exact 300 DPI ISO-216 & social dimensions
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
      ('FB Cover', 1640, 624),
    ];

    final fieldFill = AppColors.chipFill(isDark);
    final textColor = AppColors.textPrimary(isDark);
    final mutedColor = AppColors.textMuted(isDark);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _unitBtn(s.isAr ? 'سم' : 'cm', _useCm, isDark, () {
              setState(() => _useCm = true);
              _syncControllers(state.canvasWidth, state.canvasHeight);
            }),
            const SizedBox(width: 4),
            _unitBtn('px', !_useCm, isDark, () {
              setState(() => _useCm = false);
              _syncControllers(state.canvasWidth, state.canvasHeight);
            }),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 38,
                child: TextField(
                  controller: _wCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                  decoration: InputDecoration(
                    labelText: s.width,
                    labelStyle: TextStyle(fontSize: 10.5, color: mutedColor),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    filled: true,
                    fillColor: fieldFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onSubmitted: (_) => _applyTypedSize(),
                ),
              ),
            ),
            IconButton(
              tooltip: s.swapDimensions,
              icon: Icon(Icons.swap_horiz_rounded, size: 19, color: textColor),
              onPressed: () {
                notifier.resizeCanvas(state.canvasHeight, state.canvasWidth);
                _syncControllers(state.canvasHeight, state.canvasWidth);
              },
            ),
            Expanded(
              child: SizedBox(
                height: 38,
                child: TextField(
                  controller: _hCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                  decoration: InputDecoration(
                    labelText: s.height,
                    labelStyle: TextStyle(fontSize: 10.5, color: mutedColor),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    filled: true,
                    fillColor: fieldFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onSubmitted: (_) => _applyTypedSize(),
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _applyTypedSize,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  s.apply,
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
        const SizedBox(height: 10),

        SizedBox(
          height: 68,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: presets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final p = presets[idx];
              final active = state.canvasWidth == p.$2 && state.canvasHeight == p.$3;
              return GestureDetector(
                onTap: () {
                  notifier.resizeCanvas(p.$2, p.$3);
                  _syncControllers(p.$2, p.$3);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    gradient: active ? AppColors.primaryGradient : null,
                    color: active ? null : fieldFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CanvasSizeMiniPreview(
                        widthPx: p.$2,
                        heightPx: p.$3,
                        boxSize: 34,
                        active: active,
                        isDark: isDark,
                      ),
                      const SizedBox(width: 7),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.$1,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              color: active ? Colors.white : textColor,
                              fontWeight: FontWeight.w800,
                              fontSize: 11.2,
                            ),
                          ),
                          Text(
                            _useCm
                                ? CanvasPresets.formatCm(p.$2, p.$3, s.isAr)
                                : '${p.$2}×${p.$3} px',
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              color: active ? Colors.white70 : mutedColor,
                              fontSize: 9.3,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _unitBtn(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: 0.14)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active ? AppColors.primaryViolet : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: active ? AppColors.primaryViolet : AppColors.textMuted(isDark),
          ),
        ),
      ),
    );
  }
}
