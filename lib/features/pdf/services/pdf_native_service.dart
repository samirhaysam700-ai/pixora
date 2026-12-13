import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

class PdfPageDim {
  final int index;
  final int width;
  final int height;

  const PdfPageDim({
    required this.index,
    required this.width,
    required this.height,
  });

  double get aspectRatio => height > 0 ? (width / height).clamp(0.25, 4.0) : 0.707;
}

class PdfDocumentInfo {
  final int pageCount;
  final List<PdfPageDim> pages;
  final int fileSize;

  const PdfDocumentInfo({
    required this.pageCount,
    required this.pages,
    required this.fileSize,
  });
}

class PdfRenderedPage {
  final String path;
  final int width;
  final int height;

  const PdfRenderedPage({
    required this.path,
    required this.width,
    required this.height,
  });
}

/// Bridge to native Android `PdfRenderer` (`PdfNativeHelper.kt`),
/// with full PDFium cross-platform fallback via `package:printing` on Windows/Desktop!
class PdfNativeService {
  PdfNativeService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/pdf');
  static final Map<String, PdfDocumentInfo> _desktopInfoCache = {};

  static Future<PdfDocumentInfo> getPdfInfo(String path) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _getPdfInfoDesktop(path);
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getPdfInfo',
      {'path': path},
    );
    if (res == null) {
      throw Exception('Empty PDF metadata response');
    }
    final count = (res['pageCount'] as num?)?.toInt() ?? 0;
    final fileSize = (res['fileSize'] as num?)?.toInt() ?? 0;
    final rawPages = (res['pages'] as List<Object?>?) ?? const [];
    final pages = <PdfPageDim>[];
    for (final p in rawPages) {
      if (p is Map) {
        pages.add(
          PdfPageDim(
            index: (p['index'] as num?)?.toInt() ?? pages.length,
            width: (p['width'] as num?)?.toInt() ?? 595,
            height: (p['height'] as num?)?.toInt() ?? 842,
          ),
        );
      }
    }
    return PdfDocumentInfo(
      pageCount: count,
      pages: pages,
      fileSize: fileSize,
    );
  }

  static Future<PdfRenderedPage> renderPage({
    required String path,
    required int pageIndex,
    int targetWidth = 1350,
    String? outPath,
  }) async {
    if (!kIsWeb && !Platform.isAndroid) {
      return _renderPageDesktop(
        path: path,
        pageIndex: pageIndex,
        targetWidth: targetWidth,
        outPath: outPath,
      );
    }

    final res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'renderPage',
      {
        'path': path,
        'pageIndex': pageIndex,
        'targetWidth': targetWidth,
        if (outPath != null) 'outPath': outPath,
      },
    );
    if (res == null || res['path'] == null) {
      throw Exception('Failed to render PDF page $pageIndex');
    }
    return PdfRenderedPage(
      path: res['path'] as String,
      width: (res['width'] as num?)?.toInt() ?? targetWidth,
      height: (res['height'] as num?)?.toInt() ?? targetWidth,
    );
  }

  static Future<PdfDocumentInfo> _getPdfInfoDesktop(String path) async {
    final f = File(path);
    final stat = await f.stat();
    final key = '$path:${stat.size}:${stat.modified.millisecondsSinceEpoch}';
    final cached = _desktopInfoCache[key];
    if (cached != null) return cached;

    final bytes = await f.readAsBytes();
    final pages = <PdfPageDim>[];
    int idx = 0;
    await for (final raster in Printing.raster(bytes, dpi: 36)) {
      pages.add(
        PdfPageDim(
          index: idx++,
          width: math.max(100, raster.width * 2),
          height: math.max(100, raster.height * 2),
        ),
      );
    }
    final info = PdfDocumentInfo(
      pageCount: pages.length,
      pages: pages,
      fileSize: bytes.length,
    );
    _desktopInfoCache[key] = info;
    return info;
  }

  static Future<PdfRenderedPage> _renderPageDesktop({
    required String path,
    required int pageIndex,
    required int targetWidth,
    String? outPath,
  }) async {
    final bytes = await File(path).readAsBytes();
    final info = await _getPdfInfoDesktop(path);
    final pageDim = pageIndex >= 0 && pageIndex < info.pages.length
        ? info.pages[pageIndex]
        : const PdfPageDim(index: 0, width: 595, height: 842);
    final dpi = (72.0 * targetWidth / math.max(100, pageDim.width))
        .clamp(72.0, 300.0);

    final raster = await Printing.raster(
      bytes,
      pages: [pageIndex],
      dpi: dpi,
    ).first;
    final pngBytes = await raster.toPng();

    final String dest;
    if (outPath != null && outPath.isNotEmpty) {
      dest = outPath;
    } else {
      final tmp = await getTemporaryDirectory();
      dest =
          '${tmp.path}${Platform.pathSeparator}pdf_page_${pageIndex}_${DateTime.now().millisecondsSinceEpoch}.png';
    }
    final outFile = File(dest);
    if (!await outFile.parent.exists()) {
      await outFile.parent.create(recursive: true);
    }
    await outFile.writeAsBytes(pngBytes, flush: true);
    return PdfRenderedPage(
      path: dest,
      width: raster.width,
      height: raster.height,
    );
  }
}
