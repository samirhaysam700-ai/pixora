import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/services/account_data_cloud_sync.dart';
import '../../projects/data/atomic_project_storage.dart';
import '../../projects/data/project_repository.dart';
import '../models/pixora_filter.dart';

class CustomFiltersNotifier extends StateNotifier<List<PixoraFilter>> {
  static const _boxName = 'pixora_custom_filters';
  final Ref _ref;
  String _scope;

  CustomFiltersNotifier(this._ref)
      : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const []) {
    state = _load(_scope);
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          final nextScope = AtomicProjectStorage.scopeForUid(nextUid);
          _scope = nextScope;
          if (nextUid != null) {
            ProjectRepository.migrateGuestBoxKeysToScope(_boxName, nextScope)
                .then((_) {
              if (mounted && _scope == nextScope) {
                state = _load(nextScope);
              }
            });
          }
          state = _load(nextScope);
        }
      },
    );
  }

  static List<PixoraFilter> _load(String scope) {
    if (!Hive.isBoxOpen(_boxName)) return const [];
    final box = Hive.box<String>(_boxName);
    final prefix = '$scope::';
    final items = <PixoraFilter>[];
    for (final key in box.keys) {
      if (key is! String || !key.startsWith(prefix)) continue;
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        items.add(
          PixoraFilter.fromJson(jsonDecode(raw) as Map<String, dynamic>),
        );
      } catch (_) {}
    }
    return items;
  }

  PixoraFilter saveCustom({
    required String name,
    required List<double> matrix,
    double grain = 0.0,
    double vignette = 0.0,
  }) {
    final filter = PixoraFilter(
      id: 'custom_${const Uuid().v4().substring(0, 8)}',
      name: name.trim().isEmpty ? 'My Preset' : name.trim(),
      category: FilterCategory.custom,
      matrix: matrix,
      defaultGrain: grain,
      defaultVignette: vignette,
      isCustom: true,
    );
    state = [filter, ...state];
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box<String>(_boxName)
          .put('$_scope::${filter.id}', jsonEncode(filter.toJson()));
    }
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
    return filter;
  }

  void deleteCustom(String id) {
    state = state.where((f) => f.id != id).toList();
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box<String>(_boxName).delete('$_scope::$id');
    }
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> mergeFromCloud(
    List<PixoraFilter> cloudFilters, {
    required String expectedScope,
  }) async {
    if (cloudFilters.isEmpty || _scope != expectedScope) return;
    final existingIds = {for (final f in state) f.id};
    final added = <PixoraFilter>[];
    final box = Hive.isBoxOpen(_boxName) ? Hive.box<String>(_boxName) : null;
    for (final cf in cloudFilters) {
      if (existingIds.contains(cf.id)) continue;
      await box?.put('$expectedScope::${cf.id}', jsonEncode(cf.toJson()));
      added.add(cf);
      existingIds.add(cf.id);
    }
    if (added.isNotEmpty && mounted && _scope == expectedScope) {
      state = [...added, ...state];
    }
  }
}

final customFiltersProvider =
    StateNotifierProvider<CustomFiltersNotifier, List<PixoraFilter>>((ref) {
  return CustomFiltersNotifier(ref);
});
