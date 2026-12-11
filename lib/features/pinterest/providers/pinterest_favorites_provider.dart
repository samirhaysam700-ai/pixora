import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../auth/providers/auth_provider.dart';
import '../../auth/services/account_data_cloud_sync.dart';
import '../../projects/data/atomic_project_storage.dart';
import '../models/pinterest_pin.dart';
import '../services/picsart_service.dart';
import '../services/pinterest_service.dart';
import '../services/pixabay_service.dart';

/// Supported built-in online asset search sources.
enum MediaSearchSource { pinterest, picsart, pixabay }

/// Result returned when toggling a Favorite item.
class FavoriteToggleResult {
  final bool isFavorite;
  final bool savedOffline;

  const FavoriteToggleResult({
    required this.isFavorite,
    required this.savedOffline,
  });
}

class PinterestFavoritesNotifier extends StateNotifier<List<PinterestPin>> {
  final MediaSearchSource source;
  final Ref _ref;
  String _scope;

  PinterestFavoritesNotifier(
    this._ref, {
    this.source = MediaSearchSource.pinterest,
  })  : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const []) {
    _load();
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          _scope = AtomicProjectStorage.scopeForUid(nextUid);
          state = const [];
          _load();
        }
      },
    );
  }

  String _scopedKey(String id) => '$_scope::$id';

  String get _boxName => switch (source) {
        MediaSearchSource.picsart => 'warda_picsart_favorites',
        MediaSearchSource.pixabay => 'warda_pixabay_favorites',
        MediaSearchSource.pinterest => 'warda_pin_favorites',
      };

  Future<String> _downloadOffline(PinterestPin pin) => switch (source) {
        MediaSearchSource.picsart =>
          PicsartService.downloadFavoriteOffline(pin),
        MediaSearchSource.pixabay =>
          PixabayService.downloadFavoriteOffline(pin),
        MediaSearchSource.pinterest =>
          PinterestService.downloadFavoriteOffline(pin),
      };

  Future<void> _deleteOffline(String? localPath) => switch (source) {
        MediaSearchSource.picsart =>
          PicsartService.deleteFavoriteOfflineFile(localPath),
        MediaSearchSource.pixabay =>
          PixabayService.deleteFavoriteOfflineFile(localPath),
        MediaSearchSource.pinterest =>
          PinterestService.deleteFavoriteOfflineFile(localPath),
      };

  Future<Box<String>> _openBox() async {
    if (Hive.isBoxOpen(_boxName)) return Hive.box<String>(_boxName);
    return Hive.openBox<String>(_boxName);
  }

  Future<void> _load() async {
    final loadScope = _scope;
    try {
      final box = await _openBox();
      // One-time safe migration of pre-v2.33 un-scoped favorite keys into initial scope
      final legacyKeys = box.keys
          .whereType<String>()
          .where((k) => !k.contains('::'))
          .toList();
      if (legacyKeys.isNotEmpty) {
        for (final k in legacyKeys) {
          final raw = box.get(k);
          if (raw != null) {
            final nextKey = '$loadScope::$k';
            if (!box.containsKey(nextKey)) {
              await box.put(nextKey, raw);
            }
          }
          await box.delete(k);
        }
      }

      final prefix = '$loadScope::';
      final items = <PinterestPin>[];
      for (final key in box.keys) {
        if (key is! String || !key.startsWith(prefix)) continue;
        final raw = box.get(key);
        if (raw == null) continue;
        try {
          items.add(
            PinterestPin.fromJson(jsonDecode(raw) as Map<String, dynamic>),
          );
        } catch (_) {}
      }
      if (!mounted || _scope != loadScope) return;
      state = items.reversed.toList();
      // Lazy data-saving mode: do NOT eagerly download all favorites on startup!
      // Full-res files download once on demand when the user actually taps/uses a favorite.
    } catch (_) {}
  }

  /// Automatically caches any existing favorite whose local file is missing.
  Future<void> _backfillOfflineCopies() async {
    final activeScope = _scope;
    final missing = state.where((p) => !p.hasOfflineFile).toList();
    if (missing.isEmpty) return;
    final box = await _openBox();
    for (final pin in missing) {
      if (!mounted || _scope != activeScope) return;
      if (!state.any((p) => p.id == pin.id)) continue;
      try {
        final localPath = await _downloadOffline(pin);
        if (!mounted || _scope != activeScope || !state.any((p) => p.id == pin.id)) {
          await _deleteOffline(localPath);
          continue;
        }
        final updated = pin.copyWith(localPath: localPath);
        await box.put('$activeScope::${updated.id}', jsonEncode(updated.toJson()));
        state = [
          for (final item in state) item.id == updated.id ? updated : item,
        ];
      } catch (_) {
        // Offline right now — will retry automatically next time app loads.
      }
    }
  }

  bool isFavorite(String pinId) => state.any((p) => p.id == pinId);

  PinterestPin? findById(String pinId) {
    for (final p in state) {
      if (p.id == pinId) return p;
    }
    return null;
  }

  Future<FavoriteToggleResult> toggle(PinterestPin pin) async {
    final activeScope = _scope;
    final box = await _openBox();
    final existing = findById(pin.id);
    if (existing != null) {
      await box.delete(_scopedKey(pin.id));
      state = state.where((p) => p.id != pin.id).toList();
      // Free phone storage safely (never touches designs' local files).
      await _deleteOffline(existing.localPath);
      AccountDataCloudSync.scheduleWorkspaceSync(_ref);
      return const FavoriteToggleResult(isFavorite: false, savedOffline: false);
    } else {
      // 1. Optimistically add immediately so the heart turns red with 0ms lag!
      await box.put('$activeScope::${pin.id}', jsonEncode(pin.toJson()));
      state = [pin, ...state];
      AccountDataCloudSync.scheduleWorkspaceSync(_ref);

      // 2. Permanently download & save the high-res image on phone storage for offline use!
      try {
        final localPath = await _downloadOffline(pin);
        // Make sure user didn't unfavorite or switch accounts while downloading
        if (!mounted || _scope != activeScope || !state.any((p) => p.id == pin.id)) {
          await _deleteOffline(localPath);
          return const FavoriteToggleResult(
            isFavorite: false,
            savedOffline: false,
          );
        }
        final savedPin = pin.copyWith(localPath: localPath);
        await box.put('$activeScope::${savedPin.id}', jsonEncode(savedPin.toJson()));
        state = [
          for (final item in state) item.id == savedPin.id ? savedPin : item,
        ];
        return const FavoriteToggleResult(isFavorite: true, savedOffline: true);
      } catch (_) {
        return FavoriteToggleResult(
          isFavorite: true,
          savedOffline: pin.hasOfflineFile,
        );
      }
    }
  }

  /// Lets the user manually trigger offline sync for any pending favorites once back online.
  Future<void> syncAllOffline() => _backfillOfflineCopies();

  /// Merges favorites pulled from Firebase for [expectedScope] and caches them offline.
  Future<void> mergeFromCloud(
    List<PinterestPin> cloudPins, {
    required String expectedScope,
  }) async {
    if (cloudPins.isEmpty || _scope != expectedScope) return;
    final box = await _openBox();
    final existingById = {for (final p in state) p.id: p};
    bool changed = false;
    final merged = <PinterestPin>[...state];

    for (final cp in cloudPins) {
      if (_scope != expectedScope) return;
      if (!existingById.containsKey(cp.id)) {
        final clean = cp.copyWith(clearLocalPath: true);
        await box.put('$expectedScope::${clean.id}', jsonEncode(clean.toJson()));
        merged.add(clean);
        existingById[clean.id] = clean;
        changed = true;
      }
    }
    if (changed && mounted && _scope == expectedScope) {
      state = merged;
      // Lazy data-saving mode: display thumbnails immediately; download full-res only when tapped/used!
    }
  }

  /// Saves a locally-downloaded file path onto an existing favorite so future uses are instant & offline.
  Future<void> cacheLocalPath(String pinId, String localPath) async {
    final activeScope = _scope;
    final idx = state.indexWhere((p) => p.id == pinId);
    if (idx < 0) return;
    final updated = state[idx].copyWith(localPath: localPath);
    final box = await _openBox();
    await box.put('$activeScope::${updated.id}', jsonEncode(updated.toJson()));
    if (mounted && _scope == activeScope) {
      state = [
        for (final item in state) item.id == updated.id ? updated : item,
      ];
    }
  }
}

final pinterestFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(ref, source: MediaSearchSource.pinterest),
);

final picsartFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(ref, source: MediaSearchSource.picsart),
);

final pixabayFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(ref, source: MediaSearchSource.pixabay),
);

/// Hive-backed history (links only, no offline files) of items the user
/// inserted into a design or saved to gallery (most recent first, up to 80 items).
/// Strictly isolated per account and synced to Firebase!
class PinterestUsedHistoryNotifier extends StateNotifier<List<PinterestPin>> {
  final MediaSearchSource source;
  final Ref _ref;
  String _scope;
  static const String _listKey = 'used_pins_json';
  static const int _maxItems = 80;

  PinterestUsedHistoryNotifier(
    this._ref, {
    this.source = MediaSearchSource.pinterest,
  })  : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const []) {
    _load();
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          _scope = AtomicProjectStorage.scopeForUid(nextUid);
          state = const [];
          _load();
        }
      },
    );
  }

  String get _boxName => switch (source) {
        MediaSearchSource.picsart => 'warda_picsart_used_history',
        MediaSearchSource.pixabay => 'warda_pixabay_used_history',
        MediaSearchSource.pinterest => 'warda_pin_used_history',
      };

  String _scopedListKey(String sc) => '$sc::$_listKey';

  Future<Box<String>> _openBox() async {
    if (Hive.isBoxOpen(_boxName)) return Hive.box<String>(_boxName);
    return Hive.openBox<String>(_boxName);
  }

  Future<void> _load() async {
    final loadScope = _scope;
    try {
      final box = await _openBox();
      if (box.containsKey(_listKey)) {
        final legacy = box.get(_listKey);
        final scopedK = _scopedListKey(loadScope);
        if (legacy != null && !box.containsKey(scopedK)) {
          await box.put(scopedK, legacy);
        }
        await box.delete(_listKey);
      }
      final raw = box.get(_scopedListKey(loadScope));
      if (!mounted || _scope != loadScope) return;
      if (raw == null || raw.isEmpty) {
        state = const [];
        return;
      }
      final list = jsonDecode(raw) as List<dynamic>;
      state = list
          .whereType<Map<String, dynamic>>()
          .map(PinterestPin.fromJson)
          .map((p) => p.copyWith(clearLocalPath: true))
          .toList();
    } catch (_) {}
  }

  Future<void> _persist(List<PinterestPin> items, String scope) async {
    try {
      final box = await _openBox();
      await box.put(
        _scopedListKey(scope),
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Records a used item as a lightweight history entry (links only).
  Future<void> recordUsed(PinterestPin pin) async {
    final sc = _scope;
    final storedPin = pin.copyWith(clearLocalPath: true);
    final next = [
      storedPin,
      ...state.where((p) => p.id != storedPin.id),
    ].take(_maxItems).toList();
    state = next;
    await _persist(next, sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> remove(String pinId) async {
    final sc = _scope;
    final next = state.where((p) => p.id != pinId).toList();
    state = next;
    await _persist(next, sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> clearAll() async {
    final sc = _scope;
    state = const [];
    await _persist(const [], sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> mergeFromCloud(
    List<PinterestPin> cloudPins, {
    required String expectedScope,
  }) async {
    if (cloudPins.isEmpty || _scope != expectedScope) return;
    final seen = <String>{for (final p in state) p.id};
    final merged = <PinterestPin>[...state];
    bool changed = false;
    for (final cp in cloudPins) {
      if (seen.add(cp.id)) {
        merged.add(cp.copyWith(clearLocalPath: true));
        changed = true;
      }
    }
    if (changed && mounted && _scope == expectedScope) {
      final capped = merged.take(_maxItems).toList();
      state = capped;
      await _persist(capped, expectedScope);
    }
  }
}

final pinterestUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(ref, source: MediaSearchSource.pinterest),
);

final picsartUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(ref, source: MediaSearchSource.picsart),
);

final pixabayUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(ref, source: MediaSearchSource.pixabay),
);

/// Permanent Hive-backed Search Query History (most recent first, up to 25).
/// Strictly isolated per account and synced to Firebase!
class PinterestSearchHistoryNotifier extends StateNotifier<List<String>> {
  final MediaSearchSource source;
  final Ref _ref;
  String _scope;
  static const String _listKey = 'queries_json';
  static const int _maxItems = 25;

  PinterestSearchHistoryNotifier(
    this._ref, {
    this.source = MediaSearchSource.pinterest,
  })  : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const []) {
    _load();
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          _scope = AtomicProjectStorage.scopeForUid(nextUid);
          state = const [];
          _load();
        }
      },
    );
  }

  String get _boxName => switch (source) {
        MediaSearchSource.picsart => 'warda_picsart_search_history',
        MediaSearchSource.pixabay => 'warda_pixabay_search_history',
        MediaSearchSource.pinterest => 'warda_pin_search_history',
      };

  String _scopedListKey(String sc) => '$sc::$_listKey';

  Future<Box<String>> _openBox() async {
    if (Hive.isBoxOpen(_boxName)) return Hive.box<String>(_boxName);
    return Hive.openBox<String>(_boxName);
  }

  Future<void> _load() async {
    final loadScope = _scope;
    try {
      final box = await _openBox();
      if (box.containsKey(_listKey)) {
        final legacy = box.get(_listKey);
        final scopedK = _scopedListKey(loadScope);
        if (legacy != null && !box.containsKey(scopedK)) {
          await box.put(scopedK, legacy);
        }
        await box.delete(_listKey);
      }
      final raw = box.get(_scopedListKey(loadScope));
      if (!mounted || _scope != loadScope) return;
      if (raw == null || raw.isEmpty) {
        state = const [];
        return;
      }
      final list = jsonDecode(raw) as List<dynamic>;
      state = list.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    } catch (_) {}
  }

  Future<void> _persist(List<String> items, String scope) async {
    try {
      final box = await _openBox();
      await box.put(_scopedListKey(scope), jsonEncode(items));
    } catch (_) {}
  }

  Future<void> addQuery(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final sc = _scope;
    final next = [
      q,
      ...state.where((item) => item.toLowerCase() != q.toLowerCase()),
    ].take(_maxItems).toList();
    state = next;
    await _persist(next, sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> removeQuery(String query) async {
    final sc = _scope;
    final next = state.where((item) => item != query).toList();
    state = next;
    await _persist(next, sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> clearAll() async {
    final sc = _scope;
    state = const [];
    await _persist(const [], sc);
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  Future<void> mergeFromCloud(
    List<String> cloudQueries, {
    required String expectedScope,
  }) async {
    if (cloudQueries.isEmpty || _scope != expectedScope) return;
    final seen = <String>{for (final q in state) q.toLowerCase()};
    final merged = <String>[...state];
    bool changed = false;
    for (final cq in cloudQueries) {
      final clean = cq.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        merged.add(clean);
        changed = true;
      }
    }
    if (changed && mounted && _scope == expectedScope) {
      final capped = merged.take(_maxItems).toList();
      state = capped;
      await _persist(capped, expectedScope);
    }
  }
}

final pinterestSearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) =>
      PinterestSearchHistoryNotifier(ref, source: MediaSearchSource.pinterest),
);

final picsartSearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) =>
      PinterestSearchHistoryNotifier(ref, source: MediaSearchSource.picsart),
);

final pixabaySearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) =>
      PinterestSearchHistoryNotifier(ref, source: MediaSearchSource.pixabay),
);
