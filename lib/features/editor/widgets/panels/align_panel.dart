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
    final selected = ref.watch(editorProvider.select((e) => e.selectedLayer));
    final notifier = ref.read(editorProvider.notifier);

    if (selected == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text(
          s.isAr
              ? 'اختر أي صورة أو نص أو عنصر لمحاذاته وترتيبه'
              : 'Select any photo, text, or shape to align and order',
          style: const TextStyle(color: Colors.white60, fontSize: 12.5),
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
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(b.$1, size: 19, color: AppColors.secondaryTeal),
                      const SizedBox(height: 4),
                      Text(
                        b.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, color: Colors.white),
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
            _orderBtn(Icons.flip_to_front_rounded, s.isAr ? 'للأمام' : 'To Front', () {
              notifier.bringLayerToFront(selected.id);
            }),
            _orderBtn(Icons.flip_to_back_rounded, s.isAr ? 'للخلف' : 'To Back', () {
              notifier.sendLayerToBack(selected.id);
            }),
            _orderBtn(Icons.content_copy_rounded, s.duplicate, () {
              notifier.duplicateLayer(selected.id);
            }),
            _orderBtn(
              Icons.delete_outline_rounded,
              s.delete,
              () => notifier.deleteLayer(selected.id),
              color: AppColors.danger,
            ),
          ],
        ),
      ],
    );
  }

  Widget _orderBtn(IconData icon, String label, VoidCallback onTap,
      {Color color = Colors.white}) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}
