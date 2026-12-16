import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/image_helper.dart';
import '../../ai_agent/agent/agent_controller.dart';
import '../../ai_agent/settings/ai_settings_screen.dart';
import '../../ai_agent/tools/tool_registry.dart';
import '../../ai_agent/ui/ai_copilot_fab.dart';
import '../../ai_agent/ui/ai_copilot_sheet.dart';
import '../../ai_agent/ui/ai_floating_confirmation_banner.dart';
import '../../auth/providers/auth_provider.dart';
import '../../pinterest/widgets/pinterest_search_view.dart';
import '../../projects/models/project_model.dart';
import '../../projects/services/collaboration_service.dart';
import '../../projects/widgets/share_collaborate_sheet.dart';
import '../../tools/screens/image_ocr_screen.dart';
import '../../tools/screens/pdf_tools_screen.dart';
import '../../tools/screens/qr_generator_screen.dart';
import '../models/background_state.dart';
import '../models/editor_layer.dart';
import '../models/editor_state.dart';
import '../providers/editor_provider.dart';
import '../services/export_service.dart';
import '../services/google_fonts_library_service.dart';
import '../widgets/editor_canvas.dart';
import '../widgets/export_sheet.dart';
import '../widgets/pages_overview_sheet.dart';
import '../widgets/panels/adjust_panel.dart';
import '../widgets/panels/align_panel.dart';
import '../widgets/panels/background_panel.dart';
import '../widgets/panels/canvas_size_panel.dart';
import '../widgets/panels/collage_panel.dart';
import '../widgets/panels/contextual_properties_panel.dart';
import '../widgets/panels/crop_panel.dart';
import '../widgets/panels/draw_panel.dart';
import '../widgets/panels/effects_panel.dart';
import '../widgets/panels/favorites_sheet.dart';
import '../widgets/panels/filters_panel.dart';
import '../widgets/panels/font_library_sheet.dart';
import '../widgets/panels/inner_crop_panel.dart';
import '../widgets/panels/layers_panel.dart';
import '../widgets/panels/stickers_shapes_panel.dart';
import '../widgets/panels/templates_picker_panel.dart';
import '../widgets/panels/text_panel.dart';
import '../widgets/pro_contextual_bottom_bar.dart';
import 'cutout_studio_screen.dart';
import 'photo_enhancer_studio_screen.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key});

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen>
    with WidgetsBindingObserver {
  final GlobalKey _exportKey = GlobalKey();
  bool _sheetOpen = false;
  bool _isAiSheetOpen = false;
  int _contextualSubTab = 0;
  bool _exiting = false;
  StreamSubscription<LiveSharedProjectUpdate>? _collabSub;
  String? _watchedCollabId;
  int _lastCollabRevision = 0;
  String? _remoteUpdateBanner;
  Timer? _remoteBannerTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_syncCollabSubscription);
  }

  @override
  void dispose() {
    _collabSub?.cancel();
    _remoteBannerTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncCollabSubscription() {
    if (!mounted) return;
    final projectId = ref.read(editorProvider).projectId;
    final isShared = ref.read(collaborationProvider).isSharedProject(projectId);
    if (!isShared) {
      _collabSub?.cancel();
      _collabSub = null;
      _watchedCollabId = null;
      return;
    }
    if (_watchedCollabId == projectId && _collabSub != null) return;
    _collabSub?.cancel();
    _watchedCollabId = projectId;
    _lastCollabRevision =
        ref.read(collaborationProvider).sharedById(projectId)?.revision ?? 0;

    final myUid = ref.read(authProvider).uid;
    _collabSub = CollaborationService.watchSharedProject(
      projectId,
      ignoreUid: myUid,
    ).listen(
      (update) {
        if (!mounted) return;
        final curUid = ref.read(authProvider).uid;
        final notifier = ref.read(editorProvider.notifier);
        if (update.revision <= _lastCollabRevision ||
            update.revision <= notifier.lastPushedCollabRevision) {
          return;
        }
        _lastCollabRevision = update.revision;
        if (update.editedByUid != null && update.editedByUid == curUid) return;

        notifier.applyRemoteCollaborativeUpdate(update.project);
        final editorName = update.editedByName ?? 'Collaborator';
        final isAr = AppStrings.of(context).isAr;
        setState(() {
          _remoteUpdateBanner = isAr
              ? 'تم التحديث المباشر بواسطة $editorName'
              : 'Live update from $editorName';
        });
        _remoteBannerTimer?.cancel();
        _remoteBannerTimer = Timer(const Duration(milliseconds: 2800), () {
          if (mounted) setState(() => _remoteUpdateBanner = null);
        });
      },
      onError: (_) {},
    );
  }

  Future<void> _openCollabShareSheet() async {
    await ref.read(editorProvider.notifier).saveProjectNow(activeInEditor: true);
    if (!mounted) return;
    final proj = ProjectModel.fromEditorState(ref.read(editorProvider));
    await showShareCollaborateSheet(context, ref, proj);
    if (mounted) _syncCollabSubscription();
  }

  /// Mandatory immediate crash-safe save when app goes to background or closes.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      ref.read(editorProvider.notifier).forceSaveSyncEmergency(activeInEditor: true);
    }
  }

  Future<void> _openRenameProjectDialog() async {
    final s = AppStrings.of(context);
    final state = ref.read(editorProvider);
    final controller = TextEditingController(text: state.projectName);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isAr ? 'تسمية المشروع' : 'Rename Project'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.isAr ? 'اكتب اسم المشروع…' : 'Enter project name…',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openCollabShareSheet();
            },
            child: Text(s.isAr ? 'تعاون / مشاركة 👥' : 'Collaborate 👥'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(editorProvider.notifier).selectLayer(null);
              ref.read(editorProvider.notifier).closeTool();
              setState(() {
                _contextualSubTab = 0;
                _sheetOpen = true;
              });
            },
            child: Text(s.isAr ? 'تغيير المقاس' : 'Resize'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (result != null && result.trim().isNotEmpty) {
      final notifier = ref.read(editorProvider.notifier);
      notifier.renameProject(result.trim());
      await notifier.saveProjectNow(activeInEditor: true);
    }
  }

  void _openEditTextDialog() {
    final selected = ref.read(editorProvider).selectedLayer;
    if (selected == null || selected.type != LayerType.text) return;
    if (_sheetOpen) {
      setState(() => _sheetOpen = false);
    }
    final notifier = ref.read(editorProvider.notifier);
    notifier.closeTool();
    notifier.startInlineTextEdit(selected.id);
  }

  /// Renders the ENTIRE current design page cleanly at high resolution and opens
  /// the AI Super-Resolution / HD Quality Enhancer Studio (`Real-ESRGAN 4×`,
  /// `RealPLKSR 2×`, `GPEN Face Restore`, Instant 2× HD + 0–100% Strength slider).
  Future<void> _enhanceWholeDesign() async {
    final notifier = ref.read(editorProvider.notifier);
    final s = AppStrings.of(context);
    FocusScope.of(context).unfocus();
    if (ref.read(editorProvider).editingTextLayerId != null) {
      notifier.finishInlineTextEdit(removeIfEmpty: false);
    }
    notifier.exitInnerCrop();
    notifier.closeTool();
    if (ref.read(editorProvider).selectedLayerId != null) {
      notifier.selectLayer(null);
    }
    if (_sheetOpen) {
      setState(() => _sheetOpen = false);
    }

    // Wait a frame so selection outlines/handles disappear cleanly before capture
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return;

    final state = ref.read(editorProvider);
    final bytes = await ExportService.captureCleanPng(
      boundaryKey: _exportKey,
      options: ExportOptions(
        format: ExportFormat.png,
        quality: 100,
        scaleMultiplier: 1,
        transparentBackground: state.background.type == BackgroundType.transparent,
      ),
      designWidth: state.canvasWidth,
      designHeight: state.canvasHeight,
    );
    if (bytes == null || !mounted) return;

    final tmp = await getTemporaryDirectory();
    final snap = File(
      '${tmp.path}/warda_whole_design_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await snap.writeAsBytes(bytes, flush: true);
    if (!mounted) return;

    final enhancedPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PhotoEnhancerStudioScreen(imagePath: snap.path),
      ),
    );
    if (enhancedPath == null || !mounted) return;

    final ratio = await ImageHelper.readAspectRatio(enhancedPath);
    if (!mounted) return;

    // Ask cleanly whether to add as a new HD page (keeps editable layers!) or replace current page
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.cardSurface(isDark),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.borderSubtle(isDark),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                s.isAr
                    ? 'كيف تريد تطبيق التصميم المحسّن HD؟'
                    : 'How to apply the enhanced HD design?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'new_page'),
                icon: const Icon(Icons.note_add_rounded, size: 19),
                label: Text(
                  s.isAr
                      ? 'إضافة كصفحة محسّنة جديدة (يحفظ الطبقات الأصلية)'
                      : 'Add as new HD page (keeps original layers)',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'replace'),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 19),
                label: Text(
                  s.isAr
                      ? 'تطبيق على الصفحة الحالية (قابل للتراجع)'
                      : 'Apply to current page (undoable)',
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (choice == null || !mounted) return;
    ref.read(editorProvider.notifier).applyEnhancedWholePage(
          enhancedPath,
          aspectRatio: ratio,
          asNewPage: choice == 'new_page',
          pageName: s.isAr ? 'تصميم محسّن HD' : 'Enhanced HD',
        );
  }

  /// Opens the floating glassmorphism AI Copilot sheet wired to the live editor.
  Future<void> _openAiCopilot() async {
    if (_isAiSheetOpen) return;
    final hooks = EditorToolHooks(
      onZoomToFit: () => ref.read(editorProvider.notifier).setZoom(1.0),
      onPickImage: () async {
        final picked =
            await ImagePicker().pickImage(source: ImageSource.gallery);
        return picked?.path;
      },
      onOpenToolPanel: (tool) {
        if (!mounted) return;
        if (tool == EditorTool.none) {
          ref.read(editorProvider.notifier).closeTool();
          setState(() => _sheetOpen = false);
        } else {
          _openGlobalOverlay(tool);
        }
      },
      onOpenScreen: (screen) {
        if (!mounted) return;
        switch (screen) {
          case 'qr_studio':
            _insertQrCodeIntoDesign();
            break;
          case 'enhancer':
            _enhanceWholeDesign();
            break;
          case 'cutout':
            _pickPhotoAndInsertCutout();
            break;
          case 'ocr':
            _extractTextIntoDesign();
            break;
          case 'pdf_tools':
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PdfToolsScreen()),
            );
            break;
          case 'ai_settings':
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AiSettingsScreen()),
            );
            break;
          case 'export_sheet':
            _openExportSheet();
            break;
        }
      },
      onExport: ({
        required ExportFormat format,
        required int quality,
        required int scale,
        required bool transparent,
      }) async {
        final st = ref.read(editorProvider);
        final opts = ExportOptions(
          format: format,
          quality: quality,
          scaleMultiplier: scale,
          transparentBackground: transparent,
        );
        final bytes = await ExportService.captureAndEncode(
          boundaryKey: _exportKey,
          options: opts,
          designWidth: st.canvasWidth,
          designHeight: st.canvasHeight,
        );
        if (bytes == null) return null;
        final saved = await ExportService.saveDesign(
          bytes: bytes,
          options: opts,
          projectName: st.projectName,
          saveToGallery: true,
        );
        return saved?.path;
      },
    );

    setState(() => _isAiSheetOpen = true);
    try {
      await AiCopilotSheet.show(
        context,
        canvasBoundaryKey: _exportKey,
        hooks: hooks,
      );
    } finally {
      if (mounted) {
        setState(() => _isAiSheetOpen = false);
      }
    }
  }

  /// Opens Pro AI OCR screen (optionally preloaded with an image layer) and inserts
  /// the extracted text onto the current design!
  Future<void> _extractTextIntoDesign({String? initialImagePath}) async {
    ref.read(editorProvider.notifier).closeTool();
    if (_sheetOpen) setState(() => _sheetOpen = false);
    final extracted = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ImageOcrScreen(
          initialImagePath: initialImagePath,
          returnForEditorInsert: true,
        ),
      ),
    );
    if (extracted == null || extracted.trim().isEmpty || !mounted) return;
    ref.read(editorProvider.notifier).addTextLayer(text: extracted.trim());
  }

  /// Opens Pro QR Studio and inserts the created QR code directly onto the current design!
  Future<void> _insertQrCodeIntoDesign() async {
    ref.read(editorProvider.notifier).closeTool();
    if (_sheetOpen) setState(() => _sheetOpen = false);
    final qrPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrGeneratorScreen(returnForEditorInsert: true),
      ),
    );
    if (qrPath == null || !mounted) return;
    final dim = await ImageHelper.readImageDimensions(qrPath);
    if (!mounted) return;
    ref.read(editorProvider.notifier).addMultipleImageLayers([
      (
        path: qrPath,
        pixelW: dim.width,
        pixelH: dim.height,
        aspectRatio: dim.aspectRatio,
      ),
    ]);
  }

  /// Picks a photo from gallery, removes its background in Cutout Studio, and inserts
  /// the transparent cutout directly onto the current design!
  Future<void> _pickPhotoAndInsertCutout() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !mounted) return;
      final cutoutPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => CutoutStudioScreen(imagePath: picked.path),
        ),
      );
      if (cutoutPath == null || !mounted) return;
      final dim = await ImageHelper.readImageDimensions(cutoutPath);
      if (!mounted) return;
      ref.read(editorProvider.notifier).addMultipleImageLayers([
        (
          path: cutoutPath,
          pixelW: dim.width,
          pixelH: dim.height,
          aspectRatio: dim.aspectRatio,
        ),
      ]);
    } catch (_) {}
  }

  /// Unified Editor Bottom-Bar "أدوات" (Tools) Sheet containing QR, HD Enhance,
  /// Remove BG, Photo Templates, Collage, Draw, Filters & Effects!
  void _openEditorToolsSheet() {
    final s = AppStrings.of(context);
    final isAr = s.isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_sheetOpen) setState(() => _sheetOpen = false);

    final items = <({
      String title,
      String subtitle,
      IconData icon,
      List<Color> colors,
      VoidCallback onTap,
    })>[
      (
        title: isAr ? 'باركود QR' : 'QR Code',
        subtitle: isAr ? 'إنشاء وإضافة للتصميم' : 'Create & Insert',
        icon: Icons.qr_code_2_rounded,
        colors: const [Color(0xFF6D28D9), Color(0xFFEC4899)],
        onTap: _insertQrCodeIntoDesign,
      ),
      (
        title: isAr ? 'تحسين الجودة HD' : 'HD Upscale',
        subtitle: isAr ? 'رفع جودة التصميم كله' : 'Enhance Design 4×',
        icon: Icons.hd_rounded,
        colors: const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
        onTap: _enhanceWholeDesign,
      ),
      (
        title: isAr ? 'إزالة الخلفية' : 'Remove BG',
        subtitle: isAr ? 'تفريغ صورة وإضافتها' : 'AI Cutout Layer',
        icon: Icons.auto_fix_high_rounded,
        colors: const [Color(0xFFEC4899), Color(0xFF7C3AED)],
        onTap: _pickPhotoAndInsertCutout,
      ),
      (
        title: isAr ? 'استخراج نص' : 'Extract Text',
        subtitle: isAr ? 'قراءة نص من صورة AI' : 'Offline Image OCR',
        icon: Icons.text_fields_rounded,
        colors: const [Color(0xFF0EA5E9), Color(0xFF7C3AED)],
        onTap: () => _extractTextIntoDesign(),
      ),
      (
        title: isAr ? 'قوالب صور' : 'Templates',
        subtitle: isAr ? 'قوالب وتابلوهات' : 'Frame Templates',
        icon: Icons.dashboard_customize_outlined,
        colors: const [Color(0xFFF59E0B), Color(0xFFEC4899)],
        onTap: () => _openGlobalOverlay(EditorTool.templates),
      ),
      (
        title: s.toolCollage,
        subtitle: isAr ? 'شبكات صور منظّمة' : 'Photo Grids',
        icon: Icons.grid_view_rounded,
        colors: const [Color(0xFF9333EA), Color(0xFFC026D3)],
        onTap: () => _openGlobalOverlay(EditorTool.collage),
      ),
      (
        title: s.toolDraw,
        subtitle: isAr ? 'فرشاة ورسم حر' : 'Freehand Brush',
        icon: Icons.brush_outlined,
        colors: const [Color(0xFF10B981), Color(0xFF0EA5E9)],
        onTap: () => _openGlobalOverlay(EditorTool.draw),
      ),
      (
        title: s.toolFilters,
        subtitle: isAr ? 'فلاتر ألوان احترافية' : 'Color Filters',
        icon: Icons.auto_awesome_outlined,
        colors: const [Color(0xFFE11D48), Color(0xFFF97316)],
        onTap: () => _openGlobalOverlay(EditorTool.filters),
      ),
      (
        title: s.toolEffects,
        subtitle: isAr ? 'تأثيرات بصرية وإضاءة' : 'Visual Effects',
        icon: Icons.blur_on_rounded,
        colors: const [Color(0xFF2563EB), Color(0xFF7C3AED)],
        onTap: () => _openGlobalOverlay(EditorTool.effects),
      ),
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          18 + MediaQuery.paddingOf(ctx).bottom,
        ),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(color: AppColors.borderSubtle(isDark)),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderSubtle(isDark),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(Icons.handyman_rounded,
                      size: 18, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Text(
                  isAr ? 'أدوات التصميم' : 'Design Tools',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.25,
              ),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final it = items[i];
                return GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    it.onTap();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: it.colors,
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(it.icon, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                it.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                              Text(
                                it.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textMuted(isDark),
                                ),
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
          ],
        ),
      ),
    );
  }

  /// Captures a fast crisp PNG thumbnail of the clean artboard (without handles).
  Future<Uint8List?> _captureThumbnailBytes() async {
    try {
      final ctx = _exportKey.currentContext;
      if (ctx == null) return null;
      final ro = ctx.findRenderObject();
      if (ro is! RenderRepaintBoundary) return null;
      final img = await ro.toImage(pixelRatio: 0.85);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveThumbnailAndExit() async {
    if (_exiting) return;
    _exiting = true;
    final notifier = ref.read(editorProvider.notifier);
    final bytes = await _captureThumbnailBytes();
    await notifier.saveProjectNow(
      activeInEditor: false,
      thumbnailBytes: bytes,
    );
    final thumbPath = ref.read(editorProvider).thumbnailPath;
    if (thumbPath != null) {
      await FileImage(File(thumbPath)).evict();
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _openPinterestSearch() {
    ref.read(editorProvider.notifier).closeTool();
    showPinterestEditorSheet(
      context,
      onInsertLocalFile: (localPath, pin) async {
        final dim = await ImageHelper.readImageDimensions(localPath);
        ref.read(editorProvider.notifier).addMultipleImageLayers([
          (
            path: localPath,
            pixelW: dim.width,
            pixelH: dim.height,
            aspectRatio: dim.aspectRatio,
          ),
        ]);
      },
    );
  }

  void _openPicsartSearch() {
    ref.read(editorProvider.notifier).closeTool();
    showPicsartEditorSheet(
      context,
      onInsertLocalFile: (localPath, pin) async {
        final dim = await ImageHelper.readImageDimensions(localPath);
        ref.read(editorProvider.notifier).addMultipleImageLayers([
          (
            path: localPath,
            pixelW: dim.width,
            pixelH: dim.height,
            aspectRatio: dim.aspectRatio,
          ),
        ]);
      },
    );
  }

  void _openPixabayElements() {
    ref.read(editorProvider.notifier).closeTool();
    showPixabayElementsSheet(
      context,
      onInsertLocalFile: (localPath, pin) async {
        final dim = await ImageHelper.readImageDimensions(localPath);
        ref.read(editorProvider.notifier).addMultipleImageLayers([
          (
            path: localPath,
            pixelW: dim.width,
            pixelH: dim.height,
            aspectRatio: dim.aspectRatio,
          ),
        ]);
      },
      onOpenLocalShapes: () => _openGlobalOverlay(EditorTool.shapes),
    );
  }

  Future<void> _addPhotoOverlay() async {
    try {
      final picker = ImagePicker();
      final pickedList = await picker.pickMultiImage();
      if (pickedList.isEmpty) return;
      final resolved =
          <({String path, int pixelW, int pixelH, double aspectRatio})>[];
      for (final x in pickedList) {
        final dim = await ImageHelper.readImageDimensions(x.path);
        resolved.add((
          path: x.path,
          pixelW: dim.width,
          pixelH: dim.height,
          aspectRatio: dim.aspectRatio,
        ));
      }
      ref.read(editorProvider.notifier).addMultipleImageLayers(resolved);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photo: $e')),
        );
      }
    }
  }

  Future<void> _openImageEnhancer(EditorLayer layer) async {
    final path = layer.imagePath;
    if (path == null || !File(path).existsSync()) {
      await _replaceSelectedImage(layer);
      return;
    }
    ref.read(editorProvider.notifier).exitInnerCrop();
    final enhancedPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PhotoEnhancerStudioScreen(imagePath: path),
      ),
    );
    if (enhancedPath != null && mounted) {
      final ratio = await ImageHelper.readAspectRatio(enhancedPath);
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(
              imagePath: enhancedPath,
              fullResImagePath: enhancedPath,
              imageAspectRatio: ratio,
            ),
          );
    }
  }

  Future<void> _openBackgroundRemover(EditorLayer layer) async {
    final path = layer.imagePath;
    if (path == null || !File(path).existsSync()) {
      await _replaceSelectedImage(layer);
      return;
    }
    ref.read(editorProvider.notifier).exitInnerCrop();
    final savedCutoutPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CutoutStudioScreen(imagePath: path),
      ),
    );
    if (savedCutoutPath != null && mounted) {
      final ratio = await ImageHelper.readAspectRatio(savedCutoutPath);
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(
              imagePath: savedCutoutPath,
              fullResImagePath: savedCutoutPath,
              imageAspectRatio: ratio,
            ),
          );
    }
  }

  Future<void> _replaceSelectedImage(EditorLayer layer) async {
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
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(
              imagePath: picked.path,
              fullResImagePath: picked.path,
              imageAspectRatio: ratio,
              imageScale: 1.0,
              imageOffsetX: 0.0,
              imageOffsetY: 0.0,
            ),
          );
    } catch (_) {}
  }

  void _openContextualTab(int subTab) {
    final notifier = ref.read(editorProvider.notifier);
    final isOverlay = _isGlobalOverlayTool(ref.read(editorProvider).activeTool);
    if (isOverlay) notifier.closeTool();

    setState(() {
      if (_sheetOpen && !isOverlay && _contextualSubTab == subTab) {
        _sheetOpen = false;
      } else {
        _contextualSubTab = subTab;
        _sheetOpen = true;
      }
    });
  }

  void _openGlobalOverlay(EditorTool tool) {
    final notifier = ref.read(editorProvider.notifier);
    final active = ref.read(editorProvider).activeTool;
    if (active == tool) {
      notifier.closeTool();
      setState(() => _sheetOpen = false);
    } else {
      notifier.setTool(tool);
      setState(() => _sheetOpen = true);
    }
  }

  void _openPagesOverview() {
    FocusScope.of(context).unfocus();
    final notifier = ref.read(editorProvider.notifier);
    if (ref.read(editorProvider).editingTextLayerId != null) {
      notifier.finishInlineTextEdit(removeIfEmpty: false);
    }
    notifier.exitInnerCrop();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PagesOverviewSheet(),
    );
  }

  void _openExportSheet() {
    ref.read(editorProvider.notifier).exitInnerCrop();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExportSheet(exportBoundaryKey: _exportKey),
    );
  }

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

  /// Builds strictly contextual bottom-bar items based on the selected element type.
  List<BottomBarToolItem> _buildContextualBottomItems({
    required AppStrings s,
    required LayerType? selectedType,
    required EditorTool activeTool,
    required bool showGrid,
    required EditorNotifier notifier,
    required bool showGlobalTool,
  }) {
    bool isTabActive(int tab) =>
        _sheetOpen && !showGlobalTool && _contextualSubTab == tab;

    // 1. NOTHING SELECTED -> Canva-Order Clean Page & Creation Tools
    if (selectedType == null) {
      return [
        BottomBarToolItem(
          id: 'add_photo',
          label: s.isAr ? 'معرض الصور' : 'Photos',
          icon: Icons.photo_library_outlined,
          onTap: () {
            notifier.closeTool();
            _addPhotoOverlay();
          },
        ),
        BottomBarToolItem(
          id: 'pinterest_search',
          label: s.isAr ? 'بنترست' : 'Pinterest',
          icon: Icons.image_search_rounded,
          onTap: _openPinterestSearch,
        ),
        BottomBarToolItem(
          id: 'picsart_search',
          label: s.isAr ? 'بيكس ارت' : 'Picsart',
          icon: Icons.auto_awesome_rounded,
          onTap: _openPicsartSearch,
        ),
        BottomBarToolItem(
          id: 'add_text',
          label: s.isAr ? 'نص' : 'Text',
          icon: Icons.title_rounded,
          onTap: () {
            if (_sheetOpen) {
              setState(() => _sheetOpen = false);
            }
            notifier.closeTool();
            final recent = ref.read(recentUsedFontsProvider);
            final chosenFont = recent.isNotEmpty
                ? recent.first
                : (s.isAr ? 'Cairo' : 'Inter');
            notifier.addTextLayer(
              fontFamily: chosenFont,
              startInlineEdit: true,
            );
          },
        ),
        BottomBarToolItem(
          id: 'add_shape',
          label: s.isAr ? 'العناصر' : 'Elements',
          icon: Icons.category_outlined,
          active: activeTool == EditorTool.shapes,
          onTap: _openPixabayElements,
        ),
        BottomBarToolItem(
          id: 'editor_tools_hub',
          label: s.isAr ? 'أدوات' : 'Tools',
          icon: Icons.handyman_rounded,
          active: activeTool == EditorTool.collage ||
              activeTool == EditorTool.templates ||
              activeTool == EditorTool.draw ||
              activeTool == EditorTool.filters ||
              activeTool == EditorTool.effects,
          onTap: _openEditorToolsSheet,
        ),
        BottomBarToolItem(
          id: 'favorites_lib',
          label: s.isAr ? 'المفضلة' : 'Favorites',
          icon: Icons.star_rounded,
          onTap: () {
            notifier.closeTool();
            showFavoritesLibrarySheet(context);
          },
        ),
        BottomBarToolItem(
          id: 'page_bg',
          label: s.toolBackground,
          icon: Icons.palette_outlined,
          active: isTabActive(1),
          onTap: () => _openContextualTab(1),
        ),
        BottomBarToolItem(
          id: 'page_size',
          label: s.isAr ? 'المقاس' : 'Size',
          icon: Icons.aspect_ratio_rounded,
          active: isTabActive(0),
          onTap: () => _openContextualTab(0),
        ),
        BottomBarToolItem(
          id: 'add_sticker',
          label: s.isAr ? 'ملصقات' : 'Stickers',
          icon: Icons.emoji_emotions_outlined,
          active: activeTool == EditorTool.stickers,
          onTap: () => _openGlobalOverlay(EditorTool.stickers),
        ),
        BottomBarToolItem(
          id: 'layers',
          label: s.toolLayers,
          icon: Icons.layers_outlined,
          active: activeTool == EditorTool.layers,
          onTap: () => _openGlobalOverlay(EditorTool.layers),
        ),
        BottomBarToolItem(
          id: 'page_grid',
          label: s.grid,
          icon: Icons.grid_4x4_rounded,
          active: isTabActive(2) || showGrid,
          onTap: () => _openContextualTab(2),
        ),
      ];
    }

    // 2. TEXT SELECTED -> Text-ONLY tools + Common Element
    if (selectedType == LayerType.text) {
      return [
        BottomBarToolItem(
          id: 'txt_edit',
          label: s.isAr ? 'تعديل' : 'Edit',
          icon: Icons.edit_rounded,
          onTap: _openEditTextDialog,
        ),
        BottomBarToolItem(
          id: 'txt_font',
          label: s.isAr ? 'الخط' : 'Font',
          icon: Icons.font_download_outlined,
          active: false,
          onTap: () {
            final cur = ref.read(editorProvider).selectedLayer;
            if (cur == null) return;
            notifier.closeTool();
            showCanvaFontLibrarySheet(
              context,
              currentFontFamily: cur.fontFamily,
              previewText: cur.text ?? '',
              onSelectFont: (fam) {
                ref.read(recentUsedFontsProvider.notifier).recordUsed(fam);
                notifier.updateLayer(
                  cur.id,
                  (l) => l.copyWith(fontFamily: fam),
                );
              },
            );
          },
        ),
        BottomBarToolItem(
          id: 'txt_size',
          label: s.isAr ? 'مقاس الخط' : 'Font Size',
          icon: Icons.format_size_rounded,
          active: isTabActive(7),
          onTap: () => _openContextualTab(7),
        ),
        BottomBarToolItem(
          id: 'txt_style',
          label: s.isAr ? 'التنسيق' : 'Style',
          icon: Icons.format_bold_rounded,
          active: isTabActive(1),
          onTap: () => _openContextualTab(1),
        ),
        BottomBarToolItem(
          id: 'txt_color',
          label: s.isAr ? 'الألوان' : 'Color',
          icon: Icons.palette_outlined,
          active: isTabActive(2),
          onTap: () => _openContextualTab(2),
        ),
        BottomBarToolItem(
          id: 'txt_space',
          label: s.isAr ? 'التباعد' : 'Spacing',
          icon: Icons.format_line_spacing_rounded,
          active: isTabActive(3),
          onTap: () => _openContextualTab(3),
        ),
        BottomBarToolItem(
          id: 'txt_fx',
          label: s.isAr ? 'التأثيرات' : 'Effects',
          icon: Icons.auto_awesome_rounded,
          active: isTabActive(4),
          onTap: () => _openContextualTab(4),
        ),
        BottomBarToolItem(
          id: 'txt_nudge',
          label: s.isAr ? 'تحريك' : 'Nudge',
          icon: Icons.open_with_rounded,
          active: isTabActive(5),
          onTap: () => _openContextualTab(5),
        ),
        BottomBarToolItem(
          id: 'txt_el',
          label: s.isAr ? 'العنصر' : 'Element',
          icon: Icons.layers_outlined,
          active: isTabActive(6),
          onTap: () => _openContextualTab(6),
        ),
        BottomBarToolItem(
          id: 'done_sel',
          label: s.done,
          icon: Icons.check_rounded,
          accent: true,
          onTap: () {
            setState(() => _sheetOpen = false);
            notifier.selectLayer(null);
          },
        ),
      ];
    }

    // 3. IMAGE SELECTED -> Remove BG + Image-ONLY tools + Common Element
    if (selectedType == LayerType.image) {
      return [
        BottomBarToolItem(
          id: 'img_rmbg',
          label: s.isAr ? 'إزالة الخلفية' : 'Remove BG',
          icon: Icons.auto_fix_high_rounded,
          onTap: () {
            final cur = ref.read(editorProvider).selectedLayer;
            if (cur != null) _openBackgroundRemover(cur);
          },
        ),
        BottomBarToolItem(
          id: 'img_hd_enhance',
          label: s.isAr ? 'تحسين الجودة' : 'HD Upscale',
          icon: Icons.hd_rounded,
          onTap: () {
            final cur = ref.read(editorProvider).selectedLayer;
            if (cur != null) _openImageEnhancer(cur);
          },
        ),
        BottomBarToolItem(
          id: 'img_ocr',
          label: s.isAr ? 'استخراج نص' : 'Extract Text',
          icon: Icons.text_fields_rounded,
          onTap: () {
            final cur = ref.read(editorProvider).selectedLayer;
            final path = cur?.fullResImagePath ?? cur?.imagePath;
            _extractTextIntoDesign(initialImagePath: path);
          },
        ),
        BottomBarToolItem(
          id: 'img_crop',
          label: s.isAr ? 'قص وتدوير' : 'Crop',
          icon: Icons.crop_rotate_rounded,
          active: isTabActive(0),
          onTap: () => _openContextualTab(0),
        ),
        BottomBarToolItem(
          id: 'img_adj',
          label: s.toolAdjust,
          icon: Icons.tune_rounded,
          active: isTabActive(1),
          onTap: () => _openContextualTab(1),
        ),
        BottomBarToolItem(
          id: 'img_style',
          label: s.isAr ? 'إطار ومظهر' : 'Style',
          icon: Icons.border_outer_rounded,
          active: isTabActive(2),
          onTap: () => _openContextualTab(2),
        ),
        BottomBarToolItem(
          id: 'img_fx',
          label: s.isAr ? 'تأثير' : 'Effects',
          icon: Icons.auto_awesome_rounded,
          active: isTabActive(5),
          onTap: () => _openContextualTab(5),
        ),
        BottomBarToolItem(
          id: 'img_replace',
          label: s.isAr ? 'استبدال' : 'Replace',
          icon: Icons.photo_library_outlined,
          onTap: () {
            final cur = ref.read(editorProvider).selectedLayer;
            if (cur != null) _replaceSelectedImage(cur);
          },
        ),
        BottomBarToolItem(
          id: 'img_nudge',
          label: s.isAr ? 'تحريك' : 'Nudge',
          icon: Icons.open_with_rounded,
          active: isTabActive(3),
          onTap: () => _openContextualTab(3),
        ),
        BottomBarToolItem(
          id: 'img_el',
          label: s.isAr ? 'العنصر' : 'Element',
          icon: Icons.layers_outlined,
          active: isTabActive(4),
          onTap: () => _openContextualTab(4),
        ),
        BottomBarToolItem(
          id: 'done_sel',
          label: s.done,
          icon: Icons.check_rounded,
          accent: true,
          onTap: () {
            setState(() => _sheetOpen = false);
            notifier.selectLayer(null);
          },
        ),
      ];
    }

    // 4. SHAPE SELECTED -> Shape-ONLY tools + Pro Effects + Common Element
    if (selectedType == LayerType.shape) {
      return [
        BottomBarToolItem(
          id: 'shp_fill',
          label: s.isAr ? 'التعبئة' : 'Fill',
          icon: Icons.format_color_fill_rounded,
          active: isTabActive(0),
          onTap: () => _openContextualTab(0),
        ),
        BottomBarToolItem(
          id: 'shp_stroke',
          label: s.isAr ? 'الحدود' : 'Stroke',
          icon: Icons.border_outer_rounded,
          active: isTabActive(1),
          onTap: () => _openContextualTab(1),
        ),
        BottomBarToolItem(
          id: 'shp_fx',
          label: s.isAr ? 'تأثيرات' : 'Effects',
          icon: Icons.auto_awesome_rounded,
          active: isTabActive(2),
          onTap: () => _openContextualTab(2),
        ),
        BottomBarToolItem(
          id: 'shp_nudge',
          label: s.isAr ? 'تحريك' : 'Nudge',
          icon: Icons.open_with_rounded,
          active: isTabActive(3),
          onTap: () => _openContextualTab(3),
        ),
        BottomBarToolItem(
          id: 'shp_el',
          label: s.isAr ? 'العنصر' : 'Element',
          icon: Icons.layers_outlined,
          active: isTabActive(4),
          onTap: () => _openContextualTab(4),
        ),
        BottomBarToolItem(
          id: 'done_sel',
          label: s.done,
          icon: Icons.check_rounded,
          accent: true,
          onTap: () {
            setState(() => _sheetOpen = false);
            notifier.selectLayer(null);
          },
        ),
      ];
    }

    // 5. STICKER SELECTED -> Color/Gradient + Pro Effects + Nudge + Common Element
    return [
      BottomBarToolItem(
        id: 'stk_color',
        label: s.isAr ? 'اللون' : 'Color',
        icon: Icons.palette_outlined,
        active: isTabActive(0),
        onTap: () => _openContextualTab(0),
      ),
      BottomBarToolItem(
        id: 'stk_fx',
        label: s.isAr ? 'تأثيرات' : 'Effects',
        icon: Icons.auto_awesome_rounded,
        active: isTabActive(1),
        onTap: () => _openContextualTab(1),
      ),
      BottomBarToolItem(
        id: 'stk_nudge',
        label: s.isAr ? 'تحريك' : 'Nudge',
        icon: Icons.open_with_rounded,
        active: isTabActive(2),
        onTap: () => _openContextualTab(2),
      ),
      BottomBarToolItem(
        id: 'stk_el',
        label: s.isAr ? 'العنصر' : 'Element',
        icon: Icons.layers_outlined,
        active: isTabActive(3),
        onTap: () => _openContextualTab(3),
      ),
      BottomBarToolItem(
        id: 'done_sel',
        label: s.done,
        icon: Icons.check_rounded,
        accent: true,
        onTap: () {
          setState(() => _sheetOpen = false);
          notifier.selectLayer(null);
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final notifier = ref.read(editorProvider.notifier);

    // Targeted selector: EditorScreen chrome (header, bottom dock, sheets) ONLY rebuilds
    // when chrome-relevant fields change — NEVER during 60fps layer drag/scale/rotate/zoom!
    final chrome = ref.watch(
      editorProvider.select((e) {
        final sel = e.selectedLayer;
        final editingInline = e.editingTextLayerId != null;
        return (
          projectId: e.projectId,
          projectName: e.projectName,
          canvasWidth: e.canvasWidth,
          canvasHeight: e.canvasHeight,
          saveStatus: e.saveStatus,
          showGrid: e.showGrid,
          activeTool: e.activeTool,
          selectedLayerId: e.selectedLayerId,
          selectedLayerType: sel?.type,
          editingTextLayerId: e.editingTextLayerId,
          canUndo: notifier.canUndo,
          canRedo: notifier.canRedo,
          inlineTextAlign: editingInline ? sel?.textAlign : null,
          inlineIsRtl: editingInline ? sel?.isRtl : null,
          inlineFontSize: editingInline ? sel?.fontSize : null,
          inlineScale: editingInline ? sel?.scale : null,
          inlineFontFamily: editingInline ? sel?.fontFamily : null,
          inlineHasArabic: editingInline
              ? RegExp(r'[\u0600-\u06FF]').hasMatch(sel?.text ?? '')
              : false,
        );
      }),
    );

    final isSharedCollab = ref.watch(
      collaborationProvider.select((c) => c.isSharedProject(chrome.projectId)),
    );
    final collabMemberCount = ref.watch(
      collaborationProvider.select(
        (c) => c.sharedById(chrome.projectId)?.members.length ?? 0,
      ),
    );
    if (isSharedCollab && _watchedCollabId != chrome.projectId) {
      Future.microtask(_syncCollabSubscription);
    }

    // Keep contextual sub-tab synced immediately on selection change without
    // unexpectedly covering the canvas when the user just wants to move/resize.
    ref.listen<String?>(
      editorProvider.select((e) => e.selectedLayerId),
      (prev, next) {
        if (next != null && next != prev) {
          setState(() {
            _contextualSubTab = 0;
          });
          if (_isGlobalOverlayTool(ref.read(editorProvider).activeTool) &&
              ref.read(editorProvider).activeTool != EditorTool.collage) {
            notifier.closeTool();
          }
        } else if (next == null && prev != null) {
          setState(() {
            _contextualSubTab = 0;
            _sheetOpen = false;
          });
        }
      },
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isInlineEditingText = chrome.editingTextLayerId != null;
    final showGlobalTool = !isInlineEditingText &&
        chrome.activeTool != EditorTool.none &&
        _isGlobalOverlayTool(chrome.activeTool);
    final isBottomSheetVisible =
        !isInlineEditingText && (showGlobalTool || _sheetOpen);
    final pendingAiConfirmation = ref.watch(
      agentControllerProvider.select((s) => s.pendingConfirmation),
    );
    final showFloatingAiApproval =
        pendingAiConfirmation != null && !_isAiSheetOpen;
    final showApprovalAtBottom =
        showFloatingAiApproval && !isInlineEditingText && !isBottomSheetVisible;
    final selectedType = chrome.selectedLayerType;
    final selectedForInline =
        isInlineEditingText ? ref.read(editorProvider).selectedLayer : null;
    final contextKey = selectedType == null ? 'page' : selectedType.name;
    final double kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final double dockHeight = 71.0 + MediaQuery.paddingOf(context).bottom;
    final double sheetLiftAboveDock =
        (!isInlineEditingText && kbBottom > dockHeight)
            ? (kbBottom - dockHeight)
            : 0.0;

    final bottomItems = _buildContextualBottomItems(
      s: s,
      selectedType: selectedType,
      activeTool: chrome.activeTool,
      showGrid: chrome.showGrid,
      notifier: notifier,
      showGlobalTool: showGlobalTool,
    );

    // Friendly dimension badge (ALWAYS shows centimeters by default at 300 DPI!)
    final matchingPresets = CanvasPresets.all.where(
      (p) => p.width == chrome.canvasWidth && p.height == chrome.canvasHeight,
    );
    final cmStr =
        CanvasPresets.formatCm(chrome.canvasWidth, chrome.canvasHeight, s.isAr);
    final dimLabel = matchingPresets.isNotEmpty
        ? '${matchingPresets.first.label(s.isAr)} • $cmStr'
        : cmStr;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (chrome.editingTextLayerId != null) {
            FocusScope.of(context).unfocus();
            notifier.finishInlineTextEdit();
            return;
          }
          _saveThumbnailAndExit();
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: AppColors.workspaceBg(isDark),
        body: Stack(
          children: [
            Column(
              children: [
            // ---- CANVA-INSPIRED CALM GRADIENT TOP HEADER ----
            Container(
              decoration: BoxDecoration(
                gradient: isDark ? null : AppColors.canvaHeaderGradient,
                color: isDark ? AppColors.darkSurface : null,
                border: isDark
                    ? const Border(
                        bottom: BorderSide(color: AppColors.darkBorder),
                      )
                    : null,
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 10, 6),
                  child: Row(
                    children: [
                      // Home
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.home_outlined,
                          size: 22,
                          color: Colors.white,
                        ),
                        tooltip: s.navHome,
                        onPressed: _saveThumbnailAndExit,
                      ),
                      // Canva-style Top-Bar Undo & Redo
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.undo_rounded,
                          size: 21,
                          color: notifier.canUndo
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.35),
                        ),
                        onPressed: notifier.canUndo
                            ? () {
                                notifier.undo();
                              }
                            : null,
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.redo_rounded,
                          size: 21,
                          color: notifier.canRedo
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.35),
                        ),
                        onPressed: notifier.canRedo
                            ? () {
                                notifier.redo();
                              }
                            : null,
                      ),
                      const SizedBox(width: 2),
                      // Project Name + Live cm Dimensions Pill (tap to rename project anytime!)
                      Expanded(
                        child: Center(
                          child: GestureDetector(
                            onTap: () {
                              _openRenameProjectDialog();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.17),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (chrome.saveStatus == SaveStatus.saving)
                                    const SizedBox(
                                      width: 10,
                                      height: 10,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.6,
                                        color: Colors.white,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.edit_outlined,
                                      size: 12.5,
                                      color: Colors.white,
                                    ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          chrome.projectName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            height: 1.1,
                                          ),
                                        ),
                                        Text(
                                          dimLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textDirection: TextDirection.ltr,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white.withValues(alpha: 0.84),
                                            height: 1.1,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Grid Toggle
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: s.grid,
                        icon: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: chrome.showGrid
                                ? Colors.white.withValues(alpha: 0.26)
                                : Colors.transparent,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.grid_4x4_rounded,
                            size: 19,
                            color: Colors.white,
                          ),
                        ),
                        onPressed: () {
                          notifier.toggleGrid();
                        },
                      ),
                      // Live Collaborators / Share Invite button
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: s.isAr ? 'تعاون ومشاركة المشروع' : 'Collaborate & Share',
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            const Icon(
                              Icons.group_add_outlined,
                              size: 20,
                              color: Colors.white,
                            ),
                            if (collabMemberCount > 1)
                              Positioned(
                                top: -4,
                                right: -6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: AppColors.success,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '$collabMemberCount',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        onPressed: _openCollabShareSheet,
                      ),
                      // Clean Canva-style Export / Download button
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: s.export,
                        icon: const Icon(
                          Icons.file_upload_outlined,
                          size: 22,
                          color: Colors.white,
                        ),
                        onPressed: _openExportSheet,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ---- SPACIOUS CALM CENTER CANVAS (NEVER SHRINKS WHEN TOOLS OR KEYBOARD OPEN!) ----
            Expanded(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  EditorCanvas(
                    exportBoundaryKey: _exportKey,
                    onEditSelectedText: _openEditTextDialog,
                    onOpenPagesOverview: _openPagesOverview,
                  ),
                  if (_remoteUpdateBanner != null)
                    Positioned(
                      top: 10,
                      left: 16,
                      right: 16,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              gradient: AppColors.primaryGradient,
                              borderRadius: BorderRadius.circular(99),
                              boxShadow: AppColors.primaryGlow(opacity: 0.35),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.sync_rounded,
                                    size: 14, color: Colors.white),
                                const SizedBox(width: 6),
                                Text(
                                  _remoteUpdateBanner!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // ---- FLOATING SLIDING BOTTOM SHEET OVER CANVAS (CANVA-STYLE) ----
                  // Artboard stays at 100% exact dimensions even when text/tool controls open!
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: sheetLiftAboveDock,
                    child: AnimatedSize(
                      duration: AppSpacing.normalAnim,
                      curve: Curves.easeOutCubic,
                      child: AnimatedSwitcher(
                        duration: AppSpacing.normalAnim,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          return SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.2),
                              end: Offset.zero,
                            ).animate(animation),
                            child:
                                FadeTransition(opacity: animation, child: child),
                          );
                        },
                        child: !isBottomSheetVisible
                            ? const SizedBox.shrink(
                                key: ValueKey('sheet_closed'))
                            : Container(
                                key: ValueKey(showGlobalTool
                                    ? 'tool_${chrome.activeTool}'
                                    : 'ctx_$contextKey'),
                                width: double.infinity,
                                padding:
                                    const EdgeInsets.fromLTRB(16, 10, 16, 12),
                                decoration: BoxDecoration(
                                  color: AppColors.cardSurface(isDark),
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(24),
                                  ),
                                  border: Border(
                                    top: BorderSide(
                                        color: AppColors.borderSubtle(isDark)),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                          alpha: isDark ? 0.35 : 0.09),
                                      blurRadius: 20,
                                      offset: const Offset(0, -6),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        const Spacer(),
                                        Container(
                                          width: 38,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color:
                                                AppColors.borderSubtle(isDark),
                                            borderRadius:
                                                BorderRadius.circular(99),
                                          ),
                                        ),
                                        const Spacer(),
                                        GestureDetector(
                                          onTap: () {
                                            if (showGlobalTool) {
                                              notifier.closeTool();
                                            }
                                            setState(() => _sheetOpen = false);
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.all(4),
                                            decoration: BoxDecoration(
                                              color: AppColors.chipFill(isDark),
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              Icons.keyboard_arrow_down_rounded,
                                              size: 20,
                                              color:
                                                  AppColors.textMuted(isDark),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    if (showGlobalTool)
                                      _buildToolPanel(chrome.activeTool)
                                    else
                                      ContextualPropertiesPanel(
                                        onEditSelectedText: _openEditTextDialog,
                                        controlledSubTab: _contextualSubTab,
                                        onSubTabChanged: (t) => setState(
                                            () => _contextualSubTab = t),
                                      ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ---- CANVA-CLEAN CONTEXTUAL BOTTOM DOCK ----
            ProContextualBottomBar(
              contextKey: contextKey,
              items: bottomItems,
              canUndo: notifier.canUndo,
              canRedo: notifier.canRedo,
              onUndo: notifier.undo,
              onRedo: notifier.redo,
            ),
          ],
        ),

        // ---- FLOATING SEMI-TRANSPARENT AI COPILOT BUTTON ----
        if (!isInlineEditingText &&
            !isBottomSheetVisible &&
            !showApprovalAtBottom)
          PositionedDirectional(
            end: 14,
            bottom: 84 + MediaQuery.paddingOf(context).bottom,
            child: AiCopilotFab(onTap: _openAiCopilot),
          ),

        // ---- FLOATING AI PERMISSION BANNER (WHEN AI SHEET IS CLOSED/MINIMIZED) ----
        if (showFloatingAiApproval)
          Positioned(
            left: 12,
            right: 12,
            top: showApprovalAtBottom
                ? null
                : MediaQuery.paddingOf(context).top + 62,
            bottom: showApprovalAtBottom
                ? 84 + MediaQuery.paddingOf(context).bottom
                : null,
            child: AiFloatingConfirmationBanner(
              pending: pendingAiConfirmation,
              onOpenChat: _openAiCopilot,
            ),
          ),

        // ---- FLOATING COMPACT INLINE TEXT KEYBOARD BAR (NEVER SHRINKS ARTBOARD!) ----
        if (isInlineEditingText &&
            selectedForInline != null &&
            selectedForInline.type == LayerType.text)
          Positioned(
            left: 0,
            right: 0,
            bottom: kbBottom,
            child: _buildInlineTextKeyboardBar(
              context: context,
              s: s,
              isDark: isDark,
              layer: selectedForInline,
              notifier: notifier,
            ),
          ),
      ],
    ),
      ),
    );
  }

  Widget _buildInlineTextKeyboardBar({
    required BuildContext context,
    required AppStrings s,
    required bool isDark,
    required EditorLayer layer,
    required EditorNotifier notifier,
  }) {
    final isRtlText = layer.isRtl ??
        RegExp(r'[\u0600-\u06FF]').hasMatch(layer.text ?? (s.isAr ? 'أ' : ''));
    final IconData alignIcon = switch (layer.textAlign) {
      0 => isRtlText
          ? Icons.format_align_right_rounded
          : Icons.format_align_left_rounded,
      2 => isRtlText
          ? Icons.format_align_left_rounded
          : Icons.format_align_right_rounded,
      _ => Icons.format_align_center_rounded,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        border: Border(
          top: BorderSide(color: AppColors.borderSubtle(isDark)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            // 1. Cycle Alignment (Center -> Start -> End)
            GestureDetector(
              onTap: () {
                final nextAlign = switch (layer.textAlign) {
                  1 => 0,
                  0 => 2,
                  _ => 1,
                };
                notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(textAlign: nextAlign),
                  commit: false,
                );
              },
              child: Container(
                height: 34,
                width: 36,
                decoration: BoxDecoration(
                  color: AppColors.chipFill(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle(isDark)),
                ),
                child: Icon(
                  alignIcon,
                  size: 18,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // 2. Toggle RTL / LTR
            GestureDetector(
              onTap: () {
                notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(isRtl: !isRtlText),
                  commit: false,
                );
              },
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: AppColors.chipFill(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle(isDark)),
                ),
                alignment: Alignment.center,
                child: Text(
                  isRtlText ? 'RTL' : 'LTR',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // 2b. Compact Live Font Size Stepper (- 38 +) right above the keyboard!
            Container(
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.borderSubtle(isDark)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    onTap: () {
                      final sc = layer.scale < 0.15 ? 0.15 : layer.scale;
                      final cur = layer.fontSize * sc;
                      final next = (cur - (cur <= 20 ? 1.0 : 2.0)).clamp(8.0, 240.0);
                      notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(
                          fontSize: (next / sc).clamp(6.0, 420.0).toDouble(),
                        ),
                        commit: false,
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        Icons.remove_rounded,
                        size: 16,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      FocusScope.of(context).unfocus();
                      notifier.finishInlineTextEdit(removeIfEmpty: false);
                      _openContextualTab(7);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Text(
                        '${(layer.fontSize * (layer.scale < 0.15 ? 0.15 : layer.scale)).round()}',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: AppColors.primaryViolet,
                        ),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      final sc = layer.scale < 0.15 ? 0.15 : layer.scale;
                      final cur = layer.fontSize * sc;
                      final next = (cur + (cur < 20 ? 1.0 : 2.0)).clamp(8.0, 240.0);
                      notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(
                          fontSize: (next / sc).clamp(6.0, 420.0).toDouble(),
                        ),
                        commit: false,
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        Icons.add_rounded,
                        size: 16,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            // 3. Quick Font Picker Pill
            Expanded(
              child: GestureDetector(
                onTap: () {
                  FocusScope.of(context).unfocus();
                  final targetId = layer.id;
                  notifier.finishInlineTextEdit(removeIfEmpty: false);
                  showCanvaFontLibrarySheet(
                    context,
                    currentFontFamily: layer.fontFamily,
                    previewText: layer.text ?? '',
                    onSelectFont: (fam) {
                      ref.read(recentUsedFontsProvider.notifier).recordUsed(fam);
                      notifier.updateLayer(
                        targetId,
                        (l) => l.copyWith(fontFamily: fam),
                      );
                    },
                  );
                },
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderSubtle(isDark)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.font_download_outlined,
                        size: 15,
                        color: AppColors.primaryViolet,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          layer.fontFamily,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 4. Done Editing Button
            GestureDetector(
              onTap: () {
                FocusScope.of(context).unfocus();
                notifier.finishInlineTextEdit();
              },
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check_rounded,
                        size: 16, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      s.done,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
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
