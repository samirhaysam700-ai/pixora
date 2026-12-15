import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/ai_models.dart';
import 'ai_provider.dart';

/// Google Gemini streaming SSE provider using `streamGenerateContent?alt=sse`
/// with native function calling & inline base64 vision support.
class GeminiProvider implements AiProvider {
  final String apiKey;
  final String modelName;
  final String baseUrl;
  final int timeoutSeconds;
  final Dio _dio;

  GeminiProvider({
    required this.apiKey,
    required this.modelName,
    this.baseUrl = 'https://generativelanguage.googleapis.com/v1beta',
    this.timeoutSeconds = 60,
    Dio? dio,
  }) : _dio = dio ?? AiSseUtils.createDio(timeoutSeconds: timeoutSeconds);

  @override
  String get id => 'gemini';

  String _endpoint({required bool stream}) {
    final root = baseUrl.trim().isEmpty
        ? 'https://generativelanguage.googleapis.com/v1beta'
        : baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final model = modelName.trim().replaceFirst(RegExp(r'^models/'), '');
    return stream
        ? '$root/models/$model:streamGenerateContent?alt=sse'
        : '$root/models/$model:generateContent';
  }

  Map<String, String> _headers({required bool stream}) => {
        'Content-Type': 'application/json',
        'Accept': stream ? 'text/event-stream' : 'application/json',
        'x-goog-api-key': apiKey.trim(),
      };

  /// Recursively sanitizes JSON schema into Gemini-compatible schema objects.
  Map<String, dynamic>? _sanitizeSchema(Map<String, dynamic> schema) {
    final rawProps = schema['properties'];
    if (rawProps is Map && rawProps.isEmpty) {
      // Gemini v1beta rejects OBJECT declarations with empty properties map;
      // omit `parameters` entirely for zero-argument functions.
      return null;
    }
    final out = <String, dynamic>{};
    for (final entry in schema.entries) {
      final k = entry.key;
      final v = entry.value;
      if (k == 'additionalProperties' || k == 'default') continue;
      if (k == 'type' && v is String) {
        out['type'] = v.toUpperCase();
      } else if (k == 'properties' && v is Map) {
        final props = <String, dynamic>{};
        for (final pe in v.entries) {
          if (pe.value is Map) {
            final sanitized =
                _sanitizeSchema(Map<String, dynamic>.from(pe.value as Map));
            if (sanitized != null) {
              props['${pe.key}'] = sanitized;
            }
          }
        }
        out['properties'] = props;
      } else if (k == 'items' && v is Map) {
        final sanitized = _sanitizeSchema(Map<String, dynamic>.from(v));
        if (sanitized != null) {
          out['items'] = sanitized;
        }
      } else {
        out[k] = v;
      }
    }
    return out;
  }

  List<Map<String, dynamic>> _encodeContents(
    List<AiChatMessage> messages,
    List<AiVisionImage> allImages,
  ) {
    final out = <Map<String, dynamic>>[];

    final attachToLastTool =
        messages.isNotEmpty && messages.last.role == AiMessageRole.tool;
    int lastUserIdx = -1;
    if (!attachToLastTool) {
      for (int i = messages.length - 1; i >= 0; i--) {
        if (messages[i].role == AiMessageRole.user) {
          lastUserIdx = i;
          break;
        }
      }
    }

    for (int i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.role == AiMessageRole.system) continue;

      if (m.role == AiMessageRole.user) {
        final parts = <Map<String, dynamic>>[
          {'text': m.content},
        ];
        if (i == lastUserIdx && allImages.isNotEmpty) {
          for (final img in allImages) {
            if (img.caption.isNotEmpty) {
              parts.add({'text': img.caption});
            }
            parts.add({
              'inlineData': {
                'mimeType': 'image/jpeg',
                'data': img.base64Jpeg,
              },
            });
          }
        }
        out.add({'role': 'user', 'parts': parts});
      } else if (m.role == AiMessageRole.assistant) {
        final parts = <Map<String, dynamic>>[];
        if (m.content.isNotEmpty) {
          parts.add({'text': m.content});
        }
        for (final tc in m.toolCalls) {
          // Gemini 3.x / 3.5 requires thoughtSignature echoed back on functionCall parts.
          final sig = tc.thoughtSignature.isNotEmpty
              ? tc.thoughtSignature
              : 'skip_thought_signature_validator';
          parts.add({
            'functionCall': {
              'name': tc.name,
              'args': tc.arguments,
            },
            'thoughtSignature': sig,
          });
        }
        if (parts.isNotEmpty) {
          out.add({'role': 'model', 'parts': parts});
        }
      } else if (m.role == AiMessageRole.tool && m.toolResults.isNotEmpty) {
        final parts = <Map<String, dynamic>>[];
        for (final tr in m.toolResults) {
          parts.add({
            'functionResponse': {
              'name': tr.toolName,
              'response': {
                'success': tr.success,
                'summary': tr.summary,
                if (tr.error != null) 'error': tr.error,
                if (tr.createdLayerIds.isNotEmpty)
                  'createdLayerIds': tr.createdLayerIds,
                if (tr.data.isNotEmpty) 'data': tr.data,
              },
            },
          });
        }
        if (attachToLastTool && i == messages.length - 1 && allImages.isNotEmpty) {
          for (final img in allImages) {
            if (img.caption.isNotEmpty) {
              parts.add({'text': img.caption});
            }
            parts.add({
              'inlineData': {
                'mimeType': 'image/jpeg',
                'data': img.base64Jpeg,
              },
            });
          }
        }
        out.add({'role': 'user', 'parts': parts});
      }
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
      'contents': _encodeContents(messages, allImages),
    };
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      payload['systemInstruction'] = {
        'parts': [
          {'text': systemPrompt},
        ],
      };
    }
    if (tools.isNotEmpty) {
      payload['tools'] = [
        {
          'functionDeclarations': tools.map((t) {
            final sanitizedParams = _sanitizeSchema(t.parameters);
            return <String, dynamic>{
              'name': t.name,
              'description': t.description,
              if (sanitizedParams != null) 'parameters': sanitizedParams,
            };
          }).toList(),
        },
      ];
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        _endpoint(stream: true),
        data: jsonEncode(payload),
        cancelToken: cancelToken,
        options: Options(
          headers: _headers(stream: true),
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
        message: 'Empty response from Gemini.',
      );
    }
    if (status < 200 || status >= 300) {
      final errText = await AiSseUtils.readStreamBody(body);
      throw AiSseUtils.classifyHttpError(status, errText);
    }

    final toolCalls = <AiToolCall>[];
    String? finishReason;
    int callSeq = 0;

    try {
      await for (final line in AiSseUtils.decodeLines(body.stream)) {
        if (cancelToken?.isCancelled ?? false) {
          throw const AiProviderException(
            kind: AiErrorKind.cancelled,
            message: 'Request cancelled by user.',
          );
        }
        final trimmed = line.trim();
        if (trimmed.isEmpty || !trimmed.startsWith('data:')) continue;
        final dataStr = trimmed.substring(5).trim();
        if (dataStr.isEmpty || dataStr == '[DONE]') continue;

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

        final candidates = json['candidates'];
        if (candidates is! List || candidates.isEmpty) continue;
        final first = candidates.first;
        if (first is! Map<String, dynamic>) continue;
        final fr = first['finishReason'] as String?;
        if (fr != null && fr.isNotEmpty) finishReason = fr;

        final content = first['content'];
        if (content is! Map<String, dynamic>) continue;
        final parts = content['parts'];
        if (parts is! List) continue;

        for (final part in parts) {
          if (part is! Map<String, dynamic>) continue;
          final isThought = part['thought'] == true;
          final txt = part['text'];
          if (!isThought && txt is String && txt.isNotEmpty) {
            yield AiStreamChunk(textDelta: txt);
          }
          final fc = part['functionCall'];
          if (fc is Map<String, dynamic>) {
            final name = (fc['name'] as String?)?.trim() ?? '';
            if (name.isEmpty) continue;
            final rawArgs = fc['args'];
            final args = rawArgs is Map<String, dynamic>
                ? rawArgs
                : <String, dynamic>{};
            final sig = (part['thoughtSignature'] ??
                    part['thought_signature'] ??
                    '')
                .toString();
            toolCalls.add(
              AiToolCall(
                id: 'gemini_call_${callSeq++}_${DateTime.now().microsecondsSinceEpoch}',
                name: name,
                arguments: args,
                thoughtSignature: sig,
              ),
            );
          }
        }
      }
    } on DioException catch (e) {
      throw AiSseUtils.classifyDioError(e);
    }

    yield AiStreamChunk(
      toolCalls: toolCalls,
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
        _endpoint(stream: false),
        data: jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': 'Reply with OK'},
              ],
            },
          ],
          'generationConfig': {'maxOutputTokens': 8},
        }),
        cancelToken: cancelToken,
        options: Options(
          headers: _headers(stream: false),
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
