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

/// Canva-Inspired Clean Contextual Bottom Dock:
/// - Crisp solid surface (pure white in Light Mode, soft slate in Dark Mode)
/// - Always-visible Undo / Redo cluster for effortless thumb reach
/// - Comfortable spacious contextual icons & crisp Arabic/English labels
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
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                // Persistent Always-Visible Undo / Redo Cluster
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle(isDark)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _undoRedoBtn(
                        icon: Icons.undo_rounded,
                        enabled: canUndo,
                        isDark: isDark,
                        onTap: onUndo,
                      ),
                      Container(
                        width: 1,
                        height: 22,
                        color: AppColors.borderSubtle(isDark),
                      ),
                      _undoRedoBtn(
                        icon: Icons.redo_rounded,
                        enabled: canRedo,
                        isDark: isDark,
                        onTap: onRedo,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Horizontally Scrollable Contextual Tool Strip
                Expanded(
                  child: AnimatedSwitcher(
                    duration: AppSpacing.fastAnim,
                    switchInCurve: Curves.easeOutCubic,
                    child: ListView.separated(
                      key: ValueKey('bar_$contextKey'),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 4),
                      itemBuilder: (_, idx) {
                        final item = items[idx];
                        final isSelected = item.active;
                        final isAccent = item.accent;

                        final Color bgColor;
                        final Color fgColor;
                        if (isAccent) {
                          bgColor = AppColors.primaryViolet;
                          fgColor = Colors.white;
                        } else if (isSelected) {
                          bgColor = AppColors.primaryViolet
                              .withValues(alpha: isDark ? 0.24 : 0.12);
                          fgColor = AppColors.primaryViolet;
                        } else {
                          bgColor = Colors.transparent;
                          fgColor = AppColors.textPrimary(isDark);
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
                            constraints: const BoxConstraints(minWidth: 64),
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
                                  size: 22,
                                  color: fgColor,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: (isSelected || isAccent)
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isAccent
                                        ? Colors.white
                                        : isSelected
                                            ? AppColors.primaryViolet
                                            : AppColors.textMuted(isDark),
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _undoRedoBtn({
    required IconData icon,
    required bool enabled,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              onTap();
            }
          : null,
      child: SizedBox(
        width: 36,
        height: 44,
        child: Icon(
          icon,
          size: 20,
          color: enabled
              ? AppColors.textPrimary(isDark)
              : AppColors.textMuted(isDark).withValues(alpha: 0.35),
        ),
      ),
    );
  }
}
