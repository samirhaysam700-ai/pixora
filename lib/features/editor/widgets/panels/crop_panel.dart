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
                    color: active ? null : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    r.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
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
            _actionBtn(Icons.rotate_right_rounded, '90°', () {
              notifier.setCrop(crop.copyWith(quarterTurns: (crop.quarterTurns + 1) % 4));
            }),
            _actionBtn(Icons.flip_rounded, 'Flip H', () {
              notifier.setCrop(crop.copyWith(flipHorizontal: !crop.flipHorizontal));
            }, active: crop.flipHorizontal),
            _actionBtn(Icons.swap_vert_rounded, 'Flip V', () {
              notifier.setCrop(crop.copyWith(flipVertical: !crop.flipVertical));
            }, active: crop.flipVertical),
            _actionBtn(Icons.refresh_rounded, s.reset, () {
              notifier.setCrop(const CropState());
            }),
          ],
        ),
        const SizedBox(height: 6),

        // Straighten dial slider
        Row(
          children: [
            const Icon(Icons.straighten_rounded, size: 16, color: Colors.white70),
            const SizedBox(width: 6),
            Text(
              '${crop.straightenDegrees.toStringAsFixed(1)}°',
              style: const TextStyle(fontSize: 11.5, color: AppColors.secondaryTeal),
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
            const Text('3D X', style: TextStyle(fontSize: 11, color: Colors.white70)),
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
            const Text('3D Y', style: TextStyle(fontSize: 11, color: Colors.white70)),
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

  Widget _actionBtn(IconData icon, String label, VoidCallback onTap,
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
              ? AppColors.primaryViolet.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? AppColors.secondaryTeal : Colors.white12,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.white),
            const SizedBox(width: 5),
            Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.white)),
          ],
        ),
      ),
    );
  }
}
