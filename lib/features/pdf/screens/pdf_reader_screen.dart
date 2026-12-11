import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_page.dart';
import '../../editor/models/editor_state.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../../tools/screens/pdf_tools_screen.dart';
import '../../tools/widgets/warda_quick_tools_sheet.dart';
import '../services/pdf_native_service.dart';

/// Built-in high-speed PDF Reader for warda editor:
/// - Opens any PDF from device storage OR directly from WhatsApp / Files / Chrome
/// - Crisp native Android PdfRenderer pages with pinch-to-zoom (1×–5×)
/// - Pages thumbnail grid overview, jump-to-page, Night Reading mode & Share PDF
/// - 1-tap "Edit Current Page" or "Import All Pages" straight into warda editor!
class PdfReaderScreen extends ConsumerStatefulWidget {
  final String filePath;
  final String? displayName;

  const PdfReaderScreen({
    super.key,
    required this.filePath,
    this.displayName,
  });

  /// Opens the system file picker for PDF files and launches [PdfReaderScreen].
  static Future<void> pickAndOpenPdf(BuildContext context) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: false,
      );
      final file = result?.files.single;
      if (file?.path == null || !context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            filePath: file!.path!,
            displayName: file.name,
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open PDF: $e')),
        );
      }
    }
  }

  @override
  ConsumerState<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends ConsumerState<PdfReaderScreen> {
  PdfDocumentInfo? _info;
  String? _error;
  bool _loading = true;
  bool _nightMode = false;
  bool _chromeVisible = true;
  int _currentPage = 0;

  // Smooth conflict-free 2-finger pinch-zoom + 2D scroll state
  final ScrollController _scrollCtrl = ScrollController();
  final ScrollController _hScrollCtrl = ScrollController();
  double _zoom = 1.0;
  bool _isPinching = false;
  final Map<int, Offset> _activePointers = {};
  double _pinchStartSpan = 1.0;
  double _pinchStartZoom = 1.0;
  Offset _pinchStartFocal = Offset.zero;
  double _pinchStartScrollX = 0.0;
  double _pinchStartScrollY = 0.0;
  Offset _lastTapDownLocal = Offset.zero;

  final Map<int, String> _renderedPaths = {};
  final Map<int, int> _renderedWidths = {};
  final Set<int> _renderingPages = {};
  final Map<int, GlobalKey> _pageKeys = {};

  // Night reading color matrix: gently inverts white paper to comfortable dark charcoal
  static const List<double> _nightMatrix = <double>[
    -0.88, 0, 0, 0, 232,
    0, -0.88, 0, 0, 232,
    0, 0, -0.88, 0, 236,
    0, 0, 0, 1, 0,
  ];

  String get _title {
    if (widget.displayName != null && widget.displayName!.trim().isNotEmpty) {
      return widget.displayName!.trim();
    }
    return widget.filePath.split('/').last;
  }

  @override
  void initState() {
    super.initState();
    _loadDocument();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollCtrl.dispose();
    _hScrollCtrl.dispose();
    super.dispose();
  }

  void _toggleChrome() {
    final next = !_chromeVisible;
    setState(() => _chromeVisible = next);
    if (next) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _applyZoomAround({
    required double nextZoom,
    required Offset focal,
    required double baseZoom,
    required double baseScrollX,
    required double baseScrollY,
    required double viewW,
  }) {
    final clamped = nextZoom.clamp(1.0, 5.0).toDouble();
    final ratio = clamped / math.max(0.1, baseZoom);
    final targetX = ((baseScrollX + focal.dx) * ratio - focal.dx)
        .clamp(0.0, math.max(0.0, viewW * clamped - viewW))
        .toDouble();
    final targetY = math.max(0.0, (baseScrollY + focal.dy) * ratio - focal.dy);

    setState(() => _zoom = clamped);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_hScrollCtrl.hasClients) {
        final maxH = _hScrollCtrl.position.maxScrollExtent;
        _hScrollCtrl.jumpTo(targetX.clamp(0.0, maxH));
      }
      if (_scrollCtrl.hasClients) {
        final maxV = _scrollCtrl.position.maxScrollExtent;
        _scrollCtrl.jumpTo(targetY.clamp(0.0, maxV));
      }
    });

    if (clamped >= 1.85) {
      _ensurePageRendered(_currentPage, targetWidth: 2200);
    }
  }

  void _handleDoubleTapZoom(double viewW) {
    final curX = _hScrollCtrl.hasClients ? _hScrollCtrl.offset : 0.0;
    final curY = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
    final targetZoom = _zoom > 1.35 ? 1.0 : 2.35;
    _applyZoomAround(
      nextZoom: targetZoom,
      focal: _lastTapDownLocal,
      baseZoom: _zoom,
      baseScrollX: curX,
      baseScrollY: curY,
      viewW: viewW,
    );
  }

  void _resetZoom() {
    setState(() => _zoom = 1.0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _hScrollCtrl.hasClients) {
        _hScrollCtrl.jumpTo(0.0);
      }
    });
  }

  Future<void> _loadDocument() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await PdfNativeService.getPdfInfo(widget.filePath);
      if (!mounted) return;
      for (int i = 0; i < info.pageCount; i++) {
        _pageKeys[i] = GlobalKey();
      }
      setState(() {
        _info = info;
        _loading = false;
      });
      // Pre-render the first 2 pages immediately for instant display
      if (info.pageCount > 0) _ensurePageRendered(0);
      if (info.pageCount > 1) _ensurePageRendered(1);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _ensurePageRendered(int index, {int targetWidth = 1350}) async {
    final existingW = _renderedWidths[index] ?? 0;
    if ((_renderedPaths.containsKey(index) && existingW >= targetWidth) ||
        _renderingPages.contains(index)) {
      return;
    }
    _renderingPages.add(index);
    try {
      final rendered = await PdfNativeService.renderPage(
        path: widget.filePath,
        pageIndex: index,
        targetWidth: targetWidth,
      );
      if (!mounted) return;
      setState(() {
        _renderedPaths[index] = rendered.path;
        _renderedWidths[index] = targetWidth;
      });
    } catch (_) {
    } finally {
      _renderingPages.remove(index);
    }
  }

  void _updateCurrentPageFromScroll() {
    final info = _info;
    if (info == null || info.pageCount <= 1 || !_scrollCtrl.hasClients) return;
    final maxExtent = _scrollCtrl.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final ratio = (_scrollCtrl.offset / maxExtent).clamp(0.0, 1.0);
    final approxPage =
        (ratio * (info.pageCount - 1)).round().clamp(0, info.pageCount - 1);
    if (approxPage != _currentPage) {
      setState(() => _currentPage = approxPage);
    }
  }

  void _jumpToPage(int index) {
    final info = _info;
    if (info == null || index < 0 || index >= info.pageCount) return;
    setState(() => _currentPage = index);
    _ensurePageRendered(index);
    if (index + 1 < info.pageCount) _ensurePageRendered(index + 1);

    final ctx = _pageKeys[index]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: 0.02,
      );
      return;
    }
    if (_scrollCtrl.hasClients && info.pageCount > 1) {
      final targetOffset =
          (_scrollCtrl.position.maxScrollExtent * (index / (info.pageCount - 1)))
              .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
      _scrollCtrl.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _openPagesGridSheet() async {
    final info = _info;
    if (info == null || info.pageCount == 0) return;
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.sizeOf(context).height * 0.72,
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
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
                const Icon(Icons.grid_view_rounded,
                    color: AppColors.primaryViolet, size: 20),
                const SizedBox(width: 8),
                Text(
                  s.isAr
                      ? 'صفحات الملف (${info.pageCount})'
                      : 'PDF Pages (${info.pageCount})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.72,
                ),
                itemCount: info.pageCount,
                itemBuilder: (_, idx) {
                  final active = idx == _currentPage;
                  return _PdfThumbTile(
                    filePath: widget.filePath,
                    pageIndex: idx,
                    active: active,
                    isDark: isDark,
                    onTap: () {
                      Navigator.pop(ctx);
                      _jumpToPage(idx);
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

  Future<void> _editCurrentPageInStudio() async {
    final info = _info;
    if (info == null || info.pageCount == 0) return;
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 40),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    s.isAr
                        ? 'جاري تجهيز الصفحة ${_currentPage + 1} بدقة عالية للتعديل...'
                        : 'Preparing page ${_currentPage + 1} in HD for editing...',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      final docs = await getApplicationDocumentsDirectory();
      final outDir = Directory('${docs.path}/warda_pdf_imports');
      if (!await outDir.exists()) await outDir.create(recursive: true);
      final outPath =
          '${outDir.path}/pdf_${const Uuid().v4()}_p${_currentPage + 1}.png';

      final rendered = await PdfNativeService.renderPage(
        path: widget.filePath,
        pageIndex: _currentPage,
        targetWidth: 2200,
        outPath: outPath,
      );

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      final baseTitle = _title.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: rendered.path,
            fullResPath: rendered.path,
            name: '$baseTitle (${_currentPage + 1})',
            width: rendered.width,
            height: rendered.height,
          );
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to prepare page: $e')),
      );
    }
  }

  Future<void> _importAllPagesIntoEditor() async {
    final info = _info;
    if (info == null || info.pageCount == 0) return;
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxPages = info.pageCount.clamp(1, 25);

    final progressNotifier = ValueNotifier<int>(0);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 36),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: ValueListenableBuilder<int>(
              valueListenable: progressNotifier,
              builder: (_, done, __) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.6),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    s.isAr
                        ? 'جاري تجهيز صفحات PDF ($done / $maxPages)...'
                        : 'Importing PDF pages ($done / $maxPages)...',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    try {
      final docs = await getApplicationDocumentsDirectory();
      final projectId = const Uuid().v4();
      final outDir = Directory('${docs.path}/warda_pdf_imports/$projectId');
      if (!await outDir.exists()) await outDir.create(recursive: true);

      final pages = <EditorPage>[];
      int canvasW = 1654;
      int canvasH = 2339;
      String? thumbPath;

      for (int i = 0; i < maxPages; i++) {
        progressNotifier.value = i + 1;
        final outPath = '${outDir.path}/page_${i + 1}.png';
        final rendered = await PdfNativeService.renderPage(
          path: widget.filePath,
          pageIndex: i,
          targetWidth: 1650,
          outPath: outPath,
        );
        if (i == 0) {
          canvasW = rendered.width.clamp(400, 3500);
          canvasH = rendered.height.clamp(400, 4500);
          thumbPath = rendered.path;
        }
        final aspect = rendered.width / rendered.height.clamp(1, 10000);
        const double refW = 360.0;
        final double refH = refW / aspect;
        final pageLayer = EditorLayer(
          id: const Uuid().v4(),
          name: 'PDF Page ${i + 1}',
          type: LayerType.image,
          imagePath: rendered.path,
          fullResImagePath: rendered.path,
          imageAspectRatio: aspect,
          x: 0.5,
          y: 0.5,
          width: refW,
          height: refH,
          cornerRadius: 0,
        );
        pages.add(
          EditorPage(
            id: const Uuid().v4(),
            name: s.isAr ? 'صفحة ${i + 1}' : 'Page ${i + 1}',
            layers: [pageLayer],
          ),
        );
      }

      final baseTitle =
          _title.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
      final firstPage = pages.first;
      final editorState = EditorState(
        projectId: projectId,
        projectName: baseTitle.isEmpty ? 'PDF Design' : baseTitle,
        canvasWidth: canvasW,
        canvasHeight: canvasH,
        layers: firstPage.layers,
        pages: pages,
        currentPageIndex: 0,
        thumbnailPath: thumbPath,
      );
      final project = ProjectModel.fromEditorState(
        editorState,
        thumbnailPath: thumbPath,
      );
      await ref
          .read(projectsProvider.notifier)
          .upsert(project, activeInEditor: true, syncToCloud: true);

      progressNotifier.dispose();
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      ref.read(editorProvider.notifier).openProject(project);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      progressNotifier.dispose();
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to import PDF: $e')),
      );
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final info = _info;
    final padTop = MediaQuery.paddingOf(context).top;
    final padBottom = MediaQuery.paddingOf(context).bottom;
    final topBarHeight = padTop + 56.0;
    final bottomBarHeight = padBottom + 66.0;
    final hasPages = !_loading && _error == null && info != null && info.pageCount > 0;

    return Scaffold(
      backgroundColor: _nightMode
          ? const Color(0xFF101016)
          : (isDark ? const Color(0xFF161622) : const Color(0xFFECEAF4)),
      body: Stack(
        children: [
          // 1. FULL-BLEED PDF READER VIEWPORT (1-Tap Immersive + Silky 2-Finger Pinch Zoom + Double-Tap Zoom!)
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.picture_as_pdf_rounded,
                        size: 56, color: AppColors.danger),
                    const SizedBox(height: 12),
                    Text(
                      _error!.contains('PASSWORD_PROTECTED')
                          ? (s.isAr
                              ? 'ملف PDF محمي بكلمة مرور ولا يمكن فتحه مباشرة.'
                              : 'This PDF is password-protected.')
                          : (s.isAr
                              ? 'تعذّر فتح ملف PDF.'
                              : 'Could not open PDF file.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _loadDocument,
                      child: Text(s.isAr ? 'إعادة المحاولة' : 'Retry'),
                    ),
                  ],
                ),
              ),
            )
          else if (!hasPages)
            Center(
              child: Text(
                s.isAr ? 'ملف PDF فارغ' : 'Empty PDF document',
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final viewW = math.max(200.0, constraints.maxWidth);
                final contentW = viewW * _zoom;
                final pagePadH = 10.0 * _zoom;

                return Listener(
                  onPointerDown: (e) {
                    _activePointers[e.pointer] = e.localPosition;
                    if (_activePointers.length == 2) {
                      final pts = _activePointers.values.toList();
                      _pinchStartSpan =
                          math.max(16.0, (pts[0] - pts[1]).distance);
                      _pinchStartZoom = _zoom;
                      _pinchStartFocal = (pts[0] + pts[1]) * 0.5;
                      _pinchStartScrollX =
                          _hScrollCtrl.hasClients ? _hScrollCtrl.offset : 0.0;
                      _pinchStartScrollY =
                          _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
                      if (!_isPinching) {
                        setState(() => _isPinching = true);
                      }
                    }
                  },
                  onPointerMove: (e) {
                    if (!_activePointers.containsKey(e.pointer)) return;
                    _activePointers[e.pointer] = e.localPosition;
                    if (_isPinching && _activePointers.length >= 2) {
                      final pts = _activePointers.values.take(2).toList();
                      final span = math.max(16.0, (pts[0] - pts[1]).distance);
                      final focal = (pts[0] + pts[1]) * 0.5;
                      final nextZoom =
                          (_pinchStartZoom * (span / _pinchStartSpan))
                              .clamp(1.0, 5.0)
                              .toDouble();
                      final ratio = nextZoom / math.max(0.1, _pinchStartZoom);
                      final dxFocal = focal.dx - _pinchStartFocal.dx;
                      final dyFocal = focal.dy - _pinchStartFocal.dy;

                      final targetX = ((_pinchStartScrollX + _pinchStartFocal.dx) *
                                  ratio -
                              _pinchStartFocal.dx -
                              dxFocal)
                          .clamp(0.0, math.max(0.0, viewW * nextZoom - viewW))
                          .toDouble();
                      final targetY = math.max(
                        0.0,
                        (_pinchStartScrollY + _pinchStartFocal.dy) * ratio -
                            _pinchStartFocal.dy -
                            dyFocal,
                      );

                      setState(() => _zoom = nextZoom);
                      if (_hScrollCtrl.hasClients) {
                        _hScrollCtrl.jumpTo(
                          targetX.clamp(0.0, _hScrollCtrl.position.maxScrollExtent),
                        );
                      }
                      if (_scrollCtrl.hasClients) {
                        _scrollCtrl.jumpTo(
                          targetY.clamp(0.0, _scrollCtrl.position.maxScrollExtent),
                        );
                      }
                    }
                  },
                  onPointerUp: (e) {
                    _activePointers.remove(e.pointer);
                    if (_isPinching && _activePointers.length < 2) {
                      setState(() => _isPinching = false);
                      if (_zoom >= 1.85) {
                        _ensurePageRendered(_currentPage, targetWidth: 2200);
                      }
                    }
                  },
                  onPointerCancel: (e) {
                    _activePointers.remove(e.pointer);
                    if (_isPinching && _activePointers.length < 2) {
                      setState(() => _isPinching = false);
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapDown: (d) => _lastTapDownLocal = d.localPosition,
                    onTap: _toggleChrome,
                    onDoubleTap: () => _handleDoubleTapZoom(viewW),
                    child: SingleChildScrollView(
                      controller: _hScrollCtrl,
                      scrollDirection: Axis.horizontal,
                      physics: (_isPinching || _zoom <= 1.02)
                          ? const NeverScrollableScrollPhysics()
                          : const ClampingScrollPhysics(),
                      child: SizedBox(
                        width: contentW,
                        height: constraints.maxHeight,
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n is ScrollUpdateNotification) {
                              _updateCurrentPageFromScroll();
                            }
                            return false;
                          },
                          child: ListView.builder(
                            controller: _scrollCtrl,
                            physics: _isPinching
                                ? const NeverScrollableScrollPhysics()
                                : const ClampingScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              pagePadH,
                              _chromeVisible ? topBarHeight + 10 : padTop + 10,
                              pagePadH,
                              _chromeVisible ? bottomBarHeight + 22 : padBottom + 22,
                            ),
                            itemCount: info.pageCount,
                            itemBuilder: (_, idx) {
                              final reqW = _zoom >= 1.85 ? 2200 : 1350;
                              _ensurePageRendered(idx, targetWidth: reqW);
                              if (idx + 1 < info.pageCount) {
                                _ensurePageRendered(idx + 1);
                              }
                              final dim = idx < info.pages.length
                                  ? info.pages[idx]
                                  : PdfPageDim(index: idx, width: 595, height: 842);
                              final imgPath = _renderedPaths[idx];

                              return Container(
                                key: _pageKeys[idx],
                                margin: EdgeInsets.only(bottom: 12 * _zoom),
                                decoration: BoxDecoration(
                                  color: _nightMode
                                      ? const Color(0xFF1E1E24)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.14),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    AspectRatio(
                                      aspectRatio: dim.aspectRatio,
                                      child: imgPath != null &&
                                              File(imgPath).existsSync()
                                          ? (_nightMode
                                              ? ColorFiltered(
                                                  colorFilter:
                                                      const ColorFilter.matrix(
                                                          _nightMatrix),
                                                  child: Image.file(
                                                    File(imgPath),
                                                    fit: BoxFit.contain,
                                                    gaplessPlayback: true,
                                                    filterQuality:
                                                        FilterQuality.medium,
                                                  ),
                                                )
                                              : Image.file(
                                                  File(imgPath),
                                                  fit: BoxFit.contain,
                                                  gaplessPlayback: true,
                                                  filterQuality:
                                                      FilterQuality.medium,
                                                ))
                                          : const Center(
                                              child: SizedBox(
                                                width: 24,
                                                height: 24,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2.2,
                                                ),
                                              ),
                                            ),
                                    ),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      color: _nightMode
                                          ? const Color(0xFF181820)
                                          : const Color(0xFFF6F5FA),
                                      child: Text(
                                        '${idx + 1} / ${info.pageCount}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textMuted(
                                              _nightMode || isDark),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

          // 2. FLOATING PAGE + ZOOM PILL (auto-hides in immersive reading mode!)
          if (hasPages)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              top: _chromeVisible ? topBarHeight + 8 : -60,
              left: 0,
              right: 0,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chromeVisible ? 1.0 : 0.0,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (info.pageCount > 1)
                          GestureDetector(
                            onTap: _openPagesGridSheet,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.68),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.layers_rounded,
                                      size: 13, color: Colors.white),
                                  const SizedBox(width: 5),
                                  Text(
                                    '${_currentPage + 1} / ${info.pageCount}',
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
                        if (_zoom > 1.05) ...[
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: _resetZoom,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.zoom_out_map_rounded,
                                      size: 13, color: Colors.white),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${(_zoom * 100).round()}%',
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
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // 3. ANIMATED TOP HEADER BAR (tap PDF to hide/show smoothly!)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            top: _chromeVisible ? 0 : -(topBarHeight + 12),
            left: 0,
            right: 0,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: _chromeVisible ? 1.0 : 0.0,
              child: Material(
                color: AppColors.cardSurface(isDark),
                elevation: 1.5,
                child: Padding(
                  padding: EdgeInsets.only(top: padTop),
                  child: SizedBox(
                    height: 56,
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (info != null)
                                Text(
                                  s.isAr
                                      ? 'صفحة ${_currentPage + 1} من ${info.pageCount} • ${_formatFileSize(info.fileSize)}'
                                      : 'Page ${_currentPage + 1} of ${info.pageCount} • ${_formatFileSize(info.fileSize)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textMuted(isDark),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.isAr ? 'استخراج نص' : 'Extract Text',
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PdfToolsScreen(
                                  initialTabIndex: 5,
                                  initialPdfPath: widget.filePath,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.text_snippet_outlined, size: 20),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.isAr ? 'أدوات سريعة (ضغط / تحويل)' : 'Quick Tools',
                          onPressed: () => showWardaQuickToolsForPdf(
                            context,
                            pdfPath: widget.filePath,
                            title: _title,
                          ),
                          icon: const Icon(
                            Icons.bolt_rounded,
                            size: 21,
                            color: AppColors.primaryViolet,
                          ),
                        ),
                        if (info != null && info.pageCount > 1)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: s.isAr ? 'عرض الصفحات' : 'Pages Grid',
                            onPressed: _openPagesGridSheet,
                            icon: const Icon(Icons.grid_view_rounded, size: 20),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.isAr ? 'الوضع الليلي للقراءة' : 'Night Reading Mode',
                          onPressed: () => setState(() => _nightMode = !_nightMode),
                          icon: Icon(
                            _nightMode
                                ? Icons.wb_sunny_outlined
                                : Icons.dark_mode_outlined,
                            size: 20,
                            color: _nightMode ? AppColors.primaryViolet : null,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: s.isAr ? 'مشاركة PDF' : 'Share PDF',
                          onPressed: () {
                            Share.shareXFiles(
                              [XFile(widget.filePath, mimeType: 'application/pdf', name: _title)],
                              subject: _title,
                            );
                          },
                          icon: const Icon(Icons.share_rounded, size: 19),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 4. ANIMATED BOTTOM ACTION BAR (tap PDF to hide/show smoothly!)
          if (hasPages)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              bottom: _chromeVisible ? 0 : -(bottomBarHeight + 16),
              left: 0,
              right: 0,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chromeVisible ? 1.0 : 0.0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(14, 10, 14, 10 + padBottom),
                  decoration: BoxDecoration(
                    color: AppColors.cardSurface(isDark),
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle(isDark)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _editCurrentPageInStudio,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryViolet,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.edit_rounded,
                              size: 17, color: Colors.white),
                          label: Text(
                            s.isAr
                                ? 'تعديل صفحة ${_currentPage + 1}'
                                : 'Edit Page ${_currentPage + 1}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      if (info.pageCount > 1) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _importAllPagesIntoEditor,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primaryViolet,
                              side: BorderSide(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.45),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.auto_awesome_motion_rounded,
                                size: 17),
                            label: Text(
                              s.isAr ? 'تعديل كل الصفحات' : 'Edit All Pages',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PdfThumbTile extends StatefulWidget {
  final String filePath;
  final int pageIndex;
  final bool active;
  final bool isDark;
  final VoidCallback onTap;

  const _PdfThumbTile({
    required this.filePath,
    required this.pageIndex,
    required this.active,
    required this.isDark,
    required this.onTap,
  });

  @override
  State<_PdfThumbTile> createState() => _PdfThumbTileState();
}

class _PdfThumbTileState extends State<_PdfThumbTile> {
  String? _thumbPath;

  @override
  void initState() {
    super.initState();
    _loadThumb();
  }

  Future<void> _loadThumb() async {
    try {
      final res = await PdfNativeService.renderPage(
        path: widget.filePath,
        pageIndex: widget.pageIndex,
        targetWidth: 320,
      );
      if (mounted) setState(() => _thumbPath = res.path);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(widget.isDark),
            width: widget.active ? 2.4 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_thumbPath != null && File(_thumbPath!).existsSync())
              Image.file(File(_thumbPath!), fit: BoxFit.cover)
            else
              const Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            Positioned(
              bottom: 4,
              right: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: widget.active
                      ? AppColors.primaryViolet
                      : Colors.black.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${widget.pageIndex + 1}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
