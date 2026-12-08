import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../providers/editor_provider.dart';

class CanvasSizePanel extends ConsumerStatefulWidget {
  const CanvasSizePanel({super.key});

  @override
  ConsumerState<CanvasSizePanel> createState() => _CanvasSizePanelState();
}

class _CanvasSizePanelState extends ConsumerState<CanvasSizePanel> {
  bool _useCm = false; // false = px, true = cm (at 118.11 px/cm = 300 DPI)
  static const double _pxPerCm = 118.11;

  late final TextEditingController _wCtrl;
  late final TextEditingController _hCtrl;

  @override
  void initState() {
    super.initState();
    final st = ref.read(editorProvider);
    _wCtrl = TextEditingController(text: '${st.canvasWidth}');
    _hCtrl = TextEditingController(text: '${st.canvasHeight}');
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
    HapticFeedback.lightImpact();
    ref.read(editorProvider.notifier).resizeCanvas(wPx, hPx);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    final presets = [
      ('1:1', 1080, 1080),
      ('5×5 cm', 591, 591),
      ('10×15 cm', 1181, 1772),
      ('4:5 IG', 1080, 1350),
      ('9:16 Story', 1080, 1920),
      ('16:9 YT', 1280, 720),
      ('3:4 Poster', 1200, 1600),
      ('A4', 1240, 1754),
      ('9×5 Card', 1063, 591),
      ('FB Cover', 1640, 624),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Unit toggle + W x H inputs + Swap + Apply
        Row(
          children: [
            _unitBtn('px', !_useCm, () {
              setState(() => _useCm = false);
              _syncControllers(state.canvasWidth, state.canvasHeight);
            }),
            const SizedBox(width: 4),
            _unitBtn('cm', _useCm, () {
              setState(() => _useCm = true);
              _syncControllers(state.canvasWidth, state.canvasHeight);
            }),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _wCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  decoration: InputDecoration(
                    labelText: s.width,
                    labelStyle: const TextStyle(fontSize: 10.5),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.08),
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
              icon: const Icon(Icons.swap_horiz_rounded, size: 19),
              onPressed: () {
                HapticFeedback.selectionClick();
                notifier.resizeCanvas(state.canvasHeight, state.canvasWidth);
                _syncControllers(state.canvasHeight, state.canvasWidth);
              },
            ),
            Expanded(
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _hCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  decoration: InputDecoration(
                    labelText: s.height,
                    labelStyle: const TextStyle(fontSize: 10.5),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.08),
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
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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

        // Preset dimension chips
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: presets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final p = presets[idx];
              final active = state.canvasWidth == p.$2 && state.canvasHeight == p.$3;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.resizeCanvas(p.$2, p.$3);
                  _syncControllers(p.$2, p.$3);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: active ? AppColors.primaryGradient : null,
                    color: active ? null : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active ? AppColors.secondaryTeal : Colors.white12,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        p.$1,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      ),
                      Text(
                        '${p.$2}×${p.$3}',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 9.5,
                        ),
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

  Widget _unitBtn(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? AppColors.secondaryTeal.withValues(alpha: 0.25)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active ? AppColors.secondaryTeal : Colors.white12,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: active ? AppColors.secondaryTeal : Colors.white70,
          ),
        ),
      ),
    );
  }
}
