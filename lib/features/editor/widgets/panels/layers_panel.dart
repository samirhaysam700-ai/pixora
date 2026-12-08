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
              onPressed: state.layers.length < 2 ? null : notifier.groupVisibleLayers,
              icon: const Icon(Icons.group_work_outlined, size: 15),
              label: Text(s.groupSelected, style: const TextStyle(fontSize: 11.5)),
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
              Text(s.opacity, style: const TextStyle(fontSize: 11, color: Colors.white70)),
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
                dropdownColor: AppColors.darkElevated,
                underline: const SizedBox.shrink(),
                style: const TextStyle(fontSize: 11.5, color: AppColors.secondaryTeal),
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
              style: const TextStyle(color: Colors.white54, fontSize: 12.5),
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
                        ? AppColors.primaryViolet.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected ? AppColors.secondaryTeal : Colors.white12,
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
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: layer.type == LayerType.sticker
                          ? Text(layer.stickerGlyph ?? '✨', style: const TextStyle(fontSize: 18))
                          : Icon(_typeIcon(layer.type), size: 18, color: AppColors.secondaryTeal),
                    ),
                    title: Text(
                      layer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${layer.type.name} • ${(layer.opacity * 100).round()}%${layer.groupId != null ? ' • Grouped' : ''}',
                      style: const TextStyle(fontSize: 10.5, color: Colors.white54),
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
                            color: layer.locked ? AppColors.proGold : Colors.white70,
                          ),
                          onPressed: () => notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(locked: !l.locked),
                          ),
                        ),
                        const Icon(Icons.drag_handle_rounded, size: 18, color: Colors.white38),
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
