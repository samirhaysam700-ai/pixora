import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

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
/// - On Android: PaddleOCR PP-OCRv5 Mobile ONNX (~12.8 MB 1-time download -> 100% offline!).
/// - On Windows: Built-in Windows 10/11 `Windows.Media.Ocr` offline engine + PDFium!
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
    if (!kIsWeb && !Platform.isAndroid) {
      return true;
    }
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
    if (!kIsWeb && !Platform.isAndroid) {
      onProgress?.call(1.0, 1, 1);
      return (detPath: 'windows_native', recPath: 'windows_native');
    }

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
    if (!kIsWeb && Platform.isWindows) {
      return _recognizeWindowsImage(imagePath);
    }
    if (!kIsWeb && !Platform.isAndroid) {
      throw Exception('OCR requires Android or Windows 10/11');
    }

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

  /// Extracts text page-by-page from a scanned/image PDF using Android PdfRenderer + PP-OCRv5
  /// (or PDFium + Windows.Media.Ocr on Windows!).
  static Future<List<OcrPdfPageResult>> recognizePdfPages({
    required String pdfPath,
    required String detModelPath,
    required String recModelPath,
    List<int>? pageIndices,
    bool applyBidi = true,
  }) async {
    if (!kIsWeb && Platform.isWindows) {
      return _recognizeWindowsPdfPages(pdfPath: pdfPath, pageIndices: pageIndices);
    }
    if (!kIsWeb && !Platform.isAndroid) {
      return const [];
    }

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

  // ==================== WINDOWS BUILT-IN WINRT OFFLINE OCR ====================

  static Future<OcrImageResult> _recognizeWindowsImage(String imagePath) async {
    final tmp = await getTemporaryDirectory();
    final psPath =
        '${tmp.path}${Platform.pathSeparator}warda_win_ocr_${DateTime.now().microsecondsSinceEpoch}.ps1';
    final outJsonPath =
        '${tmp.path}${Platform.pathSeparator}warda_win_ocr_${DateTime.now().microsecondsSinceEpoch}.json';

    const psScript = r'''
param([string]$ImgPath, [string]$OutPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
function Await($WinRtTask, $ResultType) {
  $netTask = $asTaskGeneric.MakeGenericMethod($ResultType).Invoke($null, @($WinRtTask))
  $netTask.Wait(-1) | Out-Null
  return $netTask.Result
}

[Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime] | Out-Null
[Windows.Storage.FileAccessMode, Windows.Storage, ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine, Windows.Media.Ocr, ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrResult, Windows.Media.Ocr, ContentType=WindowsRuntime] | Out-Null
[Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime] | Out-Null

$fullPath = (Resolve-Path -LiteralPath $ImgPath).Path
$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($fullPath)) ([Windows.Storage.StorageFile])
$stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$sb = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])

$engine = $null
try {
  $arLang = New-Object Windows.Globalization.Language("ar")
  if ([Windows.Media.Ocr.OcrEngine]::IsLanguageSupported($arLang)) {
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($arLang)
  }
} catch {}
if ($null -eq $engine) {
  $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
}
if ($null -eq $engine) {
  $enLang = New-Object Windows.Globalization.Language("en-US")
  $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($enLang)
}
if ($null -eq $engine) {
  throw "Windows OCR language pack is not installed on this PC."
}

$ocrRes = Await ($engine.RecognizeAsync($sb)) ([Windows.Media.Ocr.OcrResult])
$w = [double][Math]::Max(1, $sb.PixelWidth)
$h = [double][Math]::Max(1, $sb.PixelHeight)
$boxes = @()
foreach ($line in $ocrRes.Lines) {
  $minX = $w; $minY = $h; $maxX = 0.0; $maxY = 0.0
  foreach ($word in $line.Words) {
    $r = $word.BoundingRect
    if ($r.X -lt $minX) { $minX = $r.X }
    if ($r.Y -lt $minY) { $minY = $r.Y }
    if (($r.X + $r.Width) -gt $maxX) { $maxX = $r.X + $r.Width }
    if (($r.Y + $r.Height) -gt $maxY) { $maxY = $r.Y + $r.Height }
  }
  if ($maxX -le $minX) { $minX = 0; $maxX = $w; $minY = 0; $maxY = $h }
  $boxes += @{
    x = [Math]::Max(0.0, [Math]::Min(1.0, $minX / $w))
    y = [Math]::Max(0.0, [Math]::Min(1.0, $minY / $h))
    w = [Math]::Max(0.01, [Math]::Min(1.0, ($maxX - $minX) / $w))
    h = [Math]::Max(0.01, [Math]::Min(1.0, ($maxY - $minY) / $h))
    text = $line.Text
    confidence = 0.95
  }
}

$payload = @{
  text = ($ocrRes.Lines | ForEach-Object { $_.Text }) -join "`n"
  imageWidth = [int]$sb.PixelWidth
  imageHeight = [int]$sb.PixelHeight
  boxes = $boxes
}
$json = $payload | ConvertTo-Json -Depth 4 -Compress
[System.IO.File]::WriteAllText($OutPath, $json, [System.Text.UTF8Encoding]::new($false))
''';

    final psFile = File(psPath);
    final jsonFile = File(outJsonPath);
    try {
      await psFile.writeAsString(psScript, flush: true);
      final proc = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          psPath,
          '-ImgPath',
          imagePath,
          '-OutPath',
          outJsonPath,
        ],
      );
      if (proc.exitCode != 0 || !await jsonFile.exists()) {
        final err = proc.stderr.toString().trim();
        throw Exception(err.isNotEmpty ? err : 'Windows OCR failed');
      }
      final map = jsonDecode(await jsonFile.readAsString()) as Map<String, dynamic>;
      final rawBoxes = (map['boxes'] as List<dynamic>?) ?? const [];
      final boxes = <OcrTextBox>[];
      for (final b in rawBoxes) {
        if (b is Map) {
          boxes.add(
            OcrTextBox(
              x: (b['x'] as num?)?.toDouble() ?? 0.0,
              y: (b['y'] as num?)?.toDouble() ?? 0.0,
              w: (b['w'] as num?)?.toDouble() ?? 0.0,
              h: (b['h'] as num?)?.toDouble() ?? 0.0,
              text: (b['text'] as String?) ?? '',
              confidence: (b['confidence'] as num?)?.toDouble() ?? 0.95,
            ),
          );
        }
      }
      return OcrImageResult(
        text: (map['text'] as String?) ?? '',
        boxCount: boxes.length,
        imageWidth: (map['imageWidth'] as num?)?.toInt() ?? 0,
        imageHeight: (map['imageHeight'] as num?)?.toInt() ?? 0,
        boxes: boxes,
      );
    } finally {
      try {
        if (await psFile.exists()) await psFile.delete();
      } catch (_) {}
      try {
        if (await jsonFile.exists()) await jsonFile.delete();
      } catch (_) {}
    }
  }

  static Future<List<OcrPdfPageResult>> _recognizeWindowsPdfPages({
    required String pdfPath,
    List<int>? pageIndices,
  }) async {
    final pdfBytes = await File(pdfPath).readAsBytes();
    final tmp = await getTemporaryDirectory();
    final out = <OcrPdfPageResult>[];
    final targetSet = pageIndices?.toSet();

    int idx = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: 180)) {
      final cur = idx++;
      if (targetSet != null && !targetSet.contains(cur)) continue;
      final pngBytes = await raster.toPng();
      final tmpImg = File(
        '${tmp.path}${Platform.pathSeparator}win_ocr_p_${cur}_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      try {
        await tmpImg.writeAsBytes(pngBytes, flush: true);
        final res = await _recognizeWindowsImage(tmpImg.path);
        out.add(
          OcrPdfPageResult(
            pageNumber: cur + 1,
            text: res.text,
            boxCount: math.max(0, res.boxCount),
          ),
        );
      } finally {
        try {
          if (await tmpImg.exists()) await tmpImg.delete();
        } catch (_) {}
      }
    }
    return out;
  }
}
