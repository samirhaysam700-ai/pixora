import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/project_model.dart';
import 'atomic_project_storage.dart';

/// Persists warda editor projects using BOTH Hive AND crash-safe two-phase
/// atomic JSON files on disk (`AtomicProjectStorage`), strictly isolated per account!
class ProjectRepository {
  static const String boxName = 'pixora_projects';
  static const String _migrationFlagKey = 'legacy_projects_migrated_v1';

  static Future<int>? _inFlightGuestMigration;
  static String? _inFlightGuestTargetScope;

  Box<String>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.box<String>(boxName) : null;

  String get activeScope => AtomicProjectStorage.activeScope;

  String _scopedKey(String scope, String id) => '$scope::$id';

  void setActiveScope(String scope) {
    AtomicProjectStorage.setActiveScope(scope);
  }

  /// One-time migration moving pre-v2.33 un-scoped Hive & disk projects into
  /// [targetScope] so existing users keep all their work while new accounts start clean.
  static Future<void> migrateLegacyIfNeeded(String targetScope) async {
    try {
      final settings =
          Hive.isBoxOpen('pixora_settings') ? Hive.box('pixora_settings') : null;
      if (settings != null && settings.get(_migrationFlagKey) == true) {
        return;
      }

      for (final migrateBoxName in const [
        boxName,
        'pixora_custom_filters',
        'warda_custom_assets',
      ]) {
        if (!Hive.isBoxOpen(migrateBoxName)) continue;
        final box = Hive.box<String>(migrateBoxName);
        final legacyKeys = box.keys
            .whereType<String>()
            .where((k) => !k.contains('::'))
            .toList();
        for (final k in legacyKeys) {
          final raw = box.get(k);
          if (raw != null) {
            final nextKey = '$targetScope::$k';
            if (!box.containsKey(nextKey)) {
              await box.put(nextKey, raw);
            }
          }
          await box.delete(k);
        }
      }

      await AtomicProjectStorage.migrateLegacyRootToScope(targetScope);
      await settings?.put(_migrationFlagKey, true);
    } catch (_) {}
  }

  /// Moves any `guest::<key>` entries in a scoped Hive box (e.g. custom filters
  /// or custom assets/favorites/templates) into `[targetScope]::<key>` without
  /// overwriting existing account entries, then deletes the migrated guest keys.
  static Future<int> migrateGuestBoxKeysToScope(
    String targetBoxName,
    String targetScope,
  ) async {
    if (targetScope == AtomicProjectStorage.guestScope) return 0;
    if (!Hive.isBoxOpen(targetBoxName)) return 0;
    final box = Hive.box<String>(targetBoxName);
    const guestPrefix = '${AtomicProjectStorage.guestScope}::';
    final guestKeys = box.keys
        .whereType<String>()
        .where((k) => k.startsWith(guestPrefix))
        .toList();
    int moved = 0;
    for (final k in guestKeys) {
      final raw = box.get(k);
      final suffix = k.substring(guestPrefix.length);
      final nextKey = '$targetScope::$suffix';
      if (raw != null && !box.containsKey(nextKey)) {
        await box.put(nextKey, raw);
        moved++;
      }
      await box.delete(k);
    }
    return moved;
  }

  /// Crash-safe, single-flight migration of all guest designs (created while signed
  /// out on this device) into the newly signed-in account's isolated [targetScope].
  ///
  /// Guarantees:
  /// - Zero designs lost: every guest project (Hive + atomic disk + last session)
  ///   and its thumbnail are saved atomically into [targetScope] BEFORE removing
  ///   the guest copy.
  /// - Strict per-account isolation: once moved to [targetScope], `guest` is empty
  ///   so signing out hides the account's projects and signing into another account
  ///   never leaks the first account's designs.
  /// - Race-free: concurrent callers (e.g. ProjectsNotifier + CloudSyncNotifier)
  ///   await the exact same in-flight migration future.
  Future<int> migrateGuestProjectsToScope(String targetScope) async {
    if (targetScope.trim().isEmpty ||
        targetScope == AtomicProjectStorage.guestScope) {
      return 0;
    }

    final existingFlight = _inFlightGuestMigration;
    if (existingFlight != null) {
      if (_inFlightGuestTargetScope == targetScope) {
        return existingFlight;
      }
      try {
        await existingFlight;
      } catch (_) {}
    }

    final future = _runGuestMigration(targetScope);
    _inFlightGuestMigration = future;
    _inFlightGuestTargetScope = targetScope;
    try {
      return await future;
    } finally {
      if (identical(_inFlightGuestMigration, future)) {
        _inFlightGuestMigration = null;
        _inFlightGuestTargetScope = null;
      }
    }
  }

  Future<int> _runGuestMigration(String targetScope) async {
    const guest = AtomicProjectStorage.guestScope;

    // Also carry over any guest custom filters & custom assets/favorites/templates
    await migrateGuestBoxKeysToScope('pixora_custom_filters', targetScope);
    await migrateGuestBoxKeysToScope('warda_custom_assets', targetScope);

    // Gather EVERY guest project from Hive, atomic disk JSONs, and crash-recovery session
    final guestById = <String, ProjectModel>{};
    for (final p in await loadAllMerged(scope: guest)) {
      guestById[p.id] = p;
    }
    final lastSession =
        await AtomicProjectStorage.loadLastSession(scope: guest);
    if (lastSession != null) {
      final sp = lastSession.project;
      final existing = guestById[sp.id];
      if (existing == null || sp.updatedAt.isAfter(existing.updatedAt)) {
        guestById[sp.id] = sp;
      }
    }

    if (guestById.isEmpty) {
      await AtomicProjectStorage.clearLastSession(scope: guest);
      return 0;
    }

    final targetById = <String, ProjectModel>{
      for (final p in await loadAllMerged(scope: targetScope)) p.id: p,
    };

    int migratedCount = 0;
    bool allSucceeded = true;

    for (final guestProj in guestById.values) {
      try {
        final existingTarget = targetById[guestProj.id];
        final shouldWriteToTarget = existingTarget == null ||
            guestProj.updatedAt.isAfter(existingTarget.updatedAt);

        if (shouldWriteToTarget) {
          final copiedThumb = await AtomicProjectStorage.copyThumbnailToScope(
            projectId: guestProj.id,
            existingThumbPath: guestProj.thumbnailPath,
            fromScope: guest,
            targetScope: targetScope,
          );
          final migratedProject = copiedThumb == guestProj.thumbnailPath
              ? guestProj
              : ProjectModel(
                  id: guestProj.id,
                  name: guestProj.name,
                  updatedAt: guestProj.updatedAt,
                  canvasWidth: guestProj.canvasWidth,
                  canvasHeight: guestProj.canvasHeight,
                  accentColor: guestProj.accentColor,
                  thumbnailPath: copiedThumb,
                  documentJson: guestProj.documentJson,
                );

          // Persist atomically (with fsync flush) into targetScope BEFORE removing guest copy!
          await save(
            migratedProject,
            activeInEditor: false,
            scope: targetScope,
          );
          migratedCount++;
        }

        // Safe to remove guest copy now that targetScope holds the latest version
        await delete(guestProj.id, scope: guest);
      } catch (_) {
        // Never delete guest project if saving to targetScope failed!
        allSucceeded = false;
      }
    }

    if (allSucceeded) {
      await AtomicProjectStorage.clearLastSession(scope: guest);
    }

    return migratedCount;
  }

  List<ProjectModel> loadAll({String? scope}) {
    final box = _box;
    if (box == null) return const [];
    final sc = scope ?? activeScope;
    final prefix = '$sc::';
    final list = <ProjectModel>[];
    for (final key in box.keys) {
      if (key is! String || !key.startsWith(prefix)) continue;
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        list.add(ProjectModel.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {}
    }
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Hydrates Hive with any newer crash-recovered atomic files on disk for [scope].
  Future<List<ProjectModel>> loadAllMerged({String? scope}) async {
    final sc = scope ?? activeScope;
    final byId = <String, ProjectModel>{};
    for (final p in loadAll(scope: sc)) {
      byId[p.id] = p;
    }
    final diskList = await AtomicProjectStorage.loadAllFromDisk(scope: sc);
    for (final p in diskList) {
      final existing = byId[p.id];
      if (existing == null || p.updatedAt.isAfter(existing.updatedAt)) {
        byId[p.id] = p;
        await _box?.put(_scopedKey(sc, p.id), jsonEncode(p.toJson()));
      }
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return merged;
  }

  Future<void> save(
    ProjectModel project, {
    bool activeInEditor = true,
    String? scope,
  }) async {
    final sc = scope ?? activeScope;
    // Encode project JSON ONCE and reuse across atomic disk write + session + Hive!
    final encoded = jsonEncode(project.toJson());
    await AtomicProjectStorage.saveProject(
      project,
      activeInEditor: activeInEditor,
      scope: sc,
      preEncodedJson: encoded,
      flushDisk: !activeInEditor,
    );
    final box = _box;
    if (box != null) {
      await box.put(_scopedKey(sc, project.id), encoded);
    }
  }

  void saveSyncEmergency(ProjectModel project, {bool activeInEditor = true}) {
    final sc = activeScope;
    final encoded = jsonEncode(project.toJson());
    AtomicProjectStorage.saveProjectSync(
      project,
      activeInEditor: activeInEditor,
      preEncodedJson: encoded,
    );
    final box = _box;
    if (box != null) {
      box.put(_scopedKey(sc, project.id), encoded);
    }
  }

  Future<void> delete(String id, {String? scope}) async {
    final sc = scope ?? activeScope;
    await AtomicProjectStorage.deleteProject(id, scope: sc);
    final box = _box;
    if (box != null) {
      await box.delete(_scopedKey(sc, id));
    }
  }
}
