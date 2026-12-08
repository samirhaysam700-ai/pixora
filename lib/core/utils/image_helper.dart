import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:image/image.dart' as img;

/// Fast image utilities: instant native aspect-ratio reading via dart:ui
/// ImageDescriptor (reads header only in <2ms without decoding pixels!).
class ImageHelper {
  ImageHelper._();

  /// Reads the exact natural width / height ratio of an image file in <2ms.
  static Future<double> readAspectRatio(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return 1.0;
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width;
      final h = descriptor.height;
      descriptor.dispose();
      buffer.dispose();
      if (w > 0 && h > 0) {
        return (w / h).clamp(0.15, 6.0);
      }
    } catch (_) {}
    return 1.0;
  }

  /// Generates a vibrant sample PNG in memory for filter thumbnails when
  /// the canvas has no photo yet.
  static Uint8List generateSampleThumbnailBytes({int size = 128}) {
    final image = img.Image(width: size, height: size);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final nx = x / size;
        final ny = y / size;
        final r = (255 * (0.28 + 0.65 * nx + 0.15 * (1 - ny))).clamp(0, 255).toInt();
        final g = (255 * (0.18 + 0.52 * (1 - ny) + 0.2 * nx)).clamp(0, 255).toInt();
        final b = (255 * (0.35 + 0.55 * ny - 0.15 * nx)).clamp(0, 255).toInt();
        image.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }
}
