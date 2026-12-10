import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

enum UpscaleAiModel {
  /// Real-ESRGAN General x4v3 — ONLY 4.65 MB! Ultra-fast 4x AI super-resolution!
  realesrganX4,

  /// darktable RealPLKSR x2 — 28.2 MB! Ultra-natural studio photo 2x super-resolution!
  realplksrX2,
}

class ImageEnhanceResult {
  final String outPath;
  final int srcWidth;
  final int srcHeight;
  final int outWidth;
  final int outHeight;
  final String engine;

  const ImageEnhanceResult({
    required this.outPath,
    required this.srcWidth,
    required this.srcHeight,
    required this.outWidth,
    required this.outHeight,
    required this.engine,
  });
}

/// On-Device AI Super-Resolution & Image Quality Enhancement Service:
/// - Real-ESRGAN General x4v3 ONNX (4.65 MB one-time download -> 100% offline 4x AI!)
/// - darktable RealPLKSR x2 ONNX (28.2 MB one-time download -> 100% offline studio 2x AI!)
/// - Instant Studio Photo Enhancer (Denoise + Auto-Tone + Clarity + Vibrance + optional 2x HD)
class ImageEnhancerService {
  ImageEnhancerService._();

  static const MethodChannel _channel =
      MethodChannel('com.pixora.app/bg_remover');

  static const String _esrganUrl =
      'https://huggingface.co/tamnvcc/Real-ESRGAN-General-x4v3_float/resolve/main/onnx/model.onnx';
  static const String _esrganFileName = 'realesr_general_x4v3.onnx';
  static const int _esrganExpectedBytes = 4876654;

  static const String _plksrUrl =
      'https://huggingface.co/darktable-org/upscale-realplksr-onnx/resolve/main/onnx/model_x2.onnx';
  static const String _plksrFileName = 'realplksr_x2.onnx';
  static const int _plksrExpectedBytes = 29627920;

  static HttpClient? _activeClient;
  static bool _downloadCancelled = false;
  static void Function(double progress, int done, int total)? _progressCb;
  static bool _handlerRegistered = false;

  static void _ensureMethodHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onEnhanceProgress') {
        final args = call.arguments;
        if (args is Map) {
          final p = (args['progress'] as num?)?.toDouble() ?? 0.0;
          final done = (args['done'] as num?)?.toInt() ?? 0;
          final total = (args['total'] as num?)?.toInt() ?? 1;
          _progressCb?.call(p, done, total);
        }
      }
    });
  }

  static Future<Directory> _modelsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_ai_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<File> _modelFile(UpscaleAiModel model) async {
    final dir = await _modelsDir();
    return File(
      '${dir.path}/${model == UpscaleAiModel.realesrganX4 ? _esrganFileName : _plksrFileName}',
    );
  }

  static int _minBytes(UpscaleAiModel model) =>
      model == UpscaleAiModel.realesrganX4 ? 4 * 1024 * 1024 : 26 * 1024 * 1024;

  static Future<bool> isModelReady(UpscaleAiModel model) async {
    try {
      final f = await _modelFile(model);
      return await f.exists() && await f.length() > _minBytes(model);
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelAll() async {
    _downloadCancelled = true;
    _progressCb = null;
    try {
      _activeClient?.close(force: true);
    } catch (_) {}
    _activeClient = null;
    try {
      await _channel.invokeMethod('cancelEnhance');
    } catch (_) {}
  }

  static Future<String> ensureModelDownloaded(
    UpscaleAiModel model, {
    void Function(double progress, int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final target = await _modelFile(model);
    if (await target.exists() && await target.length() > _minBytes(model)) {
      return target.path;
    }

    _downloadCancelled = false;
    final tmpFile = File('${target.path}.tmp');
    IOSink? sink;
    HttpClient? client;

    final url = model == UpscaleAiModel.realesrganX4 ? _esrganUrl : _plksrUrl;
    final fallbackBytes = model == UpscaleAiModel.realesrganX4
        ? _esrganExpectedBytes
        : _plksrExpectedBytes;

    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20)
        ..idleTimeout = const Duration(seconds: 45);
      _activeClient = client;

      final req = await client.getUrl(Uri.parse(url));
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-AI/2.25');
      final resp = await req.close().timeout(const Duration(seconds: 45));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        throw Exception('Model HTTP ${resp.statusCode}');
      }

      final expectedSize =
          resp.contentLength > 1024 * 1024 ? resp.contentLength : fallbackBytes;
      if (await tmpFile.exists()) await tmpFile.delete();
      sink = tmpFile.openWrite();

      int received = 0;
      DateTime lastEmit = DateTime.now();

      await for (final chunk in resp) {
        if (_downloadCancelled) throw Exception('Cancelled');
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 90 ||
            received >= expectedSize) {
          lastEmit = now;
          final p = expectedSize > 0
              ? (received / expectedSize).clamp(0.0, 1.0).toDouble()
              : 0.0;
          onProgress?.call(p, received, expectedSize);
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final finalLen = await tmpFile.length();
      if (finalLen < _minBytes(model)) {
        throw Exception('Incomplete model file ($finalLen bytes)');
      }
      if (await target.exists()) await target.delete();
      await tmpFile.rename(target.path);
      onProgress?.call(1.0, finalLen, expectedSize);
      return target.path;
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

  static Future<String> _createTempPreviewPath() async {
    final tempDir = await getTemporaryDirectory();
    return '${tempDir.path}/warda_enh_prev_${const Uuid().v4()}.png';
  }

  /// Runs real ONNX AI Super-Resolution (Real-ESRGAN 4x or RealPLKSR 2x) on-device!
  static Future<ImageEnhanceResult> runAiUpscale({
    required String imagePath,
    required UpscaleAiModel model,
    required String modelPath,
    double clarity = 0.18,
    double denoise = 0.0,
    double autoTone = 0.18,
    double vibrance = 0.14,
    void Function(double progress, int doneTiles, int totalTiles)? onProgress,
  }) async {
    _ensureMethodHandler();
    _progressCb = onProgress;
    final outPath = await _createTempPreviewPath();
    final engine = model == UpscaleAiModel.realesrganX4
        ? 'realesrgan_x4'
        : 'realplksr_x2';

    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'upscaleImageOnnx',
        {
          'imagePath': imagePath,
          'modelPath': modelPath,
          'outPath': outPath,
          'engine': engine,
          'clarity': clarity,
          'denoise': denoise,
          'autoTone': autoTone,
          'vibrance': vibrance,
        },
      );
      if (res == null) throw Exception('Empty AI upscale response');
      return ImageEnhanceResult(
        outPath: (res['outPath'] as String?) ?? outPath,
        srcWidth: (res['srcWidth'] as num?)?.toInt() ?? 0,
        srcHeight: (res['srcHeight'] as num?)?.toInt() ?? 0,
        outWidth: (res['outWidth'] as num?)?.toInt() ?? 0,
        outHeight: (res['outHeight'] as num?)?.toInt() ?? 0,
        engine: (res['engine'] as String?) ?? engine,
      );
    } finally {
      _progressCb = null;
    }
  }

  /// Runs instant 100% offline Studio Photo Enhancer (optional 2x HD + Denoise + Auto-Tone + Clarity + Vibrance).
  static Future<ImageEnhanceResult> runInstantStudioEnhance({
    required String imagePath,
    bool upscale2x = false,
    double clarity = 0.45,
    double denoise = 0.25,
    double autoTone = 0.40,
    double vibrance = 0.25,
  }) async {
    final outPath = await _createTempPreviewPath();
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'enhanceImageStudio',
      {
        'imagePath': imagePath,
        'outPath': outPath,
        'upscale2x': upscale2x,
        'clarity': clarity,
        'denoise': denoise,
        'autoTone': autoTone,
        'vibrance': vibrance,
      },
    );
    if (res == null) throw Exception('Empty studio enhance response');
    return ImageEnhanceResult(
      outPath: (res['outPath'] as String?) ?? outPath,
      srcWidth: (res['srcWidth'] as num?)?.toInt() ?? 0,
      srcHeight: (res['srcHeight'] as num?)?.toInt() ?? 0,
      outWidth: (res['outWidth'] as num?)?.toInt() ?? 0,
      outHeight: (res['outHeight'] as num?)?.toInt() ?? 0,
      engine: (res['engine'] as String?) ?? 'studio_enhance',
    );
  }

  /// Persists the final enhanced HD image (blended at exact [strength] 0.0..1.0)
  /// into permanent app storage so designs never lose it.
  static Future<String> persistEnhancedImage(
    String enhancedPath, {
    String? originalPath,
    double strength = 1.0,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_enhanced');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final dest = '${dir.path}/hd_${const Uuid().v4()}.png';
    if (originalPath != null && strength < 0.995) {
      await _channel.invokeMethod<String>(
        'blendEnhancedImage',
        {
          'originalPath': originalPath,
          'enhancedPath': enhancedPath,
          'outPath': dest,
          'strength': strength.clamp(0.0, 1.0),
        },
      );
      return dest;
    }
    await File(enhancedPath).copy(dest);
    return dest;
  }

  /// Creates a temporary blended PNG at exact [strength] (0.0..1.0) for Gallery export.
  static Future<String> prepareBlendedForGallery({
    required String originalPath,
    required String enhancedPath,
    required double strength,
  }) async {
    if (strength >= 0.995) return enhancedPath;
    final outPath = await _createTempPreviewPath();
    await _channel.invokeMethod<String>(
      'blendEnhancedImage',
      {
        'originalPath': originalPath,
        'enhancedPath': enhancedPath,
        'outPath': outPath,
        'strength': strength.clamp(0.0, 1.0),
      },
    );
    return outPath;
  }
}
