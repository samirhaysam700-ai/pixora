import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';

/// Reusable solid & gradient color picker sheet with HSV tuning + curated swatches.
class ColorPickerSheet extends StatefulWidget {
  final Color initialColor;
  final bool allowGradient;
  final ValueChanged<Color> onColorSelected;
  final ValueChanged<List<Color>>? onGradientSelected;
  final VoidCallback? onEyedropper;

  const ColorPickerSheet({
    super.key,
    required this.initialColor,
    required this.onColorSelected,
    this.allowGradient = false,
    this.onGradientSelected,
    this.onEyedropper,
  });

  static const List<Color> palette = [
    Color(0xFFFFFFFF),
    Color(0xFF0B0B12),
    Color(0xFF7C5CFF),
    Color(0xFFFF5CA8),
    Color(0xFF00E0C6),
    Color(0xFFFFC857),
    Color(0xFFFF4D6D),
    Color(0xFF38BDF8),
    Color(0xFF22C55E),
    Color(0xFFF97316),
    Color(0xFFA855F7),
    Color(0xFFE11D48),
    Color(0xFF14B8A6),
    Color(0xFF6366F1),
    Color(0xFFF43F5E),
    Color(0xFFFDE047),
    Color(0xFF1E293B),
    Color(0xFFCBD5E1),
  ];

  static const List<List<Color>> gradients = [
    [Color(0xFF7C5CFF), Color(0xFFFF5CA8)],
    [Color(0xFF00E0C6), Color(0xFF7C5CFF)],
    [Color(0xFFFF9A9E), Color(0xFFFECFEF)],
    [Color(0xFFFFC857), Color(0xFFFF4D6D)],
    [Color(0xFF0F172A), Color(0xFF312E81)],
    [Color(0xFF06B6D4), Color(0xFF3B82F6)],
    [Color(0xFFF97316), Color(0xFFE11D48)],
    [Color(0xFF10B981), Color(0xFF06B6D4)],
  ];

  @override
  State<ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<ColorPickerSheet> {
  late HSVColor _hsv;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
  }

  void _update(HSVColor next) {
    setState(() => _hsv = next);
    widget.onColorSelected(next.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final current = _hsv.toColor();
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppSpacing.sheetRadius),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderSubtle(isDark),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: current,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.borderSubtle(isDark), width: 2),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '#${current.toArgbInt().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const Spacer(),
              if (widget.onEyedropper != null)
                IconButton(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    Navigator.pop(context);
                    widget.onEyedropper?.call();
                  },
                  icon: const Icon(Icons.colorize_rounded),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Hue slider
          Slider(
            value: _hsv.hue,
            min: 0,
            max: 360,
            activeColor: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
            onChanged: (v) => _update(_hsv.withHue(v)),
          ),
          // Saturation slider
          Slider(
            value: _hsv.saturation,
            min: 0,
            max: 1,
            onChanged: (v) => _update(_hsv.withSaturation(v)),
          ),
          // Brightness value slider
          Slider(
            value: _hsv.value,
            min: 0,
            max: 1,
            onChanged: (v) => _update(_hsv.withValue(v)),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: ColorPickerSheet.palette.map((c) {
              final selected = c.toArgbInt() == current.toArgbInt();
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  _update(HSVColor.fromColor(c));
                },
                child: AnimatedContainer(
                  duration: AppSpacing.fastAnim,
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                      width: selected ? 2.5 : 1.2,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (widget.allowGradient && widget.onGradientSelected != null) ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: ColorPickerSheet.gradients.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, idx) {
                  final grad = ColorPickerSheet.gradients[idx];
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onGradientSelected?.call(grad);
                      Navigator.pop(context);
                    },
                    child: Container(
                      width: 56,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: grad),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderSubtle(isDark)),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
