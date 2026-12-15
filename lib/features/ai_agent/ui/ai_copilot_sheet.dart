import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/providers/editor_provider.dart';
import '../agent/agent_controller.dart';
import '../models/ai_models.dart';
import '../providers/warda_free_ai_provider.dart';
import '../settings/ai_settings_provider.dart';
import '../settings/ai_settings_screen.dart';
import '../tools/ai_creative_studio_service.dart';
import '../tools/tool_registry.dart';
import 'ai_model_picker_sheet.dart';

/// Draggable glassmorphism AI Copilot bottom sheet (half & full height)
/// with live streaming responses, ticking plan checklist, tool-call cards,
/// inline destructive confirmations, quick suggestion chips, and AR/EN voice input.
class AiCopilotSheet extends ConsumerStatefulWidget {
  final GlobalKey canvasBoundaryKey;
  final EditorToolHooks hooks;

  const AiCopilotSheet({
    super.key,
    required this.canvasBoundaryKey,
    required this.hooks,
  });

  static Future<void> show(
    BuildContext context, {
    required GlobalKey canvasBoundaryKey,
    required EditorToolHooks hooks,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.22),
      builder: (_) => AiCopilotSheet(
        canvasBoundaryKey: canvasBoundaryKey,
        hooks: hooks,
      ),
    );
  }

  @override
  ConsumerState<AiCopilotSheet> createState() => _AiCopilotSheetState();
}

class _AiCopilotSheetState extends ConsumerState<AiCopilotSheet> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final ImagePicker _picker = ImagePicker();

  final List<AiChatAttachment> _pendingAttachments = [];
  bool _isPreparingAttachments = false;
  int _attCounter = 0;
  bool _planExpanded = false;

  SpeechToText? _speech;
  bool _isListening = false;
  bool _speechSupported = false;

  @override
  void initState() {
    super.initState();
    _speechSupported =
        !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);
    final pid = ref.read(editorProvider).projectId;
    Future.microtask(() {
      ref.read(agentControllerProvider.notifier).syncProject(pid);
    });
  }

  @override
  void dispose() {
    try {
      _speech?.stop();
    } catch (_) {}
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollCtrl.hasClients && _scrollCtrl.offset > 0) {
        _scrollCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _toggleVoice(bool isAr) async {
    if (!_speechSupported) return;
    if (_isListening) {
      await _speech?.stop();
      if (mounted) setState(() => _isListening = false);
      return;
    }

    _speech ??= SpeechToText();
    final available = await _speech!.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) setState(() => _isListening = false);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
    );
    if (!available || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isAr
                  ? 'التعرف الصوتي غير متاح أو يحتاج إذن الميكروفون.'
                  : 'Voice input unavailable or microphone permission denied.',
            ),
          ),
        );
      }
      return;
    }

    setState(() => _isListening = true);
    await _speech!.listen(
      localeId: isAr ? 'ar_EG' : 'en_US',
      listenOptions: SpeechListenOptions(listenMode: ListenMode.dictation),
      onResult: (res) {
        if (!mounted) return;
        setState(() {
          _inputCtrl.text = res.recognizedWords;
          _inputCtrl.selection = TextSelection.fromPosition(
            TextPosition(offset: _inputCtrl.text.length),
          );
        });
      },
    );
  }

  Future<void> _showAttachMenu(bool isAr, bool isDark) async {
    final choice = await showModalBottomSheet<AiAttachmentRole>(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle(isDark),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isAr ? 'إرفاق صور للمساعد الذكي' : 'Attach Images for AI Copilot',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                leading: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.photo_library_rounded,
                    color: AppColors.primaryViolet,
                  ),
                ),
                title: Text(
                  isAr ? 'صور للاستخدام داخل التصميم 🖼️' : 'Photos to Place in Design 🖼️',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  isAr
                      ? 'اختر صورة أو أكثر ليضعها المساعد داخل التصميم أو يفرّغ خلفيتها'
                      : 'Pick one or more photos for AI to place, frame, or cut out on canvas',
                  style: const TextStyle(fontSize: 11.5),
                ),
                onTap: () => Navigator.of(ctx).pop(AiAttachmentRole.asset),
              ),
              const SizedBox(height: 6),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                leading: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppColors.primaryPink.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_mosaic_rounded,
                    color: AppColors.primaryPink,
                  ),
                ),
                title: Text(
                  isAr ? 'تصميم مرجعي للمحاكاة 🎨 (عايز زيه)' : 'Reference Design to Recreate 🎨',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  isAr
                      ? 'ارفع صورة تصميم يعجبك ليحاكي المساعد شكله وألوانه وترتيبه مع صورك'
                      : 'Upload a design inspiration for AI to recreate its layout, colors & typography',
                  style: const TextStyle(fontSize: 11.5),
                ),
                onTap: () => Navigator.of(ctx).pop(AiAttachmentRole.reference),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    await _pickImagesWithRole(choice, isAr: isAr);
  }

  Future<void> _pickImagesWithRole(
    AiAttachmentRole role, {
    required bool isAr,
  }) async {
    try {
      final List<XFile> picked;
      if (role == AiAttachmentRole.reference) {
        final one = await _picker.pickImage(source: ImageSource.gallery);
        picked = one != null ? [one] : const [];
      } else {
        picked = await _picker.pickMultiImage();
      }
      if (picked.isEmpty || !mounted) return;

      setState(() => _isPreparingAttachments = true);
      final existingCount = ref
          .read(agentControllerProvider)
          .messages
          .fold<int>(0, (acc, m) => acc + m.attachments.length);

      for (final xf in picked) {
        if (_pendingAttachments.length >= 6) break;
        _attCounter++;
        final nextIdx = existingCount + _attCounter;
        final att = await AiCreativeStudioService.prepareAttachment(
          sourcePath: xf.path,
          id: 'att_$nextIdx',
          role: role,
          label: role == AiAttachmentRole.reference
              ? (isAr ? 'تصميم مرجعي' : 'Reference Design')
              : (isAr ? 'صورة $nextIdx' : 'Photo $nextIdx'),
        );
        if (mounted) {
          setState(() => _pendingAttachments.add(att));
        }
      }
    } finally {
      if (mounted) setState(() => _isPreparingAttachments = false);
    }
  }

  void _toggleAttachmentRole(int idx, bool isAr) {
    if (idx < 0 || idx >= _pendingAttachments.length) return;
    final cur = _pendingAttachments[idx];
    final nextRole = cur.role == AiAttachmentRole.reference
        ? AiAttachmentRole.asset
        : AiAttachmentRole.reference;
    setState(() {
      _pendingAttachments[idx] = cur.copyWith(
        role: nextRole,
        label: nextRole == AiAttachmentRole.reference
            ? (isAr ? 'تصميم مرجعي' : 'Reference Design')
            : (isAr ? 'صورة للتصميم' : 'Design Photo'),
      );
    });
  }

  Future<void> _launchReferenceWizard(bool isAr) async {
    await _pickImagesWithRole(AiAttachmentRole.reference, isAr: isAr);
    if (!mounted) return;
    final hasRef = _pendingAttachments
        .any((a) => a.role == AiAttachmentRole.reference);
    if (!hasRef) return;

    final addPhotos = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isAr ? 'اختر صورك للتصميم 🖼️' : 'Add Your Photos 🖼️',
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        content: Text(
          isAr
              ? 'تم إرفاق التصميم المرجعي بنجاح! هل تريد اختيار صورك الآن ليضعها المساعد داخل إطارات التصميم؟ (أو استخدم الصور الموجودة على اللوحة حالياً)'
              : 'Reference design attached! Would you like to pick your own photos to place inside its frames? (Or keep existing canvas photos)',
          style: const TextStyle(fontSize: 13, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isAr ? 'استخدم صور اللوحة' : 'Use Canvas Photos'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryViolet,
            ),
            child: Text(isAr ? 'اختيار صوري الآن' : 'Pick My Photos'),
          ),
        ],
      ),
    );
    if (addPhotos == true && mounted) {
      await _pickImagesWithRole(AiAttachmentRole.asset, isAr: isAr);
    }
    if (!mounted) return;
    if (_inputCtrl.text.trim().isEmpty) {
      _inputCtrl.text = isAr
          ? 'حاكِ التصميم المرجعي المرفق 1:1 بنفس الشكل بالظبط: ابدأ بتحليل أبعاده وألوانه وخلفيته، وطبّق نفس الخلفية بالظبط (من بنترست أو بالذكاء الاصطناعي لو منقوشة/مزخرفة)، ونفس العبارات المكتوبة بالظبط وبأقرب خط مطابق، ونفس أماكن وميل وإطارات الصور مع صوري، وأي زخارف أو ملصقات أو شريط لاصق أو ورود غير موجودة ابحث عنها في بيكس ارت أو بنترست أو صمّمها وأضفها بدقة.'
          : 'Clone the attached reference design 1:1 faithfully: first analyze its exact aspect ratio, colors & background, recreate the exact background (via Pinterest or AI generation if textured/illustrated), keep every written phrase verbatim in the closest matching font, match exact photo slots/tilts/frames with my photos, and fetch or design every missing sticker, tape, floral, or ornament via Picsart/Pinterest/custom sticker/AI.';
      setState(() {});
    }
  }

  Future<void> _send(String text, {required bool isAr}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && _pendingAttachments.isEmpty) return;
    if (_isListening) {
      await _speech?.stop();
      if (mounted) setState(() => _isListening = false);
    }
    final toSendAttachments = List<AiChatAttachment>.from(_pendingAttachments);
    _inputCtrl.clear();
    setState(() => _pendingAttachments.clear());
    _scrollToBottom();
    await ref.read(agentControllerProvider.notifier).sendMessage(
          trimmed,
          attachments: toSendAttachments,
          canvasBoundaryKey: widget.canvasBoundaryKey,
          hooks: widget.hooks,
          isAr: isAr,
        );
    _scrollToBottom();
  }

  Future<void> _switchModelInChat() async {
    final settingsNotifier = ref.read(aiSettingsProvider.notifier);
    final cfg = ref.read(aiSettingsProvider).config;
    final key = await settingsNotifier.readCurrentApiKey();
    if (!mounted) return;
    final picked = await AiModelPickerSheet.show(
      context,
      config: cfg,
      apiKey: key,
    );
    if (picked != null && mounted) {
      if (picked == WardaFreeAiProvider.builtInModelId) {
        await settingsNotifier.activateBuiltInFree();
      } else {
        await settingsNotifier.updateConfig(modelName: picked);
      }
    }
  }

  String _friendlyErrorText(AiErrorKind kind, String? raw, bool isAr) {
    switch (kind) {
      case AiErrorKind.noApiKey:
        return isAr
            ? 'لم تقم بإضافة مفتاح API بعد. افتح إعدادات المساعد الذكي لإدخال مفتاحك.'
            : 'No API key set yet. Open AI Settings to add your key.';
      case AiErrorKind.unauthorized:
        return isAr
            ? 'مفتاح API غير صالح أو منتهي الصلاحية. راجع الإعدادات.'
            : 'Invalid or unauthorized API key. Please check AI Settings.';
      case AiErrorKind.rateLimit:
        return isAr
            ? 'تم تجاوز حد الطلبات لدى المزوّد (Rate Limit). انتظر لحظات وحاول مجدداً.'
            : 'Provider rate limit reached. Please wait a moment and retry.';
      case AiErrorKind.network:
        return isAr
            ? 'لا يوجد اتصال بالإنترنت أو تعذّر الوصول للخادم.'
            : 'No internet connection or provider host unreachable.';
      case AiErrorKind.timeout:
        return isAr
            ? 'انتهت مهلة الاتصال بالنموذج. حاول مرة أخرى.'
            : 'Model request timed out. Please try again.';
      case AiErrorKind.invalidResponse:
        return raw ??
            (isAr
                ? 'استجابة غير متوقعة من النموذج.'
                : 'Invalid response from model.');
      default:
        return raw ?? (isAr ? 'حدث خطأ غير متوقع.' : 'Unexpected error.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isAr = s.isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final agent = ref.watch(agentControllerProvider);
    final settings = ref.watch(aiSettingsProvider);
    final editorNotifier = ref.read(editorProvider.notifier);

    ref.listen<AgentState>(agentControllerProvider, (prev, next) {
      if (prev?.messages.length != next.messages.length ||
          prev?.streamingText != next.streamingText ||
          prev?.activePlanSteps.length != next.activePlanSteps.length) {
        _scrollToBottom();
      }
    });

    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: kbBottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.56,
        minChildSize: 0.30,
        maxChildSize: 0.94,
        snap: true,
        snapSizes: const [0.35, 0.56, 0.94],
        builder: (ctx, sheetScrollCtrl) {
          return ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurface.withValues(alpha: 0.90)
                      : Colors.white.withValues(alpha: 0.92),
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border(
                    top: BorderSide(
                      color: AppColors.primaryViolet.withValues(alpha: 0.38),
                      width: 1.4,
                    ),
                  ),
                ),
                child: Column(
                  children: [
                    // Drag handle + Header
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
                      child: Column(
                        children: [
                          Container(
                            width: 42,
                            height: 4,
                            decoration: BoxDecoration(
                              color: AppColors.borderSubtle(isDark),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  gradient: AppColors.primaryGradient,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: const Icon(
                                  Icons.auto_awesome_rounded,
                                  color: Colors.white,
                                  size: 19,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isAr
                                          ? 'المساعد الذكي AI Copilot'
                                          : 'AI Copilot',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.textPrimary(isDark),
                                      ),
                                    ),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: agent.isRunning
                                          ? null
                                          : _switchModelInChat,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              () {
                                                final shown = agent.isRunning &&
                                                        agent.activeModelName !=
                                                            null
                                                    ? agent.activeModelName!
                                                    : settings.config.modelName;
                                                if (shown ==
                                                    WardaFreeAiProvider
                                                        .builtInModelId) {
                                                  return isAr
                                                      ? 'مساعد وردة المجاني ⚡'
                                                      : 'Warda AI Free ⚡';
                                                }
                                                return shown;
                                              }(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textDirection: TextDirection.ltr,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.primaryViolet,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 2),
                                          const Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 14,
                                            color: AppColors.primaryViolet,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (agent.lastRunCanUndo &&
                                  !agent.isRunning &&
                                  editorNotifier.canUndo)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: AppColors.primaryPink,
                                  ),
                                  onPressed: () {
                                    editorNotifier.undo();
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          isAr
                                              ? 'تم التراجع عن تعديل المساعد بالكامل ✓'
                                              : 'Undid entire AI edit ✓',
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.undo_rounded, size: 17),
                                  label: Text(
                                    isAr ? 'تراجع الكل' : 'Undo AI',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: isAr ? 'محادثة جديدة' : 'New chat',
                                onPressed: () => ref
                                    .read(agentControllerProvider.notifier)
                                    .newChat(),
                                icon: Icon(
                                  Icons.add_comment_outlined,
                                  size: 20,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: isAr ? 'إعدادات AI' : 'AI Settings',
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const AiSettingsScreen(),
                                  ),
                                ),
                                icon: Icon(
                                  Icons.tune_rounded,
                                  size: 20,
                                  color: AppColors.primaryViolet,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: () => Navigator.of(context).pop(),
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 20,
                                  color: AppColors.textMuted(isDark),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: AppColors.borderSubtle(isDark)),

                    // Live Plan Checklist (compact scrollable while running, collapsible 1-line summary after finish)
                    if (agent.activePlanSteps.isNotEmpty)
                      _buildPlanCard(
                        agent.activePlanSteps,
                        isAr,
                        isDark,
                        isRunning: agent.isRunning,
                      ),

                    // Inline Destructive Confirmation Banner
                    if (agent.pendingConfirmation != null)
                      _buildConfirmationCard(
                        agent.pendingConfirmation!,
                        isAr,
                        isDark,
                      ),

                    // Actionable Error Banner (only for auth/key issues so we don't duplicate inline error bubbles)
                    if ((agent.lastErrorKind == AiErrorKind.noApiKey ||
                            agent.lastErrorKind == AiErrorKind.unauthorized) &&
                        !agent.isRunning)
                      _buildErrorBanner(
                        agent.lastErrorKind,
                        agent.lastErrorMessage,
                        isAr,
                        isDark,
                      ),

                    // Chat Messages or Quick Suggestions
                    Expanded(
                      child: agent.messages.isEmpty && !agent.isRunning
                          ? _buildWelcomeSuggestions(
                              isAr,
                              isDark,
                              hasApiKey: settings.hasApiKey,
                              isOAuthBusy: settings.isOAuthInProgress,
                            )
                          : Builder(
                              builder: (_) {
                                final totalItems = agent.messages.length +
                                    (agent.isRunning ? 1 : 0);
                                return ListView.builder(
                                  controller: _scrollCtrl,
                                  reverse: true,
                                  padding:
                                      const EdgeInsets.fromLTRB(14, 10, 14, 12),
                                  itemCount: totalItems,
                                  itemBuilder: (_, idx) {
                                    final logicalIdx = totalItems - 1 - idx;
                                    if (logicalIdx == agent.messages.length) {
                                      return _buildStreamingBubble(
                                        agent.streamingText,
                                        isAr,
                                        isDark,
                                      );
                                    }
                                    return _buildMessageItem(
                                      agent.messages[logicalIdx],
                                      isAr,
                                      isDark,
                                    );
                                  },
                                );
                              },
                            ),
                    ),

                    // Quick 1-Tap Pro Design Controls Bar (always accessible when not running!)
                    if (!agent.isRunning)
                      _buildQuickProControlsBar(isAr, isDark),

                    // Pending Attachments Strip (with 1-tap Reference vs Asset toggle!)
                    if (_pendingAttachments.isNotEmpty || _isPreparingAttachments)
                      _buildPendingAttachmentsStrip(isAr, isDark),

                    // Input Bar + Attach + Voice + Send/Stop
                    SafeArea(
                      top: false,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.darkBackground.withValues(alpha: 0.72)
                              : const Color(0xFFF6F3FC),
                          border: Border(
                            top: BorderSide(
                                color: AppColors.borderSubtle(isDark)),
                          ),
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: isAr
                                  ? 'إرفاق صورة أو تصميم مرجعي'
                                  : 'Attach photo or reference design',
                              onPressed: agent.isRunning
                                  ? null
                                  : () => _showAttachMenu(isAr, isDark),
                              icon: Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: _pendingAttachments.isNotEmpty
                                      ? AppColors.primaryViolet
                                      : AppColors.chipFill(isDark),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.add_photo_alternate_rounded,
                                  size: 19,
                                  color: _pendingAttachments.isNotEmpty
                                      ? Colors.white
                                      : AppColors.primaryViolet,
                                ),
                              ),
                            ),
                            if (_speechSupported)
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: isAr ? 'إدخال صوتي' : 'Voice input',
                                onPressed: agent.isRunning
                                    ? null
                                    : () => _toggleVoice(isAr),
                                icon: Container(
                                  padding: const EdgeInsets.all(7),
                                  decoration: BoxDecoration(
                                    color: _isListening
                                        ? AppColors.danger
                                        : AppColors.chipFill(isDark),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    _isListening
                                        ? Icons.mic_rounded
                                        : Icons.mic_none_rounded,
                                    size: 19,
                                    color: _isListening
                                        ? Colors.white
                                        : AppColors.primaryViolet,
                                  ),
                                ),
                              ),
                            Expanded(
                              child: TextField(
                                controller: _inputCtrl,
                                minLines: 1,
                                maxLines: 4,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (v) {
                                  if (!agent.isRunning) _send(v, isAr: isAr);
                                },
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 11),
                                  hintText: _isListening
                                      ? (isAr
                                          ? 'تحدث الآن...'
                                          : 'Listening...')
                                      : (isAr
                                          ? 'اطلب أي تعديل (مثلاً: اجعلها سينمائية وأضف عنوان ذهبي)...'
                                          : 'Ask AI to edit (e.g., make it cinematic, add gold title)...'),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(18),
                                    borderSide: BorderSide(
                                      color: AppColors.borderSubtle(isDark),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (agent.isRunning)
                              GestureDetector(
                                onTap: () => ref
                                    .read(agentControllerProvider.notifier)
                                    .stop(),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: AppColors.danger,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.stop_rounded,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                ),
                              )
                            else
                              GestureDetector(
                                onTap: () =>
                                    _send(_inputCtrl.text, isAr: isAr),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    gradient: AppColors.primaryGradient,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.arrow_upward_rounded,
                                    color: Colors.white,
                                    size: 21,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildWelcomeSuggestions(
    bool isAr,
    bool isDark, {
    required bool hasApiKey,
    required bool isOAuthBusy,
  }) {
    final chips = isAr
        ? const [
            ('أضف عبارة عربية وملصقات جميلة من بيكس ارت', Icons.auto_awesome_rounded),
            ('اصنع لي ملصق خصم ذهبي احترافي', Icons.local_offer_rounded),
            ('حسّن صورتي واجعلها سينمائية', Icons.movie_filter_rounded),
            ('صمّم بوستر عرض خصم احترافي', Icons.campaign_rounded),
            ('أزل خلفية الصورة', Icons.auto_fix_high_rounded),
          ]
        : const [
            ('Add Arabic calligraphy & stickers from Picsart', Icons.auto_awesome_rounded),
            ('Create a custom gold promo badge sticker', Icons.local_offer_rounded),
            ('Enhance my photo cinematically', Icons.movie_filter_rounded),
            ('Make a bold poster', Icons.campaign_rounded),
            ('Remove background', Icons.auto_fix_high_rounded),
          ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(Icons.auto_awesome_rounded,
                color: Colors.white, size: 30),
          ),
          const SizedBox(height: 12),
          Text(
            isAr
                ? 'مرحباً! أنا مساعد التصميم الذكي'
                : 'Hi! I am your AI Design Copilot',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: AppColors.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isAr
                ? 'اكتب أو تحدّث بما تريد، وسأقوم بتعديله مباشرة على اللوحة خطوة بخطوة مع إمكانية التراجع بضغطة واحدة.'
                : 'Type or speak what you want — I will edit your canvas live step by step, and one tap on Undo reverts everything.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.2,
              height: 1.45,
              color: AppColors.textMuted(isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
          if (!hasApiKey) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    AppColors.primaryViolet.withValues(alpha: 0.16),
                    AppColors.primaryPink.withValues(alpha: 0.12),
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.primaryViolet.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                children: [
                  Text(
                    isAr
                        ? 'فعّل المساعد والنماذج المجانية (بما فيها OpenAI مجاني) بضغطة واحدة!'
                        : 'Activate AI Copilot & Free OpenAI Models in 1 tap!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: isOAuthBusy
                              ? null
                              : () async {
                                  final res = await ref
                                      .read(aiSettingsProvider.notifier)
                                      .signInWithOpenRouter(isAr: isAr);
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: res.ok
                                          ? AppColors.success
                                          : AppColors.danger,
                                      content: Text(res.message),
                                    ),
                                  );
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryViolet,
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: isOAuthBusy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 17),
                          label: Text(
                            isAr
                                ? 'دخول مباشر OpenRouter'
                                : '1-Click OpenRouter',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const AiSettingsScreen(),
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          isAr ? 'المزيد' : 'More',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: chips
                .map(
                  (c) => ActionChip(
                    avatar: Icon(c.$2,
                        size: 16, color: AppColors.primaryViolet),
                    label: Text(
                      c.$1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    backgroundColor: AppColors.chipFill(isDark),
                    side: BorderSide(color: AppColors.borderSubtle(isDark)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onPressed: () => _send(c.$1, isAr: isAr),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard(
    List<AiPlanStep> steps,
    bool isAr,
    bool isDark, {
    required bool isRunning,
  }) {
    final doneCount =
        steps.where((s) => s.status == AiPlanStepStatus.done).length;
    final showList = isRunning || _planExpanded;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.chipFill(isDark).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.primaryViolet.withValues(alpha: 0.28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: isRunning
                ? null
                : () => setState(() => _planExpanded = !_planExpanded),
            child: Row(
              children: [
                const Icon(Icons.checklist_rounded,
                    size: 16, color: AppColors.primaryViolet),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isAr
                        ? 'خطة التنفيذ ($doneCount/${steps.length})'
                        : 'Execution Plan ($doneCount/${steps.length})',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                ),
                if (!isRunning)
                  Icon(
                    _planExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: AppColors.textMuted(isDark),
                  ),
              ],
            ),
          ),
          if (showList) ...[
            const SizedBox(height: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 112),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final st in steps.take(10))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            _stepIcon(st.status),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                st.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.3,
                                  fontWeight: FontWeight.w700,
                                  color: st.status == AiPlanStepStatus.done
                                      ? AppColors.textMuted(isDark)
                                      : AppColors.textPrimary(isDark),
                                  decoration: st.status == AiPlanStepStatus.done
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stepIcon(AiPlanStepStatus status) {
    switch (status) {
      case AiPlanStepStatus.running:
        return const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primaryViolet,
          ),
        );
      case AiPlanStepStatus.done:
        return const Icon(Icons.check_circle_rounded,
            size: 15, color: AppColors.success);
      case AiPlanStepStatus.failed:
        return const Icon(Icons.error_rounded,
            size: 15, color: AppColors.danger);
      case AiPlanStepStatus.cancelled:
        return const Icon(Icons.block_rounded, size: 15, color: Colors.orange);
      case AiPlanStepStatus.awaitingConfirmation:
        return const Icon(Icons.shield_outlined,
            size: 15, color: AppColors.primaryPink);
      case AiPlanStepStatus.pending:
        return Icon(Icons.radio_button_unchecked_rounded,
            size: 15, color: Colors.grey.shade500);
    }
  }

  Widget _buildConfirmationCard(
    PendingToolConfirmation pending,
    bool isAr,
    bool isDark,
  ) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primaryPink.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryPink.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded,
                  color: AppColors.primaryPink, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isAr
                      ? 'تأكيد إجراء حساس: ${pending.displayLabel}'
                      : 'Confirm action: ${pending.displayLabel}',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12.5,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => ref
                      .read(agentControllerProvider.notifier)
                      .resolveConfirmation(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryViolet,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    isAr ? 'تأكيد التنفيذ' : 'Confirm',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => ref
                      .read(agentControllerProvider.notifier)
                      .resolveConfirmation(false),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    isAr ? 'تخطي' : 'Skip',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(
    AiErrorKind kind,
    String? raw,
    bool isAr,
    bool isDark,
  ) {
    final msg = _friendlyErrorText(kind, raw, isAr);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.42)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppColors.danger, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w700,
                color: AppColors.danger,
              ),
            ),
          ),
          if (kind == AiErrorKind.noApiKey || kind == AiErrorKind.unauthorized)
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AiSettingsScreen()),
              ),
              child: Text(
                isAr ? 'الإعدادات' : 'Settings',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMessageItem(AiChatMessage msg, bool isAr, bool isDark) {
    // Tool result cards
    if (msg.role == AiMessageRole.tool) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final tr in msg.toolResults)
              Container(
                margin: const EdgeInsets.only(bottom: 5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.chipFill(isDark),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: (tr.success ? AppColors.success : AppColors.danger)
                        .withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      tr.success
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      size: 16,
                      color: tr.success ? AppColors.success : AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr.success
                            ? (tr.summary.isNotEmpty ? tr.summary : tr.toolName)
                            : (tr.error ?? tr.toolName),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    final isUser = msg.role == AiMessageRole.user;
    final registry = ref.read(aiToolRegistryProvider);

    return Align(
      alignment: isUser
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.84,
        ),
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          gradient: isUser ? AppColors.primaryGradient : null,
          color: isUser
              ? null
              : (msg.isError
                  ? AppColors.danger.withValues(alpha: 0.12)
                  : AppColors.cardSurface(isDark)),
          borderRadius: BorderRadius.circular(18),
          border: isUser
              ? null
              : Border.all(
                  color: msg.isError
                      ? AppColors.danger.withValues(alpha: 0.45)
                      : AppColors.borderSubtle(isDark),
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (msg.attachments.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: msg.attachments.map((att) {
                  final isRef = att.role == AiAttachmentRole.reference;
                  final exists = File(att.localPath).existsSync();
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        if (exists)
                          Image.file(
                            File(att.localPath),
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                          )
                        else
                          Container(
                            width: 68,
                            height: 68,
                            color: Colors.black26,
                            child: const Icon(Icons.image_outlined,
                                color: Colors.white70),
                          ),
                        Positioned(
                          left: 3,
                          right: 3,
                          bottom: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: (isRef
                                      ? AppColors.primaryPink
                                      : Colors.black87)
                                  .withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              isRef
                                  ? (isAr ? 'مرجع 🎨' : 'Ref 🎨')
                                  : att.id,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
              if (msg.content.isNotEmpty) const SizedBox(height: 8),
            ],
            if (msg.content.isNotEmpty)
              SelectableText(
                msg.content,
                style: TextStyle(
                  fontSize: 13.2,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: isUser
                      ? Colors.white
                      : (msg.isError
                          ? AppColors.danger
                          : AppColors.textPrimary(isDark)),
                ),
              ),
            if (msg.toolCalls.isNotEmpty) ...[
              if (msg.attachments.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: msg.attachments.map((att) {
                  final isRef = att.role == AiAttachmentRole.reference;
                  final exists = File(att.localPath).existsSync();
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        if (exists)
                          Image.file(
                            File(att.localPath),
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                          )
                        else
                          Container(
                            width: 68,
                            height: 68,
                            color: Colors.black26,
                            child: const Icon(Icons.image_outlined,
                                color: Colors.white70),
                          ),
                        Positioned(
                          left: 3,
                          right: 3,
                          bottom: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: (isRef
                                      ? AppColors.primaryPink
                                      : Colors.black87)
                                  .withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              isRef
                                  ? (isAr ? 'مرجع 🎨' : 'Ref 🎨')
                                  : att.id,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
              if (msg.content.isNotEmpty) const SizedBox(height: 8),
            ],
            if (msg.content.isNotEmpty) const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: msg.toolCalls
                    .map(
                      (tc) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.build_circle_outlined,
                                size: 14, color: AppColors.primaryViolet),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                registry.displayLabel(tc.name, tc.arguments,
                                    isAr: isAr),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primaryViolet,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQuickProControlsBar(bool isAr, bool isDark) {
    final actions = <({String label, IconData icon, Color color, VoidCallback onTap})>[
      (
        label: isAr ? 'محاكاة تصميم 🎨' : 'Copy Design 🎨',
        icon: Icons.auto_awesome_mosaic_rounded,
        color: AppColors.primaryPink,
        onTap: () => _launchReferenceWizard(isAr),
      ),
      (
        label: isAr ? 'تابلوه بولارويد' : 'Polaroid Board',
        icon: Icons.photo_library_outlined,
        color: AppColors.primaryViolet,
        onTap: () => _send(
          isAr
              ? 'رتّب كل الصور في تابلوه بولارويد أنيق (polaroid_scatter مع إطارات بولارويد وظل ناعم) بدون أي تداخل، واضبط خلفية ناعمة وعنوان راقي في الأعلى بدون ملامسة الصور.'
              : 'Arrange all photos into a clean Polaroid memory board (polaroid_scatter with Polaroid frames & soft shadows, zero overlap) with a refined title in the top margin.',
          isAr: isAr,
        ),
      ),
      (
        label: isAr ? 'ترتيب شبكة احترافي' : 'Clean Pro Grid',
        icon: Icons.grid_view_rounded,
        color: AppColors.secondaryTeal,
        onTap: () => _send(
          isAr
              ? 'استخدم arrange_photos_layout لترتيب كل الصور في شبكة متناسقة بإطارات بيضاء أنيقة وظل خفيف مع ترك مساحة نظيفة فوق وتحت للنصوص بدون أي تداخل.'
              : 'Use arrange_photos_layout to arrange all photos in a crisp framed grid with white borders, subtle shadows, and clean top/bottom margins with zero overlap.',
          isAr: isAr,
        ),
      ),
      (
        label: isAr ? 'عبارة بيكس ارت ✨' : 'Picsart Phrase ✨',
        icon: Icons.brush_rounded,
        color: Colors.amber.shade700,
        onTap: () => _send(
          isAr
              ? 'ابحث في بيكس ارت (search_picsart) عن مخطوطة أو عبارة عربية راقية تناسب التصميم وضعها في مكان فارغ أنيق دون تغطية أي وجه أو صورة.'
              : 'Search Picsart for a stylish transparent calligraphy sticker matching this design and place it cleanly in an open margin.',
          isAr: isAr,
        ),
      ),
      (
        label: isAr ? 'صحّح التصميم 🪄' : 'Fix Layout 🪄',
        icon: Icons.auto_fix_high_rounded,
        color: Colors.blueAccent,
        onTap: () => _send(
          isAr
              ? 'افحص التصميم الحالي بصرياً بدقة، أزل أي عناصر مزعجة أو ضخمة فوق الصور، ورتّب الصور والنصوص بشكل متناسق واحترافي باستخدام build_pro_design أو arrange_photos_layout.'
              : 'Visually inspect the current canvas, remove any oversized/clashing overlays, and fix all photo & text spacing cleanly using arrange_photos_layout or build_pro_design.',
          isAr: isAr,
        ),
      ),
    ];

    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        itemCount: actions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 7),
        itemBuilder: (_, i) {
          final a = actions[i];
          return InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: a.onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: a.color.withValues(alpha: isDark ? 0.18 : 0.10),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: a.color.withValues(alpha: 0.36),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(a.icon, size: 14, color: a.color),
                  const SizedBox(width: 5),
                  Text(
                    a.label,
                    style: TextStyle(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : a.color,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPendingAttachmentsStrip(bool isAr, bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.darkSurface.withValues(alpha: 0.92)
            : const Color(0xFFFAF8FF),
        border: Border(
          top: BorderSide(color: AppColors.borderSubtle(isDark)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isAr
                ? 'اضغط على شارة أي صورة للتبديل بين «صورة للتصميم» و«مرجع للمحاكاة»:'
                : 'Tap any badge to toggle between "Design Photo" & "Reference Design":',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textMuted(isDark),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount:
                  _pendingAttachments.length + (_isPreparingAttachments ? 1 : 0),
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                if (idx == _pendingAttachments.length) {
                  return Container(
                    width: 68,
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(isDark),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                final att = _pendingAttachments[idx];
                final isRef = att.role == AiAttachmentRole.reference;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        children: [
                          Image.file(
                            File(att.localPath),
                            width: 72,
                            height: 72,
                            fit: BoxFit.cover,
                          ),
                          Positioned(
                            left: 2,
                            right: 2,
                            bottom: 2,
                            child: GestureDetector(
                              onTap: () => _toggleAttachmentRole(idx, isAr),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 2),
                                decoration: BoxDecoration(
                                  color: (isRef
                                          ? AppColors.primaryPink
                                          : AppColors.primaryViolet)
                                      .withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  isRef
                                      ? (isAr ? 'مرجع 🎨' : 'Ref 🎨')
                                      : (isAr ? 'صورة 🖼️' : 'Asset 🖼️'),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: -5,
                      right: -5,
                      child: GestureDetector(
                        onTap: () => setState(
                          () => _pendingAttachments.removeAt(idx),
                        ),
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: const BoxDecoration(
                            color: AppColors.danger,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStreamingBubble(String text, bool isAr, bool isDark) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.84,
        ),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: AppColors.primaryViolet.withValues(alpha: 0.45),
          ),
        ),
        child: text.isEmpty
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.primaryViolet,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isAr ? 'جاري التفكير والتنفيذ...' : 'Thinking & editing...',
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted(isDark),
                    ),
                  ),
                ],
              )
            : Text(
                text,
                style: TextStyle(
                  fontSize: 13.2,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
      ),
    );
  }
}
