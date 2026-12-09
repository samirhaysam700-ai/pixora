import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/adjustment_state.dart';
import '../../providers/editor_provider.dart';

class _AdjItem {
  final String keyName;
  final String label;
  final IconData icon;
  final double min;
  final double max;
  final double Function(AdjustmentState) getVal;
  final AdjustmentState Function(AdjustmentState, double) setVal;

  const _AdjItem({
    required this.keyName,
    required this.label,
    required this.icon,
    required this.min,
    required this.max,
    required this.getVal,
    required this.setVal,
  });
}

class AdjustPanel extends ConsumerStatefulWidget {
  const AdjustPanel({super.key});

  @override
  ConsumerState<AdjustPanel> createState() => _AdjustPanelState();
}

class _AdjustPanelState extends ConsumerState<AdjustPanel> {
  int _selectedIdx = 0;

  List<_AdjItem> _items(AppStrings s) => [
        _AdjItem(
          keyName: 'brightness',
          label: s.brightness,
          icon: Icons.wb_sunny_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.brightness,
          setVal: (a, v) => a.copyWith(brightness: v),
        ),
        _AdjItem(
          keyName: 'contrast',
          label: s.contrast,
          icon: Icons.contrast_rounded,
          min: -1,
          max: 1,
          getVal: (a) => a.contrast,
          setVal: (a, v) => a.copyWith(contrast: v),
        ),
        _AdjItem(
          keyName: 'saturation',
          label: s.saturation,
          icon: Icons.palette_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.saturation,
          setVal: (a, v) => a.copyWith(saturation: v),
        ),
        _AdjItem(
          keyName: 'vibrance',
          label: s.vibrance,
          icon: Icons.auto_awesome_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.vibrance,
          setVal: (a, v) => a.copyWith(vibrance: v),
        ),
        _AdjItem(
          keyName: 'exposure',
          label: s.exposure,
          icon: Icons.exposure_rounded,
          min: -1,
          max: 1,
          getVal: (a) => a.exposure,
          setVal: (a, v) => a.copyWith(exposure: v),
        ),
        _AdjItem(
          keyName: 'highlights',
          label: s.highlights,
          icon: Icons.light_mode_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.highlights,
          setVal: (a, v) => a.copyWith(highlights: v),
        ),
        _AdjItem(
          keyName: 'shadows',
          label: s.shadows,
          icon: Icons.dark_mode_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.shadows,
          setVal: (a, v) => a.copyWith(shadows: v),
        ),
        _AdjItem(
          keyName: 'warmth',
          label: s.warmth,
          icon: Icons.thermostat_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.warmth,
          setVal: (a, v) => a.copyWith(warmth: v),
        ),
        _AdjItem(
          keyName: 'tint',
          label: s.tint,
          icon: Icons.color_lens_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.tint,
          setVal: (a, v) => a.copyWith(tint: v),
        ),
        _AdjItem(
          keyName: 'sharpness',
          label: s.sharpness,
          icon: Icons.details_rounded,
          min: 0,
          max: 1,
          getVal: (a) => a.sharpness,
          setVal: (a, v) => a.copyWith(sharpness: v),
        ),
        _AdjItem(
          keyName: 'clarity',
          label: s.clarity,
          icon: Icons.hd_outlined,
          min: -1,
          max: 1,
          getVal: (a) => a.clarity,
          setVal: (a, v) => a.copyWith(clarity: v),
        ),
        _AdjItem(
          keyName: 'vignette',
          label: s.vignette,
          icon: Icons.vignette_rounded,
          min: 0,
          max: 1,
          getVal: (a) => a.vignette,
          setVal: (a, v) => a.copyWith(vignette: v),
        ),
        _AdjItem(
          keyName: 'grain',
          label: s.grain,
          icon: Icons.grain_rounded,
          min: 0,
          max: 1,
          getVal: (a) => a.grain,
          setVal: (a, v) => a.copyWith(grain: v),
        ),
        _AdjItem(
          keyName: 'fade',
          label: s.fade,
          icon: Icons.gradient_rounded,
          min: 0,
          max: 1,
          getVal: (a) => a.fade,
          setVal: (a, v) => a.copyWith(fade: v),
        ),
        _AdjItem(
          keyName: 'blur',
          label: s.blur,
          icon: Icons.blur_on_rounded,
          min: 0,
          max: 1,
          getVal: (a) => a.blur,
          setVal: (a, v) => a.copyWith(blur: v),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final items = _items(s);
    final active = items[_selectedIdx];
    final currentVal = active.getVal(state.adjustments);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top header row: active value + Compare (hold) + Reset
        Row(
          children: [
            Text(
              active.label,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primaryViolet.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '${(currentVal * 100).round()}',
                style: const TextStyle(
                  color: AppColors.secondaryTeal,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
            const Spacer(),
            // Press-and-hold Compare button
            GestureDetector(
              onTapDown: (_) {
                HapticFeedback.selectionClick();
                notifier.setComparing(true);
              },
              onTapUp: (_) => notifier.setComparing(false),
              onTapCancel: () => notifier.setComparing(false),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: state.comparingOriginal
                      ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.28 : 0.14)
                      : AppColors.chipFill(isDark),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: state.comparingOriginal
                        ? AppColors.primaryViolet
                        : AppColors.borderSubtle(isDark),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.compare_rounded, size: 15),
                    const SizedBox(width: 4),
                    Text(s.compare, style: const TextStyle(fontSize: 11.5)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: state.adjustments.isDefault
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      notifier.resetAdjustments();
                    },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(s.reset, style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
        Slider(
          value: currentVal.clamp(active.min, active.max),
          min: active.min,
          max: active.max,
          onChangeStart: (_) => notifier.beginTransientEdit(),
          onChanged: (v) => notifier.setAdjustments(active.setVal(state.adjustments, v)),
          onChangeEnd: (_) => notifier.commitTransientEdit('Adjust ${active.label}'),
        ),
        SizedBox(
          height: 68,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final item = items[idx];
              final val = item.getVal(state.adjustments);
              final selected = idx == _selectedIdx;
              final modified = val.abs() > 0.005;

              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _selectedIdx = idx);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 68,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: selected ? AppColors.primaryGradient : null,
                    color: selected ? null : AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: modified && !selected
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        item.icon,
                        size: 19,
                        color: selected
                            ? Colors.white
                            : AppColors.textPrimary(isDark),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? Colors.white
                              : AppColors.textPrimary(isDark),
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
}
