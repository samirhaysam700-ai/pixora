import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/constants/canvas_presets.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/app_share_service.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/image_helper.dart';
import '../../shared/widgets/update_notice_widgets.dart';
import '../auth/widgets/account_cloud_widgets.dart';
import '../collage/widgets/size_and_collage_sheet.dart';
import '../editor/providers/editor_provider.dart';
import '../editor/screens/cutout_studio_screen.dart';
import '../editor/screens/editor_screen.dart';
import '../editor/screens/photo_enhancer_studio_screen.dart';
import '../pdf/screens/pdf_reader_screen.dart';
import '../projects/models/project_model.dart';
import '../projects/providers/projects_provider.dart';
import '../projects/services/project_share_service.dart';
import '../projects/widgets/share_collaborate_sheet.dart';
import '../tools/screens/file_converter_screen.dart';
import '../tools/screens/id_card_scanner_screen.dart';
import '../tools/screens/pdf_tools_screen.dart';

/// Signature Royal-Violet Home Studio for warda editor:
/// - Soft floral lavender wash + bold "خلينا نشوف ابداعك" greeting
/// - REAL working live search across all canvas sizes (A4, YouTube, IG, Story, cm...) AND saved projects
/// - "متابعة التصميم" recent projects with real thumbnails
/// - "بدء التصميم" quick format tiles + exact 300 DPI print/social catalog
class HomeScreen extends ConsumerStatefulWidget {
  final VoidCallback onOpenProjectsTab;

  const HomeScreen({
    super.key,
    required this.onOpenProjectsTab,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Automatic silent background check + sync any in-progress/completed background update download
    Future.microtask(() async {
      if (!mounted) return;
      final upd = ref.read(appUpdateProvider.notifier);
      await upd.checkForUpdates();
      if (mounted) {
        await upd.syncBackgroundDownload();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      ref.read(appUpdateProvider.notifier).syncBackgroundDownload();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhotoAndEnhanceHd() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      final enhancedPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PhotoEnhancerStudioScreen(imagePath: picked.path),
        ),
      );
      if (enhancedPath == null || !mounted) return;
      final dim = await ImageHelper.readImageDimensions(enhancedPath);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: enhancedPath,
            fullResPath: enhancedPath,
            name: 'HD Enhanced',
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
          SnackBar(content: Text('Could not open photo: $e')),
        );
      }
    }
  }

  Future<void> _pickPhotoAndRemoveBg() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      final savedCutoutPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => CutoutStudioScreen(imagePath: picked.path),
        ),
      );
      if (savedCutoutPath == null || !mounted) return;
      final dim = await ImageHelper.readImageDimensions(savedCutoutPath);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: savedCutoutPath,
            fullResPath: savedCutoutPath,
            name: 'Cutout Edit',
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
          SnackBar(content: Text('Could not open photo: $e')),
        );
      }
    }
  }

  Future<void> _pickAndEditPhoto() async {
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SizeAndCollageSheet(collageMode: collageMode),
    );
  }

  void _openPresetCanvas(CanvasPreset preset, bool isAr) {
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

  /// Rich bilingual search matcher for presets (matches A4, YouTube, IG, Story, cm, px, Arabic & English terms).
  bool _matchesPreset(CanvasPreset p, String q) {
    final hay = <String>[
      p.id,
      p.nameAr,
      p.nameEn,
      p.cmLabel ?? '',
      '${p.width}x${p.height}',
      '${p.width}×${p.height}',
      if (p.id == 'a4') 'a4 ورق مستند طباعة print cv سيرة ذاتية 21 29.7',
      if (p.id == 'a5') 'a5 ورق مطوية فلاير flyer 14.8 21',
      if (p.id == 'a3') 'a3 بوستر لوحة poster 29.7 42',
      if (p.id == 'ig_post' || p.id == 'ig_portrait')
        'انستا انستغرام انستقرام instagram ig post منشور مربع',
      if (p.id == 'story') 'ستوري ريلز تيك توك story reels tiktok 9:16',
      if (p.id == 'yt_thumb') 'يوتيوب youtube thumbnail غلاف فيديو hd 16:9',
      if (p.id == 'fb_cover') 'فيس فيسبوك facebook cover غلاف',
      if (p.id == 'photo_10x15') '10x15 10×15 صورة فوتو طباعة 10 15',
      if (p.id == 'square_5x5') '5x5 5×5 مربع لوجو شعار logo',
      if (p.id == 'card_9x5') 'كارت بطاقة عمل business card 9x5 9×5',
      if (p.id == 'logo') 'شعار لوجو logo',
    ].join(' ').toLowerCase();

    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    return tokens.every(hay.contains);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final projects = ref.watch(projectsProvider);
    final updateState = ref.watch(appUpdateProvider);

    // Pop up the in-app Update Notification Dialog once automatically when a new release arrives!
    ref.listen<AppUpdateState>(appUpdateProvider, (prev, next) {
      final info = next.availableUpdate;
      if (info != null && next.autoDialogShownForVersion != info.versionName) {
        ref.read(appUpdateProvider.notifier).markAutoDialogShown(info.versionName);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            showAppUpdateDialog(context, ref);
          }
        });
      }
    });
    final q = _search.trim().toLowerCase();
    final isSearching = q.isNotEmpty;

    final matchingPresets = isSearching
        ? CanvasPresets.all.where((p) => _matchesPreset(p, q)).toList()
        : const <CanvasPreset>[];

    final matchingProjects = isSearching
        ? projects.where((p) {
            final hay = '${p.name} ${p.canvasWidth}x${p.canvasHeight} ${p.canvasWidth}×${p.canvasHeight}'
                .toLowerCase();
            return hay.contains(q);
          }).toList()
        : const <ProjectModel>[];

    final bool matchesCollageQuery = isSearching &&
        ('كولاج شبكات صور collage grid'.contains(q) || q.contains('كولاج'));

    // Quick colorful format tiles (Royal Violet & rich jewel tones — distinct from Canva!)
    final startTiles = [
      (
        s.isAr ? 'مستند A4' : 'A4 Doc',
        '21×29.7 cm',
        Icons.description_outlined,
        const [Color(0xFF6D28D9), Color(0xFF9333EA)],
        () => _openPresetCanvas(CanvasPresets.all[0], s.isAr),
      ),
      (
        s.collage,
        s.isAr ? 'شبكات صور' : 'Photo Grid',
        Icons.grid_view_rounded,
        const [Color(0xFF9333EA), Color(0xFFC026D3)],
        () => _openSizeSheet(collageMode: true),
      ),
      (
        s.isAr ? 'إزالة خلفية' : 'Remove BG',
        s.isAr ? 'ذكاء AI' : 'AI Cutout',
        Icons.auto_fix_high_rounded,
        const [Color(0xFFEC4899), Color(0xFF7C3AED)],
        _pickPhotoAndRemoveBg,
      ),
      (
        s.isAr ? 'تحسين الجودة' : 'HD Upscale',
        s.isAr ? 'رفع 4× AI' : '4× AI HD',
        Icons.hd_rounded,
        const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
        _pickPhotoAndEnhanceHd,
      ),
      (
        s.isAr ? 'قارئ PDF' : 'PDF Reader',
        s.isAr ? 'فتح وتعديل' : 'Read & Edit',
        Icons.picture_as_pdf_rounded,
        const [Color(0xFFDC2626), Color(0xFFEC4899)],
        () => PdfReaderScreen.pickAndOpenPdf(context),
      ),
      (
        s.isAr ? 'ماسح وكروت 4×6' : 'Scan • ID • 4×6',
        s.isAr ? 'مستندات • كروت • 4×6' : 'Docs • Cards • 4×6',
        Icons.document_scanner_rounded,
        const [Color(0xFF2563EB), Color(0xFF7C3AED)],
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const IdCardScannerScreen()),
        ),
      ),
      (
        s.isAr ? 'أدوات PDF' : 'PDF Tools',
        s.isAr ? 'إنشاء • دمج • ضغط' : 'Create • Edit',
        Icons.picture_as_pdf_outlined,
        const [Color(0xFFE11D48), Color(0xFFF97316)],
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PdfToolsScreen()),
        ),
      ),
      (
        s.isAr ? 'محوّل الصيغ' : 'Converter',
        'IMG • DOCX • ZIP',
        Icons.transform_rounded,
        const [Color(0xFF059669), Color(0xFF0D9488)],
        () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const FileConverterScreen()),
        ),
      ),
      (
        s.isAr ? 'استيراد مشروع' : 'Import .warda',
        '.warda',
        Icons.folder_zip_outlined,
        const [Color(0xFF0D9488), Color(0xFF2563EB)],
        () => ProjectShareService.pickAndImportWardaFile(context, ref),
      ),
      (
        s.editPhoto,
        s.isAr ? 'من المعرض' : 'From Gallery',
        Icons.photo_library_outlined,
        const [Color(0xFF7C3AED), Color(0xFFEC4899)],
        _pickAndEditPhoto,
      ),
      (
        s.blankCanvas,
        s.isAr ? 'بالسنتي (سم)' : 'cm / px',
        Icons.aspect_ratio_rounded,
        const [Color(0xFF5B21B6), Color(0xFF7C3AED)],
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
        const [Color(0xFFE11D48), Color(0xFF9333EA)],
        () => _openPresetCanvas(CanvasPresets.all[3], s.isAr),
      ),
      (
        s.isAr ? 'صورة 10×15' : '10×15 cm',
        '10×15 cm',
        Icons.photo_size_select_actual_outlined,
        const [Color(0xFF10B981), Color(0xFF059669)],
        () => _openPresetCanvas(CanvasPresets.all[4], s.isAr),
      ),
      (
        s.isAr ? 'مربع 5×5' : '5×5 cm',
        '5×5 cm',
        Icons.crop_square_rounded,
        const [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
        () => _openPresetCanvas(CanvasPresets.all[5], s.isAr),
      ),
      (
        s.isAr ? 'ورق A5' : 'A5 Flyer',
        '14.8×21 cm',
        Icons.article_outlined,
        const [Color(0xFFA855F7), Color(0xFF7C3AED)],
        () => _openPresetCanvas(CanvasPresets.all[6], s.isAr),
      ),
      (
        s.isAr ? 'بوستر A3' : 'A3 Poster',
        '29.7×42 cm',
        Icons.crop_portrait_rounded,
        const [Color(0xFFF97316), Color(0xFFE11D48)],
        () => _openPresetCanvas(CanvasPresets.all[7], s.isAr),
      ),
      (
        s.isAr ? 'يوتيوب HD' : 'YouTube',
        '1920×1080',
        Icons.play_circle_outline_rounded,
        const [Color(0xFFDC2626), Color(0xFFF97316)],
        () => _openPresetCanvas(CanvasPresets.all[9], s.isAr),
      ),
      (
        s.isAr ? 'كارت 9×5' : 'Card 9×5',
        '9×5 cm',
        Icons.badge_outlined,
        const [Color(0xFF7E22CE), Color(0xFFA855F7)],
        () => _openPresetCanvas(CanvasPresets.all[10], s.isAr),
      ),
    ];

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          // ---- ROYAL VIOLET LAVENDER HEADER + REAL SEARCH BAR ----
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
                      Row(
                        children: [
                          Text(
                            s.appName,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w900,
                              color: AppColors.primaryViolet,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const Spacer(),
                          if (updateState.hasUpdate)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 4),
                              child: GestureDetector(
                                onTap: () {
                                  showAppUpdateDialog(context, ref);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    gradient: AppColors.primaryGradient,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.system_update_rounded,
                                        size: 14,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'v${updateState.availableUpdate!.versionName}',
                                        textDirection: TextDirection.ltr,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          IconButton(
                            tooltip: s.isAr ? 'شارك التطبيق' : 'Share App',
                            onPressed: () =>
                                AppShareService.showShareAppSheet(context),
                            icon: Icon(
                              Icons.share_outlined,
                              size: 20,
                              color: AppColors.textPrimary(isDark),
                            ),
                          ),
                          IconButton(
                            onPressed: () {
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
                          const SizedBox(width: 4),
                          const HomeAccountAvatarButton(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.isAr ? 'خلينا نشوف ابداعك' : "Let's see your creativity",
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                          color: isDark ? Colors.white : const Color(0xFF5B21B6),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.cardSurface(isDark),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isSearching
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(isDark),
                            width: isSearching ? 1.5 : 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: isDark ? 0.14 : 0.08),
                              blurRadius: 16,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (v) => setState(() => _search = v),
                          decoration: InputDecoration(
                            hintText: s.isAr
                                ? 'ابحث عن مقاس (A4، يوتيوب...) أو اسم مشروع'
                                : 'Search sizes (A4, YouTube...) or projects',
                            hintStyle: TextStyle(
                              color: AppColors.textMuted(isDark),
                              fontSize: 13.5,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: AppColors.primaryViolet,
                            ),
                            suffixIcon: isSearching
                                ? IconButton(
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 20,
                                      color: AppColors.textMuted(isDark),
                                    ),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _search = '');
                                    },
                                  )
                                : null,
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

          // ---- AUTOMATIC GITHUB UPDATE NOTIFICATION BANNER ----
          const SliverToBoxAdapter(child: UpdateBannerCard()),

          // ---- LIVE COLLABORATION INVITES BANNER ----
          const SliverToBoxAdapter(child: CollaborationInvitesBanner()),

          // ---- LIVE REAL SEARCH RESULTS VIEW ----
          if (isSearching) ...[
            if (matchingProjects.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Text(
                    s.isAr
                        ? 'مشاريعك (${matchingProjects.length})'
                        : 'Your Projects (${matchingProjects.length})',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryViolet,
                        ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.separated(
                  itemCount: matchingProjects.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final p = matchingProjects[idx];
                    return _searchProjectTile(p, isDark);
                  },
                ),
              ),
            ],

            if (matchingPresets.isNotEmpty || matchesCollageQuery) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    s.isAr ? 'مقاسات وتصاميم مطابقة' : 'Matching Canvas Sizes',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryViolet,
                        ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
                sliver: SliverList.separated(
                  itemCount:
                      matchingPresets.length + (matchesCollageQuery ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    if (matchesCollageQuery && idx == 0) {
                      return _searchActionTile(
                        title: s.collage,
                        subtitle: s.isAr
                            ? 'إنشاء شبكة صور بمقاسك المفضل'
                            : 'Create a photo grid in any size',
                        icon: Icons.grid_view_rounded,
                        isDark: isDark,
                        onTap: () => _openSizeSheet(collageMode: true),
                      );
                    }
                    final preset =
                        matchingPresets[idx - (matchesCollageQuery ? 1 : 0)];
                    return _searchPresetTile(preset, s.isAr, isDark);
                  },
                ),
              ),
            ],

            if (matchingProjects.isEmpty &&
                matchingPresets.isEmpty &&
                !matchesCollageQuery)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 34, 24, 100),
                  child: Column(
                    children: [
                      Icon(
                        Icons.search_off_rounded,
                        size: 48,
                        color: AppColors.textMuted(isDark).withValues(alpha: 0.45),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.isAr
                            ? 'لا توجد نتائج مطابقة لـ "$_search"'
                            : 'No results for "$_search"',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => _openSizeSheet(collageMode: false),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryViolet,
                        ),
                        icon: const Icon(Icons.aspect_ratio_rounded, size: 18),
                        label: Text(
                          s.isAr ? 'إنشاء مقاس مخصص' : 'Create Custom Size',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ] else ...[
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
                          openProjectWithCloudHydration(context, ref, p);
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
                                              if (val == 'share_project') {
                                                showShareCollaborateSheet(
                                                    context, ref, p);
                                              } else if (val == 'rename') {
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
                                                value: 'share_project',
                                                child: Row(
                                                  children: [
                                                    const Icon(
                                                      Icons.share_rounded,
                                                      size: 16,
                                                      color: AppColors
                                                          .primaryViolet,
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Text(
                                                      s.isAr
                                                          ? 'مشاركة وتعاون 👥'
                                                          : 'Share & Collaborate',
                                                    ),
                                                  ],
                                                ),
                                              ),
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

            // ---- START DESIGNING (2-ROW COLORFUL FORMAT GRID) ----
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
                                  color: tile.$4.first.withValues(alpha: 0.24),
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

            // ---- ALL EXACT PRINT & SOCIAL SIZES (300 DPI) ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                child: Row(
                  children: [
                    Text(
                      s.isAr ? 'مقاسات الطباعة والسوشيال' : 'Print & Social Sizes',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => _openSizeSheet(collageMode: false),
                      child: Text(s.isAr ? 'مقاس مخصص' : 'Custom'),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
              sliver: SliverList.separated(
                itemCount: CanvasPresets.all.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, idx) =>
                    _searchPresetTile(CanvasPresets.all[idx], s.isAr, isDark),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _searchPresetTile(CanvasPreset preset, bool isAr, bool isDark) {
    final dimSubtitle =
        '${preset.cmText(isAr)}  •  ${preset.width}×${preset.height} px';
    return GestureDetector(
      onTap: () => _openPresetCanvas(preset, isAr),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.primaryViolet.withValues(alpha: isDark ? 0.22 : 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(preset.icon, color: AppColors.primaryViolet, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.label(isAr),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dimSubtitle,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: AppColors.textMuted(isDark),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchActionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: AppColors.textMuted(isDark),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchProjectTile(ProjectModel p, bool isDark) {
    return GestureDetector(
      onTap: () {
        openProjectWithCloudHydration(context, ref, p);
      },
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(10),
              ),
              clipBehavior: Clip.antiAlias,
              child: p.thumbnailPath != null && File(p.thumbnailPath!).existsSync()
                  ? Image.file(
                      File(p.thumbnailPath!),
                      fit: BoxFit.cover,
                    )
                  : Icon(
                      Icons.design_services_outlined,
                      color: AppColors.primaryViolet,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                  Text(
                    CanvasPresets.formatCm(
                      p.canvasWidth,
                      p.canvasHeight,
                      AppStrings.of(context).isAr,
                    ),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: AppColors.textMuted(isDark),
            ),
          ],
        ),
      ),
    );
  }
}
