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
