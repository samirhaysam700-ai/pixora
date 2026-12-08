import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/constants/canvas_presets.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/utils/image_helper.dart';
import '../../shared/widgets/glass_panel.dart';
import '../collage/screens/collage_screen.dart';
import '../editor/providers/editor_provider.dart';
import '../editor/screens/editor_screen.dart';
import '../projects/models/project_model.dart';
import '../projects/providers/projects_provider.dart';
import '../templates/data/sample_templates.dart';
import '../templates/screens/templates_screen.dart';

class HomeScreen extends ConsumerWidget {
  final VoidCallback onOpenTemplatesTab;
  final VoidCallback onOpenProjectsTab;

  const HomeScreen({
    super.key,
    required this.onOpenTemplatesTab,
    required this.onOpenProjectsTab,
  });

  Future<void> _pickAndEditPhoto(BuildContext context, WidgetRef ref) async {
    HapticFeedback.lightImpact();
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final preview = await ImageHelper.createPreviewCopy(picked.path);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: preview,
            fullResPath: picked.path,
            name: 'Photo Edit',
          );
      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open gallery: $e')),
        );
      }
    }
  }

  void _openBlankCanvas(
    BuildContext context,
    WidgetRef ref, {
    int width = 1080,
    int height = 1080,
    String name = 'Blank Canvas',
  }) {
    HapticFeedback.lightImpact();
    ref.read(editorProvider.notifier).startBlank(
          name: name,
          width: width,
          height: height,
        );
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  void _showProDialog(BuildContext context) {
    final s = AppStrings.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.workspace_premium_rounded, color: AppColors.proGold),
            const SizedBox(width: 8),
            Text(s.upgradePro),
          ],
        ),
        content: Text(s.proBenefits),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.done),
          ),
        ],
      ),
    );
  }

  Future<void> _renameProject(
    BuildContext context,
    WidgetRef ref,
    ProjectModel p,
  ) async {
    final s = AppStrings.of(context);
    final ctrl = TextEditingController(text: p.name);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.rename),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (next != null && next.trim().isNotEmpty) {
      await ref.read(projectsProvider.notifier).rename(p.id, next.trim());
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final projects = ref.watch(projectsProvider);
    final trending = SampleTemplates.all.take(8).toList();

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ---- TOP BAR ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        shape: BoxShape.circle,
                        boxShadow: AppColors.primaryGlow(opacity: 0.35, blur: 14),
                      ),
                      child: const Icon(Icons.person_rounded, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.greeting,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            s.greetingSub,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        _showProDialog(context);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          gradient: AppColors.proGradient,
                          borderRadius: BorderRadius.circular(AppSpacing.pillRadius),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.proGold.withValues(alpha: 0.35),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.workspace_premium_rounded,
                              size: 16,
                              color: Colors.black,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              s.pro,
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ---- LARGE GRADIENT CREATE NEW CARD ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: AppColors.primaryGlow(opacity: 0.4, blur: 26),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.createNew,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.createNewSub,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.86),
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          _createAction(
                            Icons.photo_library_outlined,
                            s.editPhoto,
                            () => _pickAndEditPhoto(context, ref),
                          ),
                          const SizedBox(width: 8),
                          _createAction(
                            Icons.crop_free_rounded,
                            s.blankCanvas,
                            () => _openBlankCanvas(context, ref),
                          ),
                          const SizedBox(width: 8),
                          _createAction(
                            Icons.grid_view_rounded,
                            s.collage,
                            () {
                              HapticFeedback.lightImpact();
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => const CollageScreen()),
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                          _createAction(
                            Icons.dashboard_customize_outlined,
                            s.template,
                            onOpenTemplatesTab,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ---- CATEGORY FORMAT CHIPS ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
                child: Text(
                  s.categories,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  scrollDirection: Axis.horizontal,
                  itemCount: CanvasPresets.all.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final preset = CanvasPresets.all[idx];
                    return GestureDetector(
                      onTap: () => _openBlankCanvas(
                        context,
                        ref,
                        width: preset.width,
                        height: preset.height,
                        name: preset.label(s.isAr),
                      ),
                      child: GlassPanel(
                        borderRadius: 99,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(preset.icon, size: 17, color: preset.accent),
                            const SizedBox(width: 7),
                            Text(
                              preset.label(s.isAr),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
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

            // ---- RECENT PROJECTS ----
            if (projects.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                  child: Row(
                    children: [
                      Text(
                        s.recentProjects,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: onOpenProjectsTab,
                        child: Text(s.seeAll),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 158,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    scrollDirection: Axis.horizontal,
                    itemCount: projects.take(10).length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (_, idx) {
                      final p = projects[idx];
                      return GestureDetector(
                        onTap: () {
                          ref.read(editorProvider.notifier).openProject(p);
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const EditorScreen()),
                          );
                        },
                        child: Container(
                          width: 132,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                            border: Border.all(
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(p.accentColor),
                                        AppColors.primaryViolet.withValues(alpha: 0.75),
                                      ],
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      '${p.canvasWidth}×${p.canvasHeight}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        p.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    PopupMenuButton<String>(
                                      iconSize: 17,
                                      padding: EdgeInsets.zero,
                                      onSelected: (val) {
                                        if (val == 'rename') {
                                          _renameProject(context, ref, p);
                                        } else if (val == 'dup') {
                                          ref.read(projectsProvider.notifier).duplicate(p.id);
                                        } else if (val == 'del') {
                                          ref.read(projectsProvider.notifier).delete(p.id);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(value: 'rename', child: Text(s.rename)),
                                        PopupMenuItem(value: 'dup', child: Text(s.duplicate)),
                                        PopupMenuItem(
                                          value: 'del',
                                          child: Text(
                                            s.delete,
                                            style: const TextStyle(color: AppColors.danger),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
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

            // ---- TRENDING TEMPLATES MASONRY GRID ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
                child: Row(
                  children: [
                    Text(
                      s.trendingTemplates,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: onOpenTemplatesTab,
                      child: Text(s.seeAll),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 115),
              sliver: SliverMasonryGrid.count(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childCount: trending.length,
                itemBuilder: (_, idx) {
                  final tpl = trending[idx];
                  return TemplatePreviewCard(
                    template: tpl,
                    isAr: s.isAr,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      ref
                          .read(editorProvider.notifier)
                          .startFromTemplate(tpl, isAr: s.isAr);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const EditorScreen()),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _createAction(IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
          ),
          child: Column(
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
