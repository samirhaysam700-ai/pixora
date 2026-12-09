import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:gal/gal.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/pinterest_pin.dart';
import '../providers/pinterest_favorites_provider.dart';
import '../services/pinterest_service.dart';

/// Opens the Canva-style in-app Pinterest Search bottom sheet directly inside the Editor.
/// Calls [onInsertLocalFile] with the downloaded high-res local file path when user picks a photo.
Future<void> showPinterestEditorSheet(
  BuildContext context, {
  required Future<void> Function(String localPath, PinterestPin pin)
      onInsertLocalFile,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final h = MediaQuery.of(ctx).size.height * 0.88;
      return Container(
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: PinterestSearchView(
          inEditorSheet: true,
          onInsertLocalFile: (path, pin) async {
            Navigator.of(ctx).pop();
            await onInsertLocalFile(path, pin);
          },
        ),
      );
    },
  );
}

/// Reusable Native In-App Pinterest Masonry Search, Related/Similar Pins,
/// Infinite Scroll Pagination, Favorites, Save-to-Gallery & Insert-to-Canvas View!
class PinterestSearchView extends ConsumerStatefulWidget {
  final bool inEditorSheet;
  final Future<void> Function(String localPath, PinterestPin pin)?
      onInsertLocalFile;

  const PinterestSearchView({
    super.key,
    this.inEditorSheet = false,
    this.onInsertLocalFile,
  });

  @override
  ConsumerState<PinterestSearchView> createState() =>
      _PinterestSearchViewState();
}

enum _PinViewMode { search, used, favorites }

class _PinterestSearchViewState extends ConsumerState<PinterestSearchView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  String _activeQuery = '';
  List<PinterestPin> _pins = const [];
  String? _nextBookmark;
  bool _loading = false;
  bool _loadingMore = false;
  String? _errorMsg;
  _PinViewMode _viewMode = _PinViewMode.search;
  String? _downloadingPinId;

  // Stack for "Similar Photos" drill-down navigation (with Back button!)
  final List<({PinterestPin sourcePin, List<PinterestPin> pins})> _similarStack =
      [];
  bool _loadingSimilar = false;

  static const _quickTagsAr = [
    'خلفيات تصميم',
    'ورود',
    'بوستر',
    'شعارات',
    'خط عربي',
    'أزياء',
    'ديكور',
    'طبيعة',
    'أكل',
    'تصوير منتجات',
  ];

  static const _quickTagsEn = [
    'design backgrounds',
    'flowers',
    'poster design',
    'minimal logo',
    'aesthetic',
    'fashion',
    'interior',
    'nature',
    'food photography',
    'product mockup',
  ];

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_viewMode != _PinViewMode.search || _similarStack.isNotEmpty) return;
    if (_loadingMore || _loading || _nextBookmark == null) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 380) {
      _loadMore();
    }
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    ref.read(pinterestSearchHistoryProvider.notifier).addQuery(q);
    setState(() {
      _viewMode = _PinViewMode.search;
      _similarStack.clear();
      _activeQuery = q;
      _searchCtrl.text = q;
      _loading = true;
      _errorMsg = null;
      _pins = const [];
      _nextBookmark = null;
    });

    final res = await PinterestService.search(q);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _pins = res.pins;
      _nextBookmark = res.nextBookmark;
      _errorMsg = res.error;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextBookmark == null || _activeQuery.isEmpty) return;
    setState(() => _loadingMore = true);
    final res = await PinterestService.search(
      _activeQuery,
      bookmark: _nextBookmark,
    );
    if (!mounted) return;
    final existingIds = _pins.map((e) => e.id).toSet();
    final fresh = res.pins.where((p) => !existingIds.contains(p.id)).toList();
    setState(() {
      _loadingMore = false;
      _pins = [..._pins, ...fresh];
      _nextBookmark = res.nextBookmark;
    });
  }

  Future<void> _openSimilar(PinterestPin pin) async {
    HapticFeedback.selectionClick();
    setState(() {
      _viewMode = _PinViewMode.search;
      _loadingSimilar = true;
    });
    final related = await PinterestService.getSimilarPins(
      pin,
      backQuery: _activeQuery,
    );
    if (!mounted) return;
    setState(() {
      _loadingSimilar = false;
      _similarStack.add((sourcePin: pin, pins: related));
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> _usePinInDesign(PinterestPin pin, AppStrings s) async {
    if (_downloadingPinId != null) return;
    HapticFeedback.mediumImpact();
    setState(() => _downloadingPinId = pin.id);
    try {
      final localPath = await PinterestService.downloadPinToLocalFile(pin);
      // Save every used photo cleanly in the permanent "Used" list with its offline file!
      await ref
          .read(pinterestUsedHistoryProvider.notifier)
          .recordUsed(pin, localPath: localPath);
      if (!mounted) return;
      if (widget.onInsertLocalFile != null) {
        await widget.onInsertLocalFile!(localPath, pin);
      } else {
        final dim = await ImageHelper.readImageDimensions(localPath);
        ref.read(editorProvider.notifier).startFromPhoto(
              previewPath: localPath,
              fullResPath: localPath,
              name: pin.title.isNotEmpty ? pin.title : 'Pinterest Photo',
              width: dim.width,
              height: dim.height,
            );
        if (mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const EditorScreen()),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تعذر تحميل الصورة، حاول مرة أخرى' : 'Failed to load image: $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _downloadingPinId = null);
    }
  }

  Future<void> _toggleFavoritePin(PinterestPin pin, AppStrings s) async {
    HapticFeedback.selectionClick();
    final res = await ref.read(pinterestFavoritesProvider.notifier).toggle(pin);
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          res.isFavorite
              ? (res.savedOffline
                  ? (s.isAr
                      ? 'تم الحفظ في المفضلة على الهاتف بدون إنترنت ✓'
                      : 'Saved to Favorites offline on device ✓')
                  : (s.isAr
                      ? 'أُضيف للمفضلة (سيُحفظ بدون إنترنت فور توفر الشبكة)'
                      : 'Added to Favorites (will cache offline once online)'))
              : (s.isAr ? 'تمت الإزالة من المفضلة' : 'Removed from Favorites'),
        ),
      ),
    );
  }

  String? _resolveOfflinePath(
    PinterestPin pin,
    List<PinterestPin> favorites,
    List<PinterestPin> usedPins,
  ) {
    if (pin.hasOfflineFile) return pin.localPath;
    for (final f in favorites) {
      if (f.id == pin.id && f.hasOfflineFile) return f.localPath;
    }
    for (final u in usedPins) {
      if (u.id == pin.id && u.hasOfflineFile) return u.localPath;
    }
    return null;
  }

  Widget _buildPinImage(
    PinterestPin pin, {
    required String? offlinePath,
    required BoxFit fit,
    required bool isDark,
    bool preferOriginal = false,
  }) {
    if (offlinePath != null) {
      return Image.file(
        File(offlinePath),
        fit: fit,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => _buildNetworkPinImage(
          pin,
          fit: fit,
          isDark: isDark,
          preferOriginal: preferOriginal,
        ),
      );
    }
    return _buildNetworkPinImage(
      pin,
      fit: fit,
      isDark: isDark,
      preferOriginal: preferOriginal,
    );
  }

  Widget _buildNetworkPinImage(
    PinterestPin pin, {
    required BoxFit fit,
    required bool isDark,
    bool preferOriginal = false,
  }) {
    final primaryUrl = preferOriginal ? pin.origUrl : pin.thumbUrl;
    return Image.network(
      primaryUrl,
      fit: fit,
      headers: const {'User-Agent': PinterestService.userAgent},
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return Container(
          color: AppColors.chipFill(isDark),
          child: const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
      errorBuilder: (_, __, ___) {
        if (preferOriginal && pin.thumbUrl != pin.origUrl) {
          return Image.network(
            pin.thumbUrl,
            fit: fit,
            headers: const {'User-Agent': PinterestService.userAgent},
            errorBuilder: (_, __, ___) => Container(
              color: AppColors.chipFill(isDark),
              child: const Center(
                child: Icon(Icons.broken_image_outlined, size: 28),
              ),
            ),
          );
        }
        return Container(
          color: AppColors.chipFill(isDark),
          child: const Center(
            child: Icon(Icons.broken_image_outlined, size: 28),
          ),
        );
      },
    );
  }

  Future<void> _savePinToGallery(PinterestPin pin, AppStrings s) async {
    if (_downloadingPinId != null) return;
    HapticFeedback.lightImpact();
    setState(() => _downloadingPinId = pin.id);
    try {
      final localPath = await PinterestService.downloadPinToLocalFile(pin);
      await ref
          .read(pinterestUsedHistoryProvider.notifier)
          .recordUsed(pin, localPath: localPath);
      await Gal.putImage(localPath, album: 'warda editor');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تم حفظ الصورة في المعرض ✓' : 'Saved photo to gallery ✓',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تعذر حفظ الصورة في المعرض' : 'Could not save to gallery',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _downloadingPinId = null);
    }
  }

  void _openPinPreview(PinterestPin pin, AppStrings s) {
    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Consumer(
        builder: (ctx, cRef, _) {
          final favs = cRef.watch(pinterestFavoritesProvider);
          final used = cRef.watch(pinterestUsedHistoryProvider);
          final isFav = favs.any((f) => f.id == pin.id);
          final offlinePath = _resolveOfflinePath(pin, favs, used);
          return Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 26),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.borderSubtle(isDark),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.48,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: _buildPinImage(
                      pin,
                      offlinePath: offlinePath,
                      fit: BoxFit.contain,
                      isDark: isDark,
                      preferOriginal: true,
                    ),
                  ),
                ),
                if (offlinePath != null) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.offline_pin_rounded,
                            size: 14,
                            color: Color(0xFF10B981),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            s.isAr
                                ? 'محفوظة على الهاتف بدون إنترنت'
                                : 'Saved offline on device',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (pin.title.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    pin.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                // Primary CTA: Insert into Canvas / Open in Editor!
                GestureDetector(
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _usePinInDesign(pin, s);
                  },
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primaryViolet.withValues(alpha: 0.3),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          widget.inEditorSheet
                              ? Icons.add_photo_alternate_rounded
                              : Icons.edit_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          widget.inEditorSheet
                              ? (s.isAr ? 'إضافة لسبورة التصميم' : 'Add to Canvas')
                              : (s.isAr ? 'استخدام في التصميم' : 'Use in Design'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openSimilar(pin);
                        },
                        icon: const Icon(Icons.auto_awesome_mosaic_outlined,
                            size: 17),
                        label: Text(
                          s.isAr ? 'صور مشابهة' : 'Similar',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _toggleFavoritePin(pin, s),
                      icon: Icon(
                        isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                        size: 18,
                        color: isFav ? const Color(0xFFE60023) : null,
                      ),
                      label: Text(
                        s.isAr ? 'مفضلة' : 'Fav',
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 11),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _savePinToGallery(pin, s);
                      },
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 11),
                      ),
                      child: const Icon(Icons.download_rounded, size: 19),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final favorites = ref.watch(pinterestFavoritesProvider);
    final usedPins = ref.watch(pinterestUsedHistoryProvider);
    final searchHistory = ref.watch(pinterestSearchHistoryProvider);
    final quickTags = s.isAr ? _quickTagsAr : _quickTagsEn;

    final bool inSimilarMode = _similarStack.isNotEmpty;
    final List<PinterestPin> displayPins = _viewMode == _PinViewMode.favorites
        ? favorites
        : _viewMode == _PinViewMode.used
            ? usedPins
            : inSimilarMode
                ? _similarStack.last.pins
                : _pins;

    return SafeArea(
      top: !widget.inEditorSheet,
      bottom: false,
      child: Column(
        children: [
          if (widget.inEditorSheet) ...[
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.borderSubtle(isDark),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ],

          // ---- HEADER & SEARCH BAR ----
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (inSimilarMode)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() => _similarStack.removeLast());
                        },
                      ),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.image_search_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        inSimilarMode
                            ? (s.isAr ? 'صور مشابهة' : 'Similar Photos')
                            : _viewMode == _PinViewMode.favorites
                                ? (s.isAr
                                    ? 'المفضلة (${favorites.length})'
                                    : 'Favorites (${favorites.length})')
                                : _viewMode == _PinViewMode.used
                                    ? (s.isAr
                                        ? 'المستخدمة (${usedPins.length})'
                                        : 'Used (${usedPins.length})')
                                    : (s.isAr
                                        ? 'بحث صور Pinterest'
                                        : 'Pinterest Search'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ),
                    // Recently Used Pins Toggle Pill
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _similarStack.clear();
                          _errorMsg = null;
                          _viewMode = _viewMode == _PinViewMode.used
                              ? _PinViewMode.search
                              : _PinViewMode.used;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        margin: const EdgeInsetsDirectional.only(end: 6),
                        decoration: BoxDecoration(
                          color: _viewMode == _PinViewMode.used
                              ? AppColors.primaryViolet
                              : AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: _viewMode == _PinViewMode.used
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(isDark),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.history_rounded,
                              size: 15,
                              color: _viewMode == _PinViewMode.used
                                  ? Colors.white
                                  : AppColors.primaryViolet,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${usedPins.length}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: _viewMode == _PinViewMode.used
                                    ? Colors.white
                                    : AppColors.textPrimary(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Favorites Toggle Pill
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _similarStack.clear();
                          _errorMsg = null;
                          _viewMode = _viewMode == _PinViewMode.favorites
                              ? _PinViewMode.search
                              : _PinViewMode.favorites;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _viewMode == _PinViewMode.favorites
                              ? const Color(0xFFE60023)
                              : AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: _viewMode == _PinViewMode.favorites
                                ? const Color(0xFFE60023)
                                : AppColors.borderSubtle(isDark),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _viewMode == _PinViewMode.favorites
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 15,
                              color: _viewMode == _PinViewMode.favorites
                                  ? Colors.white
                                  : const Color(0xFFE60023),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${favorites.length}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: _viewMode == _PinViewMode.favorites
                                    ? Colors.white
                                    : AppColors.textPrimary(isDark),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.inEditorSheet) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),

                // Search input field + Search button
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.chipFill(isDark),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppColors.borderSubtle(isDark),
                          ),
                        ),
                        child: TextField(
                          controller: _searchCtrl,
                          textInputAction: TextInputAction.search,
                          onSubmitted: _runSearch,
                          decoration: InputDecoration(
                            hintText: s.isAr
                                ? 'ابحث عن صور، خلفيات، عناصر...'
                                : 'Search photos, backgrounds, ideas...',
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: AppColors.textMuted(isDark),
                            ),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              color: AppColors.primaryViolet,
                              size: 20,
                            ),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close_rounded,
                                        size: 18),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 12),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _runSearch(_searchCtrl.text),
                      child: Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          gradient: AppColors.primaryGradient,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          s.isAr ? 'بحث' : 'Search',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 10),

                // ---- RECENT SEARCH HISTORY CHIPS (with 1-tap search + delete + clear all) ----
                if (searchHistory.isNotEmpty &&
                    _viewMode == _PinViewMode.search &&
                    !inSimilarMode) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 14,
                        color: AppColors.textMuted(isDark),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        s.isAr ? 'سجل البحث' : 'Recent Searches',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(pinterestSearchHistoryProvider.notifier)
                              .clearAll();
                        },
                        child: Text(
                          s.isAr ? 'مسح الكل' : 'Clear',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryViolet,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: searchHistory.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final qItem = searchHistory[idx];
                        final active = _activeQuery == qItem;
                        return Container(
                          padding: const EdgeInsetsDirectional.only(
                              start: 10, end: 6),
                          decoration: BoxDecoration(
                            color: active
                                ? AppColors.primaryViolet
                                    .withValues(alpha: 0.16)
                                : AppColors.chipFill(isDark),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: active
                                  ? AppColors.primaryViolet
                                  : AppColors.borderSubtle(isDark),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GestureDetector(
                                onTap: () => _runSearch(qItem),
                                child: Text(
                                  qItem,
                                  style: TextStyle(
                                    fontSize: 11.2,
                                    fontWeight: FontWeight.w700,
                                    color: active
                                        ? AppColors.primaryViolet
                                        : AppColors.textPrimary(isDark),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  ref
                                      .read(pinterestSearchHistoryProvider
                                          .notifier)
                                      .removeQuery(qItem);
                                },
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 13.5,
                                  color: AppColors.textMuted(isDark),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                ],

                // Quick Trending Search Chips
                SizedBox(
                  height: 32,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: quickTags.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 7),
                    itemBuilder: (_, idx) {
                      final tag = quickTags[idx];
                      final active = _viewMode == _PinViewMode.search &&
                          !inSimilarMode &&
                          _activeQuery == tag;
                      return GestureDetector(
                        onTap: () => _runSearch(tag),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: active ? AppColors.primaryGradient : null,
                            color: active ? null : AppColors.chipFill(isDark),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: active
                                  ? AppColors.primaryViolet
                                  : AppColors.borderSubtle(isDark),
                            ),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight:
                                  active ? FontWeight.w800 : FontWeight.w600,
                              color: active
                                  ? Colors.white
                                  : AppColors.textPrimary(isDark),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // ---- RESULTS MASONRY GRID ----
          Expanded(
            child: _loading || _loadingSimilar
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(
                          color: AppColors.primaryViolet,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _loadingSimilar
                              ? (s.isAr
                                  ? 'جاري جلب صور مشابهة...'
                                  : 'Finding similar photos...')
                              : (s.isAr
                                  ? 'جاري البحث في Pinterest...'
                                  : 'Searching Pinterest...'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ],
                    ),
                  )
                : displayPins.isEmpty
                    ? _buildEmptyState(s, isDark, inSimilarMode)
                    : CustomScrollView(
                        controller: _scrollCtrl,
                        slivers: [
                          if (_activeQuery.isNotEmpty &&
                              _viewMode == _PinViewMode.search &&
                              !inSimilarMode)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 8),
                                child: Text(
                                  s.isAr
                                      ? '${displayPins.length} نتيجة لـ «$_activeQuery» • اضغط على أي صورة لإضافتها للتصميم'
                                      : '${displayPins.length} results for "$_activeQuery" • Tap any photo to use',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textMuted(isDark),
                                  ),
                                ),
                              ),
                            ),
                          if (_viewMode == _PinViewMode.favorites &&
                              favorites.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 8),
                                child: Builder(
                                  builder: (_) {
                                    final cachedCount = favorites
                                        .where((f) => f.hasOfflineFile)
                                        .length;
                                    final missingCount =
                                        favorites.length - cachedCount;
                                    return Row(
                                      children: [
                                        const Icon(
                                          Icons.offline_pin_rounded,
                                          size: 15,
                                          color: Color(0xFF10B981),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            s.isAr
                                                ? 'محفوظة على الهاتف بدون إنترنت ($cachedCount/${favorites.length})'
                                                : 'Saved offline on phone ($cachedCount/${favorites.length})',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.textMuted(isDark),
                                            ),
                                          ),
                                        ),
                                        if (missingCount > 0)
                                          GestureDetector(
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              ref
                                                  .read(pinterestFavoritesProvider
                                                      .notifier)
                                                  .syncAllOffline();
                                            },
                                            child: Text(
                                              s.isAr ? 'حفظ المتبقي' : 'Cache All',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.primaryViolet,
                                              ),
                                            ),
                                          ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                          if (_viewMode == _PinViewMode.used &&
                              usedPins.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        s.isAr
                                            ? 'كل الصور التي استخدمتها في تصاميمك (${usedPins.length})'
                                            : 'All photos you used in designs (${usedPins.length})',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textMuted(isDark),
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        ref
                                            .read(pinterestUsedHistoryProvider
                                                .notifier)
                                            .clearAll();
                                      },
                                      child: Text(
                                        s.isAr ? 'مسح السجل' : 'Clear',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.danger,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
                            sliver: SliverMasonryGrid.count(
                              crossAxisCount: 2,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              childCount: displayPins.length,
                              itemBuilder: (ctx, idx) {
                                final pin = displayPins[idx];
                                final isFav =
                                    favorites.any((f) => f.id == pin.id);
                                final offlinePath =
                                    _resolveOfflinePath(pin, favorites, usedPins);
                                return _buildPinCard(
                                  pin,
                                  isFav,
                                  offlinePath,
                                  s,
                                  isDark,
                                );
                              },
                            ),
                          ),
                          if (_loadingMore)
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 18),
                                child: Center(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: AppColors.primaryViolet,
                                  ),
                                ),
                              ),
                            )
                          else if (_viewMode == _PinViewMode.search &&
                              !inSimilarMode &&
                              _nextBookmark != null)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 4, 24, 28),
                                child: OutlinedButton(
                                  onPressed: _loadMore,
                                  style: OutlinedButton.styleFrom(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                  ),
                                  child: Text(
                                    s.isAr ? 'تحميل المزيد' : 'Load More',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const SliverToBoxAdapter(
                            child: SizedBox(height: 80),
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildPinCard(
    PinterestPin pin,
    bool isFav,
    String? offlinePath,
    AppStrings s,
    bool isDark,
  ) {
    final isDownloading = _downloadingPinId == pin.id;
    return GestureDetector(
      onTap: () => _openPinPreview(pin, s),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.borderSubtle(isDark).withValues(alpha: 0.7),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: pin.aspectRatio,
                  child: _buildPinImage(
                    pin,
                    offlinePath: offlinePath,
                    fit: BoxFit.cover,
                    isDark: isDark,
                  ),
                ),

                // Quick action pills on top corners: Insert (+) + Favorite (♥)
                Positioned(
                  top: 7,
                  right: 7,
                  child: GestureDetector(
                    onTap: () => _usePinInDesign(pin, s),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      child: isDownloading
                          ? const Padding(
                              padding: EdgeInsets.all(7),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.add_rounded,
                              size: 19,
                              color: Colors.white,
                            ),
                    ),
                  ),
                ),
                Positioned(
                  top: 7,
                  left: 7,
                  child: GestureDetector(
                    onTap: () => _toggleFavoritePin(pin, s),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: isFav
                            ? const Color(0xFFE60023)
                            : Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isFav
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 15,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                if (offlinePath != null &&
                    (_viewMode == _PinViewMode.favorites ||
                        _viewMode == _PinViewMode.used))
                  Positioned(
                    bottom: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.offline_pin_rounded,
                        size: 13,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ),
              ],
            ),
            if (pin.title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                child: Text(
                  pin.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(AppStrings s, bool isDark, bool inSimilarMode) {
    if (_viewMode == _PinViewMode.favorites) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.favorite_border_rounded,
                  size: 46, color: AppColors.textMuted(isDark)),
              const SizedBox(height: 10),
              Text(
                s.isAr
                    ? 'مفيش صور في المفضلة لسه — أي صورة تضيفها للمفضلة هتتحفظ على الهاتف وتشتغل بدون إنترنت'
                    : 'No favorites yet — any photo you favorite is saved locally on your phone for offline use',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted(isDark),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_viewMode == _PinViewMode.used) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_rounded,
                  size: 48, color: AppColors.textMuted(isDark)),
              const SizedBox(height: 10),
              Text(
                s.isAr
                    ? 'مفيش صور مستخدمة لسه — أي صورة تضيفها لتصميمك أو تحفظها هتظهر هنا تلقائيًا وتعمل بدون إنترنت'
                    : 'No used photos yet — any photo you add to a design or save appears here and works offline',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted(isDark),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_errorMsg != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded,
                  size: 46, color: AppColors.primaryViolet),
              const SizedBox(height: 10),
              Text(
                s.isAr
                    ? 'تعذر الاتصال بـ Pinterest، تأكد من الإنترنت وحاول مرة أخرى'
                    : 'Could not reach Pinterest — check your connection and retry',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  PinterestService.resetSession();
                  if (_activeQuery.isNotEmpty) _runSearch(_activeQuery);
                },
                child: Text(s.isAr ? 'إعادة المحاولة' : 'Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (inSimilarMode) {
      return Center(
        child: Text(
          s.isAr ? 'مفيش صور مشابهة متاحة' : 'No similar photos found',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textMuted(isDark),
          ),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(
                Icons.image_search_rounded,
                size: 34,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              s.isAr
                  ? 'ابحث عن ملايين الصور من Pinterest مباشرة'
                  : 'Search millions of Pinterest photos right here',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
                color: AppColors.textPrimary(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              s.isAr
                  ? 'اكتب أي كلمة فوق أو اضغط على أي تصنيف لإضافة صور عالية الجودة لتصميمك فورًا'
                  : 'Type any keyword above or tap a quick tag to drop high-res photos straight onto your canvas',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.2,
                color: AppColors.textMuted(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
