import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/color_matrix_utils.dart';
import '../../../../core/utils/image_helper.dart';
import '../../../filters/data/filter_presets.dart';
import '../../../filters/models/pixora_filter.dart';
import '../../../filters/providers/custom_filters_provider.dart';
import '../../models/editor_layer.dart';
import '../../models/editor_state.dart';
import '../../providers/editor_provider.dart';

class FiltersPanel extends ConsumerStatefulWidget {
  const FiltersPanel({super.key});

  @override
  ConsumerState<FiltersPanel> createState() => _FiltersPanelState();
}

class _FiltersPanelState extends ConsumerState<FiltersPanel> {
  FilterCategory? _selectedCategory; // null = All
  late final Uint8List _fallbackThumb;

  @override
  void initState() {
    super.initState();
    _fallbackThumb = ImageHelper.generateSampleThumbnailBytes(size: 96);
  }

  Future<void> _saveCurrentAsCustom(BuildContext context) async {
    final s = AppStrings.of(context);
    final controller = TextEditingController(text: 'My Filter');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.saveCustomFilter),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: s.saveCustomFilter),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (name == null) return;

    final ed = ref.read(editorProvider);
    final customList = ref.read(customFiltersProvider);
    final baseFilter = FilterPresets.byId(ed.activeFilterId, customList);
    final combined = ColorMatrixUtils.multiply(
      baseFilter.matrixAt(ed.filterIntensity),
      ed.adjustments.toColorMatrix(),
    );
    final saved = ref.read(customFiltersProvider.notifier).saveCustom(
          name: name,
          matrix: combined,
          grain: ed.adjustments.grain,
          vignette: ed.adjustments.vignette,
        );
    ref.read(editorProvider.notifier).setFilter(saved.id, intensity: 1.0);
    setState(() => _selectedCategory = FilterCategory.custom);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final customFilters = ref.watch(customFiltersProvider);

    final allFilters = [...customFilters, ...FilterPresets.all];
    final filtered = _selectedCategory == null
        ? allFilters
        : allFilters.where((f) => f.category == _selectedCategory).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Intensity slider + Save Custom Filter button
        Row(
          children: [
            Text(
              '${s.intensity} ${(state.filterIntensity * 100).round()}%',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            Expanded(
              child: Slider(
                value: state.filterIntensity,
                min: 0.0,
                max: 1.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: notifier.setFilterIntensity,
                onChangeEnd: (_) => notifier.commitTransientEdit('Filter Intensity'),
              ),
            ),
            GestureDetector(
              onTap: () => _saveCurrentAsCustom(context),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  gradient: AppColors.tealGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.bookmark_add_outlined, size: 14, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      s.save,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        // Category chips
        SizedBox(
          height: 32,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _catChip(s.all, _selectedCategory == null, isDark, () {
                setState(() => _selectedCategory = null);
              }),
              ...FilterCategory.values.map((cat) {
                if (cat == FilterCategory.custom && customFilters.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: _catChip(
                      cat.label(s.isAr), _selectedCategory == cat, isDark, () {
                    setState(() => _selectedCategory = cat);
                  }),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Live thumbnail carousel
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, idx) {
              final f = filtered[idx];
              final selected = f.id == state.activeFilterId;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.setFilter(f.id, intensity: 1.0);
                },
                child: Column(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? AppColors.primaryViolet
                              : AppColors.borderSubtle(isDark),
                          width: selected ? 2.4 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(f.matrix),
                        child: _previewThumb(state),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 68,
                      child: Text(
                        f.name,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? AppColors.primaryViolet
                              : AppColors.textMuted(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _previewThumb(EditorState state) {
    String? path = state.baseImagePath;
    if (path == null) {
      for (final l in state.layers) {
        if (l.type == LayerType.image && l.imagePath != null) {
          path = l.imagePath;
          break;
        }
      }
    }
    if (path != null && File(path).existsSync()) {
      return Image.file(File(path), fit: BoxFit.cover, cacheWidth: 120);
    }
    return Image.memory(_fallbackThumb, fit: BoxFit.cover);
  }

  Widget _catChip(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            color: active ? Colors.white : AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }
}
