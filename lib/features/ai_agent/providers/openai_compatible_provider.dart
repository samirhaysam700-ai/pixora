import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/ai_models.dart';
import 'ai_provider.dart';

/// OpenAI-compatible streaming SSE provider:
/// Supports OpenAI, OpenRouter, Groq, DeepSeek, Ollama, LM Studio, and any
/// server implementing `/chat/completions` with tool calling.
class OpenAiCompatibleProvider implements AiProvider {
  final String apiKey;
  final String modelName;
  final String baseUrl;
  final Map<String, String> extraHeaders;
  final int timeoutSeconds;
  final Dio _dio;

  OpenAiCompatibleProvider({
    required this.apiKey,
    required this.modelName,
    required this.baseUrl,
    this.extraHeaders = const {},
    this.timeoutSeconds = 60,
    Dio? dio,
  }) : _dio = dio ?? AiSseUtils.createDio(timeoutSeconds: timeoutSeconds);

  @override
  String get id => 'openai_compatible';

  String _resolveEndpoint() {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) {
      return 'https://api.openai.com/v1/chat/completions';
    }
    if (trimmed.endsWith('/chat/completions')) {
      return trimmed;
    }
    return '$trimmed/chat/completions';
  }

  bool get _isGitHubModels {
    final u = baseUrl.toLowerCase();
    return u.contains('models.github.ai') ||
        u.contains('models.inference.ai.azure.com');
  }

  Map<String, String> _buildHeaders({bool stream = true}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (_isGitHubModels) ...{
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      } else
        'Accept': stream ? 'text/event-stream' : 'application/json',
      ...extraHeaders,
    };
    if (apiKey.trim().isNotEmpty && !headers.containsKey('Authorization')) {
      headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    }
    return headers;
  }

  /// Trims verbose prose inside tool descriptions for endpoints with strict
  /// free-tier input token budgets (e.g., GitHub Models 8K token cap) while
  /// keeping EVERY tool name and parameter schema 100% intact!
  String _compactDescription(String desc) {
    if (!_isGitHubModels || desc.length <= 120) return desc;
    final dot = desc.indexOf('.');
    if (dot > 20 && dot <= 130) return desc.substring(0, dot + 1);
    return '${desc.substring(0, 117)}...';
  }

  List<Map<String, dynamic>> _encodeMessages(
    List<AiChatMessage> messages,
    String? systemPrompt,
    List<AiVisionImage> allImages,
  ) {
    final out = <Map<String, dynamic>>[];
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      out.add({'role': 'system', 'content': systemPrompt});
    }

    final attachAfterTools =
        messages.isNotEmpty && messages.last.role == AiMessageRole.tool;
    int lastUserIdx = -1;
    if (!attachAfterTools) {
      for (int i = messages.length - 1; i >= 0; i--) {
        if (messages[i].role == AiMessageRole.user) {
          lastUserIdx = i;
          break;
        }
      }
    }

    for (int i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.role == AiMessageRole.system) {
        out.add({'role': 'system', 'content': m.content});
        continue;
      }
      if (m.role == AiMessageRole.user) {
        if (i == lastUserIdx && allImages.isNotEmpty) {
          final contentParts = <Map<String, dynamic>>[
            {'type': 'text', 'text': m.content},
          ];
          for (final img in allImages) {
            if (img.caption.isNotEmpty) {
              contentParts.add({'type': 'text', 'text': img.caption});
            }
            contentParts.add({
              'type': 'image_url',
              'image_url': {
                'url': 'data:image/jpeg;base64,${img.base64Jpeg}',
              },
            });
          }
          out.add({'role': 'user', 'content': contentParts});
        } else {
          out.add({'role': 'user', 'content': m.content});
        }
        continue;
      }
      if (m.role == AiMessageRole.assistant) {
        final msg = <String, dynamic>{
          'role': 'assistant',
          'content': m.content.isEmpty && m.toolCalls.isNotEmpty
              ? null
              : m.content,
        };
        if (m.toolCalls.isNotEmpty) {
          msg['tool_calls'] = m.toolCalls
              .map(
                (tc) => {
                  'id': tc.id,
                  'type': 'function',
                  'function': {
                    'name': tc.name,
                    'arguments': jsonEncode(tc.arguments),
                  },
                },
              )
              .toList();
        }
        out.add(msg);
        continue;
      }
      if (m.role == AiMessageRole.tool) {
        for (final tr in m.toolResults) {
          out.add({
            'role': 'tool',
            'tool_call_id': tr.toolCallId,
            'name': tr.toolName,
            'content': jsonEncode({
              'success': tr.success,
              'summary': tr.summary,
              if (tr.error != null) 'error': tr.error,
              if (tr.createdLayerIds.isNotEmpty)
                'createdLayerIds': tr.createdLayerIds,
              if (tr.data.isNotEmpty) 'data': tr.data,
            }),
          });
        }
      }
    }
    if (attachAfterTools && allImages.isNotEmpty) {
      final visualParts = <Map<String, dynamic>>[];
      for (final img in allImages) {
        if (img.caption.isNotEmpty) {
          visualParts.add({'type': 'text', 'text': img.caption});
        }
        visualParts.add({
          'type': 'image_url',
          'image_url': {'url': 'data:image/jpeg;base64,${img.base64Jpeg}'},
        });
      }
      out.add({'role': 'user', 'content': visualParts});
    }
    return out;
  }

  @override
  Stream<AiStreamChunk> chat({
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    String? systemPrompt,
    String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
    CancelToken? cancelToken,
  }) async* {
    final allImages = <AiVisionImage>[
      if (imageBase64Jpeg != null && imageBase64Jpeg.isNotEmpty)
        AiVisionImage(
          base64Jpeg: imageBase64Jpeg,
          caption: '[Current Canvas Preview]',
        ),
      ...visionImages,
    ];
    final payload = <String, dynamic>{
      'model': modelName.trim(),
      'stream': true,
      'messages': _encodeMessages(messages, systemPrompt, allImages),
    };
    if (tools.isNotEmpty) {
      payload['tools'] = tools
          .map(
            (t) => {
              'type': 'function',
              'function': {
                'name': t.name,
                'description': _compactDescription(t.description),
                'parameters': t.parameters,
              },
            },
          )
          .toList();
      payload['tool_choice'] = 'auto';
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        _resolveEndpoint(),
        data: jsonEncode(payload),
        cancelToken: cancelToken,
        options: Options(
          headers: _buildHeaders(stream: true),
          responseType: ResponseType.stream,
        ),
      );
    } on DioException catch (e) {
      throw AiSseUtils.classifyDioError(e);
    }

    final status = response.statusCode ?? 0;
    final body = response.data;
    if (body == null) {
      throw const AiProviderException(
        kind: AiErrorKind.invalidResponse,
        message: 'Empty response stream from provider.',
      );
    }
    if (status < 200 || status >= 300) {
      final errText = await AiSseUtils.readStreamBody(body);
      throw AiSseUtils.classifyHttpError(status, errText);
    }

    final toolBuffers = <int, _PartialToolCall>{};
    final nonSseBuffer = StringBuffer();
    bool sawAnySseLine = false;
    bool yieldedAnyText = false;
    String? finishReason;

    void absorbToolCallList(List rawCalls) {
      for (final item in rawCalls) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final rawIdx = (map['index'] as num?)?.toInt();
        final id = map['id']?.toString();
        int idx;
        if (rawIdx != null) {
          idx = rawIdx;
        } else if (id != null && id.isNotEmpty) {
          final existing = toolBuffers.entries
              .where((e) => e.value.id == id)
              .map((e) => e.key)
              .toList();
          idx = existing.isNotEmpty ? existing.first : toolBuffers.length;
        } else {
          idx = toolBuffers.isEmpty ? 0 : toolBuffers.keys.last;
        }
        final buf = toolBuffers.putIfAbsent(idx, _PartialToolCall.new);
        if (id != null && id.isNotEmpty) buf.id = id;
        final fn = map['function'];
        if (fn is Map) {
          final name = fn['name']?.toString();
          if (name != null && name.isNotEmpty) {
            if (buf.name.isEmpty || !buf.name.endsWith(name)) {
              buf.name += name;
            }
          }
          final args = fn['arguments'];
          if (args is String && args.isNotEmpty) {
            buf.argsBuf.write(args);
          } else if (args is Map) {
            buf.argsBuf.clear();
            buf.argsBuf.write(jsonEncode(args));
          }
        }
      }
    }

    try {
      await for (final line in AiSseUtils.decodeLines(body.stream)) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AiProviderException(
            kind: AiErrorKind.cancelled,
            message: 'Request cancelled by user.',
          );
        }
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith(':')) continue;
        if (!trimmed.startsWith('data:')) {
          nonSseBuffer.writeln(trimmed);
          continue;
        }
        sawAnySseLine = true;
        final dataStr = trimmed.substring(5).trim();
        if (dataStr == '[DONE]') {
          break;
        }

        Map<String, dynamic> json;
        try {
          final decoded = jsonDecode(dataStr);
          if (decoded is! Map<String, dynamic>) continue;
          json = decoded;
        } catch (_) {
          continue;
        }

        if (json['error'] != null) {
          throw AiSseUtils.classifyHttpError(400, dataStr);
        }

        final choices = json['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final first = choices.first;
        if (first is! Map<String, dynamic>) continue;

        final fr = first['finish_reason'] as String?;
        if (fr != null && fr.isNotEmpty) finishReason = fr;

        final delta = first['delta'] ?? first['message'];
        if (delta is Map<String, dynamic>) {
          final text = delta['content'];
          if (text is String && text.isNotEmpty) {
            yieldedAnyText = true;
            yield AiStreamChunk(textDelta: text);
          }

          final rawCalls = delta['tool_calls'];
          if (rawCalls is List) {
            absorbToolCallList(rawCalls);
          }
        }
      }
    } on DioException catch (e) {
      throw AiSseUtils.classifyDioError(e);
    }

    // Fallback: handle providers (e.g., GitHub Models / Azure gateways) that
    // returned a single non-SSE JSON completion body instead of `data:` lines!
    if (!sawAnySseLine && nonSseBuffer.isNotEmpty) {
      final rawBody = nonSseBuffer.toString().trim();
      Map<String, dynamic>? decodedMap;
      try {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map<String, dynamic>) decodedMap = decoded;
      } catch (_) {}

      if (decodedMap != null) {
        if (decodedMap['error'] != null) {
          throw AiSseUtils.classifyHttpError(400, rawBody);
        }
        final choices = decodedMap['choices'];
        if (choices is List && choices.isNotEmpty && choices.first is Map) {
          final first = Map<String, dynamic>.from(choices.first as Map);
          final fr = first['finish_reason']?.toString();
          if (fr != null && fr.isNotEmpty) finishReason = fr;
          final msg = first['message'] ?? first['delta'];
          if (msg is Map) {
            final text = msg['content'];
            if (text is String && text.isNotEmpty) {
              yieldedAnyText = true;
              yield AiStreamChunk(textDelta: text);
            }
            final rawCalls = msg['tool_calls'];
            if (rawCalls is List) {
              absorbToolCallList(rawCalls);
            }
          }
        }
      } else {
        throw AiProviderException(
          kind: AiErrorKind.invalidResponse,
          message:
              'Unexpected non-JSON response from model endpoint (${rawBody.length > 120 ? rawBody.substring(0, 120) : rawBody}).',
        );
      }
    }

    final completedCalls = <AiToolCall>[];
    final sortedKeys = toolBuffers.keys.toList()..sort();
    for (final k in sortedKeys) {
      final b = toolBuffers[k]!;
      if (b.name.trim().isEmpty) continue;
      Map<String, dynamic> parsedArgs = const {};
      final rawArgs = b.argsBuf.toString().trim();
      if (rawArgs.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawArgs);
          if (decoded is Map<String, dynamic>) {
            parsedArgs = decoded;
          }
        } catch (_) {
          parsedArgs = {'_raw': rawArgs};
        }
      }
      completedCalls.add(
        AiToolCall(
          id: b.id.isNotEmpty ? b.id : 'call_${k}_${DateTime.now().microsecondsSinceEpoch}',
          name: b.name.trim(),
          arguments: parsedArgs,
        ),
      );
    }

    if (!yieldedAnyText && completedCalls.isEmpty) {
      throw const AiProviderException(
        kind: AiErrorKind.invalidResponse,
        message:
            'Model returned an empty response with no text or tool calls. Check your token permissions (e.g. models:read) or try another model.',
      );
    }

    yield AiStreamChunk(
      toolCalls: completedCalls,
      isDone: true,
      finishReason: finishReason,
    );
  }

  @override
  Future<AiConnectionTestResult> testConnection({
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final response = await _dio.post<dynamic>(
        _resolveEndpoint(),
        data: jsonEncode({
          'model': modelName.trim(),
          'max_tokens': 8,
          'messages': [
            {'role': 'user', 'content': 'Reply with OK'},
          ],
        }),
        cancelToken: cancelToken,
        options: Options(
          headers: {
            ..._buildHeaders(stream: false),
            if (!_isGitHubModels) 'Accept': 'application/json',
          },
          responseType: ResponseType.plain,
        ),
      );
      sw.stop();
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        return AiConnectionTestResult(
          ok: true,
          message: 'Connected ($modelName)',
          latencyMs: sw.elapsedMilliseconds,
        );
      }
      final ex = AiSseUtils.classifyHttpError(status, '${response.data ?? ''}');
      return AiConnectionTestResult(
        ok: false,
        message: ex.message,
        latencyMs: sw.elapsedMilliseconds,
      );
    } on DioException catch (e) {
      sw.stop();
      final ex = AiSseUtils.classifyDioError(e);
      return AiConnectionTestResult(
        ok: false,
        message: ex.message,
        latencyMs: sw.elapsedMilliseconds,
      );
    }
  }
}

class _PartialToolCall {
  String id = '';
  String name = '';
  final StringBuffer argsBuf = StringBuffer();
}
