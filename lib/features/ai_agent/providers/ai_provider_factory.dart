import '../models/ai_models.dart';
import 'ai_provider.dart';
import 'anthropic_provider.dart';
import 'custom_provider.dart';
import 'gemini_provider.dart';
import 'openai_compatible_provider.dart';
import 'warda_free_ai_provider.dart';

class AiProviderFactory {
  AiProviderFactory._();

  static AiProvider create({
    required AiProviderConfig config,
    required String apiKey,
  }) {
    if (WardaFreeAiProvider.isBuiltInConfig(config)) {
      return WardaFreeAiProvider();
    }
    switch (config.providerKind) {
      case AiProviderKind.openaiCompatible:
        return OpenAiCompatibleProvider(
          apiKey: apiKey,
          modelName: config.modelName,
          baseUrl: config.baseUrl,
          extraHeaders: config.customHeaders,
          timeoutSeconds: config.timeoutSeconds,
        );
      case AiProviderKind.gemini:
        return GeminiProvider(
          apiKey: apiKey,
          modelName: config.modelName,
          baseUrl: config.baseUrl.trim().isEmpty
              ? 'https://generativelanguage.googleapis.com/v1beta'
              : config.baseUrl,
          timeoutSeconds: config.timeoutSeconds,
        );
      case AiProviderKind.anthropic:
        return AnthropicProvider(
          apiKey: apiKey,
          modelName: config.modelName,
          baseUrl: config.baseUrl.trim().isEmpty
              ? 'https://api.anthropic.com'
              : config.baseUrl,
          timeoutSeconds: config.timeoutSeconds,
        );
      case AiProviderKind.custom:
        return CustomAiProvider(
          apiKey: apiKey,
          modelName: config.modelName,
          baseUrl: config.baseUrl,
          extraHeaders: config.customHeaders,
          timeoutSeconds: config.timeoutSeconds,
        );
    }
  }
}
