import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../models/ai_models.dart';
import '../providers/ai_model_catalog_service.dart';
import '../providers/warda_free_ai_provider.dart';
import '../ui/ai_model_picker_sheet.dart';
import 'ai_settings_provider.dart';

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final _apiKeyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  final _headerKeyCtrl = TextEditingController();
  final _headerValCtrl = TextEditingController();

  bool _obscureKey = true;
  bool _loadedKey = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    final cfg = ref.read(aiSettingsProvider).config;
    _modelCtrl.text = cfg.modelName;
    _baseUrlCtrl.text = cfg.baseUrl;
    _loadKeyForCurrentProvider();
  }

  Future<void> _loadKeyForCurrentProvider() async {
    final key = await ref.read(aiSettingsProvider.notifier).readCurrentApiKey();
    if (!mounted) return;
    setState(() {
      _apiKeyCtrl.text = key;
      _loadedKey = true;
    });
  }

  void _syncControllersFromState() {
    final cfg = ref.read(aiSettingsProvider).config;
    _modelCtrl.text = cfg.modelName;
    _baseUrlCtrl.text = cfg.baseUrl;
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _baseUrlCtrl.dispose();
    _headerKeyCtrl.dispose();
    _headerValCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAll({bool showToast = true}) async {
    final notifier = ref.read(aiSettingsProvider.notifier);
    await notifier.updateConfig(
      modelName: _modelCtrl.text.trim().isEmpty
          ? AiSettingsNotifier.defaultModelFor(
              ref.read(aiSettingsProvider).config.providerKind,
            )
          : _modelCtrl.text.trim(),
      baseUrl: _baseUrlCtrl.text.trim(),
    );
    await notifier.saveApiKey(_apiKeyCtrl.text);
    if (!mounted || !showToast) return;
    final isAr = AppStrings.of(context).isAr;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isAr
              ? 'تم حفظ إعدادات المساعد الذكي بأمان على جهازك ✓'
              : 'AI Settings saved securely on device ✓',
        ),
      ),
    );
  }

  Future<void> _onSelectProvider(AiProviderKind kind) async {
    await ref.read(aiSettingsProvider.notifier).setProviderKind(kind);
    _syncControllersFromState();
    await _loadKeyForCurrentProvider();
  }

  Future<void> _applyQuickPreset({
    required AiProviderKind kind,
    required String baseUrl,
    required String model,
  }) async {
    await ref.read(aiSettingsProvider.notifier).applyPreset(
          kind: kind,
          baseUrl: baseUrl,
          modelName: model,
        );
    _syncControllersFromState();
    await _loadKeyForCurrentProvider();
  }

  Future<void> _openModelPicker() async {
    final cfg = ref.read(aiSettingsProvider).config.copyWith(
          baseUrl: _baseUrlCtrl.text.trim().isEmpty
              ? ref.read(aiSettingsProvider).config.baseUrl
              : _baseUrlCtrl.text.trim(),
          modelName: _modelCtrl.text.trim().isEmpty
              ? ref.read(aiSettingsProvider).config.modelName
              : _modelCtrl.text.trim(),
        );
    final selected = await AiModelPickerSheet.show(
      context,
      config: cfg,
      apiKey: _apiKeyCtrl.text.trim(),
    );
    if (selected != null && mounted) {
      _modelCtrl.text = selected;
      if (selected == WardaFreeAiProvider.builtInModelId) {
        await ref.read(aiSettingsProvider.notifier).activateBuiltInFree();
        _syncControllersFromState();
      } else {
        await ref
            .read(aiSettingsProvider.notifier)
            .updateConfig(modelName: selected);
      }
      setState(() {});
    }
  }

  Future<void> _handleOpenRouterSignIn(bool isAr) async {
    final res = await ref
        .read(aiSettingsProvider.notifier)
        .signInWithOpenRouter(isAr: isAr);
    if (!mounted) return;
    _syncControllersFromState();
    await _loadKeyForCurrentProvider();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: res.ok ? AppColors.success : AppColors.danger,
        content: Text(res.message),
      ),
    );
  }

  Future<void> _openQuickConnectDialog({
    required bool isAr,
    required String title,
    required String subtitle,
    required String tokenPageUrl,
    required String tokenHint,
    required AiProviderKind kind,
    required String baseUrl,
    required String defaultModel,
  }) async {
    final ctrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(subtitle, style: const TextStyle(fontSize: 12.5, height: 1.4)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => launchUrl(
                Uri.parse(tokenPageUrl),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              label: Text(
                isAr ? '1) افتح صفحة الحصول على المفتاح مجاناً' : '1) Get free key in browser',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              obscureText: true,
              autocorrect: false,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: isAr ? '2) الصق المفتاح هنا' : '2) Paste key here',
                hintText: tokenHint,
                prefixIcon: const Icon(Icons.key_rounded, size: 18),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isAr ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (ctrl.text.trim().isEmpty) return;
              await ref.read(aiSettingsProvider.notifier).savePresetWithKey(
                    kind: kind,
                    baseUrl: baseUrl,
                    modelName: defaultModel,
                    apiKey: ctrl.text.trim(),
                  );
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryViolet,
            ),
            child: Text(isAr ? 'ربط وتفعيل ✓' : 'Connect & Activate'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (saved == true && mounted) {
      _syncControllersFromState();
      await _loadKeyForCurrentProvider();
      final testRes = await ref.read(aiSettingsProvider.notifier).testConnection();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: testRes.ok ? AppColors.success : AppColors.danger,
          content: Text(
            testRes.ok
                ? (isAr ? 'تم الربط بنجاح والنموذج جاهز للعمل ✓' : 'Connected & verified ✓')
                : testRes.message,
          ),
        ),
      );
    }
  }

  Future<void> _addCustomHeader() async {
    final k = _headerKeyCtrl.text.trim();
    final v = _headerValCtrl.text.trim();
    if (k.isEmpty || v.isEmpty) return;
    final existing = Map<String, String>.from(
      ref.read(aiSettingsProvider).config.customHeaders,
    );
    existing[k] = v;
    await ref.read(aiSettingsProvider.notifier).updateConfig(
          customHeaders: existing,
        );
    _headerKeyCtrl.clear();
    _headerValCtrl.clear();
  }

  Future<void> _removeCustomHeader(String key) async {
    final existing = Map<String, String>.from(
      ref.read(aiSettingsProvider).config.customHeaders,
    );
    existing.remove(key);
    await ref.read(aiSettingsProvider.notifier).updateConfig(
          customHeaders: existing,
        );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isAr = s.isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final st = ref.watch(aiSettingsProvider);
    final cfg = st.config;

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          // Header + Tabs
          Container(
            decoration: BoxDecoration(
              gradient: isDark ? null : AppColors.canvaHeaderGradient,
              color: isDark ? AppColors.darkSurface : null,
              border: isDark
                  ? const Border(
                      bottom: BorderSide(color: AppColors.darkBorder),
                    )
                  : null,
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 12, 6),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded,
                              color: Colors.white),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            gradient: AppColors.primaryGradient,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(Icons.auto_awesome_rounded,
                              color: Colors.white, size: 19),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isAr ? 'المساعد الذكي والوكلاء (AI)' : 'AI Agents & Models',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15.5,
                                ),
                              ),
                              Text(
                                cfg.modelName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: () => _saveAll(showToast: true),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppColors.primaryViolet,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(
                            isAr ? 'حفظ' : 'Save',
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TabBar(
                    controller: _tabCtrl,
                    indicatorColor: Colors.white,
                    indicatorWeight: 3,
                    labelColor: Colors.white,
                    unselectedLabelColor: Colors.white.withValues(alpha: 0.68),
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                    tabs: [
                      Tab(
                        icon: const Icon(Icons.bolt_rounded, size: 18),
                        text: isAr ? 'مجاني ودخول سريع ✨' : 'Free & Sign-In ✨',
                      ),
                      Tab(
                        icon: const Icon(Icons.key_rounded, size: 18),
                        text: isAr ? 'إعدادات API مخصّصة' : 'API & Custom',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _buildFreeSignInTab(st, isAr, isDark),
                _buildApiCustomTab(st, isAr, isDark),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// TAB 1: Buddy-style 1-click OpenRouter OAuth + Free OpenAI (GitHub Models) + Gemini/Groq Free
  Widget _buildFreeSignInTab(AiSettingsState st, bool isAr, bool isDark) {
    final cfg = st.config;
    final isBuiltInFreeActive = WardaFreeAiProvider.isBuiltInConfig(cfg);
    final isOpenRouterActive =
        cfg.baseUrl.toLowerCase().contains('openrouter.ai') && st.hasApiKey;
    final isGitHubModelsActive =
        cfg.baseUrl.toLowerCase().contains('models.github.ai') && st.hasApiKey;
    final isGeminiActive =
        cfg.providerKind == AiProviderKind.gemini && st.hasApiKey;
    final isGroqActive =
        cfg.baseUrl.toLowerCase().contains('groq.com') && st.hasApiKey;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
      children: [
        // 0. BUILT-IN ZERO-KEY DEFAULT MODEL (WORKS FOR EVERYONE OUT OF THE BOX!)
        _buildFreeProviderCard(
          isDark: isDark,
          isAr: isAr,
          icon: Icons.bolt_rounded,
          accent: AppColors.success,
          title: isAr
              ? 'مساعد وردة المجاني المدمج ⚡ (الافتراضي للجميع)'
              : 'Warda Built-In Free AI ⚡ (Default for Everyone)',
          subtitle: isAr
              ? 'يعمل فوراً لكل من يجرّب التطبيق بدون أي مفتاح API أو تسجيل دخول — ينفّذ تعديلات الخلفية والنصوص والخطوط والصور وبنترست وبيكس ارت والفلاتر وتظبيط التصميم ومحاكاة التابلوهات مجاناً!'
              : 'Works immediately out-of-the-box for everyone with ZERO API key or signup — edits backgrounds, texts, fonts, layouts, frames, filters, Picsart/Pinterest stickers & reference layouts!',
          badges: [
            isAr ? 'مجاني 100%' : '100% Free',
            isAr ? 'بدون مفتاح API' : 'Zero API Key',
            isAr ? 'يعمل فوراً ⚡' : 'Ready Now ⚡',
          ],
          isConnected: isBuiltInFreeActive,
          buttonLabel: isBuiltInFreeActive
              ? (isAr ? 'مفعّل حالياً ✓' : 'Currently Active ✓')
              : (isAr ? 'تفعيل المساعد المجاني الافتراضي' : 'Activate Default Free AI'),
          onTap: () async {
            await ref.read(aiSettingsProvider.notifier).activateBuiltInFree();
            _syncControllersFromState();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: AppColors.success,
                content: Text(
                  isAr
                      ? 'تم تفعيل مساعد وردة المجاني ⚡ بنجاح — يعمل فوراً بدون مفتاح!'
                      : 'Warda AI Free ⚡ activated — ready immediately with no API key!',
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),

        // 1. HERO: 1-Click OpenRouter Browser Sign-In (OAuth 2.0 PKCE)
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.primaryViolet.withValues(alpha: isDark ? 0.30 : 0.14),
                AppColors.primaryPink.withValues(alpha: isDark ? 0.24 : 0.10),
              ],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: AppColors.primaryViolet.withValues(alpha: 0.45),
              width: 1.4,
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.login_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                isAr
                                    ? 'تسجيل دخول مباشر بضغطة واحدة (OpenRouter)'
                                    : '1-Click Browser Sign-In (OpenRouter)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14.5,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                            ),
                            if (isOpenRouterActive)
                              _statusPill(isAr ? 'متصل ✓' : 'Connected ✓', AppColors.success),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isAr
                              ? 'نفس طريقة Buddy بدون نسخ مفاتيح — يشغّل Gemma 4 Vision وNVIDIA Nemotron وGLM 5.3 مجاناً مع رؤية الصور وأدوات المحرر!'
                              : 'Buddy-style browser login — zero key copy/paste. Unlocks Free Gemma 4 Vision, NVIDIA Nemotron & GLM 5.3 with Vision + Tools!',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: AppColors.textMuted(isDark),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _miniBadge('Gemma 4 31B Vision (Free)', AppColors.primaryViolet),
                  _miniBadge('Nemotron 3.5 Vision (Free)', AppColors.secondaryTeal),
                  _miniBadge('GLM 5.3 (Free)', AppColors.primaryPink),
                  _miniBadge(
                    isAr ? 'تبديل تلقائي عند الضغط' : 'Auto-Fallback',
                    Colors.blueAccent,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (st.isOAuthInProgress)
                Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.primaryViolet,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        isAr
                            ? 'في انتظار تأكيد الدخول من المتصفح...'
                            : 'Waiting for browser authorization...',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(aiSettingsProvider.notifier)
                          .cancelOpenRouterSignIn(),
                      child: Text(isAr ? 'إلغاء' : 'Cancel'),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _handleOpenRouterSignIn(isAr),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryViolet,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.open_in_browser_rounded, size: 19),
                        label: Text(
                          isOpenRouterActive
                              ? (isAr ? 'إعادة ربط حساب OpenRouter' : 'Reconnect OpenRouter')
                              : (isAr
                                  ? 'سجّل الدخول بحسابك عبر المتصفح'
                                  : 'Sign in with Browser (Free)'),
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                    if (isOpenRouterActive) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _openModelPicker,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.list_alt_rounded, size: 18),
                        label: Text(isAr ? 'النماذج' : 'Models'),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Real Free OpenAI Models via GitHub Models (GPT-4o-mini, GPT-4o, GPT-4.1-mini)
        _buildFreeProviderCard(
          isDark: isDark,
          isAr: isAr,
          icon: Icons.auto_awesome_mosaic_rounded,
          accent: AppColors.secondaryTeal,
          title: isAr
              ? 'نماذج OpenAI الحقيقية مجاناً (GitHub Models)'
              : 'Real OpenAI Models Free (GitHub Models)',
          subtitle: isAr
              ? 'استخدم GPT-4o Mini وGPT-4.1 Mini وGPT-4o (مع رؤية الصور والأدوات) مجاناً بحساب GitHub بدون بطاقة بنكية!'
              : 'Use real OpenAI GPT-4o Mini, GPT-4.1 Mini & GPT-4o (Vision + Tools) FREE with any GitHub account — no credit card!',
          badges: const ['openai/gpt-4o-mini', 'openai/gpt-4.1-mini', 'Vision 👁'],
          isConnected: isGitHubModelsActive,
          buttonLabel: isAr ? 'تفعيل OpenAI المجاني' : 'Connect Free OpenAI',
          onTap: () => _openQuickConnectDialog(
            isAr: isAr,
            title: isAr ? 'ربط GitHub Models (OpenAI مجاني)' : 'Connect GitHub Models (Free OpenAI)',
            subtitle: isAr
                ? 'أنشئ Personal Access Token مجاناً من حسابك في GitHub (صلاحية models:read فقط) والصقه هنا لتشغيل GPT-4o Mini وGPT-4.1 مجاناً.'
                : 'Create a free GitHub Personal Access Token (only models:read permission needed) and paste it here to run GPT-4o Mini & GPT-4.1 for free.',
            tokenPageUrl: 'https://github.com/settings/tokens/new?description=warda-editor-ai',
            tokenHint: 'github_pat_... / ghp_...',
            kind: AiProviderKind.openaiCompatible,
            baseUrl: AiModelCatalogService.githubModelsBaseUrl,
            defaultModel: 'openai/gpt-4o-mini',
          ),
        ),
        const SizedBox(height: 12),

        // 3. Google Gemini Free Tier
        _buildFreeProviderCard(
          isDark: isDark,
          isAr: isAr,
          icon: Icons.diamond_outlined,
          accent: Colors.blueAccent,
          title: isAr
              ? 'Google Gemini المجاني (AI Studio)'
              : 'Google Gemini Free Tier (AI Studio)',
          subtitle: isAr
              ? 'يشغّل Gemini 3.5 Flash Lite السريع جداً مع فهم التصميم والصور والأدوات مجاناً بحساب Google.'
              : 'Runs ultra-fast Gemini 3.5 Flash Lite with full image vision & tool calling free via Google AI Studio.',
          badges: const ['gemini-3.5-flash-lite', '1M Context', 'Vision 👁'],
          isConnected: isGeminiActive,
          buttonLabel: isAr ? 'تفعيل Gemini المجاني' : 'Connect Gemini Free',
          onTap: () => _openQuickConnectDialog(
            isAr: isAr,
            title: isAr ? 'ربط Google Gemini المجاني' : 'Connect Google Gemini Free',
            subtitle: isAr
                ? 'اضغط للحصول على مفتاح مجاني بضغطة واحدة من Google AI Studio بحساب Gmail الخاص بك.'
                : 'Generate a free API key in 1 click from Google AI Studio with your Google account.',
            tokenPageUrl: 'https://aistudio.google.com/apikey',
            tokenHint: 'AIza...',
            kind: AiProviderKind.gemini,
            baseUrl: AiSettingsNotifier.defaultBaseUrlFor(AiProviderKind.gemini),
            defaultModel: 'gemini-3.5-flash-lite',
          ),
        ),
        const SizedBox(height: 12),

        // 4. Groq Free Tier
        _buildFreeProviderCard(
          isDark: isDark,
          isAr: isAr,
          icon: Icons.flash_on_rounded,
          accent: Colors.deepOrangeAccent,
          title: isAr
              ? 'Groq المجاني فائق السرعة'
              : 'Groq Ultra-Fast Free Tier',
          subtitle: isAr
              ? 'أسرع استجابة لتنفيذ تعديلات التصميم مجاناً باستخدام Llama 3.3 70B.'
              : 'Blazing-fast free inference running Llama 3.3 70B & Llama 4 Scout Vision.',
          badges: const ['llama-3.3-70b', 'Ultra-Fast ⚡'],
          isConnected: isGroqActive,
          buttonLabel: isAr ? 'تفعيل Groq المجاني' : 'Connect Groq Free',
          onTap: () => _openQuickConnectDialog(
            isAr: isAr,
            title: isAr ? 'ربط Groq المجاني' : 'Connect Groq Free',
            subtitle: isAr
                ? 'أنشئ مفتاحاً مجانياً من Groq Console والصقه هنا لتشغيل الوكيل بسرعة فائقة.'
                : 'Create a free key in Groq Console and paste it here for ultra-fast responses.',
            tokenPageUrl: 'https://console.groq.com/keys',
            tokenHint: 'gsk_...',
            kind: AiProviderKind.openaiCompatible,
            baseUrl: AiModelCatalogService.groqBaseUrl,
            defaultModel: 'llama-3.3-70b-versatile',
          ),
        ),
        const SizedBox(height: 14),

        // 5. Honest Note about Antigravity & ChatGPT Plus CLI accounts (Buddy comparison)
        GlassPanel(
          padding: const EdgeInsets.all(14),
          borderRadius: 18,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primaryViolet.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.info_outline_rounded,
                  color: AppColors.primaryViolet,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isAr
                          ? 'ملاحظة عن حسابات Antigravity وChatGPT Plus'
                          : 'About Antigravity & ChatGPT Plus accounts',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isAr
                          ? 'تطبيقات مثل Buddy تشغّل نظام Linux داخلي مدمج يحتوي على أدوات CLI الرسمية (Antigravity / Codex). داخل warda editor نوفّر لك نفس تجربة الدخول المباشر بالمتصفح عبر OpenRouter + نماذج OpenAI المجانية (GPT-4o Mini وGPT-OSS 120B) وGemini المجاني بشكل رسمي وآمن بدون استهلاك مساحة الجهاز، كما يمكنك ربط أي خادم محلي مثل Ollama أو مفتاح OpenAI/Claude من تبويب «إعدادات API».'
                          : 'Apps like Buddy bundle an embedded Linux VM running official CLI tools (Antigravity / Codex). Inside warda editor, you get official 1-click browser sign-in via OpenRouter, real Free OpenAI models via GitHub Models & GPT-OSS, plus free Gemini/Groq — or any local Ollama/OpenAI/Claude key in the API tab.',
                      style: TextStyle(
                        fontSize: 11.8,
                        height: 1.45,
                        color: AppColors.textMuted(isDark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFreeProviderCard({
    required bool isDark,
    required bool isAr,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required List<String> badges,
    required bool isConnected,
    required String buttonLabel,
    required VoidCallback onTap,
  }) {
    return GlassPanel(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 13.8,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
              ),
              if (isConnected)
                _statusPill(isAr ? 'مفعّل ✓' : 'Active ✓', AppColors.success),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.42,
              color: AppColors.textMuted(isDark),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: badges.map((b) => _miniBadge(b, accent)).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onTap,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withValues(alpha: 0.55)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: Text(
                    isConnected
                        ? (isAr ? 'تحديث المفتاح' : 'Update Key')
                        : buttonLabel,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (isConnected) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: isAr ? 'اختيار النموذج' : 'Choose Model',
                  onPressed: _openModelPicker,
                  icon: const Icon(Icons.tune_rounded, size: 19),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// TAB 2: Full BYOM API Keys, Live Model Picker, Custom Headers & Toggles
  Widget _buildApiCustomTab(AiSettingsState st, bool isAr, bool isDark) {
    final cfg = st.config;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
      children: [
        // Honest Privacy Notice Card
        GlassPanel(
          padding: const EdgeInsets.all(14),
          borderRadius: 18,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.secondaryTeal.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.verified_user_outlined,
                  color: AppColors.secondaryTeal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isAr ? 'خصوصيتك وأمان مفتاحك' : 'Privacy & Key Security',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13.5,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isAr
                          ? 'يُحفظ مفتاح الـ API مشفّراً على جهازك فقط (Flutter Secure Storage) ولا يُرفع أبداً لأي سيرفر وسيط. كل الطلبات تذهب مباشرةً من جهازك إلى المزوّد الذي تختاره.'
                          : 'Your API key is stored encrypted on this device only (secure storage) and is never sent to any middleman server. All requests go directly from your device to the provider you choose.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: AppColors.textMuted(isDark),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Provider Selection
        GlassPanel(
          padding: const EdgeInsets.all(14),
          borderRadius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'مزوّد الذكاء الاصطناعي' : 'AI Provider',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _providerChip(
                    label: 'OpenAI-Compatible',
                    selected: cfg.providerKind == AiProviderKind.openaiCompatible,
                    onTap: () =>
                        _onSelectProvider(AiProviderKind.openaiCompatible),
                  ),
                  _providerChip(
                    label: 'Google Gemini',
                    selected: cfg.providerKind == AiProviderKind.gemini,
                    onTap: () => _onSelectProvider(AiProviderKind.gemini),
                  ),
                  _providerChip(
                    label: 'Anthropic Claude',
                    selected: cfg.providerKind == AiProviderKind.anthropic,
                    onTap: () => _onSelectProvider(AiProviderKind.anthropic),
                  ),
                  _providerChip(
                    label: isAr ? 'مخصّص (Custom)' : 'Custom',
                    selected: cfg.providerKind == AiProviderKind.custom,
                    onTap: () => _onSelectProvider(AiProviderKind.custom),
                  ),
                ],
              ),
              if (cfg.providerKind == AiProviderKind.openaiCompatible) ...[
                const SizedBox(height: 12),
                Text(
                  isAr ? 'إعدادات سريعة جاهزة:' : 'Quick presets:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _presetChip(
                      'OpenRouter Free ✨',
                      AiModelCatalogService.openRouterBaseUrl,
                      'google/gemma-4-31b-it:free',
                    ),
                    _presetChip(
                      'GitHub Free OpenAI',
                      AiModelCatalogService.githubModelsBaseUrl,
                      'openai/gpt-4o-mini',
                    ),
                    _presetChip(
                      'OpenAI',
                      AiModelCatalogService.openAiBaseUrl,
                      'gpt-4o-mini',
                    ),
                    _presetChip(
                      'Groq Free',
                      AiModelCatalogService.groqBaseUrl,
                      'llama-3.3-70b-versatile',
                    ),
                    _presetChip(
                      'DeepSeek',
                      AiModelCatalogService.deepSeekBaseUrl,
                      'deepseek-chat',
                    ),
                    _presetChip(
                      'Ollama Local',
                      'http://127.0.0.1:11434/v1',
                      'llama3.2',
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Credentials & Endpoint Form
        GlassPanel(
          padding: const EdgeInsets.all(14),
          borderRadius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'بيانات الاتصال' : 'Connection Details',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 12),

              // API Key
              TextField(
                controller: _apiKeyCtrl,
                obscureText: _obscureKey,
                autocorrect: false,
                enableSuggestions: false,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: isAr ? 'مفتاح API Key' : 'API Key',
                  hintText: _loadedKey ? 'sk-...' : '...',
                  prefixIcon: const Icon(Icons.key_rounded, size: 19),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: _obscureKey ? 'Show' : 'Hide',
                        icon: Icon(
                          _obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                        ),
                        onPressed: () =>
                            setState(() => _obscureKey = !_obscureKey),
                      ),
                      if (_apiKeyCtrl.text.isNotEmpty)
                        IconButton(
                          tooltip: isAr ? 'مسح المفتاح' : 'Clear key',
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 19, color: AppColors.danger),
                          onPressed: () async {
                            _apiKeyCtrl.clear();
                            await ref
                                .read(aiSettingsProvider.notifier)
                                .clearApiKey();
                            if (mounted) setState(() {});
                          },
                        ),
                    ],
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),

              // Model Name + Live Model Picker button
              TextField(
                controller: _modelCtrl,
                autocorrect: false,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: isAr ? 'اسم النموذج (Model)' : 'Model Name',
                  hintText:
                      AiSettingsNotifier.defaultModelFor(cfg.providerKind),
                  prefixIcon: const Icon(Icons.memory_rounded, size: 19),
                  suffixIcon: TextButton.icon(
                    onPressed: _openModelPicker,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: Text(
                      isAr ? 'تصفح' : 'Browse',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Base URL
              TextField(
                controller: _baseUrlCtrl,
                autocorrect: false,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: isAr
                      ? 'رابط الخادم (Base URL - اختياري)'
                      : 'Base URL (Optional)',
                  hintText:
                      AiSettingsNotifier.defaultBaseUrlFor(cfg.providerKind),
                  prefixIcon: const Icon(Icons.link_rounded, size: 19),
                ),
              ),

              // Custom Headers
              if (cfg.providerKind == AiProviderKind.custom ||
                  cfg.providerKind == AiProviderKind.openaiCompatible) ...[
                const SizedBox(height: 14),
                Text(
                  isAr
                      ? 'ترويسات HTTP إضافية (اختياري)'
                      : 'Custom HTTP Headers (Optional)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _headerKeyCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Header-Name',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _headerValCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Value',
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      onPressed: _addCustomHeader,
                      icon: const Icon(Icons.add_rounded, size: 19),
                    ),
                  ],
                ),
                if (cfg.customHeaders.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: cfg.customHeaders.entries
                        .map(
                          (e) => Chip(
                            label: Text(
                              '${e.key}: ${e.value}',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(fontSize: 11),
                            ),
                            onDeleted: () => _removeCustomHeader(e.key),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ],

              const SizedBox(height: 16),

              // Test Connection Button
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: st.isTesting
                          ? null
                          : () async {
                              await _saveAll(showToast: false);
                              await ref
                                  .read(aiSettingsProvider.notifier)
                                  .testConnection(
                                    overrideApiKey: _apiKeyCtrl.text,
                                  );
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryViolet,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: st.isTesting
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.wifi_tethering_rounded, size: 19),
                      label: Text(
                        st.isTesting
                            ? (isAr ? 'جاري الاختبار...' : 'Testing...')
                            : (isAr ? 'اختبار الاتصال' : 'Test Connection'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),

              if (st.lastTestResult != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: (st.lastTestResult!.ok
                            ? AppColors.success
                            : AppColors.danger)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (st.lastTestResult!.ok
                              ? AppColors.success
                              : AppColors.danger)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        st.lastTestResult!.ok
                            ? Icons.check_circle_rounded
                            : Icons.error_outline_rounded,
                        color: st.lastTestResult!.ok
                            ? AppColors.success
                            : AppColors.danger,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          st.lastTestResult!.ok
                              ? '${st.lastTestResult!.message}${st.lastTestResult!.latencyMs != null ? ' (${st.lastTestResult!.latencyMs}ms)' : ''}'
                              : st.lastTestResult!.message,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: st.lastTestResult!.ok
                                ? AppColors.success
                                : AppColors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Behavior & Safety Toggles
        GlassPanel(
          padding: const EdgeInsets.symmetric(vertical: 6),
          borderRadius: 18,
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(
                  Icons.visibility_outlined,
                  color: AppColors.primaryViolet,
                ),
                title: Text(
                  isAr
                      ? 'السماح للذكاء الاصطناعي برؤية صورتي'
                      : 'Allow the AI to see my image',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  isAr
                      ? 'يرسل معاينة مصغّرة من التصميم (بحد أقصى 1024px) ليفهم الألوان والعناصر بدقة'
                      : 'Sends a downscaled canvas preview (max 1024px) so the model understands your design',
                  style: const TextStyle(fontSize: 11.5),
                ),
                value: cfg.allowImagePreview,
                onChanged: (v) => ref
                    .read(aiSettingsProvider.notifier)
                    .updateConfig(allowImagePreview: v),
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile(
                secondary: const Icon(
                  Icons.shield_outlined,
                  color: AppColors.primaryPink,
                ),
                title: Text(
                  isAr
                      ? 'التأكيد قبل الإجراءات الحساسة'
                      : 'Ask before destructive actions',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                subtitle: Text(
                  isAr
                      ? 'يطلب موافقتك قبل الحذف أو تطبيق قالب يستبدل التصميم أو التصدير'
                      : 'Prompts for confirmation before delete, overwrite, template replace, or export',
                  style: const TextStyle(fontSize: 11.5),
                ),
                value: cfg.confirmDestructive,
                onChanged: (v) => ref
                    .read(aiSettingsProvider.notifier)
                    .updateConfig(confirmDestructive: v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _statusPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }

  Widget _miniBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _providerChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: selected ? Colors.white : null,
        ),
      ),
      selected: selected,
      selectedColor: AppColors.primaryViolet,
      showCheckmark: false,
      onSelected: (_) => onTap(),
    );
  }

  Widget _presetChip(String label, String url, String model) {
    return ActionChip(
      label: Text(
        label,
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
      ),
      onPressed: () => _applyQuickPreset(
        kind: AiProviderKind.openaiCompatible,
        baseUrl: url,
        model: model,
      ),
    );
  }
}
