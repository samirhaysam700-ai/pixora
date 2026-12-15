import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../models/ai_models.dart';
import '../providers/ai_model_catalog_service.dart';
import '../providers/warda_free_ai_provider.dart';

/// Searchable bottom sheet showing curated + live-fetched models with a
/// "Free only" filter toggle and badges (FREE / Vision / Tools).
class AiModelPickerSheet extends StatefulWidget {
  final AiProviderConfig config;
  final String apiKey;

  const AiModelPickerSheet({
    super.key,
    required this.config,
    required this.apiKey,
  });

  static Future<String?> show(
    BuildContext context, {
    required AiProviderConfig config,
    required String apiKey,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AiModelPickerSheet(config: config, apiKey: apiKey),
    );
  }

  @override
  State<AiModelPickerSheet> createState() => _AiModelPickerSheetState();
}

class _AiModelPickerSheetState extends State<AiModelPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late List<AiModelEntry> _models;
  bool _loading = true;
  late bool _freeOnly;

  static const AiModelEntry _builtInFreeEntry = AiModelEntry(
    id: WardaFreeAiProvider.builtInModelId,
    name: 'Warda AI Free ⚡ (مجاني للجميع • بدون مفتاح)',
    isFree: true,
    supportsTools: true,
    supportsVision: true,
  );

  List<AiModelEntry> _withBuiltIn(List<AiModelEntry> list) {
    final cleaned = list
        .where((m) => m.id != WardaFreeAiProvider.builtInModelId)
        .toList();
    return [_builtInFreeEntry, ...cleaned];
  }

  @override
  void initState() {
    super.initState();
    final url = widget.config.baseUrl.toLowerCase();
    _freeOnly = url.contains('openrouter.ai') ||
        url.contains('models.github.ai') ||
        widget.config.modelName.endsWith(':free');
    _models = _withBuiltIn(AiModelCatalogService.curatedFor(widget.config));
    _fetchLive();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchLive() async {
    if (WardaFreeAiProvider.isBuiltInConfig(widget.config)) {
      setState(() {
        _models = [_builtInFreeEntry];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final live = await AiModelCatalogService.fetchLiveModels(
      config: widget.config,
      apiKey: widget.apiKey,
      freeOnly: false,
    );
    if (!mounted) return;
    setState(() {
      _models = _withBuiltIn(live);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final query = _searchCtrl.text.trim().toLowerCase();

    final filtered = _models.where((m) {
      if (_freeOnly && !m.isFree) return false;
      if (query.isEmpty) return true;
      return m.id.toLowerCase().contains(query) ||
          m.name.toLowerCase().contains(query);
    }).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(
                color: AppColors.primaryViolet.withValues(alpha: 0.35),
              ),
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle(isDark),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome_rounded,
                        color: AppColors.primaryViolet, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isAr ? 'اختر نموذج الذكاء الاصطناعي' : 'Choose AI Model',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                    if (_loading)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primaryViolet,
                        ),
                      )
                    else
                      IconButton(
                        tooltip: isAr ? 'تحديث القائمة' : 'Refresh',
                        onPressed: _fetchLive,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(Icons.search_rounded, size: 19),
                          hintText: isAr
                              ? 'ابحث (مثل: openai, gpt, llama, gemini)...'
                              : 'Search (e.g. openai, gpt, llama, gemini)...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: Text(
                        isAr ? 'مجاني فقط' : 'Free only',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _freeOnly ? Colors.white : null,
                        ),
                      ),
                      selected: _freeOnly,
                      selectedColor: AppColors.secondaryTeal,
                      showCheckmark: false,
                      onSelected: (v) => setState(() => _freeOnly = v),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppColors.borderSubtle(isDark)),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            isAr
                                ? 'لا توجد نماذج مطابقة. جرّب إيقاف فلتر «مجاني فقط» أو تغيير كلمة البحث.'
                                : 'No matching models. Try disabling "Free only" or changing your search.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.textMuted(isDark),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final m = filtered[idx];
                          final isSelected = m.id == widget.config.modelName;
                          final isOpenAi = m.id.toLowerCase().contains('openai') ||
                              m.id.toLowerCase().startsWith('gpt-');
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => Navigator.of(context).pop(m.id),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.primaryViolet
                                        .withValues(alpha: 0.14)
                                    : AppColors.chipFill(isDark),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.primaryViolet
                                      : AppColors.borderSubtle(isDark),
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          m.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.textPrimary(isDark),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          m.id,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textDirection: TextDirection.ltr,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textMuted(isDark),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Wrap(
                                          spacing: 5,
                                          runSpacing: 4,
                                          children: [
                                            if (m.isFree)
                                              _tag(
                                                isAr ? 'مجاني' : 'FREE',
                                                AppColors.secondaryTeal,
                                              ),
                                            if (isOpenAi)
                                              _tag(
                                                'OpenAI',
                                                AppColors.primaryViolet,
                                              ),
                                            if (m.supportsVision)
                                              _tag(
                                                isAr ? 'رؤية صور' : 'Vision',
                                                AppColors.primaryPink,
                                              ),
                                            if (m.supportsTools)
                                              _tag(
                                                isAr ? 'أدوات المحرر' : 'Tools',
                                                Colors.blueAccent,
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    const Icon(Icons.check_circle_rounded,
                                        color: AppColors.primaryViolet, size: 22),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}
