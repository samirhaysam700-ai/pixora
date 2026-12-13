import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_page.dart';
import '../../editor/models/editor_state.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/cutout_studio_screen.dart';
import '../../editor/screens/editor_screen.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../services/adawat_tools_service.dart';

enum _ScanPreset {
  document, // Multi-page A4 Document Scanner (CamScanner style)
  idCard, // Front & Back ID Card (8.56 x 5.4 cm on A4)
  photo4x6Sheet10x15, // 4x Personal ID Photos (4.0 x 6.0 cm) on 10x15 cm paper
  photo4x6A4, // 16x Personal ID Photos (4.0 x 6.0 cm) on A4 paper
  license, // Front & Back License (8.56 x 5.4 cm on A4)
  passport, // Passport spread (12.5 x 8.8 cm on A4)
  businessSheet, // 8x Business Cards (9.0 x 5.0 cm) on A4
  singleCard, // Single card / flattened photo
}

class _ScannedDocPage {
  String rawPath;
  String? filteredPath;

  _ScannedDocPage({required this.rawPath});

  String get displayPath => filteredPath ?? rawPath;
}

/// CamScanner-Style All-In-One Scanner Studio for warda editor:
/// 1. Multi-Page Documents (A4) with auto 4-corner detection & flatten + scan filters
/// 2. Personal 4×6 cm Studio ID Photos (4 on 10×15 cm OR 16 on A4) with cut lines + AI BG swap!
/// 3. Personal ID Cards, Licenses, Passports (Front & Back) & 8× Business Cards on exact cm A4!
class IdCardScannerScreen extends ConsumerStatefulWidget {
  final String? initialImagePath;
  final int initialPresetIndex;

  const IdCardScannerScreen({
    super.key,
    this.initialImagePath,
    this.initialPresetIndex = 0,
  });

  @override
  ConsumerState<IdCardScannerScreen> createState() =>
      _IdCardScannerScreenState();
}

class _IdCardScannerScreenState extends ConsumerState<IdCardScannerScreen> {
  late _ScanPreset _preset;
  String _scanMode = 'magic'; // original | magic | document | bw
  bool _enableWatermark = false;
  bool _showCutLines = true;
  Color _photo4x6Bg = Colors.white;
  final TextEditingController _watermarkCtrl = TextEditingController(
    text: 'نسخة للاستخدام الشخصي فقط',
  );

  // Card / 4x6 photo state
  String? _frontRawPath;
  String? _backRawPath;
  String? _frontFilteredPath;
  String? _backFilteredPath;

  // Multi-page Document Scanner state
  final List<_ScannedDocPage> _docPages = [];
  int _activeDocIndex = 0;

  bool _processing = false;

  bool get _isDocumentMode => _preset == _ScanPreset.document;
  bool get _is4x6Mode =>
      _preset == _ScanPreset.photo4x6Sheet10x15 ||
      _preset == _ScanPreset.photo4x6A4;

  bool get _needsBackSide =>
      _preset == _ScanPreset.idCard ||
      _preset == _ScanPreset.license ||
      _preset == _ScanPreset.passport;

  ({double wCm, double hCm}) get _cardDimsCm => switch (_preset) {
        _ScanPreset.idCard => (wCm: 8.56, hCm: 5.4),
        _ScanPreset.license => (wCm: 8.56, hCm: 5.4),
        _ScanPreset.passport => (wCm: 12.5, hCm: 8.8),
        _ScanPreset.businessSheet => (wCm: 9.0, hCm: 5.0),
        _ScanPreset.photo4x6Sheet10x15 => (wCm: 4.0, hCm: 6.0),
        _ScanPreset.photo4x6A4 => (wCm: 4.0, hCm: 6.0),
        _ScanPreset.singleCard => (wCm: 8.56, hCm: 5.4),
        _ScanPreset.document => (wCm: 21.0, hCm: 29.7),
      };

  @override
  void initState() {
    super.initState();
    final idx = widget.initialPresetIndex.clamp(0, _ScanPreset.values.length - 1);
    _preset = _ScanPreset.values[idx];
    if (_is4x6Mode) {
      _scanMode = 'original';
    }
    if (widget.initialImagePath != null &&
        widget.initialImagePath!.trim().isNotEmpty &&
        File(widget.initialImagePath!).existsSync()) {
      final p = widget.initialImagePath!;
      if (_isDocumentMode) {
        _docPages.add(_ScannedDocPage(rawPath: p));
      } else {
        _frontRawPath = p;
      }
      Future.microtask(_applyFiltersToCaptured);
    }
  }

  @override
  void dispose() {
    _watermarkCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureDocumentPage({required ImageSource source}) async {
    try {
      final picker = ImagePicker();
      if (source == ImageSource.gallery) {
        final picked = await picker.pickMultiImage(imageQuality: 96);
        if (picked.isEmpty || !mounted) return;
        for (int i = 0; i < picked.length; i++) {
          final file = picked[i];
          String chosen = file.path;
          // Auto-flatten interactively when adding 1 page, or let user flatten right away
          if (picked.length == 1 && mounted) {
            final flat = await Navigator.of(context).push<String>(
              MaterialPageRoute(
                builder: (_) => PerspectiveCropScreen(imagePath: file.path),
              ),
            );
            chosen = flat ?? file.path;
          }
          if (!mounted) return;
          setState(() {
            _docPages.add(_ScannedDocPage(rawPath: chosen));
            _activeDocIndex = _docPages.length - 1;
          });
        }
        await _applyFiltersToCaptured();
      } else {
        final picked = await picker.pickImage(source: source, imageQuality: 96);
        if (picked == null || !mounted) return;
        final flattened = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => PerspectiveCropScreen(imagePath: picked.path),
          ),
        );
        final chosen = flattened ?? picked.path;
        if (!mounted) return;
        setState(() {
          _docPages.add(_ScannedDocPage(rawPath: chosen));
          _activeDocIndex = _docPages.length - 1;
        });
        await _applyFiltersToCaptured();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture error: $e')),
        );
      }
    }
  }

  Future<void> _reflattenCurrentDocPage() async {
    if (_docPages.isEmpty) return;
    final page = _docPages[_activeDocIndex];
    final flat = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PerspectiveCropScreen(imagePath: page.rawPath),
      ),
    );
    if (flat == null || !mounted) return;
    setState(() {
      page.rawPath = flat;
      page.filteredPath = null;
    });
    await _applyFiltersToCaptured();
  }

  Future<void> _captureSide({
    required bool isFront,
    required ImageSource source,
  }) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 96);
      if (picked == null || !mounted) return;

      String chosenPath = picked.path;
      // For cards/IDs/passports open 4-corner auto-detector; for 4x6 portrait photos use directly!
      if (!_is4x6Mode) {
        final flattened = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => PerspectiveCropScreen(imagePath: picked.path),
          ),
        );
        chosenPath = flattened ?? picked.path;
      }
      if (!mounted) return;

      setState(() {
        if (isFront) {
          _frontRawPath = chosenPath;
          _frontFilteredPath = null;
        } else {
          _backRawPath = chosenPath;
          _backFilteredPath = null;
        }
      });
      await _applyFiltersToCaptured();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture error: $e')),
        );
      }
    }
  }

  Future<void> _remove4x6PhotoBgWithAi() async {
    final src = _frontRawPath;
    if (src == null) return;
    final cutoutPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CutoutStudioScreen(imagePath: src),
      ),
    );
    if (cutoutPath == null || !mounted) return;
    setState(() {
      _frontRawPath = cutoutPath;
      _frontFilteredPath = null;
      _scanMode = 'original';
    });
  }

  Future<void> _applyFiltersToCaptured() async {
    if (_isDocumentMode) {
      if (_docPages.isEmpty) return;
      if (_scanMode == 'original') {
        setState(() {
          for (final p in _docPages) {
            p.filteredPath = null;
          }
        });
        return;
      }
      setState(() => _processing = true);
      try {
        final tmp = await getTemporaryDirectory();
        final stamp = DateTime.now().millisecondsSinceEpoch;
        for (int i = 0; i < _docPages.length; i++) {
          final p = _docPages[i];
          final out = '${tmp.path}/doc_${stamp}_${i}_$_scanMode.jpg';
          p.filteredPath = await AdawatToolsService.applyScanFilter(
            inputPath: p.rawPath,
            outputPath: out,
            mode: _scanMode,
          );
        }
      } catch (_) {
      } finally {
        if (mounted) setState(() => _processing = false);
      }
      return;
    }

    if (_frontRawPath == null && _backRawPath == null) return;
    if (_scanMode == 'original') {
      setState(() {
        _frontFilteredPath = null;
        _backFilteredPath = null;
      });
      return;
    }
    setState(() => _processing = true);
    try {
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      String? nextFront;
      String? nextBack;
      if (_frontRawPath != null) {
        nextFront = await AdawatToolsService.applyScanFilter(
          inputPath: _frontRawPath!,
          outputPath: '${tmp.path}/card_f_${stamp}_$_scanMode.jpg',
          mode: _scanMode,
        );
      }
      if (_backRawPath != null) {
        nextBack = await AdawatToolsService.applyScanFilter(
          inputPath: _backRawPath!,
          outputPath: '${tmp.path}/card_b_${stamp}_$_scanMode.jpg',
          mode: _scanMode,
        );
      }
      if (mounted) {
        setState(() {
          _frontFilteredPath = nextFront;
          _backFilteredPath = nextBack;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  void _showCaptureSourcePicker({required bool isFront, bool isDocument = false}) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.cardSurface(isDark),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isDocument
                    ? (s.isAr ? 'إضافة صفحة مستند' : 'Add Document Page')
                    : _is4x6Mode
                        ? (s.isAr ? 'اختر الصورة الشخصية (4×6)' : 'Pick Personal 4×6 Photo')
                        : isFront
                            ? (s.isAr ? 'تصوير الوجه الأمامي' : 'Capture Front Side')
                            : (s.isAr ? 'تصوير الوجه الخلفي' : 'Capture Back Side'),
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (kIsWeb || Platform.isAndroid || Platform.isIOS) ...[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (isDocument) {
                            _captureDocumentPage(source: ImageSource.camera);
                          } else {
                            _captureSide(isFront: isFront, source: ImageSource.camera);
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryViolet,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.camera_alt_rounded, color: Colors.white),
                        label: Text(
                          s.isAr ? 'الكاميرا' : 'Camera',
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        if (isDocument) {
                          _captureDocumentPage(source: ImageSource.gallery);
                        } else {
                          _captureSide(isFront: isFront, source: ImageSource.gallery);
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryViolet,
                        side: BorderSide(
                          color: AppColors.primaryViolet.withValues(alpha: 0.45),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.photo_library_rounded),
                      label: Text(
                        s.isAr ? 'اختر صورة' : 'Pick Image',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<ui.Image> _decodeUiImage(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  /// Draws [img] into [dst] with BoxFit.cover centered slightly above vertical center (ideal for portraits!)
  void _drawCoverImage(Canvas canvas, ui.Image img, Rect dst, Paint paint,
      {double verticalBias = -0.18}) {
    final srcRatio = img.width / math.max(1.0, img.height.toDouble());
    final dstRatio = dst.width / math.max(1.0, dst.height);
    Rect src;
    if (srcRatio > dstRatio) {
      final newW = img.height * dstRatio;
      final dx = (img.width - newW) * 0.5;
      src = Rect.fromLTWH(dx, 0, newW, img.height.toDouble());
    } else {
      final newH = img.width / dstRatio;
      final spare = img.height - newH;
      final dy = (spare * (0.5 + verticalBias * 0.5)).clamp(0.0, spare);
      src = Rect.fromLTWH(0, dy, img.width.toDouble(), newH);
    }
    canvas.drawImageRect(img, src, dst, paint);
  }

  /// Renders the active card / 4x6 photo sheet at crisp print resolution.
  Future<File?> _renderCompositePng() async {
    final frontPath = _frontFilteredPath ?? _frontRawPath;
    if (frontPath == null) return null;
    final backPath = _backFilteredPath ?? _backRawPath;

    final frontImg = await _decodeUiImage(frontPath);
    ui.Image? backImg;
    if (_needsBackSide && backPath != null && await File(backPath).exists()) {
      backImg = await _decodeUiImage(backPath);
    }

    final bool isSingle = _preset == _ScanPreset.singleCard;
    final bool is10x15 = _preset == _ScanPreset.photo4x6Sheet10x15;

    // 300 DPI for 10x15 cm = 1181 x 1772 px; 200 DPI A4 = 1654 x 2339 px
    final int outW = isSingle
        ? 1400
        : is10x15
            ? 1181
            : 1654;
    final int outH = isSingle
        ? (1400 * (frontImg.height / frontImg.width.clamp(1, 10000)))
            .round()
            .clamp(500, 2200)
        : is10x15
            ? 1772
            : 2339;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      Paint()..color = Colors.white,
    );

    final imgPaint = Paint()..filterQuality = FilterQuality.high;
    final borderPaint = Paint()
      ..color = const Color(0xFFB4B4C2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    void drawCard(ui.Image img, Rect rect) {
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        rect,
        imgPaint,
      );
      canvas.restore();
      canvas.drawRRect(rrect, borderPaint);
    }

    void draw4x6Cell(ui.Image img, Rect rect) {
      canvas.drawRect(rect, Paint()..color = _photo4x6Bg);
      canvas.save();
      canvas.clipRect(rect);
      _drawCoverImage(canvas, img, rect, imgPaint);
      canvas.restore();
      if (_showCutLines) {
        canvas.drawRect(rect, borderPaint);
      }
    }

    if (isSingle) {
      drawCard(frontImg, Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()));
    } else if (_preset == _ScanPreset.photo4x6Sheet10x15) {
      // Exact 4.0 x 6.0 cm (2 cols x 2 rows = 4 photos) on 10.0 x 15.0 cm studio paper!
      final pxPerCm = outW / 10.0;
      final cellW = 4.0 * pxPerCm;
      final cellH = 6.0 * pxPerCm;
      final gapX = 0.6 * pxPerCm;
      final gapY = 0.8 * pxPerCm;
      final totalW = cellW * 2 + gapX;
      final totalH = cellH * 2 + gapY;
      final startX = (outW - totalW) / 2.0;
      final startY = (outH - totalH) / 2.0;
      for (int r = 0; r < 2; r++) {
        for (int c = 0; c < 2; c++) {
          final rect = Rect.fromLTWH(
            startX + c * (cellW + gapX),
            startY + r * (cellH + gapY),
            cellW,
            cellH,
          );
          draw4x6Cell(frontImg, rect);
        }
      }
    } else if (_preset == _ScanPreset.photo4x6A4) {
      // Exact 4.0 x 6.0 cm (4 cols x 4 rows = 16 photos) on A4 (21.0 x 29.7 cm)!
      final pxPerCm = outW / 21.0;
      final cellW = 4.0 * pxPerCm;
      final cellH = 6.0 * pxPerCm;
      final gapX = 0.7 * pxPerCm;
      final gapY = 0.7 * pxPerCm;
      final totalW = cellW * 4 + gapX * 3;
      final totalH = cellH * 4 + gapY * 3;
      final startX = (outW - totalW) / 2.0;
      final startY = (outH - totalH) / 2.0;
      for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
          final rect = Rect.fromLTWH(
            startX + c * (cellW + gapX),
            startY + r * (cellH + gapY),
            cellW,
            cellH,
          );
          draw4x6Cell(frontImg, rect);
        }
      }
    } else if (_preset == _ScanPreset.businessSheet) {
      final pxPerCm = outW / 21.0;
      final cardW = 9.0 * pxPerCm;
      final cardH = 5.0 * pxPerCm;
      final gapX = 0.8 * pxPerCm;
      final gapY = 0.9 * pxPerCm;
      final totalW = cardW * 2 + gapX;
      final totalH = cardH * 4 + gapY * 3;
      final startX = (outW - totalW) / 2.0;
      final startY = (outH - totalH) / 2.0;
      for (int row = 0; row < 4; row++) {
        for (int col = 0; col < 2; col++) {
          final x = startX + col * (cardW + gapX);
          final y = startY + row * (cardH + gapY);
          drawCard(frontImg, Rect.fromLTWH(x, y, cardW, cardH));
        }
      }
    } else {
      final pxPerCm = outW / 21.0;
      final dims = _cardDimsCm;
      final cardW = dims.wCm * pxPerCm;
      final cardH = dims.hCm * pxPerCm;
      final x = (outW - cardW) / 2.0;
      final gap = 1.8 * pxPerCm;
      final topY = backImg != null
          ? (outH - (cardH * 2 + gap)) / 2.0
          : (outH - cardH) / 2.0;

      drawCard(frontImg, Rect.fromLTWH(x, topY, cardW, cardH));
      if (backImg != null) {
        drawCard(backImg, Rect.fromLTWH(x, topY + cardH + gap, cardW, cardH));
      }
    }

    // Optional CamScanner-style diagonal security watermark
    final wmText = _watermarkCtrl.text.trim();
    if (_enableWatermark && wmText.isNotEmpty) {
      canvas.save();
      canvas.translate(outW / 2.0, outH / 2.0);
      canvas.rotate(-math.pi / 6);
      final tp = TextPainter(
        text: TextSpan(
          text: wmText,
          style: TextStyle(
            color: const Color(0xFF4C1D95).withValues(alpha: 0.16),
            fontSize: isSingle || is10x15 ? 40 : 52,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.rtl,
      )..layout();
      for (double dy = -outH * 0.55; dy <= outH * 0.55; dy += 260) {
        for (double dx = -outW * 0.65; dx <= outW * 0.65; dx += tp.width + 140) {
          tp.paint(canvas, Offset(dx, dy));
        }
      }
      canvas.restore();
    }

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(outW, outH);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    frontImg.dispose();
    backImg?.dispose();
    if (byteData == null) return null;

    final outDir = await AdawatToolsService.getOutputDirectory(subFolder: 'cards');
    final file = File(
      '${outDir.path}/warda_scan_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    return file;
  }

  Future<void> _exportAsPdf({bool openReader = true}) async {
    final s = AppStrings.of(context);
    setState(() => _processing = true);
    try {
      final doc = pw.Document();
      if (_isDocumentMode) {
        if (_docPages.isEmpty) return;
        for (final p in _docPages) {
          final bytes = await File(p.displayPath).readAsBytes();
          final memImg = pw.MemoryImage(bytes);
          doc.addPage(
            pw.Page(
              pageFormat: PdfPageFormat.a4,
              margin: const pw.EdgeInsets.all(14),
              build: (_) => pw.Center(
                child: pw.Image(memImg, fit: pw.BoxFit.contain),
              ),
            ),
          );
        }
      } else {
        final pngFile = await _renderCompositePng();
        if (pngFile == null) return;
        final pngBytes = await pngFile.readAsBytes();
        final memImg = pw.MemoryImage(pngBytes);
        final pageFmt = _preset == _ScanPreset.photo4x6Sheet10x15
            ? const PdfPageFormat(10.0 * PdfPageFormat.cm, 15.0 * PdfPageFormat.cm)
            : PdfPageFormat.a4;
        doc.addPage(
          pw.Page(
            pageFormat: pageFmt,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Center(
              child: pw.Image(memImg, fit: pw.BoxFit.contain),
            ),
          ),
        );
      }

      final pdfBytes = await doc.save();
      final outDir = await AdawatToolsService.getOutputDirectory();
      final prefix = _isDocumentMode
          ? 'warda_doc'
          : _is4x6Mode
              ? 'warda_4x6'
              : 'warda_card';
      final pdfFile = File(
        '${outDir.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await pdfFile.writeAsBytes(pdfBytes, flush: true);

      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تم حفظ ملف PDF جاهز للطباعة ✓'
                : 'Saved print-ready PDF ✓',
          ),
        ),
      );
      if (openReader) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PdfReaderScreen(
              filePath: pdfFile.path,
              displayName: pdfFile.path.split('/').last,
            ),
          ),
        );
      } else {
        await Share.shareXFiles(
          [XFile(pdfFile.path, mimeType: 'application/pdf')],
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF error: $e')));
      }
    }
  }

  Future<void> _saveToGallery() async {
    final s = AppStrings.of(context);
    setState(() => _processing = true);
    try {
      if (_isDocumentMode) {
        for (final p in _docPages) {
          await Gal.putImage(p.displayPath, album: 'warda editor');
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'تم حفظ ${_docPages.length} صفحة في المعرض ✓'
                  : 'Saved ${_docPages.length} pages to gallery ✓',
            ),
          ),
        );
      } else {
        final pngFile = await _renderCompositePng();
        if (pngFile == null) return;
        await Gal.putImage(pngFile.path, album: 'warda editor');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تم الحفظ في المعرض بجودة طباعة ✓' : 'Saved to gallery ✓',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Save error: $e')));
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _openInDesignEditor() async {
    final s = AppStrings.of(context);
    setState(() => _processing = true);
    try {
      final docs = await getApplicationDocumentsDirectory();
      final projectId = const Uuid().v4();
      final dir = Directory('${docs.path}/warda_card_projects/$projectId');
      if (!await dir.exists()) await dir.create(recursive: true);

      late EditorState editorState;

      if (_isDocumentMode) {
        if (_docPages.isEmpty) return;
        final pages = <EditorPage>[];
        for (int i = 0; i < _docPages.length; i++) {
          final saved = '${dir.path}/page_$i.jpg';
          await File(_docPages[i].displayPath).copy(saved);
          pages.add(
            EditorPage(
              id: const Uuid().v4(),
              layers: [
                EditorLayer(
                  id: const Uuid().v4(),
                  name: s.isAr ? 'صفحة ${i + 1}' : 'Page ${i + 1}',
                  type: LayerType.image,
                  imagePath: saved,
                  fullResImagePath: saved,
                  imageAspectRatio: 21.0 / 29.7,
                  x: 0.5,
                  y: 0.5,
                  width: 340,
                  height: 340 * (29.7 / 21.0),
                ),
              ],
            ),
          );
        }
        editorState = EditorState(
          projectId: projectId,
          projectName: s.isAr ? 'مستند ممسوح A4' : 'Scanned Document A4',
          canvasWidth: 2480,
          canvasHeight: 3508,
          layers: pages.first.layers,
          pages: pages,
          currentPageIndex: 0,
        );
      } else if (_is4x6Mode) {
        final composite = await _renderCompositePng();
        if (composite == null) return;
        final saved = '${dir.path}/sheet_4x6.png';
        await composite.copy(saved);
        final is10x15 = _preset == _ScanPreset.photo4x6Sheet10x15;
        final cw = is10x15 ? 1181 : 2480;
        final ch = is10x15 ? 1772 : 3508;
        final aspect = cw / ch;
        editorState = EditorState(
          projectId: projectId,
          projectName: s.isAr
              ? (is10x15 ? 'صور شخصية 4×6 (10×15)' : 'صور شخصية 4×6 (A4)')
              : (is10x15 ? '4×6 ID Photos (10×15)' : '4×6 ID Photos (A4)'),
          canvasWidth: cw,
          canvasHeight: ch,
          layers: [
            EditorLayer(
              id: const Uuid().v4(),
              name: s.isAr ? 'ورقة صور 4×6' : '4×6 Sheet',
              type: LayerType.image,
              imagePath: saved,
              fullResImagePath: saved,
              imageAspectRatio: aspect,
              x: 0.5,
              y: 0.5,
              width: 360,
              height: 360 / aspect,
            ),
          ],
        );
      } else {
        final frontPath = _frontFilteredPath ?? _frontRawPath;
        if (frontPath == null) return;
        final savedFront = '${dir.path}/front.jpg';
        await File(frontPath).copy(savedFront);
        String? savedBack;
        final backPath = _backFilteredPath ?? _backRawPath;
        if (backPath != null && await File(backPath).exists()) {
          savedBack = '${dir.path}/back.jpg';
          await File(backPath).copy(savedBack);
        }

        final dims = _cardDimsCm;
        final aspect = dims.wCm / dims.hCm;
        final layerW = (dims.wCm / 21.0) * 360.0;
        final layerH = layerW / aspect;

        final layers = <EditorLayer>[
          EditorLayer(
            id: const Uuid().v4(),
            name: s.isAr ? 'الوجه الأمامي' : 'Front Side',
            type: LayerType.image,
            imagePath: savedFront,
            fullResImagePath: savedFront,
            imageAspectRatio: aspect,
            x: 0.5,
            y: savedBack != null ? 0.34 : 0.5,
            width: layerW,
            height: layerH,
            cornerRadius: 8,
          ),
        ];
        if (savedBack != null) {
          layers.add(
            EditorLayer(
              id: const Uuid().v4(),
              name: s.isAr ? 'الوجه الخلفي' : 'Back Side',
              type: LayerType.image,
              imagePath: savedBack,
              fullResImagePath: savedBack,
              imageAspectRatio: aspect,
              x: 0.5,
              y: 0.66,
              width: layerW,
              height: layerH,
              cornerRadius: 8,
            ),
          );
        }

        editorState = EditorState(
          projectId: projectId,
          projectName: s.isAr ? 'بطاقة شخصية A4' : 'ID Card A4',
          canvasWidth: 2480,
          canvasHeight: 3508,
          layers: layers,
        );
      }

      final proj = ProjectModel.fromEditorState(editorState);
      await ref
          .read(projectsProvider.notifier)
          .upsert(proj, activeInEditor: true, syncToCloud: true);

      if (!mounted) return;
      setState(() => _processing = false);
      ref.read(editorProvider.notifier).openProject(proj);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Editor error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final frontShow = _frontFilteredPath ?? _frontRawPath;
    final backShow = _backFilteredPath ?? _backRawPath;
    final hasAny = _isDocumentMode ? _docPages.isNotEmpty : frontShow != null;

    final presets = [
      (_ScanPreset.document, s.isAr ? 'مستندات A4' : 'Documents', Icons.document_scanner_rounded),
      (_ScanPreset.idCard, s.isAr ? 'بطاقة شخصية' : 'ID Card', Icons.badge_outlined),
      (_ScanPreset.photo4x6Sheet10x15, s.isAr ? 'صور 4×6 (10×15)' : '4×6 (10×15)', Icons.portrait_rounded),
      (_ScanPreset.photo4x6A4, s.isAr ? 'صور 4×6 (A4×16)' : '4×6 (A4×16)', Icons.grid_on_rounded),
      (_ScanPreset.license, s.isAr ? 'رخصة / كارنيه' : 'License', Icons.credit_card_rounded),
      (_ScanPreset.passport, s.isAr ? 'جواز سفر' : 'Passport', Icons.menu_book_rounded),
      (_ScanPreset.businessSheet, s.isAr ? 'كروت (8×A4)' : '8× Business', Icons.grid_view_rounded),
      (_ScanPreset.singleCard, s.isAr ? 'وجه واحد' : 'Single', Icons.crop_landscape_rounded),
    ];

    final filters = [
      ('original', s.isAr ? 'أصلي' : 'Original'),
      ('magic', s.isAr ? 'مسح سحري ✨' : 'Magic ✨'),
      ('document', s.isAr ? 'مستند واضح' : 'Crisp Doc'),
      ('bw', s.isAr ? 'أبيض وأسود' : 'B&W Print'),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          s.isAr ? 'الماسح الضوئي والكروت و4×6' : 'Scanner, Cards & 4×6 Studio',
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5),
        ),
        actions: [
          if (hasAny)
            IconButton(
              tooltip: s.isAr ? 'مشاركة PDF' : 'Share PDF',
              onPressed: _processing ? null : () => _exportAsPdf(openReader: false),
              icon: const Icon(Icons.share_rounded),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 110),
        children: [
          // 1. Unified Scanner Presets (Documents, ID Cards, 4x6 Photos, Business Cards)
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: presets.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final item = presets[i];
                final active = _preset == item.$1;
                return GestureDetector(
                  onTap: () => setState(() {
                    _preset = item.$1;
                    if (_is4x6Mode && _scanMode == 'magic') {
                      _scanMode = 'original';
                      _frontFilteredPath = null;
                    }
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      gradient: active ? AppColors.primaryGradient : null,
                      color: active ? null : AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: active
                            ? Colors.transparent
                            : AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          item.$3,
                          size: 16,
                          color: active
                              ? Colors.white
                              : AppColors.textPrimary(isDark),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          item.$2,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? Colors.white
                                : AppColors.textPrimary(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // 2. Live Paper Sheet Preview
          Center(
            child: Container(
              width: 266,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.borderSubtle(isDark)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(14),
              child: AspectRatio(
                aspectRatio: _preset == _ScanPreset.singleCard
                    ? 1.58
                    : _preset == _ScanPreset.photo4x6Sheet10x15
                        ? (10.0 / 15.0)
                        : (21.0 / 29.7),
                child: Stack(
                  children: [
                    Center(child: _buildSheetPreviewContent(s, frontShow, backShow)),
                    if (_enableWatermark && _watermarkCtrl.text.trim().isNotEmpty)
                      IgnorePointer(
                        child: Center(
                          child: Transform.rotate(
                            angle: -math.pi / 6,
                            child: Text(
                              _watermarkCtrl.text.trim(),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.25),
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_processing)
                      Container(
                        color: Colors.white.withValues(alpha: 0.65),
                        child: const Center(child: CircularProgressIndicator()),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Multi-page Document Thumbnail Strip
          if (_isDocumentMode && _docPages.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 78,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _docPages.length + 1,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  if (idx == _docPages.length) {
                    return GestureDetector(
                      onTap: () => _showCaptureSourcePicker(
                        isFront: true,
                        isDocument: true,
                      ),
                      child: Container(
                        width: 58,
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.primaryViolet.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Icon(Icons.add_rounded,
                            color: AppColors.primaryViolet),
                      ),
                    );
                  }
                  final active = idx == _activeDocIndex;
                  final pg = _docPages[idx];
                  return GestureDetector(
                    onTap: () => setState(() => _activeDocIndex = idx),
                    child: Stack(
                      children: [
                        Container(
                          width: 58,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: active
                                  ? AppColors.primaryViolet
                                  : Colors.grey.withValues(alpha: 0.35),
                              width: active ? 2.5 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.file(
                            File(pg.displayPath),
                            key: ValueKey(pg.displayPath),
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          bottom: 2,
                          left: 2,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${idx + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: InkWell(
                            onTap: () => setState(() {
                              _docPages.removeAt(idx);
                              if (_activeDocIndex >= _docPages.length) {
                                _activeDocIndex =
                                    math.max(0, _docPages.length - 1);
                              }
                            }),
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close,
                                  size: 12, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],

          const SizedBox(height: 14),

          // 3. Quick Capture Action Row
          if (_isDocumentMode)
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _showCaptureSourcePicker(
                      isFront: true,
                      isDocument: true,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.document_scanner_rounded,
                        size: 18, color: Colors.white),
                    label: Text(
                      _docPages.isEmpty
                          ? (s.isAr ? 'مسح مستند الآن' : 'Scan Document')
                          : (s.isAr
                              ? 'إضافة صفحة (${_docPages.length})'
                              : 'Add Page (${_docPages.length})'),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: Colors.white),
                    ),
                  ),
                ),
                if (_docPages.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _reflattenCurrentDocPage,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(
                          vertical: 12, horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.crop_free_rounded, size: 18),
                    label: Text(
                      s.isAr ? 'ضبط الزوايا' : 'Adjust',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 12.5),
                    ),
                  ),
                ],
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _showCaptureSourcePicker(isFront: true),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.camera_alt_outlined,
                        size: 18, color: Colors.white),
                    label: Text(
                      _is4x6Mode
                          ? (frontShow == null
                              ? (s.isAr ? 'اختيار صورة 4×6' : 'Pick 4×6 Photo')
                              : (s.isAr ? 'تغيير الصورة' : 'Change Photo'))
                          : (frontShow == null
                              ? (s.isAr ? 'الوجه الأمامي' : 'Front Side')
                              : (s.isAr ? 'تغيير الأمامي' : 'Retake Front')),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: Colors.white),
                    ),
                  ),
                ),
                if (_needsBackSide) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _showCaptureSourcePicker(isFront: false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryViolet,
                        side: BorderSide(
                          color: AppColors.primaryViolet.withValues(alpha: 0.45),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.flip_to_back_rounded, size: 18),
                      label: Text(
                        backShow == null
                            ? (s.isAr ? 'الوجه الخلفي' : 'Back Side')
                            : (s.isAr ? 'تغيير الخلفي' : 'Retake Back'),
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
                if (_is4x6Mode && frontShow != null) ...[
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _remove4x6PhotoBgWithAi,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(
                          vertical: 12, horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                    label: Text(
                      s.isAr ? 'تفريغ خلفية' : 'AI BG',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),

          // 4x6 Studio Background Color & Cut-Lines Controls
          if (_is4x6Mode) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.cardSurface(isDark),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.borderSubtle(isDark)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        s.isAr
                            ? 'لون الخلفية (بعد التفريغ) + خطوط القص'
                            : 'Studio BG Color & Cut Lines',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          for (final c in const [
                            Colors.white,
                            Color(0xFFDCEEFF),
                            Color(0xFF2563EB),
                            Color(0xFFECEEF4),
                          ])
                            GestureDetector(
                              onTap: () => setState(() => _photo4x6Bg = c),
                              child: Container(
                                margin: const EdgeInsets.only(left: 6),
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: c,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _photo4x6Bg == c
                                        ? AppColors.primaryViolet
                                        : Colors.grey.shade400,
                                    width: _photo4x6Bg == c ? 2.5 : 1,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      s.isAr ? 'إظهار خطوط القص (4×6 سم)' : 'Show 4×6 cm Cut Lines',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                    value: _showCutLines,
                    onChanged: (v) => setState(() => _showCutLines = v),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),

          // 4. CamScanner Scan Enhancement Filters
          Text(
            s.isAr ? 'تحسين المسح الضوئي' : 'Scan Enhancement',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Row(
            children: filters.map((f) {
              final active = _scanMode == f.$1;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _scanMode = f.$1);
                      _applyFiltersToCaptured();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        gradient: active ? AppColors.primaryGradient : null,
                        color: active ? null : AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        f.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? Colors.white
                              : AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),

          // 5. Security Watermark Toggle
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderSubtle(isDark)),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    s.isAr ? 'علامة مائية للحماية' : 'Security Watermark',
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  value: _enableWatermark,
                  onChanged: (v) => setState(() => _enableWatermark = v),
                ),
                if (_enableWatermark)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextField(
                      controller: _watermarkCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: s.isAr
                            ? 'اكتب نص العلامة المائية...'
                            : 'Watermark text...',
                        filled: true,
                        fillColor: AppColors.chipFill(isDark),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: !hasAny
          ? null
          : Container(
              padding: EdgeInsets.fromLTRB(
                14,
                10,
                14,
                10 + MediaQuery.paddingOf(context).bottom,
              ),
              decoration: BoxDecoration(
                color: AppColors.cardSurface(isDark),
                border: Border(
                  top: BorderSide(color: AppColors.borderSubtle(isDark)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _processing
                          ? null
                          : () => _exportAsPdf(openReader: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryViolet,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.picture_as_pdf_rounded,
                          size: 18, color: Colors.white),
                      label: Text(
                        _isDocumentMode
                            ? (s.isAr
                                ? 'حفظ PDF (${_docPages.length})'
                                : 'Save PDF (${_docPages.length})')
                            : (s.isAr ? 'حفظ PDF للطباعة' : 'Save PDF'),
                        style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5,
                            color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _processing ? null : _saveToGallery,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        s.isAr ? 'صورة' : 'Image',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _processing ? null : _openInDesignEditor,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        s.isAr ? 'المحرر' : 'Editor',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildSheetPreviewContent(
      AppStrings s, String? frontShow, String? backShow) {
    if (_isDocumentMode) {
      if (_docPages.isEmpty) {
        return _cardSlotPreview(
          path: null,
          label: s.isAr
              ? 'اضغط لمسح مستند A4\n(كشف تلقائي للحواف)'
              : 'Tap to Scan A4 Document\n(Auto Edge Detect)',
          onTap: () => _showCaptureSourcePicker(isFront: true, isDocument: true),
        );
      }
      final pg = _docPages[_activeDocIndex.clamp(0, _docPages.length - 1)];
      return GestureDetector(
        onTap: _reflattenCurrentDocPage,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            File(pg.displayPath),
            key: ValueKey(pg.displayPath),
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    if (_preset == _ScanPreset.photo4x6Sheet10x15) {
      return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 4.0 / 6.0,
        ),
        itemCount: 4,
        itemBuilder: (_, __) => _cardSlotPreview(
          path: frontShow,
          label: '4×6 سم',
          bgColor: _photo4x6Bg,
          onTap: () => _showCaptureSourcePicker(isFront: true),
        ),
      );
    }

    if (_preset == _ScanPreset.photo4x6A4) {
      return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          mainAxisSpacing: 5,
          crossAxisSpacing: 5,
          childAspectRatio: 4.0 / 6.0,
        ),
        itemCount: 16,
        itemBuilder: (_, __) => _cardSlotPreview(
          path: frontShow,
          label: '4×6',
          bgColor: _photo4x6Bg,
          onTap: () => _showCaptureSourcePicker(isFront: true),
        ),
      );
    }

    if (_preset == _ScanPreset.businessSheet) {
      return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 9.0 / 5.0,
        ),
        itemCount: 8,
        itemBuilder: (_, __) => _cardSlotPreview(
          path: frontShow,
          label: s.isAr ? 'الكارت' : 'Card',
          onTap: () => _showCaptureSourcePicker(isFront: true),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: _preset == _ScanPreset.passport ? 175 : 155,
          child: AspectRatio(
            aspectRatio: _cardDimsCm.wCm / _cardDimsCm.hCm,
            child: _cardSlotPreview(
              path: frontShow,
              label: s.isAr
                  ? 'اضغط لتصوير\nالوجه الأمامي'
                  : 'Tap for\nFront Side',
              onTap: () => _showCaptureSourcePicker(isFront: true),
            ),
          ),
        ),
        if (_needsBackSide) ...[
          const SizedBox(height: 18),
          SizedBox(
            width: _preset == _ScanPreset.passport ? 175 : 155,
            child: AspectRatio(
              aspectRatio: _cardDimsCm.wCm / _cardDimsCm.hCm,
              child: _cardSlotPreview(
                path: backShow,
                label: s.isAr
                    ? 'اضغط لتصوير\nالوجه الخلفي'
                    : 'Tap for\nBack Side',
                onTap: () => _showCaptureSourcePicker(isFront: false),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _cardSlotPreview({
    required String? path,
    required String label,
    required VoidCallback onTap,
    Color bgColor = const Color(0xFFF5F3FF),
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(_is4x6Mode ? 2 : 8),
          border: Border.all(
            color: path != null
                ? const Color(0xFFB4B4C6)
                : AppColors.primaryViolet.withValues(alpha: 0.45),
            width: 1.1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: path != null && File(path).existsSync()
            ? Image.file(
                File(path),
                key: ValueKey(path),
                fit: BoxFit.cover,
                alignment: _is4x6Mode
                    ? const Alignment(0, -0.25)
                    : Alignment.center,
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.add_a_photo_outlined,
                    size: 18,
                    color: AppColors.primaryViolet,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryViolet,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
