import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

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

  PinterestFavoritesNotifier({this.source = MediaSearchSource.pinterest})
      : super(const []) {
    _load();
  }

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
    try {
      final box = await _openBox();
      final items = <PinterestPin>[];
      for (final raw in box.values) {
        try {
          items.add(
            PinterestPin.fromJson(jsonDecode(raw) as Map<String, dynamic>),
          );
        } catch (_) {}
      }
      state = items.reversed.toList();
      // Silently download offline copies for any older favorites missing a local file.
      _backfillOfflineCopies();
    } catch (_) {}
  }

  /// Automatically caches any existing favorite whose local file is missing.
  Future<void> _backfillOfflineCopies() async {
    final missing = state.where((p) => !p.hasOfflineFile).toList();
    if (missing.isEmpty) return;
    final box = await _openBox();
    for (final pin in missing) {
      if (!state.any((p) => p.id == pin.id)) continue;
      try {
        final localPath = await _downloadOffline(pin);
        if (!state.any((p) => p.id == pin.id)) {
          await _deleteOffline(localPath);
          continue;
        }
        final updated = pin.copyWith(localPath: localPath);
        await box.put(updated.id, jsonEncode(updated.toJson()));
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
    final box = await _openBox();
    final existing = findById(pin.id);
    if (existing != null) {
      await box.delete(pin.id);
      state = state.where((p) => p.id != pin.id).toList();
      // Free phone storage safely (never touches designs' local files).
      await _deleteOffline(existing.localPath);
      return const FavoriteToggleResult(isFavorite: false, savedOffline: false);
    } else {
      // 1. Optimistically add immediately so the heart turns red with 0ms lag!
      await box.put(pin.id, jsonEncode(pin.toJson()));
      state = [pin, ...state];

      // 2. Permanently download & save the high-res image on phone storage for offline use!
      try {
        final localPath = await _downloadOffline(pin);
        // Make sure user didn't unfavorite while downloading
        if (!state.any((p) => p.id == pin.id)) {
          await _deleteOffline(localPath);
          return const FavoriteToggleResult(
            isFavorite: false,
            savedOffline: false,
          );
        }
        final savedPin = pin.copyWith(localPath: localPath);
        await box.put(savedPin.id, jsonEncode(savedPin.toJson()));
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
}

final pinterestFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(source: MediaSearchSource.pinterest),
);

final picsartFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(source: MediaSearchSource.picsart),
);

final pixabayFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(source: MediaSearchSource.pixabay),
);

/// Hive-backed history (links only, no offline files) of items the user
/// inserted into a design or saved to gallery (most recent first, up to 80 items).
class PinterestUsedHistoryNotifier extends StateNotifier<List<PinterestPin>> {
  final MediaSearchSource source;
  static const String _listKey = 'used_pins_json';
  static const int _maxItems = 80;

  PinterestUsedHistoryNotifier({this.source = MediaSearchSource.pinterest})
      : super(const []) {
    _load();
  }

  String get _boxName => switch (source) {
        MediaSearchSource.picsart => 'warda_picsart_used_history',
        MediaSearchSource.pixabay => 'warda_pixabay_used_history',
        MediaSearchSource.pinterest => 'warda_pin_used_history',
      };

  Future<Box<String>> _openBox() async {
    if (Hive.isBoxOpen(_boxName)) return Hive.box<String>(_boxName);
    return Hive.openBox<String>(_boxName);
  }

  Future<void> _load() async {
    try {
      final box = await _openBox();
      final raw = box.get(_listKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      state = list
          .whereType<Map<String, dynamic>>()
          .map(PinterestPin.fromJson)
          .map((p) => p.copyWith(clearLocalPath: true))
          .toList();
    } catch (_) {}
  }

  Future<void> _persist(List<PinterestPin> items) async {
    try {
      final box = await _openBox();
      await box.put(
        _listKey,
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Records a used item as a lightweight history entry (links only).
  /// Used items are NEVER kept as offline copies — only Favorites are saved on the phone.
  Future<void> recordUsed(PinterestPin pin) async {
    final storedPin = pin.copyWith(clearLocalPath: true);
    final next = [
      storedPin,
      ...state.where((p) => p.id != storedPin.id),
    ].take(_maxItems).toList();
    state = next;
    await _persist(next);
  }

  Future<void> remove(String pinId) async {
    final next = state.where((p) => p.id != pinId).toList();
    state = next;
    await _persist(next);
  }

  Future<void> clearAll() async {
    state = const [];
    await _persist(const []);
  }
}

final pinterestUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(source: MediaSearchSource.pinterest),
);

final picsartUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(source: MediaSearchSource.picsart),
);

final pixabayUsedHistoryProvider =
    StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>(
  (ref) => PinterestUsedHistoryNotifier(source: MediaSearchSource.pixabay),
);

/// Permanent Hive-backed Search Query History (most recent first, up to 25).
class PinterestSearchHistoryNotifier extends StateNotifier<List<String>> {
  final MediaSearchSource source;
  static const String _listKey = 'queries_json';
  static const int _maxItems = 25;

  PinterestSearchHistoryNotifier({this.source = MediaSearchSource.pinterest})
      : super(const []) {
    _load();
  }

  String get _boxName => switch (source) {
        MediaSearchSource.picsart => 'warda_picsart_search_history',
        MediaSearchSource.pixabay => 'warda_pixabay_search_history',
        MediaSearchSource.pinterest => 'warda_pin_search_history',
      };

  Future<Box<String>> _openBox() async {
    if (Hive.isBoxOpen(_boxName)) return Hive.box<String>(_boxName);
    return Hive.openBox<String>(_boxName);
  }

  Future<void> _load() async {
    try {
      final box = await _openBox();
      final raw = box.get(_listKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      state = list.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    } catch (_) {}
  }

  Future<void> _persist(List<String> items) async {
    try {
      final box = await _openBox();
      await box.put(_listKey, jsonEncode(items));
    } catch (_) {}
  }

  Future<void> addQuery(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final next = [
      q,
      ...state.where((item) => item.toLowerCase() != q.toLowerCase()),
    ].take(_maxItems).toList();
    state = next;
    await _persist(next);
  }

  Future<void> removeQuery(String query) async {
    final next = state.where((item) => item != query).toList();
    state = next;
    await _persist(next);
  }

  Future<void> clearAll() async {
    state = const [];
    await _persist(const []);
  }
}

final pinterestSearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) => PinterestSearchHistoryNotifier(source: MediaSearchSource.pinterest),
);

final picsartSearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) => PinterestSearchHistoryNotifier(source: MediaSearchSource.picsart),
);

final pixabaySearchHistoryProvider =
    StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>(
  (ref) => PinterestSearchHistoryNotifier(source: MediaSearchSource.pixabay),
);
