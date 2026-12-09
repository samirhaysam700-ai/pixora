import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/editor_layer.dart';
import '../../providers/editor_provider.dart';

class StickersShapesPanel extends ConsumerStatefulWidget {
  final bool initialShapesMode;
  const StickersShapesPanel({super.key, this.initialShapesMode = false});

  @override
  ConsumerState<StickersShapesPanel> createState() => _StickersShapesPanelState();
}

class _StickersShapesPanelState extends ConsumerState<StickersShapesPanel> {
  late bool _shapesMode;
  String _query = '';

  static const _stickers = [
    ('✨', 'spark star glow'),
    ('🔥', 'fire hot trend'),
    ('💎', 'diamond pro gem'),
    ('👑', 'crown king royal'),
    ('❤️', 'heart love red'),
    ('🚀', 'rocket launch tech'),
    ('🎨', 'art design palette'),
    ('📸', 'camera photo studio'),
    ('⚡', 'flash neon bolt'),
    ('🌙', 'moon crescent night'),
    ('☀️', 'sun summer light'),
    ('🎉', 'party confetti'),
    ('🏆', 'trophy award win'),
    ('🎵', 'music note beat'),
    ('☕', 'coffee cafe'),
    ('🍔', 'food burger'),
    ('✈️', 'travel plane'),
    ('💪', 'fitness gym'),
    ('🎮', 'gaming esports'),
    ('🎙️', 'podcast mic'),
    ('🌸', 'flower pastel'),
    ('🦋', 'butterfly aesthetic'),
    ('💫', 'magic swirl'),
    ('🏷️', 'sale tag price'),
    ('📍', 'pin location social'),
    ('💬', 'chat bubble social'),
    ('👍', 'like thumb social'),
    ('🔔', 'bell subscribe youtube'),
    ('▶️', 'play video youtube'),
    ('⭐', 'star rating review'),
  ];

  @override
  void initState() {
    super.initState();
    _shapesMode = widget.initialShapesMode;
  }

  @override
  void didUpdateWidget(covariant StickersShapesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialShapesMode != widget.initialShapesMode) {
      _shapesMode = widget.initialShapesMode;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final selected = state.selectedLayer;
    final selectedShape = selected?.type == LayerType.shape ? selected : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _modeBtn(s.toolStickers, !_shapesMode, isDark,
                () => setState(() => _shapesMode = false)),
            const SizedBox(width: 8),
            _modeBtn(s.toolShapes, _shapesMode, isDark,
                () => setState(() => _shapesMode = true)),
            const SizedBox(width: 10),
            if (!_shapesMode)
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v.toLowerCase()),
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: s.search,
                      prefixIcon: const Icon(Icons.search_rounded, size: 16),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                      filled: true,
                      fillColor: AppColors.chipFill(isDark),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(99),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),

        if (!_shapesMode)
          SizedBox(
            height: 92,
            child: GridView.count(
              scrollDirection: Axis.horizontal,
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: _stickers
                  .where((item) => _query.isEmpty || item.$2.contains(_query))
                  .map((item) => GestureDetector(
                        onTap: () {
                          HapticFeedback.lightImpact();
                          notifier.addStickerLayer(item.$1);
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.chipFill(isDark),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(item.$1, style: const TextStyle(fontSize: 22)),
                        ),
                      ))
                  .toList(),
            ),
          )
        else ...[
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: ShapeKind.values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final kind = ShapeKind.values[idx];
                return GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    notifier.addShapeLayer(kind);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle(isDark)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_shapeIcon(kind), size: 18, color: AppColors.primaryViolet),
                        const SizedBox(width: 6),
                        Text(
                          kind.name,
                          style: TextStyle(
                            fontSize: 12,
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
          if (selectedShape != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                GestureDetector(
                  onTap: () {
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.transparent,
                      builder: (_) => ColorPickerSheet(
                        initialColor: Color(selectedShape.color),
                        allowGradient: true,
                        onColorSelected: (c) => notifier.updateLayer(
                          selectedShape.id,
                          (l) => l.copyWith(color: c.toArgbInt(), clearGradient: true),
                          commit: false,
                        ),
                        onGradientSelected: (colors) => notifier.updateLayer(
                          selectedShape.id,
                          (l) => l.copyWith(
                            gradientColors: colors.map((c) => c.toArgbInt()).toList(),
                          ),
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(s.color, style: const TextStyle(color: Colors.white, fontSize: 11.5)),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => notifier.updateLayer(
                    selectedShape.id,
                    (l) => l.copyWith(
                      strokeColor: l.strokeWidth > 0 ? null : 0xFFFFFFFF,
                      clearStroke: l.strokeWidth > 0,
                      strokeWidth: l.strokeWidth > 0 ? 0 : 3,
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: selectedShape.strokeWidth > 0
                          ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.28 : 0.14)
                          : AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(s.stroke, style: const TextStyle(fontSize: 11.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    value: selectedShape.cornerRadius.clamp(0, 60),
                    min: 0,
                    max: 60,
                    onChanged: (v) => notifier.updateLayer(
                      selectedShape.id,
                      (l) => l.copyWith(cornerRadius: v),
                      commit: false,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  IconData _shapeIcon(ShapeKind kind) {
    switch (kind) {
      case ShapeKind.rect:
        return Icons.crop_square_rounded;
      case ShapeKind.circle:
        return Icons.circle_outlined;
      case ShapeKind.star:
        return Icons.star_outline_rounded;
      case ShapeKind.arrow:
        return Icons.arrow_forward_rounded;
      case ShapeKind.polygon:
        return Icons.hexagon_outlined;
      case ShapeKind.line:
        return Icons.horizontal_rule_rounded;
      case ShapeKind.frame:
        return Icons.filter_frames_rounded;
      case ShapeKind.badge:
        return Icons.verified_outlined;
    }
  }

  Widget _modeBtn(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : AppColors.textPrimary(isDark),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
