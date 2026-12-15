import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/ai_models.dart';
import '../providers/warda_free_ai_provider.dart';

/// Persists non-secret AI settings in Hive and stores API keys EXCLUSIVELY in
/// OS-encrypted [FlutterSecureStorage]. Never logs or hardcodes API keys.
class AiSettingsRepository {
  static const String _configKey = 'ai_copilot_config_v1';
  static const String _keyPrefix = 'warda_ai_api_key_';

  /// Default config for every fresh install: Warda AI Free ⚡ works out-of-the-box
  /// immediately for everyone with zero API key or setup!
  static const AiProviderConfig builtInFreeDefaultConfig = AiProviderConfig(
    providerKind: AiProviderKind.custom,
    modelName: WardaFreeAiProvider.builtInModelId,
    baseUrl: WardaFreeAiProvider.builtInEndpoint,
  );

  final FlutterSecureStorage _secureStorage;

  AiSettingsRepository({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  AiProviderConfig loadConfig() {
    try {
      if (!Hive.isBoxOpen('pixora_settings')) return builtInFreeDefaultConfig;
      final raw = Hive.box('pixora_settings').get(_configKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          var cfg = AiProviderConfig.fromJson(decoded);
          // Auto-migrate accidental image-gen/audio/transcribe Gemini models to a real reasoning chat model
          if (cfg.providerKind == AiProviderKind.gemini) {
            final lower = cfg.modelName.toLowerCase();
            if (lower.contains('-image') ||
                lower.contains('imagen') ||
                lower.contains('transcribe') ||
                lower.contains('tts') ||
                lower.contains('native-audio')) {
              cfg = cfg.copyWith(modelName: 'gemini-3.5-flash');
              saveConfig(cfg);
            }
          }
          return cfg;
        }
      }
    } catch (_) {}
    return builtInFreeDefaultConfig;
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
