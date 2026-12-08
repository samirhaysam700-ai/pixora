import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/background_state.dart';
import '../../providers/editor_provider.dart';

class BackgroundPanel extends ConsumerStatefulWidget {
  const BackgroundPanel({super.key});

  @override
  ConsumerState<BackgroundPanel> createState() => _BackgroundPanelState();
}

class _BackgroundPanelState extends ConsumerState<BackgroundPanel> {
  bool _removingBg = false;

  Future<void> _runRemoveBg() async {
    setState(() => _removingBg = true);
    final state = ref.read(editorProvider);
    final res = await ref
        .read(aiServiceProvider)
        .removeBackground(imagePath: state.baseImagePath);
    if (!mounted) return;
    setState(() => _removingBg = false);
    if (res.success) {
      ref.read(editorProvider.notifier).setBackground(
            state.background.copyWith(
              foregroundCutoutActive: !state.background.foregroundCutoutActive,
            ),
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message(AppStrings.of(context).isAr))),
      );
    }
  }

  Future<void> _pickBgImage() async {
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

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final bg = ref.watch(editorProvider.select((e) => e.background));
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top row: Remove BG button + mode chips
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              GestureDetector(
                onTap: _removingBg ? null : _runRemoveBg,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_removingBg)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      else
                        const Icon(Icons.auto_fix_high_rounded, size: 15, color: Colors.white),
                      const SizedBox(width: 6),
                      Text(
                        s.removeBg,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _chip(s.transparent, bg.type == BackgroundType.transparent, () {
                notifier.setBackground(bg.copyWith(type: BackgroundType.transparent));
              }),
              const SizedBox(width: 6),
              _chip(s.solidColor, bg.type == BackgroundType.solid, () {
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
              _chip(s.gradient, bg.type == BackgroundType.gradient, () {
                notifier.setBackground(bg.copyWith(type: BackgroundType.gradient));
              }),
              const SizedBox(width: 6),
              _chip(s.bgImage, bg.type == BackgroundType.image, _pickBgImage),
              const SizedBox(width: 6),
              _chip(s.blur, bg.type == BackgroundType.blur, () {
                notifier.setBackground(bg.copyWith(type: BackgroundType.blur));
              }),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Quick solid colors FIRST (White, Black, Palette) + Gradients
        SizedBox(
          height: 44,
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
                      HapticFeedback.selectionClick();
                      notifier.setBackground(
                        bg.copyWith(type: BackgroundType.solid, solidColor: c.toArgbInt()),
                      );
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? AppColors.secondaryTeal : Colors.white38,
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
                      HapticFeedback.selectionClick();
                      notifier.setBackground(
                        bg.copyWith(
                          type: BackgroundType.gradient,
                          gradientColors: grad.map((c) => c.toArgbInt()).toList(),
                        ),
                      );
                    },
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: grad),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: active ? AppColors.secondaryTeal : Colors.white12),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.white)),
      ),
    );
  }
}
