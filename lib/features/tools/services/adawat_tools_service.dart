import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Dart bridge to native `AdawatToolsHelper.kt` (`com.pixora.app/adawat`).
class AdawatToolsService {
  AdawatToolsService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/adawat');

  /// Returns a reliable user-accessible output folder (`Downloads/warda_editor` when writable,
  /// falling back to app external/documents directory).
  static Future<Directory> getOutputDirectory({String subFolder = ''}) async {
    try {
      final downloads = Directory(
        subFolder.isEmpty
            ? '/storage/emulated/0/Download/warda_editor'
            : '/storage/emulated/0/Download/warda_editor/$subFolder',
      );
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      final probe = File('${downloads.path}/.probe_${DateTime.now().millisecondsSinceEpoch}');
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

  static Future<({String outputPath, int beforeBytes, int afterBytes, int width, int height})>
      convertImage({
    required String inputPath,
    required String outputPath,
    required String targetFormat,
    int quality = 90,
    int maxEdge = 0,
  }) async {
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
        final pageNum = (item['pageNumber'] as num?)?.toInt() ?? (out.length + 1);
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

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
