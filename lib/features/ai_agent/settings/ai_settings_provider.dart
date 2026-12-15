import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/ai_models.dart';
import '../providers/ai_provider_factory.dart';
import 'ai_settings_repository.dart';

class AiSettingsState {
  final AiProviderConfig config;
  final bool hasApiKey;
  final bool isLoading;
  final bool isTesting;
  final AiConnectionTestResult? lastTestResult;

  const AiSettingsState({
    this.config = const AiProviderConfig(),
    this.hasApiKey = false,
    this.isLoading = false,
    this.isTesting = false,
    this.lastTestResult,
  });

  AiSettingsState copyWith({
    AiProviderConfig? config,
    bool? hasApiKey,
    bool? isLoading,
    bool? isTesting,
    AiConnectionTestResult? lastTestResult,
    bool clearTestResult = false,
  }) {
    return AiSettingsState(
      config: config ?? this.config,
      hasApiKey: hasApiKey ?? this.hasApiKey,
      isLoading: isLoading ?? this.isLoading,
      isTesting: isTesting ?? this.isTesting,
      lastTestResult:
          clearTestResult ? null : (lastTestResult ?? this.lastTestResult),
    );
  }
}

class AiSettingsNotifier extends StateNotifier<AiSettingsState> {
  final AiSettingsRepository _repo;
  CancelToken? _testCancel;

  AiSettingsNotifier(this._repo)
      : super(AiSettingsState(config: _repo.loadConfig(), isLoading: true)) {
    _hydrateKeyStatus();
  }

  Future<void> _hydrateKeyStatus() async {
    final key = await _repo.readApiKey(state.config.providerKind);
    if (!mounted) return;
    state = state.copyWith(hasApiKey: key.trim().isNotEmpty, isLoading: false);
  }

  Future<String> readCurrentApiKey() =>
      _repo.readApiKey(state.config.providerKind);

  static String defaultBaseUrlFor(AiProviderKind kind) {
    switch (kind) {
      case AiProviderKind.openaiCompatible:
        return 'https://api.openai.com/v1';
      case AiProviderKind.gemini:
        return 'https://generativelanguage.googleapis.com/v1beta';
      case AiProviderKind.anthropic:
        return 'https://api.anthropic.com';
      case AiProviderKind.custom:
        return 'http://localhost:11434/v1';
    }
  }

  static String defaultModelFor(AiProviderKind kind) {
    switch (kind) {
      case AiProviderKind.openaiCompatible:
        return 'gpt-4o-mini';
      case AiProviderKind.gemini:
        return 'gemini-2.5-flash';
      case AiProviderKind.anthropic:
        return 'claude-sonnet-4-20250514';
      case AiProviderKind.custom:
        return 'llama3.2';
    }
  }

  Future<void> setProviderKind(AiProviderKind kind) async {
    final next = state.config.copyWith(
      providerKind: kind,
      baseUrl: defaultBaseUrlFor(kind),
      modelName: defaultModelFor(kind),
    );
    await _repo.saveConfig(next);
    final key = await _repo.readApiKey(kind);
    if (!mounted) return;
    state = state.copyWith(
      config: next,
      hasApiKey: key.trim().isNotEmpty,
      clearTestResult: true,
    );
  }

  Future<void> applyPreset({
    required AiProviderKind kind,
    required String baseUrl,
    required String modelName,
  }) async {
    final next = state.config.copyWith(
      providerKind: kind,
      baseUrl: baseUrl,
      modelName: modelName,
    );
    await _repo.saveConfig(next);
    final key = await _repo.readApiKey(kind);
    if (!mounted) return;
    state = state.copyWith(
      config: next,
      hasApiKey: key.trim().isNotEmpty,
      clearTestResult: true,
    );
  }

  Future<void> updateConfig({
    String? modelName,
    String? baseUrl,
    Map<String, String>? customHeaders,
    bool? allowImagePreview,
    bool? confirmDestructive,
    int? maxSteps,
    int? timeoutSeconds,
  }) async {
    final next = state.config.copyWith(
      modelName: modelName ?? state.config.modelName,
      baseUrl: baseUrl ?? state.config.baseUrl,
      customHeaders: customHeaders ?? state.config.customHeaders,
      allowImagePreview: allowImagePreview ?? state.config.allowImagePreview,
      confirmDestructive: confirmDestructive ?? state.config.confirmDestructive,
      maxSteps: (maxSteps ?? state.config.maxSteps).clamp(1, 25),
      timeoutSeconds: (timeoutSeconds ?? state.config.timeoutSeconds).clamp(15, 180),
    );
    await _repo.saveConfig(next);
    if (!mounted) return;
    state = state.copyWith(config: next, clearTestResult: true);
  }

  Future<void> saveApiKey(String apiKey) async {
    await _repo.saveApiKey(state.config.providerKind, apiKey);
    if (!mounted) return;
    state = state.copyWith(
      hasApiKey: apiKey.trim().isNotEmpty,
      clearTestResult: true,
    );
  }

  Future<void> clearApiKey() async {
    await _repo.deleteApiKey(state.config.providerKind);
    if (!mounted) return;
    state = state.copyWith(hasApiKey: false, clearTestResult: true);
  }

  Future<AiConnectionTestResult> testConnection({String? overrideApiKey}) async {
    _testCancel?.cancel();
    _testCancel = CancelToken();
    state = state.copyWith(isTesting: true, clearTestResult: true);

    final key = (overrideApiKey ?? await readCurrentApiKey()).trim();
    final needsKey = state.config.providerKind != AiProviderKind.custom &&
        !state.config.baseUrl.contains('localhost') &&
        !state.config.baseUrl.contains('127.0.0.1');
    if (needsKey && key.isEmpty) {
      const res = AiConnectionTestResult(
        ok: false,
        message: 'Please enter your API key first.',
      );
      if (mounted) {
        state = state.copyWith(isTesting: false, lastTestResult: res);
      }
      return res;
    }

    final provider = AiProviderFactory.create(
      config: state.config,
      apiKey: key,
    );
    final res = await provider.testConnection(cancelToken: _testCancel);
    if (mounted) {
      state = state.copyWith(isTesting: false, lastTestResult: res);
    }
    return res;
  }

  @override
  void dispose() {
    _testCancel?.cancel();
    super.dispose();
  }
}

final aiSettingsRepositoryProvider = Provider<AiSettingsRepository>(
  (ref) => AiSettingsRepository(),
);

final aiSettingsProvider =
    StateNotifierProvider<AiSettingsNotifier, AiSettingsState>(
  (ref) => AiSettingsNotifier(ref.read(aiSettingsRepositoryProvider)),
);
