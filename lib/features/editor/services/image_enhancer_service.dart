import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

enum UpscaleAiModel {
  /// Real-ESRGAN General x4v3 — ONLY 4.65 MB! Ultra-fast 4x AI super-resolution!
  realesrganX4,

  /// darktable RealPLKSR x2 — 28.2 MB! Ultra-natural studio photo 2x super-resolution!
  realplksrX2,

  /// GPEN-BFR-256 — 72.3 MB! Studio AI Face Restoration (eyes, lashes, hair, skin, printed photos)!
  gpenFace256,
}

class ImageEnhanceResult {
  final String outPath;
  final int srcWidth;
  final int srcHeight;
  final int outWidth;
  final int outHeight;
  final String engine;
  final int facesRestored;

  const ImageEnhanceResult({
    required this.outPath,
    required this.srcWidth,
    required this.srcHeight,
    required this.outWidth,
    required this.outHeight,
    required this.engine,
    this.facesRestored = 0,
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

  static const String _gpenUrl =
      'https://github.com/facefusion/facefusion-assets/releases/download/models-3.0.0/gpen_bfr_256.onnx';
  static const String _gpenFileName = 'gpen_bfr_256.onnx';
  static const int _gpenExpectedBytes = 75792988;

  static HttpClient? _activeClient;
  static bool _downloadCancelled = false;
  static void Function(double progress, int done, int total)? _progressCb;
  static void Function(double progress, String stage)? _restoreStageCb;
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
          final stage = args['stage'] as String?;
          _progressCb?.call(p, done, total);
          if (stage != null) {
            _restoreStageCb?.call(p, stage);
          }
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
    final name = switch (model) {
      UpscaleAiModel.realesrganX4 => _esrganFileName,
      UpscaleAiModel.realplksrX2 => _plksrFileName,
      UpscaleAiModel.gpenFace256 => _gpenFileName,
    };
    return File('${dir.path}/$name');
  }

  static int _minBytes(UpscaleAiModel model) => switch (model) {
        UpscaleAiModel.realesrganX4 => 4 * 1024 * 1024,
        UpscaleAiModel.realplksrX2 => 26 * 1024 * 1024,
        UpscaleAiModel.gpenFace256 => 68 * 1024 * 1024,
      };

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
    _restoreStageCb = null;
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

    final url = switch (model) {
      UpscaleAiModel.realesrganX4 => _esrganUrl,
      UpscaleAiModel.realplksrX2 => _plksrUrl,
      UpscaleAiModel.gpenFace256 => _gpenUrl,
    };
    final fallbackBytes = switch (model) {
      UpscaleAiModel.realesrganX4 => _esrganExpectedBytes,
      UpscaleAiModel.realplksrX2 => _plksrExpectedBytes,
      UpscaleAiModel.gpenFace256 => _gpenExpectedBytes,
    };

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
    if (!kIsWeb && !Platform.isAndroid) {
      onProgress?.call(0.35, 1, 2);
      final res = await _desktopEnhance(
        imagePath: imagePath,
        scale: model == UpscaleAiModel.realesrganX4 ? 3 : 2,
        clarity: clarity + 0.25,
        autoTone: autoTone,
        vibrance: vibrance,
        engine: 'desktop_hd',
      );
      onProgress?.call(1.0, 2, 2);
      return res;
    }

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
    if (!kIsWeb && !Platform.isAndroid) {
      return _desktopEnhance(
        imagePath: imagePath,
        scale: upscale2x ? 2 : 1,
        clarity: clarity,
        autoTone: autoTone,
        vibrance: vibrance,
        engine: 'desktop_studio',
      );
    }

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

  /// Auto-detects the 4 corners [TL, TR, BR, BL] (normalized 0..1) of ANY card, document, or printed photo,
  /// returning whether boundaries were genuinely detected plus confidence & estimated aspect ratio.
  static Future<({List<Offset> corners, bool detected, double confidence, double aspectRatio})>
      detectPaperCornersDetailed(String imagePath) async {
    const fallback = [
      Offset(0.05, 0.05),
      Offset(0.95, 0.05),
      Offset(0.95, 0.95),
      Offset(0.05, 0.95),
    ];
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'detectPaperCorners',
        {'imagePath': imagePath},
      );
      if (raw is Map) {
        final list = raw['corners'];
        if (list is List && list.length >= 8) {
          return (
            corners: [
              Offset((list[0] as num).toDouble(), (list[1] as num).toDouble()),
              Offset((list[2] as num).toDouble(), (list[3] as num).toDouble()),
              Offset((list[4] as num).toDouble(), (list[5] as num).toDouble()),
              Offset((list[6] as num).toDouble(), (list[7] as num).toDouble()),
            ],
            detected: raw['detected'] == true,
            confidence: (raw['confidence'] as num?)?.toDouble() ?? 0.0,
            aspectRatio: (raw['aspectRatio'] as num?)?.toDouble() ?? 1.0,
          );
        }
      } else if (raw is List && raw.length >= 8) {
        return (
          corners: [
            Offset((raw[0] as num).toDouble(), (raw[1] as num).toDouble()),
            Offset((raw[2] as num).toDouble(), (raw[3] as num).toDouble()),
            Offset((raw[4] as num).toDouble(), (raw[5] as num).toDouble()),
            Offset((raw[6] as num).toDouble(), (raw[7] as num).toDouble()),
          ],
          detected: true,
          confidence: 0.7,
          aspectRatio: 1.0,
        );
      }
    } catch (_) {}
    return (
      corners: fallback,
      detected: false,
      confidence: 0.0,
      aspectRatio: 1.0,
    );
  }

  /// Auto-detects the 4 corners [TL, TR, BR, BL] (normalized 0..1) of a printed photo.
  static Future<List<Offset>> detectPaperCorners(String imagePath) async {
    final res = await detectPaperCornersDetailed(imagePath);
    return res.corners;
  }

  /// Flattens a tilted printed paper photo using true 4-corner perspective homography!
  static Future<String> applyPerspectiveCrop({
    required String imagePath,
    required List<Offset> corners,
  }) async {
    final outPath = await _createTempPreviewPath();
    if (!kIsWeb && !Platform.isAndroid) {
      return _desktopPerspectiveCrop(
        imagePath: imagePath,
        outPath: outPath,
        corners: corners,
      );
    }
    final flat = <double>[
      corners[0].dx, corners[0].dy,
      corners[1].dx, corners[1].dy,
      corners[2].dx, corners[2].dy,
      corners[3].dx, corners[3].dy,
    ];
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'applyPerspectiveCrop',
      {
        'imagePath': imagePath,
        'outPath': outPath,
        'corners': flat,
      },
    );
    return (res?['outPath'] as String?) ?? outPath;
  }

  /// Full Printed-Photo & Face Restoration Pipeline:
  /// - Optional Real-ESRGAN 4x Super-Resolution
  /// - Studio Print Color, Glare & Crisp White-Balance Restoration
  /// - Google ML Kit Face Detection + GPEN-BFR-256 AI Face Restoration!
  static Future<ImageEnhanceResult> runPrintAndFaceRestoration({
    required String imagePath,
    String? gpenModelPath,
    String? esrganModelPath,
    bool restorePrintColors = true,
    void Function(double progress, String stage)? onStageProgress,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      onStageProgress?.call(0.4, 'Enhancing print & details...');
      final res = await _desktopEnhance(
        imagePath: imagePath,
        scale: 2,
        clarity: 0.45,
        autoTone: restorePrintColors ? 0.55 : 0.20,
        vibrance: 0.22,
        engine: 'desktop_restore',
      );
      onStageProgress?.call(1.0, 'Done');
      return res;
    }

    _ensureMethodHandler();
    _restoreStageCb = onStageProgress;
    final outPath = await _createTempPreviewPath();
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'restorePrintedAndFaces',
        {
          'imagePath': imagePath,
          'outPath': outPath,
          if (gpenModelPath != null) 'gpenModelPath': gpenModelPath,
          if (esrganModelPath != null) 'esrganModelPath': esrganModelPath,
          'restorePrintColors': restorePrintColors,
        },
      );
      if (res == null) throw Exception('Empty restoration response');
      return ImageEnhanceResult(
        outPath: (res['outPath'] as String?) ?? outPath,
        srcWidth: (res['srcWidth'] as num?)?.toInt() ?? 0,
        srcHeight: (res['srcHeight'] as num?)?.toInt() ?? 0,
        outWidth: (res['outWidth'] as num?)?.toInt() ?? 0,
        outHeight: (res['outHeight'] as num?)?.toInt() ?? 0,
        engine: (res['engine'] as String?) ?? 'print_gpen_ai',
        facesRestored: (res['facesRestored'] as num?)?.toInt() ?? 0,
      );
    } finally {
      _restoreStageCb = null;
    }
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
      if (!kIsWeb && !Platform.isAndroid) {
        await _desktopBlendImages(
          originalPath: originalPath,
          enhancedPath: enhancedPath,
          outPath: dest,
          strength: strength.clamp(0.0, 1.0),
        );
        return dest;
      }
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
    if (!kIsWeb && !Platform.isAndroid) {
      await _desktopBlendImages(
        originalPath: originalPath,
        enhancedPath: enhancedPath,
        outPath: outPath,
        strength: strength.clamp(0.0, 1.0),
      );
      return outPath;
    }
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

  static Future<ImageEnhanceResult> _desktopEnhance({
    required String imagePath,
    required int scale,
    required double clarity,
    required double autoTone,
    required double vibrance,
    required String engine,
  }) async {
    final outPath = await _createTempPreviewPath();
    final raw = await File(imagePath).readAsBytes();
    final res = await Isolate.run(() {
      final decoded = img.decodeImage(raw);
      if (decoded == null) return null;
      var work = img.bakeOrientation(decoded);
      final srcW = work.width;
      final srcH = work.height;
      if (scale > 1) {
        final maxOut = 2800;
        final factor = math.min(
          scale.toDouble(),
          maxOut / math.max(1, math.max(srcW, srcH)),
        );
        if (factor > 1.05) {
          work = img.copyResize(
            work,
            width: math.max(1, (srcW * factor).round()),
            height: math.max(1, (srcH * factor).round()),
            interpolation: img.Interpolation.cubic,
          );
        }
      }
      final contrast = 1.0 + autoTone * 0.28 + clarity * 0.14;
      final sat = 1.0 + vibrance * 0.45;
      work = img.adjustColor(
        work,
        contrast: contrast,
        saturation: sat,
        brightness: 1.0 + autoTone * 0.04,
      );
      final outBytes = Uint8List.fromList(img.encodePng(work));
      return (srcW: srcW, srcH: srcH, outW: work.width, outH: work.height, bytes: outBytes);
    });
    if (res == null) throw Exception('Cannot decode image');
    await File(outPath).writeAsBytes(res.bytes, flush: true);
    return ImageEnhanceResult(
      outPath: outPath,
      srcWidth: res.srcW,
      srcHeight: res.srcH,
      outWidth: res.outW,
      outHeight: res.outH,
      engine: engine,
    );
  }

  static Future<void> _desktopBlendImages({
    required String originalPath,
    required String enhancedPath,
    required String outPath,
    required double strength,
  }) async {
    final origRaw = await File(originalPath).readAsBytes();
    final enhRaw = await File(enhancedPath).readAsBytes();
    final outBytes = await Isolate.run(() {
      final origDec = img.decodeImage(origRaw);
      final enhDec = img.decodeImage(enhRaw);
      if (enhDec == null) return enhRaw;
      if (origDec == null) return Uint8List.fromList(img.encodePng(enhDec));
      var orig = img.bakeOrientation(origDec);
      final enh = img.bakeOrientation(enhDec);
      if (orig.width != enh.width || orig.height != enh.height) {
        orig = img.copyResize(orig,
            width: enh.width,
            height: enh.height,
            interpolation: img.Interpolation.cubic);
      }
      final out = img.Image(width: enh.width, height: enh.height);
      final s = strength.clamp(0.0, 1.0);
      final inv = 1.0 - s;
      for (int y = 0; y < enh.height; y++) {
        for (int x = 0; x < enh.width; x++) {
          final op = orig.getPixel(x, y);
          final ep = enh.getPixel(x, y);
          out.setPixelRgba(
            x,
            y,
            (op.r * inv + ep.r * s).round().clamp(0, 255),
            (op.g * inv + ep.g * s).round().clamp(0, 255),
            (op.b * inv + ep.b * s).round().clamp(0, 255),
            (op.a * inv + ep.a * s).round().clamp(0, 255),
          );
        }
      }
      return Uint8List.fromList(img.encodePng(out));
    });
    await File(outPath).writeAsBytes(outBytes, flush: true);
  }

  static Future<String> _desktopPerspectiveCrop({
    required String imagePath,
    required String outPath,
    required List<Offset> corners,
  }) async {
    final raw = await File(imagePath).readAsBytes();
    final flatCorners = [
      corners[0].dx, corners[0].dy,
      corners[1].dx, corners[1].dy,
      corners[2].dx, corners[2].dy,
      corners[3].dx, corners[3].dy,
    ];
    final outBytes = await Isolate.run(() {
      final dec = img.decodeImage(raw);
      if (dec == null) return raw;
      final src = img.bakeOrientation(dec);
      final sw = src.width.toDouble();
      final sh = src.height.toDouble();
      final sx = [flatCorners[0] * sw, flatCorners[2] * sw, flatCorners[4] * sw, flatCorners[6] * sw];
      final sy = [flatCorners[1] * sh, flatCorners[3] * sh, flatCorners[5] * sh, flatCorners[7] * sh];

      double dist(int a, int b) =>
          math.sqrt(math.pow(sx[a] - sx[b], 2) + math.pow(sy[a] - sy[b], 2));
      final topW = dist(0, 1);
      final botW = dist(3, 2);
      final leftH = dist(0, 3);
      final rightH = dist(1, 2);
      int outW = math.max(topW, botW).round().clamp(64, 2400);
      int outH = math.max(leftH, rightH).round().clamp(64, 2400);

      final dx = [0.0, outW.toDouble(), outW.toDouble(), 0.0];
      final dy = [0.0, 0.0, outH.toDouble(), outH.toDouble()];
      final a = List.generate(8, (_) => List<double>.filled(9, 0.0));
      for (int i = 0; i < 4; i++) {
        a[i * 2][0] = dx[i];
        a[i * 2][1] = dy[i];
        a[i * 2][2] = 1;
        a[i * 2][6] = -dx[i] * sx[i];
        a[i * 2][7] = -dy[i] * sx[i];
        a[i * 2][8] = sx[i];

        a[i * 2 + 1][3] = dx[i];
        a[i * 2 + 1][4] = dy[i];
        a[i * 2 + 1][5] = 1;
        a[i * 2 + 1][6] = -dx[i] * sy[i];
        a[i * 2 + 1][7] = -dy[i] * sy[i];
        a[i * 2 + 1][8] = sy[i];
      }
      for (int col = 0; col < 8; col++) {
        int piv = col;
        for (int r = col + 1; r < 8; r++) {
          if (a[r][col].abs() > a[piv][col].abs()) piv = r;
        }
        final tmp = a[col];
        a[col] = a[piv];
        a[piv] = tmp;
        final div = a[col][col].abs() < 1e-12 ? 1e-12 : a[col][col];
        for (int c = col; c < 9; c++) a[col][c] /= div;
        for (int r = 0; r < 8; r++) {
          if (r == col) continue;
          final f = a[r][col];
          for (int c = col; c < 9; c++) a[r][c] -= f * a[col][c];
        }
      }
      final h = List<double>.generate(8, (i) => a[i][8]);
      final out = img.Image(width: outW, height: outH);
      for (int y = 0; y < outH; y++) {
        for (int x = 0; x < outW; x++) {
          final w = h[6] * x + h[7] * y + 1.0;
          final px = ((h[0] * x + h[1] * y + h[2]) / w).round().clamp(0, src.width - 1);
          final py = ((h[3] * x + h[4] * y + h[5]) / w).round().clamp(0, src.height - 1);
          final p = src.getPixel(px, py);
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt());
        }
      }
      return Uint8List.fromList(img.encodePng(out));
    });
    await File(outPath).writeAsBytes(outBytes, flush: true);
    return outPath;
  }
}
