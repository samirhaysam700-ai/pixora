import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/project_model.dart';
import 'atomic_project_storage.dart';

/// Persists warda editor projects using BOTH Hive AND crash-safe two-phase
/// atomic JSON files on disk (`AtomicProjectStorage`).
class ProjectRepository {
  static const String boxName = 'pixora_projects';

  Box<String>? get _box => Hive.isBoxOpen(boxName) ? Hive.box<String>(boxName) : null;

  List<ProjectModel> loadAll() {
    final box = _box;
    if (box == null) return const [];
    final list = <ProjectModel>[];
    for (final raw in box.values) {
      try {
        list.add(ProjectModel.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {}
    }
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Hydrates Hive with any newer crash-recovered atomic files on disk.
  Future<List<ProjectModel>> loadAllMerged() async {
    final byId = <String, ProjectModel>{};
    for (final p in loadAll()) {
      byId[p.id] = p;
    }
    final diskList = await AtomicProjectStorage.loadAllFromDisk();
    for (final p in diskList) {
      final existing = byId[p.id];
      if (existing == null || p.updatedAt.isAfter(existing.updatedAt)) {
        byId[p.id] = p;
        await _box?.put(p.id, jsonEncode(p.toJson()));
      }
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return merged;
  }

  Future<void> save(ProjectModel project, {bool activeInEditor = true}) async {
    await AtomicProjectStorage.saveProject(
      project,
      activeInEditor: activeInEditor,
    );
    final box = _box;
    if (box != null) {
      await box.put(project.id, jsonEncode(project.toJson()));
    }
  }

  void saveSyncEmergency(ProjectModel project, {bool activeInEditor = true}) {
    AtomicProjectStorage.saveProjectSync(
      project,
      activeInEditor: activeInEditor,
    );
    final box = _box;
    if (box != null) {
      box.put(project.id, jsonEncode(project.toJson()));
    }
  }

  Future<void> delete(String id) async {
    await AtomicProjectStorage.deleteProject(id);
    final box = _box;
    if (box != null) {
      await box.delete(id);
    }
  }
}
