import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/editor_layer.dart';
import '../../providers/custom_assets_provider.dart';
import '../../providers/editor_provider.dart';
import '../layer_renderer.dart';

/// Opens the Universal Favorites Bottom Sheet so the user can insert ANY
/// previously favorited photo, cutout, styled text, shape, sticker, or Group
/// into any design at any time with 1 tap!
Future<void> showFavoritesLibrarySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _FavoritesLibrarySheet(),
  );
}

class _FavoritesLibrarySheet extends ConsumerStatefulWidget {
  const _FavoritesLibrarySheet();

  @override
  ConsumerState<_FavoritesLibrarySheet> createState() =>
      _FavoritesLibrarySheetState();
}

class _FavoritesLibrarySheetState
    extends ConsumerState<_FavoritesLibrarySheet> {
  String _filter = 'all';
  String _query = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final assets = ref.watch(customAssetsProvider);
    final assetsNotifier = ref.read(customAssetsProvider.notifier);
    final editorNotifier = ref.read(editorProvider.notifier);

    final q = _query.trim().toLowerCase();
    final filtered = assets.favorites.where((item) {
      if (_filter != 'all' && item.category != _filter) return false;
      if (q.isNotEmpty && !item.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();

    final maxH = MediaQuery.of(context).size.height * 0.78;

    return Container(
      height: maxH,
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: AppColors.borderSubtle(isDark)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Drag handle
            Container(
              width: 42,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 10),
              decoration: BoxDecoration(
                color: AppColors.borderSubtle(isDark),
                borderRadius: BorderRadius.circular(99),
              ),
            ),

            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.proGold.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.star_rounded,
                      color: AppColors.proGold,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isAr ? 'العناصر المفضلة' : 'Favorite Elements',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                        Text(
                          s.isAr
                              ? '${assets.favorites.length} عنصر محفوظ • اضغط على أي عنصر لإضافته فوراً'
                              : '${assets.favorites.length} saved • Tap any item to insert',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      color: AppColors.textMuted(isDark),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Search box
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textPrimary(isDark),
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: s.isAr
                      ? 'ابحث في المفضلة...'
                      : 'Search favorites...',
                  hintStyle: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textMuted(isDark),
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: AppColors.textMuted(isDark),
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 17),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppColors.chipFill(isDark),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Filter chips
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _filterChip('all', s.isAr ? 'الكل' : 'All', isDark),
                  const SizedBox(width: 6),
                  _filterChip('image', s.isAr ? 'صور' : 'Photos', isDark),
                  const SizedBox(width: 6),
                  _filterChip('text', s.isAr ? 'نصوص' : 'Text', isDark),
                  const SizedBox(width: 6),
                  _filterChip('shape', s.isAr ? 'أشكال' : 'Shapes', isDark),
                  const SizedBox(width: 6),
                  _filterChip('sticker', s.isAr ? 'ملصقات' : 'Stickers', isDark),
                  const SizedBox(width: 6),
                  _filterChip('group', s.isAr ? 'مجموعات' : 'Groups', isDark),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Grid or Empty state
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.star_border_rounded,
                              size: 52,
                              color: AppColors.proGold.withValues(alpha: 0.7),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              s.isAr
                                  ? 'مفيش عناصر مفضلة هنا لسه'
                                  : 'No favorite elements yet',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary(isDark),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              s.isAr
                                  ? 'حدّد أي صورة أو نص أو شكل أو ملصق أو مجموعة على اللوحة واضغط على أيقونة النجمة ⭐ لحفظه هنا واستدعائه في أي وقت!'
                                  : 'Select any photo, text, shape, sticker, or group on the canvas and tap ⭐ to save it here forever.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.5,
                                color: AppColors.textMuted(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: 0.84,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final item = filtered[idx];
                        return _FavoriteCard(
                          item: item,
                          isDark: isDark,
                          onInsert: () async {
                            final ready =
                                await assetsNotifier.ensureFavoriteReady(item);
                            if (ready == null) return;
                            editorNotifier.addLayersFromFavorite(ready.layers);
                            if (context.mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                          onDelete: () {
                            assetsNotifier.removeFavorite(item.id);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String id, String label, bool isDark) {
    final active = _filter == id;
    return GestureDetector(
      onTap: () {
        setState(() => _filter = id);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppColors.primaryViolet : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }
}

class _FavoriteCard extends StatelessWidget {
  final FavoriteCanvasItem item;
  final bool isDark;
  final VoidCallback onInsert;
  final VoidCallback onDelete;

  const _FavoriteCard({
    required this.item,
    required this.isDark,
    required this.onInsert,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final primary = item.layers.first;
    final isLightContent = (primary.type == LayerType.text ||
            primary.type == LayerType.shape) &&
        Color(primary.color).computeLuminance() > 0.72 &&
        primary.backgroundColor == null;

    return GestureDetector(
      onTap: onInsert,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(13)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Subtle checkerboard or dark preview backdrop so white text/cutouts pop!
                    CustomPaint(
                      painter: CheckerboardPainter(
                        light: isLightContent
                            ? const Color(0xFF222233)
                            : (isDark
                                ? const Color(0xFF262638)
                                : const Color(0xFFF3F3F8)),
                        dark: isLightContent
                            ? const Color(0xFF161624)
                            : (isDark
                                ? const Color(0xFF1C1C2B)
                                : const Color(0xFFE5E5F0)),
                      ),
                    ),
                    // Live scaled preview of the favorited element / group!
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: _buildLivePreview(item.layers),
                        ),
                      ),
                    ),
                    // Group count badge
                    if (item.layers.length > 1)
                      Positioned(
                        bottom: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primaryViolet,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '${item.layers.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    // Cloud-lazy indicator badge (downloads on demand when tapped!)
                    if (item.isCloudPending)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.cloud_download_outlined,
                            size: 12,
                            color: Color(0xFF38BDF8),
                          ),
                        ),
                      ),
                    // Delete button
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: onDelete,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreview(List<EditorLayer> layers) {
    if (layers.length == 1) {
      final l = layers.first;
      return Transform.rotate(
        angle: l.rotation,
        child: LayerContentWidget(
          layer: l,
          canvasScale: 1.0,
        ),
      );
    }
    // Multi-layer Group miniature stage
    const double stageW = 360.0;
    const double stageH = 360.0;
    double minX = stageW, minY = stageH, maxX = 0, maxY = 0;
    for (final l in layers) {
      final cx = l.x * stageW;
      final cy = l.y * stageH;
      final hw = math.max(40.0, l.width * l.scale * 0.5);
      final hh = math.max(30.0, l.height * l.scale * 0.5);
      if (cx - hw < minX) minX = cx - hw;
      if (cy - hh < minY) minY = cy - hh;
      if (cx + hw > maxX) maxX = cx + hw;
      if (cy + hh > maxY) maxY = cy + hh;
    }
    final bw = (maxX - minX).clamp(80.0, stageW);
    final bh = (maxY - minY).clamp(80.0, stageH);

    return SizedBox(
      width: bw,
      height: bh,
      child: Stack(
        clipBehavior: Clip.none,
        children: layers.map((l) {
          final cx = l.x * stageW - minX;
          final cy = l.y * stageH - minY;
          return Positioned(
            left: cx - (l.width * l.scale * 0.5),
            top: cy - (l.height * l.scale * 0.5),
            child: Transform.rotate(
              angle: l.rotation,
              child: Transform.scale(
                scale: l.scale,
                child: LayerContentWidget(layer: l, canvasScale: 1.0),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
