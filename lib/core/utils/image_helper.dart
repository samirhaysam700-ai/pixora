import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:image/image.dart' as img;

/// Fast EXIF-aware image utilities:
/// Reads exact display width, height, and aspect ratio (with EXIF rotation
/// applied natively by Android Skia) so portrait/landscape photos ALWAYS keep
/// their true proportions!
class ImageHelper {
  ImageHelper._();

  /// Reads the exact EXIF-corrected natural pixel dimensions & aspect ratio.
  static Future<({int width, int height, double aspectRatio})>
      readImageDimensions(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) {
        return (width: 1080, height: 1080, aspectRatio: 1.0);
      }

      // First try ImageDescriptor for fast header check + codec with targetWidth
      // so EXIF orientation is properly resolved without huge memory usage.
      final bytes = await file.readAsBytes();
      try {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        final rawW = descriptor.width;
        final rawH = descriptor.height;
        descriptor.dispose();
        buffer.dispose();

        // Decode a tiny 64px frame via Skia codec to detect EXIF 90/270° swap!
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 64,
        );
        final frame = await codec.getNextFrame();
        final decodedW = frame.image.width;
        final decodedH = frame.image.height;
        frame.image.dispose();
        codec.dispose();

        if (rawW > 0 && rawH > 0 && decodedW > 0 && decodedH > 0) {
          final rawIsLandscape = rawW > rawH;
          final decodedIsLandscape = decodedW > decodedH;
          final finalW = rawIsLandscape == decodedIsLandscape ? rawW : rawH;
          final finalH = rawIsLandscape == decodedIsLandscape ? rawH : rawW;
          return (
            width: finalW,
            height: finalH,
            aspectRatio: (finalW / finalH).clamp(0.1, 10.0),
          );
        }
        if (rawW > 0 && rawH > 0) {
          return (
            width: rawW,
            height: rawH,
            aspectRatio: (rawW / rawH).clamp(0.1, 10.0),
          );
        }
      } catch (_) {}
    } catch (_) {}
    return (width: 1080, height: 1080, aspectRatio: 1.0);
  }

  /// Reads the exact EXIF-corrected natural width / height ratio of an image file.
  static Future<double> readAspectRatio(String path) async {
    final dim = await readImageDimensions(path);
    return dim.aspectRatio;
  }

  /// Generates a vibrant sample PNG in memory for filter thumbnails when
  /// the canvas has no photo yet.
  static Uint8List generateSampleThumbnailBytes({int size = 128}) {
    final image = img.Image(width: size, height: size);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final nx = x / size;
        final ny = y / size;
        final r =
            (255 * (0.28 + 0.65 * nx + 0.15 * (1 - ny))).clamp(0, 255).toInt();
        final g =
            (255 * (0.18 + 0.52 * (1 - ny) + 0.2 * nx)).clamp(0, 255).toInt();
        final b =
            (255 * (0.35 + 0.55 * ny - 0.15 * nx)).clamp(0, 255).toInt();
        image.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }
}
