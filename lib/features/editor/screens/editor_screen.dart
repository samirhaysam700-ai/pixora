import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/image_helper.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../models/editor_layer.dart';
import '../models/editor_state.dart';
import '../providers/editor_provider.dart';
import '../widgets/editor_canvas.dart';
import '../widgets/export_sheet.dart';
import '../widgets/panels/adjust_panel.dart';
import '../widgets/panels/align_panel.dart';
import '../widgets/panels/background_panel.dart';
import '../widgets/panels/canvas_size_panel.dart';
import '../widgets/panels/collage_panel.dart';
import '../widgets/panels/contextual_properties_panel.dart';
import '../widgets/panels/crop_panel.dart';
import '../widgets/panels/draw_panel.dart';
import '../widgets/panels/effects_panel.dart';
import '../widgets/panels/filters_panel.dart';
import '../widgets/panels/inner_crop_panel.dart';
import '../widgets/panels/layers_panel.dart';
import '../widgets/panels/stickers_shapes_panel.dart';
import '../widgets/panels/templates_picker_panel.dart';
import '../widgets/panels/text_panel.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key});

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  final GlobalKey _exportKey = GlobalKey();
  bool _contextualSheetExpanded = true;

  Future<void> _openEditTextDialog() async {
    final s = AppStrings.of(context);
    final selected = ref.read(editorProvider).selectedLayer;
    if (selected == null || selected.type != LayerType.text) return;

    final controller = TextEditingController(text: selected.text ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.editText),
        content: TextField(
          controller: controller,
          maxLines: 4,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.addText,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(s.done),
          ),
        ],
      ),
    );
    if (result != null && result.trim().isNotEmpty) {
      ref.read(editorProvider.notifier).updateLayer(
            selected.id,
            (l) => l.copyWith(text: result, name: result.split('\n').first),
          );
    }
  }

  Future<void> _addPhotoOverlay() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null) return;
      final ratio = await ImageHelper.readAspectRatio(picked.path);
      final layer = ref
          .read(editorProvider.notifier)
          .addImageLayer(picked.path, fullResPath: picked.path);
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(imageAspectRatio: ratio),
            commit: false,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photo: $e')),
        );
      }
    }
  }

  void _openExportSheet() {
    HapticFeedback.lightImpact();
    ref.read(editorProvider.notifier).exitInnerCrop();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExportSheet(exportBoundaryKey: _exportKey),
    );
  }

  /// Studio overlay tools that run across the page/creation flow (kept 100% intact).
  bool _isGlobalOverlayTool(EditorTool tool) {
    return tool == EditorTool.collage ||
        tool == EditorTool.draw ||
        tool == EditorTool.filters ||
        tool == EditorTool.adjust ||
        tool == EditorTool.effects ||
        tool == EditorTool.layers ||
        tool == EditorTool.shapes ||
        tool == EditorTool.stickers ||
        tool == EditorTool.templates;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    // Automatically open contextual panel whenever the user selects a new element
    ref.listen<String?>(
      editorProvider.select((e) => e.selectedLayerId),
      (prev, next) {
        if (next != null && next != prev) {
          setState(() => _contextualSheetExpanded = true);
          if (_isGlobalOverlayTool(ref.read(editorProvider).activeTool) &&
              ref.read(editorProvider).activeTool != EditorTool.collage) {
            notifier.closeTool();
          }
        }
      },
    );

    final selected = state.selectedLayer;
    final showGlobalTool =
        state.activeTool != EditorTool.none && _isGlobalOverlayTool(state.activeTool);
    final showContextualPanel = !showGlobalTool && _contextualSheetExpanded;

    // Bottom dock when NOTHING is selected: Page settings + Add elements + Global studio tools
    final pageAndAddTools = [
      (
        'page_props',
        s.isAr ? 'الصفحة' : 'Page',
        Icons.tune_rounded,
        !showGlobalTool && _contextualSheetExpanded,
        () {
          notifier.closeTool();
          setState(() => _contextualSheetExpanded = !_contextualSheetExpanded);
        },
      ),
      (
        'add_text',
        s.isAr ? '+ نص' : '+ Text',
        Icons.title_rounded,
        false,
        () {
          notifier.closeTool();
          notifier.addTextLayer(
            text: s.isAr ? 'أضف نصك هنا' : 'Your Headline',
            fontFamily: s.isAr ? 'Cairo' : 'Inter',
          );
          _openEditTextDialog();
        },
      ),
      (
        'add_photo',
        s.isAr ? '+ صورة' : '+ Photo',
        Icons.add_photo_alternate_outlined,
        false,
        () {
          notifier.closeTool();
          _addPhotoOverlay();
        },
      ),
      (
        'add_shape',
        s.isAr ? '+ شكل' : '+ Shape',
        Icons.category_outlined,
        state.activeTool == EditorTool.shapes,
        () => notifier.setTool(EditorTool.shapes),
      ),
      (
        'add_sticker',
        s.isAr ? '+ ملصق' : '+ Sticker',
        Icons.emoji_emotions_outlined,
        state.activeTool == EditorTool.stickers,
        () => notifier.setTool(EditorTool.stickers),
      ),
      (
        'collage',
        s.toolCollage,
        Icons.grid_view_rounded,
        state.activeTool == EditorTool.collage,
        () => notifier.setTool(EditorTool.collage),
      ),
      (
        'draw',
        s.toolDraw,
        Icons.brush_rounded,
        state.activeTool == EditorTool.draw,
        () => notifier.setTool(EditorTool.draw),
      ),
      (
        'filters',
        s.toolFilters,
        Icons.auto_awesome_rounded,
        state.activeTool == EditorTool.filters,
        () => notifier.setTool(EditorTool.filters),
      ),
      (
        'effects',
        s.toolEffects,
        Icons.blur_on_rounded,
        state.activeTool == EditorTool.effects,
        () => notifier.setTool(EditorTool.effects),
      ),
      (
        'layers',
        s.toolLayers,
        Icons.layers_outlined,
        state.activeTool == EditorTool.layers,
        () => notifier.setTool(EditorTool.layers),
      ),
      (
        'templates',
        s.toolTemplates,
        Icons.dashboard_customize_outlined,
        state.activeTool == EditorTool.templates,
        () => notifier.setTool(EditorTool.templates),
      ),
    ];

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          notifier.saveProjectNow();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.darkBackground,
        body: SafeArea(
          child: Column(
            children: [
              // ---- TOP BAR ----
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 10, 4),
                child: Row(
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                      onPressed: () {
                        notifier.saveProjectNow();
                        Navigator.pop(context);
                      },
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.undo_rounded, size: 19),
                      onPressed: notifier.canUndo
                          ? () {
                              HapticFeedback.selectionClick();
                              notifier.undo();
                            }
                          : null,
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.redo_rounded, size: 19),
                      onPressed: notifier.canRedo
                          ? () {
                              HapticFeedback.selectionClick();
                              notifier.redo();
                            }
                          : null,
                    ),
                    // Live design dimensions chip (tapping deselects & opens Page Size)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        notifier.selectLayer(null);
                        notifier.closeTool();
                        setState(() => _contextualSheetExpanded = true);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Text(
                          '${state.canvasWidth}×${state.canvasHeight}',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.secondaryTeal,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: s.grid,
                      icon: Icon(
                        Icons.grid_4x4_rounded,
                        size: 18,
                        color: state.showGrid ? AppColors.secondaryTeal : Colors.white70,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        notifier.toggleGrid();
                      },
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: s.toolLayers,
                      icon: Icon(
                        Icons.layers_outlined,
                        size: 19,
                        color: state.activeTool == EditorTool.layers
                            ? AppColors.secondaryTeal
                            : Colors.white70,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        notifier.setTool(EditorTool.layers);
                      },
                    ),
                    const SizedBox(width: 4),
                    GestureDetector(
                      onTap: _openExportSheet,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                        decoration: BoxDecoration(
                          gradient: AppColors.primaryGradient,
                          borderRadius: BorderRadius.circular(AppSpacing.pillRadius),
                          boxShadow: AppColors.primaryGlow(opacity: 0.35, blur: 14),
                        ),
                        child: Text(
                          s.export,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // ---- CENTER INFINITE CANVAS ----
              Expanded(
                child: EditorCanvas(
                  exportBoundaryKey: _exportKey,
                  onEditSelectedText: _openEditTextDialog,
                ),
              ),

              // ---- SMART CONTEXTUAL PROPERTIES SHEET (OR ACTIVE STUDIO OVERLAY) ----
              AnimatedSize(
                duration: AppSpacing.normalAnim,
                curve: Curves.easeOutCubic,
                child: (showGlobalTool || showContextualPanel)
                    ? GlassPanel(
                        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                        borderRadius: 24,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 30,
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                                const Spacer(),
                                GestureDetector(
                                  onTap: () {
                                    if (showGlobalTool) {
                                      notifier.closeTool();
                                    } else {
                                      setState(() => _contextualSheetExpanded = false);
                                    }
                                  },
                                  child: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 22,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (showGlobalTool)
                              _buildToolPanel(state.activeTool)
                            else
                              ContextualPropertiesPanel(
                                onEditSelectedText: _openEditTextDialog,
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // ---- CONTEXT-AWARE BOTTOM BAR ----
              // When an element IS selected: clean element status bar (zero irrelevant tools!).
              // When NO element is selected: Page settings & Add/Studio tools bar.
              if (selected != null && !showGlobalTool)
                GlassPanel(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  borderRadius: 20,
                  child: Row(
                    children: [
                      Icon(
                        _selectedTypeIcon(selected.type),
                        size: 18,
                        color: AppColors.secondaryTeal,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_selectedTypeLabel(selected.type, s.isAr)}: ${selected.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (!_contextualSheetExpanded)
                        TextButton(
                          onPressed: () =>
                              setState(() => _contextualSheetExpanded = true),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          child: Text(
                            s.isAr ? 'الخصائص' : 'Properties',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.secondaryTeal,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.selectLayer(null);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            s.isAr ? 'تم' : 'Done',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                GlassPanel(
                  margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  borderRadius: 22,
                  child: SizedBox(
                    height: 58,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: pageAndAddTools.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 4),
                      itemBuilder: (_, idx) {
                        final t = pageAndAddTools[idx];
                        final active = t.$4;
                        return GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            t.$5();
                          },
                          child: AnimatedContainer(
                            duration: AppSpacing.fastAnim,
                            curve: Curves.easeOutCubic,
                            width: 66,
                            decoration: BoxDecoration(
                              gradient: active ? AppColors.primaryGradient : null,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  t.$3,
                                  size: 20,
                                  color: active ? Colors.white : Colors.white70,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  t.$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active ? Colors.white : Colors.white70,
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
    );
  }

  IconData _selectedTypeIcon(LayerType type) {
    switch (type) {
      case LayerType.text:
        return Icons.title_rounded;
      case LayerType.image:
        return Icons.image_outlined;
      case LayerType.shape:
        return Icons.category_outlined;
      case LayerType.sticker:
        return Icons.emoji_emotions_outlined;
    }
  }

  String _selectedTypeLabel(LayerType type, bool isAr) {
    switch (type) {
      case LayerType.text:
        return isAr ? 'نص' : 'Text';
      case LayerType.image:
        return isAr ? 'صورة' : 'Image';
      case LayerType.shape:
        return isAr ? 'شكل' : 'Shape';
      case LayerType.sticker:
        return isAr ? 'ملصق' : 'Sticker';
    }
  }

  Widget _buildToolPanel(EditorTool tool) {
    switch (tool) {
      case EditorTool.canvasSize:
        return const CanvasSizePanel();
      case EditorTool.collage:
        return const CollagePanel();
      case EditorTool.innerCrop:
        return const InnerCropPanel();
      case EditorTool.align:
        return const AlignPanel();
      case EditorTool.adjust:
        return const AdjustPanel();
      case EditorTool.filters:
        return const FiltersPanel();
      case EditorTool.crop:
        return const CropPanel();
      case EditorTool.text:
        return TextPanel(onOpenTextDialog: _openEditTextDialog);
      case EditorTool.stickers:
        return const StickersShapesPanel(initialShapesMode: false);
      case EditorTool.shapes:
        return const StickersShapesPanel(initialShapesMode: true);
      case EditorTool.draw:
        return const DrawPanel();
      case EditorTool.background:
        return const BackgroundPanel();
      case EditorTool.layers:
        return const LayersPanel();
      case EditorTool.effects:
        return const EffectsPanel();
      case EditorTool.templates:
        return const TemplatesPickerPanel();
      case EditorTool.none:
        return const SizedBox.shrink();
    }
  }
}
