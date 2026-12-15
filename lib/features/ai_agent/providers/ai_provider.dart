import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/ai_models.dart';

/// Pure JSON-Schema descriptor for an editor tool passed to any [AiProvider].
class AiToolSpec {
  final String name;
  final String description;
  final Map<String, dynamic> parameters;

  const AiToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
  });
}

/// Vision image passed alongside a user message (canvas preview, reference design, or user asset).
class AiVisionImage {
  final String base64Jpeg;
  final String caption;

  const AiVisionImage({
    required this.base64Jpeg,
    this.caption = '',
  });
}

/// Abstract Bring-Your-Own-Model provider interface with streaming SSE chat.
abstract class AiProvider {
  String get id;

  /// Streams assistant text deltas and tool calls for the given conversation.
  /// If [visionImages] or [imageBase64Jpeg] are provided, attaches them to the most recent user turn.
  Stream<AiStreamChunk> chat({
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    String? systemPrompt,
    String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
    CancelToken? cancelToken,
  });

  /// Sends a lightweight probe request to verify the key, endpoint, and model.
  Future<AiConnectionTestResult> testConnection({CancelToken? cancelToken});
}

/// Shared SSE (Server-Sent Events) & Dio error utilities for all providers.
class AiSseUtils {
  AiSseUtils._();

  /// Decodes a `ResponseBody` byte stream into complete UTF-8 lines.
  static Stream<String> decodeLines(Stream<Uint8List> byteStream) {
    return byteStream
        .map<List<int>>((chunk) => chunk)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
  }

  /// Safely builds a Dio instance with timeouts and NO header/key logging.
  static Dio createDio({required int timeoutSeconds}) {
    final safeTimeout = timeoutSeconds.clamp(10, 180);
    return Dio(
      BaseOptions(
        connectTimeout: Duration(seconds: safeTimeout.clamp(10, 30)),
        sendTimeout: Duration(seconds: safeTimeout),
        receiveTimeout: Duration(seconds: safeTimeout),
        validateStatus: (_) => true,
      ),
    );
  }

  /// Classifies a non-200 HTTP response without ever exposing secrets.
  static AiProviderException classifyHttpError(
    int statusCode,
    String rawBody,
  ) {
    String detail = rawBody.trim();
    if (detail.length > 260) {
      detail = '${detail.substring(0, 260)}...';
    }
    try {
      final parsed = jsonDecode(rawBody);
      if (parsed is Map<String, dynamic>) {
        final err = parsed['error'];
        if (err is Map && err['message'] is String) {
          detail = err['message'] as String;
        } else if (err is String) {
          detail = err;
        } else if (parsed['message'] is String) {
          detail = parsed['message'] as String;
        }
      }
    } catch (_) {}

    if (statusCode == 401 || statusCode == 403) {
      return AiProviderException(
        kind: AiErrorKind.unauthorized,
        statusCode: statusCode,
        message: detail.isNotEmpty ? detail : 'Invalid API key or unauthorized ($statusCode).',
      );
    }
    if (statusCode == 429) {
      return AiProviderException(
        kind: AiErrorKind.rateLimit,
        statusCode: statusCode,
        message: detail.isNotEmpty ? detail : 'Rate limit reached (429).',
      );
    }
    if (statusCode >= 500) {
      return AiProviderException(
        kind: AiErrorKind.serverError,
        statusCode: statusCode,
        message: detail.isNotEmpty ? detail : 'Provider server error ($statusCode).',
      );
    }
    return AiProviderException(
      kind: AiErrorKind.invalidResponse,
      statusCode: statusCode,
      message: detail.isNotEmpty ? detail : 'Provider returned HTTP $statusCode.',
    );
  }

  /// Converts a [DioException] into a typed [AiProviderException].
  static AiProviderException classifyDioError(DioException e) {
    if (e.type == DioExceptionType.cancel || CancelToken.isCancel(e)) {
      return const AiProviderException(
        kind: AiErrorKind.cancelled,
        message: 'Request cancelled by user.',
      );
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return const AiProviderException(
        kind: AiErrorKind.timeout,
        message: 'Request timed out. Please retry or check your network.',
      );
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.badCertificate) {
      return AiProviderException(
        kind: AiErrorKind.network,
        message: e.message ?? 'Network connection failed.',
      );
    }
    final status = e.response?.statusCode;
    if (status != null) {
      return classifyHttpError(status, '${e.response?.data ?? ''}');
    }
    return AiProviderException(
      kind: AiErrorKind.network,
      message: e.message ?? 'Unexpected network error.',
    );
  }

  /// Reads an entire streamed error body safely.
  static Future<String> readStreamBody(ResponseBody body) async {
    final chunks = <int>[];
    await for (final part in body.stream) {
      chunks.addAll(part);
      if (chunks.length > 8192) break;
    }
    return utf8.decode(chunks, allowMalformed: true);
  }
}
