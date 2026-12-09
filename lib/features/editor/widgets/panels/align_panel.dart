import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../providers/editor_provider.dart';

/// Pro Layer Alignment, Fit-to-Canvas, and Z-Order panel.
class AlignPanel extends ConsumerWidget {
  const AlignPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = ref.watch(editorProvider.select((e) => e.selectedLayer));
    final notifier = ref.read(editorProvider.notifier);

    if (selected == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text(
          s.isAr
              ? 'اختر أي صورة أو نص أو عنصر لمحاذاته وترتيبه'
              : 'Select any photo, text, or shape to align and order',
          style: TextStyle(color: AppColors.textMuted(isDark), fontSize: 12.5),
        ),
      );
    }

    final alignButtons = [
      (Icons.align_horizontal_left_rounded, s.isAr ? 'يسار' : 'Left', LayerAlignment.left),
      (Icons.align_horizontal_center_rounded, s.isAr ? 'توسيط أفقي' : 'Center X', LayerAlignment.centerH),
      (Icons.align_horizontal_right_rounded, s.isAr ? 'يمين' : 'Right', LayerAlignment.right),
      (Icons.align_vertical_top_rounded, s.isAr ? 'أعلى' : 'Top', LayerAlignment.top),
      (Icons.align_vertical_center_rounded, s.isAr ? 'توسيط رأسي' : 'Center Y', LayerAlignment.centerV),
      (Icons.align_vertical_bottom_rounded, s.isAr ? 'أسفل' : 'Bottom', LayerAlignment.bottom),
      (Icons.fit_screen_rounded, s.isAr ? 'ملء السبورة' : 'Fit Canvas', LayerAlignment.fitCanvas),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: alignButtons.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final b = alignButtons[idx];
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.alignLayer(selected.id, b.$3);
                },
                child: Container(
                  width: 72,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle(isDark)),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(b.$1, size: 19, color: AppColors.primaryViolet),
                      const SizedBox(height: 4),
                      Text(
                        b.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _orderBtn(Icons.flip_to_front_rounded, s.isAr ? 'للأمام' : 'To Front', isDark, () {
              notifier.bringLayerToFront(selected.id);
            }),
            _orderBtn(Icons.flip_to_back_rounded, s.isAr ? 'للخلف' : 'To Back', isDark, () {
              notifier.sendLayerToBack(selected.id);
            }),
            _orderBtn(Icons.content_copy_rounded, s.duplicate, isDark, () {
              notifier.duplicateLayer(selected.id);
            }),
            _orderBtn(
              Icons.delete_outline_rounded,
              s.delete,
              isDark,
              () => notifier.deleteLayer(selected.id),
              color: AppColors.danger,
            ),
          ],
        ),
      ],
    );
  }

  Widget _orderBtn(IconData icon, String label, bool isDark, VoidCallback onTap,
      {Color? color}) {
    final fg = color ?? AppColors.textPrimary(isDark);
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
          ],
        ),
      ),
    );
  }
}
