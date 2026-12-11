import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../services/adawat_tools_service.dart';

enum _ConverterTab { images, docsToPdf, zipArchive }

class _ConvertedImageResult {
  final String sourceName;
  final String outputPath;
  final String targetFormat;
  final int beforeBytes;
  final int afterBytes;
  final int width;
  final int height;

  const _ConvertedImageResult({
    required this.sourceName,
    required this.outputPath,
    required this.targetFormat,
    required this.beforeBytes,
    required this.afterBytes,
    required this.width,
    required this.height,
  });
}

/// Offline Image & File Format Converter inspired by Adawat:
/// 1. Batch Image Format Converter: JPG, PNG, WEBP, BMP, TIFF, ICO, PDF
///    with quality control, max-edge resize, EXIF strip & before/after size report
/// 2. Document -> PDF Converter: DOCX, TXT, MD, HTML -> A4 PDF with native Arabic RTL support
/// 3. ZIP Archive Studio: Pack multiple files into .zip OR extract any .zip safely
class FileConverterScreen extends StatefulWidget {
  final int initialTabIndex;

  const FileConverterScreen({super.key, this.initialTabIndex = 0});

  @override
  State<FileConverterScreen> createState() => _FileConverterScreenState();
}

class _FileConverterScreenState extends State<FileConverterScreen> {
  late _ConverterTab _activeTab;
  bool _busy = false;
  String _busyLabel = '';

  // 1. Batch Image Converter state
  final List<String> _imageInputs = [];
  String _targetFormat = 'jpg'; // jpg | png | webp | bmp | tiff | ico | pdf
  int _quality = 90;
  int _maxEdge = 0; // 0 = original, 2048, 1280, 800
  final List<_ConvertedImageResult> _convertedResults = [];

  // 2. Document -> PDF state
  String? _docInputPath;
  ({String outputPath, int pageCount, int bytes})? _docPdfResult;

  // 3. ZIP Archive state
  final List<String> _zipSourceFiles = [];
  final TextEditingController _zipNameCtrl = TextEditingController(text: 'warda_files');
  ({String outputPath, int fileCount, int bytes})? _createdZip;
  String? _extractFolder;
  List<String> _extractedFiles = [];

  @override
  void initState() {
    super.initState();
    final idx = widget.initialTabIndex.clamp(0, _ConverterTab.values.length - 1);
    _activeTab = _ConverterTab.values[idx];
  }

  @override
  void dispose() {
    _zipNameCtrl.dispose();
    super.dispose();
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

  // ==================== 1. IMAGE CONVERTER ====================

  Future<void> _pickImagesFromGallery() async {
    try {
      final picker = ImagePicker();
      final files = await picker.pickMultiImage();
      if (files.isEmpty || !mounted) return;
      setState(() {
        _imageInputs.addAll(files.map((e) => e.path));
        _convertedResults.clear();
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _pickImageFilesAny() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'heic', 'heif', 'tif', 'tiff', 'ico'],
        allowMultiple: true,
      );
      if (res == null || res.files.isEmpty || !mounted) return;
      final paths = res.files.map((f) => f.path).whereType<String>().toList();
      if (paths.isEmpty) return;
      setState(() {
        _imageInputs.addAll(paths);
        _convertedResults.clear();
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _convertImagesBatch() async {
    final isAr = AppStrings.of(context).isAr;
    if (_imageInputs.isEmpty) {
      _snack(isAr ? 'اختر صورة واحدة على الأقل' : 'Pick at least one image');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = isAr
          ? 'جاري تحويل ${_imageInputs.length} صورة إلى ${_targetFormat.toUpperCase()}...'
          : 'Converting ${_imageInputs.length} image(s) to ${_targetFormat.toUpperCase()}...';
      _convertedResults.clear();
    });
    try {
      final outDir = await AdawatToolsService.getOutputDirectory(subFolder: 'converted');
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final ext = _targetFormat == 'tiff' ? 'tif' : _targetFormat;
      final results = <_ConvertedImageResult>[];

      for (int i = 0; i < _imageInputs.length; i++) {
        final src = _imageInputs[i];
        final base = _baseName(src);
        final outPath = '${outDir.path}/${base}_${stamp}_$i.$ext';
        final r = await AdawatToolsService.convertImage(
          inputPath: src,
          outputPath: outPath,
          targetFormat: _targetFormat,
          quality: _quality,
          maxEdge: _maxEdge,
        );
        results.add(
          _ConvertedImageResult(
            sourceName: src.split('/').last,
            outputPath: r.outputPath,
            targetFormat: _targetFormat,
            beforeBytes: r.beforeBytes,
            afterBytes: r.afterBytes,
            width: r.width,
            height: r.height,
          ),
        );
      }

      if (!mounted) return;
      setState(() => _convertedResults.addAll(results));
      _snack(
        isAr
            ? 'تم تحويل ${results.length} صورة إلى ${_targetFormat.toUpperCase()} بنجاح!'
            : 'Converted ${results.length} image(s) to ${_targetFormat.toUpperCase()}!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveConvertedToGallery() async {
    final isAr = AppStrings.of(context).isAr;
    final saveable = _convertedResults
        .where((r) => r.targetFormat == 'jpg' || r.targetFormat == 'png' || r.targetFormat == 'webp')
        .toList();
    if (saveable.isEmpty) return;
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري الحفظ في المعرض...' : 'Saving to Gallery...';
    });
    try {
      for (final r in saveable) {
        await Gal.putImage(r.outputPath, album: 'warda editor');
      }
      _snack(
        isAr
            ? 'تم حفظ ${saveable.length} صورة في معرض الصور!'
            : 'Saved ${saveable.length} image(s) to Gallery!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ==================== 2. DOCS -> PDF ====================

  Future<void> _pickDocumentAndConvert() async {
    final isAr = AppStrings.of(context).isAr;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['docx', 'txt', 'md', 'html', 'htm'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _docInputPath = path;
        _docPdfResult = null;
        _busy = true;
        _busyLabel = isAr ? 'جاري تحويل المستند إلى PDF...' : 'Converting document to PDF...';
      });

      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/${_baseName(path)}_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final result = await AdawatToolsService.documentToPdf(
        inputPath: path,
        outputPath: outPath,
      );

      if (!mounted) return;
      setState(() {
        _docPdfResult = result;
        _busy = false;
      });
      _snack(
        isAr
            ? 'تم تحويل المستند إلى PDF (${result.pageCount} صفحة)!'
            : 'Converted document to PDF (${result.pageCount} pages)!',
      );
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('$e', error: true);
    }
  }

  // ==================== 3. ZIP ARCHIVE ====================

  Future<void> _pickFilesForZip() async {
    try {
      final res = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (res == null || res.files.isEmpty || !mounted) return;
      final paths = res.files.map((f) => f.path).whereType<String>().toList();
      if (paths.isEmpty) return;
      setState(() {
        _zipSourceFiles.addAll(paths);
        _createdZip = null;
      });
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _createZipArchive() async {
    final isAr = AppStrings.of(context).isAr;
    if (_zipSourceFiles.isEmpty) {
      _snack(isAr ? 'اختر ملفات أولًا للضغط' : 'Pick files to compress first');
      return;
    }
    setState(() {
      _busy = true;
      _busyLabel = isAr ? 'جاري إنشاء ملف ZIP...' : 'Creating ZIP archive...';
    });
    try {
      final archive = Archive();
      final usedNames = <String, int>{};
      for (final p in _zipSourceFiles) {
        final f = File(p);
        if (!await f.exists()) continue;
        final bytes = await f.readAsBytes();
        var name = p.split('/').last;
        final count = usedNames[name] ?? 0;
        usedNames[name] = count + 1;
        if (count > 0) {
          final dot = name.lastIndexOf('.');
          name = dot > 0
              ? '${name.substring(0, dot)}_$count${name.substring(dot)}'
              : '${name}_$count';
        }
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
      }

      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null) throw Exception('ZIP encode failed');

      final rawName = _zipNameCtrl.text
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_\u0600-\u06FF-]'), '_');
      final safeName = rawName.isEmpty ? 'warda_archive' : rawName;
      final outDir = await AdawatToolsService.getOutputDirectory();
      final outPath =
          '${outDir.path}/${safeName}_${DateTime.now().millisecondsSinceEpoch}.zip';
      await File(outPath).writeAsBytes(zipBytes, flush: true);

      if (!mounted) return;
      setState(() {
        _createdZip = (
          outputPath: outPath,
          fileCount: archive.length,
          bytes: zipBytes.length,
        );
      });
      _snack(
        isAr
            ? 'تم ضغط ${archive.length} ملف في أرشيف ZIP!'
            : 'Packed ${archive.length} files into ZIP!',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndExtractZip() async {
    final isAr = AppStrings.of(context).isAr;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['zip'],
        allowMultiple: false,
      );
      final path = res?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _busy = true;
        _busyLabel = isAr ? 'جاري فك ضغط ملف ZIP...' : 'Extracting ZIP archive...';
        _extractedFiles = [];
        _extractFolder = null;
      });

      final bytes = await File(path).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final folderName = 'unzipped_${_baseName(path)}_${DateTime.now().millisecondsSinceEpoch}';
      final outDir = await AdawatToolsService.getOutputDirectory(subFolder: folderName);
      final extracted = <String>[];

      for (final file in archive) {
        if (!file.isFile) continue;
        // Prevent zip-slip path traversal
        final sanitized = file.name
            .replaceAll('\\', '/')
            .split('/')
            .where((seg) => seg.isNotEmpty && seg != '..' && seg != '.')
            .join('/');
        if (sanitized.isEmpty) continue;
        final outFile = File('${outDir.path}/$sanitized');
        await outFile.parent.create(recursive: true);
        final content = file.content as List<int>;
        await outFile.writeAsBytes(content, flush: true);
        extracted.add(outFile.path);
      }

      if (!mounted) return;
      setState(() {
        _extractFolder = outDir.path;
        _extractedFiles = extracted;
        _busy = false;
      });
      _snack(
        isAr
            ? 'تم استخراج ${extracted.length} ملف بنجاح!'
            : 'Extracted ${extracted.length} files!',
      );
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('$e', error: true);
    }
  }

  // ==================== UI BUILD ====================

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkBackground : const Color(0xFFF7F5FC);

    final tabs = <({_ConverterTab tab, String label, IconData icon})>[
      (tab: _ConverterTab.images, label: isAr ? 'تحويل الصور' : 'Image Formats', icon: Icons.transform_rounded),
      (tab: _ConverterTab.docsToPdf, label: isAr ? 'مستند → PDF' : 'Doc → PDF', icon: Icons.description_rounded),
      (tab: _ConverterTab.zipArchive, label: isAr ? 'ضغط وفك ZIP' : 'ZIP Archive', icon: Icons.folder_zip_rounded),
    ];

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
        elevation: 0,
        title: Text(
          isAr ? 'محوّل الصيغ والملفات' : 'File & Format Converter',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Container(
                color: isDark ? AppColors.darkSurface : Colors.white,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: Row(
                  children: [
                    for (int i = 0; i < tabs.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _activeTab = tabs[i].tab),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                            decoration: BoxDecoration(
                              color: _activeTab == tabs[i].tab
                                  ? AppColors.primaryViolet
                                  : (isDark
                                      ? AppColors.darkElevated
                                      : const Color(0xFFF1ECFB)),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  tabs[i].icon,
                                  size: 18,
                                  color: _activeTab == tabs[i].tab
                                      ? Colors.white
                                      : AppColors.primaryViolet,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  tabs[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: _activeTab == tabs[i].tab
                                        ? Colors.white
                                        : (isDark ? Colors.white : const Color(0xFF1F1933)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  child: switch (_activeTab) {
                    _ConverterTab.images => _buildImagesTab(isAr, isDark),
                    _ConverterTab.docsToPdf => _buildDocsToPdfTab(isAr, isDark),
                    _ConverterTab.zipArchive => _buildZipTab(isAr, isDark),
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
                        Text(_busyLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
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

  Widget _card({required bool isDark, required Widget child}) {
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

  // ---------- TAB 1: IMAGES FORMAT CONVERTER ----------

  Widget _buildImagesTab(bool isAr, bool isDark) {
    final formats = const ['jpg', 'png', 'webp', 'bmp', 'tiff', 'ico', 'pdf'];
    final showQuality = _targetFormat == 'jpg' || _targetFormat == 'webp' || _targetFormat == 'pdf';
    final hasGallerySaveable = _convertedResults.any(
      (r) => r.targetFormat == 'jpg' || r.targetFormat == 'png' || r.targetFormat == 'webp',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _card(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'تحويل صيغ الصور (دفعة واحدة بدون إنترنت)' : 'Offline Batch Image Converter',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'حوّل أي عدد من الصور إلى JPG وPNG وWEBP وBMP وTIFF وICO وPDF مع ضبط الجودة والمقاس وتنظيف بيانات EXIF تلقائيًا.'
                    : 'Convert images to JPG, PNG, WEBP, BMP, TIFF, ICO or PDF with quality, resize & EXIF cleanup.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _pickImagesFromGallery,
                      style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                      icon: const Icon(Icons.photo_library_rounded, size: 18),
                      label: Text(isAr ? 'من المعرض' : 'Gallery'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickImageFilesAny,
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(isAr ? 'ملفات صور' : 'Any File'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                isAr ? 'الصيغة المطلوبة:' : 'Target Format:',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final f in formats)
                    ChoiceChip(
                      label: Text(f.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                      selected: _targetFormat == f,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _targetFormat == f ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _targetFormat = f;
                        _convertedResults.clear();
                      }),
                    ),
                ],
              ),
              if (showQuality) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      isAr ? 'الجودة: $_quality%' : 'Quality: $_quality%',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                    Expanded(
                      child: Slider(
                        value: _quality.toDouble(),
                        min: 40,
                        max: 100,
                        divisions: 12,
                        activeColor: AppColors.primaryViolet,
                        onChanged: (v) => setState(() => _quality = v.round()),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Text(
                isAr ? 'أقصى طول للضلع (اختياري):' : 'Max Edge Resize (optional):',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final edge in [
                    (0, isAr ? 'المقاس الأصلي' : 'Original'),
                    (2048, '2048px'),
                    (1280, '1280px'),
                    (800, '800px'),
                  ])
                    ChoiceChip(
                      label: Text(edge.$2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: _maxEdge == edge.$1,
                      selectedColor: AppColors.primaryViolet,
                      labelStyle: TextStyle(color: _maxEdge == edge.$1 ? Colors.white : null),
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _maxEdge = edge.$1),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (_imageInputs.isNotEmpty) ...[
          const SizedBox(height: 12),
          _card(
            isDark: isDark,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      isAr
                          ? 'الصور المحددة (${_imageInputs.length})'
                          : 'Selected Images (${_imageInputs.length})',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() {
                        _imageInputs.clear();
                        _convertedResults.clear();
                      }),
                      child: Text(isAr ? 'مسح الكل' : 'Clear'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 76,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _imageInputs.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(_imageInputs[i]),
                            width: 76,
                            height: 76,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              width: 76,
                              height: 76,
                              color: AppColors.primaryViolet.withValues(alpha: 0.14),
                              child: const Icon(Icons.image_rounded, color: AppColors.primaryViolet),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: InkWell(
                            onTap: () => setState(() {
                              _imageInputs.removeAt(i);
                              _convertedResults.clear();
                            }),
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close, size: 14, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _convertImagesBatch,
                    style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                    icon: const Icon(Icons.bolt_rounded),
                    label: Text(
                      isAr
                          ? 'تحويل ${_imageInputs.length} صورة إلى ${_targetFormat.toUpperCase()}'
                          : 'Convert ${_imageInputs.length} to ${_targetFormat.toUpperCase()}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_convertedResults.isNotEmpty) ...[
          const SizedBox(height: 12),
          _card(
            isDark: isDark,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAr ? 'النتائج المحوّلة' : 'Converted Files',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
                const SizedBox(height: 8),
                for (final r in _convertedResults)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkElevated : const Color(0xFFF6F4FB),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Colors.green, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                r.outputPath.split('/').last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                              ),
                              Text(
                                '${AdawatToolsService.formatBytes(r.beforeBytes)} → ${AdawatToolsService.formatBytes(r.afterBytes)}  •  ${r.width}×${r.height}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (r.targetFormat == 'pdf')
                          IconButton(
                            icon: const Icon(Icons.visibility_rounded, color: AppColors.primaryViolet),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PdfReaderScreen(filePath: r.outputPath),
                              ),
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.share_rounded, size: 19),
                          onPressed: () => Share.shareXFiles([XFile(r.outputPath)]),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (hasGallerySaveable) ...[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _saveConvertedToGallery,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: Text(isAr ? 'حفظ بالمعرض' : 'Save Gallery'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Share.shareXFiles(
                          _convertedResults.map((e) => XFile(e.outputPath)).toList(),
                        ),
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

  // ---------- TAB 2: DOCUMENTS -> PDF ----------

  Widget _buildDocsToPdfTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _card(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'تحويل المستندات إلى PDF' : 'Convert Documents to PDF',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 6),
              Text(
                isAr
                    ? 'يدعم ملفات Word (DOCX) وملفات النص (TXT) وMarkdown (MD) وصفحات HTML — تحويل محلي سريع مع دعم كامل للغة العربية RTL.'
                    : 'Supports Word (DOCX), TXT, Markdown (MD), and HTML — offline conversion with full Arabic RTL shaping.',
                style: TextStyle(fontSize: 12.5, color: isDark ? Colors.white70 : Colors.black54, height: 1.45),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: const [
                  Chip(label: Text('DOCX → PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                  Chip(label: Text('TXT → PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                  Chip(label: Text('MD → PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                  Chip(label: Text('HTML → PDF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: _pickDocumentAndConvert,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(
                    _docInputPath == null
                        ? (isAr ? 'اختيار مستند وتحويله لـ PDF' : 'Pick Document & Convert')
                        : _docInputPath!.split('/').last,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_docPdfResult != null) ...[
          const SizedBox(height: 14),
          Container(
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
                          Text(
                            isAr ? 'ملف PDF جاهز!' : 'PDF Ready!',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            '${_docPdfResult!.pageCount} ${isAr ? "صفحة" : "pages"} • ${AdawatToolsService.formatBytes(_docPdfResult!.bytes)}',
                            style: TextStyle(
                              fontSize: 12,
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
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PdfReaderScreen(filePath: _docPdfResult!.outputPath),
                          ),
                        ),
                        style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                        icon: const Icon(Icons.visibility_rounded, size: 18),
                        label: Text(isAr ? 'فتح في القارئ' : 'Open PDF'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Share.shareXFiles([XFile(_docPdfResult!.outputPath)]),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: Text(isAr ? 'مشاركة' : 'Share'),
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

  // ---------- TAB 3: ZIP ARCHIVE ----------

  Widget _buildZipTab(bool isAr, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Pack files into ZIP
        _card(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'ضغط ملفات في أرشيف ZIP' : 'Pack Files into ZIP',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _zipNameCtrl,
                decoration: InputDecoration(
                  labelText: isAr ? 'اسم الأرشيف' : 'Archive Name',
                  suffixText: '.zip',
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickFilesForZip,
                      icon: const Icon(Icons.attach_file_rounded, size: 18),
                      label: Text(isAr ? 'إضافة ملفات (${_zipSourceFiles.length})' : 'Add Files (${_zipSourceFiles.length})'),
                    ),
                  ),
                  if (_zipSourceFiles.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _createZipArchive,
                        style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                        icon: const Icon(Icons.folder_zip_rounded, size: 18),
                        label: Text(isAr ? 'إنشاء ZIP' : 'Create ZIP'),
                      ),
                    ),
                  ],
                ],
              ),
              if (_createdZip != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle_rounded, color: Colors.green),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_createdZip!.outputPath.split('/').last}\n${_createdZip!.fileCount} ${isAr ? "ملف" : "files"} • ${AdawatToolsService.formatBytes(_createdZip!.bytes)}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.share_rounded, color: AppColors.primaryViolet),
                        onPressed: () => Share.shareXFiles([XFile(_createdZip!.outputPath)]),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Extract ZIP
        _card(
          isDark: isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'فك ضغط ملف ZIP' : 'Extract ZIP Archive',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                isAr
                    ? 'اختر أي ملف مضغوط لاستخراج محتوياته مباشرة في مجلد Downloads/warda_editor.'
                    : 'Pick any .zip file to extract all contents safely to Downloads/warda_editor.',
                style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pickAndExtractZip,
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                  icon: const Icon(Icons.unarchive_rounded),
                  label: Text(isAr ? 'اختيار وفك ضغط ZIP' : 'Pick & Extract ZIP'),
                ),
              ),
              if (_extractedFiles.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  isAr
                      ? 'تم استخراج ${_extractedFiles.length} ملف في:\n${_extractFolder ?? ""}'
                      : 'Extracted ${_extractedFiles.length} file(s) to:\n${_extractFolder ?? ""}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 8),
                for (final f in _extractedFiles.take(15))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.insert_drive_file_rounded, color: AppColors.primaryViolet, size: 20),
                    title: Text(
                      f.split('/').last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (f.toLowerCase().endsWith('.pdf'))
                          IconButton(
                            icon: const Icon(Icons.visibility_rounded, size: 19, color: AppColors.primaryViolet),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => PdfReaderScreen(filePath: f)),
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.share_rounded, size: 19),
                          onPressed: () => Share.shareXFiles([XFile(f)]),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
