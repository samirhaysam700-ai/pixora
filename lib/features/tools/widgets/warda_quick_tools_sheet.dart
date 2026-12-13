import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../screens/file_converter_screen.dart';
import '../screens/id_card_scanner_screen.dart';
import '../screens/image_ocr_screen.dart';
import '../screens/pdf_tools_screen.dart';
import '../services/adawat_tools_service.dart';

/// Opens warda editor's signature Royal-Violet Floating Quick-Tools Sheet
/// for an image (from an open project / active photo layer).
Future<void> showWardaQuickToolsForImage(
  BuildContext context, {
  required String imagePath,
  String? title,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _WardaQuickToolsSheet(
      isPdf: false,
      filePath: imagePath,
      title: title,
    ),
  );
}

/// Opens warda editor's signature Royal-Violet Floating Quick-Tools Sheet
/// for the currently open PDF file inside PdfReaderScreen.
Future<void> showWardaQuickToolsForPdf(
  BuildContext context, {
  required String pdfPath,
  String? title,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _WardaQuickToolsSheet(
      isPdf: true,
      filePath: pdfPath,
      title: title,
    ),
  );
}

class _WardaQuickToolsSheet extends StatefulWidget {
  final bool isPdf;
  final String filePath;
  final String? title;

  const _WardaQuickToolsSheet({
    required this.isPdf,
    required this.filePath,
    this.title,
  });

  @override
  State<_WardaQuickToolsSheet> createState() => _WardaQuickToolsSheetState();
}

class _WardaQuickToolsSheetState extends State<_WardaQuickToolsSheet> {
  String _imgFmt = 'jpg';
  int _imgQuality = 88;
  bool _busy = false;
  String _busyText = '';

  String? _resultSummary;
  List<String> _resultFiles = [];
  bool _resultIsPdf = false;
  bool _resultIsImage = false;

  String get _baseName {
    final raw = (widget.title?.trim().isNotEmpty == true)
        ? widget.title!.trim()
        : widget.filePath.split('/').last;
    final dot = raw.lastIndexOf('.');
    final clean = (dot > 0 ? raw.substring(0, dot) : raw)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\u0600-\u06FF-]'), '_');
    return clean.isEmpty ? 'warda_file' : clean;
  }

  void _snack(String msg, {bool err = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: err ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _convertImage({required String fmt, required int quality, int maxEdge = 0}) async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري التحويل إلى ${fmt.toUpperCase()}...' : 'Converting to ${fmt.toUpperCase()}...';
      _resultSummary = null;
      _resultFiles = [];
    });
    try {
      final dir = await AdawatToolsService.getOutputDirectory(subFolder: 'converted');
      final ext = fmt == 'tiff' ? 'tif' : fmt;
      final outPath = '${dir.path}/$_baseName.$ext';
      final res = await AdawatToolsService.convertImage(
        inputPath: widget.filePath,
        outputPath: outPath,
        targetFormat: fmt,
        quality: quality,
        maxEdge: maxEdge,
      );
      final savedPct = (res.beforeBytes > 0 && res.afterBytes < res.beforeBytes)
          ? (((res.beforeBytes - res.afterBytes) * 100) / res.beforeBytes).round()
          : 0;
      if (!mounted) return;
      setState(() {
        _resultFiles = [res.outputPath];
        _resultIsPdf = fmt == 'pdf';
        _resultIsImage = fmt == 'jpg' || fmt == 'png' || fmt == 'webp';
        _resultSummary = isAr
            ? 'تم التحويل إلى ${fmt.toUpperCase()} ✓\n${AdawatToolsService.formatBytes(res.beforeBytes)} → ${AdawatToolsService.formatBytes(res.afterBytes)}${savedPct > 0 ? " (توفير $savedPct%)" : ""}'
            : 'Converted to ${fmt.toUpperCase()} ✓\n${AdawatToolsService.formatBytes(res.beforeBytes)} → ${AdawatToolsService.formatBytes(res.afterBytes)}${savedPct > 0 ? " ($savedPct% smaller)" : ""}';
      });
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compressPdf(String level) async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري ضغط ملف PDF...' : 'Compressing PDF...';
      _resultSummary = null;
      _resultFiles = [];
    });
    try {
      final dir = await AdawatToolsService.getOutputDirectory();
      final outPath = '${dir.path}/${_baseName}_compressed.pdf';
      final res = await AdawatToolsService.compressPdf(
        inputPath: widget.filePath,
        outputPath: outPath,
        level: level,
      );
      final savedPct = (res.beforeBytes > 0 && res.afterBytes < res.beforeBytes)
          ? (((res.beforeBytes - res.afterBytes) * 100) / res.beforeBytes).round()
          : 0;
      if (!mounted) return;
      setState(() {
        _resultFiles = [res.outputPath];
        _resultIsPdf = true;
        _resultIsImage = false;
        _resultSummary = isAr
            ? 'تم ضغط PDF بنجاح ✓\n${AdawatToolsService.formatBytes(res.beforeBytes)} → ${AdawatToolsService.formatBytes(res.afterBytes)}${savedPct > 0 ? " (توفير $savedPct%)" : ""}'
            : 'PDF Compressed ✓\n${AdawatToolsService.formatBytes(res.beforeBytes)} → ${AdawatToolsService.formatBytes(res.afterBytes)}${savedPct > 0 ? " ($savedPct% saved)" : ""}';
      });
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pdfToImages(String fmt) async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري تحويل الصفحات إلى ${fmt.toUpperCase()}...' : 'Rendering ${fmt.toUpperCase()} pages...';
      _resultSummary = null;
      _resultFiles = [];
    });
    try {
      final dir = await AdawatToolsService.getOutputDirectory(
        subFolder: 'pdf_imgs_${_baseName}_${DateTime.now().millisecondsSinceEpoch}',
      );
      final files = await AdawatToolsService.pdfToImages(
        inputPath: widget.filePath,
        outputDir: dir.path,
        format: fmt,
        quality: 92,
        dpi: 220,
      );
      if (!mounted) return;
      setState(() {
        _resultFiles = files;
        _resultIsPdf = false;
        _resultIsImage = true;
        _resultSummary = isAr
            ? 'تم استخراج ${files.length} صورة (${fmt.toUpperCase()}) بنجاح ✓'
            : 'Extracted ${files.length} ${fmt.toUpperCase()} images ✓';
      });
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _splitPdf() async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري تقسيم الصفحات...' : 'Splitting PDF...';
      _resultSummary = null;
      _resultFiles = [];
    });
    try {
      final dir = await AdawatToolsService.getOutputDirectory(
        subFolder: 'split_${_baseName}_${DateTime.now().millisecondsSinceEpoch}',
      );
      final files = await AdawatToolsService.splitPdf(
        inputPath: widget.filePath,
        outputDir: dir.path,
      );
      if (!mounted) return;
      setState(() {
        _resultFiles = files;
        _resultIsPdf = true;
        _resultIsImage = false;
        _resultSummary = isAr
            ? 'تم تقسيم الملف إلى ${files.length} ملف PDF منفصل ✓'
            : 'Split into ${files.length} PDF files ✓';
      });
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _extractText() async {
    final isAr = AppStrings.of(context).isAr;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري استخراج النص...' : 'Extracting text...';
      _resultSummary = null;
      _resultFiles = [];
    });
    try {
      final text = await AdawatToolsService.extractPdfText(widget.filePath);
      if (!mounted) return;
      if (text.trim().isEmpty) {
        if (!mounted) return;
        Navigator.pop(context);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PdfToolsScreen(
              initialTabIndex: 5,
              initialPdfPath: widget.filePath,
            ),
          ),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: text));
      final dir = await AdawatToolsService.getOutputDirectory();
      final outTxt = File('${dir.path}/${_baseName}_text.txt');
      await outTxt.writeAsString(text, flush: true);
      setState(() {
        _resultFiles = [outTxt.path];
        _resultIsPdf = false;
        _resultIsImage = false;
        _resultSummary = isAr
            ? 'تم استخراج ونسخ ${text.length} حرف إلى الحافظة وحفظه كملف TXT ✓'
            : 'Extracted & copied ${text.length} chars to clipboard ✓';
      });
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveResultsToGallery() async {
    final isAr = AppStrings.of(context).isAr;
    if (_resultFiles.isEmpty) return;
    setState(() {
      _busy = true;
      _busyText = isAr ? 'جاري الحفظ في المعرض...' : 'Saving to Gallery...';
    });
    try {
      for (final f in _resultFiles) {
        await Gal.putImage(f, album: 'warda editor');
      }
      _snack(isAr ? 'تم الحفظ في المعرض ✓' : 'Saved to Gallery ✓');
    } catch (e) {
      _snack('$e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fileSize = File(widget.filePath).existsSync()
        ? AdawatToolsService.formatBytes(File(widget.filePath).lengthSync())
        : '';

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 40, 10, 10),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              // Signature Royal Violet Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  gradient: AppColors.canvaHeaderGradient,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.bolt_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAr ? 'أدوات warda السريعة' : 'warda Quick Tools',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 14.5,
                            ),
                          ),
                          Text(
                            '${widget.title ?? widget.filePath.split('/').last}${fileSize.isNotEmpty ? " • $fileSize" : ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (_busy)
                Container(
                  padding: const EdgeInsets.all(14),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: AppColors.primaryViolet,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _busyText,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),

              if (_resultSummary != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: isDark ? 0.16 : 0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.success.withValues(alpha: 0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _resultSummary!,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (_resultFiles.isNotEmpty)
                            FilledButton.icon(
                              onPressed: () => Share.shareXFiles(
                                _resultFiles.map(XFile.new).toList(),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.primaryViolet,
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.share_rounded, size: 16),
                              label: Text(isAr ? 'مشاركة' : 'Share'),
                            ),
                          if (_resultIsImage)
                            OutlinedButton.icon(
                              onPressed: _saveResultsToGallery,
                              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                              icon: const Icon(Icons.save_alt_rounded, size: 16),
                              label: Text(isAr ? 'حفظ بالمعرض' : 'Gallery'),
                            ),
                          if (_resultIsPdf && _resultFiles.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () {
                                final p = _resultFiles.first;
                                Navigator.pop(context);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => PdfReaderScreen(filePath: p),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                              icon: const Icon(Icons.visibility_rounded, size: 16),
                              label: Text(isAr ? 'فتح PDF' : 'Open PDF'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

              if (widget.isPdf) ...[
                Text(
                  isAr ? 'ضغط وتصغير حجم PDF' : 'Compress PDF',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    for (final lv in [
                      ('light', isAr ? 'خفيف' : 'Light'),
                      ('balanced', isAr ? 'متوازن' : 'Balanced'),
                      ('strong', isAr ? 'قوي' : 'Strong'),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: FilledButton.tonal(
                            onPressed: _busy ? null : () => _compressPdf(lv.$1),
                            child: Text(lv.$2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  isAr ? 'تحويل وأدوات PDF الفورية' : 'Instant PDF Actions',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.burst_mode_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'تحويل لصور PNG' : 'To PNG'),
                      onPressed: _busy ? null : () => _pdfToImages('png'),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.image_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'تحويل لصور JPG' : 'To JPG'),
                      onPressed: _busy ? null : () => _pdfToImages('jpg'),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.call_split_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'تقسيم الصفحات' : 'Split Pages'),
                      onPressed: _busy ? null : _splitPdf,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.text_snippet_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'استخراج النص' : 'Extract Text'),
                      onPressed: _busy ? null : _extractText,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.auto_awesome_mosaic_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'استوديو أدوات PDF' : 'Full PDF Studio'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const PdfToolsScreen()),
                        );
                      },
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  isAr ? 'تحويل صيغة وضغط فوري' : 'Instant Format & Compression',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final f in const ['jpg', 'png', 'webp', 'bmp', 'tiff', 'ico', 'pdf'])
                      ChoiceChip(
                        label: Text(f.toUpperCase(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                        selected: _imgFmt == f,
                        selectedColor: AppColors.primaryViolet,
                        labelStyle: TextStyle(color: _imgFmt == f ? Colors.white : null),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _imgFmt = f),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final q in [(92, '92%'), (75, '75%'), (55, '55%')])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ChoiceChip(
                            label: Center(
                              child: Text(
                                isAr ? 'جودة ${q.$2}' : 'Q ${q.$2}',
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            selected: _imgQuality == q.$1,
                            selectedColor: AppColors.primaryViolet.withValues(alpha: 0.22),
                            showCheckmark: false,
                            onSelected: (_) => setState(() => _imgQuality = q.$1),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _convertImage(fmt: _imgFmt, quality: _imgQuality),
                        style: FilledButton.styleFrom(backgroundColor: AppColors.primaryViolet),
                        icon: const Icon(Icons.transform_rounded, size: 17),
                        label: Text(
                          isAr ? 'تحويل لـ ${_imgFmt.toUpperCase()}' : 'Convert ${_imgFmt.toUpperCase()}',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _convertImage(fmt: 'jpg', quality: 62, maxEdge: 1600),
                        icon: const Icon(Icons.compress_rounded, size: 17),
                        label: Text(
                          isAr ? 'ضغط سريع' : 'Fast Compress',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  isAr ? 'إرسال لأدوات warda' : 'Send to warda Studio',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.text_fields_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'استخراج النص (OCR)' : 'Extract Text (OCR)'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ImageOcrScreen(initialImagePath: widget.filePath),
                          ),
                        );
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.portrait_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'ورقة صور 4×6' : '4×6 ID Sheet'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => IdCardScannerScreen(
                              initialImagePath: widget.filePath,
                              initialPresetIndex: 2,
                            ),
                          ),
                        );
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.document_scanner_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'ماسح المستندات' : 'Doc Scanner'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => IdCardScannerScreen(
                              initialImagePath: widget.filePath,
                              initialPresetIndex: 0,
                            ),
                          ),
                        );
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.crop_free_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'تسطيح 4 زوايا' : 'Flatten Corners'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PerspectiveCropScreen(imagePath: widget.filePath),
                          ),
                        );
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.folder_zip_rounded, size: 16, color: AppColors.primaryViolet),
                      label: Text(isAr ? 'محوّل الصيغ وZIP' : 'Full Converter'),
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const FileConverterScreen()),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
