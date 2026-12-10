import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  static HttpClient? _activeModelClient;
  static bool _modelDownloadCancelled = false;

  static Future<File> _isnetModelFile() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_ai_models');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/$_isnetFileName');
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

  /// Immediately aborts an active ISNet model download if the user exits Cutout Studio.
  static void cancelModelDownload() {
    _modelDownloadCancelled = true;
    try {
      _activeModelClient?.close(force: true);
    } catch (_) {}
    _activeModelClient = null;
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
      metaReq.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-AI/2.20');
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

    final bytes = await File(pathToDecode).readAsBytes();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: null,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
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

  /// Runs on-device AI segmentation via native Kotlin.
  /// [mode]: `'isnet'` (1024x1024 studio ONNX), `'subject'` (ML Kit), or `'person'` (offline portrait).
  static Future<AiSegmentationResult> segmentWithAi({
    required String imagePath,
    required String mode,
    String? modelPath,
    int maxDim = workingMaxDim,
  }) async {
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
  static void paintBrushStroke({
    required Uint8List mask,
    required int width,
    required int height,
    required List<Offset> normalizedPoints,
    required double radiusPx,
    required double softness, // 0.0 (hard) .. 1.0 (very soft)
    required bool erase,
  }) {
    if (normalizedPoints.isEmpty) return;
    final r = radiusPx.clamp(4.0, 140.0);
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
            final target = (mask[idx] + (255 - mask[idx]) * strength)
                .round()
                .clamp(0, 255);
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

  /// Inverts a grayscale mask (swaps subject <-> background).
  static Uint8List invertMask(Uint8List mask) {
    final out = Uint8List(mask.length);
    for (int i = 0; i < mask.length; i++) {
      out[i] = 255 - mask[i];
    }
    return out;
  }

  /// Fast separable blur on the mask for silky anti-aliased edge feathering.
  static Uint8List featherMask(Uint8List mask, int width, int height, int radius) {
    if (radius <= 0) return Uint8List.fromList(mask);
    final temp = Uint8List(width * height);
    final out = Uint8List(width * height);
    final win = radius * 2 + 1;

    // Horizontal pass
    for (int y = 0; y < height; y++) {
      final row = y * width;
      int sum = 0;
      for (int k = -radius; k <= radius; k++) {
        sum += mask[row + k.clamp(0, width - 1)];
      }
      for (int x = 0; x < width; x++) {
        temp[row + x] = (sum ~/ win).clamp(0, 255);
        final removeX = (x - radius).clamp(0, width - 1);
        final addX = (x + radius + 1).clamp(0, width - 1);
        sum += mask[row + addX] - mask[row + removeX];
      }
    }

    // Vertical pass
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
    return featherMask(out, width, height, 1);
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

  /// Composes the live preview / export RGBA image combining:
  /// - Source RGB + Alpha Mask (+ optional Edge Feather)
  /// - Optional Die-Cut Sticker Outline (thickness + color)
  /// - Output Background: Transparent PNG, DSLR Blurred Original, or Solid Color!
  static Future<ui.Image> composePreviewImage({
    required Uint8List sourceRgba,
    required Uint8List mask,
    required int width,
    required int height,
    int edgeFeather = 0,
    int outlineRadius = 0,
    int outlineColor = 0xFFFFFFFF,
    CutoutBgMode bgMode = CutoutBgMode.transparent,
    int bgSolidColor = 0xFFFFFFFF,
    int bgBlurRadius = 12,
  }) async {
    final effectiveMask =
        edgeFeather > 0 ? featherMask(mask, width, height, edgeFeather) : mask;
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
      final fgA = effectiveMask[i] / 255.0;
      final sr = sourceRgba[o];
      final sg = sourceRgba[o + 1];
      final sb = sourceRgba[o + 2];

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
}
