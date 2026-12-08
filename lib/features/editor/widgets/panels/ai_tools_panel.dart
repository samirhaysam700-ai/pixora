import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/draw_stroke.dart';
import '../../models/editor_state.dart';
import '../../providers/editor_provider.dart';
import '../../services/ai_service.dart';

class AiToolsPanel extends ConsumerStatefulWidget {
  const AiToolsPanel({super.key});

  @override
  ConsumerState<AiToolsPanel> createState() => _AiToolsPanelState();
}

class _AiToolsPanelState extends ConsumerState<AiToolsPanel> {
  AiOperation? _busyOp;

  Future<void> _runOp(AiOperation op) async {
    final s = AppStrings.of(context);
    final state = ref.read(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final ai = ref.read(aiServiceProvider);

    if (op == AiOperation.imageGenerator) {
      final ctrl = TextEditingController();
      final prompt = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.aiGenerate),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: s.isAr
                  ? 'مثال: مدينة مستقبلية بأضواء نيون بنفسجية...'
                  : 'e.g. Futuristic neon cyberpunk city at dusk...',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: Text(s.apply),
            ),
          ],
        ),
      );
      if (prompt == null || prompt.trim().isEmpty) return;

      setState(() => _busyOp = op);
      final res = await ai.generateImage(prompt.trim());
      if (!mounted) return;
      setState(() => _busyOp = null);
      if (res.success && res.generatedImagePath != null) {
        notifier.addImageLayer(res.generatedImagePath!);
      }
      _toast(res.message(s.isAr));
      return;
    }

    setState(() => _busyOp = op);
    AiResult res;
    switch (op) {
      case AiOperation.autoEnhance:
        res = await ai.autoEnhance(state.adjustments);
        if (res.suggestedAdjustments != null) {
          notifier.setAdjustments(res.suggestedAdjustments!, commit: true);
        }
      case AiOperation.backgroundRemover:
        res = await ai.removeBackground(imagePath: state.baseImagePath);
        if (res.backgroundRemoved) {
          notifier.setBackground(
            state.background.copyWith(foregroundCutoutActive: true),
          );
        }
      case AiOperation.upscale:
        res = await ai.upscale(state.adjustments);
        if (res.suggestedAdjustments != null) {
          notifier.setAdjustments(res.suggestedAdjustments!, commit: true);
        }
      case AiOperation.colorize:
        res = await ai.colorize(state.adjustments);
        if (res.suggestedAdjustments != null) {
          notifier.setAdjustments(res.suggestedAdjustments!, commit: true);
        }
      case AiOperation.removeObject:
        res = await ai.removeObject();
        notifier.setBrush(type: BrushType.eraser, size: 22);
        notifier.setTool(EditorTool.draw);
      case AiOperation.magicEraser:
        res = await ai.magicEraser();
        notifier.setBrush(type: BrushType.eraser, size: 16);
        notifier.setTool(EditorTool.draw);
      case AiOperation.imageGenerator:
        return;
    }

    if (!mounted) return;
    setState(() => _busyOp = null);
    _toast(res.message(s.isAr));
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final tools = [
      (AiOperation.autoEnhance, s.aiAutoEnhance, Icons.auto_awesome_rounded),
      (AiOperation.backgroundRemover, s.aiBgRemove, Icons.content_cut_rounded),
      (AiOperation.removeObject, s.aiRemoveObject, Icons.auto_fix_off_rounded),
      (AiOperation.upscale, s.aiUpscale, Icons.hd_rounded),
      (AiOperation.colorize, s.aiColorize, Icons.color_lens_rounded),
      (AiOperation.imageGenerator, s.aiGenerate, Icons.image_search_rounded),
      (AiOperation.magicEraser, s.aiMagicEraser, Icons.cleaning_services_rounded),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.aiApiNote,
          style: const TextStyle(fontSize: 11, color: Colors.white60),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: tools.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final t = tools[idx];
              final busy = _busyOp == t.$1;
              return GestureDetector(
                onTap: _busyOp != null
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        _runOp(t.$1);
                      },
                child: Container(
                  width: 96,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppColors.primaryViolet.withValues(alpha: 0.25),
                        AppColors.primaryPink.withValues(alpha: 0.16),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.primaryViolet.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (busy)
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppColors.secondaryTeal,
                          ),
                        )
                      else
                        Icon(t.$3, size: 22, color: AppColors.secondaryTeal),
                      const SizedBox(height: 6),
                      Text(
                        t.$2,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
