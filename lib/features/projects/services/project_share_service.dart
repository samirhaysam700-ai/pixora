import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_version.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../../editor/providers/custom_fonts_provider.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../data/atomic_project_storage.dart';
import '../models/project_model.dart';
import '../providers/projects_provider.dart';
import 'cloud_sync_service.dart';

/// Lossless, 100% original-quality portable `.warda` project packaging & importing!
///
/// A `.warda` file is a fast ZIP bundle containing:
/// - `manifest.json` (format version, app version, bundled custom font metadata)
/// - `project.json` (complete project model + all pages/layers with `bundle://assets/...` tokens)
/// - `assets/*` (every original full-res image, cutout PNG, base photo & thumbnail — ZERO recompression!)
/// - `fonts/*` (any custom `.ttf` / `.otf` fonts used by text layers in the project!)
class ProjectShareService {
  ProjectShareService._();

  static const String _bundleAssetPrefix = 'bundle://assets/';
  static const Set<String> _imagePathKeys = {
    'imagePath',
    'fullResImagePath',
    'baseImagePath',
    'baseFullResPath',
  };

  /// Packs [project] at 100% ORIGINAL FULL QUALITY into `<name>.warda` and opens Share Sheet!
  static Future<void> exportAndShareProject(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 40),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    s.isAr
                        ? 'جاري تجهيز المشروع بالجودة الأصلية (.warda)...'
                        : 'Packaging full-quality project (.warda)...',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    String? outFilePath;
    String? errMsg;

    try {
      // 1. Hydrate any lazy cloud images / fonts first so the exported bundle is 100% self-contained!
      ProjectModel ready = project;
      final uid = ref.read(authProvider).uid;
      if (uid != null && CloudSyncService.hasPendingCloudAssets(ready)) {
        ready = await CloudSyncService.hydrateProjectAssetsOnDemand(
          uid: uid,
          project: ready,
        );
        await ref
            .read(projectsProvider.notifier)
            .upsert(ready, activeInEditor: false, syncToCloud: false);
      }

      final archive = Archive();
      final localToEntryName = <String, String>{};
      int assetSeq = 0;

      Future<String?> packLocalFile(String? localPath) async {
        if (localPath == null || localPath.trim().isEmpty) return null;
        if (localPath.startsWith(_bundleAssetPrefix)) return localPath;
        if (localToEntryName.containsKey(localPath)) {
          return '$_bundleAssetPrefix${localToEntryName[localPath]!}';
        }
        final f = File(localPath);
        if (!await f.exists()) return null;
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) return null;

        final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(localPath);
        final ext = extMatch != null ? extMatch.group(1)!.toLowerCase() : 'png';
        assetSeq++;
        final entryFile = 'asset_$assetSeq.$ext';
        localToEntryName[localPath] = entryFile;
        archive.addFile(
          ArchiveFile('assets/$entryFile', bytes.length, bytes),
        );
        return '$_bundleAssetPrefix$entryFile';
      }

      // 2. Pack thumbnail at original quality
      final packedThumb = await packLocalFile(ready.thumbnailPath);

      // 3. Deep-clone documentJson and pack EVERY referenced full-resolution image verbatim!
      final clonedDoc =
          jsonDecode(jsonEncode(ready.documentJson)) as Map<String, dynamic>;
      await _rewritePaths(clonedDoc, packLocalFile);

      // 4. Pack any custom imported `.ttf`/`.otf` fonts used by text layers in this project!
      final rawDocStr = jsonEncode(clonedDoc);
      final bundledFontsMeta = <Map<String, dynamic>>[];
      final customFonts = ref.read(customFontsProvider);
      for (final cf in customFonts) {
        if (!rawDocStr.contains(cf.familyName)) continue;
        var fontAsset = cf;
        if (fontAsset.isCloudPending) {
          final ok = await ref
              .read(customFontsProvider.notifier)
              .ensureFontLoaded(fontAsset);
          if (ok) {
            final updatedList = ref.read(customFontsProvider);
            final found = updatedList.where((x) => x.id == cf.id);
            if (found.isNotEmpty) fontAsset = found.first;
          }
        }
        if (fontAsset.isCloudPending) continue;
        final f = File(fontAsset.filePath);
        if (!await f.exists()) continue;
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) continue;
        final ext =
            fontAsset.filePath.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';
        final fontEntry = 'fonts/${fontAsset.id}.$ext';
        archive.addFile(ArchiveFile(fontEntry, bytes.length, bytes));
        bundledFontsMeta.add({
          'id': fontAsset.id,
          'familyName': fontAsset.familyName,
          'displayName': fontAsset.displayName,
          'ext': ext,
          'entry': fontEntry,
        });
      }

      // 5. Add project.json + manifest.json
      final packedProject = ready.copyWith(
        thumbnailPath: packedThumb,
        documentJson: clonedDoc,
      );
      final projectBytes = utf8.encode(jsonEncode(packedProject.toJson()));
      archive.addFile(
        ArchiveFile('project.json', projectBytes.length, projectBytes),
      );

      final manifestBytes = utf8.encode(jsonEncode({
        'format': 'warda_project_bundle',
        'formatVersion': 1,
        'appVersion': AppVersion.versionName,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'projectName': ready.name,
        'fonts': bundledFontsMeta,
      }));
      archive.addFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
      );

      // 6. Encode ZIP (STORE / no re-compression for blazing speed & zero quality loss)
      final zipBytes = ZipEncoder().encode(
        archive,
        level: Deflate.NO_COMPRESSION,
      );
      if (zipBytes == null || zipBytes.isEmpty) {
        throw Exception('Failed to encode .warda bundle');
      }

      final cacheDir = await getTemporaryDirectory();
      final shareDir = Directory('${cacheDir.path}/warda_shared_projects');
      if (!await shareDir.exists()) {
        await shareDir.create(recursive: true);
      }
      final cleanName = ready.name
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '')
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ');
      final fileName =
          '${cleanName.isEmpty ? 'warda design' : cleanName}.warda';
      final outFile = File('${shareDir.path}/$fileName');
      await outFile.writeAsBytes(zipBytes, flush: true);
      outFilePath = outFile.path;
    } catch (e) {
      errMsg = e.toString();
    }

    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    if (outFilePath != null) {
      await Share.shareXFiles(
        [
          XFile(
            outFilePath,
            mimeType: 'application/octet-stream',
            name: outFilePath.split('/').last,
          ),
        ],
        subject: project.name,
        text: s.isAr
            ? 'مشروع "${project.name}" قابل للتعديل بالكامل بالجودة الأصلية على تطبيق warda editor ✨'
            : 'Editable full-quality project "${project.name}" for warda editor ✨',
      );
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'تعذّر تجهيز المشروع للمشاركة: ${errMsg ?? ''}'
                : 'Failed to export project: ${errMsg ?? ''}',
          ),
        ),
      );
    }
  }

  /// Imports a `.warda` bundle file at 100% original quality into the active account workspace!
  static Future<ProjectModel?> importWardaBundle(
    WidgetRef ref,
    String bundlePath,
  ) async {
    final f = File(bundlePath);
    if (!await f.exists()) return null;
    final rawBytes = await f.readAsBytes();
    if (rawBytes.isEmpty) return null;

    final archive = ZipDecoder().decodeBytes(rawBytes, verify: false);
    ArchiveFile? projectEntry;
    ArchiveFile? manifestEntry;
    final entriesByName = <String, ArchiveFile>{};

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      entriesByName[entry.name] = entry;
      if (entry.name == 'project.json') projectEntry = entry;
      if (entry.name == 'manifest.json') manifestEntry = entry;
    }
    if (projectEntry == null) return null;

    final rawProjectJson = utf8.decode(projectEntry.content as List<int>);
    final projectMap = jsonDecode(rawProjectJson) as Map<String, dynamic>;
    final parsed = ProjectModel.fromJson(projectMap);

    final activeScope = AtomicProjectStorage.activeScope;
    final newId = const Uuid().v4();
    final docs = await getApplicationDocumentsDirectory();
    final assetsOutDir =
        Directory('${docs.path}/warda_imported_projects/$activeScope/$newId');
    if (!await assetsOutDir.exists()) {
      await assetsOutDir.create(recursive: true);
    }

    // 1. Extract all bundled full-resolution assets permanently onto disk
    final extractedMap = <String, String>{};
    for (final entry in archive.files) {
      if (!entry.isFile || !entry.name.startsWith('assets/')) continue;
      final fileName = entry.name.substring('assets/'.length);
      if (fileName.isEmpty || fileName.contains('/')) continue;
      final outFile = File('${assetsOutDir.path}/$fileName');
      await outFile.writeAsBytes(entry.content as List<int>, flush: true);
      extractedMap[fileName] = outFile.path;
    }

    // 2. Extract & register any bundled custom `.ttf` / `.otf` fonts!
    if (manifestEntry != null) {
      try {
        final manifest = jsonDecode(
            utf8.decode(manifestEntry.content as List<int>)) as Map<String, dynamic>;
        final rawFonts = (manifest['fonts'] as List<dynamic>?) ?? const [];
        if (rawFonts.isNotEmpty) {
          final fontsDir =
              Directory('${docs.path}/warda_custom_fonts/$activeScope');
          if (!await fontsDir.exists()) {
            await fontsDir.create(recursive: true);
          }
          final restoredFonts = <CustomFontAsset>[];
          for (final item in rawFonts.whereType<Map>()) {
            final fm = Map<String, dynamic>.from(item);
            final entryName = fm['entry'] as String?;
            final fontFile = entryName != null ? entriesByName[entryName] : null;
            if (fontFile == null) continue;
            final fid = (fm['id'] as String?) ?? const Uuid().v4();
            final ext = ((fm['ext'] as String?) ?? 'ttf') == 'otf' ? 'otf' : 'ttf';
            final outFont = File('${fontsDir.path}/$fid.$ext');
            if (!await outFont.exists()) {
              await outFont.writeAsBytes(
                  fontFile.content as List<int>, flush: true);
            }
            restoredFonts.add(
              CustomFontAsset(
                id: fid,
                familyName: (fm['familyName'] as String?) ?? 'WardaFont_$fid',
                displayName: (fm['displayName'] as String?) ?? 'Shared Font',
                filePath: outFont.path,
                createdAt: DateTime.now(),
              ),
            );
          }
          if (restoredFonts.isNotEmpty) {
            await ref.read(customFontsProvider.notifier).mergeFromCloud(
                  restoredFonts,
                  expectedScope: activeScope,
                );
          }
        }
      } catch (_) {}
    }

    // 3. Rewrite bundle://assets/... tokens back to permanent local file paths
    Future<String?> resolveToken(String? token) async {
      if (token == null || !token.startsWith(_bundleAssetPrefix)) return token;
      final fileName = token.substring(_bundleAssetPrefix.length);
      return extractedMap[fileName];
    }

    final resolvedThumb = await resolveToken(parsed.thumbnailPath);
    final clonedDoc =
        jsonDecode(jsonEncode(parsed.documentJson)) as Map<String, dynamic>;
    clonedDoc['projectId'] = newId;
    await _rewritePaths(clonedDoc, resolveToken);

    final imported = parsed.copyWith(
      id: newId,
      updatedAt: DateTime.now(),
      thumbnailPath: resolvedThumb,
      documentJson: clonedDoc,
    );

    await ref
        .read(projectsProvider.notifier)
        .upsert(imported, activeInEditor: true, syncToCloud: true);
    return imported;
  }

  /// Opens a file picker to let the user import any `.warda` project file manually!
  static Future<void> pickAndImportWardaFile(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final s = AppStrings.of(context);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || !context.mounted) return;
      await importAndOpenWithDialog(context, ref, path);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تعذّر فتح الملف: $e' : 'Could not open file: $e',
            ),
          ),
        );
      }
    }
  }

  /// Shows a sleek loading spinner while importing a `.warda` file, then opens it in [EditorScreen]!
  static Future<void> importAndOpenWithDialog(
    BuildContext context,
    WidgetRef ref,
    String bundlePath,
  ) async {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 40),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    s.isAr
                        ? 'جاري استيراد المشروع بالجودة الأصلية...'
                        : 'Importing full-quality project...',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    ProjectModel? imported;
    try {
      imported = await importWardaBundle(ref, bundlePath);
    } catch (_) {}

    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (imported == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isAr
                ? 'الملف غير صالح — اختر ملف مشروع بصيغة .warda'
                : 'Invalid file — please choose a .warda project file',
          ),
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          s.isAr
              ? 'تم استيراد "${imported.name}" بالجودة الأصلية بنجاح ✓'
              : 'Imported "${imported.name}" at full quality ✓',
        ),
      ),
    );

    ref.read(editorProvider.notifier).openProject(imported);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  static Future<void> _rewritePaths(
    dynamic node,
    Future<String?> Function(String? path) transform,
  ) async {
    if (node is Map<String, dynamic>) {
      final keys = node.keys.toList();
      for (final k in keys) {
        final v = node[k];
        if (_imagePathKeys.contains(k) && v is String && v.isNotEmpty) {
          final next = await transform(v);
          if (next != null) {
            node[k] = next;
          }
        } else if (v is Map || v is List) {
          await _rewritePaths(v, transform);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          await _rewritePaths(item, transform);
        }
      }
    }
  }
}
