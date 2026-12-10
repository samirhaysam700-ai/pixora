import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/editor_layer.dart';
import '../../providers/editor_provider.dart';

class LayersPanel extends ConsumerWidget {
  const LayersPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final selected = state.selectedLayer;
    final topFirst = state.layers.reversed.toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top actions: Group + Merge
        Row(
          children: [
            Text(
              '${s.toolLayers} (${state.layers.length})',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: state.layers.length < 2
                  ? null
                  : () {
                      HapticFeedback.mediumImpact();
                      if (state.isSelectionGrouped) {
                        notifier.ungroupSelectedLayers();
                      } else if (state.selectedCount >= 2) {
                        notifier.groupSelectedLayers();
                      } else {
                        notifier.groupVisibleLayers();
                      }
                    },
              icon: Icon(
                state.isSelectionGrouped
                    ? Icons.workspaces_outline
                    : Icons.group_work_outlined,
                size: 15,
              ),
              label: Text(
                state.isSelectionGrouped
                    ? (s.isAr ? 'فك التجميع' : 'Ungroup')
                    : state.selectedCount >= 2
                        ? (s.isAr
                            ? 'تجميع (${state.selectedCount})'
                            : 'Group (${state.selectedCount})')
                        : (s.isAr ? 'تجميع الكل' : 'Group All'),
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
            TextButton.icon(
              onPressed: state.layers.length < 2 ? null : notifier.mergeVisibleLayers,
              icon: const Icon(Icons.layers_rounded, size: 15),
              label: Text(s.mergeVisible, style: const TextStyle(fontSize: 11.5)),
            ),
          ],
        ),

        // Selected layer opacity & blend mode controls
        if (selected != null) ...[
          Row(
            children: [
              Text(s.opacity,
                  style: TextStyle(fontSize: 11, color: AppColors.textMuted(isDark))),
              Expanded(
                child: Slider(
                  value: selected.opacity,
                  min: 0.05,
                  max: 1.0,
                  onChanged: (v) => notifier.updateLayer(
                    selected.id,
                    (l) => l.copyWith(opacity: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) => notifier.commitTransientEdit('Layer Opacity'),
                ),
              ),
              DropdownButton<LayerBlendMode>(
                value: selected.blendMode,
                dropdownColor: AppColors.cardSurface(isDark),
                underline: const SizedBox.shrink(),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryViolet,
                ),
                items: LayerBlendMode.values
                    .map((m) => DropdownMenuItem(value: m, child: Text(m.name)))
                    .toList(),
                onChanged: (m) {
                  if (m != null) {
                    notifier.updateLayer(selected.id, (l) => l.copyWith(blendMode: m));
                  }
                },
              ),
            ],
          ),
        ],

        if (topFirst.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              s.noLayers,
              style: TextStyle(color: AppColors.textMuted(isDark), fontSize: 12.5),
            ),
          )
        else
          SizedBox(
            height: 150,
            child: ReorderableListView.builder(
              itemCount: topFirst.length,
              onReorder: (oldIdx, newIdx) {
                HapticFeedback.selectionClick();
                notifier.reorderLayers(oldIdx, newIdx);
              },
              itemBuilder: (_, idx) {
                final layer = topFirst[idx];
                final isSelected = layer.id == state.selectedLayerId;
                return Container(
                  key: ValueKey(layer.id),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.24 : 0.10)
                        : AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                    ),
                  ),
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    onTap: () => notifier.selectLayer(layer.id),
                    leading: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.cardSurface(isDark),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.borderSubtle(isDark)),
                      ),
                      alignment: Alignment.center,
                      child: layer.type == LayerType.sticker
                          ? Text(layer.stickerGlyph ?? '✨', style: const TextStyle(fontSize: 18))
                          : Icon(_typeIcon(layer.type), size: 18, color: AppColors.primaryViolet),
                    ),
                    title: Text(
                      layer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    subtitle: Text(
                      '${layer.type.name} • ${(layer.opacity * 100).round()}%${layer.groupId != null ? ' • Grouped' : ''}',
                      style: TextStyle(fontSize: 10.5, color: AppColors.textMuted(isDark)),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(
                            layer.visible
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                            color: AppColors.textPrimary(isDark),
                          ),
                          onPressed: () => notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(visible: !l.visible),
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            layer.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                            size: 17,
                            color: layer.locked
                                ? AppColors.proGold
                                : AppColors.textMuted(isDark),
                          ),
                          onPressed: () => notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(locked: !l.locked),
                          ),
                        ),
                        Icon(Icons.drag_handle_rounded,
                            size: 18, color: AppColors.textMuted(isDark)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  IconData _typeIcon(LayerType type) {
    switch (type) {
      case LayerType.image:
        return Icons.image_outlined;
      case LayerType.text:
        return Icons.title_rounded;
      case LayerType.shape:
        return Icons.category_outlined;
      case LayerType.sticker:
        return Icons.emoji_emotions_outlined;
    }
  }
}
