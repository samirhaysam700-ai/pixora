import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../collage/models/collage_layout.dart';
import '../models/background_state.dart';
import '../models/editor_page.dart';
import '../providers/editor_provider.dart';
import 'layer_renderer.dart';

/// Modern Canva-Style Multi-Page Studio Overview Sheet:
/// - Edge-to-edge crisp miniature previews with ZERO clipped/cut-off edge colors
/// - 2-column / 3-column grid toggle
/// - 1-tap Switch, Reorder (Move Back/Forward), Duplicate, Delete, Add Blank & Add Collage Page
class PagesOverviewSheet extends ConsumerStatefulWidget {
  const PagesOverviewSheet({super.key});

  @override
  ConsumerState<PagesOverviewSheet> createState() => _PagesOverviewSheetState();
}

class _PagesOverviewSheetState extends ConsumerState<PagesOverviewSheet> {
  bool _compactGrid = false;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final pages = state.resolvedPages;
    final currentIdx = state.currentPageIndex.clamp(0, pages.length - 1);
    final double realAspect =
        state.effectiveAspectRatio.isFinite && state.effectiveAspectRatio > 0.05
            ? state.effectiveAspectRatio.clamp(0.25, 4.0).toDouble()
            : 1.0;
    final String dimStr =
        CanvasPresets.formatCm(state.canvasWidth, state.canvasHeight, s.isAr);

    final sheetBg = isDark ? const Color(0xFF141520) : const Color(0xFFF7F7FC);
    final headerBg = AppColors.cardSurface(isDark);
    final int cols = _compactGrid ? 3 : 2;
    // Adapt grid tile aspect so portrait, square, and landscape pages all look balanced
    final double tileAspect = _compactGrid
        ? (realAspect > 1.15 ? 0.86 : 0.68)
        : (realAspect > 1.15 ? 0.92 : 0.69);

    return Material(
      color: Colors.transparent,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.82,
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
              blurRadius: 28,
              offset: const Offset(0, -8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                // ---- MODERN ELEVATED STUDIO HEADER ----
                Container(
                  color: headerBg,
                  padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.borderSubtle(isDark),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              gradient: AppColors.primaryGradient,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.primaryViolet
                                      .withValues(alpha: 0.30),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.auto_awesome_motion_rounded,
                              size: 20,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        s.isAr
                                            ? 'صفحات المشروع'
                                            : 'Project Pages',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16.5,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.textPrimary(isDark),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2.5),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryViolet
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        '${pages.length}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.primaryViolet,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$dimStr • ${s.isAr ? 'اضغط على أي صفحة للتعديل' : 'Tap any page to edit'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.2,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textMuted(isDark),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Grid density toggle (2 cols <-> 3 cols)
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _compactGrid = !_compactGrid);
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: AppColors.chipFill(isDark),
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: AppColors.borderSubtle(isDark),
                                ),
                              ),
                              child: Icon(
                                _compactGrid
                                    ? Icons.grid_view_rounded
                                    : Icons.apps_rounded,
                                size: 18,
                                color: AppColors.primaryViolet,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          GestureDetector(
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: AppColors.chipFill(isDark),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 19,
                                color: AppColors.textMuted(isDark),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: AppColors.borderSubtle(isDark),
                ),

                // ---- RESPONSIVE LIVE PAGES GRID ----
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 13,
                      crossAxisSpacing: 13,
                      childAspectRatio: tileAspect,
                    ),
                    itemCount: pages.length + 1,
                    itemBuilder: (_, idx) {
                      if (idx == pages.length) {
                        return _buildAddBlankTile(
                          s: s,
                          isDark: isDark,
                          compact: _compactGrid,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            notifier.addBlankPage();
                            Navigator.pop(context);
                          },
                        );
                      }

                      final page = pages[idx];
                      final isCurrent = idx == currentIdx;
                      return _buildPageCard(
                        context: context,
                        s: s,
                        isDark: isDark,
                        page: page,
                        index: idx,
                        totalPages: pages.length,
                        isCurrent: isCurrent,
                        aspectRatio: realAspect,
                        compact: _compactGrid,
                        notifier: notifier,
                      );
                    },
                  ),
                ),

                // ---- CLEAN BOTTOM ACTION DOCK (ALL EXPANDED — ZERO OVERFLOW!) ----
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  decoration: BoxDecoration(
                    color: headerBg,
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle(isDark)),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color:
                            Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                        blurRadius: 12,
                        offset: const Offset(0, -3),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: _bottomAction(
                          icon: Icons.add_rounded,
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
                        flex: 4,
                        child: _bottomAction(
                          icon: Icons.grid_view_rounded,
                          label: s.isAr ? 'كولاج جديد' : 'Collage',
                          primary: false,
                          isDark: isDark,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            final layout = CollageLayouts.all.length > 11
                                ? CollageLayouts.all[11]
                                : CollageLayouts.all.first;
                            notifier.addCollagePage(layout);
                            Navigator.pop(context);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: _bottomAction(
                          icon: Icons.content_copy_rounded,
                          label: s.isAr ? 'تكرار' : 'Duplicate',
                          primary: false,
                          isDark: isDark,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            notifier.duplicatePage(currentIdx);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAddBlankTile({
    required AppStrings s,
    required bool isDark,
    required bool compact,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.primaryViolet.withValues(alpha: 0.35),
            width: 1.6,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: compact ? 40 : 50,
              height: compact ? 40 : 50,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryViolet.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Icon(
                Icons.add_rounded,
                color: Colors.white,
                size: compact ? 22 : 28,
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                s.isAr ? 'صفحة جديدة' : 'New Page',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 11 : 12.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryViolet,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageCard({
    required BuildContext context,
    required AppStrings s,
    required bool isDark,
    required EditorPage page,
    required int index,
    required int totalPages,
    required bool isCurrent,
    required double aspectRatio,
    required bool compact,
    required EditorNotifier notifier,
  }) {
    final stageBg = isDark ? const Color(0xFF1D1F2E) : const Color(0xFFECEEF6);
    final visibleLayerCount = page.layers.where((l) => l.visible).length;

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        notifier.switchToPage(index);
        Navigator.pop(context);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isCurrent
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
            width: isCurrent ? 2.4 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: isCurrent
                  ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.30 : 0.20)
                  : Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
              blurRadius: isCurrent ? 16 : 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(isCurrent ? 17.6 : 19),
          child: Column(
            children: [
              // ---- FULL-BLEED MINIATURE ARTBOARD STAGE (ZERO CUT-OFF EDGE COLORS!) ----
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: stageBg,
                  padding: EdgeInsets.fromLTRB(
                    compact ? 8 : 11,
                    compact ? 8 : 11,
                    compact ? 8 : 11,
                    compact ? 6 : 9,
                  ),
                  child: Stack(
                    children: [
                      // Clean separated shadow box + crisp ClipRRect preview
                      Center(
                        child: AspectRatio(
                          aspectRatio: aspectRatio,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black
                                      .withValues(alpha: isDark ? 0.42 : 0.14),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: _MiniPagePreview(
                                page: page,
                                aspectRatio: aspectRatio,
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Top-start crisp page number pill
                      PositionedDirectional(
                        top: 0,
                        start: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7.5, vertical: 3),
                          decoration: BoxDecoration(
                            gradient: isCurrent ? AppColors.primaryGradient : null,
                            color: isCurrent
                                ? null
                                : Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isCurrent) ...[
                                const Icon(
                                  Icons.check_circle_rounded,
                                  size: 11,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 3),
                              ],
                              Text(
                                '${index + 1}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Top-end quick reorder arrows when multiple pages exist
                      if (totalPages > 1 && !compact)
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (index > 0)
                                _miniOverlayBtn(
                                  icon: Icons.chevron_right_rounded,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    notifier.reorderPages(index, index - 1);
                                  },
                                ),
                              if (index < totalPages - 1) ...[
                                if (index > 0) const SizedBox(width: 3),
                                _miniOverlayBtn(
                                  icon: Icons.chevron_left_rounded,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    notifier.reorderPages(index, index + 2);
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // ---- SLEEK CARD FOOTER: TITLE + ACTIONS ----
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 6 : 9,
                  vertical: compact ? 5 : 7,
                ),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark),
                  border: Border(
                    top: BorderSide(color: AppColors.borderSubtle(isDark)),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.isAr ? 'صفحة ${index + 1}' : 'Page ${index + 1}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 10.5 : 12,
                              fontWeight:
                                  isCurrent ? FontWeight.w900 : FontWeight.w700,
                              color: isCurrent
                                  ? AppColors.primaryViolet
                                  : AppColors.textPrimary(isDark),
                            ),
                          ),
                          if (!compact)
                            Text(
                              s.isAr
                                  ? '$visibleLayerCount عنصر'
                                  : '$visibleLayerCount item(s)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.8,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMuted(isDark),
                              ),
                            ),
                        ],
                      ),
                    ),
                    _footerIconButton(
                      icon: Icons.content_copy_rounded,
                      color: AppColors.textPrimary(isDark),
                      bg: AppColors.chipFill(isDark),
                      compact: compact,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        notifier.duplicatePage(index);
                      },
                    ),
                    if (totalPages > 1) ...[
                      const SizedBox(width: 4),
                      _footerIconButton(
                        icon: Icons.delete_outline_rounded,
                        color: AppColors.danger,
                        bg: AppColors.danger.withValues(alpha: 0.11),
                        compact: compact,
                        onTap: () {
                          HapticFeedback.mediumImpact();
                          notifier.deletePage(index);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniOverlayBtn({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.56),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 15, color: Colors.white),
      ),
    );
  }

  Widget _footerIconButton({
    required IconData icon,
    required Color color,
    required Color bg,
    required bool compact,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: compact ? 24 : 28,
        height: compact ? 24 : 28,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: compact ? 13.5 : 15.5, color: color),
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
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          gradient: primary ? AppColors.primaryGradient : null,
          color: primary ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(14),
          border: primary
              ? null
              : Border.all(color: AppColors.borderSubtle(isDark)),
          boxShadow: primary
              ? [
                  BoxShadow(
                    color: AppColors.primaryViolet.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.max,
          children: [
            Icon(
              icon,
              size: 16,
              color: primary ? Colors.white : AppColors.primaryViolet,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.3,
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

/// Renders an exact edge-to-edge miniature live visual preview of any [EditorPage]
/// with zero clipped/cut-off edge colors, full base image + background + layer parity!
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
    final double safeAspect =
        aspectRatio.isFinite && aspectRatio > 0.05 ? aspectRatio : 1.0;
    final double refH = refW / safeAspect;

    return IgnorePointer(
      child: LayoutBuilder(
        builder: (_, constraints) {
          final double targetW = math.max(1.0, constraints.maxWidth);
          final double targetH = math.max(1.0, constraints.maxHeight);
          // Render at true artboard coordinates scaled cleanly to fill 100.0% of
          // the preview box edge-to-edge (no sub-pixel gaps or clipped color edges!).
          return ClipRect(
            child: SizedBox(
              width: targetW,
              height: targetH,
              child: FittedBox(
                fit: BoxFit.fill,
                child: SizedBox(
                  width: refW,
                  height: refH,
                  child: Stack(
                    fit: StackFit.expand,
                    clipBehavior: Clip.hardEdge,
                    children: [
                      // Solid base fill prevents any transparent edge bleed on rounded corners
                      if (page.background.type != BackgroundType.transparent)
                        Container(color: Color(page.background.solidColor)),
                      _buildBg(page.background),
                      if (page.baseImagePath != null &&
                          File(page.baseImagePath!).existsSync())
                        Image.file(
                          File(page.baseImagePath!),
                          fit: BoxFit.cover,
                        ),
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
        },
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
        return Container(color: Color(bg.solidColor));
      case BackgroundType.transparent:
        return const CustomPaint(painter: CheckerboardPainter());
      case BackgroundType.blur:
        final colors = bg.gradientColors.length >= 2
            ? bg.gradientColors.map(Color.new).toList()
            : [Color(bg.solidColor), AppColors.primaryViolet];
        return Stack(
          fit: StackFit.expand,
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: colors,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
            ),
            BackdropFilter(
              filter: ui.ImageFilter.blur(
                sigmaX: math.min(bg.blurSigma, 12.0),
                sigmaY: math.min(bg.blurSigma, 12.0),
              ),
              child: Container(color: Colors.black.withValues(alpha: 0.08)),
            ),
          ],
        );
      case BackgroundType.starryNight:
        return CustomPaint(
          painter: StarryNightPainter(
            baseColor: Color(
                bg.solidColor == 0xFFFFFFFF ? 0xFF06060A : bg.solidColor),
          ),
        );
    }
  }
}
