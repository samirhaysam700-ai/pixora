import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/crop_state.dart';
import '../../providers/editor_provider.dart';

class CropPanel extends ConsumerWidget {
  const CropPanel({super.key});

  static const _ratios = ['free', '1:1', '4:5', '9:16', '16:9', '3:4'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final crop = ref.watch(editorProvider.select((e) => e.crop));
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Aspect ratios
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _ratios.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final r = _ratios[idx];
              final active = crop.ratioId == r;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.setCrop(crop.copyWith(ratioId: r));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    gradient: active ? AppColors.primaryGradient : null,
                    color: active ? null : AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    r.toUpperCase(),
                    style: TextStyle(
                      color: active ? Colors.white : AppColors.textPrimary(isDark),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),

        // Quick rotate / flip / reset actions
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _actionBtn(Icons.rotate_right_rounded, '90°', isDark, () {
              notifier.setCrop(crop.copyWith(quarterTurns: (crop.quarterTurns + 1) % 4));
            }),
            _actionBtn(Icons.flip_rounded, 'Flip H', isDark, () {
              notifier.setCrop(crop.copyWith(flipHorizontal: !crop.flipHorizontal));
            }, active: crop.flipHorizontal),
            _actionBtn(Icons.swap_vert_rounded, 'Flip V', isDark, () {
              notifier.setCrop(crop.copyWith(flipVertical: !crop.flipVertical));
            }, active: crop.flipVertical),
            _actionBtn(Icons.refresh_rounded, s.reset, isDark, () {
              notifier.setCrop(const CropState());
            }),
          ],
        ),
        const SizedBox(height: 6),

        // Straighten dial slider
        Row(
          children: [
            Icon(Icons.straighten_rounded,
                size: 16, color: AppColors.textMuted(isDark)),
            const SizedBox(width: 6),
            Text(
              '${crop.straightenDegrees.toStringAsFixed(1)}°',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryViolet,
              ),
            ),
            Expanded(
              child: Slider(
                value: crop.straightenDegrees,
                min: -45,
                max: 45,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) =>
                    notifier.setCrop(crop.copyWith(straightenDegrees: v), commit: false),
                onChangeEnd: (_) => notifier.commitTransientEdit('Straighten'),
              ),
            ),
          ],
        ),

        // Perspective X / Y correction
        Row(
          children: [
            Text('3D X', style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark))),
            Expanded(
              child: Slider(
                value: crop.perspectiveX,
                min: -0.35,
                max: 0.35,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) =>
                    notifier.setCrop(crop.copyWith(perspectiveX: v), commit: false),
                onChangeEnd: (_) => notifier.commitTransientEdit('Perspective X'),
              ),
            ),
            Text('3D Y', style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark))),
            Expanded(
              child: Slider(
                value: crop.perspectiveY,
                min: -0.35,
                max: 0.35,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) =>
                    notifier.setCrop(crop.copyWith(perspectiveY: v), commit: false),
                onChangeEnd: (_) => notifier.commitTransientEdit('Perspective Y'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _actionBtn(IconData icon, String label, bool isDark, VoidCallback onTap,
      {bool active = false}) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.35 : 0.14)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? AppColors.primaryViolet : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? AppColors.primaryViolet : AppColors.textPrimary(isDark),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: active ? AppColors.primaryViolet : AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
