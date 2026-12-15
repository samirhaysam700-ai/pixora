import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' as painting;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/ai_models.dart';
import 'tool_validator.dart';

Map<String, dynamic>? _analyzeReferenceIsolate(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    final decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return null;
    }

    final origW = decoded.width;
    final origH = decoded.height;
    final aspect = origW / origH;

    // Recommend high-res canvas matching the exact reference aspect ratio
    int recW;
    int recH;
    if (aspect >= 1.0) {
      recW = 1440;
      recH = (1440 / aspect).round().clamp(480, 2400);
    } else {
      recH = 1920;
      recW = (1920 * aspect).round().clamp(480, 2400);
    }

    // Downscale to max 160px for ultra-fast color & texture sampling
    final small = math.max(origW, origH) > 160
        ? (origW >= origH
            ? img.copyResize(decoded, width: 160, interpolation: img.Interpolation.average)
            : img.copyResize(decoded, height: 160, interpolation: img.Interpolation.average))
        : decoded;
    final sw = small.width;
    final sh = small.height;

    String rgbToHex(int r, int g, int b) {
      final rr = r.clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
      final gg = g.clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
      final bb = b.clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
      return '#$rr$gg$bb';
    }

    ({int r, int g, int b, double std}) sampleRegion(int x0, int y0, int x1, int y1) {
      final lx0 = x0.clamp(0, sw - 1);
      final lx1 = x1.clamp(lx0 + 1, sw);
      final ly0 = y0.clamp(0, sh - 1);
      final ly1 = y1.clamp(ly0 + 1, sh);
      double sr = 0, sg = 0, sb = 0;
      int n = 0;
      final samples = <List<int>>[];
      for (int y = ly0; y < ly1; y++) {
        for (int x = lx0; x < lx1; x++) {
          final p = small.getPixel(x, y);
          final r = p.r.toInt();
          final g = p.g.toInt();
          final b = p.b.toInt();
          sr += r;
          sg += g;
          sb += b;
          n++;
          samples.add([r, g, b]);
        }
      }
      if (n == 0) return (r: 255, g: 255, b: 255, std: 0.0);
      final mr = sr / n;
      final mg = sg / n;
      final mb = sb / n;
      double varSum = 0;
      for (final s in samples) {
        final dr = s[0] - mr;
        final dg = s[1] - mg;
        final db = s[2] - mb;
        varSum += (dr * dr + dg * dg + db * db) / 3.0;
      }
      return (
        r: mr.round(),
        g: mg.round(),
        b: mb.round(),
        std: math.sqrt(varSum / n),
      );
    }

    final bandH = math.max(3, (sh * 0.06).round());
    final bandW = math.max(3, (sw * 0.06).round());

    final topBand = sampleRegion(0, 0, sw, bandH);
    final bottomBand = sampleRegion(0, sh - bandH, sw, sh);
    final leftBand = sampleRegion(0, 0, bandW, sh);
    final rightBand = sampleRegion(sw - bandW, 0, sw, sh);

    final edgeR = ((topBand.r + bottomBand.r + leftBand.r + rightBand.r) / 4).round();
    final edgeG = ((topBand.g + bottomBand.g + leftBand.g + rightBand.g) / 4).round();
    final edgeB = ((topBand.b + bottomBand.b + leftBand.b + rightBand.b) / 4).round();

    final topBotDiff = math.sqrt(
      math.pow(topBand.r - bottomBand.r, 2) +
          math.pow(topBand.g - bottomBand.g, 2) +
          math.pow(topBand.b - bottomBand.b, 2),
    );
    final avgEdgeStd = (topBand.std + bottomBand.std + leftBand.std + rightBand.std) / 4.0;
    final isGradient = topBotDiff > 24 && topBand.std < 26 && bottomBand.std < 26;
    final isTextured = avgEdgeStd > 24.0;

    // Quantized dominant color palette across the whole design (4-bit bins)
    final bins = <int, List<int>>{}; // key -> [count, sumR, sumG, sumB]
    for (int y = 0; y < sh; y += 2) {
      for (int x = 0; x < sw; x += 2) {
        final p = small.getPixel(x, y);
        final r = p.r.toInt();
        final g = p.g.toInt();
        final b = p.b.toInt();
        final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
        final acc = bins.putIfAbsent(key, () => [0, 0, 0, 0]);
        acc[0]++;
        acc[1] += r;
        acc[2] += g;
        acc[3] += b;
      }
    }
    final sortedBins = bins.values.toList()..sort((a, b) => b[0].compareTo(a[0]));
    final palette = <String>[];
    final paletteRgb = <List<int>>[];
    for (final b in sortedBins) {
      if (palette.length >= 6) break;
      final mr = (b[1] / b[0]).round();
      final mg = (b[2] / b[0]).round();
      final mb = (b[3] / b[0]).round();
      bool tooClose = false;
      for (final prev in paletteRgb) {
        final d = math.sqrt(
          math.pow(mr - prev[0], 2) +
              math.pow(mg - prev[1], 2) +
              math.pow(mb - prev[2], 2),
        );
        if (d < 36) {
          tooClose = true;
          break;
        }
      }
      if (!tooClose) {
        paletteRgb.add([mr, mg, mb]);
        palette.add(rgbToHex(mr, mg, mb));
      }
    }

    final recBgType = isTextured
        ? 'image_or_texture'
        : (isGradient ? 'gradient' : 'solid');

    return {
      'width': origW,
      'height': origH,
      'aspectRatio': double.parse(aspect.toStringAsFixed(3)),
      'recommendedCanvasWidth': recW,
      'recommendedCanvasHeight': recH,
      'edgeBackgroundHex': rgbToHex(edgeR, edgeG, edgeB),
      'topBgHex': rgbToHex(topBand.r, topBand.g, topBand.b),
      'bottomBgHex': rgbToHex(bottomBand.r, bottomBand.g, bottomBand.b),
      'isGradient': isGradient,
      'isTexturedOrPatterned': isTextured,
      'edgeTextureScore': double.parse(avgEdgeStd.toStringAsFixed(1)),
      'recommendedBackgroundType': recBgType,
      'dominantPalette': palette,
    };
  } catch (_) {
    return null;
  }
}

class _VisionEncodeInput {
  final String path;
  final int maxDim;
  const _VisionEncodeInput(this.path, this.maxDim);
}

class _VisionEncodeOutput {
  final String? base64Jpeg;
  final int width;
  final int height;
  const _VisionEncodeOutput({
    this.base64Jpeg,
    this.width = 0,
    this.height = 0,
  });
}

_VisionEncodeOutput _encodeVisionIsolate(_VisionEncodeInput input) {
  try {
    final file = File(input.path);
    if (!file.existsSync()) return const _VisionEncodeOutput();
    final raw = file.readAsBytesSync();
    final decoded = img.decodeImage(raw);
    if (decoded == null) return const _VisionEncodeOutput();
    final origW = decoded.width;
    final origH = decoded.height;

    img.Image resized = decoded;
    final longest = math.max(origW, origH);
    if (longest > input.maxDim) {
      final scale = input.maxDim / longest;
      resized = img.copyResize(
        decoded,
        width: (origW * scale).round().clamp(1, input.maxDim),
        height: (origH * scale).round().clamp(1, input.maxDim),
        interpolation: img.Interpolation.linear,
      );
    }
    final jpg = img.encodeJpg(resized, quality: 82);
    return _VisionEncodeOutput(
      base64Jpeg: base64Encode(jpg),
      width: origW,
      height: origH,
    );
  } catch (_) {
    return const _VisionEncodeOutput();
  }
}

({int width, int height}) _probeImageDimsIsolate(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return (width: 0, height: 0);
    final decoded = img.decodeImage(file.readAsBytesSync());
    if (decoded == null) return (width: 0, height: 0);
    return (width: decoded.width, height: decoded.height);
  } catch (_) {
    return (width: 0, height: 0);
  }
}

/// Creative Studio helper for AI Copilot:
/// - Persistent chat image attachments & off-main-thread vision encoding
/// - Offline procedural transparent PNG sticker/badge/SVG-path renderer (1024×1024)
/// - AI image generation (OpenAI Images / Pollinations.ai free generator)
/// - Reliable web image downloader
class AiCreativeStudioService {
  AiCreativeStudioService._();

  static Future<Directory> _ensureDir(String subFolder) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$subFolder');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Copies a user-picked image into permanent app storage & probes its dimensions.
  static Future<AiChatAttachment> prepareAttachment({
    required String sourcePath,
    required String id,
    AiAttachmentRole role = AiAttachmentRole.asset,
    String label = '',
  }) async {
    final dir = await _ensureDir('ai_attachments');
    final extMatch = RegExp(r'\.(png|jpe?g|webp|gif)$', caseSensitive: false)
        .firstMatch(sourcePath);
    final ext = extMatch?.group(0)?.toLowerCase() ?? '.jpg';
    final destPath = '${dir.path}/${const Uuid().v4()}$ext';
    await File(sourcePath).copy(destPath);
    final dims = await compute(_probeImageDimsIsolate, destPath);
    return AiChatAttachment(
      id: id,
      localPath: destPath,
      role: role,
      label: label,
      width: dims.width,
      height: dims.height,
    );
  }

  /// Downscales and base64-encodes an image file off the main thread for vision models.
  static Future<String?> encodeImageForVision(
    String filePath, {
    int maxDim = 1024,
  }) async {
    final out = await compute(
      _encodeVisionIsolate,
      _VisionEncodeInput(filePath, maxDim),
    );
    return out.base64Jpeg;
  }

  /// Probes image pixel dimensions in a background isolate.
  static Future<({int width, int height})> probeDimensions(String filePath) {
    return compute(_probeImageDimsIsolate, filePath);
  }

  /// Downloads any web image URL into permanent local storage and returns its path.
  static Future<String?> downloadWebImage(String url) async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 35),
          validateStatus: (_) => true,
          responseType: ResponseType.bytes,
        ),
      );
      final resp = await dio.get<List<int>>(
        url,
        options: Options(
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36',
            'Accept': 'image/*,*/*;q=0.8',
          },
        ),
      );
      if (resp.statusCode != 200 || resp.data == null || resp.data!.length < 512) {
        return null;
      }
      final bytes = Uint8List.fromList(resp.data!);
      final ct = (resp.headers.value('content-type') ?? '').toLowerCase();
      final isPng = ct.contains('png') ||
          url.toLowerCase().contains('.png') ||
          (bytes.length > 4 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4E &&
              bytes[3] == 0x47);
      final isWebp = ct.contains('webp') || url.toLowerCase().contains('.webp');
      final ext = isPng ? '.png' : (isWebp ? '.webp' : '.jpg');
      final dir = await _ensureDir('ai_generated');
      final file = File('${dir.path}/web_${const Uuid().v4()}$ext');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Generates a fresh AI image from [prompt] and saves it locally.
  /// Uses OpenAI `/images/generations` when configured with an OpenAI key,
  /// otherwise uses free Pollinations.ai (`image.pollinations.ai`) with zero extra key!
  static const List<String> _geminiImageModels = [
    'gemini-3.1-flash-lite-image',
    'gemini-3.1-flash-image',
    'gemini-2.5-flash-image',
  ];

  static Future<({String? path, String? error})?> _callGeminiNativeImage({
    required String prompt,
    required String apiKey,
    required Directory dir,
    List<String> inputImagePaths = const [],
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) return null;

    final parts = <Map<String, dynamic>>[];
    for (final imgPath in inputImagePaths) {
      if (imgPath.isEmpty || !File(imgPath).existsSync()) continue;
      final b64 = await encodeImageForVision(imgPath, maxDim: 1280);
      if (b64 != null && b64.isNotEmpty) {
        parts.add({
          'inlineData': {
            'mimeType': 'image/jpeg',
            'data': b64,
          },
        });
      }
    }
    parts.add({'text': prompt.trim()});

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 75),
        validateStatus: (_) => true,
      ),
    );

    String? lastErr;
    for (final model in _geminiImageModels) {
      try {
        final endpoint =
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(cleanKey)}';
        final resp = await dio.post<dynamic>(
          endpoint,
          data: jsonEncode({
            'contents': [
              {
                'role': 'user',
                'parts': parts,
              },
            ],
            'generationConfig': {
              'responseModalities': ['IMAGE', 'TEXT'],
            },
          }),
          options: Options(
            headers: const {'Content-Type': 'application/json'},
          ),
        );
        if (resp.statusCode == 200 && resp.data is Map) {
          final candidates = (resp.data as Map)['candidates'];
          if (candidates is List && candidates.isNotEmpty) {
            final content = (candidates.first as Map)['content'];
            final outParts = content is Map ? content['parts'] : null;
            if (outParts is List) {
              for (final part in outParts) {
                if (part is Map && part['inlineData'] is Map) {
                  final inline = part['inlineData'] as Map;
                  final b64 = inline['data']?.toString() ?? '';
                  final mime = inline['mimeType']?.toString() ?? 'image/png';
                  if (b64.isNotEmpty) {
                    final bytes = base64Decode(b64);
                    final ext = mime.contains('jpeg') || mime.contains('jpg')
                        ? '.jpg'
                        : '.png';
                    final file =
                        File('${dir.path}/ai_${const Uuid().v4()}$ext');
                    await file.writeAsBytes(bytes, flush: true);
                    return (path: file.path, error: null);
                  }
                }
              }
            }
          }
        } else {
          lastErr = 'Gemini $model HTTP ${resp.statusCode}';
        }
      } catch (e) {
        lastErr = '$e';
      }
    }
    return lastErr != null ? (path: null, error: lastErr) : null;
  }

  /// Directly edits an existing photo (image-to-image, just like Gemini App /
  /// Nano Banana!) — supports changing background, clothes, lighting, art style,
  /// object/person removal, retouching, or blending two photos naturally!
  static Future<({String? path, String? error})> editPhotoWithAi({
    required String prompt,
    required List<String> inputImagePaths,
    String? geminiApiKey,
    String? apiKey,
    AiProviderKind? providerKind,
  }) async {
    final dir = await _ensureDir('ai_generated');
    final effectiveGeminiKey = (geminiApiKey ?? '').trim().isNotEmpty
        ? geminiApiKey!.trim()
        : (providerKind == AiProviderKind.gemini ? (apiKey ?? '').trim() : '');

    if (effectiveGeminiKey.isNotEmpty) {
      final res = await _callGeminiNativeImage(
        prompt: prompt,
        apiKey: effectiveGeminiKey,
        dir: dir,
        inputImagePaths: inputImagePaths,
      );
      if (res != null && res.path != null) return res;
      if (res != null && res.error != null) {
        return (
          path: null,
          error:
              'تعذّر تعديل الصورة عبر Gemini (${res.error}). تأكد من تفعيل مفتاح Google AI Studio وحصتك اليومية.',
        );
      }
    }

    return (
      path: null,
      error:
          'تعديل الصور مباشرة بالذكاء الاصطناعي (مثل Gemini) يتطلب ربط مفتاح Google Gemini المجاني في إعدادات AI (يستغرق 10 ثوانٍ ومجاني تماماً).',
    );
  }

  static Future<({String? path, String? error})> generateAiImage({
    required String prompt,
    int width = 1024,
    int height = 1024,
    String? apiKey,
    String? geminiApiKey,
    AiProviderKind? providerKind,
    String? baseUrl,
  }) async {
    final safeW = width.clamp(256, 1536);
    final safeH = height.clamp(256, 1536);
    final dir = await _ensureDir('ai_generated');

    // 1) Try OpenAI official image generation if the user configured OpenAI direct
    if (providerKind == AiProviderKind.openaiCompatible &&
        (baseUrl ?? '').toLowerCase().contains('api.openai.com') &&
        (apiKey ?? '').trim().isNotEmpty) {
      try {
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 25),
            receiveTimeout: const Duration(seconds: 60),
            validateStatus: (_) => true,
          ),
        );
        final sizeStr = safeW == safeH
            ? '1024x1024'
            : (safeW > safeH ? '1536x1024' : '1024x1536');
        final resp = await dio.post<dynamic>(
          'https://api.openai.com/v1/images/generations',
          data: jsonEncode({
            'model': 'gpt-image-1',
            'prompt': prompt,
            'size': sizeStr,
            'n': 1,
          }),
          options: Options(
            headers: {
              'Authorization': 'Bearer ${apiKey!.trim()}',
              'Content-Type': 'application/json',
            },
          ),
        );
        if (resp.statusCode == 200 && resp.data is Map) {
          final dataList = (resp.data as Map)['data'];
          if (dataList is List && dataList.isNotEmpty && dataList.first is Map) {
            final first = dataList.first as Map;
            final b64 = first['b64_json'] as String?;
            if (b64 != null && b64.isNotEmpty) {
              final bytes = base64Decode(b64);
              final file = File('${dir.path}/ai_${const Uuid().v4()}.png');
              await file.writeAsBytes(bytes, flush: true);
              return (path: file.path, error: null);
            }
            final imgUrl = first['url'] as String?;
            if (imgUrl != null && imgUrl.isNotEmpty) {
              final downloaded = await downloadWebImage(imgUrl);
              if (downloaded != null) return (path: downloaded, error: null);
            }
          }
        }
      } catch (_) {
        // Fall through seamlessly to free Pollinations generator
      }
    }

    // 1.5) Try Google Gemini native Nano Banana image generation (works whenever a Gemini key is saved!)
    final effectiveGeminiKey = (geminiApiKey ?? '').trim().isNotEmpty
        ? geminiApiKey!.trim()
        : (providerKind == AiProviderKind.gemini ? (apiKey ?? '').trim() : '');
    if (effectiveGeminiKey.isNotEmpty) {
      final gemRes = await _callGeminiNativeImage(
        prompt: prompt,
        apiKey: effectiveGeminiKey,
        dir: dir,
      );
      if (gemRes != null && gemRes.path != null) return gemRes;
    }

    // 2) Free zero-key Pollinations AI image generation (works for Gemini / OpenRouter / Groq / all users!)
    try {
      final seed = math.Random().nextInt(999999);
      final encodedPrompt = Uri.encodeComponent(prompt.trim());
      final uri =
          'https://image.pollinations.ai/prompt/$encodedPrompt?width=$safeW&height=$safeH&nologo=true&seed=$seed&enhance=true';
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 25),
          receiveTimeout: const Duration(seconds: 70),
          validateStatus: (_) => true,
          responseType: ResponseType.bytes,
        ),
      );
      final resp = await dio.get<List<int>>(
        uri,
        options: Options(
          headers: const {
            'User-Agent': 'WardaEditor/2.44 (Flutter)',
            'Accept': 'image/*',
          },
        ),
      );
      if (resp.statusCode == 200 &&
          resp.data != null &&
          resp.data!.length > 2048) {
        final bytes = Uint8List.fromList(resp.data!);
        final isPng = bytes.length > 4 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47;
        final file = File(
          '${dir.path}/ai_${const Uuid().v4()}${isPng ? '.png' : '.jpg'}',
        );
        await file.writeAsBytes(bytes, flush: true);
        return (path: file.path, error: null);
      }
      return (
        path: null,
        error: 'AI image service returned HTTP ${resp.statusCode}.',
      );
    } catch (e) {
      return (path: null, error: 'Image generation failed: $e');
    }
  }

  /// Analyzes a local reference design image in a background isolate to extract
  /// exact pixel dimensions, recommended matching canvas size, sampled edge/top/bottom
  /// background hex colors, texture/gradient detection, and dominant color palette.
  static Future<Map<String, dynamic>?> analyzeReferenceImage(
    String imagePath,
  ) async {
    return compute(_analyzeReferenceIsolate, imagePath);
  }

  /// Renders a custom vector sticker / badge / ribbon / decorative frame / SVG-path graphic
  /// to a crisp transparent PNG (1024×1024) 100% offline using Flutter's `dart:ui` Canvas.
  ///
  /// Each item in [elements] uses a `0..100` coordinate space and supports:
  /// - `type`: `circle`, `oval`, `rect`, `rrect`, `star`, `burst`, `heart`, `crown`,
  ///   `ribbon`, `badge`, `shield`, `hexagon`, `diamond`, `arrow`, `speech_bubble`,
  ///   `arch_frame`, `floral_ring`, `path` (with SVG `d` string), or `text`.
  /// - `x`, `y`, `w`, `h` (in 0..100 coordinates; default centered `50, 50, 80, 80`)
  /// - `fillColor` (hex) or `gradientColors` (list of 2+ hex colors)
  /// - `strokeColor` (hex), `strokeWidth` (0..12 in 0..100 space)
  /// - `rotation` (degrees), `opacity` (0..1), `shadow` (bool)
  /// - `text`, `fontSize` (in 0..100 space), `bold` (bool) for `type: 'text'`
  /// - `d` (SVG path commands `M/m/L/l/H/h/V/v/C/c/Q/q/Z/z` in 0..100 space) for `type: 'path'`
  static Future<String> renderCustomStickerPng({
    required List<Map<String, dynamic>> elements,
    int canvasPx = 1024,
  }) async {
    final recorder = ui.PictureRecorder();
    final size = canvasPx.toDouble();
    final scale = size / 100.0;
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, size, size),
    );

    for (final el in elements) {
      final type = (el['type'] ?? 'circle').toString().toLowerCase().trim();
      final cx = ((el['x'] as num?)?.toDouble() ?? 50.0) * scale;
      final cy = ((el['y'] as num?)?.toDouble() ?? 50.0) * scale;
      final w = ((el['w'] as num?)?.toDouble() ?? 80.0).clamp(2.0, 100.0) * scale;
      final h = ((el['h'] as num?)?.toDouble() ?? 80.0).clamp(2.0, 100.0) * scale;
      final rotDeg = (el['rotation'] as num?)?.toDouble() ?? 0.0;
      final opacity = ((el['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
      final hasShadow = el['shadow'] == true;

      final fillHex = el['fillColor']?.toString();
      final fillInt = fillHex != null ? ToolValidator.parseHexColor(fillHex) : null;
      final strokeHex = el['strokeColor']?.toString();
      final strokeInt =
          strokeHex != null ? ToolValidator.parseHexColor(strokeHex) : null;
      final strokeW = ((el['strokeWidth'] as num?)?.toDouble() ?? 0.0) * scale;

      final gradList = <ui.Color>[];
      if (el['gradientColors'] is List) {
        for (final g in el['gradientColors'] as List) {
          final parsed = ToolValidator.parseHexColor(g.toString());
          if (parsed != null) {
            gradList.add(ui.Color(parsed).withValues(alpha: opacity));
          }
        }
      }

      canvas.save();
      if (rotDeg != 0) {
        canvas.translate(cx, cy);
        canvas.rotate(rotDeg * math.pi / 180.0);
        canvas.translate(-cx, -cy);
      }

      if (type == 'text') {
        final textStr = (el['text'] ?? '').toString();
        if (textStr.isNotEmpty) {
          final fontSize =
              ((el['fontSize'] as num?)?.toDouble() ?? 14.0).clamp(4.0, 48.0) *
                  scale;
          final isBold = el['bold'] != false;
          final isRtl = RegExp(r'[\u0600-\u06FF]').hasMatch(textStr);
          final textColor = ui.Color(fillInt ?? 0xFFFFFFFF).withValues(alpha: opacity);

          if (strokeInt != null && strokeW > 0) {
            final strokePainter = painting.TextPainter(
              text: painting.TextSpan(
                text: textStr,
                style: painting.TextStyle(
                  fontSize: fontSize,
                  fontWeight: isBold ? ui.FontWeight.w900 : ui.FontWeight.w600,
                  foreground: ui.Paint()
                    ..style = ui.PaintingStyle.stroke
                    ..strokeWidth = strokeW
                    ..strokeJoin = ui.StrokeJoin.round
                    ..color = ui.Color(strokeInt).withValues(alpha: opacity),
                ),
              ),
              textAlign: ui.TextAlign.center,
              textDirection:
                  isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
            )..layout(maxWidth: size * 0.92);
            strokePainter.paint(
              canvas,
              ui.Offset(cx - strokePainter.width / 2, cy - strokePainter.height / 2),
            );
          }

          final painter = painting.TextPainter(
            text: painting.TextSpan(
              text: textStr,
              style: painting.TextStyle(
                fontSize: fontSize,
                fontWeight: isBold ? ui.FontWeight.w900 : ui.FontWeight.w600,
                color: textColor,
                shadows: hasShadow
                    ? [
                        ui.Shadow(
                          color: const ui.Color(0x88000000),
                          blurRadius: 14,
                          offset: const ui.Offset(0, 5),
                        ),
                      ]
                    : null,
              ),
            ),
            textAlign: ui.TextAlign.center,
            textDirection: isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
          )..layout(maxWidth: size * 0.92);
          painter.paint(
            canvas,
            ui.Offset(cx - painter.width / 2, cy - painter.height / 2),
          );
        }
        canvas.restore();
        continue;
      }

      final rect = ui.Rect.fromCenter(
        center: ui.Offset(cx, cy),
        width: w,
        height: h,
      );

      final ui.Path path = type == 'path'
          ? _parseSvgPath((el['d'] ?? '').toString(), scale)
          : _buildPrimitivePath(
              type,
              rect,
              radius: ((el['radius'] as num?)?.toDouble() ?? 14.0) * scale,
              points: ((el['points'] as num?)?.toInt() ?? 5).clamp(3, 32),
            );

      if (hasShadow) {
        final shadowPaint = ui.Paint()
          ..color = const ui.Color(0x55000000)
          ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 18);
        canvas.save();
        canvas.translate(0, 10);
        canvas.drawPath(path, shadowPaint);
        canvas.restore();
      }

      final shouldFill = gradList.length >= 2 ||
          fillInt != null ||
          (strokeInt == null && fillHex != 'none');
      if (shouldFill && fillHex != 'none') {
        final fillPaint = ui.Paint()..style = ui.PaintingStyle.fill;
        if (gradList.length >= 2) {
          fillPaint.shader = ui.Gradient.linear(
            rect.topLeft,
            rect.bottomRight,
            gradList,
          );
        } else {
          fillPaint.color =
              ui.Color(fillInt ?? 0xFFFFD700).withValues(alpha: opacity);
        }
        canvas.drawPath(path, fillPaint);
      }

      if (strokeInt != null && strokeW > 0) {
        final strokePaint = ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round
          ..color = ui.Color(strokeInt).withValues(alpha: opacity);
        canvas.drawPath(path, strokePaint);
      }

      canvas.restore();
    }

    final picture = recorder.endRecording();
    final uiImg = await picture.toImage(canvasPx, canvasPx);
    final byteData = await uiImg.toByteData(format: ui.ImageByteFormat.png);
    uiImg.dispose();
    if (byteData == null) {
      throw StateError('Failed to encode custom sticker PNG.');
    }
    final dir = await _ensureDir('ai_generated');
    final file = File('${dir.path}/sticker_${const Uuid().v4()}.png');
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    return file.path;
  }

  static ui.Path _buildPrimitivePath(
    String type,
    ui.Rect r, {
    required double radius,
    required int points,
  }) {
    final p = ui.Path();
    final cx = r.center.dx;
    final cy = r.center.dy;
    final rx = r.width / 2;
    final ry = r.height / 2;

    switch (type) {
      case 'circle':
        final rad = math.min(rx, ry);
        p.addOval(ui.Rect.fromCircle(center: r.center, radius: rad));
        return p;
      case 'oval':
        p.addOval(r);
        return p;
      case 'rect':
        p.addRect(r);
        return p;
      case 'rrect':
        p.addRRect(ui.RRect.fromRectAndRadius(r, ui.Radius.circular(radius)));
        return p;
      case 'diamond':
        p.moveTo(cx, r.top);
        p.lineTo(r.right, cy);
        p.lineTo(cx, r.bottom);
        p.lineTo(r.left, cy);
        p.close();
        return p;
      case 'hexagon':
        for (int i = 0; i < 6; i++) {
          final a = (math.pi / 3) * i - math.pi / 2;
          final x = cx + rx * math.cos(a);
          final y = cy + ry * math.sin(a);
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        p.close();
        return p;
      case 'star':
      case 'burst':
      case 'badge':
        final n = type == 'burst'
            ? math.max(points, 16)
            : (type == 'badge' ? math.max(points, 12) : points);
        final innerRatio = type == 'badge'
            ? 0.84
            : (type == 'burst' ? 0.72 : 0.44);
        for (int i = 0; i < n * 2; i++) {
          final a = (math.pi / n) * i - math.pi / 2;
          final mult = i.isEven ? 1.0 : innerRatio;
          final x = cx + rx * mult * math.cos(a);
          final y = cy + ry * mult * math.sin(a);
          if (i == 0) {
            p.moveTo(x, y);
          } else {
            p.lineTo(x, y);
          }
        }
        p.close();
        return p;
      case 'heart':
        p.moveTo(cx, r.bottom);
        p.cubicTo(
          r.left - rx * 0.25,
          cy + ry * 0.25,
          r.left,
          r.top - ry * 0.2,
          cx,
          cy - ry * 0.25,
        );
        p.cubicTo(
          r.right,
          r.top - ry * 0.2,
          r.right + rx * 0.25,
          cy + ry * 0.25,
          cx,
          r.bottom,
        );
        p.close();
        return p;
      case 'crown':
        p.moveTo(r.left + r.width * 0.10, r.bottom - r.height * 0.12);
        p.lineTo(r.left + r.width * 0.04, r.top + r.height * 0.30);
        p.lineTo(r.left + r.width * 0.28, r.top + r.height * 0.55);
        p.lineTo(cx, r.top + r.height * 0.12);
        p.lineTo(r.right - r.width * 0.28, r.top + r.height * 0.55);
        p.lineTo(r.right - r.width * 0.04, r.top + r.height * 0.30);
        p.lineTo(r.right - r.width * 0.10, r.bottom - r.height * 0.12);
        p.close();
        return p;
      case 'ribbon':
        final notch = r.width * 0.10;
        p.moveTo(r.left, r.top);
        p.lineTo(r.right, r.top);
        p.lineTo(r.right - notch, cy);
        p.lineTo(r.right, r.bottom);
        p.lineTo(r.left, r.bottom);
        p.lineTo(r.left + notch, cy);
        p.close();
        return p;
      case 'shield':
        p.moveTo(cx, r.top);
        p.lineTo(r.right, r.top + r.height * 0.18);
        p.quadraticBezierTo(r.right, cy + ry * 0.35, cx, r.bottom);
        p.quadraticBezierTo(r.left, cy + ry * 0.35, r.left, r.top + r.height * 0.18);
        p.close();
        return p;
      case 'speech_bubble':
        final bodyRect = ui.Rect.fromLTRB(
          r.left,
          r.top,
          r.right,
          r.bottom - r.height * 0.20,
        );
        p.addRRect(
          ui.RRect.fromRectAndRadius(bodyRect, ui.Radius.circular(radius)),
        );
        p.moveTo(cx - r.width * 0.12, bodyRect.bottom - 2);
        p.lineTo(cx - r.width * 0.22, r.bottom);
        p.lineTo(cx + r.width * 0.06, bodyRect.bottom - 2);
        p.close();
        return p;
      case 'arch_frame':
        p.moveTo(r.left, r.bottom);
        p.lineTo(r.left, r.top + rx);
        p.arcTo(
          ui.Rect.fromLTRB(r.left, r.top, r.right, r.top + r.width),
          math.pi,
          math.pi,
          false,
        );
        p.lineTo(r.right, r.bottom);
        p.close();
        return p;
      case 'arrow':
        p.moveTo(r.left, cy - ry * 0.35);
        p.lineTo(cx + rx * 0.1, cy - ry * 0.35);
        p.lineTo(cx + rx * 0.1, r.top);
        p.lineTo(r.right, cy);
        p.lineTo(cx + rx * 0.1, r.bottom);
        p.lineTo(cx + rx * 0.1, cy + ry * 0.35);
        p.lineTo(r.left, cy + ry * 0.35);
        p.close();
        return p;
      case 'floral_ring':
        const petals = 16;
        for (int i = 0; i < petals; i++) {
          final a = (2 * math.pi / petals) * i;
          final px = cx + rx * 0.82 * math.cos(a);
          final py = cy + ry * 0.82 * math.sin(a);
          p.addOval(
            ui.Rect.fromCircle(
              center: ui.Offset(px, py),
              radius: math.min(rx, ry) * 0.16,
            ),
          );
        }
        return p;
      default:
        p.addRRect(ui.RRect.fromRectAndRadius(r, ui.Radius.circular(radius)));
        return p;
    }
  }

  /// Lightweight pure-Dart SVG path (`d`) parser supporting M/m/L/l/H/h/V/v/C/c/Q/q/Z/z.
  static ui.Path _parseSvgPath(String d, double scale) {
    final path = ui.Path();
    final tokens = RegExp(r'[a-zA-Z]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?')
        .allMatches(d)
        .map((m) => m.group(0)!)
        .toList();

    int idx = 0;
    String cmd = '';
    double cx = 0, cy = 0;
    double startX = 0, startY = 0;

    bool hasNum() =>
        idx < tokens.length && double.tryParse(tokens[idx]) != null;
    double nextNum() => double.parse(tokens[idx++]) * scale;

    while (idx < tokens.length) {
      if (RegExp(r'^[a-zA-Z]$').hasMatch(tokens[idx])) {
        cmd = tokens[idx++];
      }
      switch (cmd) {
        case 'M':
          if (!hasNum()) break;
          cx = nextNum();
          cy = nextNum();
          startX = cx;
          startY = cy;
          path.moveTo(cx, cy);
          cmd = 'L';
          break;
        case 'm':
          if (!hasNum()) break;
          cx += nextNum();
          cy += nextNum();
          startX = cx;
          startY = cy;
          path.moveTo(cx, cy);
          cmd = 'l';
          break;
        case 'L':
          if (!hasNum()) break;
          cx = nextNum();
          cy = nextNum();
          path.lineTo(cx, cy);
          break;
        case 'l':
          if (!hasNum()) break;
          cx += nextNum();
          cy += nextNum();
          path.lineTo(cx, cy);
          break;
        case 'H':
          if (!hasNum()) break;
          cx = nextNum();
          path.lineTo(cx, cy);
          break;
        case 'h':
          if (!hasNum()) break;
          cx += nextNum();
          path.lineTo(cx, cy);
          break;
        case 'V':
          if (!hasNum()) break;
          cy = nextNum();
          path.lineTo(cx, cy);
          break;
        case 'v':
          if (!hasNum()) break;
          cy += nextNum();
          path.lineTo(cx, cy);
          break;
        case 'C':
          if (idx + 5 >= tokens.length) {
            idx = tokens.length;
            break;
          }
          final x1 = nextNum(), y1 = nextNum();
          final x2 = nextNum(), y2 = nextNum();
          cx = nextNum();
          cy = nextNum();
          path.cubicTo(x1, y1, x2, y2, cx, cy);
          break;
        case 'c':
          if (idx + 5 >= tokens.length) {
            idx = tokens.length;
            break;
          }
          final x1 = cx + nextNum(), y1 = cy + nextNum();
          final x2 = cx + nextNum(), y2 = cy + nextNum();
          cx += nextNum();
          cy += nextNum();
          path.cubicTo(x1, y1, x2, y2, cx, cy);
          break;
        case 'Q':
          if (idx + 3 >= tokens.length) {
            idx = tokens.length;
            break;
          }
          final x1 = nextNum(), y1 = nextNum();
          cx = nextNum();
          cy = nextNum();
          path.quadraticBezierTo(x1, y1, cx, cy);
          break;
        case 'q':
          if (idx + 3 >= tokens.length) {
            idx = tokens.length;
            break;
          }
          final x1 = cx + nextNum(), y1 = cy + nextNum();
          cx += nextNum();
          cy += nextNum();
          path.quadraticBezierTo(x1, y1, cx, cy);
          break;
        case 'Z':
        case 'z':
          path.close();
          cx = startX;
          cy = startY;
          break;
        default:
          idx++;
      }
    }
    return path;
  }
}
