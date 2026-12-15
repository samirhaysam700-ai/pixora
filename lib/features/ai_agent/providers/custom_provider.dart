import 'package:dio/dio.dart';

import 'openai_compatible_provider.dart';

/// Custom provider supporting any Base URL, arbitrary extra HTTP headers,
/// optional API key, and custom model name via OpenAI-style SSE streaming.
class CustomAiProvider extends OpenAiCompatibleProvider {
  CustomAiProvider({
    required super.apiKey,
    required super.modelName,
    required super.baseUrl,
    required super.extraHeaders,
    super.timeoutSeconds = 60,
    Dio? dio,
  }) : super(dio: dio);

  @override
  String get id => 'custom';
}
