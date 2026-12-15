import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../models/ai_models.dart';
import 'ai_settings_provider.dart';

class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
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

  @override
  void dispose() {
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
    final nextCfg = ref.read(aiSettingsProvider).config;
    _modelCtrl.text = nextCfg.modelName;
    _baseUrlCtrl.text = nextCfg.baseUrl;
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
    _modelCtrl.text = model;
    _baseUrlCtrl.text = baseUrl;
    await _loadKeyForCurrentProvider();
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
          // Header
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
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 12, 10),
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
                            isAr ? 'إعدادات المساعد الذكي (AI)' : 'AI Settings',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            isAr
                                ? 'استخدم مفتاحك الخاص — يعمل مع أشهر النماذج'
                                : 'Bring Your Own Model (BYOM)',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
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
            ),
          ),

          Expanded(
            child: ListView(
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
                            selected:
                                cfg.providerKind == AiProviderKind.openaiCompatible,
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
                            selected:
                                cfg.providerKind == AiProviderKind.anthropic,
                            onTap: () =>
                                _onSelectProvider(AiProviderKind.anthropic),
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
                            _presetChip('OpenAI', 'https://api.openai.com/v1', 'gpt-4o-mini'),
                            _presetChip('OpenRouter', 'https://openrouter.ai/api/v1', 'openai/gpt-4o-mini'),
                            _presetChip('Groq', 'https://api.groq.com/openai/v1', 'llama-3.3-70b-versatile'),
                            _presetChip('DeepSeek', 'https://api.deepseek.com/v1', 'deepseek-chat'),
                            _presetChip('Ollama Local', 'http://127.0.0.1:11434/v1', 'llama3.2'),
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

                      // Model Name
                      TextField(
                        controller: _modelCtrl,
                        autocorrect: false,
                        textDirection: TextDirection.ltr,
                        decoration: InputDecoration(
                          labelText: isAr ? 'اسم النموذج (Model)' : 'Model Name',
                          hintText:
                              AiSettingsNotifier.defaultModelFor(cfg.providerKind),
                          prefixIcon:
                              const Icon(Icons.memory_rounded, size: 19),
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
                          hintText: AiSettingsNotifier.defaultBaseUrlFor(
                              cfg.providerKind),
                          prefixIcon: const Icon(Icons.link_rounded, size: 19),
                        ),
                      ),

                      // Custom Headers (for Custom / OpenRouter)
                      if (cfg.providerKind == AiProviderKind.custom ||
                          cfg.providerKind ==
                              AiProviderKind.openaiCompatible) ...[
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
                                decoration: InputDecoration(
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
                                decoration: InputDecoration(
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
                                    onDeleted: () =>
                                        _removeCustomHeader(e.key),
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
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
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
                                  : const Icon(Icons.wifi_tethering_rounded,
                                      size: 19),
                              label: Text(
                                st.isTesting
                                    ? (isAr ? 'جاري الاختبار...' : 'Testing...')
                                    : (isAr
                                        ? 'اختبار الاتصال'
                                        : 'Test Connection'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800),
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
            ),
          ),
        ],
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
