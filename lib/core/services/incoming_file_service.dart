import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/pdf/screens/pdf_reader_screen.dart';
import '../../features/projects/services/project_share_service.dart';

/// Listens to Android `ACTION_VIEW` & `ACTION_SEND` intents forwarded from `MainActivity.kt`
/// so tapping any `.pdf` or `.warda` file anywhere on the phone (WhatsApp, Files, Chrome...)
/// opens it directly inside **warda editor**!
class IncomingFileService {
  IncomingFileService._();

  static const MethodChannel _channel = MethodChannel('com.pixora.app/files');
  static bool _handlerRegistered = false;
  static BuildContext? _activeContext;
  static WidgetRef? _activeRef;

  /// Attaches live listener and returns `true` if the app was launched directly
  /// by opening an external `.pdf` or `.warda` file!
  static Future<bool> attachAndCheckInitial(
    BuildContext context,
    WidgetRef ref,
  ) async {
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
    final path = (payload['path'] as String?)?.trim() ?? '';
    final name = (payload['name'] as String?)?.trim();
    final kind = (payload['kind'] as String?)?.trim().toLowerCase() ?? '';
    if (path.isEmpty || !context.mounted) return;

    if (kind == 'pdf' || path.toLowerCase().endsWith('.pdf')) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            filePath: path,
            displayName: name,
          ),
        ),
      );
      return;
    }

    if (kind == 'warda' || path.toLowerCase().endsWith('.warda')) {
      await ProjectShareService.importAndOpenWithDialog(context, ref, path);
    }
  }
}
