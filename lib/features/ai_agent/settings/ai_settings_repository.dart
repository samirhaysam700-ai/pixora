import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/ai_models.dart';

/// Persists non-secret AI settings in Hive and stores API keys EXCLUSIVELY in
/// OS-encrypted [FlutterSecureStorage]. Never logs or hardcodes API keys.
class AiSettingsRepository {
  static const String _configKey = 'ai_copilot_config_v1';
  static const String _keyPrefix = 'warda_ai_api_key_';

  final FlutterSecureStorage _secureStorage;

  AiSettingsRepository({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  AiProviderConfig loadConfig() {
    try {
      if (!Hive.isBoxOpen('pixora_settings')) return const AiProviderConfig();
      final raw = Hive.box('pixora_settings').get(_configKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return AiProviderConfig.fromJson(decoded);
        }
      }
    } catch (_) {}
    return const AiProviderConfig();
  }

  Future<void> saveConfig(AiProviderConfig config) async {
    try {
      if (!Hive.isBoxOpen('pixora_settings')) {
        await Hive.openBox('pixora_settings');
      }
      await Hive.box('pixora_settings').put(
        _configKey,
        jsonEncode(config.toJson()),
      );
    } catch (_) {}
  }

  Future<String> readApiKey(AiProviderKind kind) async {
    try {
      return (await _secureStorage.read(key: '$_keyPrefix${kind.name}')) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveApiKey(AiProviderKind kind, String apiKey) async {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await _secureStorage.delete(key: '$_keyPrefix${kind.name}');
    } else {
      await _secureStorage.write(key: '$_keyPrefix${kind.name}', value: trimmed);
    }
  }

  Future<void> deleteApiKey(AiProviderKind kind) async {
    try {
      await _secureStorage.delete(key: '$_keyPrefix${kind.name}');
    } catch (_) {}
  }
}
