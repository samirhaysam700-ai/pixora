import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../collage/models/collage_layout.dart';
import '../models/background_state.dart';
import '../models/editor_page.dart';
import '../providers/editor_provider.dart';
import 'layer_renderer.dart';

/// Canva-Style Multi-Page Grid Overview Sheet:
/// Opened by pinching deeply inward on the canvas OR tapping the Page Counter pill.
/// Shows live rendered miniature previews of every page in the project with
/// 1-tap Switch, Duplicate, Delete, Add Blank Page, and Add Collage Page!
class PagesOverviewSheet extends ConsumerWidget {
  const PagesOverviewSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final pages = state.resolvedPages;
    final currentIdx = state.currentPageIndex.clamp(0, pages.length - 1);
    final aspect = state.effectiveAspectRatio.clamp(0.45, 2.2);

    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderSubtle(isDark),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 12, 6),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_motion_rounded,
                      size: 20, color: AppColors.primaryViolet),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isAr
                              ? 'صفحات المشروع (${pages.length})'
                              : 'Project Pages (${pages.length})',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                        Text(
                          s.isAr
                              ? 'اختر أي صفحة للتعديل، أو كرّر واحذف وأنشئ صفحات جديدة'
                              : 'Tap any page to edit, or duplicate, delete & add pages',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        color: AppColors.textMuted(isDark)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // 2-Column Visual Grid of Live Page Mini-Previews
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.72,
                ),
                itemCount: pages.length + 1,
                itemBuilder: (_, idx) {
                  // Last tile: quick "+ صفحة فارغة" card right inside the grid like Canva!
                  if (idx == pages.length) {
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.addBlankPage();
                        Navigator.pop(context);
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: AppColors.primaryViolet.withValues(alpha: 0.35),
                            width: 1.5,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: AppColors.primaryGradient,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.add_rounded,
                                  color: Colors.white, size: 28),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              s.isAr ? 'صفحة جديدة فارغة' : 'New Blank Page',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryViolet,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  final page = pages[idx];
                  final isCurrent = idx == currentIdx;

                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      notifier.switchToPage(idx);
                      Navigator.pop(context);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isCurrent
                              ? AppColors.primaryViolet
                              : AppColors.borderSubtle(isDark),
                          width: isCurrent ? 2.5 : 1.0,
                        ),
                        boxShadow: isCurrent
                            ? [
                                BoxShadow(
                                  color: AppColors.primaryViolet
                                      .withValues(alpha: 0.22),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ]
                            : null,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          // Live Miniature Artboard Preview
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                              child: Stack(
                                children: [
                                  Center(
                                    child: AspectRatio(
                                      aspectRatio: aspect,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(6),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withValues(alpha: 0.12),
                                              blurRadius: 8,
                                              offset: const Offset(0, 3),
                                            ),
                                          ],
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: _MiniPagePreview(
                                          page: page,
                                          aspectRatio: aspect,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Page index badge
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? AppColors.primaryViolet
                                            : Colors.black
                                                .withValues(alpha: 0.58),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        '${idx + 1}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Page Action Footer: Label + Duplicate + Delete
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: AppColors.cardSurface(isDark),
                              border: Border(
                                top: BorderSide(
                                    color: AppColors.borderSubtle(isDark)),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.isAr
                                        ? 'صفحة ${idx + 1}'
                                        : 'Page ${idx + 1}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: isCurrent
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: isCurrent
                                          ? AppColors.primaryViolet
                                          : AppColors.textPrimary(isDark),
                                    ),
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(99),
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    notifier.duplicatePage(idx);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(5),
                                    child: Icon(
                                      Icons.content_copy_rounded,
                                      size: 16,
                                      color: AppColors.textPrimary(isDark),
                                    ),
                                  ),
                                ),
                                if (pages.length > 1)
                                  InkWell(
                                    borderRadius: BorderRadius.circular(99),
                                    onTap: () {
                                      HapticFeedback.mediumImpact();
                                      notifier.deletePage(idx);
                                    },
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                        color: AppColors.danger,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // Bottom Canva Quick Actions Strip
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: AppColors.cardSurface(isDark),
                border: Border(
                  top: BorderSide(color: AppColors.borderSubtle(isDark)),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _bottomAction(
                      icon: Icons.add_box_outlined,
                      label: s.isAr ? 'صفحة فارغة' : 'Blank Page',
                      primary: true,
                      isDark: isDark,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.addBlankPage();
                        Navigator.pop(context);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _bottomAction(
                      icon: Icons.grid_view_rounded,
                      label: s.isAr ? 'صفحة كولاج' : 'Collage Page',
                      primary: false,
                      isDark: isDark,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.addCollagePage(CollageLayouts.all[11]);
                        Navigator.pop(context);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  _bottomAction(
                    icon: Icons.content_copy_rounded,
                    label: s.isAr ? 'تكرار' : 'Duplicate',
                    primary: false,
                    isDark: isDark,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      notifier.duplicatePage(currentIdx);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomAction({
    required IconData icon,
    required String label,
    required bool primary,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          gradient: primary ? AppColors.primaryGradient : null,
          color: primary ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(14),
          border: primary
              ? null
              : Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: primary ? Colors.white : AppColors.primaryViolet,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: primary ? Colors.white : AppColors.textPrimary(isDark),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders a crisp miniature live visual preview of any [EditorPage].
class _MiniPagePreview extends StatelessWidget {
  final EditorPage page;
  final double aspectRatio;

  const _MiniPagePreview({
    required this.page,
    required this.aspectRatio,
  });

  @override
  Widget build(BuildContext context) {
    const double refW = 360.0;
    final double refH = refW / aspectRatio;

    return IgnorePointer(
      child: RepaintBoundary(
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: refW,
            height: refH,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.hardEdge,
              children: [
                _buildBg(page.background),
                for (final layer in page.layers)
                  if (layer.visible)
                    Positioned(
                      left: layer.x * refW,
                      top: layer.y * refH,
                      child: FractionalTranslation(
                        translation: const Offset(-0.5, -0.5),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..rotateZ(layer.rotation)
                            ..scale(layer.scale),
                          child: LayerContentWidget(
                            layer: layer,
                            canvasScale: 1.0,
                          ),
                        ),
                      ),
                    ),
                if (page.strokes.isNotEmpty)
                  CustomPaint(
                    painter: DrawingStrokesPainter(page.strokes),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBg(BackgroundState bg) {
    switch (bg.type) {
      case BackgroundType.solid:
        return Container(color: Color(bg.solidColor));
      case BackgroundType.gradient:
        final rad = bg.gradientAngle * math.pi / 180.0;
        final colors = bg.gradientColors.length >= 2
            ? bg.gradientColors.map(Color.new).toList()
            : [Color(bg.solidColor), AppColors.primaryViolet];
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: colors,
              begin: Alignment(-math.cos(rad), -math.sin(rad)),
              end: Alignment(math.cos(rad), math.sin(rad)),
            ),
          ),
        );
      case BackgroundType.image:
        if (bg.imagePath != null && File(bg.imagePath!).existsSync()) {
          return Image.file(File(bg.imagePath!), fit: BoxFit.cover);
        }
        return Container(color: Colors.white);
      case BackgroundType.transparent:
        return const CustomPaint(painter: CheckerboardPainter());
      case BackgroundType.blur:
        return Container(color: Color(bg.solidColor));
      case BackgroundType.starryNight:
        return CustomPaint(
          painter: StarryNightPainter(
            baseColor: Color(bg.solidColor == 0xFFFFFFFF ? 0xFF06060A : bg.solidColor),
          ),
        );
    }
  }
}
