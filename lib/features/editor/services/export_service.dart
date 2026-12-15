import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

enum ExportFormat { png, jpg, pdf }

class ExportOptions {
  final ExportFormat format;
  final int quality; // 60..100 (default 100 = Maximum Print Quality!)
  final int scaleMultiplier; // 1 = HD, 2 = 2K Print, 4 = Ultra 4K Print (DEFAULT!)
  final bool transparentBackground;

  const ExportOptions({
    this.format = ExportFormat.png,
    this.quality = 100,
    this.scaleMultiplier = 4,
    this.transparentBackground = false,
  });

  /// Computes exact target pixel dimensions based on true design resolution
  /// (e.g., A4 2480×3508 at 300 DPI) and the chosen quality tier!
  ({int width, int height}) resolveTargetPixels(int designW, int designH) {
    final safeW = math.max(100, designW);
    final safeH = math.max(100, designH);
    final aspect = safeW / safeH;
    final baseLongest = math.max(safeW, safeH).toDouble();

    // Target longest edge by quality tier:
    // 1x (HD): at least 1800px or native design size (capped 2600)
    // 2x (2K): at least 2600px or 1.25x design size (capped 3400)
    // 4x (Ultra 4K Print - DEFAULT): at least 3508px (full A4 300 DPI) up to 4200px!
    double targetLongest;
    if (scaleMultiplier <= 1) {
      targetLongest = baseLongest.clamp(1800.0, 2600.0);
    } else if (scaleMultiplier == 2) {
      targetLongest = math.max(baseLongest * 1.15, 2600.0).clamp(2400.0, 3400.0);
    } else {
      targetLongest = math.max(baseLongest * 1.25, 3508.0).clamp(3200.0, 4200.0);
    }

    int outW;
    int outH;
    if (aspect >= 1.0) {
      outW = targetLongest.round();
      outH = math.max(1, (outW / aspect).round());
    } else {
      outH = targetLongest.round();
      outW = math.max(1, (outH * aspect).round());
    }
    return (width: outW, height: outH);
  }

  /// Human-readable file size estimate for live preview before exporting.
  String estimateSizeLabel(int designWidth, int designHeight) {
    final target = resolveTargetPixels(designWidth, designHeight);
    final pixels = target.width * target.height;
    final bytesPerPixel = format == ExportFormat.png
        ? 1.15
        : format == ExportFormat.pdf
            ? 0.95
            : (0.20 + (quality / 100.0) * 0.55);
    final kb = (pixels * bytesPerPixel) / 1024.0;
    if (kb >= 1024) {
      return '${(kb / 1024).toStringAsFixed(1)} MB';
    }
    return '${kb.round()} KB';
  }
}

class ExportService {
  ExportService._();

  /// Captures the editor canvas [RepaintBoundary] at TRUE print-grade Ultra-HD resolution
  /// and trims any sub-pixel fractional right/bottom sliver so there is ZERO white line!
  static Future<Uint8List?> captureCleanPng({
    required GlobalKey boundaryKey,
    required ExportOptions options,
    required int designWidth,
    required int designHeight,
  }) async {
    final ctx = boundaryKey.currentContext;
    if (ctx == null) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return null;

    final logicalW = math.max(1.0, renderObject.size.width);
    final logicalH = math.max(1.0, renderObject.size.height);
    final target = options.resolveTargetPixels(designWidth, designHeight);

    // Compute exact pixelRatio needed to reach full Ultra-HD target resolution!
    final neededRatio = math.max(
      target.width / logicalW,
      target.height / logicalH,
    );
    // Keep within safe GPU texture limits (up to 4200px max edge)
    final maxTextureRatio = 4200.0 / math.max(logicalW, logicalH);
    final captureRatio = neededRatio.clamp(1.0, maxTextureRatio).toDouble();

    final ui.Image rawImage = await renderObject.toImage(pixelRatio: captureRatio);

    // Exact source rect excluding any fractional ceil() padding on right & bottom edges!
    final double exactSrcW = math.min(
      rawImage.width.toDouble(),
      (logicalW * captureRatio).floorToDouble(),
    );
    final double exactSrcH = math.min(
      rawImage.height.toDouble(),
      (logicalH * captureRatio).floorToDouble(),
    );

    // Inset 0.75px on right & bottom only when image isn't transparent to guarantee
    // ZERO sub-pixel anti-alias bleed line at the canvas boundary!
    final double trimEdge = options.transparentBackground ? 0.0 : 1.0;
    final double srcW = math.max(1.0, exactSrcW - trimEdge);
    final double srcH = math.max(1.0, exactSrcH - trimEdge);

    final int outW = math.min(target.width, 4200);
    final int outH = math.min(target.height, 4200);

    // Re-composite cleanly onto an exact integer targetW × targetH canvas
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    canvas.drawImageRect(
      rawImage,
      ui.Rect.fromLTWH(0, 0, srcW, srcH),
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      ui.Paint()
        ..filterQuality = ui.FilterQuality.high
        ..isAntiAlias = true,
    );
    final picture = recorder.endRecording();
    final ui.Image crispImage = await picture.toImage(outW, outH);
    rawImage.dispose();
    picture.dispose();

    final byteData = await crispImage.toByteData(format: ui.ImageByteFormat.png);
    crispImage.dispose();
    return byteData?.buffer.asUint8List();
  }

  /// Captures a single page and encodes into Ultra-HD PNG, JPG, or Print-Ready PDF.
  static Future<Uint8List?> captureAndEncode({
    required GlobalKey boundaryKey,
    required ExportOptions options,
    required int designWidth,
    required int designHeight,
  }) async {
    final pngBytes = await captureCleanPng(
      boundaryKey: boundaryKey,
      options: options,
      designWidth: designWidth,
      designHeight: designHeight,
    );
    if (pngBytes == null) return null;

    switch (options.format) {
      case ExportFormat.png:
        return pngBytes;

      case ExportFormat.jpg:
        final decoded = img.decodePng(pngBytes);
        if (decoded == null) return pngBytes;
        return Uint8List.fromList(
          img.encodeJpg(decoded, quality: options.quality.clamp(60, 100)),
        );

      case ExportFormat.pdf:
        return buildPrintReadyPdf(
          pagePngList: [pngBytes],
          designWidth: designWidth,
          designHeight: designHeight,
          title: 'warda editor Print',
        );
    }
  }

  /// Builds a Canva-Grade Print-Ready PDF at exact physical 300 DPI dimensions
  /// (e.g., A4 2480×3508 px -> exact 21.0 × 29.7 cm ISO-216 print page, full edge-to-edge bleed,
  /// zero white border lines, supports single AND multi-page designs!).
  static Future<Uint8List> buildPrintReadyPdf({
    required List<Uint8List> pagePngList,
    required int designWidth,
    required int designHeight,
    String title = 'warda editor Design',
  }) async {
    // At 300 DPI: 1 inch = 300 px = 72 PDF points (PdfPageFormat.inch = 72.0).
    // A4 (2480 × 3508 px) -> 595.2 × 841.92 pt = EXACT 21.0 × 29.7 cm!
    // 10×15 photo (1181 × 1772 px) -> 283.44 × 425.28 pt = EXACT 10.0 × 15.0 cm!
    final double pageW = (math.max(100, designWidth) / 300.0) * PdfPageFormat.inch;
    final double pageH = (math.max(100, designHeight) / 300.0) * PdfPageFormat.inch;
    final pageFormat = PdfPageFormat(pageW, pageH, marginAll: 0);

    final pdf = pw.Document(
      title: title,
      creator: 'warda editor Studio',
      compress: true,
    );

    for (final pngBytes in pagePngList) {
      final memImage = pw.MemoryImage(pngBytes);
      pdf.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.SizedBox(
            width: pageW,
            height: pageH,
            child: pw.Image(
              memImage,
              width: pageW,
              height: pageH,
              fit: pw.BoxFit.fill,
            ),
          ),
        ),
      );
    }

    return pdf.save();
  }

  static String _ext(ExportFormat format) {
    switch (format) {
      case ExportFormat.png:
        return 'png';
      case ExportFormat.jpg:
        return 'jpg';
      case ExportFormat.pdf:
        return 'pdf';
    }
  }

  /// Writes encoded file cleanly and saves PNG/JPG to phone Gallery ("warda editor" album)
  /// or PDF to accessible Downloads / app exports folder!
  static Future<File?> saveDesign({
    required Uint8List bytes,
    required ExportOptions options,
    required String projectName,
    bool saveToGallery = true,
  }) async {
    // Keep the exact name the user typed (Arabic/English/spaces), stripping only
    // illegal filesystem characters — ZERO random/timestamp numbers appended!
    final cleanName = projectName
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    final baseName = cleanName.isEmpty ? 'warda design' : cleanName;
    final fileName = '$baseName.${_ext(options.format)}';

    File file;
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      // Desktop (Windows/Linux/macOS): always save cleanly into Downloads/warda_editor!
      final dl = await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
      final sep = Platform.pathSeparator;
      final targetDir = Directory('${dl.path}${sep}warda_editor');
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      file = File('${targetDir.path}$sep$fileName');
      await file.writeAsBytes(bytes, flush: true);
      if (saveToGallery && options.format != ExportFormat.pdf) {
        try {
          await Gal.putImage(file.path, album: 'warda editor');
        } catch (_) {}
      }
      return file;
    }

    if (options.format == ExportFormat.pdf) {
      // Save PDF in public Downloads/warda_editor when accessible, with safe fallback to app docs
      Directory targetDir;
      final publicDownloads = Directory('/storage/emulated/0/Download/warda_editor');
      try {
        if (!await publicDownloads.exists()) {
          await publicDownloads.create(recursive: true);
        }
        targetDir = publicDownloads;
      } catch (_) {
        final docs = await getApplicationDocumentsDirectory();
        targetDir = Directory('${docs.path}/exports');
        if (!await targetDir.exists()) {
          await targetDir.create(recursive: true);
        }
      }
      file = File('${targetDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
    } else {
      final dir = await getTemporaryDirectory();
      file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);

      if (saveToGallery) {
        final hasAccess = await Gal.hasAccess(toAlbum: true);
        if (!hasAccess) {
          await Gal.requestAccess(toAlbum: true);
        }
        await Gal.putImage(file.path, album: 'warda editor');
      }
    }

    return file;
  }

  static Future<void> shareFile(File file, {String? subject}) async {
    final name = file.path.split(RegExp(r'[/\\]')).last;
    await Share.shareXFiles(
      [XFile(file.path, name: name)],
      text: subject ?? 'Created with warda editor',
    );
  }

  static Future<void> shareFiles(List<File> files, {String? subject}) async {
    if (files.isEmpty) return;
    if (files.length == 1) {
      await shareFile(files.first, subject: subject);
      return;
    }
    final xfiles = files
        .map((f) => XFile(f.path, name: f.path.split(RegExp(r'[/\\]')).last))
        .toList();
    await Share.shareXFiles(
      xfiles,
      text: subject ?? 'Created with warda editor',
    );
  }
}
