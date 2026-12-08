import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../templates/data/sample_templates.dart';
import '../../providers/editor_provider.dart';

class TemplatesPickerPanel extends ConsumerWidget {
  const TemplatesPickerPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final notifier = ref.read(editorProvider.notifier);

    return SizedBox(
      height: 110,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: SampleTemplates.all.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, idx) {
          final tpl = SampleTemplates.all[idx];
          final colors = tpl.background.gradientColors.length >= 2
              ? tpl.background.gradientColors.map(Color.new).toList()
              : [Color(tpl.background.solidColor), AppColors.darkElevated];

          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              notifier.applyTemplateToCurrent(tpl);
            },
            child: Container(
              width: 86,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: colors,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    tpl.title(s.isAr),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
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
}
