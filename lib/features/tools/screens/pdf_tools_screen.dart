import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../../pdf/services/pdf_native_service.dart';
import '../services/adawat_tools_service.dart';
import '../services/image_ocr_service.dart';

enum _PdfToolTab {
  imagesToPdf,
  merge,
  organizeSplit,
  compress,
  pdfToImages,
  extractText,
}

class _ImagePdfItem {
  String rawPath;
  String activePath;
  String filterMode = 'original';

  _ImagePdfItem({
    required this.rawPath,
    required this.activePath,
  });
}

class _OrgPageItem {
  final int originalIndex;
  int rotation; // 0, 90, 180, 270
  String? thumbPath;

  _OrgPageItem({
    required this.originalIndex,
    this.rotation = 0,
    this.thumbPath,
  });
}

/// Comprehensive PDF Tools Studio for warda editor:
/// - Images -> PDF (multi-pick, CamScanner flatten & filter, reorder, A4/A5/Original)
/// - Merge PDFs (lossless PDFBox vector merge)
/// - Organize / Rotate / Delete / Duplicate / Split PDF pages
/// - Compress PDF (Light / Balanced / Strong with size-reduction metrics)
/// - PDF -> Images (PNG / JPG / WEBP at 150 / 220 / 300 DPI + Save to Gallery)
/// - Extract Text from PDF (Arabic RTL + English with Copy & Save .txt)
class PdfToolsScreen extends StatefulWidget {
  final int initialTabIndex;
  final String? initialPdfPath;

  const PdfToolsScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialPdfPath,
  });

  @override
  State<PdfToolsScreen> createState() => _PdfToolsScreenState();
}

class _PdfToolsScreenState extends State<PdfToolsScreen> {
  late _PdfToolTab _activeTab;
  bool _busy = false;
  String _busyLabel = '';

  // 1. Images -> PDF state
  final List<_ImagePdfItem> _imgItems = [];
  String _imgPageSize = 'a4'; // a4 | a5 | original
  bool _imgMargins = true;
  String? _createdImgPdfPath;

  // 2. Merge PDFs state
  final List<String> _mergePaths = [];
  ({String path, int pages, int bytes})? _mergeResult;

  // 3. Organize & Split PDF state
  String? _orgSourcePath;
  final List<_OrgPageItem> _orgPages = [];
  ({String path, int pages, int bytes})? _orgSavedResult;
  List<String> _splitPaths = [];

  // 4. Compress PDF state
  String? _compressSourcePath;
  int _compressSourceBytes = 0;
  String _compressLevel = 'balanced'; // light | balanced | strong
  ({String path, int beforeBytes, int afterBytes})? _compressResult;

  // 5. PDF -> Images state
  String? _pdf2ImgSourcePath;
  int _pdf2ImgPageCount = 0;
  String _pdf2ImgFormat = 'png'; // png | jpg | webp
  int _pdf2ImgDpi = 220;
  List<String> _pdf2ImgOutputs = [];

  // 6. Extract Text state (per-page selectable & separated!)
  String? _textSourcePath;
  int _textPageCount = 0;
  bool _textAllPages = true;
  bool _textUseAiOcr = false;
  bool _textScannedHint = false;
  final Set<int> _textSelectedPages = <int>{}; // 0-based indices
  List<({int pageNumber, String text})> _extractedPages = [];

  @override
  void initState() {
    super.initState();
    final idx = widget.initialTabIndex.clamp(0, _PdfToolTab.values.length - 1);
    _activeTab = _PdfToolTab.values[idx];
    if (widget.initialPdfPath != null &&
        _activeTab == _PdfToolTab.extractText) {
      Future.microtask(() => _loadPdfForTextExtraction(widget.initialPdfPath!));
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  String _baseName(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  void _openPdfReader(String path, {String? title}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PdfReaderScreen(
          filePath: path,
          displayName: title ?? path.split('/').last,
        ),
      ),
    );
  }

  // ==================== 1. IMAGES -> PDF ====================

  Future<void> _pickImagesForPdf({required bool fromCamera}) async {
    final picker = ImagePicker();
    try {
      if (fromCamera) {
        final f = await picker.pickImage(source: ImageSource.camera, imageQuality: 95);
        if (f == null || !mounted) return;
        setState(() {
          _imgItems.add(_ImagePdfItem(rawPath: f.path, activePath: f.path));
          _createdImgPdfPath = null;
        });
      } else {
        final files = await picker.pickMultiImage(imageQuality: 95);
        if (files.isEmpty || !mounted) return;
        setState(() {
          for (final f in files) {
            _imgItems.add(_ImagePdfItem(rawPath: f.path, activePath: f.path));
          }
          _createdImgPdfPath = null;
        });
      }
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _flattenImageItem(int index) async {
    final item = _imgItems[index];
    final flattened = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PerspectiveCropScreen(imagePath: item.rawPath),
      ),
    );
    if (flattened == null || !mounted) return;
    item.rawPath = flattened;
    await _applyFilterToImageItem(index, item.filterMode);
  }

  Future<void> _applyFilterToImageItem(int index, String mode) async {
    final item = _imgItems[index];
    if (mode == 'original') {
      setState(() {
        item.filterMode = 'original';
        item.activePath = item.rawPath;
        _createdImgPdfPath = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = AppStrings.of(context).isAr ? 'جاري تحسين الصفحة...' : 'Enhancing page...';
    });
    try {
      final tmp = await getTemporaryDirectory();
      final outPath =
          '${tmp.path}/pdf_img_${index}_${mode}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final filtered = await AdawatToolsService.applyScanFilter(
        inputPath: item.rawPath,
        outputPath: outPath,
        mode: mode,
      );
      if (!mounted) return;
      setState(() {
        item.filterMode = mode;
        item.activePath = filtered;
        _createdImgPdfPath = null;
      });
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _buildPdfFromImages() async {
    final isAr = AppStrings.of(context).isAr;
    if (_imgItems.isEmpty) {
      _snack(isAr ? 'اختر صورة واحدة على الأقل' : 'Pick at least one image');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري إنشاء ملف PDF...' : 'Creating PDF...';
    });
    try {
      final doc = pw.Document();
      for (final item in _imgItems) {
        final bytes = await File(item.activePath).readAsBytes();
        final img = pw.MemoryImage(bytes);

        if (_imgPageSize == 'original') {
          final decoded = await decodeImageFromList(bytes);
          final wPt = decoded.width.toDouble().clamp(120.0, 2400.0);
          final hPt = decoded.height.toDouble().clamp(120.0, 2400.0);
          decoded.dispose();
          final fmt = PdfPageFormat(wPt, hPt, marginAll: _imgMargins ? 16 : 0);
          doc.addPage(
            pw.Page(
              pageFormat: fmt,
              build: (_) => pw.Center(
                child: pw.Image(img, fit: pw.BoxFit.contain),
              ),
            ),
          );
        } else {
          final baseFmt = _imgPageSize == 'a5' ? PdfPageFormat.a5 : PdfPageFormat.a4;
          final fmt = baseFmt.copyWith(
            marginLeft: _imgMargins ? 24 : 0,
            marginRight: _imgMargins ? 24 : 0,
            marginTop: _imgMargins ? 24 : 0,
            marginBottom: _imgMargins ? 24 : 0,
          );
          doc.addPage(
            pw.Page(
              pageFormat: fmt,
              build: (_) => pw.Center(
                child: pw.Image(img, fit: pw.BoxFit.contain),
              ),
            ),
          );
        }
      }

      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/warda_images_${DateTime.now().millisecondsSinceEpoch}.pdf';
      await File(outPath).writeAsBytes(await doc.save(), flush: true);

      if (!mounted) return;
      setState(() => _createdImgPdfPath = outPath);
      _snack(
        isAr
            ? 'تم إنشاء ملف PDF من ${_imgItems.length} صفحة بنجاح!'
            : 'Created ${_imgItems.length}-page PDF!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 2. MERGE PDFs ====================

  Future<void> _pickPdfsToMerge() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: true,
      );
      if (res == null || res.files.isEmpty || !mounted) return;
      final added = res.files
          .map((f) => f.path)
          .whereType<String>()
          .where((p) => p.isNotEmpty)
          .toList();
      if (added.isEmpty) return;
      setState(() {
        _mergePaths.addAll(added);
        _mergeResult = null;
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _runMergePdfs() async {
    final isAr = AppStrings.of(context).isAr;
    if (_mergePaths.length < 2) {
      _snack(isAr ? 'اختر ملفي PDF على الأقل للدمج' : 'Select at least 2 PDFs to merge');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري دمج ملفات PDF...' : 'Merging PDFs...';
    });
    try {
      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/warda_merged_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final result = await AdawatToolsService.mergePdfs(
        inputPaths: _mergePaths,
        outputPath: outPath,
      );
      if (!mounted) return;
      setState(() {
        _mergeResult = (
          path: result.outputPath,
          pages: result.pageCount,
          bytes: result.bytes,
        );
      });
      _snack(
        isAr
            ? 'تم دمج ${_mergePaths.length} ملفات (${result.pageCount} صفحة)!'
            : 'Merged ${_mergePaths.length} PDFs (${result.pageCount} pages)!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 3. ORGANIZE & SPLIT PDF ====================

  Future<void> _pickPdfToOrganize() async {
    final isAr = AppStrings.of(context).isAr;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _busy = true;
        _busyLabel = isAr ? 'جاري قراءة صفحات الملف...' : 'Loading PDF pages...';
        _orgSourcePath = path;
        _orgPages.clear();
        _orgSavedResult = null;
        _splitPaths = [];
      });

      final info = await PdfNativeService.getPdfInfo(path);
      if (!mounted) return;
      final items = List.generate(
        info.pageCount,
        (i) => _OrgPageItem(originalIndex: i),
      );
      setState(() {
        _orgPages.addAll(items);
        _busy = false;
      });

      // Render crisp thumbnails progressively without blocking UI
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      for (int i = 0; i < items.length; i++) {
        if (!mounted || _orgSourcePath != path) break;
        try {
          final rendered = await PdfNativeService.renderPage(
            path: path,
            pageIndex: items[i].originalIndex,
            targetWidth: 260,
            outPath: '${tmp.path}/org_thumb_${stamp}_$i.png',
          );
          if (!mounted || _orgSourcePath != path) break;
          setState(() => items[i].thumbPath = rendered.path);
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('$e', error: true);
    }
  }

  Future<void> _saveOrganizedPdf() async {
    final isAr = AppStrings.of(context).isAr;
    if (_orgSourcePath == null || _orgPages.isEmpty) {
      _snack(isAr ? 'لا توجد صفحات للحفظ' : 'No pages to save');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري حفظ التعديلات على PDF...' : 'Saving edited PDF...';
    });
    try {
      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/${_baseName(_orgSourcePath!)}_edited_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final result = await AdawatToolsService.organizePdf(
        inputPath: _orgSourcePath!,
        outputPath: outPath,
        pageIndices: _orgPages.map((p) => p.originalIndex).toList(),
        rotations: _orgPages.map((p) => p.rotation).toList(),
      );
      if (!mounted) return;
      setState(() {
        _orgSavedResult = (
          path: result.outputPath,
          pages: result.pageCount,
          bytes: result.bytes,
        );
      });
      _snack(
        isAr
            ? 'تم حفظ PDF المعدّل (${result.pageCount} صفحة)!'
            : 'Saved organized PDF (${result.pageCount} pages)!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _splitAllPages() async {
    final isAr = AppStrings.of(context).isAr;
    if (_orgSourcePath == null) return;
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري تقسيم كل صفحة لملف منفصل...' : 'Splitting PDF pages...';
    });
    try {
      final sub = 'split_${_baseName(_orgSourcePath!)}_${DateTime.now().millisecondsSinceEpoch}';
      final outDir = await AdawatToolsService.getOutputDirectory(subFolder: sub);
      final files = await AdawatToolsService.splitPdf(
        inputPath: _orgSourcePath!,
        outputDir: outDir.path,
      );
      if (!mounted) return;
      setState(() => _splitPaths = files);
      _snack(
        isAr
            ? 'تم تقسيم الملف إلى ${files.length} ملف PDF منفصل!'
            : 'Split into ${files.length} separate PDF files!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 4. COMPRESS PDF ====================

  Future<void> _pickPdfToCompress() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;
      final size = await File(path).length();
      if (!mounted) return;
      setState(() {
        _compressSourcePath = path;
        _compressSourceBytes = size;
        _compressResult = null;
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _runCompressPdf() async {
    final isAr = AppStrings.of(context).isAr;
    if (_compressSourcePath == null) return;
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري ضغط ملف PDF...' : 'Compressing PDF...';
    });
    try {
      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/${_baseName(_compressSourcePath!)}_compressed_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final result = await AdawatToolsService.compressPdf(
        inputPath: _compressSourcePath!,
        outputPath: outPath,
        level: _compressLevel,
      );
      if (!mounted) return;
      setState(() {
        _compressResult = (
          path: result.outputPath,
          beforeBytes: result.beforeBytes,
          afterBytes: result.afterBytes,
        );
      });
      _snack(isAr ? 'تم ضغط الملف بنجاح!' : 'PDF compressed!');
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 5. PDF -> IMAGES ====================

  Future<void> _pickPdfForImages() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;
      final info = await PdfNativeService.getPdfInfo(path);
      if (!mounted) return;
      setState(() {
        _pdf2ImgSourcePath = path;
        _pdf2ImgPageCount = info.pageCount;
        _pdf2ImgOutputs = [];
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _runPdfToImages() async {
    final isAr = AppStrings.of(context).isAr;
    if (_pdf2ImgSourcePath == null) return;
    setState(() {
      _busy = true;
      _busyLabel = isAr
          ? 'جاري تحويل الصفحات إلى صور (${_pdf2ImgFormat.toUpperCase()})...'
          : 'Rendering PDF pages to ${_pdf2ImgFormat.toUpperCase()}...';
    });
    try {
      final sub = 'pdf_imgs_${_baseName(_pdf2ImgSourcePath!)}_${DateTime.now().millisecondsSinceEpoch}';
      final outDir = await AdawatToolsService.getOutputDirectory(subFolder: sub);
      final files = await AdawatToolsService.pdfToImages(
        inputPath: _pdf2ImgSourcePath!,
        outputDir: outDir.path,
        format: _pdf2ImgFormat,
        quality: 92,
        dpi: _pdf2ImgDpi,
      );
      if (!mounted) return;
      setState(() => _pdf2ImgOutputs = files);
      _snack(
        isAr
            ? 'تم تحويل ${files.length} صفحة إلى صور بنجاح!'
            : 'Converted ${files.length} pages to images!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAllPdfImagesToGallery() async {
    final isAr = AppStrings.of(context).isAr;
    if (_pdf2ImgOutputs.isEmpty) return;
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري الحفظ في المعرض...' : 'Saving to Gallery...';
    });
    try {
      for (final path in _pdf2ImgOutputs) {
        await Gal.putImage(path, album: 'warda editor');
      }
      _snack(
        isAr
            ? 'تم حفظ ${_pdf2ImgOutputs.length} صورة في معرض الصور!'
            : 'Saved ${_pdf2ImgOutputs.length} images to Gallery!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 6. EXTRACT TEXT (PER-PAGE SELECTABLE & SEPARATED) ====================

  Future<void> _pickPdfForTextExtraction() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;
      await _loadPdfForTextExtraction(path);
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _loadPdfForTextExtraction(String path) async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري قراءة صفحات الملف...' : 'Reading PDF pages...';
      _textSourcePath = path;
      _extractedPages = [];
      _textScannedHint = false;
    });
    try {
      final info = await PdfNativeService.getPdfInfo(path);
      if (!mounted) return;
      setState(() {
        _textPageCount = info.pageCount;
        _textAllPages = true;
        _textSelectedPages
          ..clear()
          ..addAll(List<int>.generate(info.pageCount, (i) => i));
        _busy = false;
      });
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('$e', error: true);
    }
  }

  Future<void> _runExtractText({required bool allPages}) async {
    final isAr = AppStrings.of(context).isAr;
    final path = _textSourcePath;
    if (path == null) return;
    final targetIndices = allPages
        ? null
        : (_textSelectedPages.toList()..sort());
    if (!allPages && (targetIndices == null || targetIndices.isEmpty)) {
      _snack(
        isAr ? 'اختر صفحة واحدة على الأقل للاستخراج' : 'Select at least 1 page first',
      );
      return;
    }

    setState(() {
      _busy = true;
      _textScannedHint = false;
      _busyLabel = _textUseAiOcr
          ? (isAr
              ? 'جاري قراءة الصفحات بالذكاء الاصطناعي (AI OCR)...'
              : 'Running AI OCR on PDF pages...')
          : (allPages
              ? (isAr
                  ? 'جاري استخراج النص من كل الصفحات...'
                  : 'Extracting text from all pages...')
              : (isAr
                  ? 'جاري استخراج النص من ${targetIndices!.length} صفحة...'
                  : 'Extracting text from ${targetIndices!.length} pages...'));
    });
    try {
      final List<({int pageNumber, String text})> pages;
      if (_textUseAiOcr) {
        final paths = await ImageOcrService.ensureModelsReady(
          onProgress: (p, _, __) {
            if (!mounted) return;
            setState(() {
              _busyLabel = isAr
                  ? 'جاري تجهيز محرك القراءة الذكي (${(p * 100).round()}%)...'
                  : 'Downloading AI OCR Engine (${(p * 100).round()}%)...';
            });
          },
        );
        if (!mounted) return;
        setState(() {
          _busyLabel = isAr
              ? 'جاري قراءة النصوص العربية والإنجليزية من الصفحات...'
              : 'Reading Arabic & English text from pages...';
        });
        final ocrPages = await ImageOcrService.recognizePdfPages(
          pdfPath: path,
          detModelPath: paths.detPath,
          recModelPath: paths.recPath,
          pageIndices: targetIndices,
        );
        pages = ocrPages
            .map((e) => (pageNumber: e.pageNumber, text: e.text))
            .toList();
      } else {
        pages = await AdawatToolsService.extractPdfTextByPages(
          path,
          pageIndices: targetIndices,
        );
      }
      if (!mounted) return;
      final hasAnyText = pages.any((p) => p.text.trim().isNotEmpty);
      setState(() {
        _extractedPages = pages;
        _textScannedHint = !_textUseAiOcr && !hasAnyText;
        _busy = false;
      });
      if (!hasAnyText) {
        _snack(
          _textUseAiOcr
              ? (isAr
                  ? 'لم يتم العثور على نص واضح في الصفحات المختارة.'
                  : 'No clear text detected on selected pages.')
              : (isAr
                  ? 'الصفحات عبارة عن صور ممسوحة — اضغط زر AI OCR لقراءتها!'
                  : 'Pages look like scanned images — tap AI OCR to read them!'),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('$e', error: true);
    }
  }

  String _formatCombinedExtractedText(bool isAr) {
    final buf = StringBuffer();
    for (int i = 0; i < _extractedPages.length; i++) {
      final p = _extractedPages[i];
      if (i > 0) buf.writeln('\n');
      buf.writeln(isAr ? '===== صفحة ${p.pageNumber} =====' : '===== Page ${p.pageNumber} =====');
      buf.write(p.text.trim().isEmpty
          ? (isAr ? '(لا يوجد نص رقمي في هذه الصفحة)' : '(No embedded text on this page)')
          : p.text.trim());
    }
    return buf.toString();
  }

  Future<void> _saveAndShareExtractedText() async {
    final isAr = AppStrings.of(context).isAr;
    if (_extractedPages.isEmpty) return;
    final combined = _formatCombinedExtractedText(isAr);
    try {
      final outDir = await AdawatToolsService.getOutputDirectory();
      final base = _textSourcePath != null ? _baseName(_textSourcePath!) : 'pdf_text';
      final outPath = '${outDir.path}/$base.txt';
      await File(outPath).writeAsString(combined, flush: true);
      await Share.shareXFiles(
        [XFile(outPath, name: '$base.txt')],
        text: isAr ? 'نص مستخرج من PDF' : 'Extracted PDF text',
      );
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  // ==================== UI BUILD ====================

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBackground : const Color(0xFFF7F5FC);

    final tabs = <({_PdfToolTab tab, String label, IconData icon})>[
      (tab: _PdfToolTab.imagesToPdf, label: isAr ? 'صور → PDF' : 'Images→PDF', icon: Icons.collections_rounded),
      (tab: _PdfToolTab.merge, label: isAr ? 'دمج PDF' : 'Merge', icon: Icons.merge_type_rounded),
      (tab: _PdfToolTab.organizeSplit, label: isAr ? 'تنظيم وتقسيم' : 'Edit & Split', icon: Icons.auto_awesome_mosaic_rounded),
      (tab: _PdfToolTab.compress, label: isAr ? 'ضغط PDF' : 'Compress', icon: Icons.compress_rounded),
      (tab: _PdfToolTab.pdfToImages, label: isAr ? 'PDF → صور' : 'PDF→Images', icon: Icons.burst_mode_rounded),
      (tab: _PdfToolTab.extractText, label: isAr ? 'استخراج نص' : 'Extract Text', icon: Icons.text_snippet_rounded),
    ];

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
        elevation: 0,
        title: Text(
          isAr ? 'أدوات PDF الاحترافية' : 'Pro PDF Tools',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        actions: [
          IconButton(
            tooltip: isAr ? 'فتح قارئ PDF' : 'Open PDF Reader',
            onPressed: () => PdfReaderScreen.pickAndOpenPdf(context),
            icon: const Icon(Icons.picture_as_pdf_rounded, color: AppColors.primaryViolet),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Horizontal tool selector pills
              Container(
                color: isDark ? AppColors.darkSurface : Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tabs.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final t = tabs[i];
                      final selected = _activeTab == t.tab;
                      return ChoiceChip(
                        avatar: Icon(
                          t.icon,
                          size: 16,
                          color: selected
                              ? Colors.white
                              : (isDark ? Colors.white70 : AppColors.primaryViolet),
                        ),
                        label: Text(
                          t.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? Colors.white
                                : (isDark ? Colors.white : const Color(0xFF1F1933)),
                          ),
                        ),
                        selected: selected,
                        selectedColor: AppColors.primaryViolet,
                        backgroundColor: isDark
                            ? AppColors.darkElevated
                            : const Color(0xFFF1ECFB),
                        side: BorderSide.none,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _activeTab = t.tab),
                      );
                    },
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  child: switch (_activeTab) {
                    _PdfToolTab.imagesToPdf => _buildImagesToPdfTab(isAr, isDark),
                    _PdfToolTab.merge => _buildMergeTab(isAr, isDark),
                    _PdfToolTab.organizeSplit => _buildOrganizeSplitTab(isAr, isDark),
                    _PdfToolTab.compress => _buildCompressTab(isAr, isDark),
                    _PdfToolTab.pdfToImages => _buildPdfToImagesTab(isAr, isDark),
                    _PdfToolTab.extractText => _buildExtractTextTab(isAr, isDark),
                  },
                ),
              ),
            ],
          ),
          if (_busy)
            Positioned.fill(
              child: Container(
                color: Colors.black54,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkSurface : Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: AppColors.primaryViolet),
                        const SizedBox(height: 14),
                        Text(
                          _busyLabel,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCard({required bool isDark, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : const Color(0xFFE7E0F6),
        ),
      ),
      child: child,
    );
  }

  Widget _buildPdfOutputCard({
    required bool isAr,
    required bool isDark,
    required String title,
    required String subtitle,
    required String pdfPath,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primaryViolet.withValues(alpha: isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primaryViolet.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.green, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openPdfReader(pdfPath),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.visibility_rounded, size: 18),
                  label: Text(isAr ? 'فتح في القارئ' : 'Open PDF'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Share.shareXFiles([XFile(pdfPath)]),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: Text(isAr ? 'مشاركة' : 'Share'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------- TAB 1: IMAGES -> PDF ----------

  Widget _buildImagesToPdfTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'إنشاء ملف PDF من الصور' : 'Create PDF from Photos',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'اختر صورك أو صوّر مستنداتك، قصّ الزوايا وطبق فلاتر الماسح الضوئي ورتّب الصفحات.'
                    : 'Pick photos or scan pages, flatten corners, apply scan filters, and reorder.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _pickImagesForPdf(fromCamera: false),
                      style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                      icon: const Icon(Icons.photo_library_rounded, size: 18),
                      label: Text(isAr ? 'إضافة صور' : 'Add Photos'),
                    ),
                  ),
                  if (kIsWeb || Platform.isAndroid || Platform.isIOS) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickImagesForPdf(fromCamera: true),
                        icon: const Icon(Icons.camera_alt_rounded, size: 18),
                        label: Text(isAr ? 'تصوير مستند' : 'Camera Scan'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final opt in [
                    ('a4', 'A4'),
                    ('a5', 'A5'),
                    ('original', isAr ? 'مقاس الصورة الأصلي' : 'Original Size'),
                  ])
                    ChoiceChip(
                      label: Text(opt.$2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: _imgPageSize == opt.$1,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _imgPageSize == opt.$1 ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _imgPageSize = opt.$1),
                    ),
                  FilterChip(
                    label: Text(isAr ? 'هوامش بيضاء' : 'Margins', style: const TextStyle(fontSize: 12)),
                    selected: _imgMargins,
                    selectedColor: AppColors.primaryViolet.withValues(alpha: 0.2),
                    onSelected: (v) => setState(() => _imgMargins = v),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_imgItems.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (int i = 0; i < _imgItems.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isDark ? AppColors.darkBorder : const Color(0xFFE7E0F6)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(_imgItems[i].activePath),
                      width: 64,
                      height: 82,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              isAr ? 'صفحة ${i + 1}' : 'Page ${i + 1}',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                            const Spacer(),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                              onPressed: i > 0
                                  ? () => setState(() {
                                        final it = _imgItems.removeAt(i);
                                        _imgItems.insert(i - 1, it);
                                        _createdImgPdfPath = null;
                                      })
                                  : null,
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                              onPressed: i < _imgItems.length - 1
                                  ? () => setState(() {
                                        final it = _imgItems.removeAt(i);
                                        _imgItems.insert(i + 1, it);
                                        _createdImgPdfPath = null;
                                      })
                                  : null,
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                              onPressed: () => setState(() {
                                _imgItems.removeAt(i);
                                _createdImgPdfPath = null;
                              }),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              avatar: const Icon(Icons.crop_free_rounded, size: 14),
                              label: Text(isAr ? 'تسطيح 4 زوايا' : 'Flatten', style: const TextStyle(fontSize: 11)),
                              onPressed: () => _flattenImageItem(i),
                            ),
                            for (final flt in [
                              ('original', isAr ? 'أصلي' : 'Orig'),
                              ('magic', isAr ? 'سحري' : 'Magic'),
                              ('document', isAr ? 'مستند' : 'Doc'),
                              ('bw', isAr ? 'أبيض/أسود' : 'B&W'),
                            ])
                              ChoiceChip(
                                label: Text(flt.$2, style: const TextStyle(fontSize: 10.5)),
                                selected: _imgItems[i].filterMode == flt.$1,
                                selectedColor: AppColors.primaryViolet,
                                labelStyle: TextStyle(
                                  color: _imgItems[i].filterMode == flt.$1 ? Colors.white : null,
                                ),
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => _applyFilterToImageItem(i, flt.$1),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              onPressed: _buildPdfFromImages,
              style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
              icon: const Icon(Icons.picture_as_pdf_rounded),
              label: Text(
                isAr ? 'إنشاء ملف PDF (${_imgItems.length} صفحة)' : 'Build PDF (${_imgItems.length} pages)',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
        if (_createdImgPdfPath != null)
          _buildPdfOutputCard(
            isAr: isAr,
            isDark: isDark,
            title: isAr ? 'ملف PDF جاهز!' : 'PDF Ready!',
            subtitle: _createdImgPdfPath!.split('/').last,
            pdfPath: _createdImgPdfPath!,
          ),
      ],
    );
  }

  // ---------- TAB 2: MERGE PDFs ----------

  Widget _buildMergeTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'دمج عدة ملفات PDF في ملف واحد' : 'Merge Multiple PDFs',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'دمج فوري بدون فقدان للجودة أو النصوص الأصلية — رتّب الملفات كما تحب.'
                    : 'Lossless vector PDF merge — reorder files freely before merging.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickPdfsToMerge,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  label: Text(isAr ? 'إضافة ملفات PDF' : 'Add PDF Files'),
                ),
              ),
            ],
          ),
        ),
        if (_mergePaths.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (int i = 0; i < _mergePaths.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: isDark ? AppColors.darkBorder : const Color(0xFFE7E0F6)),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: AppColors.primaryViolet.withValues(alpha: 0.14),
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryViolet,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _mergePaths[i].split('/').last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    onPressed: i > 0
                        ? () => setState(() {
                              final p = _mergePaths.removeAt(i);
                              _mergePaths.insert(i - 1, p);
                              _mergeResult = null;
                            })
                        : null,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                    onPressed: i < _mergePaths.length - 1
                        ? () => setState(() {
                              final p = _mergePaths.removeAt(i);
                              _mergePaths.insert(i + 1, p);
                              _mergeResult = null;
                            })
                        : null,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18, color: Colors.redAccent),
                    onPressed: () => setState(() {
                      _mergePaths.removeAt(i);
                      _mergeResult = null;
                    }),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              onPressed: _mergePaths.length >= 2 ? _runMergePdfs : null,
              style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
              icon: const Icon(Icons.merge_type_rounded),
              label: Text(
                isAr ? 'دمج ${_mergePaths.length} ملفات الآن' : 'Merge ${_mergePaths.length} PDFs',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
        if (_mergeResult != null)
          _buildPdfOutputCard(
            isAr: isAr,
            isDark: isDark,
            title: isAr ? 'تم الدمج بنجاح!' : 'Merged Successfully!',
            subtitle:
                '${_mergeResult!.pages} ${isAr ? "صفحة" : "pages"} • ${AdawatToolsService.formatBytes(_mergeResult!.bytes)}',
            pdfPath: _mergeResult!.path,
          ),
      ],
    );
  }

  // ---------- TAB 3: ORGANIZE & SPLIT PDF ----------

  Widget _buildOrganizeSplitTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'تنظيم وتعديل وتقسيم صفحات PDF' : 'Organize, Rotate & Split PDF',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'أعد ترتيب الصفحات، دوّرها 90°، احذف أو كرّر أي صفحة، أو قسّم الملف لصفحات منفصلة.'
                    : 'Reorder, rotate 90°, duplicate, delete pages, or split every page into its own PDF.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickPdfToOrganize,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(
                    _orgSourcePath == null
                        ? (isAr ? 'اختيار ملف PDF' : 'Pick PDF File')
                        : _orgSourcePath!.split('/').last,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_orgPages.isNotEmpty) ...[
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 0.68,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: _orgPages.length,
            itemBuilder: (_, i) {
              final pg = _orgPages[i];
              return Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: isDark ? AppColors.darkBorder : const Color(0xFFE7E0F6)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primaryViolet.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '#${i + 1}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryViolet,
                            ),
                          ),
                        ),
                        if (pg.rotation != 0)
                          Text(
                            '${pg.rotation}°',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        InkWell(
                          onTap: _orgPages.length > 1
                              ? () => setState(() {
                                    _orgPages.removeAt(i);
                                    _orgSavedResult = null;
                                  })
                              : null,
                          child: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Center(
                        child: pg.thumbPath != null
                            ? RotatedBox(
                                quarterTurns: (pg.rotation ~/ 90) % 4,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    File(pg.thumbPath!),
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              )
                            : const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        InkWell(
                          onTap: i > 0
                              ? () => setState(() {
                                    final it = _orgPages.removeAt(i);
                                    _orgPages.insert(i - 1, it);
                                    _orgSavedResult = null;
                                  })
                              : null,
                          child: Icon(
                            Icons.chevron_left_rounded,
                            size: 22,
                            color: i > 0 ? null : Colors.grey.withValues(alpha: 0.4),
                          ),
                        ),
                        InkWell(
                          onTap: () => setState(() {
                            pg.rotation = (pg.rotation + 90) % 360;
                            _orgSavedResult = null;
                          }),
                          child: const Icon(Icons.rotate_right_rounded, size: 20, color: AppColors.primaryViolet),
                        ),
                        InkWell(
                          onTap: () => setState(() {
                            _orgPages.insert(
                              i + 1,
                              _OrgPageItem(
                                originalIndex: pg.originalIndex,
                                rotation: pg.rotation,
                                thumbPath: pg.thumbPath,
                              ),
                            );
                            _orgSavedResult = null;
                          }),
                          child: const Icon(Icons.copy_rounded, size: 18),
                        ),
                        InkWell(
                          onTap: i < _orgPages.length - 1
                              ? () => setState(() {
                                    final it = _orgPages.removeAt(i);
                                    _orgPages.insert(i + 1, it);
                                    _orgSavedResult = null;
                                  })
                              : null,
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 22,
                            color: i < _orgPages.length - 1 ? null : Colors.grey.withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _saveOrganizedPdf,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: Text(isAr ? 'حفظ التعديلات' : 'Save PDF'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _splitAllPages,
                  icon: const Icon(Icons.call_split_rounded, size: 18),
                  label: Text(isAr ? 'تقسيم الكل' : 'Split All'),
                ),
              ),
            ],
          ),
        ],
        if (_orgSavedResult != null)
          _buildPdfOutputCard(
            isAr: isAr,
            isDark: isDark,
            title: isAr ? 'تم حفظ الملف المعدّل!' : 'Edited PDF Saved!',
            subtitle:
                '${_orgSavedResult!.pages} ${isAr ? "صفحة" : "pages"} • ${AdawatToolsService.formatBytes(_orgSavedResult!.bytes)}',
            pdfPath: _orgSavedResult!.path,
          ),
        if (_splitPaths.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildCard(
            isDark: isDark,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAr ? 'تم تقسيم ${_splitPaths.length} صفحة:' : 'Split into ${_splitPaths.length} PDFs:',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _splitPaths.length; i++)
                      ActionChip(
                        avatar: const Icon(Icons.picture_as_pdf_rounded, size: 15, color: AppColors.primaryViolet),
                        label: Text(isAr ? 'صفحة ${i + 1}' : 'Page ${i + 1}'),
                        onPressed: () => _openPdfReader(_splitPaths[i]),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Share.shareXFiles(_splitPaths.map(XFile.new).toList()),
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: Text(isAr ? 'مشاركة كل الملفات' : 'Share All Split PDFs'),
                  ),
                ),
                if (_textScannedHint) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _textUseAiOcr = true);
                        _runExtractText(allPages: _textAllPages);
                      },
                      icon: const Icon(Icons.document_scanner_rounded, size: 18),
                      label: Text(
                        isAr
                            ? 'الملف مصوّر! استخرج النص بالذكاء الاصطناعي AI OCR ✨'
                            : 'Scanned PDF detected! Extract with AI OCR ✨',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ---------- TAB 4: COMPRESS PDF ----------

  Widget _buildCompressTab(bool isAr, bool isDark) {
    final savedPct = (_compressResult != null && _compressResult!.beforeBytes > 0)
        ? ((1 - (_compressResult!.afterBytes / _compressResult!.beforeBytes)) * 100)
            .clamp(0.0, 99.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'ضغط وتصغير حجم ملفات PDF' : 'Compress PDF Size',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'قلّل حجم ملفات PDF للمشاركة السريعة عبر واتساب والبريد مع الحفاظ على وضوح القراءة.'
                    : 'Shrink heavy PDFs for fast sharing while keeping pages readable.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickPdfToCompress,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(
                    _compressSourcePath == null
                        ? (isAr ? 'اختيار ملف PDF للضغط' : 'Pick PDF to Compress')
                        : '${_compressSourcePath!.split('/').last} (${AdawatToolsService.formatBytes(_compressSourceBytes)})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final lv in [
                    ('light', isAr ? 'خفيف (جودة عالية)' : 'Light'),
                    ('balanced', isAr ? 'متوازن (موصى به)' : 'Balanced'),
                    ('strong', isAr ? 'قوي (أصغر حجم)' : 'Strong'),
                  ])
                    ChoiceChip(
                      label: Text(lv.$2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: _compressLevel == lv.$1,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _compressLevel == lv.$1 ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _compressLevel = lv.$1),
                    ),
                ],
              ),
              if (_compressSourcePath != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _runCompressPdf,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                    icon: const Icon(Icons.compress_rounded),
                    label: Text(isAr ? 'ضغط الآن' : 'Compress Now'),
                  ),
                ),
                if (_textScannedHint) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _textUseAiOcr = true);
                        _runExtractText(allPages: _textAllPages);
                      },
                      icon: const Icon(Icons.document_scanner_rounded, size: 18),
                      label: Text(
                        isAr
                            ? 'الملف مصوّر! استخرج النص بالذكاء الاصطناعي AI OCR ✨'
                            : 'Scanned PDF detected! Extract with AI OCR ✨',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_compressResult != null)
          _buildPdfOutputCard(
            isAr: isAr,
            isDark: isDark,
            title: isAr
                ? 'تم التوفير بنسبة ${savedPct.toStringAsFixed(0)}%'
                : 'Saved ${savedPct.toStringAsFixed(0)}%',
            subtitle:
                '${AdawatToolsService.formatBytes(_compressResult!.beforeBytes)}  →  ${AdawatToolsService.formatBytes(_compressResult!.afterBytes)}',
            pdfPath: _compressResult!.path,
          ),
      ],
    );
  }

  // ---------- TAB 5: PDF -> IMAGES ----------

  Widget _buildPdfToImagesTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'تحويل صفحات PDF إلى صور عالية الدقة' : 'Convert PDF Pages to Images',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickPdfForImages,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: Text(
                    _pdf2ImgSourcePath == null
                        ? (isAr ? 'اختيار ملف PDF' : 'Pick PDF File')
                        : '${_pdf2ImgSourcePath!.split('/').last} ($_pdf2ImgPageCount ${isAr ? "صفحة" : "p"})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isAr ? 'الصيغة:' : 'Format:',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in ['png', 'jpg', 'webp'])
                    ChoiceChip(
                      label: Text(f.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w700)),
                      selected: _pdf2ImgFormat == f,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _pdf2ImgFormat == f ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _pdf2ImgFormat = f),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                isAr ? 'الدقة (DPI):' : 'Resolution (DPI):',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final d in [150, 220, 300])
                    ChoiceChip(
                      label: Text('$d DPI', style: const TextStyle(fontWeight: FontWeight.w700)),
                      selected: _pdf2ImgDpi == d,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _pdf2ImgDpi == d ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _pdf2ImgDpi = d),
                    ),
                ],
              ),
              if (_pdf2ImgSourcePath != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _runPdfToImages,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                    icon: const Icon(Icons.burst_mode_rounded),
                    label: Text(isAr ? 'تحويل كل الصفحات لصور' : 'Convert All Pages'),
                  ),
                ),
                if (_textScannedHint) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _textUseAiOcr = true);
                        _runExtractText(allPages: _textAllPages);
                      },
                      icon: const Icon(Icons.document_scanner_rounded, size: 18),
                      label: Text(
                        isAr
                            ? 'الملف مصوّر! استخرج النص بالذكاء الاصطناعي AI OCR ✨'
                            : 'Scanned PDF detected! Extract with AI OCR ✨',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_pdf2ImgOutputs.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildCard(
            isDark: isDark,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAr ? 'تم استخراج ${_pdf2ImgOutputs.length} صورة' : 'Extracted ${_pdf2ImgOutputs.length} images',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 120,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _pdf2ImgOutputs.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(_pdf2ImgOutputs[i]),
                        width: 90,
                        height: 120,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveAllPdfImagesToGallery,
                        style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: Text(isAr ? 'حفظ بالمعرض' : 'Save Gallery'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Share.shareXFiles(_pdf2ImgOutputs.map(XFile.new).toList()),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: Text(isAr ? 'مشاركة الكل' : 'Share All'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ---------- TAB 6: EXTRACT TEXT (PER-PAGE SELECTABLE & SEPARATED) ----------

  Widget _buildExtractTextTab(bool isAr, bool isDark) {
    final arabicRe = RegExp(r'[\u0600-\u06FF]');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildCard(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'استخراج النصوص من PDF (صفحة بصفحة)' : 'Extract PDF Text (Page by Page)',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'اختر الصفحات التي تريد استخراج النص منها أو استخرج الملف بالكامل — وتظهر كل صفحة منفصلة لوحدها مع زر نسخ ومشاركة لكل صفحة.'
                    : 'Choose specific pages or extract the entire file — each page stays cleanly separated with its own Copy & Share.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickPdfForTextExtraction,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: Text(
                    _textSourcePath == null
                        ? (isAr ? 'اختيار ملف PDF' : 'Pick PDF File')
                        : '${_textSourcePath!.split('/').last} ($_textPageCount ${isAr ? 'صفحة' : 'pages'})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (_textSourcePath != null && _textPageCount > 0) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text(
                            isAr ? 'نص رقمي سريع' : 'Fast Digital Text',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
                          ),
                        ),
                        selected: !_textUseAiOcr,
                        selectedColor: AppColors.primaryViolet,
                        labelStyle: TextStyle(color: !_textUseAiOcr ? Colors.white : null),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _textUseAiOcr = false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text(
                            isAr ? 'صور ممسوحة AI OCR' : 'Scanned AI OCR',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
                          ),
                        ),
                        selected: _textUseAiOcr,
                        selectedColor: const Color(0xFF0EA5E9),
                        labelStyle: TextStyle(color: _textUseAiOcr ? Colors.white : null),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _textUseAiOcr = true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text(
                            isAr ? 'كل الملف ($_textPageCount)' : 'All Pages ($_textPageCount)',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                          ),
                        ),
                        selected: _textAllPages,
                        selectedColor: AppColors.primaryViolet,
                        labelStyle: TextStyle(color: _textAllPages ? Colors.white : null),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _textAllPages = true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text(
                            isAr
                                ? 'اختيار صفحات (${_textSelectedPages.length})'
                                : 'Select Pages (${_textSelectedPages.length})',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                          ),
                        ),
                        selected: !_textAllPages,
                        selectedColor: AppColors.primaryViolet,
                        labelStyle: TextStyle(color: !_textAllPages ? Colors.white : null),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _textAllPages = false),
                      ),
                    ),
                  ],
                ),
                if (!_textAllPages) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        isAr ? 'اضغط على أرقام الصفحات لتحديدها:' : 'Tap page numbers to select:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () => setState(() {
                          _textSelectedPages
                            ..clear()
                            ..addAll(List<int>.generate(_textPageCount, (i) => i));
                        }),
                        child: Text(isAr ? 'تحديد الكل' : 'All'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () => setState(() => _textSelectedPages.clear()),
                        child: Text(isAr ? 'مسح' : 'Clear'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 165),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: List.generate(_textPageCount, (idx) {
                          final selected = _textSelectedPages.contains(idx);
                          return FilterChip(
                            label: Text(
                              isAr ? 'ص ${idx + 1}' : 'P${idx + 1}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                                color: selected ? Colors.white : null,
                              ),
                            ),
                            selected: selected,
                            selectedColor: AppColors.primaryViolet,
                            checkmarkColor: Colors.white,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) {
                              setState(() {
                                if (v) {
                                  _textSelectedPages.add(idx);
                                } else {
                                  _textSelectedPages.remove(idx);
                                }
                              });
                            },
                          );
                        }),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: () => _runExtractText(allPages: _textAllPages),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                    icon: const Icon(Icons.text_snippet_rounded, size: 19),
                    label: Text(
                      _textAllPages
                          ? (isAr
                              ? 'استخراج كل الصفحات ($_textPageCount صفحة منفصلة)'
                              : 'Extract All $_textPageCount Pages Separately')
                          : (isAr
                              ? 'استخراج الصفحات المحددة (${_textSelectedPages.length})'
                              : 'Extract Selected Pages (${_textSelectedPages.length})'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                if (_textScannedHint) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _textUseAiOcr = true);
                        _runExtractText(allPages: _textAllPages);
                      },
                      icon: const Icon(Icons.document_scanner_rounded, size: 18),
                      label: Text(
                        isAr
                            ? 'الملف مصوّر! استخرج النص بالذكاء الاصطناعي AI OCR ✨'
                            : 'Scanned PDF detected! Extract with AI OCR ✨',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_extractedPages.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildCard(
            isDark: isDark,
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    color: AppColors.success, size: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isAr
                        ? 'تم استخراج ${_extractedPages.length} صفحة منفصلة'
                        : 'Extracted ${_extractedPages.length} pages separately',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: _formatCombinedExtractedText(isAr)),
                    );
                    _snack(isAr ? 'تم نسخ نص كل الصفحات!' : 'Copied all pages!');
                  },
                  icon: const Icon(Icons.copy_all_rounded, size: 17),
                  label: Text(isAr ? 'نسخ الكل' : 'Copy All'),
                ),
                TextButton.icon(
                  onPressed: _saveAndShareExtractedText,
                  icon: const Icon(Icons.share_rounded, size: 17),
                  label: Text(isAr ? 'TXT' : 'TXT'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          for (final page in _extractedPages) ...[
            _buildCard(
              isDark: isDark,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          isAr ? 'صفحة ${page.pageNumber}' : 'Page ${page.pageNumber}',
                          style: const TextStyle(
                            color: AppColors.primaryViolet,
                            fontWeight: FontWeight.w900,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isAr
                            ? '${page.text.trim().length} حرف'
                            : '${page.text.trim().length} chars',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                      const Spacer(),
                      if (page.text.trim().isNotEmpty) ...[
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: isAr ? 'نسخ هذه الصفحة' : 'Copy this page',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: page.text.trim()));
                            _snack(
                              isAr
                                  ? 'تم نسخ نص صفحة ${page.pageNumber} ✓'
                                  : 'Copied page ${page.pageNumber} ✓',
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: isAr ? 'مشاركة هذه الصفحة' : 'Share this page',
                          onPressed: () {
                            Share.share(
                              page.text.trim(),
                              subject: isAr
                                  ? 'صفحة ${page.pageNumber}'
                                  : 'Page ${page.pageNumber}',
                            );
                          },
                          icon: const Icon(Icons.share_rounded, size: 18),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 280),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkElevated
                          : const Color(0xFFF6F4FB),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: page.text.trim().isEmpty
                        ? Text(
                            isAr
                                ? 'لا يوجد نص رقمي مدمج في هذه الصفحة (قد تكون صورة ممسوحة).'
                                : 'No embedded text found on this page (may be a scanned image).',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          )
                        : SingleChildScrollView(
                            child: SelectableText(
                              page.text.trim(),
                              textDirection: arabicRe.hasMatch(page.text)
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                              style: const TextStyle(fontSize: 13.5, height: 1.55),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}
