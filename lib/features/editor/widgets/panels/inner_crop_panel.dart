import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/editor_layer.dart';
import '../../providers/editor_provider.dart';

/// Canva-style Inner Photo Framing panel:
/// - Pan & zoom the photo INSIDE its fixed frame (e.g., 5x5 square, 4:5, circle, arch)
/// - Quick frame aspect presets, mask shapes, corner radius, inner flip H/V, reset, done.
class InnerCropPanel extends ConsumerWidget {
  const InnerCropPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    final target = state.innerCropLayer ??
        (state.selectedLayer?.type == LayerType.image ? state.selectedLayer : null);

    if (target == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text(
          s.doubleTapHint,
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted(isDark), fontSize: 12.5),
        ),
      );
    }

    final isInnerActive = state.innerCropLayerId == target.id;
    final frameRatios = [
      ('1:1', 1.0),
      ('4:5', 4 / 5),
      ('3:4', 3 / 4),
      ('16:9', 16 / 9),
      ('9:16', 9 / 16),
    ];

    final masks = [
      (ImageMaskShape.rect, Icons.crop_square_rounded),
      (ImageMaskShape.circle, Icons.circle_outlined),
      (ImageMaskShape.arch, Icons.architecture_rounded),
      (ImageMaskShape.star, Icons.star_outline_rounded),
      (ImageMaskShape.hexagon, Icons.hexagon_outlined),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Zoom inside frame slider + Toggle/Done button
        Row(
          children: [
            Text(
              '${s.innerZoom} ${(target.imageScale * 100).round()}%',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.secondaryTeal,
              ),
            ),
            Expanded(
              child: Slider(
                value: target.imageScale.clamp(1.0, 5.0),
                min: 1.0,
                max: 5.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  target.id,
                  (l) => l.copyWith(imageScale: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Inner Zoom'),
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                if (isInnerActive) {
                  notifier.exitInnerCrop();
                } else {
                  notifier.enterInnerCrop(target.id);
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: isInnerActive
                      ? AppColors.secondaryTeal
                      : AppColors.primaryViolet,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  isInnerActive ? s.done : s.toolInnerCrop,
                  style: TextStyle(
                    color: isInnerActive ? Colors.black : Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ),
          ],
        ),

        // Frame Aspect Ratios (e.g. 1:1 5x5) + Flip + Reset
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              ...frameRatios.map((r) {
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final baseSide = target.width.clamp(120.0, 280.0);
                      final newW = baseSide;
                      final newH = (baseSide / r.$2).clamp(80.0, 340.0);
                      notifier.updateLayer(
                        target.id,
                        (l) => l.copyWith(width: newW, height: newH),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: AppColors.borderSubtle(isDark)),
                      ),
                      child: Text(
                        r.$1,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                  ),
                );
              }),
              _miniChip(Icons.flip_rounded, s.isAr ? 'قلب أفقي' : 'Flip H',
                  target.imageFlipH, isDark, () {
                notifier.updateLayer(
                  target.id,
                  (l) => l.copyWith(imageFlipH: !l.imageFlipH),
                );
              }),
              const SizedBox(width: 6),
              _miniChip(Icons.swap_vert_rounded, s.isAr ? 'قلب رأسي' : 'Flip V',
                  target.imageFlipV, isDark, () {
                notifier.updateLayer(
                  target.id,
                  (l) => l.copyWith(imageFlipV: !l.imageFlipV),
                );
              }),
              const SizedBox(width: 6),
              _miniChip(Icons.refresh_rounded, s.reset, false, isDark, () {
                notifier.updateLayer(
                  target.id,
                  (l) => l.copyWith(
                    imageScale: 1.0,
                    imageOffsetX: 0.0,
                    imageOffsetY: 0.0,
                    imageFlipH: false,
                    imageFlipV: false,
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Frame Mask Shapes + Corner Radius
        Row(
          children: [
            ...masks.map((m) {
              final active = target.imageMask == m.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    notifier.updateLayer(
                      target.id,
                      (l) => l.copyWith(imageMask: m.$1),
                    );
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      gradient: active ? AppColors.primaryGradient : null,
                      color: active ? null : AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active
                            ? Colors.transparent
                            : AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Icon(
                      m.$2,
                      size: 17,
                      color: active ? Colors.white : AppColors.textPrimary(isDark),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(width: 6),
            Text(
              s.cornerRadius,
              style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark)),
            ),
            Expanded(
              child: Slider(
                value: target.cornerRadius.clamp(0.0, 80.0),
                min: 0,
                max: 80,
                onChanged: (v) => notifier.updateLayer(
                  target.id,
                  (l) => l.copyWith(cornerRadius: v, imageMask: ImageMaskShape.rect),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Corner Radius'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _miniChip(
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.28 : 0.14)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active ? AppColors.primaryViolet : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? AppColors.primaryViolet : AppColors.textPrimary(isDark),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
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
