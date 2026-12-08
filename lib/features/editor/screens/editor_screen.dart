import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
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
      ref
          .read(editorProvider.notifier)
          .addImageLayer(picked.path, fullResPath: picked.path);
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

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    // 15 REAL, production-grade design tools (zero fake/placeholder items!)
    final tools = [
      (EditorTool.canvasSize, s.toolCanvasSize, Icons.aspect_ratio_rounded),
      (EditorTool.collage, s.toolCollage, Icons.grid_view_rounded),
      (EditorTool.innerCrop, s.toolInnerCrop, Icons.crop_rounded),
      (EditorTool.text, s.toolText, Icons.title_rounded),
      (EditorTool.background, s.toolBackground, Icons.wallpaper_rounded),
      (EditorTool.adjust, s.toolAdjust, Icons.tune_rounded),
      (EditorTool.filters, s.toolFilters, Icons.auto_awesome_rounded),
      (EditorTool.align, s.toolAlign, Icons.align_horizontal_center_rounded),
      (EditorTool.shapes, s.toolShapes, Icons.category_outlined),
      (EditorTool.stickers, s.toolStickers, Icons.emoji_emotions_outlined),
      (EditorTool.draw, s.toolDraw, Icons.brush_rounded),
      (EditorTool.crop, s.toolCrop, Icons.crop_rotate_rounded),
      (EditorTool.layers, s.toolLayers, Icons.layers_outlined),
      (EditorTool.effects, s.toolEffects, Icons.blur_on_rounded),
      (EditorTool.templates, s.toolTemplates, Icons.dashboard_customize_outlined),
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
                    // Clickable live design dimensions badge (tap to resize design anytime!)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        notifier.setTool(EditorTool.canvasSize);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: state.activeTool == EditorTool.canvasSize
                              ? AppColors.primaryViolet.withValues(alpha: 0.35)
                              : Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: state.activeTool == EditorTool.canvasSize
                                ? AppColors.secondaryTeal
                                : Colors.white12,
                          ),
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
                      tooltip: s.toolBackground,
                      icon: Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(
                          color: Color(state.background.solidColor),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: state.activeTool == EditorTool.background
                                ? AppColors.secondaryTeal
                                : Colors.white70,
                            width: 2,
                          ),
                        ),
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        notifier.setTool(EditorTool.background);
                      },
                    ),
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
                      tooltip: s.toolAddPhoto,
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 19),
                      onPressed: _addPhotoOverlay,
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

              // ---- LEVEL 2 CONTEXTUAL GLASS OPTIONS SHEET ----
              AnimatedSize(
                duration: AppSpacing.normalAnim,
                curve: Curves.easeOutCubic,
                child: state.activeTool == EditorTool.none
                    ? const SizedBox.shrink()
                    : GlassPanel(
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
                                  onTap: notifier.closeTool,
                                  child: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 22,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            _buildToolPanel(state.activeTool),
                          ],
                        ),
                      ),
              ),

              // ---- LEVEL 1 SCROLLABLE MAIN TOOLBAR (15 REAL TOOLS) ----
              GlassPanel(
                margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                borderRadius: 22,
                child: SizedBox(
                  height: 58,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tools.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 4),
                    itemBuilder: (_, idx) {
                      final t = tools[idx];
                      final active = state.activeTool == t.$1;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          notifier.setTool(t.$1);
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
                                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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
