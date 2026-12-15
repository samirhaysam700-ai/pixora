import 'package:freezed_annotation/freezed_annotation.dart';

part 'ai_models.freezed.dart';
part 'ai_models.g.dart';

/// Supported BYOM (Bring-Your-Own-Model) providers.
@JsonEnum()
enum AiProviderKind {
  openaiCompatible,
  gemini,
  anthropic,
  custom,
}

@JsonEnum()
enum AiMessageRole {
  system,
  user,
  assistant,
  tool,
}

@JsonEnum()
enum AiPlanStepStatus {
  pending,
  running,
  done,
  failed,
  cancelled,
  awaitingConfirmation,
}

@JsonEnum()
enum AiErrorKind {
  none,
  noApiKey,
  unauthorized,
  rateLimit,
  network,
  timeout,
  invalidResponse,
  cancelled,
  serverError,
}

/// Role of a user-attached image inside an AI Copilot chat message.
@JsonEnum()
enum AiAttachmentRole {
  /// Photo or asset to insert directly into the user's design.
  asset,

  /// Reference design image whose layout, colors, and style the AI should recreate.
  reference,
}

@freezed
class AiChatAttachment with _$AiChatAttachment {
  const factory AiChatAttachment({
    required String id,
    required String localPath,
    @Default(AiAttachmentRole.asset) AiAttachmentRole role,
    @Default('') String label,
    @Default(0) int width,
    @Default(0) int height,
  }) = _AiChatAttachment;

  factory AiChatAttachment.fromJson(Map<String, dynamic> json) =>
      _$AiChatAttachmentFromJson(json);
}

/// Non-secret user configuration stored in local Hive settings.
/// API keys are NEVER stored here — they live exclusively in FlutterSecureStorage.
@freezed
class AiProviderConfig with _$AiProviderConfig {
  const factory AiProviderConfig({
    @Default(AiProviderKind.openaiCompatible) AiProviderKind providerKind,
    @Default('gpt-4o-mini') String modelName,
    @Default('https://api.openai.com/v1') String baseUrl,
    @Default(<String, String>{}) Map<String, String> customHeaders,
    @Default(true) bool allowImagePreview,
    @Default(true) bool confirmDestructive,
    @Default(25) int maxSteps,
    @Default(60) int timeoutSeconds,
  }) = _AiProviderConfig;

  factory AiProviderConfig.fromJson(Map<String, dynamic> json) =>
      _$AiProviderConfigFromJson(json);
}

@freezed
class AiToolCall with _$AiToolCall {
  const factory AiToolCall({
    required String id,
    required String name,
    @Default(<String, dynamic>{}) Map<String, dynamic> arguments,
    @Default('') String thoughtSignature,
  }) = _AiToolCall;

  factory AiToolCall.fromJson(Map<String, dynamic> json) =>
      _$AiToolCallFromJson(json);
}

@freezed
class AiToolResult with _$AiToolResult {
  const factory AiToolResult({
    required String toolCallId,
    required String toolName,
    required bool success,
    @Default('') String summary,
    @Default(<String, dynamic>{}) Map<String, dynamic> data,
    String? error,
    @Default(<String>[]) List<String> createdLayerIds,
  }) = _AiToolResult;

  factory AiToolResult.fromJson(Map<String, dynamic> json) =>
      _$AiToolResultFromJson(json);
}

@freezed
class AiPlanStep with _$AiPlanStep {
  const factory AiPlanStep({
    required String id,
    required String title,
    String? toolName,
    @Default(AiPlanStepStatus.pending) AiPlanStepStatus status,
    String? detail,
  }) = _AiPlanStep;

  factory AiPlanStep.fromJson(Map<String, dynamic> json) =>
      _$AiPlanStepFromJson(json);
}

@freezed
class AiChatMessage with _$AiChatMessage {
  const factory AiChatMessage({
    required String id,
    required AiMessageRole role,
    @Default('') String content,
    required DateTime timestamp,
    @Default(<AiToolCall>[]) List<AiToolCall> toolCalls,
    @Default(<AiToolResult>[]) List<AiToolResult> toolResults,
    @Default(<AiPlanStep>[]) List<AiPlanStep> planSteps,
    @Default(<AiChatAttachment>[]) List<AiChatAttachment> attachments,
    @Default(false) bool hasAttachedImage,
    @Default(false) bool isError,
    @Default(AiErrorKind.none) AiErrorKind errorKind,
  }) = _AiChatMessage;

  factory AiChatMessage.fromJson(Map<String, dynamic> json) =>
      _$AiChatMessageFromJson(json);
}

/// Incremental SSE event emitted by an [AiProvider] during streaming `chat()`.
class AiStreamChunk {
  final String textDelta;
  final List<AiToolCall> toolCalls;
  final bool isDone;
  final String? finishReason;

  const AiStreamChunk({
    this.textDelta = '',
    this.toolCalls = const [],
    this.isDone = false,
    this.finishReason,
  });
}

class AiConnectionTestResult {
  final bool ok;
  final String message;
  final int? latencyMs;

  const AiConnectionTestResult({
    required this.ok,
    required this.message,
    this.latencyMs,
  });
}

class AiProviderException implements Exception {
  final AiErrorKind kind;
  final String message;
  final int? statusCode;

  const AiProviderException({
    required this.kind,
    required this.message,
    this.statusCode,
  });

  bool get isRetryable =>
      kind == AiErrorKind.rateLimit ||
      kind == AiErrorKind.network ||
      kind == AiErrorKind.timeout ||
      kind == AiErrorKind.serverError;

  @override
  String toString() => 'AiProviderException($kind, status=$statusCode): $message';
}
