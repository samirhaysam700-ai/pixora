import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Handles downscaling large images for smooth 60fps preview editing,
/// while preserving the original full-resolution path for high-res export.
class ImageHelper {
  ImageHelper._();

  static const int maxPreviewDimension = 1440;

  /// Creates a fast preview copy if the picked image exceeds [maxPreviewDimension].
  static Future<String> createPreviewCopy(String originalPath) async {
    try {
      final file = File(originalPath);
      if (!await file.exists()) return originalPath;
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return originalPath;

      if (decoded.width <= maxPreviewDimension && decoded.height <= maxPreviewDimension) {
        return originalPath;
      }

      final resized = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: maxPreviewDimension)
          : img.copyResize(decoded, height: maxPreviewDimension);

      final dir = await getTemporaryDirectory();
      final outPath =
          '${dir.path}/pixora_preview_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final jpgBytes = img.encodeJpg(resized, quality: 90);
      await File(outPath).writeAsBytes(jpgBytes);
      return outPath;
    } catch (_) {
      return originalPath;
    }
  }

  /// Generates a vibrant gradient sample PNG in memory for filter thumbnails when
  /// the user has not picked a photo yet.
  static Uint8List generateSampleThumbnailBytes({int size = 128}) {
    final image = img.Image(width: size, height: size);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final nx = x / size;
        final ny = y / size;
        // Sunset portrait-like tonal distribution so every filter looks distinct
        final r = (255 * (0.28 + 0.65 * nx + 0.15 * (1 - ny))).clamp(0, 255).toInt();
        final g = (255 * (0.18 + 0.52 * (1 - ny) + 0.2 * nx)).clamp(0, 255).toInt();
        final b = (255 * (0.35 + 0.55 * ny - 0.15 * nx)).clamp(0, 255).toInt();
        image.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }
}
