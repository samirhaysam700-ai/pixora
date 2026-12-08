import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../data/sample_templates.dart';
import '../models/template_model.dart';

class TemplatesScreen extends ConsumerStatefulWidget {
  final String? initialCategory;
  const TemplatesScreen({super.key, this.initialCategory});

  @override
  ConsumerState<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends ConsumerState<TemplatesScreen> {
  String? _category;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
  }

  void _openTemplate(TemplateModel tpl, bool isAr) {
    HapticFeedback.lightImpact();
    ref.read(editorProvider.notifier).startFromTemplate(tpl, isAr: isAr);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final items = SampleTemplates.all.where((t) {
      final matchesCat = _category == null || t.categoryId == _category;
      final q = _query.trim().toLowerCase();
      final matchesQuery = q.isEmpty ||
          t.titleEn.toLowerCase().contains(q) ||
          t.titleAr.toLowerCase().contains(q);
      return matchesCat && matchesQuery;
    }).toList();

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.navTemplates,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: s.search,
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppSpacing.pillRadius),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _chip(s.all, _category == null, () => setState(() => _category = null)),
                          ...CanvasPresets.all.map((p) => Padding(
                                padding: const EdgeInsetsDirectional.only(start: 8),
                                child: _chip(
                                  p.label(s.isAr),
                                  _category == p.id,
                                  () => setState(() => _category = p.id),
                                ),
                              )),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 110),
              sliver: SliverMasonryGrid.count(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childCount: items.length,
                itemBuilder: (_, idx) {
                  final tpl = items[idx];
                  return TemplatePreviewCard(
                    template: tpl,
                    isAr: s.isAr,
                    onTap: () => _openTemplate(tpl, s.isAr),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: AppSpacing.fastAnim,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active
              ? null
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? Colors.white : null,
          ),
        ),
      ),
    );
  }
}

/// Reusable stylized card that visually renders a JSON [TemplateModel] preview.
class TemplatePreviewCard extends StatelessWidget {
  final TemplateModel template;
  final bool isAr;
  final VoidCallback onTap;

  const TemplatePreviewCard({
    super.key,
    required this.template,
    required this.isAr,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bgColors = template.background.gradientColors.length >= 2
        ? template.background.gradientColors.map(Color.new).toList()
        : [Color(template.background.solidColor), AppColors.darkElevated];

    final cardHeight = template.height > template.width
        ? 220.0
        : template.width > template.height
            ? 145.0
            : 185.0;

    final textMatches = template.layers
        .where((l) => l.text != null && l.text!.isNotEmpty);
    final firstText = textMatches.isEmpty ? null : textMatches.first;
    final stickerMatches = template.layers
        .where((l) => l.stickerGlyph != null);
    final firstSticker = stickerMatches.isEmpty ? null : stickerMatches.first;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: cardHeight,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: bgColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // Visual mini-preview
            Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (firstSticker != null)
                      Text(firstSticker.stickerGlyph!, style: const TextStyle(fontSize: 34)),
                    if (firstText != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        firstText.text!,
                        maxLines: 3,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Color(firstText.color),
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          shadows: const [Shadow(color: Colors.black54, blurRadius: 8)],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // PRO crown badge
            if (template.isPro)
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    gradient: AppColors.proGradient,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: const Text(
                    'PRO',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),

            // Bottom glass label strip
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.72)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: Text(
                  template.title(isAr),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
