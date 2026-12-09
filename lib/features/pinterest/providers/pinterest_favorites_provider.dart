import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/pinterest_pin.dart';

class PinterestFavoritesNotifier extends StateNotifier<List<PinterestPin>> {
  static const String _boxName = 'warda_pin_favorites';

  PinterestFavoritesNotifier() : super(const []) {
    _load();
  }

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
    } catch (_) {}
  }

  bool isFavorite(String pinId) => state.any((p) => p.id == pinId);

  Future<bool> toggle(PinterestPin pin) async {
    final box = await _openBox();
    final exists = state.any((p) => p.id == pin.id);
    if (exists) {
      await box.delete(pin.id);
      state = state.where((p) => p.id != pin.id).toList();
      return false;
    } else {
      await box.put(pin.id, jsonEncode(pin.toJson()));
      state = [pin, ...state];
      return true;
    }
  }
}

final pinterestFavoritesProvider =
    StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>(
  (ref) => PinterestFavoritesNotifier(),
);

/// Permanent Hive-backed list of every Pinterest photo the user inserted into a design
/// or saved to gallery (most recent first, deduplicated, up to 80 items).
class PinterestUsedHistoryNotifier extends StateNotifier<List<PinterestPin>> {
  static const String _boxName = 'warda_pin_used_history';
  static const String _listKey = 'used_pins_json';
  static const int _maxItems = 80;

  PinterestUsedHistoryNotifier() : super(const []) {
    _load();
  }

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

  Future<void> recordUsed(PinterestPin pin) async {
    final next = [
      pin,
      ...state.where((p) => p.id != pin.id),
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
  (ref) => PinterestUsedHistoryNotifier(),
);

/// Permanent Hive-backed Pinterest Search Query History (most recent first, up to 25).
class PinterestSearchHistoryNotifier extends StateNotifier<List<String>> {
  static const String _boxName = 'warda_pin_search_history';
  static const String _listKey = 'queries_json';
  static const int _maxItems = 25;

  PinterestSearchHistoryNotifier() : super(const []) {
    _load();
  }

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
  (ref) => PinterestSearchHistoryNotifier(),
);
