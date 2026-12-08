import 'dart:convert';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/project_model.dart';

/// Persists Pixora projects as editable JSON strings inside Hive.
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

  Future<void> save(ProjectModel project) async {
    final box = _box;
    if (box == null) return;
    await box.put(project.id, jsonEncode(project.toJson()));
  }

  Future<void> delete(String id) async {
    final box = _box;
    if (box == null) return;
    await box.delete(id);
  }
}
