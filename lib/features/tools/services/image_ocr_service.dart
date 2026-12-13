import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class OcrTextBox {
  final double x; // normalized 0..1 left
  final double y; // normalized 0..1 top
  final double w; // normalized 0..1 width
  final double h; // normalized 0..1 height
  final String text;
  final double confidence;

  const OcrTextBox({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.text,
    required this.confidence,
  });
}

class OcrImageResult {
  final String text;
  final int boxCount;
  final int imageWidth;
  final int imageHeight;
  final List<OcrTextBox> boxes;

  const OcrImageResult({
    required this.text,
    required this.boxCount,
    required this.imageWidth,
    required this.imageHeight,
    required this.boxes,
  });
}

class OcrPdfPageResult {
  final int pageNumber;
  final String text;
  final int boxCount;

  const OcrPdfPageResult({
    required this.pageNumber,
    required this.text,
    required this.boxCount,
  });
}

/// On-Device Offline Bilingual (Arabic + English + Digits) AI OCR Engine:
/// Uses PaddleOCR PP-OCRv5 Mobile ONNX models (~12.8 MB total, one-time download,
/// then 100% offline forever inside warda editor!).
class ImageOcrService {
  ImageOcrService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/adawat');

  static const String _detUrl =
      'https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det_onnx/resolve/main/inference.onnx';
  static const String _detFileName = 'ppocr_v5_mobile_det.onnx';
  static const int _detExpectedBytes = 4826518;
  static const int _detMinBytes = 4 * 1024 * 1024;

  static const String _recUrl =
      'https://huggingface.co/PaddlePaddle/arabic_PP-OCRv5_mobile_rec_onnx/resolve/main/inference.onnx';
  static const String _recFileName = 'arabic_ppocr_v5_mobile_rec.onnx';
  static const int _recExpectedBytes = 7998947;
  static const int _recMinBytes = 7 * 1024 * 1024;

  static HttpClient? _activeClient;
  static bool _cancelled = false;

  static Future<Directory> _modelsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_ai_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<({File det, File rec})> _modelFiles() async {
    final dir = await _modelsDir();
    return (
      det: File('${dir.path}/$_detFileName'),
      rec: File('${dir.path}/$_recFileName'),
    );
  }

  static Future<bool> isModelsReady() async {
    try {
      final files = await _modelFiles();
      return await files.det.exists() &&
          await files.det.length() >= _detMinBytes &&
          await files.rec.exists() &&
          await files.rec.length() >= _recMinBytes;
    } catch (_) {
      return false;
    }
  }

  static void cancelDownload() {
    _cancelled = true;
    try {
      _activeClient?.close(force: true);
    } catch (_) {}
    _activeClient = null;
  }

  static Future<({String detPath, String recPath})> ensureModelsReady({
    void Function(double progress, int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final files = await _modelFiles();
    final detOk =
        await files.det.exists() && await files.det.length() >= _detMinBytes;
    final recOk =
        await files.rec.exists() && await files.rec.length() >= _recMinBytes;

    if (detOk && recOk) {
      return (detPath: files.det.path, recPath: files.rec.path);
    }

    _cancelled = false;
    final totalAll = (detOk ? 0 : _detExpectedBytes) +
        (recOk ? 0 : _recExpectedBytes);
    int doneBefore = 0;

    if (!detOk) {
      await _downloadSingleFile(
        url: _detUrl,
        target: files.det,
        minBytes: _detMinBytes,
        fallbackBytes: _detExpectedBytes,
        onProgress: (r, _) {
          if (totalAll > 0) {
            onProgress?.call(
              ((doneBefore + r) / totalAll).clamp(0.0, 1.0),
              doneBefore + r,
              totalAll,
            );
          }
        },
      );
      doneBefore += await files.det.length();
    }

    if (!recOk) {
      await _downloadSingleFile(
        url: _recUrl,
        target: files.rec,
        minBytes: _recMinBytes,
        fallbackBytes: _recExpectedBytes,
        onProgress: (r, _) {
          if (totalAll > 0) {
            onProgress?.call(
              ((doneBefore + r) / totalAll).clamp(0.0, 1.0),
              doneBefore + r,
              totalAll,
            );
          }
        },
      );
    }

    onProgress?.call(1.0, totalAll, totalAll);
    return (detPath: files.det.path, recPath: files.rec.path);
  }

  static Future<void> _downloadSingleFile({
    required String url,
    required File target,
    required int minBytes,
    required int fallbackBytes,
    required void Function(int received, int expected) onProgress,
  }) async {
    final tmpFile = File('${target.path}.tmp');
    IOSink? sink;
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20)
        ..idleTimeout = const Duration(seconds: 45);
      _activeClient = client;

      final req = await client.getUrl(Uri.parse(url));
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-OCR/2.40');
      final resp = await req.close().timeout(const Duration(seconds: 45));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        throw Exception('OCR model HTTP ${resp.statusCode}');
      }

      final expected =
          resp.contentLength > 512 * 1024 ? resp.contentLength : fallbackBytes;
      if (await tmpFile.exists()) await tmpFile.delete();
      sink = tmpFile.openWrite();

      int received = 0;
      DateTime lastEmit = DateTime.now();
      await for (final chunk in resp) {
        if (_cancelled) throw Exception('Cancelled');
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 90 ||
            received >= expected) {
          lastEmit = now;
          onProgress(received, expected);
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final finalLen = await tmpFile.length();
      if (finalLen < minBytes) {
        throw Exception('Incomplete OCR model ($finalLen bytes)');
      }
      if (await target.exists()) await target.delete();
      await tmpFile.rename(target.path);
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      try {
        client?.close(force: true);
      } catch (_) {}
      _activeClient = null;
    }
  }

  /// Extracts text + per-line bounding boxes from any photo/screenshot/document image.
  static Future<OcrImageResult> recognizeImageText({
    required String imagePath,
    required String detModelPath,
    required String recModelPath,
    bool applyBidi = true,
  }) async {
    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'recognizeImageText',
      {
        'imagePath': imagePath,
        'detModelPath': detModelPath,
        'recModelPath': recModelPath,
        'applyBidi': applyBidi,
      },
    );
    if (res == null) throw Exception('OCR returned empty response');

    final rawBoxes = (res['boxes'] as List<Object?>?) ?? const [];
    final boxes = <OcrTextBox>[];
    for (final item in rawBoxes) {
      if (item is Map<Object?, Object?>) {
        boxes.add(
          OcrTextBox(
            x: (item['x'] as num?)?.toDouble() ?? 0.0,
            y: (item['y'] as num?)?.toDouble() ?? 0.0,
            w: (item['w'] as num?)?.toDouble() ?? 0.0,
            h: (item['h'] as num?)?.toDouble() ?? 0.0,
            text: (item['text'] as String?) ?? '',
            confidence: (item['confidence'] as num?)?.toDouble() ?? 0.0,
          ),
        );
      }
    }

    return OcrImageResult(
      text: (res['text'] as String?) ?? '',
      boxCount: (res['boxCount'] as num?)?.toInt() ?? boxes.length,
      imageWidth: (res['imageWidth'] as num?)?.toInt() ?? 0,
      imageHeight: (res['imageHeight'] as num?)?.toInt() ?? 0,
      boxes: boxes,
    );
  }

  /// Extracts text page-by-page from a scanned/image PDF using Android PdfRenderer + PP-OCRv5!
  static Future<List<OcrPdfPageResult>> recognizePdfPages({
    required String pdfPath,
    required String detModelPath,
    required String recModelPath,
    List<int>? pageIndices,
    bool applyBidi = true,
  }) async {
    final raw = await _channel.invokeMethod<List<Object?>>(
      'recognizePdfPages',
      {
        'pdfPath': pdfPath,
        'detModelPath': detModelPath,
        'recModelPath': recModelPath,
        if (pageIndices != null) 'pageIndices': pageIndices,
        'applyBidi': applyBidi,
      },
    );
    if (raw == null) return const [];
    final out = <OcrPdfPageResult>[];
    for (final item in raw) {
      if (item is Map<Object?, Object?>) {
        out.add(
          OcrPdfPageResult(
            pageNumber: (item['pageNumber'] as num?)?.toInt() ?? 1,
            text: (item['text'] as String?) ?? '',
            boxCount: (item['boxCount'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }
    return out;
  }
}
