import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/constants/canvas_presets.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/image_helper.dart';
import '../../core/theme/app_theme.dart';
import '../collage/widgets/size_and_collage_sheet.dart';
import '../editor/providers/editor_provider.dart';
import '../editor/screens/editor_screen.dart';
import '../projects/models/project_model.dart';
import '../projects/providers/projects_provider.dart';
import '../templates/data/sample_templates.dart';
import '../templates/screens/templates_screen.dart';

/// Clean, serene, Canva-inspired Home Studio screen:
/// - Soft airy mint-to-lavender header wash
/// - Centered greeting + clean pill search bar
/// - "متابعة التصميم" horizontal recent design cards with real thumbnails
/// - "بدء التصميم" iconic colorful 2-row format tiles (A4 300 DPI, IG, Collage, Photo, Custom Size...)
/// - Clean Templates discovery section
class HomeScreen extends ConsumerStatefulWidget {
  final VoidCallback onOpenTemplatesTab;
  final VoidCallback onOpenProjectsTab;

  const HomeScreen({
    super.key,
    required this.onOpenTemplatesTab,
    required this.onOpenProjectsTab,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _search = '';

  Future<void> _pickAndEditPhoto() async {
    HapticFeedback.lightImpact();
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked == null) return;
      final dim = await ImageHelper.readImageDimensions(picked.path);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: picked.path,
            fullResPath: picked.path,
            name: 'Photo Edit',
            width: dim.width,
            height: dim.height,
          );
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open gallery: $e')),
        );
      }
    }
  }

  void _openSizeSheet({required bool collageMode}) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SizeAndCollageSheet(collageMode: collageMode),
    );
  }

  void _openPresetCanvas(CanvasPreset preset, bool isAr) {
    HapticFeedback.lightImpact();
    ref.read(editorProvider.notifier).startBlank(
          name: preset.label(isAr),
          width: preset.width,
          height: preset.height,
        );
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  Future<void> _renameProject(ProjectModel p) async {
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
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final projects = ref.watch(projectsProvider);
    final q = _search.trim().toLowerCase();

    final filteredTemplates = SampleTemplates.all
        .where((t) =>
            q.isEmpty ||
            t.titleAr.toLowerCase().contains(q) ||
            t.titleEn.toLowerCase().contains(q))
        .take(8)
        .toList();

    // Quick colorful Canva-style format tiles
    final startTiles = [
      (
        s.isAr ? 'مستند A4' : 'A4 Doc',
        '21×29.7 cm',
        Icons.description_outlined,
        const [Color(0xFF3B82F6), Color(0xFF7D2AE8)],
        () => _openPresetCanvas(CanvasPresets.all[0], s.isAr),
      ),
      (
        s.collage,
        s.isAr ? 'شبكات صور' : 'Photo Grid',
        Icons.grid_view_rounded,
        const [Color(0xFF00C4CC), Color(0xFF5E2BFF)],
        () => _openSizeSheet(collageMode: true),
      ),
      (
        s.editPhoto,
        s.isAr ? 'من المعرض' : 'From Gallery',
        Icons.photo_library_outlined,
        const [Color(0xFF8B5CF6), Color(0xFFEC4899)],
        _pickAndEditPhoto,
      ),
      (
        s.blankCanvas,
        'px / cm',
        Icons.aspect_ratio_rounded,
        const [Color(0xFF6366F1), Color(0xFF0EA5E9)],
        () => _openSizeSheet(collageMode: false),
      ),
      (
        s.isAr ? 'منشور IG' : 'IG Post',
        '1080×1080',
        Icons.photo_camera_outlined,
        const [Color(0xFFF58529), Color(0xFFDD2A7B)],
        () => _openPresetCanvas(CanvasPresets.all[1], s.isAr),
      ),
      (
        s.isAr ? 'ستوري' : 'Story',
        '1080×1920',
        Icons.amp_stories_rounded,
        const [Color(0xFFFF4D6D), Color(0xFFFF758F)],
        () => _openPresetCanvas(CanvasPresets.all[3], s.isAr),
      ),
      (
        s.isAr ? 'صورة 10×15' : '10×15 cm',
        '300 DPI',
        Icons.photo_size_select_actual_outlined,
        const [Color(0xFF00C4CC), Color(0xFF10B981)],
        () => _openPresetCanvas(CanvasPresets.all[4], s.isAr),
      ),
      (
        s.isAr ? 'مربع 5×5' : '5×5 cm',
        '300 DPI',
        Icons.crop_square_rounded,
        const [Color(0xFF10B981), Color(0xFF06B6D4)],
        () => _openPresetCanvas(CanvasPresets.all[5], s.isAr),
      ),
      (
        s.isAr ? 'ورق A5' : 'A5 Flyer',
        '14.8×21 cm',
        Icons.article_outlined,
        const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
        () => _openPresetCanvas(CanvasPresets.all[6], s.isAr),
      ),
      (
        s.isAr ? 'بوستر A3' : 'A3 Poster',
        '29.7×42 cm',
        Icons.crop_portrait_rounded,
        const [Color(0xFFF97316), Color(0xFFEF4444)],
        () => _openPresetCanvas(CanvasPresets.all[7], s.isAr),
      ),
      (
        s.isAr ? 'يوتيوب HD' : 'YouTube',
        '1920×1080',
        Icons.play_circle_outline_rounded,
        const [Color(0xFFEF4444), Color(0xFFF97316)],
        () => _openPresetCanvas(CanvasPresets.all[9], s.isAr),
      ),
      (
        s.isAr ? 'كارت 9×5' : 'Card 9×5',
        '9×5 cm',
        Icons.badge_outlined,
        const [Color(0xFF7D2AE8), Color(0xFF3B82F6)],
        () => _openPresetCanvas(CanvasPresets.all[10], s.isAr),
      ),
    ];

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          // ---- SERENE CANVA-STYLE PASTEL HEADER + SEARCH ----
          SliverToBoxAdapter(
            child: Container(
              decoration: BoxDecoration(
                gradient: isDark
                    ? AppColors.homePastelWashDark
                    : AppColors.homePastelWashLight,
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
                  child: Column(
                    children: [
                      // Subtle top row: Brand + Theme switch
                      Row(
                        children: [
                          Text(
                            s.appName,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: AppColors.primaryViolet,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              ref.read(appSettingsProvider.notifier).toggleTheme();
                            },
                            icon: Icon(
                              isDark
                                  ? Icons.light_mode_outlined
                                  : Icons.dark_mode_outlined,
                              size: 21,
                              color: AppColors.textPrimary(isDark),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // Iconic centered Canva-style headline
                      Text(
                        s.isAr ? 'ماذا ستبتكر اليوم؟' : 'What will you design today?',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                          color: isDark ? Colors.white : const Color(0xFF4A25D1),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Clean elevated pill search bar
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.cardSurface(isDark),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: AppColors.borderSubtle(isDark),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
                              blurRadius: 16,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: TextField(
                          onChanged: (v) => setState(() => _search = v),
                          decoration: InputDecoration(
                            hintText: s.isAr
                                ? 'ما الذي ترغب في إنشائه؟'
                                : 'Search templates or designs...',
                            hintStyle: TextStyle(
                              color: AppColors.textMuted(isDark),
                              fontSize: 14,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: AppColors.textPrimary(isDark),
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ---- CONTINUE DESIGNING (RECENT PROJECTS WITH REAL THUMBNAILS) ----
          if (projects.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Row(
                  children: [
                    Text(
                      s.isAr ? 'متابعة التصميم' : 'Continue Designing',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: widget.onOpenProjectsTab,
                      child: Text(s.seeAll),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 186,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: projects.take(10).length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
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
                      child: SizedBox(
                        width: 144,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.chipFill(isDark),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: AppColors.borderSubtle(isDark),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (p.thumbnailPath != null &&
                                        File(p.thumbnailPath!).existsSync())
                                      Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(10),
                                          child: Image.file(
                                            File(p.thumbnailPath!),
                                            key: ValueKey(
                                                '${p.id}_${p.updatedAt.millisecondsSinceEpoch}'),
                                            fit: BoxFit.contain,
                                          ),
                                        ),
                                      )
                                    else
                                      Center(
                                        child: Text(
                                          '${p.canvasWidth}×${p.canvasHeight}',
                                          textDirection: TextDirection.ltr,
                                          style: TextStyle(
                                            color: AppColors.textMuted(isDark),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    // Canva-style floating white 3-dot pill button
                                    Positioned(
                                      top: 8,
                                      left: 8,
                                      child: Container(
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: AppColors.cardSurface(isDark)
                                              .withValues(alpha: 0.92),
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(alpha: 0.10),
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                        child: PopupMenuButton<String>(
                                          icon: Icon(
                                            Icons.more_horiz_rounded,
                                            size: 18,
                                            color: AppColors.textPrimary(isDark),
                                          ),
                                          padding: EdgeInsets.zero,
                                          onSelected: (val) {
                                            if (val == 'rename') {
                                              _renameProject(p);
                                            } else if (val == 'dup') {
                                              ref
                                                  .read(projectsProvider.notifier)
                                                  .duplicate(p.id);
                                            } else if (val == 'del') {
                                              ref
                                                  .read(projectsProvider.notifier)
                                                  .delete(p.id);
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                                value: 'rename', child: Text(s.rename)),
                                            PopupMenuItem(
                                                value: 'dup', child: Text(s.duplicate)),
                                            PopupMenuItem(
                                              value: 'del',
                                              child: Text(
                                                s.delete,
                                                style: const TextStyle(
                                                    color: AppColors.danger),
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
                            const SizedBox(height: 6),
                            Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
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
          ],

          // ---- START DESIGNING (2-ROW COLORFUL CANVA FORMAT GRID) ----
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Text(
                s.isAr ? 'بدء التصميم' : 'Start Designing',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 214,
              child: GridView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.05,
                ),
                itemCount: startTiles.length,
                itemBuilder: (_, idx) {
                  final tile = startTiles[idx];
                  return GestureDetector(
                    onTap: tile.$5,
                    child: Column(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: tile.$4,
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: tile.$4.first.withValues(alpha: 0.25),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(tile.$3, color: Colors.white, size: 28),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tile.$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          tile.$2,
                          maxLines: 1,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontSize: 9.5,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),

          // ---- READY TEMPLATES ----
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
              child: Row(
                children: [
                  Text(
                    s.trendingTemplates,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: widget.onOpenTemplatesTab,
                    child: Text(s.seeAll),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
            sliver: SliverMasonryGrid.count(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childCount: filteredTemplates.length,
              itemBuilder: (_, idx) {
                final tpl = filteredTemplates[idx];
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
    );
  }
}
