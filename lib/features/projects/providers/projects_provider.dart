import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/atomic_project_storage.dart';
import '../data/project_repository.dart';
import '../models/project_model.dart';
import '../services/cloud_sync_service.dart';

final projectRepositoryProvider = Provider<ProjectRepository>((ref) {
  return ProjectRepository();
});

class ProjectsNotifier extends StateNotifier<List<ProjectModel>> {
  final ProjectRepository _repo;
  final Ref _ref;
  String _currentScope;

  ProjectsNotifier(this._repo, this._ref)
      : _currentScope = AtomicProjectStorage.scopeForUid(
          _ref.read(authProvider).uid,
        ),
        super(const []) {
    _repo.setActiveScope(_currentScope);
    state = _repo.loadAll(scope: _currentScope);

    // Canva-style strict per-account workspace switching:
    // - Sign out -> immediately hide signed-in account's projects & switch to guest workspace
    // - Sign in / switch account -> immediately load ONLY the new account's isolated workspace
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          ensureAccountScope(nextUid);
        }
      },
    );
  }

  String get currentScope => _currentScope;

  /// Switches the active workspace scope immediately if [uid] differs from current scope.
  /// - Signing into an account (`uid != null`) automatically migrates any guest
  ///   designs created while signed out into the account so nothing is ever lost
  ///   or erased, and `CloudSyncNotifier.syncAllNow()` uploads them right away.
  /// - Signing out / switching between accounts strictly clears the previous
  ///   signed-in account's projects from memory (Canva-style account isolation).
  Future<int> ensureAccountScope(String? uid) async {
    final targetScope = AtomicProjectStorage.scopeForUid(uid);
    final prevScope = _currentScope;
    if (prevScope != targetScope) {
      _currentScope = targetScope;
      _repo.setActiveScope(targetScope);
      // Immediately clear previous signed-in account's projects (strict isolation),
      // while keeping guest projects smoothly visible as they migrate into the account.
      if (prevScope != AtomicProjectStorage.guestScope) {
        state = _repo.loadAll(scope: targetScope);
      }
    }

    int migratedCount = 0;
    if (uid != null && targetScope != AtomicProjectStorage.guestScope) {
      migratedCount = await _repo.migrateGuestProjectsToScope(targetScope);
      if (!mounted || _currentScope != targetScope) return migratedCount;
    }

    final merged = await _repo.loadAllMerged(scope: targetScope);
    if (mounted && _currentScope == targetScope) {
      state = merged;
    }
    return migratedCount;
  }

  void refresh() {
    state = _repo.loadAll(scope: _currentScope);
  }

  Future<void> upsert(
    ProjectModel project, {
    bool activeInEditor = true,
    bool syncToCloud = true,
    bool immediateCloudSync = false,
  }) async {
    final scope = _currentScope;
    await _repo.save(
      project,
      activeInEditor: activeInEditor,
      scope: scope,
    );
    if (!mounted || _currentScope != scope) return;
    final next = [
      project,
      ...state.where((p) => p.id != project.id),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    state = next;
    if (syncToCloud) {
      _ref.read(cloudSyncProvider.notifier).scheduleProjectUpload(
            project,
            immediate: immediateCloudSync || !activeInEditor,
          );
    }
  }

  Future<void> hydrateFromDisk() async {
    final scope = _currentScope;
    final merged = await _repo.loadAllMerged(scope: scope);
    if (mounted && _currentScope == scope) {
      state = merged;
    }
  }

  /// Merges projects pulled from Firebase into [expectedUid]'s local storage
  /// without looping uploads and ignoring stale responses after an account switch.
  Future<void> mergeFromCloud(
    List<ProjectModel> cloudProjects, {
    required String expectedUid,
  }) async {
    final targetScope = AtomicProjectStorage.scopeForUid(expectedUid);
    if (cloudProjects.isEmpty || _currentScope != targetScope) return;
    final byId = {for (final p in state) p.id: p};
    for (final cp in cloudProjects) {
      if (_currentScope != targetScope) return;
      final existing = byId[cp.id];
      if (existing == null ||
          cp.updatedAt.isAfter(existing.updatedAt) ||
          (existing.thumbnailPath == null && cp.thumbnailPath != null)) {
        await _repo.save(cp, activeInEditor: false, scope: targetScope);
        byId[cp.id] = cp;
      }
    }
    if (mounted && _currentScope == targetScope) {
      state = byId.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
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
    await upsert(updated, activeInEditor: false, immediateCloudSync: true);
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
    await upsert(copy, activeInEditor: false, immediateCloudSync: true);
  }

  Future<void> delete(String id) async {
    final scope = _currentScope;
    await _repo.delete(id, scope: scope);
    if (!mounted || _currentScope != scope) return;
    state = state.where((p) => p.id != id).toList();
    _ref.read(cloudSyncProvider.notifier).deleteProjectInCloud(id);
  }
}

final projectsProvider =
    StateNotifierProvider<ProjectsNotifier, List<ProjectModel>>((ref) {
  return ProjectsNotifier(ref.watch(projectRepositoryProvider), ref);
});
