import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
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
  final int quality; // 50..100
  final int scaleMultiplier; // 1, 2, 4
  final bool transparentBackground;

  const ExportOptions({
    this.format = ExportFormat.png,
    this.quality = 92,
    this.scaleMultiplier = 2,
    this.transparentBackground = false,
  });

  /// Rough human-readable size estimate for live preview before exporting.
  String estimateSizeLabel(int width, int height) {
    final pixels = width * height * scaleMultiplier * scaleMultiplier;
    final bytesPerPixel = format == ExportFormat.png
        ? 1.45
        : format == ExportFormat.pdf
            ? 1.25
            : (0.18 + (quality / 100.0) * 0.45);
    final kb = (pixels * bytesPerPixel) / 1024.0;
    if (kb >= 1024) {
      return '${(kb / 1024).toStringAsFixed(1)} MB';
    }
    return '${kb.round()} KB';
  }
}

class ExportService {
  ExportService._();

  /// Captures the editor canvas [RepaintBoundary] at the chosen scale (1x/2x/4x)
  /// and encodes into PNG, JPG, or PDF bytes.
  static Future<Uint8List?> captureAndEncode({
    required GlobalKey boundaryKey,
    required ExportOptions options,
  }) async {
    final ctx = boundaryKey.currentContext;
    if (ctx == null) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return null;

    final maxEdge = renderObject.size.longestSide.clamp(1.0, 4096.0);
    final maxSafeRatio = (3600.0 / maxEdge).clamp(1.0, 4.0);
    final pixelRatio = options.scaleMultiplier.toDouble().clamp(1.0, maxSafeRatio);
    final ui.Image image = await renderObject.toImage(pixelRatio: pixelRatio);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    final pngBytes = byteData.buffer.asUint8List();

    switch (options.format) {
      case ExportFormat.png:
        return pngBytes;

      case ExportFormat.jpg:
        final decoded = img.decodePng(pngBytes);
        if (decoded == null) return pngBytes;
        return Uint8List.fromList(img.encodeJpg(decoded, quality: options.quality));

      case ExportFormat.pdf:
        final pdf = pw.Document();
        final memImage = pw.MemoryImage(pngBytes);
        pdf.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(
              image.width.toDouble(),
              image.height.toDouble(),
            ),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Center(child: pw.Image(memImage, fit: pw.BoxFit.contain)),
          ),
        );
        return pdf.save();
    }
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

  /// Writes encoded file to temp storage and optionally saves PNG/JPG to device Gallery.
  static Future<File?> saveDesign({
    required Uint8List bytes,
    required ExportOptions options,
    required String projectName,
    bool saveToGallery = true,
  }) async {
    final safeName = projectName
        .replaceAll(RegExp(r'[^a-zA-Z0-9\u0600-\u06FF_-]+'), '_')
        .trim();
    final fileName =
        '${safeName.isEmpty ? 'pixora_design' : safeName}_${DateTime.now().millisecondsSinceEpoch}.${_ext(options.format)}';

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes);

    if (saveToGallery && options.format != ExportFormat.pdf) {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        await Gal.requestAccess(toAlbum: true);
      }
      await Gal.putImage(file.path, album: 'warda editor');
    }

    return file;
  }

  static Future<void> shareFile(File file, {String? subject}) async {
    await Share.shareXFiles([XFile(file.path)], text: subject ?? 'Created with warda editor');
  }
}
