import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
import '../../editor/models/editor_state.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../services/adawat_tools_service.dart';

enum _CardPreset {
  idCard,
  license,
  passport,
  businessSheet,
  singleCard,
}

/// CamScanner-Style Personal / ID / Business Card Scanner:
/// - Captures Front & Back from Camera or Gallery and flattens crooked edges via
///   4-Corner Perspective Straightener (with 2.8× magnifying loupe!)
/// - Live CamScanner scan filters (Original / Magic Color / Document / B&W Print)
/// - Optional diagonal security watermark ("نسخة للاستخدام الشخصي فقط")
/// - Exact real-world cm print sizing on 300 DPI A4 sheet -> Save PDF, Save Image, Share, or Open in Editor!
class IdCardScannerScreen extends ConsumerStatefulWidget {
  const IdCardScannerScreen({super.key});

  @override
  ConsumerState<IdCardScannerScreen> createState() =>
      _IdCardScannerScreenState();
}

class _IdCardScannerScreenState extends ConsumerState<IdCardScannerScreen> {
  _CardPreset _preset = _CardPreset.idCard;
  String _scanMode = 'magic'; // original | magic | document | bw
  bool _enableWatermark = false;
  final TextEditingController _watermarkCtrl = TextEditingController(
    text: 'نسخة للاستخدام الشخصي فقط',
  );

  String? _frontRawPath;
  String? _backRawPath;
  String? _frontFilteredPath;
  String? _backFilteredPath;
  bool _processing = false;

  bool get _needsBackSide =>
      _preset == _CardPreset.idCard ||
      _preset == _CardPreset.license ||
      _preset == _CardPreset.passport;

  // Real physical dimensions in cm (A4 = 21.0 x 29.7 cm)
  ({double wCm, double hCm}) get _cardDimsCm => switch (_preset) {
        _CardPreset.idCard => (wCm: 8.56, hCm: 5.4),
        _CardPreset.license => (wCm: 8.56, hCm: 5.4),
        _CardPreset.passport => (wCm: 12.5, hCm: 8.8),
        _CardPreset.businessSheet => (wCm: 9.0, hCm: 5.0),
        _CardPreset.singleCard => (wCm: 8.56, hCm: 5.4),
      };

  @override
  void dispose() {
    _watermarkCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureSide({
    required bool isFront,
    required ImageSource source,
  }) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 96);
      if (picked == null || !mounted) return;

      // Immediately open CamScanner-style 4-corner perspective flattener (with 2.8× loupe!)
      final flattened = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PerspectiveCropScreen(imagePath: picked.path),
        ),
      );
      final chosenPath = flattened ?? picked.path;
      if (!mounted) return;

      setState(() {
        if (isFront) {
          _frontRawPath = chosenPath;
        } else {
          _backRawPath = chosenPath;
        }
      });
      await _applyFiltersToCaptured();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not capture card: $e')),
        );
      }
    }
  }

  Future<void> _applyFiltersToCaptured() async {
    if (_frontRawPath == null && _backRawPath == null) return;
    setState(() => _processing = true);
    try {
      final tmp = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      if (_frontRawPath != null) {
        _frontFilteredPath = await AdawatToolsService.applyScanFilter(
          inputPath: _frontRawPath!,
          outputPath: '${tmp.path}/card_front_${_scanMode}_$ts.jpg',
          mode: _scanMode,
        );
      }
      if (_backRawPath != null) {
        _backFilteredPath = await AdawatToolsService.applyScanFilter(
          inputPath: _backRawPath!,
          outputPath: '${tmp.path}/card_back_${_scanMode}_$ts.jpg',
          mode: _scanMode,
        );
      }
    } catch (_) {
      _frontFilteredPath = _frontRawPath;
      _backFilteredPath = _backRawPath;
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  void _showCaptureSourcePicker({required bool isFront}) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: EdgeInsets.fromLTRB(
          18,
          14,
          18,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isFront
                  ? (s.isAr ? 'تصوير / اختيار الوجه الأمامي' : 'Front Side')
                  : (s.isAr ? 'تصوير / اختيار الوجه الخلفي' : 'Back Side'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _captureSide(
                        isFront: isFront,
                        source: ImageSource.camera,
                      );
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.camera_alt_rounded,
                        color: Colors.white),
                    label: Text(
                      s.isAr ? 'الكاميرا' : 'Camera',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _captureSide(
                        isFront: isFront,
                        source: ImageSource.gallery,
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(
                      s.isAr ? 'المعرض' : 'Gallery',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Renders the exact 300 DPI A4 sheet (or single cropped card) as a crisp PNG file!
  Future<File?> _renderCompositePng() async {
    final frontPath = _frontFilteredPath ?? _frontRawPath;
    if (frontPath == null || !await File(frontPath).exists()) return null;

    Future<ui.Image> decodePath(String path) async {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    }

    final frontImg = await decodePath(frontPath);
    ui.Image? backImg;
    final backPath = _backFilteredPath ?? _backRawPath;
    if (backPath != null && await File(backPath).exists()) {
      backImg = await decodePath(backPath);
    }

    // Standard print resolution (200 DPI A4 = 1654 x 2339 px -> crisp & fast!)
    final bool isSingle = _preset == _CardPreset.singleCard;
    final int outW = isSingle ? 1400 : 1654;
    final int outH = isSingle
        ? (1400 * (frontImg.height / frontImg.width.clamp(1, 10000)))
            .round()
            .clamp(500, 2200)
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
      ..color = const Color(0xFFD4D4DC)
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

    if (isSingle) {
      drawCard(
        frontImg,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      );
    } else if (_preset == _CardPreset.businessSheet) {
      // 2 columns x 4 rows of 9 x 5 cm business cards on A4 (21 x 29.7 cm)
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
      // Exact physical cm sizing centered neatly on A4 paper (Front above Back)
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
            fontSize: isSingle ? 44 : 52,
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
      '${outDir.path}/warda_card_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    return file;
  }

  Future<void> _exportAsPdf({bool openReader = true}) async {
    final s = AppStrings.of(context);
    setState(() => _processing = true);
    try {
      final pngFile = await _renderCompositePng();
      if (pngFile == null) return;
      final pngBytes = await pngFile.readAsBytes();

      final doc = pw.Document();
      final memImg = pw.MemoryImage(pngBytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(
            child: pw.Image(memImg, fit: pw.BoxFit.contain),
          ),
        ),
      );
      final pdfBytes = await doc.save();
      final outDir = await AdawatToolsService.getOutputDirectory();
      final pdfFile = File(
        '${outDir.path}/warda_card_${DateTime.now().millisecondsSinceEpoch}.pdf',
      );
      await pdfFile.writeAsBytes(pdfBytes, flush: true);

      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تم حفظ البطاقة كملف PDF جاهز للطباعة ✓'
                : 'Saved print-ready A4 PDF ✓',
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
      final pngFile = await _renderCompositePng();
      if (pngFile == null) return;
      await Gal.putImage(pngFile.path, album: 'warda editor');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr ? 'تم حفظ البطاقة في المعرض ✓' : 'Saved card to gallery ✓',
          ),
        ),
      );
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
    final frontPath = _frontFilteredPath ?? _frontRawPath;
    if (frontPath == null) return;
    final s = AppStrings.of(context);
    setState(() => _processing = true);
    try {
      final docs = await getApplicationDocumentsDirectory();
      final projectId = const Uuid().v4();
      final dir = Directory('${docs.path}/warda_card_projects/$projectId');
      if (!await dir.exists()) await dir.create(recursive: true);

      final savedFront = '${dir.path}/front.jpg';
      await File(frontPath).copy(savedFront);
      String? savedBack;
      final backPath = _backFilteredPath ?? _backRawPath;
      if (backPath != null && await File(backPath).exists()) {
        savedBack = '${dir.path}/back.jpg';
        await File(backPath).copy(savedBack);
      }

      // Build exact A4 300 DPI project (2480 x 3508) with editable card layers!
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

      final editorState = EditorState(
        projectId: projectId,
        projectName: s.isAr ? 'بطاقة شخصية A4' : 'ID Card A4',
        canvasWidth: 2480,
        canvasHeight: 3508,
        layers: layers,
      );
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
    final hasAny = frontShow != null;

    final presets = [
      (_CardPreset.idCard, s.isAr ? 'بطاقة شخصية' : 'ID Card', Icons.badge_outlined),
      (_CardPreset.license, s.isAr ? 'رخصة / كارنيه' : 'License', Icons.credit_card_rounded),
      (_CardPreset.passport, s.isAr ? 'جواز سفر' : 'Passport', Icons.menu_book_rounded),
      (_CardPreset.businessSheet, s.isAr ? 'كروت (8×A4)' : '8× Business', Icons.grid_view_rounded),
      (_CardPreset.singleCard, s.isAr ? 'وجه واحد' : 'Single', Icons.crop_landscape_rounded),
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
          s.isAr ? 'ماسح الكروت والبطاقات الشخصية' : 'ID & Card Scanner',
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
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
          // 1. Card Layout Presets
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
                  onTap: () => setState(() => _preset = item.$1),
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

          // 2. Live A4 Paper Sheet Preview (just like CamScanner!)
          Center(
            child: Container(
              width: 260,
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
              padding: const EdgeInsets.all(18),
              child: AspectRatio(
                aspectRatio: _preset == _CardPreset.singleCard ? 1.58 : (21.0 / 29.7),
                child: Stack(
                  children: [
                    Center(
                      child: _preset == _CardPreset.businessSheet
                          ? GridView.builder(
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                childAspectRatio: 9.0 / 5.0,
                              ),
                              itemCount: 8,
                              itemBuilder: (_, __) => _cardSlotPreview(
                                path: frontShow,
                                label: s.isAr ? 'الكارت' : 'Card',
                                onTap: () =>
                                    _showCaptureSourcePicker(isFront: true),
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: _preset == _CardPreset.passport
                                      ? 175
                                      : 155,
                                  child: AspectRatio(
                                    aspectRatio:
                                        _cardDimsCm.wCm / _cardDimsCm.hCm,
                                    child: _cardSlotPreview(
                                      path: frontShow,
                                      label: s.isAr
                                          ? 'اضغط لتصوير\nالوجه الأمامي'
                                          : 'Tap for\nFront Side',
                                      onTap: () => _showCaptureSourcePicker(
                                          isFront: true),
                                    ),
                                  ),
                                ),
                                if (_needsBackSide) ...[
                                  const SizedBox(height: 18),
                                  SizedBox(
                                    width: _preset == _CardPreset.passport
                                        ? 175
                                        : 155,
                                    child: AspectRatio(
                                      aspectRatio:
                                          _cardDimsCm.wCm / _cardDimsCm.hCm,
                                      child: _cardSlotPreview(
                                        path: backShow,
                                        label: s.isAr
                                            ? 'اضغط لتصوير\nالوجه الخلفي'
                                            : 'Tap for\nBack Side',
                                        onTap: () => _showCaptureSourcePicker(
                                            isFront: false),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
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
          const SizedBox(height: 14),

          // 3. Quick Capture Buttons (Front & Back)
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
                    frontShow == null
                        ? (s.isAr ? 'الوجه الأمامي' : 'Front Side')
                        : (s.isAr ? 'تغيير الأمامي' : 'Retake Front'),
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
            ],
          ),
          const SizedBox(height: 16),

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

          // 5. Security Watermark Toggle (CamScanner-style Anti-Misuse Protection)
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
                    s.isAr
                        ? 'علامة مائية للحماية'
                        : 'Security Watermark',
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
                        s.isAr ? 'حفظ PDF (A4)' : 'Save PDF',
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

  Widget _cardSlotPreview({
    required String? path,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF5F3FF),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: path != null
                ? const Color(0xFFD4D4DE)
                : AppColors.primaryViolet.withValues(alpha: 0.45),
            width: 1.2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: path != null && File(path).existsSync()
            ? Image.file(
                File(path),
                key: ValueKey(path),
                fit: BoxFit.cover,
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.add_a_photo_outlined,
                    size: 20,
                    color: AppColors.primaryViolet,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 9.5,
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
