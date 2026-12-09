import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../providers/editor_provider.dart';

/// Ergonomic Canva-Style Directional Nudge Control Panel:
/// - Smooth Up / Down / Left / Right movement buttons (tap OR press-and-hold!)
/// - Step precision selector: 2px (Fine), 10px (Normal), 30px (Fast)
/// - Quick Horizontal & Vertical Centering right alongside
class NudgePanel extends ConsumerStatefulWidget {
  const NudgePanel({super.key});

  @override
  ConsumerState<NudgePanel> createState() => _NudgePanelState();
}

class _NudgePanelState extends ConsumerState<NudgePanel> {
  double _stepPx = 12.0; // Default comfortable step
  Timer? _repeatTimer;

  @override
  void dispose() {
    _repeatTimer?.cancel();
    super.dispose();
  }

  void _startNudge(double dx, double dy) {
    final notifier = ref.read(editorProvider.notifier);
    HapticFeedback.selectionClick();
    notifier.beginTransientEdit();
    notifier.nudgeSelectedLayers(dx * _stepPx, dy * _stepPx, commit: false);
    _repeatTimer?.cancel();
    _repeatTimer = Timer.periodic(const Duration(milliseconds: 55), (_) {
      if (!mounted) {
        _repeatTimer?.cancel();
        return;
      }
      notifier.nudgeSelectedLayers(dx * _stepPx, dy * _stepPx, commit: false);
    });
  }

  void _stopNudge() {
    if (_repeatTimer != null) {
      _repeatTimer?.cancel();
      _repeatTimer = null;
      ref.read(editorProvider.notifier).commitTransientEdit('Nudge Element');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final selected = state.selectedLayer;

    if (selected == null) {
      return const SizedBox.shrink();
    }

    final steps = [
      (3.0, s.isAr ? 'دقيق' : 'Fine'),
      (12.0, s.isAr ? 'متوسط' : 'Normal'),
      (36.0, s.isAr ? 'سريع' : 'Fast'),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Step speed selector + Live position coordinates
        Row(
          children: [
            Icon(Icons.open_with_rounded,
                size: 16, color: AppColors.primaryViolet),
            const SizedBox(width: 6),
            Text(
              s.isAr ? 'تحريك دقيق' : 'Nudge Position',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary(isDark),
              ),
            ),
            const Spacer(),
            ...steps.map((st) {
              final active = (_stepPx - st.$1).abs() < 0.5;
              return Padding(
                padding: const EdgeInsetsDirectional.only(start: 5),
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _stepPx = st.$1);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      gradient: active ? AppColors.primaryGradient : null,
                      color: active ? null : AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      st.$2,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color: active
                            ? Colors.white
                            : AppColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
        const SizedBox(height: 12),

        // Large Ergonomic Directional Buttons (Left, Up, Down, Right) — forced LTR so arrows match visual direction!
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              Expanded(
                child: _dirBtn(
                  icon: Icons.keyboard_arrow_left_rounded,
                  label: s.isAr ? 'يسار' : 'Left',
                  isDark: isDark,
                  dx: -1,
                  dy: 0,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dirBtn(
                  icon: Icons.keyboard_arrow_up_rounded,
                  label: s.isAr ? 'فوق' : 'Up',
                  isDark: isDark,
                  dx: 0,
                  dy: -1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dirBtn(
                  icon: Icons.keyboard_arrow_down_rounded,
                  label: s.isAr ? 'تحت' : 'Down',
                  isDark: isDark,
                  dx: 0,
                  dy: 1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dirBtn(
                  icon: Icons.keyboard_arrow_right_rounded,
                  label: s.isAr ? 'يمين' : 'Right',
                  isDark: isDark,
                  dx: 1,
                  dy: 0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Quick Center buttons
        Row(
          children: [
            Expanded(
              child: _quickCenterBtn(
                icon: Icons.align_horizontal_center_rounded,
                label: s.isAr ? 'توسيط أفقي' : 'Center H',
                isDark: isDark,
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.alignLayer(selected.id, LayerAlignment.centerH);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickCenterBtn(
                icon: Icons.align_vertical_center_rounded,
                label: s.isAr ? 'توسيط رأسي' : 'Center V',
                isDark: isDark,
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.alignLayer(selected.id, LayerAlignment.centerV);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _dirBtn({
    required IconData icon,
    required String label,
    required bool isDark,
    required double dx,
    required double dy,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _startNudge(dx, dy),
      onTapUp: (_) => _stopNudge(),
      onTapCancel: _stopNudge,
      child: Container(
        height: 58,
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 28, color: AppColors.primaryViolet),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickCenterBtn({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.primaryViolet.withValues(alpha: isDark ? 0.18 : 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: AppColors.primaryViolet.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: AppColors.primaryViolet),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryViolet,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
