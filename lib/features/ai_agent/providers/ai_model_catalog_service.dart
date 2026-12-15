import 'package:dio/dio.dart';

import '../models/ai_models.dart';

class AiModelEntry {
  final String id;
  final String name;
  final bool isFree;
  final bool supportsTools;
  final bool supportsVision;
  final int? contextLength;

  const AiModelEntry({
    required this.id,
    required this.name,
    this.isFree = false,
    this.supportsTools = true,
    this.supportsVision = false,
    this.contextLength,
  });
}

/// Curated & live-fetched model catalogs including OpenRouter Free (`:free`),
/// GitHub Models Free OpenAI (`openai/gpt-4o-mini`, `openai/gpt-4o`, `openai/gpt-4.1-mini`),
/// Google Gemini Free Tier, Groq Free Tier, and local Ollama servers.
class AiModelCatalogService {
  AiModelCatalogService._();

  static const String openRouterBaseUrl = 'https://openrouter.ai/api/v1';
  static const String githubModelsBaseUrl = 'https://models.github.ai/inference';
  static const String groqBaseUrl = 'https://api.groq.com/openai/v1';
  static const String deepSeekBaseUrl = 'https://api.deepseek.com/v1';
  static const String openAiBaseUrl = 'https://api.openai.com/v1';

  /// Ordered fallback list of live verified free tool-capable OpenRouter models.
  static const List<AiModelEntry> openRouterFreeDefaults = [
    AiModelEntry(
      id: 'google/gemma-4-31b-it:free',
      name: 'Google Gemma 4 31B Vision (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'google/gemma-4-26b-a4b-it:free',
      name: 'Google Gemma 4 26B Vision (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'nvidia/nemotron-3.5-super-vl:free',
      name: 'NVIDIA Nemotron 3.5 Super Vision (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'nvidia/nemotron-3-ultra-550b-a55b:free',
      name: 'NVIDIA Nemotron 3 Ultra 550B (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: false,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'z-ai/glm-5.3:free',
      name: 'GLM 5.3 (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: false,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'meta/muse-ember-1.1:free',
      name: 'Meta Muse Ember 1.1 Vision (Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 131072,
    ),
  ];

  /// Real OpenAI models available FREE through GitHub Models with any GitHub account!
  static const List<AiModelEntry> githubModelsFreeOpenAi = [
    AiModelEntry(
      id: 'openai/gpt-4o-mini',
      name: 'OpenAI GPT-4o Mini (GitHub Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
    AiModelEntry(
      id: 'openai/gpt-4.1-mini',
      name: 'OpenAI GPT-4.1 Mini (GitHub Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
    AiModelEntry(
      id: 'openai/gpt-4o',
      name: 'OpenAI GPT-4o (GitHub Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
    AiModelEntry(
      id: 'openai/gpt-4.1',
      name: 'OpenAI GPT-4.1 (GitHub Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
  ];

  static const List<AiModelEntry> geminiDefaults = [
    AiModelEntry(
      id: 'gemini-3.5-flash-lite',
      name: 'Gemini 3.5 Flash Lite (AI Studio Free • Vision)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 1000000,
    ),
    AiModelEntry(
      id: 'gemini-3.5-flash',
      name: 'Gemini 3.5 Flash (Vision • Tools)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 1000000,
    ),
    AiModelEntry(
      id: 'gemini-3.5-pro',
      name: 'Gemini 3.5 Pro (Vision • High Quality)',
      isFree: false,
      supportsTools: true,
      supportsVision: true,
      contextLength: 1000000,
    ),
  ];

  static const List<AiModelEntry> groqFreeDefaults = [
    AiModelEntry(
      id: 'llama-3.3-70b-versatile',
      name: 'Llama 3.3 70B Versatile (Groq Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: false,
      contextLength: 131072,
    ),
    AiModelEntry(
      id: 'meta-llama/llama-4-scout-17b-16e-instruct',
      name: 'Llama 4 Scout Vision (Groq Free)',
      isFree: true,
      supportsTools: true,
      supportsVision: true,
      contextLength: 131072,
    ),
  ];

  static const List<AiModelEntry> anthropicDefaults = [
    AiModelEntry(
      id: 'claude-sonnet-4-20250514',
      name: 'Claude Sonnet 4 (Vision)',
      supportsTools: true,
      supportsVision: true,
      contextLength: 200000,
    ),
    AiModelEntry(
      id: 'claude-3-5-haiku-latest',
      name: 'Claude 3.5 Haiku (Fast)',
      supportsTools: true,
      supportsVision: true,
      contextLength: 200000,
    ),
  ];

  static const List<AiModelEntry> openAiDirectDefaults = [
    AiModelEntry(
      id: 'gpt-4o-mini',
      name: 'OpenAI GPT-4o Mini (Vision)',
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
    AiModelEntry(
      id: 'gpt-4o',
      name: 'OpenAI GPT-4o (Vision)',
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
    AiModelEntry(
      id: 'gpt-4.1-mini',
      name: 'OpenAI GPT-4.1 Mini (Vision)',
      supportsTools: true,
      supportsVision: true,
      contextLength: 128000,
    ),
  ];

  static List<AiModelEntry> curatedFor(AiProviderConfig config) {
    final url = config.baseUrl.toLowerCase();
    if (config.providerKind == AiProviderKind.gemini) return geminiDefaults;
    if (config.providerKind == AiProviderKind.anthropic) return anthropicDefaults;
    if (url.contains('openrouter.ai')) return openRouterFreeDefaults;
    if (url.contains('models.github.ai') || url.contains('models.inference.ai.azure.com')) {
      return githubModelsFreeOpenAi;
    }
    if (url.contains('groq.com')) return groqFreeDefaults;
    return openAiDirectDefaults;
  }

  /// Returns ordered fallback free model IDs when a free model
  /// hits rate-limit (429) or temporary overload (503).
  static List<String> freeFallbackChainFor(AiProviderConfig config) {
    final url = config.baseUrl.toLowerCase();
    if (url.contains('openrouter.ai') && config.modelName.endsWith(':free')) {
      return openRouterFreeDefaults
          .map((m) => m.id)
          .where((id) => id != config.modelName)
          .toList();
    }
    if (url.contains('models.github.ai')) {
      return githubModelsFreeOpenAi
          .map((m) => m.id)
          .where((id) => id != config.modelName)
          .toList();
    }
    if (config.providerKind == AiProviderKind.gemini) {
      return geminiDefaults
          .where((m) => m.isFree)
          .map((m) => m.id)
          .where((id) => id != config.modelName)
          .toList();
    }
    return const [];
  }

  /// Fetches live available models from Google Gemini, OpenRouter, or any OpenAI-compatible `/models` endpoint.
  static Future<List<AiModelEntry>> fetchLiveModels({
    required AiProviderConfig config,
    String apiKey = '',
    bool freeOnly = false,
  }) async {
    final fallback = curatedFor(config);
    final urlLower = config.baseUrl.toLowerCase();

    if (config.providerKind == AiProviderKind.gemini) {
      return _fetchLiveGeminiModels(
        baseUrl: config.baseUrl,
        apiKey: apiKey,
        freeOnly: freeOnly,
        fallback: fallback,
      );
    }

    if (config.providerKind == AiProviderKind.anthropic ||
        urlLower.contains('models.github.ai')) {
      return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
    }

    try {
      final root = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      if (root.isEmpty) return fallback;
      final endpoint = root.endsWith('/models') ? root : '$root/models';
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 15),
          validateStatus: (_) => true,
        ),
      );
      final headers = <String, String>{
        'Accept': 'application/json',
        ...config.customHeaders,
      };
      if (apiKey.trim().isNotEmpty && !urlLower.contains('openrouter.ai')) {
        headers['Authorization'] = 'Bearer ${apiKey.trim()}';
      }
      final resp = await dio.get<dynamic>(
        endpoint,
        options: Options(headers: headers),
      );
      if (resp.statusCode != 200 || resp.data is! Map) {
        return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
      }
      final rawList = (resp.data as Map)['data'];
      if (rawList is! List) return fallback;

      final out = <AiModelEntry>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final id = (item['id'] as String?)?.trim() ?? '';
        if (id.isEmpty) continue;
        final name = (item['name'] as String?)?.trim() ?? id;
        final pricing = item['pricing'];
        final isFreePricing = pricing is Map &&
            pricing['prompt']?.toString() == '0' &&
            pricing['completion']?.toString() == '0';
        final isFree = id.endsWith(':free') || isFreePricing;
        if (freeOnly && !isFree) continue;

        final supported = item['supported_parameters'];
        final supportsTools = supported is List
            ? supported.contains('tools')
            : true;
        final arch = item['architecture'];
        final modality = arch is Map ? (arch['modality']?.toString() ?? '') : '';
        final supportsVision = modality.contains('image');
        final ctx = (item['context_length'] as num?)?.toInt();

        out.add(
          AiModelEntry(
            id: id,
            name: name,
            isFree: isFree,
            supportsTools: supportsTools,
            supportsVision: supportsVision,
            contextLength: ctx,
          ),
        );
      }
      if (out.isEmpty) {
        return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
      }
      // Sort: free OpenAI/Llama/Qwen/Gemma tool-capable models first!
      out.sort((a, b) {
        final scoreA = (a.isFree ? 4 : 0) +
            (a.supportsTools ? 2 : 0) +
            (a.id.startsWith('openai/') ? 3 : 0);
        final scoreB = (b.isFree ? 4 : 0) +
            (b.supportsTools ? 2 : 0) +
            (b.id.startsWith('openai/') ? 3 : 0);
        if (scoreA != scoreB) return scoreB.compareTo(scoreA);
        return a.id.compareTo(b.id);
      });
      return out;
    } catch (_) {
      return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
    }
  }

  static Future<List<AiModelEntry>> _fetchLiveGeminiModels({
    required String baseUrl,
    required String apiKey,
    required bool freeOnly,
    required List<AiModelEntry> fallback,
  }) async {
    if (apiKey.trim().isEmpty) {
      return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
    }
    try {
      final root = baseUrl.trim().isEmpty
          ? 'https://generativelanguage.googleapis.com/v1beta'
          : baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 15),
          validateStatus: (_) => true,
        ),
      );
      final resp = await dio.get<dynamic>(
        '$root/models',
        options: Options(
          headers: {
            'Accept': 'application/json',
            'x-goog-api-key': apiKey.trim(),
          },
        ),
      );
      if (resp.statusCode != 200 || resp.data is! Map) {
        return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
      }
      final rawModels = (resp.data as Map)['models'];
      if (rawModels is! List) return fallback;

      final out = <AiModelEntry>[];
      for (final item in rawModels) {
        if (item is! Map) continue;
        final methods = item['supportedGenerationMethods'];
        if (methods is List && !methods.contains('generateContent')) continue;
        final rawName = (item['name'] as String?)?.trim() ?? '';
        if (rawName.isEmpty) continue;
        final id = rawName.replaceFirst(RegExp(r'^models/'), '');
        final lower = id.toLowerCase();
        // Skip embedding/aqa/imagen/veo/tts/image-gen/audio/transcribe models for the text+tool agent!
        if (lower.contains('embedding') ||
            lower.contains('aqa') ||
            lower.contains('imagen') ||
            lower.contains('veo') ||
            lower.contains('tts') ||
            lower.contains('transcribe') ||
            lower.contains('-image') ||
            lower.contains('image-generation') ||
            lower.contains('native-audio') ||
            lower.contains('robotics') ||
            lower.contains('computer-use')) {
          continue;
        }
        final displayName = (item['displayName'] as String?)?.trim() ?? id;
        final isFree = lower.contains('flash') ||
            lower.contains('lite') ||
            lower.contains('gemma');
        if (freeOnly && !isFree) continue;
        final ctx = (item['inputTokenLimit'] as num?)?.toInt();
        out.add(
          AiModelEntry(
            id: id,
            name: displayName,
            isFree: isFree,
            supportsTools: true,
            supportsVision: !lower.contains('embedding'),
            contextLength: ctx,
          ),
        );
      }
      if (out.isEmpty) {
        return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
      }
      out.sort((a, b) {
        int rank(String id) {
          final l = id.toLowerCase();
          int s = 0;
          if (l.contains('3.5')) s += 10;
          else if (l.contains('3.')) s += 7;
          else if (l.contains('2.5')) s += 6;
          if (l.contains('pro')) s += 5;
          else if (l.contains('flash') && !l.contains('lite')) s += 4;
          else if (l.contains('flash-lite')) s += 2;
          if (l.contains('gemini')) s += 2;
          return s;
        }
        final diff = rank(b.id).compareTo(rank(a.id));
        return diff != 0 ? diff : a.id.compareTo(b.id);
      });
      return out;
    } catch (_) {
      return freeOnly ? fallback.where((m) => m.isFree).toList() : fallback;
    }
  }
}
