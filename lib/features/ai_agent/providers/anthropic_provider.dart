import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/ai_models.dart';
import 'ai_provider.dart';

/// Anthropic Claude streaming SSE provider (`/v1/messages`, `stream: true`)
/// with native `tool_use` / `tool_result` & base64 vision support.
class AnthropicProvider implements AiProvider {
  final String apiKey;
  final String modelName;
  final String baseUrl;
  final int timeoutSeconds;
  final Dio _dio;

  AnthropicProvider({
    required this.apiKey,
    required this.modelName,
    this.baseUrl = 'https://api.anthropic.com',
    this.timeoutSeconds = 60,
    Dio? dio,
  }) : _dio = dio ?? AiSseUtils.createDio(timeoutSeconds: timeoutSeconds);

  @override
  String get id => 'anthropic';

  String _endpoint() {
    final root = baseUrl.trim().isEmpty
        ? 'https://api.anthropic.com'
        : baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (root.endsWith('/v1/messages')) return root;
    if (root.endsWith('/v1')) return '$root/messages';
    return '$root/v1/messages';
  }

  Map<String, String> _headers() => {
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'x-api-key': apiKey.trim(),
        'anthropic-version': '2023-06-01',
      };

  List<Map<String, dynamic>> _encodeMessages(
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
        if (i == lastUserIdx && allImages.isNotEmpty) {
          final blocks = <Map<String, dynamic>>[];
          for (final img in allImages) {
            if (img.caption.isNotEmpty) {
              blocks.add({'type': 'text', 'text': img.caption});
            }
            blocks.add({
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': img.base64Jpeg,
              },
            });
          }
          blocks.add({'type': 'text', 'text': m.content});
          out.add({'role': 'user', 'content': blocks});
        } else {
          out.add({'role': 'user', 'content': m.content});
        }
      } else if (m.role == AiMessageRole.assistant) {
        final blocks = <Map<String, dynamic>>[];
        if (m.content.isNotEmpty) {
          blocks.add({'type': 'text', 'text': m.content});
        }
        for (final tc in m.toolCalls) {
          blocks.add({
            'type': 'tool_use',
            'id': tc.id,
            'name': tc.name,
            'input': tc.arguments,
          });
        }
        if (blocks.isNotEmpty) {
          out.add({'role': 'assistant', 'content': blocks});
        }
      } else if (m.role == AiMessageRole.tool && m.toolResults.isNotEmpty) {
        final blocks = <Map<String, dynamic>>[];
        for (final tr in m.toolResults) {
          blocks.add({
            'type': 'tool_result',
            'tool_use_id': tr.toolCallId,
            'is_error': !tr.success,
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
        if (attachToLastTool && i == messages.length - 1 && allImages.isNotEmpty) {
          for (final img in allImages) {
            if (img.caption.isNotEmpty) {
              blocks.add({'type': 'text', 'text': img.caption});
            }
            blocks.add({
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/jpeg',
                'data': img.base64Jpeg,
              },
            });
          }
        }
        out.add({'role': 'user', 'content': blocks});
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
      'model': modelName.trim(),
      'max_tokens': 4096,
      'stream': true,
      'messages': _encodeMessages(messages, allImages),
    };
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      payload['system'] = systemPrompt;
    }
    if (tools.isNotEmpty) {
      payload['tools'] = tools
          .map(
            (t) => {
              'name': t.name,
              'description': t.description,
              'input_schema': t.parameters,
            },
          )
          .toList();
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        _endpoint(),
        data: jsonEncode(payload),
        cancelToken: cancelToken,
        options: Options(
          headers: _headers(),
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
        message: 'Empty response from Anthropic.',
      );
    }
    if (status < 200 || status >= 300) {
      final errText = await AiSseUtils.readStreamBody(body);
      throw AiSseUtils.classifyHttpError(status, errText);
    }

    final toolBuffers = <int, _AnthropicToolBuf>{};
    String? stopReason;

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
        if (dataStr.isEmpty) continue;

        Map<String, dynamic> json;
        try {
          final decoded = jsonDecode(dataStr);
          if (decoded is! Map<String, dynamic>) continue;
          json = decoded;
        } catch (_) {
          continue;
        }

        final type = json['type'] as String? ?? '';
        if (type == 'error') {
          throw AiSseUtils.classifyHttpError(400, dataStr);
        }

        if (type == 'content_block_start') {
          final idx = (json['index'] as num?)?.toInt() ?? 0;
          final block = json['content_block'];
          if (block is Map<String, dynamic> && block['type'] == 'tool_use') {
            toolBuffers[idx] = _AnthropicToolBuf(
              id: (block['id'] as String?) ?? 'tool_$idx',
              name: (block['name'] as String?) ?? '',
            );
          }
        } else if (type == 'content_block_delta') {
          final idx = (json['index'] as num?)?.toInt() ?? 0;
          final delta = json['delta'];
          if (delta is Map<String, dynamic>) {
            final dType = delta['type'] as String? ?? '';
            if (dType == 'text_delta') {
              final txt = delta['text'] as String? ?? '';
              if (txt.isNotEmpty) yield AiStreamChunk(textDelta: txt);
            } else if (dType == 'input_json_delta') {
              final partial = delta['partial_json'] as String? ?? '';
              toolBuffers[idx]?.jsonBuf.write(partial);
            }
          }
        } else if (type == 'message_delta') {
          final delta = json['delta'];
          if (delta is Map<String, dynamic>) {
            final sr = delta['stop_reason'] as String?;
            if (sr != null) stopReason = sr;
          }
        }
      }
    } on DioException catch (e) {
      throw AiSseUtils.classifyDioError(e);
    }

    final completedCalls = <AiToolCall>[];
    final sortedKeys = toolBuffers.keys.toList()..sort();
    for (final k in sortedKeys) {
      final b = toolBuffers[k]!;
      if (b.name.trim().isEmpty) continue;
      Map<String, dynamic> parsedArgs = const {};
      final raw = b.jsonBuf.toString().trim();
      if (raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) parsedArgs = decoded;
        } catch (_) {
          parsedArgs = {'_raw': raw};
        }
      }
      completedCalls.add(
        AiToolCall(
          id: b.id,
          name: b.name.trim(),
          arguments: parsedArgs,
        ),
      );
    }

    yield AiStreamChunk(
      toolCalls: completedCalls,
      isDone: true,
      finishReason: stopReason,
    );
  }

  @override
  Future<AiConnectionTestResult> testConnection({
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final response = await _dio.post<dynamic>(
        _endpoint(),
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
            ..._headers(),
            'Accept': 'application/json',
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

class _AnthropicToolBuf {
  final String id;
  final String name;
  final StringBuffer jsonBuf = StringBuffer();

  _AnthropicToolBuf({required this.id, required this.name});
}
