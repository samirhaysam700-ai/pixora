import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class NormalizedPhotoData {
  final int width;
  final int height;
  final Uint8List rgba;
  final String normalizedPngPath;

  const NormalizedPhotoData({
    required this.width,
    required this.height,
    required this.rgba,
    required this.normalizedPngPath,
  });
}

class AiSegmentationResult {
  final int width;
  final int height;
  final Uint8List mask;
  final String engine;

  const AiSegmentationResult({
    required this.width,
    required this.height,
    required this.mask,
    required this.engine,
  });
}

enum CutoutBgMode { transparent, blurOriginal, solidColor }

/// Real on-device Background Removal & Cutout Processing Engine:
/// - Native Google ML Kit Subject Segmentation (any object/person/product)
/// - Native Offline Bundled ML Kit Selfie Segmentation (100% offline portraits)
/// - Fast Magic Wand BFS Flood-Fill & Global Color-Key removal (for logos & solid BGs)
/// - Feathered Manual Erase / Restore Brush
/// - Die-Cut Sticker Outline + DSLR Portrait Bokeh Blur + Background Color Replacement
class BackgroundRemovalService {
  BackgroundRemovalService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/bg_remover');
  static const int workingMaxDim = 1080;

  // imgly/background-removal-js official ISNet 1024x1024 quantized ONNX model (44.3 MB)
  static const String _imglyBaseUrl =
      'https://staticimgly.com/@imgly/background-removal-data/1.7.0/dist/';
  static const String _isnetModelKey = '/models/isnet_quint8';
  static const String _isnetFileName = 'isnet_quint8.onnx';

  // BRIA RMBG-1.4 quantized 1024x1024 ONNX model (44.4 MB — sharpest hair, products & studio edges!)
  static const String _rmbgUrl =
      'https://huggingface.co/briaai/RMBG-1.4/resolve/main/onnx/model_quantized.onnx';
  static const String _rmbgFileName = 'rmbg_1_4_q8.onnx';
  static const int _rmbgExpectedSize = 44403226;

  static HttpClient? _activeModelClient;
  static bool _modelDownloadCancelled = false;

  static Future<Directory> _modelsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_ai_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<File> _isnetModelFile() async {
    final dir = await _modelsDir();
    return File('${dir.path}/$_isnetFileName');
  }

  static Future<File> _rmbgModelFile() async {
    final dir = await _modelsDir();
    return File('${dir.path}/$_rmbgFileName');
  }

  /// Returns true if the 1024x1024 ISNet ONNX model is already cached permanently offline.
  static Future<bool> isIsnetModelReady() async {
    try {
      final f = await _isnetModelFile();
      return await f.exists() && await f.length() > 40 * 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  /// Returns true if the 1024x1024 BRIA RMBG-1.4 ONNX model is already cached permanently offline.
  static Future<bool> isRmbgModelReady() async {
    try {
      final f = await _rmbgModelFile();
      return await f.exists() && await f.length() > 40 * 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  /// Immediately aborts an active ONNX model download if the user exits Cutout Studio.
  static void cancelModelDownload() {
    _modelDownloadCancelled = true;
    try {
      _activeModelClient?.close(force: true);
    } catch (_) {}
    _activeModelClient = null;
  }

  /// Downloads BRIA RMBG-1.4 quantized 1024x1024 ONNX (44.4 MB) once and stores
  /// it permanently on device storage so every future studio cutout works 100% OFFLINE!
  static Future<String> ensureRmbgModelDownloaded({
    void Function(double progress, int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final target = await _rmbgModelFile();
    if (await target.exists() && await target.length() > 40 * 1024 * 1024) {
      return target.path;
    }

    _modelDownloadCancelled = false;
    final tmpFile = File('${target.path}.tmp');
    IOSink? sink;
    HttpClient? client;

    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20)
        ..idleTimeout = const Duration(seconds: 45);
      _activeModelClient = client;

      final req = await client.getUrl(Uri.parse(_rmbgUrl));
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-AI/2.23');
      final resp = await req.close().timeout(const Duration(seconds: 45));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        throw Exception('RMBG HTTP ${resp.statusCode}');
      }

      final expectedSize =
          resp.contentLength > 10 * 1024 * 1024 ? resp.contentLength : _rmbgExpectedSize;
      if (await tmpFile.exists()) await tmpFile.delete();
      sink = tmpFile.openWrite();

      int received = 0;
      DateTime lastEmit = DateTime.now();

      await for (final data in resp) {
        if (_modelDownloadCancelled) throw Exception('Cancelled');
        sink.add(data);
        received += data.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 100 ||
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
      if (finalLen < 40 * 1024 * 1024) {
        throw Exception('Incomplete RMBG model ($finalLen bytes)');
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
      _activeModelClient = null;
    }
  }

  /// Downloads the official 1024x1024 ISNet ONNX model from imgly CDN once and stores
  /// it permanently on device storage so every future cutout works 100% OFFLINE!
  static Future<String> ensureIsnetModelDownloaded({
    void Function(double progress, int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final target = await _isnetModelFile();
    if (await target.exists() && await target.length() > 40 * 1024 * 1024) {
      return target.path;
    }

    _modelDownloadCancelled = false;
    final tmpFile = File('${target.path}.tmp');
    IOSink? sink;

    try {
      // 1. Fetch imgly chunk manifest (22 KB)
      final metaClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _activeModelClient = metaClient;
      final metaReq = await metaClient.getUrl(
        Uri.parse('${_imglyBaseUrl}resources.json'),
      );
      metaReq.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-AI/2.23');
      final metaResp = await metaReq.close().timeout(const Duration(seconds: 20));
      if (metaResp.statusCode != 200) {
        await metaResp.drain<void>();
        throw Exception('Manifest HTTP ${metaResp.statusCode}');
      }
      final metaBody = await metaResp.transform(utf8.decoder).join();
      metaClient.close(force: true);
      _activeModelClient = null;

      if (_modelDownloadCancelled) throw Exception('Cancelled');

      final manifest = jsonDecode(metaBody) as Map<String, dynamic>;
      final entry = manifest[_isnetModelKey] as Map<String, dynamic>?;
      if (entry == null) {
        throw Exception('ISNet model entry not found in manifest');
      }
      final expectedSize = (entry['size'] as num?)?.toInt() ?? 44348940;
      final rawChunks = (entry['chunks'] as List<dynamic>? ?? const []);
      final chunkNames = rawChunks
          .whereType<Map<String, dynamic>>()
          .map((c) => (c['name'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toList();
      if (chunkNames.isEmpty) {
        throw Exception('No model chunks in manifest');
      }

      if (await tmpFile.exists()) await tmpFile.delete();
      sink = tmpFile.openWrite();

      int received = 0;
      DateTime lastEmit = DateTime.now();

      for (final chunkName in chunkNames) {
        if (_modelDownloadCancelled) throw Exception('Cancelled');
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 20)
          ..idleTimeout = const Duration(seconds: 40);
        _activeModelClient = client;
        try {
          final req = await client.getUrl(Uri.parse('$_imglyBaseUrl$chunkName'));
          req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-AI/2.20');
          final resp = await req.close().timeout(const Duration(seconds: 45));
          if (resp.statusCode != 200) {
            await resp.drain<void>();
            throw Exception('Chunk HTTP ${resp.statusCode}');
          }
          await for (final data in resp) {
            if (_modelDownloadCancelled) throw Exception('Cancelled');
            sink.add(data);
            received += data.length;
            final now = DateTime.now();
            if (now.difference(lastEmit).inMilliseconds >= 100 ||
                received >= expectedSize) {
              lastEmit = now;
              final p = expectedSize > 0
                  ? (received / expectedSize).clamp(0.0, 1.0).toDouble()
                  : 0.0;
              onProgress?.call(p, received, expectedSize);
            }
          }
        } finally {
          client.close(force: true);
          _activeModelClient = null;
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final finalLen = await tmpFile.length();
      if (finalLen < (expectedSize * 0.98).round()) {
        throw Exception('Incomplete model ($finalLen / $expectedSize bytes)');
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
    }
  }

  /// Normalizes any photo (respecting Android EXIF rotation) into an upright working PNG
  /// and decodes its raw RGBA bytes using Flutter's fast native Skia/Impeller decoder.
  static Future<NormalizedPhotoData> loadNormalizedPhoto(
    String sourcePath, {
    int maxDim = workingMaxDim,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final outPath = '${tempDir.path}/warda_cutout_src_${const Uuid().v4()}.png';

    String pathToDecode = sourcePath;
    if (!kIsWeb && !Platform.isAndroid) {
      try {
        final raw = await File(sourcePath).readAsBytes();
        final normPng = await Isolate.run(() {
          final im = img.decodeImage(raw);
          if (im == null) return null;
          var work = img.bakeOrientation(im);
          final longest = math.max(work.width, work.height);
          if (longest > maxDim) {
            work = work.width >= work.height
                ? img.copyResize(work, width: maxDim, interpolation: img.Interpolation.cubic)
                : img.copyResize(work, height: maxDim, interpolation: img.Interpolation.cubic);
          }
          return Uint8List.fromList(img.encodePng(work));
        });
        if (normPng != null) {
          await File(outPath).writeAsBytes(normPng, flush: true);
          pathToDecode = outPath;
        }
      } catch (_) {
        pathToDecode = sourcePath;
      }
    } else {
      try {
        await _channel.invokeMethod<Map<dynamic, dynamic>>('normalizeImage', {
          'imagePath': sourcePath,
          'outPath': outPath,
          'maxDim': maxDim,
        });
        if (File(outPath).existsSync()) {
          pathToDecode = outPath;
        }
      } catch (_) {
        pathToDecode = sourcePath;
      }
    }

    final bytes = await File(pathToDecode).readAsBytes();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: null,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final byteData =
        await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final w = image.width;
    final h = image.height;
    image.dispose();
    codec.dispose();

    if (byteData == null) {
      throw Exception('Failed to read RGBA pixels');
    }
    return NormalizedPhotoData(
      width: w,
      height: h,
      rgba: byteData.buffer.asUint8List(),
      normalizedPngPath: pathToDecode,
    );
  }

  /// Runs on-device AI segmentation via native Kotlin (or smart border-flood fallback on Desktop).
  /// [mode]: `'isnet'` (1024x1024 studio ONNX), `'subject'` (ML Kit), or `'person'` (offline portrait).
  static Future<AiSegmentationResult> segmentWithAi({
    required String imagePath,
    required String mode,
    String? modelPath,
    int maxDim = workingMaxDim,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _segmentDesktopFallback(imagePath: imagePath, maxDim: maxDim);
    }

    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'segmentBackground',
      {
        'imagePath': imagePath,
        'mode': mode,
        if (modelPath != null) 'modelPath': modelPath,
        'maxDim': maxDim,
      },
    );
    if (res == null) {
      throw Exception('Empty segmentation response');
    }
    final w = (res['width'] as num).toInt();
    final h = (res['height'] as num).toInt();
    final mask = res['mask'] as Uint8List;
    final engine = (res['engine'] as String?) ?? mode;
    return AiSegmentationResult(
      width: w,
      height: h,
      mask: Uint8List.fromList(mask),
      engine: engine,
    );
  }

  static Future<AiSegmentationResult> _segmentDesktopFallback({
    required String imagePath,
    required int maxDim,
  }) async {
    final raw = await File(imagePath).readAsBytes();
    final out = await Isolate.run(() {
      final decoded = img.decodeImage(raw);
      if (decoded == null) return null;
      var work = img.bakeOrientation(decoded);
      final longest = math.max(work.width, work.height);
      if (longest > maxDim) {
        work = work.width >= work.height
            ? img.copyResize(work, width: maxDim, interpolation: img.Interpolation.cubic)
            : img.copyResize(work, height: maxDim, interpolation: img.Interpolation.cubic);
      }
      final w = work.width;
      final h = work.height;
      final total = w * h;
      final mask = Uint8List(total)..fillRange(0, total, 255);
      final visited = Uint8List(total);

      // Estimate border color median from 4 corners
      final samples = <({int r, int g, int b})>[];
      for (int sx = 0; sx < w; sx += math.max(1, w ~/ 16)) {
        final pTop = work.getPixel(sx, 0);
        final pBot = work.getPixel(sx, h - 1);
        samples.add((r: pTop.r.toInt(), g: pTop.g.toInt(), b: pTop.b.toInt()));
        samples.add((r: pBot.r.toInt(), g: pBot.g.toInt(), b: pBot.b.toInt()));
      }
      final bgR = samples.fold<int>(0, (a, s) => a + s.r) ~/ math.max(1, samples.length);
      final bgG = samples.fold<int>(0, (a, s) => a + s.g) ~/ math.max(1, samples.length);
      final bgB = samples.fold<int>(0, (a, s) => a + s.b) ~/ math.max(1, samples.length);

      const maxDistSq = 46 * 46;
      final queue = <int>[];
      void trySeed(int x, int y) {
        final idx = y * w + x;
        if (visited[idx] != 0) return;
        final p = work.getPixel(x, y);
        if (p.a.toInt() < 20) {
          visited[idx] = 1;
          mask[idx] = 0;
          queue.add(idx);
          return;
        }
        final dr = p.r.toInt() - bgR;
        final dg = p.g.toInt() - bgG;
        final db = p.b.toInt() - bgB;
        if (dr * dr + dg * dg + db * db <= maxDistSq) {
          visited[idx] = 1;
          mask[idx] = 0;
          queue.add(idx);
        }
      }

      for (int x = 0; x < w; x++) {
        trySeed(x, 0);
        trySeed(x, h - 1);
      }
      for (int y = 0; y < h; y++) {
        trySeed(0, y);
        trySeed(w - 1, y);
      }

      int head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        final cx = cur % w;
        final cy = cur ~/ w;
        final cp = work.getPixel(cx, cy);
        final cr = cp.r.toInt();
        final cg = cp.g.toInt();
        final cb = cp.b.toInt();
        for (final dir in const [1, -1, 0, 0]) {
          final nx = cx + dir;
          final ny = cy + (dir == 0 ? 1 : 0);
          if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
          final nIdx = ny * w + nx;
          if (visited[nIdx] != 0) continue;
          final np = work.getPixel(nx, ny);
          final dr = np.r.toInt() - bgR;
          final dg = np.g.toInt() - bgG;
          final db = np.b.toInt() - bgB;
          final d2Bg = dr * dr + dg * dg + db * db;
          final d2Nbr = (np.r.toInt() - cr) * (np.r.toInt() - cr) +
              (np.g.toInt() - cg) * (np.g.toInt() - cg) +
              (np.b.toInt() - cb) * (np.b.toInt() - cb);
          if (np.a.toInt() < 20 || (d2Bg <= maxDistSq * 1.35 && d2Nbr <= 34 * 34)) {
            visited[nIdx] = 1;
            mask[nIdx] = 0;
            queue.add(nIdx);
          }
        }
        if (cy > 0) {
          final nIdx = (cy - 1) * w + cx;
          if (visited[nIdx] == 0) {
            final np = work.getPixel(cx, cy - 1);
            final dr = np.r.toInt() - bgR;
            final dg = np.g.toInt() - bgG;
            final db = np.b.toInt() - bgB;
            final d2Bg = dr * dr + dg * dg + db * db;
            final d2Nbr = (np.r.toInt() - cr) * (np.r.toInt() - cr) +
                (np.g.toInt() - cg) * (np.g.toInt() - cg) +
                (np.b.toInt() - cb) * (np.b.toInt() - cb);
            if (np.a.toInt() < 20 || (d2Bg <= maxDistSq * 1.35 && d2Nbr <= 34 * 34)) {
              visited[nIdx] = 1;
              mask[nIdx] = 0;
              queue.add(nIdx);
            }
          }
        }
      }
      return (w: w, h: h, mask: mask);
    });
    if (out == null) throw Exception('Cannot decode image');
    return AiSegmentationResult(
      width: out.w,
      height: out.h,
      mask: out.mask,
      engine: 'desktop_smart_cut',
    );
  }

  /// Resizes a grayscale alpha mask cleanly (bilinear) if dimensions ever differ.
  static Uint8List resizeMask(
    Uint8List src,
    int sw,
    int sh,
    int dw,
    int dh,
  ) {
    if (sw == dw && sh == dh) return Uint8List.fromList(src);
    final out = Uint8List(dw * dh);
    final sx = sw / math.max(1, dw);
    final sy = sh / math.max(1, dh);
    for (int y = 0; y < dh; y++) {
      final fy = ((y + 0.5) * sy - 0.5).clamp(0.0, (sh - 1).toDouble());
      final y0 = fy.floor();
      final y1 = math.min(sh - 1, y0 + 1);
      final dy = fy - y0;
      for (int x = 0; x < dw; x++) {
        final fx = ((x + 0.5) * sx - 0.5).clamp(0.0, (sw - 1).toDouble());
        final x0 = fx.floor();
        final x1 = math.min(sw - 1, x0 + 1);
        final dx = fx - x0;

        final c00 = src[y0 * sw + x0];
        final c10 = src[y0 * sw + x1];
        final c01 = src[y1 * sw + x0];
        final c11 = src[y1 * sw + x1];
        final top = c00 + (c10 - c00) * dx;
        final bot = c01 + (c11 - c01) * dx;
        out[y * dw + x] = (top + (bot - top) * dy).round().clamp(0, 255);
      }
    }
    return out;
  }

  /// Magic Wand color remover:
  /// - [connectedOnly] == true: BFS flood-fill from `(seedX, seedY)` with smooth edge feathering.
  /// - [connectedOnly] == false: Global color-key across the entire photo (great for logos/text!).
  static Uint8List applyMagicWand({
    required Uint8List rgba,
    required Uint8List currentMask,
    required int width,
    required int height,
    required int seedX,
    required int seedY,
    required double tolerance, // 0.05 .. 0.55
    required bool connectedOnly,
  }) {
    final sx = seedX.clamp(0, width - 1);
    final sy = seedY.clamp(0, height - 1);
    final seedOff = (sy * width + sx) * 4;
    final sr = rgba[seedOff];
    final sg = rgba[seedOff + 1];
    final sb = rgba[seedOff + 2];

    final out = Uint8List.fromList(currentMask);
    // Max perceptual distance in weighted RGB space (0..441)
    final double maxDist = tolerance.clamp(0.04, 0.65) * 340.0;
    final double softBand = math.max(12.0, maxDist * 0.28);
    final double hardDist = math.max(4.0, maxDist - softBand);

    double colorDist(int idx) {
      final o = idx * 4;
      final dr = rgba[o] - sr;
      final dg = rgba[o + 1] - sg;
      final db = rgba[o + 2] - sb;
      return math.sqrt(dr * dr * 0.30 + dg * dg * 0.59 + db * db * 0.11) * 1.732;
    }

    if (!connectedOnly) {
      final total = width * height;
      for (int i = 0; i < total; i++) {
        final d = colorDist(i);
        if (d <= hardDist) {
          out[i] = 0;
        } else if (d < maxDist) {
          final t = ((d - hardDist) / softBand).clamp(0.0, 1.0);
          final nextA = (out[i] * t).round().clamp(0, 255);
          if (nextA < out[i]) out[i] = nextA;
        }
      }
      return out;
    }

    // Connected BFS flood-fill from seed pixel
    final visited = Uint8List(width * height);
    final queue = Queue<int>();
    final startIdx = sy * width + sx;
    visited[startIdx] = 1;
    queue.add(startIdx);

    while (queue.isNotEmpty) {
      final idx = queue.removeFirst();
      final d = colorDist(idx);
      if (d > maxDist) continue;

      if (d <= hardDist) {
        out[idx] = 0;
      } else {
        final t = ((d - hardDist) / softBand).clamp(0.0, 1.0);
        final nextA = (out[idx] * t).round().clamp(0, 255);
        if (nextA < out[idx]) out[idx] = nextA;
      }

      final x = idx % width;
      final y = idx ~/ width;
      if (x > 0) {
        final n = idx - 1;
        if (visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (x + 1 < width) {
        final n = idx + 1;
        if (visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (y > 0) {
        final n = idx - width;
        if (visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
      if (y + 1 < height) {
        final n = idx + width;
        if (visited[n] == 0) {
          visited[n] = 1;
          queue.add(n);
        }
      }
    }
    return out;
  }

  /// Auto-removes solid/uniform backgrounds (great for logos, stickers & studio products!)
  /// by flood-filling smoothly from all 4 image corners.
  static Uint8List removeSolidBackgroundAuto({
    required Uint8List rgba,
    required int width,
    required int height,
    double tolerance = 0.22,
  }) {
    var mask = Uint8List(width * height)..fillRange(0, width * height, 255);
    final corners = [
      (2, 2),
      (math.max(0, width - 3), 2),
      (2, math.max(0, height - 3)),
      (math.max(0, width - 3), math.max(0, height - 3)),
    ];
    for (final c in corners) {
      mask = applyMagicWand(
        rgba: rgba,
        currentMask: mask,
        width: width,
        height: height,
        seedX: c.$1,
        seedY: c.$2,
        tolerance: tolerance,
        connectedOnly: true,
      );
    }
    return mask;
  }

  /// Paints a feathered manual Erase or Restore stroke into [mask] in-place.
  /// When [maxAlpha] is provided (e.g. for an already-transparent PNG), Restore never
  /// reveals dead zero-alpha black pixels!
  static void paintBrushStroke({
    required Uint8List mask,
    Uint8List? maxAlpha,
    required int width,
    required int height,
    required List<Offset> normalizedPoints,
    required double radiusPx,
    required double softness, // 0.0 (hard) .. 1.0 (very soft)
    required bool erase,
  }) {
    if (normalizedPoints.isEmpty) return;
    final r = radiusPx.clamp(1.5, 140.0);
    final innerR = r * (1.0 - softness.clamp(0.0, 0.92));
    final rSq = r * r;

    void stamp(double cx, double cy) {
      final minX = math.max(0, (cx - r).floor());
      final maxX = math.min(width - 1, (cx + r).ceil());
      final minY = math.max(0, (cy - r).floor());
      final maxY = math.min(height - 1, (cy + r).ceil());

      for (int y = minY; y <= maxY; y++) {
        final dy = y - cy;
        final dySq = dy * dy;
        final row = y * width;
        for (int x = minX; x <= maxX; x++) {
          final dx = x - cx;
          final dSq = dx * dx + dySq;
          if (dSq > rSq) continue;
          final dist = math.sqrt(dSq);
          final double strength = dist <= innerR
              ? 1.0
              : (1.0 - (dist - innerR) / math.max(0.5, r - innerR))
                  .clamp(0.0, 1.0);
          final idx = row + x;
          if (erase) {
            final target = (mask[idx] * (1.0 - strength)).round().clamp(0, 255);
            if (target < mask[idx]) mask[idx] = target;
          } else {
            final cap = maxAlpha != null ? maxAlpha[idx] : 255;
            final target = (mask[idx] + (cap - mask[idx]) * strength)
                .round()
                .clamp(0, cap);
            if (target > mask[idx]) mask[idx] = target;
          }
        }
      }
    }

    final step = math.max(2.0, r * 0.28);
    Offset prev = Offset(
      normalizedPoints.first.dx * width,
      normalizedPoints.first.dy * height,
    );
    stamp(prev.dx, prev.dy);

    for (int i = 1; i < normalizedPoints.length; i++) {
      final curr = Offset(
        normalizedPoints[i].dx * width,
        normalizedPoints[i].dy * height,
      );
      final segDist = (curr - prev).distance;
      final count = math.max(1, (segDist / step).ceil());
      for (int k = 1; k <= count; k++) {
        final t = k / count;
        stamp(
          prev.dx + (curr.dx - prev.dx) * t,
          prev.dy + (curr.dy - prev.dy) * t,
        );
      }
      prev = curr;
    }
  }

  /// Inverts a grayscale mask (swaps subject <-> background) while respecting
  /// any existing source transparency [maxAlpha] so dead transparent pixels never turn black.
  static Uint8List invertMask(Uint8List mask, {Uint8List? maxAlpha}) {
    final out = Uint8List(mask.length);
    if (maxAlpha == null) {
      for (int i = 0; i < mask.length; i++) {
        out[i] = 255 - mask[i];
      }
    } else {
      for (int i = 0; i < mask.length; i++) {
        final cap = maxAlpha[i];
        out[i] = cap == 0 ? 0 : (cap - mask[i]).clamp(0, cap);
      }
    }
    return out;
  }

  static Uint8List _boxBlurMask(
    Uint8List src,
    int width,
    int height,
    int radius,
  ) {
    final total = width * height;
    final temp = Uint8List(total);
    final out = Uint8List(total);
    final win = radius * 2 + 1;

    for (int y = 0; y < height; y++) {
      final row = y * width;
      int sum = 0;
      for (int k = -radius; k <= radius; k++) {
        sum += src[row + k.clamp(0, width - 1)];
      }
      for (int x = 0; x < width; x++) {
        temp[row + x] = (sum ~/ win).clamp(0, 255);
        final removeX = (x - radius).clamp(0, width - 1);
        final addX = (x + radius + 1).clamp(0, width - 1);
        sum += src[row + addX] - src[row + removeX];
      }
    }

    for (int x = 0; x < width; x++) {
      int sum = 0;
      for (int k = -radius; k <= radius; k++) {
        sum += temp[k.clamp(0, height - 1) * width + x];
      }
      for (int y = 0; y < height; y++) {
        out[y * width + x] = (sum ~/ win).clamp(0, 255);
        final removeY = (y - radius).clamp(0, height - 1);
        final addY = (y + radius + 1).clamp(0, height - 1);
        sum += temp[addY * width + x] - temp[removeY * width + x];
      }
    }
    return out;
  }

  /// True inward-feathered multi-pass Gaussian edge softener:
  /// Gently contracts the alpha edge inward and applies a 2-pass separable blur
  /// clamped strictly inside the original non-zero mask so soft edges fade smoothly
  /// into transparency WITHOUT ever leaking deleted background pixels back out!
  static Uint8List featherMask(Uint8List mask, int width, int height, int radius) {
    if (radius <= 0) return Uint8List.fromList(mask);
    final total = width * height;
    // Scale feather radius smoothly with photo resolution so it's clearly visible on 1080px photos!
    final int scaledR = ((radius * math.min(width, height)) / 420.0)
        .round()
        .clamp(radius, 52);

    // 1. Contract inward slightly so the feather fade stays cleanly inside the subject silhouette
    final int inwardR = math.max(1, (scaledR * 0.55).round()).clamp(1, 24);
    Uint8List work = _erodeMask(mask, width, height, inwardR);

    // 2. Two separable box-blur passes -> smooth Gaussian-like feathered alpha gradient
    final int passR = math.max(1, (scaledR * 0.72).round());
    work = _boxBlurMask(work, width, height, passR);
    work = _boxBlurMask(work, width, height, passR);

    // 3. Never resurrect completely deleted background pixels (keeps background 100% clean!)
    for (int i = 0; i < total; i++) {
      if (mask[i] == 0) {
        work[i] = 0;
      } else if (work[i] > mask[i]) {
        work[i] = mask[i];
      }
    }
    return work;
  }

  /// Fast morphological dilation of the foreground alpha mask to create a crisp
  /// PicsArt / YouTube-thumbnail Die-Cut Sticker Outline!
  static Uint8List _dilateMask(Uint8List mask, int width, int height, int radius) {
    if (radius <= 0) return mask;
    final horiz = Uint8List(width * height);
    final out = Uint8List(width * height);

    // Horizontal max filter
    for (int y = 0; y < height; y++) {
      final row = y * width;
      for (int x = 0; x < width; x++) {
        int m = 0;
        final x0 = math.max(0, x - radius);
        final x1 = math.min(width - 1, x + radius);
        for (int k = x0; k <= x1; k++) {
          final v = mask[row + k];
          if (v > m) {
            m = v;
            if (m == 255) break;
          }
        }
        horiz[row + x] = m;
      }
    }
    // Vertical max filter
    for (int x = 0; x < width; x++) {
      for (int y = 0; y < height; y++) {
        int m = 0;
        final y0 = math.max(0, y - radius);
        final y1 = math.min(height - 1, y + radius);
        for (int k = y0; k <= y1; k++) {
          final v = horiz[k * width + x];
          if (v > m) {
            m = v;
            if (m == 255) break;
          }
        }
        out[y * width + x] = m;
      }
    }
    return _boxBlurMask(out, width, height, 1);
  }

  /// Fast box blur of an RGBA image for DSLR Portrait Bokeh Background Blur!
  static Uint8List _blurRgba(Uint8List rgba, int width, int height, int radius) {
    final r = radius.clamp(2, 24);
    final temp = Uint8List(rgba.length);
    final out = Uint8List(rgba.length);
    final win = r * 2 + 1;

    // Horizontal pass
    for (int y = 0; y < height; y++) {
      final row = y * width;
      int sr = 0, sg = 0, sb = 0;
      for (int k = -r; k <= r; k++) {
        final o = (row + k.clamp(0, width - 1)) * 4;
        sr += rgba[o];
        sg += rgba[o + 1];
        sb += rgba[o + 2];
      }
      for (int x = 0; x < width; x++) {
        final dst = (row + x) * 4;
        temp[dst] = sr ~/ win;
        temp[dst + 1] = sg ~/ win;
        temp[dst + 2] = sb ~/ win;
        temp[dst + 3] = 255;
        final rem = (row + (x - r).clamp(0, width - 1)) * 4;
        final add = (row + (x + r + 1).clamp(0, width - 1)) * 4;
        sr += rgba[add] - rgba[rem];
        sg += rgba[add + 1] - rgba[rem + 1];
        sb += rgba[add + 2] - rgba[rem + 2];
      }
    }

    // Vertical pass
    for (int x = 0; x < width; x++) {
      int sr = 0, sg = 0, sb = 0;
      for (int k = -r; k <= r; k++) {
        final o = (k.clamp(0, height - 1) * width + x) * 4;
        sr += temp[o];
        sg += temp[o + 1];
        sb += temp[o + 2];
      }
      for (int y = 0; y < height; y++) {
        final dst = (y * width + x) * 4;
        out[dst] = sr ~/ win;
        out[dst + 1] = sg ~/ win;
        out[dst + 2] = sb ~/ win;
        out[dst + 3] = 255;
        final rem = ((y - r).clamp(0, height - 1) * width + x) * 4;
        final add = ((y + r + 1).clamp(0, height - 1) * width + x) * 4;
        sr += temp[add] - temp[rem];
        sg += temp[add + 1] - temp[rem + 1];
        sb += temp[add + 2] - temp[rem + 2];
      }
    }
    return out;
  }

  /// Fast morphological erosion (shrinks mask by [radius] px to remove stubborn edge fringes).
  static Uint8List _erodeMask(Uint8List mask, int width, int height, int radius) {
    if (radius <= 0) return mask;
    final horiz = Uint8List(width * height);
    final out = Uint8List(width * height);
    for (int y = 0; y < height; y++) {
      final row = y * width;
      for (int x = 0; x < width; x++) {
        int m = 255;
        final x0 = math.max(0, x - radius);
        final x1 = math.min(width - 1, x + radius);
        for (int k = x0; k <= x1; k++) {
          final v = mask[row + k];
          if (v < m) {
            m = v;
            if (m == 0) break;
          }
        }
        horiz[row + x] = m;
      }
    }
    for (int x = 0; x < width; x++) {
      for (int y = 0; y < height; y++) {
        int m = 255;
        final y0 = math.max(0, y - radius);
        final y1 = math.min(height - 1, y + radius);
        for (int k = y0; k <= y1; k++) {
          final v = horiz[k * width + x];
          if (v < m) {
            m = v;
            if (m == 0) break;
          }
        }
        out[y * width + x] = m;
      }
    }
    return out;
  }

  /// Shifts mask boundary inward ([edgeShift] < 0) or outward ([edgeShift] > 0) cleanly.
  static Uint8List shiftMaskEdges(
    Uint8List mask,
    int width,
    int height,
    int edgeShift,
  ) {
    if (edgeShift == 0) return mask;
    if (edgeShift < 0) {
      return _erodeMask(mask, width, height, (-edgeShift).clamp(1, 4));
    }
    return _dilateMask(mask, width, height, edgeShift.clamp(1, 4));
  }

  /// Photoshop-style Foreground Color Decontamination (De-fringe / Halo Removal):
  /// Semi-transparent edge pixels (`2 <= alpha < 245`) naturally contain blended
  /// RGB from the removed background (causing white/green fringes on dark posters).
  /// This fast edge-only pass replaces leaked background RGB with the nearest true
  /// opaque foreground color, yielding razor-clean studio hair & product cutouts!
  static Uint8List _decontaminateForeground(
    Uint8List sourceRgba,
    Uint8List mask,
    int width,
    int height,
  ) {
    final out = Uint8List.fromList(sourceRgba);
    const List<int> dxList = [
      -2, 0, 2, -2, 2, -2, 0, 2,
      -4, 0, 4, -4, 4, -4, 0, 4,
    ];
    const List<int> dyList = [
      -2, -2, -2, 0, 0, 2, 2, 2,
      -4, -4, -4, 0, 0, 4, 4, 4,
    ];

    for (int y = 0; y < height; y++) {
      final row = y * width;
      for (int x = 0; x < width; x++) {
        final idx = row + x;
        final a = mask[idx];
        // Only touch semi-transparent boundary pixels (hair strands, anti-aliased silhouettes)
        if (a < 2 || a >= 246) continue;

        double sumR = 0, sumG = 0, sumB = 0, sumW = 0;
        for (int k = 0; k < dxList.length; k++) {
          final nx = x + dxList[k];
          final ny = y + dyList[k];
          if (nx < 0 || nx >= width || ny < 0 || ny >= height) continue;
          final nIdx = ny * width + nx;
          final na = mask[nIdx];
          if (na < 225) continue;
          // Prefer closer opaque foreground samples over farther ones
          final distW = k < 8 ? 2.0 : 1.0;
          final w = distW * (na / 255.0);
          final no = nIdx * 4;
          sumR += sourceRgba[no] * w;
          sumG += sourceRgba[no + 1] * w;
          sumB += sourceRgba[no + 2] * w;
          sumW += w;
        }

        if (sumW > 0.01) {
          final fgR = sumR / sumW;
          final fgG = sumG / sumW;
          final fgB = sumB / sumW;
          // Stronger decontamination the more transparent the edge pixel is
          final blend = (1.0 - (a / 255.0)).clamp(0.25, 0.92);
          final o = idx * 4;
          out[o] = (sourceRgba[o] * (1.0 - blend) + fgR * blend)
              .round()
              .clamp(0, 255);
          out[o + 1] = (sourceRgba[o + 1] * (1.0 - blend) + fgG * blend)
              .round()
              .clamp(0, 255);
          out[o + 2] = (sourceRgba[o + 2] * (1.0 - blend) + fgB * blend)
              .round()
              .clamp(0, 255);
        }
      }
    }
    return out;
  }

  /// Composes the live preview / export RGBA image combining:
  /// - Source RGB (+ optional Foreground Color Decontamination / De-fringe!)
  /// - Alpha Mask (+ optional Edge Shift Contract/Expand & Feather)
  /// - Optional Die-Cut Sticker Outline (thickness + color)
  /// - Output Background: Transparent PNG, DSLR Blurred Original, or Solid Color!
  static Future<ui.Image> composePreviewImage({
    required Uint8List sourceRgba,
    required Uint8List mask,
    required int width,
    required int height,
    int edgeShift = 0,
    int edgeFeather = 0,
    bool defringe = true,
    int outlineRadius = 0,
    int outlineColor = 0xFFFFFFFF,
    CutoutBgMode bgMode = CutoutBgMode.transparent,
    int bgSolidColor = 0xFFFFFFFF,
    int bgBlurRadius = 12,
  }) async {
    Uint8List effectiveMask =
        edgeShift != 0 ? shiftMaskEdges(mask, width, height, edgeShift) : mask;
    if (edgeFeather > 0) {
      effectiveMask = featherMask(effectiveMask, width, height, edgeFeather);
    }
    final cleanRgb = defringe
        ? _decontaminateForeground(sourceRgba, effectiveMask, width, height)
        : sourceRgba;
    final dilated = outlineRadius > 0
        ? _dilateMask(effectiveMask, width, height, outlineRadius)
        : null;
    final blurredBg = bgMode == CutoutBgMode.blurOriginal
        ? _blurRgba(sourceRgba, width, height, bgBlurRadius)
        : null;

    final outR = (outlineColor >> 16) & 0xFF;
    final outG = (outlineColor >> 8) & 0xFF;
    final outB = outlineColor & 0xFF;

    final bgR = (bgSolidColor >> 16) & 0xFF;
    final bgG = (bgSolidColor >> 8) & 0xFF;
    final bgB = bgSolidColor & 0xFF;

    final total = width * height;
    final out = Uint8List(total * 4);

    for (int i = 0; i < total; i++) {
      final o = i * 4;
      final srcA = sourceRgba[o + 3] / 255.0;
      final fgA = (effectiveMask[i] / 255.0) * srcA;
      final sr = cleanRgb[o];
      final sg = cleanRgb[o + 1];
      final sb = cleanRgb[o + 2];

      // 1. Compose Subject over optional Sticker Outline (alpha-over)
      double compR = sr.toDouble();
      double compG = sg.toDouble();
      double compB = sb.toDouble();
      double compA = fgA;

      if (dilated != null) {
        final olA = dilated[i] / 255.0;
        if (olA > fgA) {
          final outAlpha = fgA + olA * (1.0 - fgA);
          if (outAlpha > 0.001) {
            compR = (sr * fgA + outR * olA * (1.0 - fgA)) / outAlpha;
            compG = (sg * fgA + outG * olA * (1.0 - fgA)) / outAlpha;
            compB = (sb * fgA + outB * olA * (1.0 - fgA)) / outAlpha;
          }
          compA = outAlpha;
        }
      }

      // 2. Compose over chosen Output Background
      if (bgMode == CutoutBgMode.transparent) {
        final aByte = (compA * 255.0).round().clamp(0, 255);
        out[o] = compR.round().clamp(0, 255);
        out[o + 1] = compG.round().clamp(0, 255);
        out[o + 2] = compB.round().clamp(0, 255);
        out[o + 3] = aByte;
      } else if (bgMode == CutoutBgMode.blurOriginal && blurredBg != null) {
        final inv = 1.0 - compA;
        out[o] = (compR * compA + blurredBg[o] * inv).round().clamp(0, 255);
        out[o + 1] =
            (compG * compA + blurredBg[o + 1] * inv).round().clamp(0, 255);
        out[o + 2] =
            (compB * compA + blurredBg[o + 2] * inv).round().clamp(0, 255);
        out[o + 3] = 255;
      } else {
        final inv = 1.0 - compA;
        out[o] = (compR * compA + bgR * inv).round().clamp(0, 255);
        out[o + 1] = (compG * compA + bgG * inv).round().clamp(0, 255);
        out[o + 2] = (compB * compA + bgB * inv).round().clamp(0, 255);
        out[o + 3] = 255;
      }
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      out,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// Saves the final composed [ui.Image] as a crisp lossless PNG inside permanent app storage.
  static Future<String> saveFinalCutoutPng(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw Exception('Failed to encode cutout PNG');
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_cutouts');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final filePath = '${dir.path}/cutout_${const Uuid().v4()}.png';
    await File(filePath).writeAsBytes(data.buffer.asUint8List(), flush: true);
    return filePath;
  }

  // ==================== SMART EDGE-AWARE SELECTION & MAGIC REMOVAL ====================

  /// Precomputes a crisp Sobel color+luminance edge magnitude map (0..255)
  /// once per photo (~15ms) so Smart Selection snaps cleanly to real object edges!
  static Uint8List computeSobelEdgeMap(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final total = width * height;
    final edges = Uint8List(total);
    if (width < 3 || height < 3) return edges;

    final luma = Uint8List(total);
    for (int i = 0; i < total; i++) {
      final o = i * 4;
      luma[i] =
          ((rgba[o] * 77 + rgba[o + 1] * 150 + rgba[o + 2] * 29) >> 8);
    }

    for (int y = 1; y < height - 1; y++) {
      final rowUp = (y - 1) * width;
      final row = y * width;
      final rowDn = (y + 1) * width;
      for (int x = 1; x < width - 1; x++) {
        // Luminance Sobel
        final tl = luma[rowUp + x - 1];
        final tc = luma[rowUp + x];
        final tr = luma[rowUp + x + 1];
        final ml = luma[row + x - 1];
        final mr = luma[row + x + 1];
        final bl = luma[rowDn + x - 1];
        final bc = luma[rowDn + x];
        final br = luma[rowDn + x + 1];

        final gx = (tr + 2 * mr + br) - (tl + 2 * ml + bl);
        final gy = (bl + 2 * bc + br) - (tl + 2 * tc + tr);
        int mag = ((gx.abs() + gy.abs()) >> 2);

        // Add chromatic difference so isoluminant color boundaries also snap sharply!
        final cL = (row + x - 1) * 4;
        final cR = (row + x + 1) * 4;
        final cU = (rowUp + x) * 4;
        final cD = (rowDn + x) * 4;
        final chrX = ((rgba[cR] - rgba[cL]).abs() +
                (rgba[cR + 1] - rgba[cL + 1]).abs() +
                (rgba[cR + 2] - rgba[cL + 2]).abs()) ~/
            3;
        final chrY = ((rgba[cD] - rgba[cU]).abs() +
                (rgba[cD + 1] - rgba[cU + 1]).abs() +
                (rgba[cD + 2] - rgba[cU + 2]).abs()) ~/
            3;
        final chrMag = (chrX + chrY) >> 1;
        if (chrMag > mag) mag = chrMag;

        edges[row + x] = mag.clamp(0, 255);
      }
    }
    return edges;
  }

  /// Edge-Guided Smart Object Selection (Photoshop Quick Select / Picsart Smart Select):
  /// Given a tap point OR brush stroke over an object, samples representative colors
  /// along the stroke and expands outward via Sobel-edge-barrier region growing so the
  /// selection snaps tightly to the exact silhouette edges of that object!
  static Uint8List computeSmartEdgeSelection({
    required Uint8List rgba,
    required Uint8List edgeMap,
    required int width,
    required int height,
    required List<Offset> strokePointsNorm,
    required double brushRadiusPx,
    required double sensitivity, // 0.10 .. 0.90
  }) {
    final total = width * height;
    final selected = Uint8List(total);
    if (strokePointsNorm.isEmpty) return selected;

    final int rPx = brushRadiusPx.round().clamp(3, 80);
    final int r2 = rPx * rPx;

    final visited = Uint8List(total);
    final queue = Queue<int>();
    final seedColors = <List<int>>[];

    int minX = width;
    int maxX = 0;
    int minY = height;
    int maxY = 0;

    void tryAddSeedColor(int r, int g, int b) {
      if (seedColors.length >= 16) return;
      for (final c in seedColors) {
        final dr = c[0] - r;
        final dg = c[1] - g;
        final db = c[2] - b;
        if (dr * dr + dg * dg + db * db < 320) return;
      }
      seedColors.add([r, g, b]);
    }

    void stampSeed(int cx, int cy) {
      final x0 = (cx - rPx).clamp(0, width - 1);
      final x1 = (cx + rPx).clamp(0, width - 1);
      final y0 = (cy - rPx).clamp(0, height - 1);
      final y1 = (cy + rPx).clamp(0, height - 1);
      if (x0 < minX) minX = x0;
      if (x1 > maxX) maxX = x1;
      if (y0 < minY) minY = y0;
      if (y1 > maxY) maxY = y1;

      final centerIdx = cy.clamp(0, height - 1) * width + cx.clamp(0, width - 1);
      final co = centerIdx * 4;
      tryAddSeedColor(rgba[co], rgba[co + 1], rgba[co + 2]);

      final sampleRadius2 = math.max(9, (rPx * 0.45).round() * (rPx * 0.45).round());
      for (int y = y0; y <= y1; y++) {
        final dy = y - cy;
        final row = y * width;
        for (int x = x0; x <= x1; x++) {
          final dx = x - cx;
          final d2 = dx * dx + dy * dy;
          if (d2 > r2) continue;
          final idx = row + x;
          // Only stamp interior pixels or pixels matching center color so brush overshoot doesn't leak!
          final o = idx * 4;
          if (d2 <= sampleRadius2 ||
              edgeMap[idx] < 65) {
            if (visited[idx] == 0) {
              visited[idx] = 1;
              selected[idx] = 255;
              queue.add(idx);
              if (d2 <= sampleRadius2 && ((x + y) & 3) == 0) {
                tryAddSeedColor(rgba[o], rgba[o + 1], rgba[o + 2]);
              }
            }
          }
        }
      }
    }

    // Rasterize stroke / tap points into initial seeds
    for (int i = 0; i < strokePointsNorm.length; i++) {
      final p = strokePointsNorm[i];
      final px = (p.dx * width).round().clamp(0, width - 1);
      final py = (p.dy * height).round().clamp(0, height - 1);
      if (i == 0) {
        stampSeed(px, py);
      } else {
        final prev = strokePointsNorm[i - 1];
        final x0 = (prev.dx * width).round().clamp(0, width - 1);
        final y0 = (prev.dy * height).round().clamp(0, height - 1);
        final dist = math.sqrt((px - x0) * (px - x0) + (py - y0) * (py - y0));
        final steps = math.max(1, (dist / math.max(2.0, rPx * 0.45)).ceil());
        for (int s = 1; s <= steps; s++) {
          final t = s / steps;
          stampSeed(
            (x0 + (px - x0) * t).round(),
            (y0 + (py - y0) * t).round(),
          );
        }
      }
    }

    if (seedColors.isEmpty) return selected;

    final sens = sensitivity.clamp(0.08, 0.92);
    final double maxSeedDist = 26.0 + sens * 112.0;
    final double maxLocalJump = 18.0 + sens * 58.0;
    final double edgeStop = 48.0 + sens * 96.0;

    // Generous smart search window around the stroke (full image for high sensitivity)
    final pad = ((math.max(width, height) * (0.22 + sens * 0.65))).round();
    final boundMinX = (minX - pad).clamp(0, width - 1);
    final boundMaxX = (maxX + pad).clamp(0, width - 1);
    final boundMinY = (minY - pad).clamp(0, height - 1);
    final boundMaxY = (maxY + pad).clamp(0, height - 1);

    double minDistToSeeds(int r, int g, int b) {
      double best = double.infinity;
      for (final c in seedColors) {
        final dr = r - c[0];
        final dg = g - c[1];
        final db = b - c[2];
        final d = math.sqrt(dr * dr * 0.30 + dg * dg * 0.59 + db * db * 0.11) *
            1.732;
        if (d < best) best = d;
      }
      return best;
    }

    double pairDist(int o1, int o2) {
      final dr = rgba[o1] - rgba[o2];
      final dg = rgba[o1 + 1] - rgba[o2 + 1];
      final db = rgba[o1 + 2] - rgba[o2 + 2];
      return math.sqrt(dr * dr * 0.30 + dg * dg * 0.59 + db * db * 0.11) * 1.732;
    }

    // Edge-Barrier Region Growing BFS
    while (queue.isNotEmpty) {
      final idx = queue.removeFirst();
      final x = idx % width;
      final y = idx ~/ width;
      final curOff = idx * 4;

      void visitNeighbor(int nx, int ny) {
        if (nx < boundMinX ||
            nx > boundMaxX ||
            ny < boundMinY ||
            ny > boundMaxY) {
          return;
        }
        final nIdx = ny * width + nx;
        if (visited[nIdx] != 0) return;
        visited[nIdx] = 1;

        final nOff = nIdx * 4;
        final seedD = minDistToSeeds(rgba[nOff], rgba[nOff + 1], rgba[nOff + 2]);
        if (seedD > maxSeedDist) return;

        final jumpD = pairDist(curOff, nOff);
        final eVal = edgeMap[nIdx];

        if (eVal < edgeStop && jumpD < maxLocalJump) {
          selected[nIdx] = 255;
          queue.add(nIdx);
        } else if (seedD < maxSeedDist * 0.72 && jumpD < maxLocalJump * 1.15) {
          // 1px snap right up to the sharp edge without expanding past it!
          selected[nIdx] = 255;
        }
      }

      if (x > 0) visitNeighbor(x - 1, y);
      if (x + 1 < width) visitNeighbor(x + 1, y);
      if (y > 0) visitNeighbor(x, y - 1);
      if (y + 1 < height) visitNeighbor(x, y + 1);
    }

    // 1-pass interior pinhole fill (clean solid mask with crisp edges)
    final cleaned = Uint8List.fromList(selected);
    for (int y = math.max(1, boundMinY); y < math.min(height - 1, boundMaxY); y++) {
      final row = y * width;
      for (int x = math.max(1, boundMinX); x < math.min(width - 1, boundMaxX); x++) {
        final idx = row + x;
        if (selected[idx] != 0) continue;
        int n = 0;
        if (selected[idx - 1] != 0) n++;
        if (selected[idx + 1] != 0) n++;
        if (selected[idx - width] != 0) n++;
        if (selected[idx + width] != 0) n++;
        if (selected[idx - width - 1] != 0) n++;
        if (selected[idx - width + 1] != 0) n++;
        if (selected[idx + width - 1] != 0) n++;
        if (selected[idx + width + 1] != 0) n++;
        if (n >= 6) cleaned[idx] = 255;
      }
    }

    return cleaned;
  }

  /// Renders the active Smart Selection mask into a translucent royal-violet/pink overlay
  /// with a glowing bright cyan edge contour so detected object boundaries are crystal clear!
  static Future<ui.Image> buildSelectionOverlayImage(
    Uint8List selectionMask,
    int width,
    int height,
  ) {
    final total = width * height;
    final out = Uint8List(total * 4);

    for (int y = 0; y < height; y++) {
      final row = y * width;
      for (int x = 0; x < width; x++) {
        final idx = row + x;
        if (selectionMask[idx] == 0) continue;

        final isEdge = x == 0 ||
            y == 0 ||
            x == width - 1 ||
            y == height - 1 ||
            selectionMask[idx - 1] == 0 ||
            selectionMask[idx + 1] == 0 ||
            selectionMask[idx - width] == 0 ||
            selectionMask[idx + width] == 0 ||
            (x > 1 && selectionMask[idx - 2] == 0) ||
            (x + 2 < width && selectionMask[idx + 2] == 0) ||
            (y > 1 && selectionMask[idx - width * 2] == 0) ||
            (y + 2 < height && selectionMask[idx + width * 2] == 0);

        final o = idx * 4;
        if (isEdge) {
          // Crisp bright cyan-white glowing silhouette contour
          out[o] = 0;
          out[o + 1] = 235;
          out[o + 2] = 215;
          out[o + 3] = 245;
        } else {
          // Translucent violet-magenta selection tint
          out[o] = 168;
          out[o + 1] = 85;
          out[o + 2] = 247;
          out[o + 3] = 115;
        }
      }
    }

    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      out,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  /// Applies a Smart Selection mask to the cutout alpha mask with smooth 1px edge anti-aliasing.
  /// [action]: `'erase'` (remove selected object), `'keepOnly'` (isolate selected object),
  /// or `'restore'` (restore selected pixels).
  static Uint8List applySmartSelectionToMask({
    required Uint8List currentMask,
    required Uint8List selectionMask,
    required int width,
    required int height,
    required String action,
  }) {
    final total = width * height;
    // Soften selection edge by 1px for natural anti-aliased cutout boundaries
    final soft = Uint8List(total);
    for (int y = 0; y < height; y++) {
      final row = y * width;
      for (int x = 0; x < width; x++) {
        final idx = row + x;
        int sum = selectionMask[idx] * 4;
        int w = 4;
        if (x > 0) {
          sum += selectionMask[idx - 1];
          w++;
        }
        if (x + 1 < width) {
          sum += selectionMask[idx + 1];
          w++;
        }
        if (y > 0) {
          sum += selectionMask[idx - width];
          w++;
        }
        if (y + 1 < height) {
          sum += selectionMask[idx + width];
          w++;
        }
        soft[idx] = (sum ~/ w).clamp(0, 255);
      }
    }

    final out = Uint8List.fromList(currentMask);
    if (action == 'erase') {
      for (int i = 0; i < total; i++) {
        final s = soft[i];
        if (s == 0) continue;
        final next = ((out[i] * (255 - s)) ~/ 255).clamp(0, 255);
        if (next < out[i]) out[i] = next;
      }
    } else if (action == 'keepOnly') {
      for (int i = 0; i < total; i++) {
        out[i] = ((out[i] * soft[i]) ~/ 255).clamp(0, 255);
      }
    } else if (action == 'restore') {
      for (int i = 0; i < total; i++) {
        final s = soft[i];
        if (s > out[i]) out[i] = s;
      }
    }
    return out;
  }
}
