import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/editor/providers/editor_provider.dart';
import '../../features/editor/screens/cutout_studio_screen.dart';
import '../../features/editor/screens/editor_screen.dart';
import '../../features/editor/screens/photo_enhancer_studio_screen.dart';
import '../../features/pdf/screens/pdf_reader_screen.dart';
import '../../features/projects/services/project_share_service.dart';
import '../../features/tools/screens/id_card_scanner_screen.dart';
import '../../features/tools/screens/image_ocr_screen.dart';
import '../utils/image_helper.dart';

/// Listens to Android `ACTION_VIEW`, `ACTION_SEND`, and `QuickShareActivity` deep-link
/// intents forwarded from `MainActivity.kt` so shared photos, PDFs, and `.warda` files
/// launch directly into the exact **warda editor** studio requested!
class IncomingFileService {
  IncomingFileService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/files');
  static bool _handlerRegistered = false;
  static BuildContext? _activeContext;
  static WidgetRef? _activeRef;

  static Future<bool> attachAndCheckInitial(
    BuildContext context,
    WidgetRef ref,
  ) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    _activeContext = context;
    _activeRef = ref;

    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onFileOpened' && call.arguments is Map) {
          final map = Map<String, dynamic>.from(call.arguments as Map);
          final ctx = _activeContext;
          final r = _activeRef;
          if (ctx != null && ctx.mounted && r != null) {
            await _dispatchIncomingFile(ctx, r, map);
          }
        }
      });
    }

    try {
      final initial = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getInitialFile',
      );
      if (initial != null && context.mounted) {
        final map = Map<String, dynamic>.from(initial);
        await _dispatchIncomingFile(context, ref, map);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<void> _dispatchIncomingFile(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> payload,
  ) async {
    final action = (payload['action'] as String?)?.trim().toLowerCase() ?? '';
    final path = (payload['path'] as String?)?.trim() ?? '';
    final name = (payload['name'] as String?)?.trim();
    final kind = (payload['kind'] as String?)?.trim().toLowerCase() ?? '';
    final rawPaths = payload['paths'];
    final paths = <String>[
      if (rawPaths is List)
        ...rawPaths.map((e) => e.toString().trim()).where((s) => s.isNotEmpty),
      if (path.isNotEmpty) path,
    ].toSet().toList();

    if (paths.isEmpty || !context.mounted) return;
    final firstPath = paths.first;

    // 1. Open image(s) straight inside warda editor canvas!
    if (action == 'open_editor') {
      final dim = await ImageHelper.readImageDimensions(firstPath);
      if (!context.mounted) return;
      final notifier = ref.read(editorProvider.notifier);
      if (paths.length == 1) {
        notifier.startFromPhoto(
          previewPath: firstPath,
          fullResPath: firstPath,
          name: name ?? 'Shared Photo',
          width: dim.width,
          height: dim.height,
        );
      } else {
        notifier.startBlank(
          name: 'Shared Photos (${paths.length})',
          width: 2480,
          height: 3508,
        );
        final items = <({
          String path,
          int pixelW,
          int pixelH,
          double aspectRatio,
        })>[];
        for (final p in paths) {
          final d = await ImageHelper.readImageDimensions(p);
          items.add((
            path: p,
            pixelW: d.width,
            pixelH: d.height,
            aspectRatio: d.aspectRatio,
          ));
        }
        notifier.addMultipleImageLayers(items);
      }
      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
      return;
    }

    // 2. Open directly in CamScanner Document & Card Scanner
    if (action == 'open_scanner') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => IdCardScannerScreen(
            initialImagePath: firstPath,
            initialPresetIndex: 0,
          ),
        ),
      );
      return;
    }

    // 3. Open directly in Personal 4x6 cm ID Photo Maker
    if (action == 'open_4x6') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => IdCardScannerScreen(
            initialImagePath: firstPath,
            initialPresetIndex: 2,
          ),
        ),
      );
      return;
    }

    // 4. Open directly in AI Background Remover -> Editor
    if (action == 'open_cutout') {
      final outPath = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => CutoutStudioScreen(imagePath: firstPath),
        ),
      );
      if (outPath != null && context.mounted) {
        final dim = await ImageHelper.readImageDimensions(outPath);
        if (!context.mounted) return;
        ref.read(editorProvider.notifier).startFromPhoto(
              previewPath: outPath,
              fullResPath: outPath,
              name: 'Cutout',
              width: dim.width,
              height: dim.height,
            );
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
      return;
    }

    // 5. Open directly in HD Photo Enhancer -> Editor
    if (action == 'open_enhancer') {
      final outPath = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => PhotoEnhancerStudioScreen(imagePath: firstPath),
        ),
      );
      if (outPath != null && context.mounted) {
        final dim = await ImageHelper.readImageDimensions(outPath);
        if (!context.mounted) return;
        ref.read(editorProvider.notifier).startFromPhoto(
              previewPath: outPath,
              fullResPath: outPath,
              name: 'HD Enhanced',
              width: dim.width,
              height: dim.height,
            );
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
      return;
    }

    // 5b. Open directly in Offline Arabic/English AI OCR Text Extractor
    if (action == 'open_ocr') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ImageOcrScreen(initialImagePath: firstPath),
        ),
      );
      return;
    }

    // 6. PDF Reader
    if (action == 'open_pdf' ||
        kind == 'pdf' ||
        firstPath.toLowerCase().endsWith('.pdf')) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            filePath: firstPath,
            displayName: name,
          ),
        ),
      );
      return;
    }

    // 7. Portable .warda Project Import
    if (action == 'open_warda' ||
        kind == 'warda' ||
        firstPath.toLowerCase().endsWith('.warda')) {
      await ProjectShareService.importAndOpenWithDialog(context, ref, firstPath);
    }
  }
}
