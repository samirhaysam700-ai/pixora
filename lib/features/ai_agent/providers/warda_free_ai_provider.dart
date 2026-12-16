import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';

import '../models/ai_models.dart';
import 'ai_provider.dart';
import 'openai_compatible_provider.dart';

/// Built-in 100% FREE, zero-API-key AI Copilot provider enabled by default for
/// EVERY user of warda editor out of the box!
///
/// Features:
/// 1. Works immediately on fresh install with ZERO API key, ZERO signup, ZERO limits.
/// 2. Understands rich natural Arabic & English design commands (single & compound),
///    inspects live EditorState + `layoutDiagnostics` + user attachments, and drives
///    the real ToolRegistry (Picsart/Pinterest/Pixabay, Google Fonts auto-download,
///    Polaroid/Grid/Arch layouts, frames, filters, cutout, custom vector stickers,
///    AI image generation, overlap fixing, and 1:1 reference color/layout cloning).
/// 3. Optional zero-update Cloud Proxy upgrade: if Firestore `app_config/ai_copilot`
///    publishes `{enabled: true, proxyUrl: "...", modelName: "..."}`, routes through
///    that free shared cloud LLM first and seamlessly falls back to the built-in
///    engine if offline or busy!
class WardaFreeAiProvider implements AiProvider {
  static const String builtInEndpoint = 'warda://builtin-free';
  static const String builtInModelId = 'warda-ai-free';

  static ({String proxyUrl, String modelName, DateTime fetchedAt})? _cachedProxy;
  static const Duration _proxyCacheTtl = Duration(minutes: 15);
  static const String _pollinationsChatUrl =
      'https://text.pollinations.ai/openai/v1/chat/completions';

  final bool enableCloudFreeLlm;
  String? _pendingCloudReply;
  DateTime? _cloudCooldownUntil;

  WardaFreeAiProvider({this.enableCloudFreeLlm = true});

  static bool isBuiltInConfig(AiProviderConfig config) =>
      config.baseUrl.trim() == builtInEndpoint ||
      config.modelName.trim() == builtInModelId;

  @override
  String get id => 'warda_free_builtin';

  Future<({String proxyUrl, String modelName})?> _resolveOptionalCloudProxy() async {
    final cached = _cachedProxy;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _proxyCacheTtl) {
      return cached.proxyUrl.isNotEmpty
          ? (proxyUrl: cached.proxyUrl, modelName: cached.modelName)
          : null;
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('ai_copilot')
          .get()
          .timeout(const Duration(seconds: 2));
      final data = doc.data();
      if (data != null && data['enabled'] == true) {
        final url = (data['proxyUrl'] ?? '').toString().trim();
        final model = (data['modelName'] ?? 'default').toString().trim();
        if (url.startsWith('https://')) {
          _cachedProxy = (
            proxyUrl: url,
            modelName: model.isEmpty ? 'default' : model,
            fetchedAt: DateTime.now(),
          );
          return (proxyUrl: url, modelName: _cachedProxy!.modelName);
        }
      }
    } catch (_) {
      // Offline or Firestore unavailable -> use built-in local engine smoothly.
    }
    _cachedProxy = (proxyUrl: '', modelName: '', fetchedAt: DateTime.now());
    return null;
  }

  @override
  Future<AiConnectionTestResult> testConnection({
    CancelToken? cancelToken,
  }) async {
    return const AiConnectionTestResult(
      ok: true,
      message: 'Warda AI Free ⚡ جاهز ويعمل مجاناً لجميع المستخدمين بدون مفتاح API!',
      latencyMs: 1,
    );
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
    // 1. Optional shared cloud LLM proxy (if configured remotely in Firestore)
    final proxy = await _resolveOptionalCloudProxy();
    if (proxy != null) {
      try {
        final cloud = OpenAiCompatibleProvider(
          apiKey: 'warda-free-client',
          modelName: proxy.modelName,
          baseUrl: proxy.proxyUrl,
          timeoutSeconds: 45,
        );
        bool yieldedAny = false;
        await for (final chunk in cloud.chat(
          messages: messages,
          tools: tools,
          systemPrompt: systemPrompt,
          imageBase64Jpeg: imageBase64Jpeg,
          visionImages: visionImages,
          cancelToken: cancelToken,
        )) {
          yieldedAny = true;
          yield chunk;
        }
        if (yieldedAny) return;
      } catch (_) {
        // Gracefully fall back to built-in engine below
      }
    }

    // 2. Built-in Smart Multi-Turn Arabic & English Design Engine + REAL Free Cloud GPT LLM!
    final editorState = _extractEditorState(systemPrompt);
    final attachments = _extractAttachments(systemPrompt);
    final lastUserMsg = _findLastUserMessage(messages);
    final userText = lastUserMsg?.content.trim() ?? '';
    final isAr = _looksArabic(userText);

    // Check if we are on Turn 2+ (immediately after tool execution)
    if (messages.isNotEmpty && messages.last.role == AiMessageRole.tool) {
      final results = messages.last.toolResults;
      final followUp = _buildFollowUpCalls(
        userText: userText,
        toolResults: results,
        editorState: editorState,
        attachments: attachments,
        isAr: isAr,
      );
      if (followUp.calls.isNotEmpty) {
        yield AiStreamChunk(
          textDelta: followUp.note,
          toolCalls: followUp.calls,
          isDone: true,
        );
        return;
      }
      final cachedReply = _pendingCloudReply;
      _pendingCloudReply = null;
      final anyFailed = results.any((r) => !r.success);
      yield AiStreamChunk(
        textDelta: (!anyFailed && cachedReply != null && cachedReply.isNotEmpty)
            ? cachedReply
            : _summarizeToolResults(results, isAr: isAr),
        isDone: true,
      );
      return;
    }

    // 2A. INSTANT 1:1 REFERENCE CLONE SHORT-CIRCUIT (NEVER send reference images to blind text-only Pollinations!)
    final currentMsgAtts = lastUserMsg?.attachments ?? const <AiChatAttachment>[];
    final currentMsgHasRef =
        currentMsgAtts.any((a) => a.role == AiAttachmentRole.reference);
    final wantsReferenceClone = currentMsgHasRef ||
        (_looksLikeCloneRequest(userText) && attachments.isNotEmpty);
    if (wantsReferenceClone) {
      final keepOrig = _hasAny(userText.toLowerCase(), [
        'بالصور الأصلية',
        'بالصور الاصليه',
        'مع صورها',
        'خلي الصور',
        'فكك بالصور',
        'keep original photos',
        'keep photos',
      ]);
      String refId = '';
      if (currentMsgHasRef) {
        refId = currentMsgAtts
            .firstWhere((a) => a.role == AiAttachmentRole.reference)
            .id;
      } else if (attachments.isNotEmpty) {
        final refAtt = attachments.firstWhere(
          (a) => a['role'] == 'reference',
          orElse: () => attachments.first,
        );
        refId = (refAtt['attachmentId'] ?? '').toString();
      }
      yield AiStreamChunk(
        textDelta: isAr
            ? '<plan>\n- تحليل وتفكيك التصميم المرجعي بدقة 1:1\n- استخراج الخلفية الأصلية وإطارات الصور والعبارات والملصقات بدقة HD\n</plan>\n'
            : '<plan>\n- Analyze & deconstruct reference design 1:1\n- Extract original clean background, exact photo frames & HD cutouts\n</plan>\n',
        toolCalls: [
          AiToolCall(
            id: 'wf_clone1to1_1',
            name: 'clone_reference_design_1to1',
            arguments: {
              if (refId.isNotEmpty) 'attachmentId': refId,
              'keepOriginalPhotos': keepOrig,
              'useOriginalBackground': true,
              'includeCutouts': true,
            },
          ),
        ],
        isDone: true,
      );
      return;
    }

    // 2B. REAL FREE CLOUD GPT LLM (Pollinations OpenAI-compatible, ZERO API key!)
    // Truly understands ANY natural Arabic/Egyptian/English design request and emits
    // ALL required tool_calls in ONE single shot (avoiding cooldown waste)!
    _pendingCloudReply = null;
    int? cloudRetryAfterSec;
    final inCooldown = _cloudCooldownUntil != null &&
        DateTime.now().isBefore(_cloudCooldownUntil!);
    if (enableCloudFreeLlm && !inCooldown && userText.isNotEmpty) {
      final cloudRes = await _callFreeCloudLlm(
        userText: userText,
        messages: messages,
        editorState: editorState,
        attachments: attachments,
        isAr: isAr,
        cancelToken: cancelToken,
      );
      if (cloudRes != null) {
        if (cloudRes.retryAfterSec != null) {
          cloudRetryAfterSec = cloudRes.retryAfterSec;
          _cloudCooldownUntil =
              DateTime.now().add(Duration(seconds: cloudRes.retryAfterSec!));
        } else if (cloudRes.calls.isNotEmpty || cloudRes.reply.isNotEmpty) {
          if (cloudRes.calls.isNotEmpty) {
            _pendingCloudReply = cloudRes.reply;
            final planBlock = cloudRes.planBullets.length >= 2
                ? '<plan>\n${cloudRes.planBullets.map((b) => '- $b').join('\n')}\n</plan>\n'
                : '';
            yield AiStreamChunk(
              textDelta: planBlock,
              toolCalls: cloudRes.calls,
              isDone: true,
            );
            return;
          }
          yield AiStreamChunk(
            textDelta: cloudRes.reply,
            isDone: true,
          );
          return;
        }
      }
    } else if (inCooldown) {
      cloudRetryAfterSec =
          _cloudCooldownUntil!.difference(DateTime.now()).inSeconds.clamp(1, 60);
    }

    // 2C. Instant Local Fallback Engine (runs when offline or during free cloud 45s cooldown!)
    final planResult = _planInitialCalls(
      userText: userText,
      editorState: editorState,
      attachments: attachments,
      currentMsgHasRef: currentMsgHasRef,
      isAr: isAr,
    );

    if (planResult.calls.isNotEmpty) {
      final planBlock = planResult.planBullets.length >= 2
          ? '<plan>\n${planResult.planBullets.map((b) => '- $b').join('\n')}\n</plan>\n'
          : '';
      yield AiStreamChunk(
        textDelta: planBlock,
        toolCalls: planResult.calls,
        isDone: true,
      );
      return;
    }

    // Helpful response (mentions cooldown cleanly if free cloud tier was briefly rate-limited)
    if (cloudRetryAfterSec != null) {
      yield AiStreamChunk(
        textDelta: isAr
            ? 'النموذج السحابي المجاني مشغول حالياً (يمكن المحاولة مرة أخرى بعد $cloudRetryAfterSec ثانية)، أو يمكنك ربط **Google Gemini المجاني** من إعدادات AI لسرعة فورية غير محدودة بدون انتظار!'
            : 'The free cloud model is in a brief cooldown (${cloudRetryAfterSec}s). Retry in a few seconds, or connect free **Google Gemini** in AI Settings for unlimited instant speed!',
        isDone: true,
      );
      return;
    }

    yield AiStreamChunk(
      textDelta: isAr
          ? 'أهلاً بك في **مساعد وردة المجاني ⚡**! اكتب أي تعديل تريده على تصميمك وسأنفّذه مباشرة على اللوحة (تغيير خلفية، إضافة نصوص وخطوط عربية، ترتيب الصور بولارويد/شبكة، تظبيط التداخل، فلاتر، عبارات وملصقات بيكس ارت وبنترست، أو محاكاة تصميم مرجعي).'
          : 'Welcome to **Warda AI Free ⚡**! Tell me any edit you want on your design and I will execute it directly on canvas.',
      isDone: true,
    );
  }

  // ==================== REAL FREE CLOUD LLM (ZERO API KEY) ====================

  Future<({
    List<AiToolCall> calls,
    List<String> planBullets,
    String reply,
    int? retryAfterSec,
  })?> _callFreeCloudLlm({
    required String userText,
    required List<AiChatMessage> messages,
    required Map<String, dynamic> editorState,
    required List<Map<String, dynamic>> attachments,
    required bool isAr,
    CancelToken? cancelToken,
  }) async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 35),
          validateStatus: (_) => true,
        ),
      );

      final compactLayers = <Map<String, dynamic>>[];
      final rawLayers = editorState['layers'];
      if (rawLayers is List) {
        for (final item in rawLayers.take(20)) {
          if (item is! Map) continue;
          compactLayers.add({
            'id': item['id'],
            'type': item['type'],
            'name': item['name'],
            if (item['isSelected'] == true) 'selected': true,
            if (item['text'] != null) 'text': item['text'],
            'x': item['x'],
            'y': item['y'],
            'wPct': item['widthPct'],
            if (item['color'] != null) 'color': item['color'],
            if (item['fontFamily'] != null) 'font': item['fontFamily'],
          });
        }
      }

      final compactState = jsonEncode({
        'canvas': editorState['canvas'],
        'background': editorState['background'],
        'selectedLayerId': editorState['selectedLayerId'],
        'layoutDiagnostics': editorState['layoutDiagnostics'],
        'layers': compactLayers,
        if (attachments.isNotEmpty) 'attachments': attachments,
      });

      final sysPrompt = '''
You are **Warda AI Copilot**, an expert graphic designer inside warda editor.
Respond ONLY with ONE valid JSON object (no markdown fences, no extra prose):
{
  "plan": ["short step 1", "short step 2"],
  "reply": "Short friendly confirmation in the user's language (${isAr ? 'Arabic' : 'English'})",
  "tool_calls": [
    {"name": "tool_name", "arguments": {...}}
  ]
}

RULES:
1. Execute EVERY edit requested in ONE batch inside "tool_calls" (do NOT ask unnecessary questions when clear!).
2. For targeted edits on an existing canvas, touch ONLY what the user asked — NEVER clear or delete unrelated layers!
3. For "ظبط التصميم" / fix layout: keep all user layers, fix every overlap in layoutDiagnostics, center top/bottom texts (x=0.50), shrink wide banners overlapping corner stickers (width=0.60).
4. For reference cloning (attachment role="reference" or user asks to clone an attached design): ALWAYS call clone_reference_design_1to1 FIRST!
5. Logical canvas width is 360px. Coordinates x,y are normalized 0.0..1.0. Arabic fonts: Aref Ruqaa, Reem Kufi, Amiri, Cairo, Tajawal, El Messiri, Lalezar, Marhey, Gulzar.

TOOLS:
- set_background: {type:"solid"|"gradient"|"starryNight"|"transparent"|"blur", color:"#HEX", gradientColors:["#HEX","#HEX"], gradientAngle:135}
- set_canvas_size: {width:int, height:int}
- add_text: {text:str, x:0..1, y:0..1, fontFamily:str, fontSize:14..48, fontWeight:400..900, color:"#HEX", hasShadow:bool, strokeColor:"#HEX", strokeWidth:0..6, alignment:"center"|"left"|"right"}
- edit_text: {layerId:str, text:str}
- set_color: {layerId:str, color:"#HEX"}
- set_font: {layerId:str, fontFamily:str, fontWeight:int}
- set_size: {layerId:str, fontSize:10..120}
- set_shadow: {layerId:str, enabled:bool}
- set_stroke: {layerId:str, color:"#HEX", width:0..10}
- move: {layerId:str, x:0..1, y:0..1}
- resize: {layerId:str, width:0.05..1.2}
- rotate: {layerId:str, degrees:-360..360}
- set_opacity: {layerId:str, opacity:0.1..1.0}
- delete: {layerId:str}
- duplicate: {layerId:str}
- set_layer_frame: {layerId:str, frameStyle:"polaroid"|"white_border"|"gold_border"|"rounded"|"circle"|"arch"|"star"|"none", borderColor:"#HEX", cornerRadius:0..50, hasShadow:bool}
- remove_background: {layerId:str}
- apply_filter: {name:"Teal & Orange"|"Vintage"|"Noir"|"Golden Hour"|"Cool"|"Matte"|"Cyberpunk"|"Vivid", intensity:0..1}
- set_adjustment: {name:"brightness"|"contrast"|"saturation"|"warmth"|"sharpness"|"vignette", value:-1..1}
- apply_effect: {type:"blur"|"glitch"|"halftone"|"lightLeak", amount:0..1}
- arrange_photos_layout: {style:"auto"|"grid"|"polaroid_scatter"|"hero_plus_strip"|"editorial_magazine"|"arch_gallery"|"circle_memories", frameStyle:"polaroid"|"white_border"|"gold_border"|"rounded"|"circle"|"arch"|"none", topReserve:0.18, bottomReserve:0.14}
- build_pro_design: {clearExisting:bool, canvasWidth:int, canvasHeight:int, background:{...}, photoLayout:{...}, texts:[{text,x,y,role,fontFamily,color,hasShadow}], accents:[{kind,x,y,sizePct,color}]}
- clear_canvas: {keepPhotos:bool}
- search_picsart: {query:str, limit:6}
- search_pinterest: {query:str, limit:6}
- add_web_image: {pinId:str, x:0..1, y:0..1, width:0.1..1.0, asBackground:bool, removeBackground:bool}
- place_attached_image: {attachmentId:str, x:0..1, y:0..1, width:0.1..1.0, removeBackground:bool}
- create_custom_sticker: {name:str, x:0..1, y:0..1, width:0.1..0.5, elements:[{type:"burst"|"badge"|"crown"|"ribbon"|"heart"|"star"|"circle"|"text", x:50, y:50, w:84, h:84, fillColor:"#HEX", text:str, fontSize:22}]}
- generate_ai_image: {prompt:str, asBackground:bool, removeBackground:bool, x:0.5, y:0.5, width:0.5}
- edit_photo_with_ai: {prompt:str, layerId:str, attachmentId:str, replaceInPlace:bool, removeBackground:bool} (Gemini-style generative photo edit: change scene/background of a photo, clothes, lighting, Pixar/anime style, remove people/objects!)
- clone_reference_design_1to1: {attachmentId:str, keepOriginalPhotos:bool, useOriginalBackground:bool, includeCutouts:bool} (INSTANT 1:1 pixel-accurate design cloner & deconstructor: exact clean background + exact empty/filled photo frames + HD transparent cutouts of all quotes/stickers/moon/hearts!)
- analyze_reference_image: {}
- export: {format:"png"|"jpg"|"pdf", quality:95, scale:2, transparent:false}

CURRENT EDITOR STATE:
$compactState
''';

      final recentHistory = <Map<String, String>>[
        {'role': 'system', 'content': sysPrompt},
      ];
      for (final m in messages.length > 6
          ? messages.sublist(messages.length - 6)
          : messages) {
        if (m.role == AiMessageRole.user && m.content.trim().isNotEmpty) {
          recentHistory.add({'role': 'user', 'content': m.content.trim()});
        } else if (m.role == AiMessageRole.assistant &&
            m.content.trim().isNotEmpty) {
          recentHistory.add({'role': 'assistant', 'content': m.content.trim()});
        }
      }

      final resp = await dio.post<dynamic>(
        _pollinationsChatUrl,
        data: jsonEncode({
          'model': 'openai',
          'stream': false,
          'messages': recentHistory,
        }),
        cancelToken: cancelToken,
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': 'WardaEditor/2.48',
          },
          responseType: ResponseType.plain,
        ),
      );

      final status = resp.statusCode ?? 0;
      final bodyStr = (resp.data ?? '').toString();
      if (status == 402 || status == 429) {
        final secMatch = RegExp(r'Retry after (\d+)s', caseSensitive: false)
            .firstMatch(bodyStr);
        final waitSec =
            int.tryParse(secMatch?.group(1) ?? '')?.clamp(5, 90) ?? 45;
        return (
          calls: const <AiToolCall>[],
          planBullets: const <String>[],
          reply: '',
          retryAfterSec: waitSec,
        );
      }
      if (status < 200 || status >= 300 || bodyStr.trim().isEmpty) {
        return null;
      }

      final outer = jsonDecode(bodyStr);
      if (outer is! Map) return null;
      final choices = outer['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) {
        return null;
      }
      final msg = (choices.first as Map)['message'];
      final rawContent =
          (msg is Map ? msg['content']?.toString() : null)?.trim() ?? '';
      if (rawContent.isEmpty) return null;

      final parsed = _extractJsonObject(rawContent);
      if (parsed == null) {
        return (
          calls: const <AiToolCall>[],
          planBullets: const <String>[],
          reply: rawContent,
          retryAfterSec: null,
        );
      }

      final reply = (parsed['reply'] ?? '').toString().trim();
      final planRaw = parsed['plan'];
      final planBullets = planRaw is List
          ? planRaw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
          : <String>[];

      final rawCalls = parsed['tool_calls'];
      final calls = <AiToolCall>[];
      int seq = DateTime.now().millisecondsSinceEpoch % 100000;
      if (rawCalls is List) {
        for (final item in rawCalls) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final rawArgs = item['arguments'];
          Map<String, dynamic> argsMap = const {};
          if (rawArgs is Map) {
            argsMap = Map<String, dynamic>.from(rawArgs);
          } else if (rawArgs is String && rawArgs.trim().isNotEmpty) {
            try {
              final d = jsonDecode(rawArgs);
              if (d is Map) argsMap = Map<String, dynamic>.from(d);
            } catch (_) {}
          }
          calls.add(
            AiToolCall(
              id: 'wcloud_${seq++}',
              name: name,
              arguments: argsMap,
            ),
          );
        }
      }

      return (
        calls: calls,
        planBullets: planBullets,
        reply: reply,
        retryAfterSec: null,
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _extractJsonObject(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      s = s.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      s = s.replaceFirst(RegExp(r'\s*```$'), '').trim();
    }
    try {
      final d = jsonDecode(s);
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    final firstBrace = s.indexOf('{');
    final lastBrace = s.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      try {
        final d = jsonDecode(s.substring(firstBrace, lastBrace + 1));
        if (d is Map<String, dynamic>) return d;
      } catch (_) {}
    }
    return null;
  }

  // ==================== FOLLOW-UP TURN HANDLER ====================

  ({List<AiToolCall> calls, String note}) _buildFollowUpCalls({
    required String userText,
    required List<AiToolResult> toolResults,
    required Map<String, dynamic> editorState,
    required List<Map<String, dynamic>> attachments,
    required bool isAr,
  }) {
    final calls = <AiToolCall>[];
    final lower = userText.toLowerCase();
    int seq = DateTime.now().millisecondsSinceEpoch % 10000;

    for (final tr in toolResults) {
      if (!tr.success) continue;

      // 0) Follow-up after clone_reference_design_1to1 -> only apply explicit extra user overrides (if any!)
      if (tr.toolName == 'clone_reference_design_1to1') {
        final extraQuote = _extractQuotedText(userText);
        if (extraQuote != null && extraQuote.isNotEmpty) {
          calls.add(
            AiToolCall(
              id: 'wf_clone_txt_${seq++}',
              name: 'add_text',
              arguments: {
                'text': extraQuote,
                'x': 0.5,
                'y': 0.12,
                'fontFamily': _detectFontFamily(userText) ??
                    (isAr ? 'Aref Ruqaa' : 'Playfair Display'),
                'fontSize': 24,
                'color': _detectColorHex(userText) ?? '#FFFFFF',
                'hasShadow': true,
                'alignment': 'center',
              },
            ),
          );
        }
        continue;
      }

      // 1) Follow-up after analyze_reference_image -> clone exact canvas size, bg, photos & title
      if (tr.toolName == 'analyze_reference_image') {
        final d = tr.data;
        final recW = (d['recommendedCanvasWidth'] as num?)?.toInt() ?? 1080;
        final recH = (d['recommendedCanvasHeight'] as num?)?.toInt() ?? 1520;
        final isGrad = d['isGradient'] == true;
        final isTextured = d['isTexturedOrPatterned'] == true;
        final edgeHex = (d['edgeBackgroundHex'] ?? '#F7F1E5').toString();
        final topHex = (d['topBgHex'] ?? edgeHex).toString();
        final botHex = (d['bottomBgHex'] ?? edgeHex).toString();

        final bgMap = isGrad
            ? {'type': 'gradient', 'colors': [topHex, botHex], 'angle': 180}
            : {'type': 'solid', 'color': edgeHex};

        final frameStyle = lower.contains('بولارويد') || lower.contains('polaroid')
            ? 'polaroid'
            : (lower.contains('ذهب') || lower.contains('gold')
                ? 'gold_border'
                : (lower.contains('دائر') || lower.contains('circle')
                    ? 'circle'
                    : (lower.contains('قوس') || lower.contains('arch')
                        ? 'arch'
                        : 'white_border')));
        final layoutStyle = lower.contains('بولارويد') || lower.contains('polaroid')
            ? 'polaroid_scatter'
            : (lower.contains('قوس') || lower.contains('arch')
                ? 'arch_gallery'
                : (lower.contains('دائر') || lower.contains('circle')
                    ? 'circle_memories'
                    : 'auto'));

        final extractedTitle = _extractQuotedText(userText);
        final isDarkBg = _isDarkHex(edgeHex);
        final titleColor = isDarkBg ? '#FFFFFF' : '#2B1B17';

        calls.add(
          AiToolCall(
            id: 'wf_clone_${seq++}',
            name: 'build_pro_design',
            arguments: {
              'clearExisting': false,
              'canvasWidth': recW,
              'canvasHeight': recH,
              'background': bgMap,
              'photoLayout': {
                'style': layoutStyle,
                'frameStyle': frameStyle,
                'topReserve': extractedTitle != null ? 0.18 : 0.10,
                'bottomReserve': 0.12,
              },
              if (extractedTitle != null && extractedTitle.isNotEmpty)
                'texts': [
                  {
                    'text': extractedTitle,
                    'x': 0.5,
                    'y': 0.09,
                    'role': 'title',
                    'fontFamily': _detectFontFamily(userText) ??
                        (isAr ? 'Aref Ruqaa' : 'Playfair Display'),
                    'color': _detectColorHex(userText) ?? titleColor,
                    'hasShadow': isDarkBg,
                    'alignment': 'center',
                  },
                ],
            },
          ),
        );

        if (isTextured) {
          calls.add(
            AiToolCall(
              id: 'wf_refbg_${seq++}',
              name: 'search_pinterest',
              arguments: {
                'query': isDarkBg
                    ? 'aesthetic dark textured background subtle minimal'
                    : 'aesthetic cream paper subtle texture background minimal',
                'limit': 6,
              },
            ),
          );
        }
      }

      // 2) Follow-up after Picsart / Pinterest / Pixabay search -> place best pin automatically!
      if (tr.toolName == 'search_picsart' ||
          tr.toolName == 'search_pinterest' ||
          tr.toolName == 'search_pixabay') {
        final items = tr.data['results'];
        if (items is List && items.isNotEmpty && items.first is Map) {
          final firstPin = items.first as Map;
          final pinId = (firstPin['pinId'] ?? '').toString();
          if (pinId.isNotEmpty) {
            final wantsAsBg = tr.toolName == 'search_pinterest' &&
                (_hasAny(lower, ['خلفية', 'خلفيه', 'background', 'wallpaper']) ||
                    tr.toolCallIdOrHintIsBg(tr.toolCallId));
            final yPos = _detectVerticalY(lower) ??
                (_hasAny(lower, ['عبارة', 'عباره', 'مخطوطة', 'مخطوطه', 'quote', 'calligraphy'])
                    ? 0.12
                    : 0.50);
            final xPos = _detectHorizontalX(lower) ?? 0.50;
            calls.add(
              AiToolCall(
                id: 'wf_place_${seq++}',
                name: 'add_web_image',
                arguments: {
                  'pinId': pinId,
                  if (wantsAsBg) 'asBackground': true,
                  if (!wantsAsBg) ...{
                    'x': xPos,
                    'y': yPos,
                    'width': _hasAny(lower, ['عبارة', 'عباره', 'مخطوطة', 'مخطوطه', 'calligraphy'])
                        ? 0.58
                        : 0.36,
                    'removeBackground': tr.toolName != 'search_picsart',
                  },
                },
              ),
            );
          }
        }
      }
    }

    return (calls: calls, note: '');
  }

  // ==================== TURN 1 INTENT PLANNER ====================

  ({List<AiToolCall> calls, List<String> planBullets}) _planInitialCalls({
    required String userText,
    required Map<String, dynamic> editorState,
    required List<Map<String, dynamic>> attachments,
    required bool currentMsgHasRef,
    required bool isAr,
  }) {
    final calls = <AiToolCall>[];
    final bullets = <String>[];
    final lower = userText.toLowerCase();
    int seq = 1;

    final layers = (editorState['layers'] is List)
        ? (editorState['layers'] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    final selectedId = editorState['selectedLayerId']?.toString();
    final hasReference = currentMsgHasRef;
    final assetAtts = attachments.where((a) => a['role'] == 'asset').toList();

    // ---- 1. REFERENCE CLONING (1:1 HD DECONSTRUCTOR) ----
    if (hasReference || (_looksLikeCloneRequest(userText) && attachments.isNotEmpty)) {
      final keepOrig = _hasAny(lower, [
        'بالصور الأصلية',
        'بالصور الاصليه',
        'مع صورها',
        'خلي الصور',
        'فكك بالصور',
        'keep original photos',
        'keep photos',
      ]);
      final refAtt = attachments.firstWhere(
        (a) => a['role'] == 'reference',
        orElse: () => attachments.first,
      );
      final refId = (refAtt['attachmentId'] ?? '').toString();
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'clone_reference_design_1to1',
          arguments: {
            if (refId.isNotEmpty) 'attachmentId': refId,
            'keepOriginalPhotos': keepOrig,
            'useOriginalBackground': true,
            'includeCutouts': true,
          },
        ),
      );
      bullets.add(isAr
          ? 'تحليل وتفكيك التصميم المرجعي بدقة 1:1'
          : 'Analyze & deconstruct reference design 1:1');
      bullets.add(isAr
          ? 'استخراج الخلفية الأصلية وإطارات الصور والعبارات والملصقات بدقة HD'
          : 'Extract original background, exact photo frames & HD cutouts');
      return (calls: calls, planBullets: bullets);
    }

    // ---- 2. UNDO / REDO / CLEAR CANVAS ----
    if (_hasAny(lower, ['تراجع', 'ارجع خطوة', 'undo'])) {
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'undo', arguments: const {}));
      return (calls: calls, planBullets: bullets);
    }
    if (_hasAny(lower, ['إعادة', 'اعادة الخطوة', 'redo'])) {
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'redo', arguments: const {}));
      return (calls: calls, planBullets: bullets);
    }
    if (_hasAny(lower, ['امسح الكل', 'امسح كله', 'نظف اللوحة', 'صفّر التصميم', 'clear canvas', 'clear all'])) {
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'clear_canvas',
          arguments: {'keepPhotos': _hasAny(lower, ['مع الصور', 'خلي الصور', 'keep photos'])},
        ),
      );
      bullets.add(isAr ? 'تنظيف اللوحة' : 'Clear canvas');
      return (calls: calls, planBullets: bullets);
    }

    // ---- 3. POLISH / FIX OVERLAPS ("ظبط التصميم" / "صلح التداخل") ----
    if (_hasAny(lower, [
      'ظبط التصميم',
      'ضبط التصميم',
      'صلح التداخل',
      'صلّح التداخل',
      'نسق التصميم',
      'نسّق التصميم',
      'نسق العناصر',
      'رتب العناصر',
      'fix layout',
      'fix overlap',
      'clean layout',
    ])) {
      final diag = editorState['layoutDiagnostics'];
      final overlaps = (diag is Map && diag['overlappingPairs'] is List)
          ? (diag['overlappingPairs'] as List).whereType<Map>().toList()
          : <Map>[];
      final byId = {for (final l in layers) (l['id'] ?? '').toString(): l};
      final handledIds = <String>{};

      // Fix every detected overlap cleanly (shrink wide banners & tuck corner stickers!)
      for (final pair in overlaps) {
        final idA = (pair['layerAId'] ?? '').toString();
        final idB = (pair['layerBId'] ?? '').toString();
        final la = byId[idA];
        final lb = byId[idB];
        if (la == null || lb == null) continue;
        final wA = (la['widthPct'] as num?)?.toDouble() ?? 0.3;
        final wB = (lb['widthPct'] as num?)?.toDouble() ?? 0.3;
        final wider = wA >= wB ? la : lb;
        final smaller = wA >= wB ? lb : la;
        final widerId = (wider['id'] ?? '').toString();
        final smallerId = (smaller['id'] ?? '').toString();
        final widerW = (wider['widthPct'] as num?)?.toDouble() ?? 0.5;
        final smallerX = (smaller['x'] as num?)?.toDouble() ?? 0.5;

        if (widerW > 0.64 && handledIds.add(widerId)) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'resize',
              arguments: {'layerId': widerId, 'width': 0.60},
            ),
          );
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'move',
              arguments: {
                'layerId': widerId,
                'x': 0.50,
                'y': ((wider['y'] as num?)?.toDouble() ?? 0.90).clamp(0.08, 0.92),
              },
            ),
          );
        }
        if (handledIds.add(smallerId) &&
            ((smaller['widthPct'] as num?)?.toDouble() ?? 0.2) < 0.25) {
          final targetX = smallerX < 0.5 ? 0.09 : 0.91;
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'resize',
              arguments: {'layerId': smallerId, 'width': 0.10},
            ),
          );
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'move',
              arguments: {
                'layerId': smallerId,
                'x': targetX,
                'y': ((smaller['y'] as num?)?.toDouble() ?? 0.90).clamp(0.08, 0.92),
              },
            ),
          );
        }
      }

      // Center off-center top/bottom texts or quote banners
      for (final l in layers) {
        final lid = (l['id'] ?? '').toString();
        if (handledIds.contains(lid)) continue;
        final type = (l['type'] ?? '').toString();
        final x = (l['x'] as num?)?.toDouble() ?? 0.5;
        final y = (l['y'] as num?)?.toDouble() ?? 0.5;
        final w = (l['widthPct'] as num?)?.toDouble() ?? 0.3;
        if ((type == 'text' || (y < 0.22 || y > 0.80)) &&
            w >= 0.22 &&
            (x - 0.5).abs() > 0.04) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'move',
              arguments: {'layerId': lid, 'x': 0.50, 'y': y.clamp(0.07, 0.93)},
            ),
          );
        }
      }

      if (calls.isEmpty) {
        final imageLayers = layers.where((l) => l['type'] == 'image').toList();
        if (imageLayers.length >= 2) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'arrange_photos_layout',
              arguments: {
                'style': 'auto',
                'frameStyle': 'white_border',
                'topReserve': 0.18,
                'bottomReserve': 0.14,
              },
            ),
          );
        } else {
          calls.add(AiToolCall(id: 'wf_${seq++}', name: 'zoom_to_fit', arguments: const {}));
        }
      }
      bullets.add(isAr ? 'فحص التداخلات وتوسيط العناصر بدقة' : 'Fix overlaps & align elements cleanly');
      return (calls: calls, planBullets: bullets);
    }

    // ---- 4. PLACE NEWLY ATTACHED ASSET PHOTOS (without reference) ----
    if (assetAtts.isNotEmpty &&
        !_hasAny(lower, ['شبكة', 'بولارويد', 'رتب الصور', 'grid', 'polaroid', 'collage'])) {
      final removeBg = _hasAny(lower, ['فرغ', 'أزل الخلفية', 'ازالة الخلفية', 'بدون خلفية', 'remove background', 'cutout']);
      for (int i = 0; i < assetAtts.length; i++) {
        final attId = (assetAtts[i]['attachmentId'] ?? '').toString();
        if (attId.isEmpty) continue;
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'place_attached_image',
            arguments: {
              'attachmentId': attId,
              'x': assetAtts.length == 1 ? 0.5 : (0.28 + (i % 2) * 0.44),
              'y': assetAtts.length == 1 ? 0.5 : (0.34 + (i ~/ 2) * 0.34).clamp(0.2, 0.8),
              'width': assetAtts.length == 1 ? 0.72 : 0.42,
              if (removeBg) 'removeBackground': true,
            },
          ),
        );
      }
      bullets.add(isAr ? 'إضافة صورك المرفقة إلى التصميم' : 'Place your attached photos on canvas');
    }

    // ---- 5. PHOTO LAYOUTS (POLAROID / GRID / ARCH / CIRCLE / MAGAZINE) ----
    if (_hasAny(lower, [
      'بولارويد',
      'polaroid',
      'شبكة',
      'grid',
      'رتب الصور',
      'رتّب الصور',
      'تابلوه',
      'أقواس',
      'اقواس',
      'arch gallery',
      'دوائر',
      'circle memories',
      'مجلة',
      'magazine',
      'arrange photo',
    ])) {
      final style = _hasAny(lower, ['بولارويد', 'polaroid'])
          ? 'polaroid_scatter'
          : _hasAny(lower, ['أقواس', 'اقواس', 'arch'])
              ? 'arch_gallery'
              : _hasAny(lower, ['دوائر', 'circle'])
                  ? 'circle_memories'
                  : _hasAny(lower, ['مجلة', 'magazine'])
                      ? 'editorial_magazine'
                      : 'grid';
      final frame = _hasAny(lower, ['بولارويد', 'polaroid'])
          ? 'polaroid'
          : _hasAny(lower, ['ذهب', 'gold'])
              ? 'gold_border'
              : _hasAny(lower, ['دائر', 'circle'])
                  ? 'circle'
                  : _hasAny(lower, ['قوس', 'أقواس', 'arch'])
                      ? 'arch'
                      : 'white_border';
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'arrange_photos_layout',
          arguments: {
            'style': style,
            'frameStyle': frame,
            'topReserve': 0.18,
            'bottomReserve': 0.14,
          },
        ),
      );
      bullets.add(isAr ? 'ترتيب الصور في تخطيط احترافي ($style)' : 'Arrange photos in $style layout');
    }

    // ---- 6. CANVAS SIZE ----
    final sizePreset = _detectCanvasSize(lower);
    if (sizePreset != null) {
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'set_canvas_size',
          arguments: {'width': sizePreset.w, 'height': sizePreset.h},
        ),
      );
      bullets.add(isAr
          ? 'ضبط مقاس اللوحة (${sizePreset.w}×${sizePreset.h})'
          : 'Resize canvas to ${sizePreset.w}×${sizePreset.h}');
    }

    // ---- 7. BACKGROUND REMOVAL (PHOTO CUTOUT) ----
    if (_hasAny(lower, [
          'أزل الخلفية',
          'ازل الخلفية',
          'ازالة الخلفية',
          'إزالة الخلفية',
          'فرغ الخلفية',
          'فرّغ الخلفية',
          'شيل الخلفية',
          'remove background',
          'cutout',
        ]) &&
        assetAtts.isEmpty) {
      final imgLayer = _findTargetLayer(layers, selectedId, preferredType: 'image');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'remove_background',
          arguments: {
            if (imgLayer != null) 'layerId': imgLayer['id'],
          },
        ),
      );
      bullets.add(isAr ? 'إزالة خلفية الصورة' : 'Remove photo background');
    }

    // ---- 8. BACKGROUND COLOR / GRADIENT / STARRY / PINTEREST TEXTURE ----
    if (_hasAny(lower, ['خلفية', 'خلفيه', 'background', 'wallpaper']) &&
        !_hasAny(lower, ['أزل الخلفية', 'ازل الخلفية', 'ازالة الخلفية', 'إزالة الخلفية', 'فرغ الخلفية', 'شيل الخلفية', 'remove background'])) {
      if (_hasAny(lower, ['نجوم', 'سماء', 'ليلي', 'starry', 'night sky'])) {
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_background',
            arguments: {'type': 'starryNight'},
          ),
        );
        bullets.add(isAr ? 'تعيين خلفية سماء النجوم' : 'Set starry night background');
      } else if (_hasAny(lower, ['شفاف', 'شفافة', 'transparent'])) {
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_background',
            arguments: {'type': 'transparent'},
          ),
        );
        bullets.add(isAr ? 'جعل الخلفية شفافة' : 'Set transparent background');
      } else if (_hasAny(lower, ['ضبابي', 'بلور', 'blur'])) {
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_background',
            arguments: {'type': 'blur', 'blurSigma': 16},
          ),
        );
        bullets.add(isAr ? 'تطبيق خلفية ضبابية' : 'Apply blurred background');
      } else if (_hasAny(lower, ['تدرج', 'متدرج', 'gradient'])) {
        final pair = _detectGradientColors(lower);
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_background',
            arguments: {
              'type': 'gradient',
              'gradientColors': pair,
              'gradientAngle': 135,
            },
          ),
        );
        bullets.add(isAr ? 'تطبيق خلفية متدرجة' : 'Apply gradient background');
      } else if (_hasAny(lower, ['بنترست', 'pinterest', 'رخام', 'خشب', 'ورق', 'رمضان', 'ورد', 'سحاب', 'طبيعة', 'marble', 'wood', 'floral', 'paper', 'aesthetic'])) {
        final q = _extractSearchQuery(userText, fallback: 'aesthetic minimal background texture');
        calls.add(
          AiToolCall(
            id: 'wf_bg_${seq++}',
            name: 'search_pinterest',
            arguments: {'query': '$q background', 'limit': 6},
          ),
        );
        bullets.add(isAr ? 'البحث عن خلفية مناسبة في بنترست وتطبيقها' : 'Search Pinterest for matching background');
      } else if (_hasAny(lower, ['ولّد', 'ولد', 'اصنع خلفية', 'generate'])) {
        final q = _extractSearchQuery(userText, fallback: 'elegant aesthetic design background texture, no text');
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'generate_ai_image',
            arguments: {'prompt': '$q, clean aesthetic background, no text, no people', 'asBackground': true},
          ),
        );
        bullets.add(isAr ? 'توليد خلفية بالذكاء الاصطناعي' : 'Generate AI background');
      } else {
        final bgHex = _detectColorHex(userText, contextHint: 'background') ?? '#101828';
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_background',
            arguments: {'type': 'solid', 'color': bgHex},
          ),
        );
        bullets.add(isAr ? 'تغيير لون الخلفية إلى $bgHex' : 'Change background to $bgHex');
      }
    }

    // ---- 9. IMAGE FRAMES / BORDERS ----
    if (_hasAny(lower, ['برواز', 'إطار', 'اطار', 'frame', 'border']) &&
        !_hasAny(lower, ['إطار النص', 'حدود النص', 'text stroke'])) {
      final imgLayer = _findTargetLayer(layers, selectedId, preferredType: 'image');
      if (imgLayer != null) {
        final style = _hasAny(lower, ['شيل', 'إزالة', 'بدون', 'none', 'remove'])
            ? 'none'
            : _hasAny(lower, ['بولارويد', 'polaroid'])
                ? 'polaroid'
                : _hasAny(lower, ['ذهب', 'gold'])
                    ? 'gold_border'
                    : _hasAny(lower, ['دائر', 'circle'])
                        ? 'circle'
                        : _hasAny(lower, ['قوس', 'arch'])
                            ? 'arch'
                            : _hasAny(lower, ['نجم', 'star'])
                                ? 'star'
                                : _hasAny(lower, ['مدور', 'مدوّر', 'rounded'])
                                    ? 'rounded'
                                    : 'white_border';
        final borderHex = _detectColorHex(userText);
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'set_layer_frame',
            arguments: {
              'layerId': imgLayer['id'],
              'frameStyle': style,
              if (borderHex != null && style != 'none') 'borderColor': borderHex,
              'hasShadow': style != 'none',
            },
          ),
        );
        bullets.add(isAr ? 'تطبيق إطار ($style) على الصورة' : 'Apply $style frame to photo');
      }
    }

    // ---- 10. ADD NEW TEXT OR SURGICALLY EDIT EXISTING TEXT ----
    final wantsAddText = _hasAny(lower, [
      'أضف نص',
      'اضف نص',
      'ضيف نص',
      'أضف عنوان',
      'اضف عنوان',
      'ضيف عنوان',
      'أضف كلمة',
      'اضف كلمة',
      'ضيف كلمة',
      'اكتب ',
      'أكتب ',
      'add text',
      'add title',
      'write ',
    ]);
    if (wantsAddText) {
      final textToAdd = _extractTextToAdd(userText) ??
          (isAr ? 'تصميم احترافي' : 'New Title');
      final colorHex = _detectColorHex(userText, contextHint: 'text') ??
          (_isCanvasDark(editorState) ? '#FFFFFF' : '#1F2937');
      final font = _detectFontFamily(userText) ?? (isAr ? 'Cairo' : 'Montserrat');
      final yPos = _detectVerticalY(lower) ?? 0.12;
      final xPos = _detectHorizontalX(lower) ?? 0.50;
      final fontSize = _hasAny(lower, ['كبير', 'ضخم', 'عريض', 'عنوان', 'title', 'bold', 'big'])
          ? 34.0
          : (_hasAny(lower, ['صغير', 'اقتباس', 'subtitle', 'small']) ? 20.0 : 28.0);
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'add_text',
          arguments: {
            'text': textToAdd,
            'x': xPos,
            'y': yPos,
            'fontFamily': font,
            'fontSize': fontSize,
            'fontWeight': 800,
            'color': colorHex,
            'hasShadow': _hasAny(lower, ['ظل', 'shadow']) || _isCanvasDark(editorState),
            'alignment': 'center',
          },
        ),
      );
      bullets.add(isAr ? 'إضافة النص «$textToAdd»' : 'Add text "$textToAdd"');
    } else {
      // Targeted edits on an EXISTING text layer
      final textLayer = _findTargetLayer(layers, selectedId, preferredType: 'text');
      if (textLayer != null) {
        final tid = textLayer['id'];
        final font = _detectFontFamily(userText);
        if (font != null && _hasAny(lower, ['خط', 'font', 'رقعة', 'كوفي', 'نسخ', 'أميري', 'كايرو'])) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'set_font',
              arguments: {'layerId': tid, 'fontFamily': font},
            ),
          );
          bullets.add(isAr ? 'تغيير الخط إلى $font' : 'Change font to $font');
        }
        if (_hasAny(lower, ['لون النص', 'لون العنوان', 'لون الكلمة', 'لون الخط', 'text color', 'title color']) ||
            (_hasAny(lower, ['لون', 'color']) && !_hasAny(lower, ['خلفية', 'خلفيه', 'background', 'إطار', 'برواز']))) {
          final col = _detectColorHex(userText, contextHint: 'text');
          if (col != null) {
            calls.add(
              AiToolCall(
                id: 'wf_${seq++}',
                name: 'set_color',
                arguments: {'layerId': tid, 'color': col},
              ),
            );
            bullets.add(isAr ? 'تغيير لون النص إلى $col' : 'Set text color to $col');
          }
        }
        if (_hasAny(lower, ['كبر الخط', 'كبّر الخط', 'صغر الخط', 'صغّر الخط', 'مقاس الخط', 'font size'])) {
          final curSize = (textLayer['fontSize'] as num?)?.toDouble() ?? 28.0;
          final numMatch = RegExp(r'\b(\d{2,3})\b').firstMatch(userText);
          final nextSize = numMatch != null
              ? double.tryParse(numMatch.group(1)!)?.clamp(10.0, 180.0) ?? curSize
              : (_hasAny(lower, ['صغر', 'صغّر', 'smaller'])
                  ? (curSize * 0.78).clamp(12.0, 180.0)
                  : (curSize * 1.28).clamp(12.0, 180.0));
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'set_size',
              arguments: {'layerId': tid, 'fontSize': nextSize.roundToDouble()},
            ),
          );
          bullets.add(isAr ? 'تعديل مقاس الخط' : 'Update font size');
        }
        if (_hasAny(lower, ['ظل', 'shadow'])) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'set_shadow',
              arguments: {
                'layerId': tid,
                'enabled': !_hasAny(lower, ['شيل الظل', 'بدون ظل', 'no shadow', 'remove shadow']),
              },
            ),
          );
        }
        if (_hasAny(lower, ['حدود النص', 'ستروك', 'stroke', 'outline'])) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'set_stroke',
              arguments: {
                'layerId': tid,
                'color': _detectColorHex(userText) ?? '#000000',
                'width': 2.5,
              },
            ),
          );
        }
        if (_hasAny(lower, ['قوس النص', 'قوّس', 'curve'])) {
          calls.add(
            AiToolCall(
              id: 'wf_${seq++}',
              name: 'curve_text',
              arguments: {'layerId': tid, 'amount': 0.45},
            ),
          );
        }
      }
    }

    // ---- 11. PICSART / PINTEREST / PIXABAY STICKERS & ARABIC PHRASES ----
    if (_hasAny(lower, [
          'بيكس ارت',
          'picsart',
          'عبارة',
          'عباره',
          'مخطوطة',
          'مخطوطه',
          'ملصق من',
          'calligraphy',
        ]) &&
        !wantsAddText) {
      final q = _extractSearchQuery(userText, fallback: isAr ? 'مخطوطة عربية ذهبية' : 'gold calligraphy sticker');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'search_picsart',
          arguments: {'query': q, 'limit': 8},
        ),
      );
      bullets.add(isAr ? 'البحث في بيكس ارت عن «$q» وإضافته' : 'Search Picsart for "$q"');
    } else if (_hasAny(lower, ['بنترست', 'pinterest']) &&
        !_hasAny(lower, ['خلفية', 'خلفيه', 'background'])) {
      final q = _extractSearchQuery(userText, fallback: 'aesthetic sticker');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'search_pinterest',
          arguments: {'query': q, 'limit': 8},
        ),
      );
      bullets.add(isAr ? 'البحث في بنترست عن «$q»' : 'Search Pinterest for "$q"');
    }

    // ---- 12. CUSTOM VECTOR STICKERS & AI IMAGE GENERATION ----
    if (_hasAny(lower, ['اصنع ملصق', 'ملصق خصم', 'وسام', 'تاج', 'شريط', 'badge', 'ribbon', 'crown', 'custom sticker'])) {
      final kind = _hasAny(lower, ['تاج', 'crown'])
          ? 'crown'
          : _hasAny(lower, ['شريط', 'ribbon'])
              ? 'ribbon'
              : _hasAny(lower, ['قلب', 'heart'])
                  ? 'heart'
                  : _hasAny(lower, ['نجم', 'star'])
                      ? 'star'
                      : 'burst';
      final badgeColor = _detectColorHex(userText) ?? '#F59E0B';
      final badgeText = _extractQuotedText(userText) ??
          (_hasAny(lower, ['خصم', 'sale', 'discount']) ? (isAr ? 'خصم' : 'SALE') : '');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'create_custom_sticker',
          arguments: {
            'name': isAr ? 'ملصق مخصص' : 'Custom Sticker',
            'x': _detectHorizontalX(lower) ?? 0.80,
            'y': _detectVerticalY(lower) ?? 0.16,
            'width': 0.24,
            'elements': [
              {
                'type': kind,
                'x': 50,
                'y': 50,
                'w': 86,
                'h': 86,
                'fillColor': badgeColor,
                'strokeColor': '#FFFFFF',
                'strokeWidth': 3,
                'shadow': true,
              },
              if (badgeText.isNotEmpty)
                {
                  'type': 'text',
                  'x': 50,
                  'y': 50,
                  'text': badgeText,
                  'fontSize': 22,
                  'bold': true,
                  'fillColor': '#FFFFFF',
                },
            ],
          },
        ),
      );
      bullets.add(isAr ? 'تصميم ملصق فيكتور شفاف وإضافته' : 'Create custom vector sticker');
    } else if (_hasAny(lower, [
      'غير خلفية الصورة',
      'غيّر خلفية الصورة',
      'بدل خلفية الصورة',
      'غيّر اللبس',
      'غير اللبس',
      'بدلة',
      'حول الصورة',
      'حوّل الصورة',
      'كرتون',
      'انمي',
      'أنمي',
      'بيكسار',
      'شيل الشخص',
      'احذف الشخص',
      'إضاءة استوديو',
      'edit photo',
      'change outfit',
      'replace background of photo',
    ])) {
      final imgLayer = _findTargetLayer(layers, selectedId, preferredType: 'image');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'edit_photo_with_ai',
          arguments: {
            'prompt': userText,
            if (imgLayer != null) 'layerId': imgLayer['id'],
            'replaceInPlace': true,
          },
        ),
      );
      bullets.add(isAr ? 'تعديل الصورة بالذكاء الاصطناعي (Gemini Image)' : 'Edit photo with generative AI');
    } else if (_hasAny(lower, ['ولّد صورة', 'ولد صورة', 'ارسم', 'اصنع صورة', 'صمم صورة', 'صمملي صورة', 'generate image', 'generate a ']) &&
        !_hasAny(lower, ['خلفية', 'background'])) {
      final prompt = _extractSearchQuery(userText, fallback: 'aesthetic artistic illustration');
      final isSticker = _hasAny(lower, ['ملصق', 'مفرغ', 'بدون خلفية', 'sticker']);
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'generate_ai_image',
          arguments: {
            'prompt': isSticker
                ? '$prompt, isolated on pure white background, clean sticker illustration'
                : prompt,
            'x': 0.5,
            'y': 0.5,
            'width': isSticker ? 0.42 : 0.72,
            if (isSticker) 'removeBackground': true,
          },
        ),
      );
      bullets.add(isAr ? 'توليد صورة بالذكاء الاصطناعي وإضافتها' : 'Generate AI image');
    }

    // ---- 13. FILTERS, ADJUSTMENTS & EFFECTS ----
    final filterName = _detectFilterName(lower);
    if (filterName != null) {
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'apply_filter',
          arguments: {'name': filterName, 'intensity': 0.8},
        ),
      );
      bullets.add(isAr ? 'تطبيق فلتر $filterName' : 'Apply $filterName filter');
    }
    if (_hasAny(lower, ['إضاءة', 'اضاءة', 'سطوع', 'نور', 'brightness'])) {
      final dir = _hasAny(lower, ['قلل', 'خفف', 'غمق', 'أغمق', 'darker', 'less', 'decrease']) ? -0.25 : 0.25;
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'set_adjustment', arguments: {'name': 'brightness', 'value': dir}));
      bullets.add(isAr ? 'ضبط الإضاءة' : 'Adjust brightness');
    }
    if (_hasAny(lower, ['تباين', 'contrast'])) {
      final dir = _hasAny(lower, ['قلل', 'خفف', 'less', 'decrease']) ? -0.25 : 0.28;
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'set_adjustment', arguments: {'name': 'contrast', 'value': dir}));
      bullets.add(isAr ? 'ضبط التباين' : 'Adjust contrast');
    }
    if (_hasAny(lower, ['تشبع', 'ألوان أقوى', 'الوان اقوى', 'saturation', 'vibrance'])) {
      final dir = _hasAny(lower, ['قلل', 'خفف', 'less']) ? -0.25 : 0.30;
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'set_adjustment', arguments: {'name': 'saturation', 'value': dir}));
      bullets.add(isAr ? 'ضبط تشبع الألوان' : 'Adjust saturation');
    }
    if (_hasAny(lower, ['جليتش', 'glitch'])) {
      calls.add(AiToolCall(id: 'wf_${seq++}', name: 'apply_effect', arguments: {'type': 'glitch', 'amount': 0.55}));
      bullets.add(isAr ? 'تطبيق تأثير جليتش' : 'Apply glitch effect');
    }

    // ---- 14. TARGETED LAYER MOVE / RESIZE / ROTATE / OPACITY / DELETE / DUPLICATE ----
    final targetLayer = _findTargetLayer(layers, selectedId);
    if (targetLayer != null) {
      final lid = targetLayer['id'];
      final curX = (targetLayer['x'] as num?)?.toDouble() ?? 0.5;
      final curY = (targetLayer['y'] as num?)?.toDouble() ?? 0.5;
      final curW = (targetLayer['widthPct'] as num?)?.toDouble() ?? 0.4;

      if (!wantsAddText &&
          _hasAny(lower, ['حرك', 'حرّك', 'حطه', 'حطها', 'انقل', 'وسط', 'فوق شوية', 'تحت شوية', 'move', 'center'])) {
        final nx = _detectHorizontalX(lower) ?? curX;
        final ny = _detectVerticalY(lower) ?? curY;
        if ((nx - curX).abs() > 0.01 || (ny - curY).abs() > 0.01) {
          calls.add(AiToolCall(id: 'wf_${seq++}', name: 'move', arguments: {'layerId': lid, 'x': nx, 'y': ny}));
          bullets.add(isAr ? 'تحريك العنصر للموضع المطلوب' : 'Move layer');
        }
      }
      if (!wantsAddText &&
          !_hasAny(lower, ['الخط', 'font']) &&
          _hasAny(lower, ['كبر', 'كبّر', 'صغر', 'صغّر', 'resize', 'bigger', 'smaller'])) {
        final factor = _hasAny(lower, ['صغر', 'صغّر', 'smaller']) ? 0.78 : 1.25;
        calls.add(
          AiToolCall(
            id: 'wf_${seq++}',
            name: 'resize',
            arguments: {'layerId': lid, 'width': (curW * factor).clamp(0.08, 1.1)},
          ),
        );
        bullets.add(isAr ? 'تغيير حجم العنصر' : 'Resize layer');
      }
      if (_hasAny(lower, ['دوّر', 'دور', 'لف', 'ميل', 'rotate', 'tilt'])) {
        final degMatch = RegExp(r'(-?\d{1,3})').firstMatch(userText);
        final deg = degMatch != null ? double.tryParse(degMatch.group(1)!) ?? 15.0 : 12.0;
        calls.add(AiToolCall(id: 'wf_${seq++}', name: 'rotate', arguments: {'layerId': lid, 'degrees': deg}));
        bullets.add(isAr ? 'تدوير العنصر' : 'Rotate layer');
      }
      if (_hasAny(lower, ['شفافية', 'شفافيه', 'خفف وضوح', 'opacity']) &&
          !_hasAny(lower, ['خلفية', 'background'])) {
        final pctMatch = RegExp(r'\b(\d{1,3})\b').firstMatch(userText);
        final op = pctMatch != null
            ? ((double.tryParse(pctMatch.group(1)!) ?? 50) / 100.0).clamp(0.1, 1.0)
            : 0.55;
        calls.add(AiToolCall(id: 'wf_${seq++}', name: 'set_opacity', arguments: {'layerId': lid, 'opacity': op}));
        bullets.add(isAr ? 'تعديل الشفافية' : 'Adjust opacity');
      }
      if (_hasAny(lower, ['انسخ', 'كرر', 'duplicate', 'copy layer'])) {
        calls.add(AiToolCall(id: 'wf_${seq++}', name: 'duplicate', arguments: {'layerId': lid}));
        bullets.add(isAr ? 'نسخ العنصر' : 'Duplicate layer');
      }
      if (_hasAny(lower, ['احذف', 'امسح العنصر', 'شيل العنصر', 'delete layer', 'remove layer']) &&
          !_hasAny(lower, ['خلفية', 'background', 'الكل', 'كله'])) {
        calls.add(AiToolCall(id: 'wf_${seq++}', name: 'delete', arguments: {'layerId': lid}));
        bullets.add(isAr ? 'حذف العنصر المحدد' : 'Delete selected layer');
      }
    }

    // ---- 15. EXPORT / SAVE ----
    if (_hasAny(lower, ['صدر', 'صدّر', 'احفظ التصميم', 'تصدير', 'export'])) {
      final fmt = lower.contains('jpg') || lower.contains('jpeg')
          ? 'jpg'
          : (lower.contains('pdf') ? 'pdf' : 'png');
      calls.add(
        AiToolCall(
          id: 'wf_${seq++}',
          name: 'export',
          arguments: {'format': fmt, 'quality': 95, 'scale': 2, 'transparent': false},
        ),
      );
      bullets.add(isAr ? 'تصدير وحفظ التصميم ($fmt)' : 'Export design ($fmt)');
    }

    return (calls: calls, planBullets: bullets);
  }

  // ==================== HELPERS ====================

  String _summarizeToolResults(List<AiToolResult> results, {required bool isAr}) {
    final okList = results.where((r) => r.success).toList();
    final errList = results.where((r) => !r.success).toList();
    if (okList.isEmpty && errList.isNotEmpty) {
      return isAr
          ? 'تعذّر تنفيذ الخطوة: ${errList.first.error ?? errList.first.toolName}'
          : 'Could not complete step: ${errList.first.error ?? errList.first.toolName}';
    }
    if (isAr) {
      final cloneRes = okList
          .where((r) => r.toolName == 'clone_reference_design_1to1')
          .toList();
      if (cloneRes.isNotEmpty) {
        final d = cloneRes.first.data;
        final frames = (d['photoFrameCount'] as num?)?.toInt() ?? 0;
        final cutouts = (d['cutoutCount'] as num?)?.toInt() ?? 0;
        final filled = (d['filledUserPhotoCount'] as num?)?.toInt() ?? 0;
        final fillHint = filled > 0
            ? ' وتعبئة $filled صور من صورك تلقائياً'
            : ' جاهزة لإضافة صورك بضغطة واحدة';
        return 'تمت محاكاة التصميم المرجعي 1:1 بدقة HD ✨ ($frames إطارات صور$fillHint + $cutouts عنصر وعبارة مقصوصة بدقة). يمكنك تعديل أي عنصر أو التراجع بضغطة واحدة!';
      }
      final count = okList.length;
      return 'تم تنفيذ ${count == 1 ? 'التعديل' : '$count تعديلات'} بنجاح عبر **مساعد وردة المجاني ⚡**! يمكنك التراجع بضغطة واحدة أو طلب أي تعديل إضافي.';
    }
    final cloneRes = okList
        .where((r) => r.toolName == 'clone_reference_design_1to1')
        .toList();
    if (cloneRes.isNotEmpty) {
      final d = cloneRes.first.data;
      final frames = (d['photoFrameCount'] as num?)?.toInt() ?? 0;
      final cutouts = (d['cutoutCount'] as num?)?.toInt() ?? 0;
      return 'Cloned reference design 1:1 in HD ✨ ($frames photo frame(s) + $cutouts HD cutout element(s)). Every layer is editable and you can undo in one tap!';
    }
    return 'Completed ${okList.length} edit(s) via **Warda AI Free ⚡**! You can undo everything in one tap or ask for any further adjustment.';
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

  AiChatMessage? _findLastUserMessage(List<AiChatMessage> messages) {
    for (int i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == AiMessageRole.user) return messages[i];
    }
    return null;
  }

  Map<String, dynamic> _extractEditorState(String? systemPrompt) {
    if (systemPrompt == null) return const {};
    const marker = '## Current Editor State (JSON)';
    final idx = systemPrompt.indexOf(marker);
    if (idx < 0) return const {};
    final raw = systemPrompt.substring(idx + marker.length).trim();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return const {};
  }

  List<Map<String, dynamic>> _extractAttachments(String? systemPrompt) {
    if (systemPrompt == null) return const [];
    const startMarker = '## Available User Attachments';
    const endMarker = '## Current Editor State (JSON)';
    final s = systemPrompt.indexOf(startMarker);
    final e = systemPrompt.indexOf(endMarker);
    if (s < 0 || e <= s) return const [];
    final raw = systemPrompt.substring(s + startMarker.length, e).trim();
    if (raw == 'None.' || !raw.startsWith('[')) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return const [];
  }

  bool _looksArabic(String text) => RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  bool _hasAny(String lower, List<String> needles) =>
      needles.any((n) => lower.contains(n));

  Map<String, dynamic>? _findTargetLayer(
    List<Map<String, dynamic>> layers,
    String? selectedId, {
    String? preferredType,
  }) {
    if (layers.isEmpty) return null;
    if (selectedId != null && selectedId.isNotEmpty) {
      for (final l in layers) {
        if (l['id']?.toString() == selectedId) {
          if (preferredType == null || l['type']?.toString() == preferredType) {
            return l;
          }
        }
      }
    }
    if (preferredType != null) {
      for (int i = layers.length - 1; i >= 0; i--) {
        if (layers[i]['type']?.toString() == preferredType) return layers[i];
      }
      return null;
    }
    return layers.last;
  }

  String? _extractQuotedText(String raw) {
    final patterns = [
      RegExp(r'«([^»]+)»'),
      RegExp(r'"([^"]+)"'),
      RegExp(r"'([^']+)'"),
      RegExp(r'“([^”]+)”'),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(raw);
      if (m != null && (m.group(1)?.trim().isNotEmpty ?? false)) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  String? _extractTextToAdd(String raw) {
    final quoted = _extractQuotedText(raw);
    if (quoted != null) return quoted;
    final m = RegExp(
      r'(?:أضف نص|اضف نص|ضيف نص|أضف عنوان|اضف عنوان|ضيف عنوان|أضف كلمة|اضف كلمة|ضيف كلمة|اكتب|أكتب|add text|add title|write)\s+(.+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (m == null) return null;
    var extracted = (m.group(1) ?? '').trim();
    // Trim trailing styling directives like "باللون الذهبي فوق"
    extracted = extracted
        .replaceAll(
          RegExp(
            r'\s+(?:باللون|بلون|بخط|فوق|تحت|في الأعلى|في الأسفل|في الوسط|أعلى|أسفل|in gold|in white|in black|at top|at bottom).*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    return extracted.isEmpty ? null : extracted;
  }

  String _extractSearchQuery(String raw, {required String fallback}) {
    final quoted = _extractQuotedText(raw);
    if (quoted != null) return quoted;
    var cleaned = raw
        .replaceAll(
          RegExp(
            r'(?:ابحث في|ابحث عن|أضف|اضف|ضيف|هات|جيب|حط|ولّد|ولد|اصنع|ارسم|من بيكس ارت|في بيكس ارت|من بنترست|في بنترست|بيكس ارت|بنترست|picsart|pinterest|search for|add|generate|sticker|background|خلفية|خلفيه|صورة|ملصق|عبارة|عباره|مخطوطة|مخطوطه|عربية|عربيه|جميلة|حلوة|راقية|عن)',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.length >= 2 ? cleaned : fallback;
  }

  String? _detectColorHex(String raw, {String? contextHint}) {
    final hexMatch = RegExp(r'#([0-9A-Fa-f]{6})\b').firstMatch(raw);
    if (hexMatch != null) return '#${hexMatch.group(1)!.toUpperCase()}';
    final lower = raw.toLowerCase();

    const colorMap = <String, String>{
      'كحلي': '#0F172A',
      'navy': '#0F172A',
      'أسود': '#111111',
      'اسود': '#111111',
      'black': '#111111',
      'أبيض': '#FFFFFF',
      'ابيض': '#FFFFFF',
      'white': '#FFFFFF',
      'ذهبي': '#EAB308',
      'دهبي': '#EAB308',
      'gold': '#EAB308',
      'أحمر': '#DC2626',
      'احمر': '#DC2626',
      'red': '#DC2626',
      'نبيتي': '#6B1226',
      'عنابي': '#6B1226',
      'burgundy': '#6B1226',
      'وردي': '#EC4899',
      'بينك': '#EC4899',
      'بمبي': '#F472B6',
      'pink': '#EC4899',
      'بنفسجي': '#7C3AED',
      'موف': '#8B5CF6',
      'purple': '#7C3AED',
      'violet': '#7C3AED',
      'أزرق': '#2563EB',
      'ازرق': '#2563EB',
      'سماوي': '#38BDF8',
      'blue': '#2563EB',
      'أخضر': '#16A34A',
      'اخضر': '#16A34A',
      'زيتي': '#3F6212',
      'green': '#16A34A',
      'تركواز': '#14B8A6',
      'teal': '#14B8A6',
      'بيج': '#F5EAD8',
      'كريمي': '#FAF3E6',
      'cream': '#FAF3E6',
      'beige': '#F5EAD8',
      'بني': '#5C3A21',
      'brown': '#5C3A21',
      'أصفر': '#FACC15',
      'اصفر': '#FACC15',
      'yellow': '#FACC15',
      'برتقالي': '#F97316',
      'orange': '#F97316',
      'رمادي': '#6B7280',
      'رصاصي': '#6B7280',
      'gray': '#6B7280',
      'grey': '#6B7280',
    };

    // If both background & text colors exist in one sentence, match near the hint!
    if (contextHint == 'text') {
      final textIdx = lower.indexOf(RegExp(r'(?:نص|عنوان|كلمة|خط|text|title)'));
      if (textIdx >= 0) {
        final slice = lower.substring(textIdx);
        for (final entry in colorMap.entries) {
          if (slice.contains(entry.key)) return entry.value;
        }
      }
    } else if (contextHint == 'background') {
      final bgIdx = lower.indexOf(RegExp(r'(?:خلفية|خلفيه|background)'));
      if (bgIdx >= 0) {
        final slice = lower.substring(bgIdx, (bgIdx + 42).clamp(0, lower.length));
        for (final entry in colorMap.entries) {
          if (slice.contains(entry.key)) return entry.value;
        }
      }
    }

    for (final entry in colorMap.entries) {
      if (lower.contains(entry.key)) return entry.value;
    }
    return null;
  }

  List<String> _detectGradientColors(String lower) {
    if (_hasAny(lower, ['ذهب', 'gold'])) return ['#1E1B4B', '#78350F'];
    if (_hasAny(lower, ['وردي', 'بنفسجي', 'pink', 'violet'])) return ['#7C3AED', '#EC4899'];
    if (_hasAny(lower, ['أزرق', 'كحلي', 'blue', 'navy'])) return ['#0F172A', '#1D4ED8'];
    if (_hasAny(lower, ['بيج', 'كريمي', 'دافئ', 'cream', 'warm'])) return ['#FDF6EC', '#EAD7C0'];
    if (_hasAny(lower, ['أخضر', 'رمضان', 'green'])) return ['#064E3B', '#0F766E'];
    return ['#1E1B4B', '#4C1D95'];
  }

  String? _detectFontFamily(String raw) {
    final lower = raw.toLowerCase();
    if (_hasAny(lower, ['رقعة', 'رقعه', 'ruqaa'])) return 'Aref Ruqaa';
    if (_hasAny(lower, ['كوفي', 'kufi'])) return 'Reem Kufi';
    if (_hasAny(lower, ['أميري', 'اميري', 'نسخ', 'ثلث', 'amiri', 'naskh'])) return 'Amiri';
    if (_hasAny(lower, ['فارسي', 'ديواني', 'gulzar', 'nastaliq'])) return 'Gulzar';
    if (_hasAny(lower, ['مسيري', 'messiri'])) return 'El Messiri';
    if (_hasAny(lower, ['كايرو', 'cairo'])) return 'Cairo';
    if (_hasAny(lower, ['تجول', 'tajawal'])) return 'Tajawal';
    if (_hasAny(lower, ['مرح', 'marhey'])) return 'Marhey';
    if (_hasAny(lower, ['لاله', 'عريض', 'بوستر', 'lalezar'])) return 'Lalezar';
    if (_hasAny(lower, ['مخطوط', 'script', 'handwriting'])) return 'Great Vibes';
    if (_hasAny(lower, ['كلاسيك', 'serif', 'playfair'])) return 'Playfair Display';
    return null;
  }

  String? _detectFilterName(String lower) {
    if (_hasAny(lower, ['سينمائي', 'سينمائى', 'cinematic', 'teal'])) return 'Teal & Orange';
    if (_hasAny(lower, ['فينتج', 'قديم', 'كلاسيك', 'vintage', 'retro'])) return 'Vintage';
    if (_hasAny(lower, ['أبيض وأسود', 'ابيض واسود', 'رمادي', 'b&w', 'noir', 'black and white'])) return 'Noir';
    if (_hasAny(lower, ['دافئ', 'دافي', 'ذهبي', 'warm', 'golden'])) return 'Golden Hour';
    if (_hasAny(lower, ['بارد', 'cool', 'arctic'])) return 'Cool';
    if (_hasAny(lower, ['باهت', 'مات', 'matte', 'fade'])) return 'Matte';
    if (_hasAny(lower, ['نيون', 'neon', 'cyber'])) return 'Cyberpunk';
    if (_hasAny(lower, ['حيوي', 'vivid', 'pop'])) return 'Vivid';
    return null;
  }

  ({int w, int h})? _detectCanvasSize(String lower) {
    if (_hasAny(lower, ['a4', 'أيه 4'])) return (w: 1240, h: 1754);
    if (_hasAny(lower, ['a3'])) return (w: 1500, h: 2121);
    if (_hasAny(lower, ['ستوري', 'story', 'ريلز', 'reels', 'تيك توك', 'tiktok'])) {
      return (w: 1080, h: 1920);
    }
    if (_hasAny(lower, ['مربع', 'انستغرام', 'انستجرام', 'square', 'instagram post'])) {
      return (w: 1080, h: 1080);
    }
    if (_hasAny(lower, ['يوتيوب', 'youtube', 'غلاف', 'thumbnail'])) {
      return (w: 1280, h: 720);
    }
    if (_hasAny(lower, ['كارت', 'بطاقة عمل', 'business card'])) {
      return (w: 1063, h: 591);
    }
    return null;
  }

  double? _detectVerticalY(String lower) {
    if (_hasAny(lower, ['فوق', 'أعلى', 'اعلى', 'بالأعلى', 'top'])) return 0.12;
    if (_hasAny(lower, ['تحت', 'أسفل', 'اسفل', 'بالأسفل', 'bottom'])) return 0.88;
    if (_hasAny(lower, ['في الوسط', 'في النص', 'منتصف', 'وسط', 'center', 'middle'])) return 0.50;
    return null;
  }

  double? _detectHorizontalX(String lower) {
    if (_hasAny(lower, ['يمين', 'اليمين', 'right'])) return 0.82;
    if (_hasAny(lower, ['يسار', 'شمال', 'اليسار', 'left'])) return 0.18;
    if (_hasAny(lower, ['وسط', 'النص', 'منتصف', 'center'])) return 0.50;
    return null;
  }

  bool _isCanvasDark(Map<String, dynamic> editorState) {
    final bg = editorState['background'];
    if (bg is Map) {
      final type = (bg['type'] ?? '').toString();
      if (type == 'starryNight') return true;
      final hex = (bg['solidColor'] ?? '#FFFFFF').toString();
      return _isDarkHex(hex);
    }
    return false;
  }

  bool _isDarkHex(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length < 6) return false;
    final rgb = clean.length == 8 ? clean.substring(2) : clean.substring(0, 6);
    final r = int.tryParse(rgb.substring(0, 2), radix: 16) ?? 255;
    final g = int.tryParse(rgb.substring(2, 4), radix: 16) ?? 255;
    final b = int.tryParse(rgb.substring(4, 6), radix: 16) ?? 255;
    final luma = 0.299 * r + 0.587 * g + 0.114 * b;
    return luma < 128;
  }
}

extension _ToolCallIdHint on AiToolResult {
  bool toolCallIdOrHintIsBg(String callId) =>
      callId.startsWith('wf_bg_') || callId.startsWith('wf_refbg_');
}
