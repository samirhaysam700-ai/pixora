import 'package:flutter/services.dart';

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

/// Bridge to native Android `PdfRenderer` (`PdfNativeHelper.kt`).
class PdfNativeService {
  PdfNativeService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/pdf');

  static Future<PdfDocumentInfo> getPdfInfo(String path) async {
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
}
