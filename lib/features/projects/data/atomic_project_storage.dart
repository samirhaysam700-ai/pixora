import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import '../models/project_model.dart';

/// Crash-safe two-phase atomic JSON storage for warda editor projects.
/// Every write first flushes to a `.tmp` file, then atomically renames over
/// the destination file so sudden power loss or app kill never corrupts data.
class AtomicProjectStorage {
  AtomicProjectStorage._();

  static Directory? _cachedDir;
  static Future<void> _writeQueue = Future<void>.value();

  static Future<Directory> _ensureDir() async {
    if (_cachedDir != null && await _cachedDir!.exists()) {
      return _cachedDir!;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_projects');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  /// Pre-warms the storage directory path during app startup so synchronous
  /// emergency saves on app close have the path immediately available.
  static Future<void> initialize() async {
    await _ensureDir();
  }

  static String _safeId(String id) =>
      id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Serialized two-phase atomic write: write+flush `.tmp` -> atomic rename.
  static Future<void> _writeAtomic(File target, String payload) {
    _writeQueue = _writeQueue.then((_) async {
      final tmp = File('${target.path}.tmp');
      final bytes = utf8.encode(payload);
      await tmp.writeAsBytes(bytes, flush: true);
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
  }) async {
    final dir = await _ensureDir();
    final encoded = jsonEncode(project.toJson());
    final projectFile = File('${dir.path}/${_safeId(project.id)}.json');
    await _writeAtomic(projectFile, encoded);

    final sessionPayload = jsonEncode({
      'activeInEditor': activeInEditor,
      'updatedAt': DateTime.now().toIso8601String(),
      'project': project.toJson(),
    });
    final sessionFile = File('${dir.path}/_last_active_session.json');
    await _writeAtomic(sessionFile, sessionPayload);
  }

  /// Emergency synchronous save when Android pauses/kills the activity.
  static void saveProjectSync(
    ProjectModel project, {
    bool activeInEditor = true,
  }) {
    final dir = _cachedDir;
    if (dir == null) return;
    final encoded = jsonEncode(project.toJson());
    _writeAtomicSync(File('${dir.path}/${_safeId(project.id)}.json'), encoded);
    final sessionPayload = jsonEncode({
      'activeInEditor': activeInEditor,
      'updatedAt': DateTime.now().toIso8601String(),
      'project': project.toJson(),
    });
    _writeAtomicSync(
      File('${dir.path}/_last_active_session.json'),
      sessionPayload,
    );
  }

  static Future<void> deleteProject(String id) async {
    final dir = await _ensureDir();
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
  static Future<String?> saveThumbnail(String projectId, Uint8List pngBytes) async {
    try {
      final dir = await _ensureDir();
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

  /// Loads all atomically saved projects from disk (ignoring `.tmp` leftovers).
  static Future<List<ProjectModel>> loadAllFromDisk() async {
    try {
      final dir = await _ensureDir();
      final list = <ProjectModel>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith('.json') || name.startsWith('_')) continue;
        try {
          final raw = await entity.readAsString();
          list.add(ProjectModel.fromJson(jsonDecode(raw) as Map<String, dynamic>));
        } catch (_) {}
      }
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Concatenated raw text of every saved project / session file on disk
  /// (used to know which local image files are still referenced by designs).
  static Future<String> readAllRawText() async {
    // Throws on any read error so callers never act on incomplete data.
    final buf = StringBuffer();
    final dir = await _ensureDir();
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.contains('.json')) continue;
      buf.writeln(await entity.readAsString());
    }
    return buf.toString();
  }

  /// Reads the last saved session for automatic state recovery on app launch.
  static Future<({ProjectModel project, bool activeInEditor})?>
      loadLastSession() async {
    try {
      final dir = await _ensureDir();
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
