import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../templates/data/sample_templates.dart';
import '../../../templates/models/template_model.dart';
import '../../models/background_state.dart';
import '../../models/editor_layer.dart';
import '../../providers/custom_assets_provider.dart';
import '../../providers/editor_provider.dart';
import '../../screens/tableau_clone_screen.dart';
import '../layer_renderer.dart';

/// Rich In-Editor Photo-Frame & Poster Templates Picker:
/// - Defaults to «تابلوهات الصور ★» (11 Canva-style empty photo-frame posters!)
/// - Draws a real miniature wireframe preview of every frame, moon & rotation
/// - Includes a 1-tap «تعبئة الصور» batch photo filler for all empty frames!
class TemplatesPickerPanel extends ConsumerStatefulWidget {
  const TemplatesPickerPanel({super.key});

  @override
  ConsumerState<TemplatesPickerPanel> createState() =>
      _TemplatesPickerPanelState();
}

class _TemplatesPickerPanelState extends ConsumerState<TemplatesPickerPanel> {
  String _category = 'photo_frames';
  bool _picking = false;

  Future<void> _pickAndCloneFromImage() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (picked == null || !mounted) return;
      final cloned = await Navigator.of(context).push<TemplateModel>(
        MaterialPageRoute(
          builder: (_) => TableauCloneScreen(imagePath: picked.path),
        ),
      );
      if (cloned != null && mounted) {
        ref.read(editorProvider.notifier).applyTemplateToCurrent(cloned);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not analyze image: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _batchFillEmptyFrames() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picker = ImagePicker();
      final files = await picker.pickMultiImage(
        maxWidth: 1800,
        maxHeight: 1800,
        imageQuality: 92,
      );
      if (files.isNotEmpty) {
        ref
            .read(editorProvider.notifier)
            .fillCollageCells(files.map((e) => e.path).toList());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photos: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final customAssets = ref.watch(customAssetsProvider);
    final customNotifier = ref.read(customAssetsProvider.notifier);

    final hasPhotoFramesOnCanvas =
        state.layers.any((l) => l.isCollageCell && l.type == LayerType.image);

    final customTemplates = customAssets.customTemplates;
    final List<TemplateModel> filtered;
    if (_category == 'my_templates') {
      filtered = customTemplates.map((e) => e.template).toList();
    } else if (_category == 'all') {
      filtered = [
        ...customTemplates.map((e) => e.template),
        ...SampleTemplates.all,
      ];
    } else {
      filtered = SampleTemplates.all
          .where((t) => t.categoryId == _category)
          .toList();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top row: Clone-from-Photo ✨ + Categories + Batch Fill Photos
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              // 1-Tap Clone Any Tableau Image Into an Empty Frame Template!
              GestureDetector(
                onTap: _picking ? null : _pickAndCloneFromImage,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.auto_fix_high_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        s.isAr ? 'محاكاة من صورة ✨' : 'Clone Photo ✨',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _catChip(
                label: s.isAr ? 'تابلوهات الصور ★' : 'Photo Frames ★',
                selected: _category == 'photo_frames',
                isDark: isDark,
                onTap: () => setState(() => _category = 'photo_frames'),
              ),
              const SizedBox(width: 6),
              _catChip(
                label: s.isAr
                    ? 'قوالبي (${customTemplates.length})'
                    : 'Mine (${customTemplates.length})',
                selected: _category == 'my_templates',
                isDark: isDark,
                onTap: () => setState(() => _category = 'my_templates'),
              ),
              const SizedBox(width: 6),
              _catChip(
                label: s.isAr ? 'الكل' : 'All',
                selected: _category == 'all',
                isDark: isDark,
                onTap: () => setState(() => _category = 'all'),
              ),
              if (hasPhotoFramesOnCanvas) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: _picking ? null : _batchFillEmptyFrames,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.secondaryTeal,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_picking)
                          const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        else
                          const Icon(
                            Icons.add_photo_alternate_rounded,
                            size: 14,
                            color: Colors.black,
                          ),
                        const SizedBox(width: 5),
                        Text(
                          s.isAr ? 'تعبئة الصور' : 'Fill Photos',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Horizontal template cards with real layout previews!
        SizedBox(
          height: 132,
          child: filtered.isEmpty
              ? Center(
                  child: GestureDetector(
                    onTap: _picking ? null : _pickAndCloneFromImage,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.primaryViolet.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.auto_fix_high_rounded,
                            size: 18,
                            color: AppColors.primaryViolet,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            s.isAr
                                ? 'اضغط «محاكاة من صورة ✨» لتحويل أي تابلوه إلى قالب فارغ هنا'
                                : 'Tap Clone Photo ✨ to turn any collage into a template',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, idx) {
              final tpl = filtered[idx];
              final isCustom = tpl.categoryId == 'custom_cloned';
              final frameCount = tpl.layers
                  .where((l) => l.isCollageCell && l.type == LayerType.image)
                  .length;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  notifier.applyTemplateToCurrent(tpl);
                },
                child: SizedBox(
                  width: 92,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: isDark ? 0.45 : 0.28),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black
                                    .withValues(alpha: isDark ? 0.35 : 0.12),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _TemplateMiniPreview(template: tpl),
                              if (isCustom)
                                Positioned(
                                  top: 4,
                                  left: 4,
                                  child: GestureDetector(
                                    onTap: () {
                                      HapticFeedback.mediumImpact();
                                      customNotifier
                                          .removeCustomTemplate(tpl.id);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.65),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 11,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              if (frameCount > 0)
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.black
                                          .withValues(alpha: 0.72),
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: Colors.white24,
                                        width: 0.6,
                                      ),
                                    ),
                                    child: Text(
                                      s.isAr
                                          ? '$frameCount صور'
                                          : '$frameCount pics',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tpl.title(s.isAr),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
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

  Widget _catChip({
    required String label,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primaryViolet
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }
}

class _TemplateMiniPreview extends StatelessWidget {
  final TemplateModel template;
  const _TemplateMiniPreview({required this.template});

  @override
  Widget build(BuildContext context) {
    final bg = template.background;
    Widget bgWidget;
    if (bg.type == BackgroundType.starryNight) {
      bgWidget = CustomPaint(
        painter: StarryNightPainter(
          baseColor:
              Color(bg.solidColor == 0xFFFFFFFF ? 0xFF06060A : bg.solidColor),
          seed: template.id.hashCode,
        ),
      );
    } else if (bg.type == BackgroundType.gradient &&
        bg.gradientColors.length >= 2) {
      bgWidget = Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: bg.gradientColors.map(Color.new).toList(),
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
      );
    } else {
      bgWidget = Container(color: Color(bg.solidColor));
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        bgWidget,
        CustomPaint(
          painter: _MiniLayoutPainter(template),
        ),
      ],
    );
  }
}

class _MiniLayoutPainter extends CustomPainter {
  final TemplateModel template;
  const _MiniLayoutPainter(this.template);

  @override
  void paint(Canvas canvas, Size size) {
    const double refW = 360.0;
    final double refH =
        refW / math.max(0.2, template.width / math.max(1, template.height));
    final sx = size.width / refW;
    final sy = size.height / refH;

    for (final l in template.layers) {
      final cx = l.x * size.width;
      final cy = l.y * size.height;

      if (l.type == LayerType.image) {
        final w = l.width * sx;
        final h = l.height * sy;
        canvas.save();
        canvas.translate(cx, cy);
        if (l.rotation != 0) canvas.rotate(l.rotation);
        final rect = Rect.fromCenter(center: Offset.zero, width: w, height: h);
        final rrect = RRect.fromRectAndRadius(
          rect,
          Radius.circular((l.cornerRadius * sx).clamp(0.5, 4.0)),
        );
        // Empty frame fill
        canvas.drawRRect(
          rrect,
          Paint()..color = const Color(0xFFDDD8F3).withValues(alpha: 0.92),
        );
        // Crisp white frame border
        if (l.strokeWidth > 0 && l.strokeColor != null) {
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = Color(l.strokeColor!)
              ..style = PaintingStyle.stroke
              ..strokeWidth = (l.strokeWidth * sx * 1.4).clamp(0.9, 2.2),
          );
        }
        canvas.restore();
      } else if (l.type == LayerType.shape) {
        final w = l.width * sx;
        final h = l.height * sy;
        canvas.save();
        canvas.translate(cx, cy);
        if (l.rotation != 0) canvas.rotate(l.rotation);
        final rect = Rect.fromCenter(center: Offset.zero, width: w, height: h);
        if (l.shapeKind == ShapeKind.frame) {
          canvas.drawRect(
            rect,
            Paint()
              ..color = Color(l.strokeColor ?? 0xFFFFFFFF)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.8,
          );
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
            Paint()..color = Color(l.color),
          );
        }
        canvas.restore();
      } else if (l.type == LayerType.sticker) {
        final glyph = l.stickerGlyph ?? '';
        if (glyph == '🌕') {
          final r = (l.fontSize * sx * 0.48).clamp(4.0, 14.0);
          canvas.drawCircle(
            Offset(cx, cy),
            r,
            Paint()..color = const Color(0xFFE2E8F0),
          );
        } else if (glyph == '❤️') {
          canvas.drawCircle(
            Offset(cx, cy),
            (l.fontSize * sx * 0.25).clamp(1.3, 3.0),
            Paint()..color = const Color(0xFFFF3B5C),
          );
        } else if (glyph == '👑') {
          canvas.drawCircle(
            Offset(cx, cy),
            (l.fontSize * sx * 0.35).clamp(2.5, 6.0),
            Paint()..color = const Color(0xFFFFC107),
          );
        }
      } else if (l.type == LayerType.text) {
        final barW = ((l.text?.length ?? 6).clamp(4, 18) * 1.6 * sx * 2.5)
            .clamp(12.0, size.width * 0.42);
        final barH = (l.fontSize * sy * 0.42).clamp(2.2, 7.0);
        canvas.save();
        canvas.translate(cx, cy);
        if (l.rotation != 0) canvas.rotate(l.rotation);
        if (l.backgroundColor != null) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset.zero, width: barW + 4, height: barH + 3),
              const Radius.circular(2),
            ),
            Paint()..color = Color(l.backgroundColor!),
          );
        }
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: barW, height: barH * 0.65),
            const Radius.circular(1.5),
          ),
          Paint()..color = Color(l.color).withValues(alpha: 0.85),
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniLayoutPainter oldDelegate) =>
      oldDelegate.template.id != template.id;
}
