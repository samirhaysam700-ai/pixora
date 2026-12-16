import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../../pinterest/widgets/pinterest_search_view.dart';
import '../../models/background_state.dart';
import '../../providers/editor_provider.dart';

/// Clean, real Canvas Background Panel (White default, custom solid colors,
/// multi-stop gradients with angle slider, photo background, transparent).
class BackgroundPanel extends ConsumerWidget {
  const BackgroundPanel({super.key});

  Future<void> _pickBgImage(WidgetRef ref) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null) return;
      final bg = ref.read(editorProvider).background;
      ref.read(editorProvider.notifier).setBackground(
            bg.copyWith(type: BackgroundType.image, imagePath: picked.path),
          );
    } catch (_) {}
  }

  Future<void> _searchPinterestBackground(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await showPinterestEditorSheet(
      context,
      forBackground: true,
      onInsertLocalFile: (localPath, _) async {
        final bg = ref.read(editorProvider).background;
        ref.read(editorProvider.notifier).setBackground(
              bg.copyWith(type: BackgroundType.image, imagePath: localPath),
            );
      },
    );
  }

  Future<void> _searchPicsartBackground(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await showPicsartEditorSheet(
      context,
      forBackground: true,
      onInsertLocalFile: (localPath, _) async {
        final bg = ref.read(editorProvider).background;
        ref.read(editorProvider.notifier).setBackground(
              bg.copyWith(type: BackgroundType.image, imagePath: localPath),
            );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = ref.watch(editorProvider.select((e) => e.background));
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _chip(s.solidColor, bg.type == BackgroundType.solid, isDark, () {
                showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => ColorPickerSheet(
                    initialColor: Color(bg.solidColor),
                    onColorSelected: (c) => notifier.setBackground(
                      bg.copyWith(type: BackgroundType.solid, solidColor: c.toArgbInt()),
                    ),
                  ),
                );
              }),
              const SizedBox(width: 6),
              _chip(s.gradient, bg.type == BackgroundType.gradient, isDark, () {
                notifier.setBackground(bg.copyWith(type: BackgroundType.gradient));
              }),
              const SizedBox(width: 6),
              _chip(s.bgImage, bg.type == BackgroundType.image, isDark,
                  () => _pickBgImage(ref)),
              const SizedBox(width: 6),
              _iconChip(
                label: s.isAr ? 'بنترست' : 'Pinterest',
                icon: Icons.push_pin_rounded,
                iconColor: const Color(0xFFE60023),
                isDark: isDark,
                onTap: () => _searchPinterestBackground(context, ref),
              ),
              const SizedBox(width: 6),
              _iconChip(
                label: s.isAr ? 'بيكس ارت' : 'Picsart',
                icon: Icons.auto_awesome_rounded,
                iconColor: const Color(0xFFC81D9C),
                isDark: isDark,
                onTap: () => _searchPicsartBackground(context, ref),
              ),
              const SizedBox(width: 6),
              _chip(s.transparent, bg.type == BackgroundType.transparent, isDark, () {
                notifier.setBackground(bg.copyWith(type: BackgroundType.transparent));
              }),
              const SizedBox(width: 6),
              _chip(
                s.isAr ? 'سماء النجوم ✨' : 'Starry Night ✨',
                bg.type == BackgroundType.starryNight,
                isDark,
                () {
                  notifier.setBackground(bg.copyWith(
                    type: BackgroundType.starryNight,
                    solidColor: 0xFF06060A,
                  ));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Quick solid colors (White first!) + Gradients
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              ...ColorPickerSheet.palette.map((c) {
                final isSelected = bg.type == BackgroundType.solid &&
                    bg.solidColor == c.toArgbInt();
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      notifier.setBackground(
                        bg.copyWith(type: BackgroundType.solid, solidColor: c.toArgbInt()),
                      );
                    },
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? AppColors.primaryViolet
                              : AppColors.borderSubtle(isDark),
                          width: isSelected ? 2.8 : 1.2,
                        ),
                      ),
                    ),
                  ),
                );
              }),
              ...ColorPickerSheet.gradients.map((grad) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      notifier.setBackground(
                        bg.copyWith(
                          type: BackgroundType.gradient,
                          gradientColors: grad.map((c) => c.toArgbInt()).toList(),
                        ),
                      );
                    },
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: grad),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle(isDark)),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),

        if (bg.type == BackgroundType.gradient)
          Row(
            children: [
              Icon(Icons.rotate_right_rounded,
                  size: 15, color: AppColors.textMuted(isDark)),
              Expanded(
                child: Slider(
                  value: bg.gradientAngle.clamp(0.0, 360.0),
                  min: 0,
                  max: 360,
                  onChanged: (v) =>
                      notifier.setBackground(bg.copyWith(gradientAngle: v)),
                ),
              ),
              Text(
                '${bg.gradientAngle.round()}°',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryViolet,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _chip(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active ? Colors.transparent : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            color: active ? Colors.white : AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }

  Widget _iconChip({
    required String label,
    required IconData icon,
    required Color iconColor,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: isDark ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: iconColor.withValues(alpha: 0.40),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: iconColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
