import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/glass_panel.dart';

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

/// Pro Contextual Bottom Bar:
/// - Always-visible Undo / Redo cluster pinned for effortless thumb reach
/// - Horizontally scrollable contextual tools with crisp icon + small label
/// - Modern glassmorphism pill container with comfortable thumb spacing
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
    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      borderRadius: 24,
      child: SizedBox(
        height: 62,
        child: Row(
          children: [
            // Persistent Always-Visible Undo / Redo Cluster
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _undoRedoBtn(
                    icon: Icons.undo_rounded,
                    enabled: canUndo,
                    onTap: onUndo,
                  ),
                  Container(
                    width: 1,
                    height: 22,
                    color: Colors.white12,
                  ),
                  _undoRedoBtn(
                    icon: Icons.redo_rounded,
                    enabled: canRedo,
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
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, idx) {
                    final item = items[idx];
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        item.onTap();
                      },
                      child: AnimatedContainer(
                        duration: AppSpacing.fastAnim,
                        curve: Curves.easeOutCubic,
                        constraints: const BoxConstraints(minWidth: 66),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          gradient: item.active
                              ? AppColors.primaryGradient
                              : item.accent
                                  ? AppColors.tealGradient
                                  : null,
                          color: (item.active || item.accent)
                              ? null
                              : Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: item.active
                                ? Colors.white24
                                : Colors.white.withValues(alpha: 0.06),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              item.icon,
                              size: 21,
                              color: (item.active || item.accent)
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.85),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: (item.active || item.accent)
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: (item.active || item.accent)
                                    ? Colors.white
                                    : Colors.white70,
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
    );
  }

  Widget _undoRedoBtn({
    required IconData icon,
    required bool enabled,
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
        width: 38,
        height: 46,
        child: Icon(
          icon,
          size: 20,
          color: enabled ? Colors.white : Colors.white24,
        ),
      ),
    );
  }
}
