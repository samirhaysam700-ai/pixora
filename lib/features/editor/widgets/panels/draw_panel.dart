import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/draw_stroke.dart';
import '../../providers/editor_provider.dart';

class DrawPanel extends ConsumerWidget {
  const DrawPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    final brushes = [
      (BrushType.pen, s.brushPen, Icons.edit_rounded),
      (BrushType.marker, s.brushMarker, Icons.brush_rounded),
      (BrushType.highlighter, s.brushHighlighter, Icons.highlight_rounded),
      (BrushType.spray, s.brushSpray, Icons.blur_circular_rounded),
      (BrushType.neonGlow, s.brushNeon, Icons.auto_fix_high_rounded),
      (BrushType.eraser, s.brushEraser, Icons.cleaning_services_rounded),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Brush selector + color + undo stroke
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: brushes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final b = brushes[i];
                    final active = state.activeBrush == b.$1;
                    return GestureDetector(
                      onTap: () {
                        if (b.$1 == BrushType.neonGlow && !active) {
                          notifier.setBrush(
                            type: b.$1,
                            color: 0xFFFFFFFF,
                            opacity: 0.50,
                          );
                        } else {
                          notifier.setBrush(type: b.$1);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: active ? AppColors.primaryGradient : null,
                          color: active ? null : AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: active
                                ? Colors.transparent
                                : AppColors.borderSubtle(isDark),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              b.$3,
                              size: 16,
                              color: active
                                  ? Colors.white
                                  : AppColors.textPrimary(isDark),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              b.$2,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: active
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
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => ColorPickerSheet(
                    initialColor: Color(state.brushColor),
                    onColorSelected: (c) => notifier.setBrush(color: c.toArgbInt()),
                  ),
                );
              },
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Color(state.brushColor),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.borderSubtle(isDark),
                    width: 2,
                  ),
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.undo_rounded, size: 20),
              onPressed: state.strokes.isEmpty ? null : notifier.undoStroke,
            ),
          ],
        ),
        // Size + Opacity sliders
        Row(
          children: [
            Text(s.size,
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark))),
            Expanded(
              child: Slider(
                value: state.brushSize.clamp(2, 54),
                min: 2,
                max: 54,
                onChanged: (v) => notifier.setBrush(size: v),
              ),
            ),
            Text(s.opacity,
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark))),
            Expanded(
              child: Slider(
                value: state.brushOpacity.clamp(0.1, 1.0),
                min: 0.1,
                max: 1.0,
                onChanged: (v) => notifier.setBrush(opacity: v),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
