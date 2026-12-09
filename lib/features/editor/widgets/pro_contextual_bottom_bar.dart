import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';

class BottomBarToolItem {
  final String id;
  final String label;
  final IconData icon;
  final bool active;
  final bool accent;
  final VoidCallback onTap;

  const BottomBarToolItem({
    required this.id,
    required this.label,
    required this.icon,
    required this.onTap,
    this.active = false,
    this.accent = false,
  });
}

/// Canva-Style Edge-to-Edge Clean White/Slate Contextual Bottom Dock:
/// - Full horizontal space dedicated to spacious, airy tool icons & crisp labels
///   (Undo / Redo live cleanly in the Canva top bar!)
/// - Instant contextual switch between Page tools & Element-specific tools
class ProContextualBottomBar extends StatelessWidget {
  final String contextKey;
  final List<BottomBarToolItem> items;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  const ProContextualBottomBar({
    super.key,
    required this.contextKey,
    required this.items,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        border: Border(
          top: BorderSide(color: AppColors.borderSubtle(isDark)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 70,
          child: AnimatedSwitcher(
            duration: AppSpacing.fastAnim,
            switchInCurve: Curves.easeOutCubic,
            child: ListView.separated(
              key: ValueKey('bar_$contextKey'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 4),
              itemBuilder: (_, idx) {
                final item = items[idx];
                final isSelected = item.active;
                final isAccent = item.accent;

                final Color bgColor;
                final Color iconColor;
                final Color labelColor;
                if (isAccent) {
                  bgColor = AppColors.primaryViolet;
                  iconColor = Colors.white;
                  labelColor = Colors.white;
                } else if (isSelected) {
                  bgColor = AppColors.primaryViolet
                      .withValues(alpha: isDark ? 0.22 : 0.11);
                  iconColor = AppColors.primaryViolet;
                  labelColor = AppColors.primaryViolet;
                } else {
                  bgColor = Colors.transparent;
                  iconColor = AppColors.textPrimary(isDark);
                  labelColor = AppColors.textPrimary(isDark);
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    item.onTap();
                  },
                  child: AnimatedContainer(
                    duration: AppSpacing.fastAnim,
                    curve: Curves.easeOutCubic,
                    constraints: const BoxConstraints(minWidth: 68),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: bgColor,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          item.icon,
                          size: 23,
                          color: iconColor,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: (isSelected || isAccent)
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: labelColor,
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
      ),
    );
  }
}
