import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../data/project_repository.dart';
import '../models/project_model.dart';

final projectRepositoryProvider = Provider<ProjectRepository>((ref) {
  return ProjectRepository();
});

class ProjectsNotifier extends StateNotifier<List<ProjectModel>> {
  final ProjectRepository _repo;

  ProjectsNotifier(this._repo) : super(_repo.loadAll());

  void refresh() {
    state = _repo.loadAll();
  }

  Future<void> upsert(ProjectModel project, {bool activeInEditor = true}) async {
    await _repo.save(project, activeInEditor: activeInEditor);
    final next = [
      project,
      ...state.where((p) => p.id != project.id),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    state = next;
  }

  Future<void> hydrateFromDisk() async {
    state = await _repo.loadAllMerged();
  }

  Future<void> rename(String id, String newName) async {
    final matches = state.where((p) => p.id == id);
    if (matches.isEmpty) return;
    final target = matches.first;
    final doc = Map<String, dynamic>.from(target.documentJson)
      ..['projectName'] = newName;
    final updated = target.copyWith(
      name: newName,
      updatedAt: DateTime.now(),
      documentJson: doc,
    );
    await upsert(updated);
  }

  Future<void> duplicate(String id) async {
    final matches = state.where((p) => p.id == id);
    if (matches.isEmpty) return;
    final target = matches.first;
    final newId = const Uuid().v4();
    final newName = '${target.name} Copy';
    final doc = Map<String, dynamic>.from(target.documentJson)
      ..['projectId'] = newId
      ..['projectName'] = newName;
    final copy = target.copyWith(
      id: newId,
      name: newName,
      updatedAt: DateTime.now(),
      documentJson: doc,
    );
    await upsert(copy);
  }

  Future<void> delete(String id) async {
    await _repo.delete(id);
    state = state.where((p) => p.id != id).toList();
  }
}

final projectsProvider =
    StateNotifierProvider<ProjectsNotifier, List<ProjectModel>>((ref) {
  return ProjectsNotifier(ref.watch(projectRepositoryProvider));
});
