import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import '../models/project_model.dart';

/// Crash-safe two-phase atomic JSON storage for warda editor projects,
/// strictly isolated per user account (`guest` or `u_<uid>`), just like Canva!
///
/// Every write first flushes to a `.tmp` file, then atomically renames over
/// the destination file so sudden power loss or app kill never corrupts data.
class AtomicProjectStorage {
  AtomicProjectStorage._();

  static const String guestScope = 'guest';

  static Directory? _cachedRootDir;
  static Directory? _cachedScopeDir;
  static String _activeScope = guestScope;
  static Future<void> _writeQueue = Future<void>.value();

  static String get activeScope => _activeScope;

  static String scopeForUid(String? uid) {
    if (uid == null || uid.trim().isEmpty) return guestScope;
    return 'u_${_safeId(uid.trim())}';
  }

  /// Switches the active storage scope synchronously (e.g., on sign-in / sign-out / account switch).
  static void setActiveScope(String scope) {
    final normalized = scope.trim().isEmpty ? guestScope : _safeId(scope.trim());
    if (_activeScope == normalized && _cachedScopeDir != null) return;
    _activeScope = normalized;
    if (_cachedRootDir != null) {
      final dir = Directory('${_cachedRootDir!.path}/accounts/$_activeScope');
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      _cachedScopeDir = dir;
    } else {
      _cachedScopeDir = null;
    }
  }

  static Future<Directory> _ensureRootDir() async {
    if (_cachedRootDir != null && await _cachedRootDir!.exists()) {
      return _cachedRootDir!;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_projects');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedRootDir = dir;
    return dir;
  }

  static Future<Directory> _ensureDir([String? scopeOverride]) async {
    final scope = scopeOverride != null && scopeOverride.trim().isNotEmpty
        ? _safeId(scopeOverride.trim())
        : _activeScope;
    if (scope == _activeScope &&
        _cachedScopeDir != null &&
        await _cachedScopeDir!.exists()) {
      return _cachedScopeDir!;
    }
    final root = await _ensureRootDir();
    final dir = Directory('${root.path}/accounts/$scope');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (scope == _activeScope) {
      _cachedScopeDir = dir;
    }
    return dir;
  }

  /// Pre-warms the root & active account directory paths during app startup so
  /// synchronous emergency saves on app close have the path immediately available.
  static Future<void> initialize({String? initialScope}) async {
    await _ensureRootDir();
    if (initialScope != null) {
      setActiveScope(initialScope);
    }
    await _ensureDir();
  }

  /// Overrides the root storage directory in unit tests without needing platform channels.
  @visibleForTesting
  static void setTestRootDir(Directory? dir) {
    _cachedRootDir = dir;
    _cachedScopeDir = null;
    _activeScope = guestScope;
    _writeQueue = Future<void>.value();
  }

  /// One-time migration for legacy projects stored directly in `warda_projects/`
  /// prior to per-account isolation (moves them cleanly into `accounts/<targetScope>/`).
  static Future<void> migrateLegacyRootToScope(String targetScope) async {
    try {
      final root = await _ensureRootDir();
      final dest = await _ensureDir(targetScope);

      await for (final entity in root.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (!name.endsWith('.json')) continue;
          final target = File('${dest.path}/$name');
          if (!await target.exists()) {
            await entity.rename(target.path);
          } else {
            await entity.delete();
          }
        }
      }

      final legacyThumbs = Directory('${root.path}/thumbs');
      if (await legacyThumbs.exists()) {
        final destThumbs = Directory('${dest.path}/thumbs');
        if (!await destThumbs.exists()) {
          await destThumbs.create(recursive: true);
        }
        await for (final entity in legacyThumbs.list()) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            final target = File('${destThumbs.path}/$name');
            if (!await target.exists()) {
              await entity.rename(target.path);
            } else {
              await entity.delete();
            }
          }
        }
      }
    } catch (_) {}
  }

  static String _safeId(String id) =>
      id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Serialized two-phase atomic write: write `.tmp` -> atomic rename.
  /// [flushDisk] forces an fsync barrier (used on editor exit / emergency save).
  static Future<void> _writeAtomic(
    File target,
    String payload, {
    bool flushDisk = false,
  }) {
    _writeQueue = _writeQueue.then((_) async {
      final tmp = File('${target.path}.tmp');
      final bytes = utf8.encode(payload);
      await tmp.writeAsBytes(bytes, flush: flushDisk);
      await tmp.rename(target.path);
    }).catchError((_) {});
    return _writeQueue;
  }

  /// Synchronous two-phase atomic write used in emergency lifecycle exit hooks.
  static void _writeAtomicSync(File target, String payload) {
    try {
      final tmp = File('${target.path}.tmp');
      tmp.writeAsBytesSync(utf8.encode(payload), flush: true);
      tmp.renameSync(target.path);
    } catch (_) {}
  }

  static Future<void> saveProject(
    ProjectModel project, {
    bool activeInEditor = true,
    String? scope,
    String? preEncodedJson,
    bool? flushDisk,
  }) async {
    final dir = await _ensureDir(scope);
    final encoded = preEncodedJson ?? jsonEncode(project.toJson());
    final shouldFlush = flushDisk ?? !activeInEditor;
    final projectFile = File('${dir.path}/${_safeId(project.id)}.json');
    await _writeAtomic(projectFile, encoded, flushDisk: shouldFlush);

    if (activeInEditor) {
      // Reuse already-encoded project JSON string directly (zero duplicate jsonEncode!)
      final nowIso = DateTime.now().toIso8601String();
      final sessionPayload =
          '{"activeInEditor":true,"updatedAt":"$nowIso","project":$encoded}';
      final sessionFile = File('${dir.path}/_last_active_session.json');
      await _writeAtomic(sessionFile, sessionPayload, flushDisk: shouldFlush);
    }
  }

  /// Emergency synchronous save when Android pauses/kills the activity.
  static void saveProjectSync(
    ProjectModel project, {
    bool activeInEditor = true,
    String? preEncodedJson,
  }) {
    final dir = _cachedScopeDir;
    if (dir == null) return;
    final encoded = preEncodedJson ?? jsonEncode(project.toJson());
    _writeAtomicSync(File('${dir.path}/${_safeId(project.id)}.json'), encoded);
    final nowIso = DateTime.now().toIso8601String();
    final sessionPayload =
        '{"activeInEditor":$activeInEditor,"updatedAt":"$nowIso","project":$encoded}';
    _writeAtomicSync(
      File('${dir.path}/_last_active_session.json'),
      sessionPayload,
    );
  }

  static Future<void> deleteProject(String id, {String? scope}) async {
    final dir = await _ensureDir(scope);
    final f = File('${dir.path}/${_safeId(id)}.json');
    if (await f.exists()) {
      await f.delete();
    }
    final thumb = File('${dir.path}/thumbs/${_safeId(id)}.png');
    if (await thumb.exists()) {
      await thumb.delete();
    }
  }

  /// Atomically saves a PNG thumbnail preview for a project (`.tmp` -> rename).
  static Future<String?> saveThumbnail(
    String projectId,
    Uint8List pngBytes, {
    String? scope,
  }) async {
    try {
      final dir = await _ensureDir(scope);
      final thumbsDir = Directory('${dir.path}/thumbs');
      if (!await thumbsDir.exists()) {
        await thumbsDir.create(recursive: true);
      }
      final target = File('${thumbsDir.path}/${_safeId(projectId)}.png');
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(pngBytes, flush: true);
      await tmp.rename(target.path);
      return target.path;
    } catch (_) {
      return null;
    }
  }

  /// Copies a project's thumbnail file from [fromScope] (or [existingThumbPath])
  /// into [targetScope]'s `thumbs/` directory using an atomic `.tmp` -> rename.
  /// Returns the new destination path on success, or falls back safely if absent.
  static Future<String?> copyThumbnailToScope({
    required String projectId,
    required String? existingThumbPath,
    required String fromScope,
    required String targetScope,
  }) async {
    try {
      final fromDir = await _ensureDir(fromScope);
      final targetDir = await _ensureDir(targetScope);
      final safe = _safeId(projectId);

      File? source;
      if (existingThumbPath != null && existingThumbPath.trim().isNotEmpty) {
        final candidate = File(existingThumbPath);
        if (await candidate.exists()) {
          source = candidate;
        }
      }
      if (source == null) {
        final fallback = File('${fromDir.path}/thumbs/$safe.png');
        if (await fallback.exists()) {
          source = fallback;
        }
      }
      if (source == null) {
        // Avoid leaving a dangling pointer inside the deleted guest directory
        if (existingThumbPath != null &&
            existingThumbPath.startsWith(fromDir.path)) {
          return null;
        }
        return existingThumbPath;
      }

      final thumbsDir = Directory('${targetDir.path}/thumbs');
      if (!await thumbsDir.exists()) {
        await thumbsDir.create(recursive: true);
      }
      final dest = File('${thumbsDir.path}/$safe.png');
      if (source.path == dest.path) return dest.path;

      final bytes = await source.readAsBytes();
      final tmp = File('${dest.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(dest.path);
      return dest.path;
    } catch (_) {
      return existingThumbPath;
    }
  }

  /// Deletes `_last_active_session.json` for [scope] (used after guest migration).
  static Future<void> clearLastSession({String? scope}) async {
    try {
      final dir = await _ensureDir(scope);
      final f = File('${dir.path}/_last_active_session.json');
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// Loads all atomically saved projects from the active (or specified) account scope.
  static Future<List<ProjectModel>> loadAllFromDisk({String? scope}) async {
    try {
      final dir = await _ensureDir(scope);
      final list = <ProjectModel>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith('.json') || name.startsWith('_')) continue;
        try {
          final raw = await entity.readAsString();
          list.add(
            ProjectModel.fromJson(jsonDecode(raw) as Map<String, dynamic>),
          );
        } catch (_) {}
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Concatenated raw text of EVERY saved project / session file across ALL
  /// accounts on disk (so image cleanup never deletes assets used by another account).
  static Future<String> readAllRawText() async {
    // Throws on any read error so callers never act on incomplete data.
    final buf = StringBuffer();
    final root = await _ensureRootDir();
    await for (final entity in root.list(recursive: true)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.contains('.json')) continue;
      buf.writeln(await entity.readAsString());
    }
    return buf.toString();
  }

  /// Reads the last saved session for the active account scope.
  static Future<({ProjectModel project, bool activeInEditor})?>
      loadLastSession({String? scope}) async {
    try {
      final dir = await _ensureDir(scope);
      final f = File('${dir.path}/_last_active_session.json');
      if (!await f.exists()) return null;
      final raw = await f.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final projMap = map['project'] as Map<String, dynamic>?;
      if (projMap == null) return null;
      return (
        project: ProjectModel.fromJson(projMap),
        activeInEditor: (map['activeInEditor'] as bool?) ?? false,
      );
    } catch (_) {
      return null;
    }
  }
}
