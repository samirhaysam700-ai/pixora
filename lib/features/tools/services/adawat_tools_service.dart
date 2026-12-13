import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Dart bridge to native `AdawatToolsHelper.kt` (`com.pixora.app/adawat`) on Android,
/// with pure-Dart + PDFium desktop implementations on Windows/Linux/macOS!
class AdawatToolsService {
  AdawatToolsService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/adawat');

  /// Returns a reliable user-accessible output folder (`Downloads/warda_editor` when writable,
  /// falling back to app external/documents directory).
  static Future<Directory> getOutputDirectory({String subFolder = ''}) async {
    if (!kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      try {
        final dl = await getDownloadsDirectory() ??
            await getApplicationDocumentsDirectory();
        final sep = Platform.pathSeparator;
        final dir = Directory(
          subFolder.isEmpty
              ? '${dl.path}${sep}warda_editor'
              : '${dl.path}${sep}warda_editor$sep$subFolder',
        );
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {}
    }

    try {
      final downloads = Directory(
        subFolder.isEmpty
            ? '/storage/emulated/0/Download/warda_editor'
            : '/storage/emulated/0/Download/warda_editor/$subFolder',
      );
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      final probe = File(
          '${downloads.path}/.probe_${DateTime.now().millisecondsSinceEpoch}');
      await probe.writeAsString('ok');
      await probe.delete();
      return downloads;
    } catch (_) {
      final base = await getApplicationDocumentsDirectory();
      final fallback = Directory(
        subFolder.isEmpty
            ? '${base.path}/warda_exports'
            : '${base.path}/warda_exports/$subFolder',
      );
      if (!await fallback.exists()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  static Future<
          ({
            String outputPath,
            int beforeBytes,
            int afterBytes,
            int width,
            int height
          })>
      convertImage({
    required String inputPath,
    required String outputPath,
    required String targetFormat,
    int quality = 90,
    int maxEdge = 0,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _convertImageDesktop(
        inputPath: inputPath,
        outputPath: outputPath,
        targetFormat: targetFormat,
        quality: quality,
        maxEdge: maxEdge,
      );
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'convertImage',
      {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'targetFormat': targetFormat,
        'quality': quality,
        'maxEdge': maxEdge,
      },
    );
    if (res == null) throw Exception('Conversion failed');
    return (
      outputPath: (res['outputPath'] as String?) ?? outputPath,
      beforeBytes: (res['beforeBytes'] as num?)?.toInt() ?? 0,
      afterBytes: (res['afterBytes'] as num?)?.toInt() ?? 0,
      width: (res['width'] as num?)?.toInt() ?? 0,
      height: (res['height'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<String> applyScanFilter({
    required String inputPath,
    required String outputPath,
    required String mode, // original | magic | document | bw
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _applyScanFilterDesktop(
        inputPath: inputPath,
        outputPath: outputPath,
        mode: mode,
      );
    }

    final res = await _channel.invokeMethod<String>(
      'applyScanFilter',
      {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'mode': mode,
      },
    );
    if (res == null || res.isEmpty) throw Exception('Scan filter failed');
    return res;
  }

  static Future<({String outputPath, int pageCount, int bytes})> mergePdfs({
    required List<String> inputPaths,
    required String outputPath,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _mergePdfsDesktop(inputPaths: inputPaths, outputPath: outputPath);
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'mergePdfs',
      {
        'inputPaths': inputPaths,
        'outputPath': outputPath,
      },
    );
    if (res == null) throw Exception('Merge failed');
    return (
      outputPath: (res['outputPath'] as String?) ?? outputPath,
      pageCount: (res['pageCount'] as num?)?.toInt() ?? 0,
      bytes: (res['bytes'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<({String outputPath, int pageCount, int bytes})> organizePdf({
    required String inputPath,
    required String outputPath,
    required List<int> pageIndices,
    required List<int> rotations,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _organizePdfDesktop(
        inputPath: inputPath,
        outputPath: outputPath,
        pageIndices: pageIndices,
        rotations: rotations,
      );
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'organizePdf',
      {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'pageIndices': pageIndices,
        'rotations': rotations,
      },
    );
    if (res == null) throw Exception('Organize PDF failed');
    return (
      outputPath: (res['outputPath'] as String?) ?? outputPath,
      pageCount: (res['pageCount'] as num?)?.toInt() ?? 0,
      bytes: (res['bytes'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<List<String>> splitPdf({
    required String inputPath,
    required String outputDir,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _splitPdfDesktop(inputPath: inputPath, outputDir: outputDir);
    }

    final res = await _channel.invokeMethod<List<Object?>>(
      'splitPdf',
      {
        'inputPath': inputPath,
        'outputDir': outputDir,
      },
    );
    return (res ?? const []).map((e) => e.toString()).toList();
  }

  static Future<({String outputPath, int beforeBytes, int afterBytes})>
      compressPdf({
    required String inputPath,
    required String outputPath,
    String level = 'balanced',
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _compressPdfDesktop(
        inputPath: inputPath,
        outputPath: outputPath,
        level: level,
      );
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'compressPdf',
      {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'level': level,
      },
    );
    if (res == null) throw Exception('Compress PDF failed');
    return (
      outputPath: (res['outputPath'] as String?) ?? outputPath,
      beforeBytes: (res['beforeBytes'] as num?)?.toInt() ?? 0,
      afterBytes: (res['afterBytes'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<String> extractPdfText(String inputPath) async {
    if (!kIsWeb && !Platform.isAndroid) {
      // Digital text extraction falls back to scanned AI OCR flow on Windows.
      return '';
    }
    final res = await _channel.invokeMethod<String>(
      'extractPdfText',
      {'inputPath': inputPath},
    );
    return res ?? '';
  }

  /// Extracts text page-by-page for [pageIndices] (0-based), or all pages if null/empty.
  static Future<List<({int pageNumber, String text})>> extractPdfTextByPages(
    String inputPath, {
    List<int>? pageIndices,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      final bytes = await File(inputPath).readAsBytes();
      int count = 0;
      await for (final _ in Printing.raster(bytes, dpi: 24)) {
        count++;
      }
      final targets = (pageIndices == null || pageIndices.isEmpty)
          ? List<int>.generate(count, (i) => i)
          : pageIndices.where((i) => i >= 0 && i < count).toList();
      return targets.map((i) => (pageNumber: i + 1, text: '')).toList();
    }

    final res = await _channel.invokeMethod<List<Object?>>(
      'extractPdfTextByPages',
      {
        'inputPath': inputPath,
        if (pageIndices != null && pageIndices.isNotEmpty)
          'pageIndices': pageIndices,
      },
    );
    final out = <({int pageNumber, String text})>[];
    for (final item in (res ?? const [])) {
      if (item is Map) {
        final pageNum =
            (item['pageNumber'] as num?)?.toInt() ?? (out.length + 1);
        final text = (item['text'] as String?) ?? '';
        out.add((pageNumber: pageNum, text: text));
      }
    }
    return out;
  }

  static Future<List<String>> pdfToImages({
    required String inputPath,
    required String outputDir,
    String format = 'png',
    int quality = 92,
    int dpi = 220,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _pdfToImagesDesktop(
        inputPath: inputPath,
        outputDir: outputDir,
        format: format,
        quality: quality,
        dpi: dpi,
      );
    }

    final res = await _channel.invokeMethod<List<Object?>>(
      'pdfToImages',
      {
        'inputPath': inputPath,
        'outputDir': outputDir,
        'format': format,
        'quality': quality,
        'dpi': dpi,
      },
    );
    return (res ?? const []).map((e) => e.toString()).toList();
  }

  static Future<({String outputPath, int pageCount, int bytes})> documentToPdf({
    required String inputPath,
    required String outputPath,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _documentToPdfDesktop(
          inputPath: inputPath, outputPath: outputPath);
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'documentToPdf',
      {
        'inputPath': inputPath,
        'outputPath': outputPath,
      },
    );
    if (res == null) throw Exception('Document conversion failed');
    return (
      outputPath: (res['outputPath'] as String?) ?? outputPath,
      pageCount: (res['pageCount'] as num?)?.toInt() ?? 1,
      bytes: (res['bytes'] as num?)?.toInt() ?? 0,
    );
  }

  // ==================== DESKTOP PURE-DART / PDFIUM IMPLEMENTATIONS ====================

  static Future<
          ({
            String outputPath,
            int beforeBytes,
            int afterBytes,
            int width,
            int height
          })>
      _convertImageDesktop({
    required String inputPath,
    required String outputPath,
    required String targetFormat,
    required int quality,
    required int maxEdge,
  }) async {
    final fmt = targetFormat.toLowerCase();
    final rawBytes = await File(inputPath).readAsBytes();
    final beforeBytes = rawBytes.length;

    if (fmt == 'pdf') {
      final decoded = await Isolate.run(() {
        final im = img.decodeImage(rawBytes);
        if (im == null) return null;
        final oriented = img.bakeOrientation(im);
        final resized = maxEdge > 0 && math.max(oriented.width, oriented.height) > maxEdge
            ? (oriented.width >= oriented.height
                ? img.copyResize(oriented, width: maxEdge, interpolation: img.Interpolation.cubic)
                : img.copyResize(oriented, height: maxEdge, interpolation: img.Interpolation.cubic))
            : oriented;
        return (
          w: resized.width,
          h: resized.height,
          jpg: Uint8List.fromList(img.encodeJpg(resized, quality: quality.clamp(35, 100))),
        );
      });
      if (decoded == null) throw Exception('Unsupported image file');
      final doc = pw.Document();
      final mem = pw.MemoryImage(decoded.jpg);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(
            decoded.w.toDouble().clamp(120.0, 2400.0),
            decoded.h.toDouble().clamp(120.0, 2400.0),
          ),
          build: (_) => pw.Center(child: pw.Image(mem, fit: pw.BoxFit.contain)),
        ),
      );
      final pdfBytes = await doc.save();
      await File(outputPath).writeAsBytes(pdfBytes, flush: true);
      return (
        outputPath: outputPath,
        beforeBytes: beforeBytes,
        afterBytes: pdfBytes.length,
        width: decoded.w,
        height: decoded.h,
      );
    }

    final result = await Isolate.run(() {
      final im = img.decodeImage(rawBytes);
      if (im == null) return null;
      var work = img.bakeOrientation(im);
      if (maxEdge > 0 && math.max(work.width, work.height) > maxEdge) {
        work = work.width >= work.height
            ? img.copyResize(work, width: maxEdge, interpolation: img.Interpolation.cubic)
            : img.copyResize(work, height: maxEdge, interpolation: img.Interpolation.cubic);
      }
      final Uint8List outBytes;
      switch (fmt) {
        case 'jpg':
        case 'jpeg':
          outBytes = Uint8List.fromList(
              img.encodeJpg(work, quality: quality.clamp(25, 100)));
          break;
        case 'bmp':
          outBytes = Uint8List.fromList(img.encodeBmp(work));
          break;
        case 'tiff':
        case 'tif':
          outBytes = Uint8List.fromList(img.encodeTiff(work));
          break;
        case 'ico':
          final icoImg = math.max(work.width, work.height) > 256
              ? img.copyResize(work, width: 256, height: 256, interpolation: img.Interpolation.cubic)
              : work;
          outBytes = Uint8List.fromList(img.encodeIco(icoImg));
          break;
        default:
          outBytes = Uint8List.fromList(img.encodePng(work));
          break;
      }
      return (w: work.width, h: work.height, bytes: outBytes);
    });

    if (result == null) throw Exception('Cannot decode image');
    await File(outputPath).writeAsBytes(result.bytes, flush: true);
    return (
      outputPath: outputPath,
      beforeBytes: beforeBytes,
      afterBytes: result.bytes.length,
      width: result.w,
      height: result.h,
    );
  }

  static Future<String> _applyScanFilterDesktop({
    required String inputPath,
    required String outputPath,
    required String mode,
  }) async {
    if (mode == 'original') {
      await File(inputPath).copy(outputPath);
      return outputPath;
    }
    final raw = await File(inputPath).readAsBytes();
    final outBytes = await Isolate.run(() {
      final im = img.decodeImage(raw);
      if (im == null) return raw;
      var work = img.bakeOrientation(im);
      if (mode == 'bw') {
        work = img.grayscale(work);
        work = img.adjustColor(work, contrast: 1.55, brightness: 1.06);
      } else if (mode == 'document') {
        work = img.adjustColor(work, contrast: 1.38, brightness: 1.12, saturation: 0.85);
      } else {
        // magic
        work = img.adjustColor(work, contrast: 1.24, brightness: 1.06, saturation: 1.18);
      }
      return Uint8List.fromList(img.encodeJpg(work, quality: 92));
    });
    await File(outputPath).writeAsBytes(outBytes, flush: true);
    return outputPath;
  }

  static Future<({String outputPath, int pageCount, int bytes})>
      _mergePdfsDesktop({
    required List<String> inputPaths,
    required String outputPath,
  }) async {
    final doc = pw.Document();
    int totalPages = 0;
    for (final p in inputPaths) {
      final pdfBytes = await File(p).readAsBytes();
      await for (final raster in Printing.raster(pdfBytes, dpi: 180)) {
        final png = await raster.toPng();
        final mem = pw.MemoryImage(png);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(
              raster.width * 72.0 / 180.0,
              raster.height * 72.0 / 180.0,
            ),
            build: (_) => pw.FullPage(
              ignoreMargins: true,
              child: pw.Image(mem, fit: pw.BoxFit.fill),
            ),
          ),
        );
        totalPages++;
      }
    }
    final out = await doc.save();
    await File(outputPath).writeAsBytes(out, flush: true);
    return (outputPath: outputPath, pageCount: totalPages, bytes: out.length);
  }

  static Future<({String outputPath, int pageCount, int bytes})>
      _organizePdfDesktop({
    required String inputPath,
    required String outputPath,
    required List<int> pageIndices,
    required List<int> rotations,
  }) async {
    final pdfBytes = await File(inputPath).readAsBytes();
    final rendered = <int, ({Uint8List png, int w, int h})>{};
    final uniquePages = pageIndices.toSet().toList()..sort();
    for (final idx in uniquePages) {
      final raster =
          await Printing.raster(pdfBytes, pages: [idx], dpi: 180).first;
      rendered[idx] = (
        png: await raster.toPng(),
        w: raster.width,
        h: raster.height,
      );
    }
    final doc = pw.Document();
    for (int i = 0; i < pageIndices.length; i++) {
      final idx = pageIndices[i];
      final rot = i < rotations.length ? (rotations[i] % 360) : 0;
      final item = rendered[idx];
      if (item == null) continue;
      Uint8List finalPng = item.png;
      int fw = item.w;
      int fh = item.h;
      if (rot != 0) {
        final rotated = await Isolate.run(() {
          final im = img.decodePng(item.png);
          if (im == null) return null;
          final r = img.copyRotate(im, angle: rot);
          return (png: Uint8List.fromList(img.encodePng(r)), w: r.width, h: r.height);
        });
        if (rotated != null) {
          finalPng = rotated.png;
          fw = rotated.w;
          fh = rotated.h;
        }
      }
      final mem = pw.MemoryImage(finalPng);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(fw * 72.0 / 180.0, fh * 72.0 / 180.0),
          build: (_) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Image(mem, fit: pw.BoxFit.fill),
          ),
        ),
      );
    }
    final out = await doc.save();
    await File(outputPath).writeAsBytes(out, flush: true);
    return (
      outputPath: outputPath,
      pageCount: pageIndices.length,
      bytes: out.length,
    );
  }

  static Future<List<String>> _splitPdfDesktop({
    required String inputPath,
    required String outputDir,
  }) async {
    final dir = Directory(outputDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final pdfBytes = await File(inputPath).readAsBytes();
    final outFiles = <String>[];
    int i = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: 180)) {
      i++;
      final png = await raster.toPng();
      final doc = pw.Document();
      final mem = pw.MemoryImage(png);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(
            raster.width * 72.0 / 180.0,
            raster.height * 72.0 / 180.0,
          ),
          build: (_) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Image(mem, fit: pw.BoxFit.fill),
          ),
        ),
      );
      final outPath =
          '${dir.path}${Platform.pathSeparator}page_${i.toString().padLeft(3, '0')}.pdf';
      await File(outPath).writeAsBytes(await doc.save(), flush: true);
      outFiles.add(outPath);
    }
    return outFiles;
  }

  static Future<({String outputPath, int beforeBytes, int afterBytes})>
      _compressPdfDesktop({
    required String inputPath,
    required String outputPath,
    required String level,
  }) async {
    final pdfBytes = await File(inputPath).readAsBytes();
    final beforeBytes = pdfBytes.length;
    final dpi = level == 'strong'
        ? 85.0
        : level == 'light'
            ? 150.0
            : 115.0;
    final jpgQuality = level == 'strong'
        ? 55
        : level == 'light'
            ? 84
            : 70;

    final doc = pw.Document();
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi)) {
      final png = await raster.toPng();
      final jpg = await Isolate.run(() {
        final im = img.decodePng(png);
        if (im == null) return png;
        return Uint8List.fromList(img.encodeJpg(im, quality: jpgQuality));
      });
      final mem = pw.MemoryImage(jpg);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(
            raster.width * 72.0 / dpi,
            raster.height * 72.0 / dpi,
          ),
          build: (_) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Image(mem, fit: pw.BoxFit.fill),
          ),
        ),
      );
    }
    final out = await doc.save();
    await File(outputPath).writeAsBytes(out, flush: true);
    return (
      outputPath: outputPath,
      beforeBytes: beforeBytes,
      afterBytes: out.length,
    );
  }

  static Future<List<String>> _pdfToImagesDesktop({
    required String inputPath,
    required String outputDir,
    required String format,
    required int quality,
    required int dpi,
  }) async {
    final dir = Directory(outputDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final pdfBytes = await File(inputPath).readAsBytes();
    final fmt = format.toLowerCase();
    final ext = fmt == 'jpg' ? 'jpg' : 'png';
    final files = <String>[];
    int i = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi.toDouble())) {
      i++;
      final png = await raster.toPng();
      final outPath =
          '${dir.path}${Platform.pathSeparator}page_${i.toString().padLeft(3, '0')}.$ext';
      if (ext == 'jpg') {
        final jpg = await Isolate.run(() {
          final im = img.decodePng(png);
          if (im == null) return png;
          return Uint8List.fromList(img.encodeJpg(im, quality: quality.clamp(35, 100)));
        });
        await File(outPath).writeAsBytes(jpg, flush: true);
      } else {
        await File(outPath).writeAsBytes(png, flush: true);
      }
      files.add(outPath);
    }
    return files;
  }

  static Future<({String outputPath, int pageCount, int bytes})>
      _documentToPdfDesktop({
    required String inputPath,
    required String outputPath,
  }) async {
    String raw = await File(inputPath).readAsString();
    if (inputPath.toLowerCase().endsWith('.html') ||
        inputPath.toLowerCase().endsWith('.htm')) {
      raw = raw
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</p>|</div>|</h[1-6]>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]*>'), '');
    }
    final lines = raw.split('\n');
    final doc = pw.Document();
    const linesPerPage = 42;
    int pages = 0;
    for (int i = 0; i < lines.length; i += linesPerPage) {
      final chunk = lines.sublist(i, math.min(lines.length, i + linesPerPage));
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (final l in chunk)
                pw.Text(
                  l.isEmpty ? ' ' : l,
                  style: const pw.TextStyle(fontSize: 11, lineSpacing: 4),
                ),
            ],
          ),
        ),
      );
      pages++;
    }
    if (pages == 0) {
      doc.addPage(pw.Page(build: (_) => pw.SizedBox()));
      pages = 1;
    }
    final out = await doc.save();
    await File(outputPath).writeAsBytes(out, flush: true);
    return (outputPath: outputPath, pageCount: pages, bytes: out.length);
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
