import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../editor/providers/custom_fonts_provider.dart';
import '../../editor/providers/editor_provider.dart';
import '../models/ai_models.dart';
import '../providers/ai_model_catalog_service.dart';
import '../providers/ai_provider.dart';
import '../providers/ai_provider_factory.dart';
import '../providers/warda_free_ai_provider.dart';
import '../settings/ai_settings_provider.dart';
import '../tools/ai_creative_studio_service.dart';
import '../tools/editor_state_serializer.dart';
import '../tools/tool_registry.dart';
import 'ai_system_prompt.dart';

class PendingToolConfirmation {
  final AiToolCall toolCall;
  final String displayLabel;
  final Completer<bool> completer;

  PendingToolConfirmation({
    required this.toolCall,
    required this.displayLabel,
    required this.completer,
  });
}

class AgentState {
  final String projectId;
  final List<AiChatMessage> messages;
  final bool isRunning;
  final String streamingText;
  final List<AiPlanStep> activePlanSteps;
  final PendingToolConfirmation? pendingConfirmation;
  final AiErrorKind lastErrorKind;
  final String? lastErrorMessage;
  final bool lastRunCanUndo;
  final int currentStep;
  final String? activeModelName;

  const AgentState({
    this.projectId = '',
    this.messages = const [],
    this.isRunning = false,
    this.streamingText = '',
    this.activePlanSteps = const [],
    this.pendingConfirmation,
    this.lastErrorKind = AiErrorKind.none,
    this.lastErrorMessage,
    this.lastRunCanUndo = false,
    this.currentStep = 0,
    this.activeModelName,
  });

  AgentState copyWith({
    String? projectId,
    List<AiChatMessage>? messages,
    bool? isRunning,
    String? streamingText,
    List<AiPlanStep>? activePlanSteps,
    PendingToolConfirmation? pendingConfirmation,
    bool clearConfirmation = false,
    AiErrorKind? lastErrorKind,
    String? lastErrorMessage,
    bool clearError = false,
    bool? lastRunCanUndo,
    int? currentStep,
    String? activeModelName,
  }) {
    return AgentState(
      projectId: projectId ?? this.projectId,
      messages: messages ?? this.messages,
      isRunning: isRunning ?? this.isRunning,
      streamingText: streamingText ?? this.streamingText,
      activePlanSteps: activePlanSteps ?? this.activePlanSteps,
      pendingConfirmation: clearConfirmation
          ? null
          : (pendingConfirmation ?? this.pendingConfirmation),
      lastErrorKind:
          clearError ? AiErrorKind.none : (lastErrorKind ?? this.lastErrorKind),
      lastErrorMessage:
          clearError ? null : (lastErrorMessage ?? this.lastErrorMessage),
      lastRunCanUndo: lastRunCanUndo ?? this.lastRunCanUndo,
      currentStep: currentStep ?? this.currentStep,
      activeModelName: activeModelName ?? this.activeModelName,
    );
  }
}

typedef ProviderBuilder = Future<({AiProvider provider, AiProviderConfig config, String apiKey})>
    Function();

typedef FallbackProviderBuilder = Future<AiProvider?> Function(
  AiProviderConfig fallbackConfig,
);

typedef DestructiveConfirmCallback = Future<bool> Function(
  AiToolCall call,
  String displayLabel,
);

/// Orchestrates the autonomous multi-step AI Copilot tool-calling loop:
/// - Streams model responses & parses `<plan>` checklists
/// - Validates & executes up to 25 tool calls sequentially with live canvas animation
/// - Wraps the entire run in ONE undo group (`beginUndoGroup` / `commitUndoGroup`)
/// - Handles retry with exponential backoff, per-call timeouts, cancellation,
///   destructive confirmations, and per-project chat persistence.
class AgentController extends StateNotifier<AgentState> {
  static const String _chatBoxName = 'warda_ai_chats';
  static const int hardMaxSteps = 25;

  final EditorNotifier _editor;
  final ToolRegistry _registry;
  final ProviderBuilder _providerBuilder;
  final FallbackProviderBuilder? _fallbackProviderBuilder;
  final List<String> Function()? _extraFontsBuilder;
  final Future<String> Function()? _geminiApiKeyReader;
  final bool _persistHistory;
  final Duration _stepVisualDelay;
  final List<Duration> _retryDelays;

  CancelToken? _cancelToken;
  bool _stoppedByUser = false;

  AgentController({
    required EditorNotifier editor,
    required ToolRegistry registry,
    required ProviderBuilder providerBuilder,
    FallbackProviderBuilder? fallbackProviderBuilder,
    List<String> Function()? extraFontsBuilder,
    Future<String> Function()? geminiApiKeyReader,
    bool persistHistory = true,
    Duration stepVisualDelay = const Duration(milliseconds: 110),
    List<Duration> retryDelays = const [
      Duration(milliseconds: 600),
      Duration(milliseconds: 1500),
    ],
  })  : _editor = editor,
        _registry = registry,
        _providerBuilder = providerBuilder,
        _fallbackProviderBuilder = fallbackProviderBuilder,
        _extraFontsBuilder = extraFontsBuilder,
        _geminiApiKeyReader = geminiApiKeyReader,
        _persistHistory = persistHistory,
        _stepVisualDelay = stepVisualDelay,
        _retryDelays = retryDelays,
        super(AgentState(projectId: editor.currentState.projectId));

  ToolRegistry get registry => _registry;

  Future<Box<String>?> _openChatBox() async {
    if (!_persistHistory) return null;
    try {
      if (Hive.isBoxOpen(_chatBoxName)) return Hive.box<String>(_chatBoxName);
      return await Hive.openBox<String>(_chatBoxName);
    } catch (_) {
      return null;
    }
  }

  /// Loads saved chat history for [projectId] (switching cleanly between projects).
  Future<void> syncProject(String projectId) async {
    if (projectId == state.projectId && state.messages.isNotEmpty) return;
    if (state.isRunning) stop();

    final loaded = <AiChatMessage>[];
    final box = await _openChatBox();
    if (box != null) {
      final raw = box.get(projectId);
      if (raw != null && raw.isNotEmpty) {
        try {
          final list = jsonDecode(raw);
          if (list is List) {
            for (final item in list) {
              if (item is Map<String, dynamic>) {
                loaded.add(AiChatMessage.fromJson(item));
              }
            }
          }
        } catch (_) {}
      }
    }
    if (!mounted) return;
    state = AgentState(
      projectId: projectId,
      messages: loaded,
    );
  }

  Future<void> _saveHistory() async {
    final box = await _openChatBox();
    if (box == null || state.projectId.isEmpty) return;
    try {
      final trimmed = state.messages.length > 60
          ? state.messages.sublist(state.messages.length - 60)
          : state.messages;
      await box.put(
        state.projectId,
        jsonEncode(trimmed.map((m) => m.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Clears chat history for the active project and starts fresh.
  Future<void> newChat() async {
    if (state.isRunning) stop();
    final pid = _editor.currentState.projectId;
    state = AgentState(projectId: pid);
    final box = await _openChatBox();
    if (box != null && pid.isNotEmpty) {
      await box.delete(pid);
    }
  }

  /// Stops an active AI agent run immediately.
  void stop() {
    _stoppedByUser = true;
    try {
      _cancelToken?.cancel('Stopped by user');
    } catch (_) {}
    _cancelToken = null;
    final pending = state.pendingConfirmation;
    if (pending != null && !pending.completer.isCompleted) {
      pending.completer.complete(false);
    }
    if (mounted) {
      final updatedSteps = state.activePlanSteps
          .map(
            (s) => s.status == AiPlanStepStatus.running ||
                    s.status == AiPlanStepStatus.awaitingConfirmation
                ? s.copyWith(status: AiPlanStepStatus.cancelled)
                : s,
          )
          .toList();
      state = state.copyWith(
        isRunning: false,
        streamingText: '',
        activePlanSteps: updatedSteps,
        clearConfirmation: true,
      );
    }
  }

  /// Resolves an inline destructive action confirmation from the UI.
  void resolveConfirmation(bool approved) {
    final pending = state.pendingConfirmation;
    if (pending != null && !pending.completer.isCompleted) {
      pending.completer.complete(approved);
    }
    if (mounted) {
      state = state.copyWith(clearConfirmation: true);
    }
  }

  void clearError() {
    if (state.lastErrorKind != AiErrorKind.none) {
      state = state.copyWith(clearError: true);
    }
  }

  /// Strips internal model thought artifacts (such as leaked `sylthought` or
  /// `<thought>...</thought>` tags emitted by lightweight preview models).
  static String sanitizeModelText(String rawText) {
    var cleaned = rawText
        .replaceAll(RegExp(r'<thought>[\s\S]*?(?:</thought>|$)', caseSensitive: false), '')
        .replaceAll(RegExp(r'<thinking>[\s\S]*?(?:</thinking>|$)', caseSensitive: false), '')
        .trim();
    cleaned = cleaned.replaceFirst(
      RegExp(r'^(?:sylthought|thought|thinking)\s*[:\-–—]?\s*', caseSensitive: false),
      '',
    );
    return cleaned.trim();
  }

  /// Parses `<plan>...</plan>` bullet items emitted by the model into checklist steps.
  static ({List<AiPlanStep> steps, String cleanedText}) extractPlanSteps(
    String rawText,
  ) {
    final re = RegExp(r'<plan>([\s\S]*?)</plan>', caseSensitive: false);
    final match = re.firstMatch(rawText);
    if (match == null) {
      return (steps: const [], cleanedText: sanitizeModelText(rawText));
    }
    final inner = match.group(1) ?? '';
    final lines = inner
        .split('\n')
        .map((l) => l.trim().replaceFirst(RegExp(r'^[-*•\d.)]+\s*'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final steps = <AiPlanStep>[];
    for (int i = 0; i < lines.length; i++) {
      steps.add(
        AiPlanStep(
          id: 'plan_$i',
          title: lines[i],
          status: AiPlanStepStatus.pending,
        ),
      );
    }
    final cleaned = sanitizeModelText(rawText.replaceFirst(re, ''));
    return (steps: steps, cleanedText: cleaned);
  }

  /// Executes a complete user prompt (plus optional reference/asset image attachments)
  /// through the autonomous tool-calling loop.
  Future<void> sendMessage(
    String userText, {
    List<AiChatAttachment> attachments = const [],
    GlobalKey? canvasBoundaryKey,
    EditorToolHooks hooks = const EditorToolHooks(),
    bool isAr = false,
    DestructiveConfirmCallback? confirmOverride,
  }) async {
    final trimmed = userText.trim();
    if ((trimmed.isEmpty && attachments.isEmpty) || state.isRunning) return;

    final pid = _editor.currentState.projectId;
    if (pid != state.projectId) {
      await syncProject(pid);
    }

    _stoppedByUser = false;
    _cancelToken = CancelToken();

    AiProvider provider;
    AiProviderConfig config;
    String apiKey;
    try {
      final built = await _providerBuilder();
      provider = built.provider;
      config = built.config;
      apiKey = built.apiKey;
    } on AiProviderException catch (e) {
      state = state.copyWith(
        lastErrorKind: e.kind,
        lastErrorMessage: e.message,
      );
      return;
    }

    // Build vision images: current canvas preview (if permitted) + all newly attached images
    final visionImages = <AiVisionImage>[];
    final referenceVisionImages = <AiVisionImage>[];
    String? previewB64;
    final isGitHubModels =
        config.baseUrl.toLowerCase().contains('models.github.ai') ||
        config.baseUrl.toLowerCase().contains('models.inference.ai.azure.com');

    if (config.allowImagePreview && canvasBoundaryKey != null) {
      previewB64 = await EditorStateSerializer.captureCanvasPreviewBase64(
        canvasBoundaryKey,
        maxDim: isGitHubModels ? 512 : 1024,
      );
    }
    final hasExplicitRef =
        attachments.any((a) => a.role == AiAttachmentRole.reference);
    final inferSingleAsRef = !hasExplicitRef &&
        attachments.length == 1 &&
        _looksLikeCloneRequest(trimmed);
    final effectiveAttachments = inferSingleAsRef
        ? [
            attachments.first.copyWith(
              role: AiAttachmentRole.reference,
              label: isAr ? 'تصميم مرجعي' : 'Reference Design',
            ),
          ]
        : attachments;

    for (final att in effectiveAttachments) {
      final b64 = await AiCreativeStudioService.encodeImageForVision(
        att.localPath,
        maxDim: 1024,
      );
      if (b64 != null && b64.isNotEmpty) {
        final isRef = att.role == AiAttachmentRole.reference;
        final caption = isRef
            ? '[Reference Design Image (${att.id}, ${att.width}x${att.height}): CLONE THIS 1:1! STEP 1 (MANDATORY): Call clone_reference_design_1to1(attachmentId: "${att.id}") FIRST! It extracts the real clean background, ALL exact empty photo frames (auto-filling any attached user photos!), and crisp HD transparent cutouts of EVERY Arabic/English quote card, moon, heart & sticker at exact 1:1 positions in under 1 second! STEP 2: ONLY if the user ALSO asked to replace/modify a specific phrase, sticker, moon, color, or background, surgically edit/replace ONLY that specific layer using search_picsart / search_pinterest / add_text — NEVER destroy or hand-rebuild the 1:1 clone!]'
            : '[User Asset Photo (${att.id}, ${att.width}x${att.height}): Place this photo cleanly inside a framed slot via clone_reference_design_1to1 (auto-fills!) / build_pro_design / arrange_photos_layout / place_attached_image(attachmentId: "${att.id}", ...)]';
        final imgObj = AiVisionImage(base64Jpeg: b64, caption: caption);
        visionImages.add(imgObj);
        if (isRef) referenceVisionImages.add(imgObj);
      }
    }

    final effectiveText = trimmed.isNotEmpty
        ? trimmed
        : (isAr
            ? 'استخدم الصور المرفقة لتصميم عمل احترافي.'
            : 'Use the attached images to create a professional design.');

    final userMsg = AiChatMessage(
      id: const Uuid().v4(),
      role: AiMessageRole.user,
      content: effectiveText,
      timestamp: DateTime.now(),
      attachments: effectiveAttachments,
      hasAttachedImage: previewB64 != null || visionImages.isNotEmpty,
    );

    final runMessages = [...state.messages, userMsg];

    // Collect every attachment from the conversation so follow-up messages can reuse earlier photos too!
    final allSessionAttachments = <AiChatAttachment>[
      for (final m in runMessages) ...m.attachments,
    ];

    state = state.copyWith(
      messages: runMessages,
      isRunning: true,
      streamingText: '',
      activePlanSteps: const [],
      clearError: true,
      clearConfirmation: true,
      currentStep: 0,
      activeModelName: config.modelName,
    );
    await _saveHistory();

    final maxSteps = config.maxSteps.clamp(1, hardMaxSteps);
    String savedGeminiKey = '';
    if (config.providerKind == AiProviderKind.gemini && apiKey.isNotEmpty) {
      savedGeminiKey = apiKey;
    } else if (_geminiApiKeyReader != null) {
      try {
        savedGeminiKey = (await _geminiApiKeyReader()).trim();
      } catch (_) {}
    }
    final toolCtx = ToolExecutionContext(
      editor: _editor,
      hooks: hooks,
      isAr: isAr,
      attachments: allSessionAttachments,
      providerConfig: config,
      providerApiKey: apiKey,
      geminiApiKey: savedGeminiKey,
    );

    bool anyMutation = false;
    int visualSelfChecks = 0;
    List<AiVisionImage> pendingTurnVision = visionImages;
    String? pendingTurnCanvasB64 = previewB64;
    _editor.beginUndoGroup();

    try {
      for (int step = 1; step <= maxSteps; step++) {
        if (_stoppedByUser || !mounted) break;
        state = state.copyWith(currentStep: step, streamingText: '');

        // Refresh serialized editor state each turn so the model sees every edit!
        // For GitHub Models' 8K free-tier input budget, omit bulky catalogs & trim older turns.
        final stateJson = EditorStateSerializer.serialize(
          _editor.currentState,
          extraFonts: _extraFontsBuilder?.call() ?? const [],
          includeCatalogs: step == 1 && !isGitHubModels,
        );
        final hasVisualThisTurn = pendingTurnCanvasB64 != null ||
            pendingTurnVision.isNotEmpty;
        final activeRefThisTurn = referenceVisionImages.isNotEmpty ||
            (_looksLikeCloneRequest(trimmed) &&
                allSessionAttachments.isNotEmpty);
        final systemPrompt = AiSystemPrompt.build(
          editorStateJson: stateJson,
          isAr: isAr,
          hasImageAttached: hasVisualThisTurn,
          sessionAttachments: allSessionAttachments,
          activeReferenceInCurrentTurn: activeRefThisTurn,
        );

        final turnMessages = isGitHubModels && state.messages.length > 8
            ? state.messages.sublist(state.messages.length - 8)
            : state.messages;

        final turnResult = await _streamTurnWithFreeFallback(
          provider: provider,
          config: config,
          messages: turnMessages,
          tools: _registry.specs,
          systemPrompt: systemPrompt,
          imageBase64Jpeg: pendingTurnCanvasB64,
          visionImages: pendingTurnVision,
        );
        // Consume one-shot visual attachments after sending this turn
        pendingTurnCanvasB64 = null;
        pendingTurnVision = const [];
        provider = turnResult.provider;
        config = turnResult.config;
        final turn = turnResult.turn;

        if (_stoppedByUser || !mounted) break;

        // Parse any <plan> checklist from model output
        final extracted = extractPlanSteps(turn.text);
        if (extracted.steps.isNotEmpty && state.activePlanSteps.isEmpty) {
          state = state.copyWith(activePlanSteps: extracted.steps);
        }

        // Case A: Model returned final answer (no tool calls)
        if (turn.toolCalls.isEmpty) {
          // NEVER falsely claim "Done!" when the provider returned empty text AND zero tools ran!
          if (extracted.cleanedText.isEmpty && !anyMutation) {
            final emptyErr = isAr
                ? 'لم يُرجع النموذج أي تعديل أو استجابة (تحقق من صلاحية مفتاح API مثل models:read في GitHub، أو جرّب نموذجاً آخر مثل Gemini أو مساعد وردة المجاني ⚡).'
                : 'The model returned an empty response without calling any tools. Check your API token permissions (e.g. models:read on GitHub) or try another model.';
            final errMsg = AiChatMessage(
              id: const Uuid().v4(),
              role: AiMessageRole.assistant,
              content: emptyErr,
              timestamp: DateTime.now(),
              isError: true,
              errorKind: AiErrorKind.invalidResponse,
            );
            state = state.copyWith(
              messages: [...state.messages, errMsg],
              isRunning: false,
              streamingText: '',
              lastErrorKind: AiErrorKind.invalidResponse,
              lastErrorMessage: emptyErr,
              lastRunCanUndo: false,
            );
            await _saveHistory();
            return;
          }

          final finalAssistant = AiChatMessage(
            id: const Uuid().v4(),
            role: AiMessageRole.assistant,
            content: extracted.cleanedText.isNotEmpty
                ? extracted.cleanedText
                : (isAr ? 'تم تنفيذ المطلوب بنجاح ✓' : 'Done!'),
            timestamp: DateTime.now(),
            planSteps: state.activePlanSteps,
          );
          state = state.copyWith(
            messages: [...state.messages, finalAssistant],
            isRunning: false,
            streamingText: '',
            lastRunCanUndo: anyMutation,
          );
          await _saveHistory();
          return;
        }

        // Case B: Model requested 1+ tool calls -> append assistant turn, then execute
        final assistantToolTurn = AiChatMessage(
          id: const Uuid().v4(),
          role: AiMessageRole.assistant,
          content: extracted.cleanedText,
          timestamp: DateTime.now(),
          toolCalls: turn.toolCalls,
        );
        state = state.copyWith(
          messages: [...state.messages, assistantToolTurn],
          streamingText: '',
        );

        final results = <AiToolResult>[];
        for (final tc in turn.toolCalls) {
          if (_stoppedByUser || !mounted) break;

          final label = _registry.displayLabel(tc.name, tc.arguments, isAr: isAr);
          final stepId = 'step_${tc.id}';
          final nextSteps = List<AiPlanStep>.from(state.activePlanSteps);
          final existingPendingIdx = nextSteps.indexWhere(
            (s) => s.status == AiPlanStepStatus.pending && s.toolName == null,
          );

          int activeIdx;
          if (existingPendingIdx >= 0) {
            activeIdx = existingPendingIdx;
            nextSteps[activeIdx] = nextSteps[activeIdx].copyWith(
              toolName: tc.name,
              status: AiPlanStepStatus.running,
              detail: label,
            );
          } else {
            activeIdx = nextSteps.length;
            nextSteps.add(
              AiPlanStep(
                id: stepId,
                title: label,
                toolName: tc.name,
                status: AiPlanStepStatus.running,
              ),
            );
          }
          state = state.copyWith(activePlanSteps: nextSteps);

          // Confirm destructive actions if enabled (context-aware for full rebuilds!)
          if (config.confirmDestructive &&
              _registry.isDestructiveFor(
                tc.name,
                args: tc.arguments,
                state: _editor.currentState,
              )) {
            final awaitingSteps = List<AiPlanStep>.from(state.activePlanSteps);
            awaitingSteps[activeIdx] = awaitingSteps[activeIdx].copyWith(
              status: AiPlanStepStatus.awaitingConfirmation,
            );
            state = state.copyWith(activePlanSteps: awaitingSteps);

            bool allowed;
            if (confirmOverride != null) {
              allowed = await confirmOverride(tc, label);
            } else {
              final completer = Completer<bool>();
              state = state.copyWith(
                pendingConfirmation: PendingToolConfirmation(
                  toolCall: tc,
                  displayLabel: label,
                  completer: completer,
                ),
              );
              allowed = await completer.future;
            }

            if (_stoppedByUser || !mounted) break;

            if (!allowed) {
              final cancelledSteps = List<AiPlanStep>.from(state.activePlanSteps);
              cancelledSteps[activeIdx] = cancelledSteps[activeIdx].copyWith(
                status: AiPlanStepStatus.cancelled,
              );
              state = state.copyWith(
                activePlanSteps: cancelledSteps,
                clearConfirmation: true,
              );
              results.add(
                AiToolResult(
                  toolCallId: tc.id,
                  toolName: tc.name,
                  success: false,
                  error: 'User declined confirmation for destructive action "${tc.name}".',
                ),
              );
              continue;
            }

            final resumedSteps = List<AiPlanStep>.from(state.activePlanSteps);
            resumedSteps[activeIdx] = resumedSteps[activeIdx].copyWith(
              status: AiPlanStepStatus.running,
            );
            state = state.copyWith(
              activePlanSteps: resumedSteps,
              clearConfirmation: true,
            );
          }

          // Execute validated editor command
          final res = await _registry.execute(tc, toolCtx);
          results.add(res);
          if (res.success &&
              tc.name != 'list_layers' &&
              tc.name != 'list_filters' &&
              tc.name != 'search_pinterest' &&
              tc.name != 'search_picsart' &&
              tc.name != 'search_pixabay' &&
              tc.name != 'open_screen' &&
              tc.name != 'open_tool_panel') {
            anyMutation = true;
          }

          if (!mounted) break;
          final doneSteps = List<AiPlanStep>.from(state.activePlanSteps);
          if (activeIdx < doneSteps.length) {
            doneSteps[activeIdx] = doneSteps[activeIdx].copyWith(
              status: res.success
                  ? AiPlanStepStatus.done
                  : AiPlanStepStatus.failed,
              detail: res.success ? res.summary : res.error,
            );
          }
          state = state.copyWith(activePlanSteps: doneSteps);

          if (_stepVisualDelay > Duration.zero) {
            await Future<void>.delayed(_stepVisualDelay);
          }
        }

        if (_stoppedByUser || !mounted) break;

        final toolMsg = AiChatMessage(
          id: const Uuid().v4(),
          role: AiMessageRole.tool,
          timestamp: DateTime.now(),
          toolResults: results,
        );
        state = state.copyWith(messages: [...state.messages, toolMsg]);

        // LIVE VISUAL SELF-CRITIQUE (SCOPED BY MODE!):
        // - Full layout / reference rebuilds get up to 2 art-director self-checks.
        // - Targeted single-element edits get at most 1 strictly-scoped verification
        //   that FORBIDS touching or rebuilding unrelated existing layers!
        const fullLayoutTools = {
          'clone_reference_design_1to1',
          'build_pro_design',
          'arrange_photos_layout',
        };
        const targetedVisualTools = {
          'place_attached_image',
          'add_web_image',
          'create_custom_sticker',
          'generate_ai_image',
          'edit_photo_with_ai',
          'add_text',
          'add_shape',
          'move',
          'resize',
          'set_layer_frame',
          'set_background',
        };
        final didExact1to1Clone = results.any(
          (r) => r.success && r.toolName == 'clone_reference_design_1to1',
        );
        final didFullLayout = results.any(
          (r) => r.success && fullLayoutTools.contains(r.toolName),
        );
        final didTargetedVisual = results.any(
          (r) => r.success && targetedVisualTools.contains(r.toolName),
        );
        final isReferenceMode = referenceVisionImages.isNotEmpty;
        final liveDiag = EditorStateSerializer.computeLayoutDiagnostics(
          _editor.currentState,
        );
        final overlapCount = (liveDiag['overlappingCount'] as int?) ?? 0;
        final didMultiMoveResize = results
                .where(
                  (r) =>
                      r.success &&
                      (r.toolName == 'move' || r.toolName == 'resize'),
                )
                .length >=
            2;
        final isFullOrPolishMode =
            didFullLayout || isReferenceMode || didMultiMoveResize || overlapCount > 0;
        final maxChecksForMode =
            isReferenceMode ? 3 : (isFullOrPolishMode ? 2 : 1);

        if ((didFullLayout || didTargetedVisual) &&
            config.allowImagePreview &&
            canvasBoundaryKey != null &&
            visualSelfChecks < maxChecksForMode &&
            step < maxSteps) {
          await Future<void>.delayed(const Duration(milliseconds: 220));
          final afterB64 = await EditorStateSerializer.captureCanvasPreviewBase64(
            canvasBoundaryKey,
            maxDim: 1024,
          );
          if (afterB64 != null && afterB64.isNotEmpty) {
            visualSelfChecks++;
            final overlapNote = overlapCount > 0
                ? ' ⚠️ COLLISION ALERT: $overlapCount overlapping pair(s) still exist: ${jsonEncode(liveDiag['overlappingPairs'])}. Separate/resize them cleanly BEFORE replying!'
                : ' Layout collision check: CLEAN (0 overlaps).';
            final checkCaption = didExact1to1Clone
                ? '[UPDATED CANVAS AFTER 1:1 REFERENCE CLONE: The exact background, empty/filled photo frames, and HD transparent cutouts have been cloned 1:1 onto the canvas! DO NOT move, shrink, delete, or rebuild these 1:1 cloned elements unless the user explicitly asked to change a specific quote, sticker, color, or background, or a major element is clearly missing. If it already satisfies the user request cleanly, stop and reply concisely in their language now!]'
                : isReferenceMode
                    ? '[UPDATED CANVAS AFTER YOUR EDITS — Reference Match Check #$visualSelfChecks: Compare side-by-side against the Reference Design Image! Check background texture/color, exact photo slots/tilts/frames, verbatim phrases & matching font, and missing stickers/tape/florals.$overlapNote Fix ANY mismatch before finishing.]'
                    : isFullOrPolishMode
                        ? '[UPDATED CANVAS AFTER YOUR EDITS — Visual Polish Check #$visualSelfChecks: Inspect your rendered canvas honestly!$overlapNote Verify top/bottom quotes are centered (x=0.50) and NOT touching corner stickers, margins are symmetric, and nothing clips off-canvas. Keep all user elements (do not wipe), and fix any remaining overlap or misalignment before replying!]'
                        : '[UPDATED CANVAS AFTER YOUR TARGETED EDIT:$overlapNote Verify ONLY that the specific edit requested succeeded cleanly without changing unrelated layers. If clean, reply concisely now.]';
            pendingTurnVision = [
              AiVisionImage(
                base64Jpeg: afterB64,
                caption: checkCaption,
              ),
              ...referenceVisionImages,
            ];
          }
        }

        // Safety stop if we just hit maxSteps
        if (step == maxSteps) {
          final capMsg = AiChatMessage(
            id: const Uuid().v4(),
            role: AiMessageRole.assistant,
            content: isAr
                ? 'تم الوصول للحد الأقصى للخطوات ($maxSteps خطوة) وإيقاف التنفيذ بأمان.'
                : 'Reached the maximum limit of $maxSteps steps and stopped safely.',
            timestamp: DateTime.now(),
            planSteps: state.activePlanSteps,
          );
          state = state.copyWith(
            messages: [...state.messages, capMsg],
            isRunning: false,
            streamingText: '',
            lastRunCanUndo: anyMutation,
          );
          await _saveHistory();
        }
      }
    } on AiProviderException catch (e) {
      if (mounted) {
        if (e.kind == AiErrorKind.cancelled || _stoppedByUser) {
          state = state.copyWith(
            isRunning: false,
            streamingText: '',
            clearConfirmation: true,
            lastRunCanUndo: anyMutation,
          );
        } else {
          final errMsg = AiChatMessage(
            id: const Uuid().v4(),
            role: AiMessageRole.assistant,
            content: e.message,
            timestamp: DateTime.now(),
            isError: true,
            errorKind: e.kind,
          );
          state = state.copyWith(
            messages: [...state.messages, errMsg],
            isRunning: false,
            streamingText: '',
            lastErrorKind: e.kind,
            lastErrorMessage: e.message,
            clearConfirmation: true,
            lastRunCanUndo: anyMutation,
          );
          await _saveHistory();
        }
      }
    } catch (e) {
      if (mounted) {
        final errMsg = AiChatMessage(
          id: const Uuid().v4(),
          role: AiMessageRole.assistant,
          content: '$e',
          timestamp: DateTime.now(),
          isError: true,
          errorKind: AiErrorKind.invalidResponse,
        );
        state = state.copyWith(
          messages: [...state.messages, errMsg],
          isRunning: false,
          streamingText: '',
          lastErrorKind: AiErrorKind.invalidResponse,
          lastErrorMessage: '$e',
          clearConfirmation: true,
          lastRunCanUndo: anyMutation,
        );
        await _saveHistory();
      }
    } finally {
      // ALWAYS commit the single undo group so one Undo reverts everything done!
      _editor.commitUndoGroup(
        isAr ? 'مساعد الذكاء الاصطناعي' : 'AI Copilot Edit',
      );
      if (mounted && state.isRunning) {
        state = state.copyWith(
          isRunning: false,
          streamingText: '',
          clearConfirmation: true,
          lastRunCanUndo: anyMutation,
        );
      }
    }
  }

  /// Runs `_streamTurnWithRetry` and, if an OpenRouter `:free` or GitHub Models
  /// free model hits rate-limit (429) or temporary overload (503), automatically
  /// fails over through `AiModelCatalogService.freeFallbackChainFor(config)`.
  Future<({
    ({String text, List<AiToolCall> toolCalls}) turn,
    AiProvider provider,
    AiProviderConfig config,
  })> _streamTurnWithFreeFallback({
    required AiProvider provider,
    required AiProviderConfig config,
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    required String systemPrompt,
    required String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
  }) async {
    try {
      final turn = await _streamTurnWithRetry(
        provider: provider,
        messages: messages,
        tools: tools,
        systemPrompt: systemPrompt,
        imageBase64Jpeg: imageBase64Jpeg,
        visionImages: visionImages,
      );
      return (turn: turn, provider: provider, config: config);
    } on AiProviderException catch (firstError) {
      final canFallback = !_stoppedByUser &&
          _fallbackProviderBuilder != null &&
          (firstError.kind == AiErrorKind.rateLimit ||
              firstError.kind == AiErrorKind.serverError);
      if (!canFallback) rethrow;

      final candidates =
          AiModelCatalogService.freeFallbackChainFor(config).take(3).toList();
      if (candidates.isEmpty) rethrow;

      AiProviderException lastError = firstError;
      for (final nextModel in candidates) {
        if (_stoppedByUser || !mounted) break;
        final fallbackConfig = config.copyWith(modelName: nextModel);
        final fallbackProvider = await _fallbackProviderBuilder(fallbackConfig);
        if (fallbackProvider == null) continue;
        if (mounted) {
          state = state.copyWith(
            activeModelName: nextModel,
            streamingText: '',
          );
        }
        try {
          final turn = await _streamTurnWithRetry(
            provider: fallbackProvider,
            messages: messages,
            tools: tools,
            systemPrompt: systemPrompt,
            imageBase64Jpeg: imageBase64Jpeg,
            visionImages: visionImages,
          );
          return (
            turn: turn,
            provider: fallbackProvider,
            config: fallbackConfig,
          );
        } on AiProviderException catch (e) {
          lastError = e;
          if (e.kind != AiErrorKind.rateLimit &&
              e.kind != AiErrorKind.serverError) {
            rethrow;
          }
        }
      }
      throw lastError;
    }
  }

  /// Calls `provider.chat` with exponential backoff retry on transient errors.
  Future<({String text, List<AiToolCall> toolCalls})> _streamTurnWithRetry({
    required AiProvider provider,
    required List<AiChatMessage> messages,
    required List<AiToolSpec> tools,
    required String systemPrompt,
    required String? imageBase64Jpeg,
    List<AiVisionImage> visionImages = const [],
  }) async {
    int attempt = 0;
    while (true) {
      try {
        final textBuf = StringBuffer();
        final calls = <AiToolCall>[];
        await for (final chunk in provider.chat(
          messages: messages,
          tools: tools,
          systemPrompt: systemPrompt,
          imageBase64Jpeg: imageBase64Jpeg,
          visionImages: visionImages,
          cancelToken: _cancelToken,
        )) {
          if (_stoppedByUser || !mounted) {
            throw const AiProviderException(
              kind: AiErrorKind.cancelled,
              message: 'Cancelled',
            );
          }
          if (chunk.textDelta.isNotEmpty) {
            textBuf.write(chunk.textDelta);
            final display = sanitizeModelText(
              textBuf
                  .toString()
                  .replaceAll(RegExp(r'<plan>[\s\S]*?(?:</plan>|$)'), ''),
            );
            state = state.copyWith(streamingText: display);
          }
          if (chunk.toolCalls.isNotEmpty) {
            calls.addAll(chunk.toolCalls);
          }
        }
        return (text: textBuf.toString(), toolCalls: calls);
      } on AiProviderException catch (e) {
        if (!e.isRetryable ||
            _stoppedByUser ||
            attempt >= _retryDelays.length) {
          rethrow;
        }
        await Future<void>.delayed(_retryDelays[attempt]);
        attempt++;
      }
    }
  }

  static bool _looksLikeCloneRequest(String text) {
    final lower = text.toLowerCase();
    const keywords = [
      'زي الصورة',
      'زي الصوره',
      'زيه',
      'زيها',
      'زي ده',
      'زي دي',
      'نفس التصميم',
      'نفس الصورة',
      'نفس الصوره',
      'نفس الشكل',
      'محاكاة',
      'محاكاه',
      'حاك',
      'قلد',
      'اعمل زيه',
      'اعمل زيها',
      'صمم زيه',
      'صمم زيها',
      'شبه ده',
      'شبه دي',
      'فكك',
      'قطعها',
      'قطّعها',
      'clone',
      'recreate',
      'copy this',
      'same design',
      'like this',
      'deconstruct',
      'reference',
    ];
    for (final kw in keywords) {
      if (lower.contains(kw)) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }
}

final aiToolRegistryProvider = Provider<ToolRegistry>((ref) => ToolRegistry());

final agentControllerProvider =
    StateNotifierProvider<AgentController, AgentState>((ref) {
  final editor = ref.read(editorProvider.notifier);
  final registry = ref.read(aiToolRegistryProvider);
  return AgentController(
    editor: editor,
    registry: registry,
    extraFontsBuilder: () =>
        ref.read(customFontsProvider).map((f) => f.familyName).toList(),
    geminiApiKeyReader: () => ref
        .read(aiSettingsRepositoryProvider)
        .readApiKey(AiProviderKind.gemini),
    providerBuilder: () async {
      final settingsNotifier = ref.read(aiSettingsProvider.notifier);
      final config = ref.read(aiSettingsProvider).config;
      if (WardaFreeAiProvider.isBuiltInConfig(config)) {
        return (
          provider: WardaFreeAiProvider(),
          config: config,
          apiKey: '',
        );
      }
      final apiKey = (await settingsNotifier.readCurrentApiKey()).trim();
      final isLocal = config.baseUrl.contains('localhost') ||
          config.baseUrl.contains('127.0.0.1');
      if (apiKey.isEmpty && !isLocal) {
        // Never block a new user with a "No API key" wall — run Warda AI Free ⚡ automatically!
        return (
          provider: WardaFreeAiProvider(),
          config: config.copyWith(
            providerKind: AiProviderKind.custom,
            modelName: WardaFreeAiProvider.builtInModelId,
            baseUrl: WardaFreeAiProvider.builtInEndpoint,
          ),
          apiKey: '',
        );
      }
      final provider = AiProviderFactory.create(
        config: config,
        apiKey: apiKey,
      );
      return (provider: provider, config: config, apiKey: apiKey);
    },
    fallbackProviderBuilder: (fallbackConfig) async {
      final settingsNotifier = ref.read(aiSettingsProvider.notifier);
      final apiKey = (await settingsNotifier.readCurrentApiKey()).trim();
      return AiProviderFactory.create(
        config: fallbackConfig,
        apiKey: apiKey,
      );
    },
  );
});
