import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../data/project_repository.dart';
import '../models/project_model.dart';
import '../services/cloud_sync_service.dart';

final projectRepositoryProvider = Provider<ProjectRepository>((ref) {
  return ProjectRepository();
});

class ProjectsNotifier extends StateNotifier<List<ProjectModel>> {
  final ProjectRepository _repo;
  final Ref _ref;

  ProjectsNotifier(this._repo, this._ref) : super(_repo.loadAll());

  void refresh() {
    state = _repo.loadAll();
  }

  Future<void> upsert(
    ProjectModel project, {
    bool activeInEditor = true,
    bool syncToCloud = true,
  }) async {
    await _repo.save(project, activeInEditor: activeInEditor);
    final next = [
      project,
      ...state.where((p) => p.id != project.id),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    state = next;
    if (syncToCloud) {
      _ref.read(cloudSyncProvider.notifier).scheduleProjectUpload(project);
    }
  }

  Future<void> hydrateFromDisk() async {
    state = await _repo.loadAllMerged();
  }

  /// Merges projects pulled from Firebase into local storage without looping uploads.
  Future<void> mergeFromCloud(List<ProjectModel> cloudProjects) async {
    if (cloudProjects.isEmpty) return;
    final byId = {for (final p in state) p.id: p};
    for (final cp in cloudProjects) {
      final existing = byId[cp.id];
      if (existing == null ||
          cp.updatedAt.isAfter(existing.updatedAt) ||
          (existing.thumbnailPath == null && cp.thumbnailPath != null)) {
        await _repo.save(cp, activeInEditor: false);
        byId[cp.id] = cp;
      }
    }
    state = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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
    _ref.read(cloudSyncProvider.notifier).deleteProjectInCloud(id);
  }
}

final projectsProvider =
    StateNotifierProvider<ProjectsNotifier, List<ProjectModel>>((ref) {
  return ProjectsNotifier(ref.watch(projectRepositoryProvider), ref);
});
