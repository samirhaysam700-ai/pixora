import 'dart:io';

import 'package:flutter/material.dart';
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
import '../services/picsart_service.dart';
import '../services/pinterest_service.dart';
import '../services/pixabay_service.dart';
import '../services/smart_suggestions_service.dart';

/// Opens the Canva-style in-app Pinterest Search bottom sheet directly inside the Editor.
/// Calls [onInsertLocalFile] with the downloaded high-res local file path when user picks a photo.
Future<void> showPinterestEditorSheet(
  BuildContext context, {
  required Future<void> Function(String localPath, PinterestPin pin)
      onInsertLocalFile,
  bool forBackground = false,
}) =>
    _showMediaSearchEditorSheet(
      context,
      source: MediaSearchSource.pinterest,
      onInsertLocalFile: onInsertLocalFile,
      forBackground: forBackground,
    );

/// Opens the in-app Picsart Stickers/Backgrounds Search bottom sheet directly inside the Editor
/// with the exact same features as Pinterest Search (infinite scroll, similar items,
/// search history, link-only used history, offline favorites & 1-tap canvas insert).
Future<void> showPicsartEditorSheet(
  BuildContext context, {
  required Future<void> Function(String localPath, PinterestPin pin)
      onInsertLocalFile,
  bool forBackground = false,
}) =>
    _showMediaSearchEditorSheet(
      context,
      source: MediaSearchSource.picsart,
      onInsertLocalFile: onInsertLocalFile,
      forBackground: forBackground,
    );

/// Opens the Pixabay-powered Elements bottom sheet directly inside the Editor:
/// immediately loads randomized curated elements on open, supports Arabic -> English
/// auto-translation, category tabs (All / Illustrations / Icons / Photos),
/// infinite scroll, similar elements, search history, used history & offline Favorites.
Future<void> showPixabayElementsSheet(
  BuildContext context, {
  required Future<void> Function(String localPath, PinterestPin pin)
      onInsertLocalFile,
  VoidCallback? onOpenLocalShapes,
}) =>
    _showMediaSearchEditorSheet(
      context,
      source: MediaSearchSource.pixabay,
      onInsertLocalFile: onInsertLocalFile,
      onOpenLocalShapes: onOpenLocalShapes,
    );

Future<void> _showMediaSearchEditorSheet(
  BuildContext context, {
  required MediaSearchSource source,
  required Future<void> Function(String localPath, PinterestPin pin)
      onInsertLocalFile,
  VoidCallback? onOpenLocalShapes,
  bool forBackground = false,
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
          source: source,
          inEditorSheet: true,
          forBackground: forBackground,
          onInsertLocalFile: (path, pin) async {
            Navigator.of(ctx).pop();
            await onInsertLocalFile(path, pin);
          },
          onOpenLocalShapes: onOpenLocalShapes == null
              ? null
              : () {
                  Navigator.of(ctx).pop();
                  onOpenLocalShapes();
                },
        ),
      );
    },
  );
}

/// Reusable Native In-App Masonry Search (Pinterest Photos, Picsart Stickers/Backgrounds & Pixabay Elements),
/// Similar Items, Infinite Scroll Pagination, Offline Favorites, Used History,
/// Search History, Save-to-Gallery & Insert-to-Canvas View!
class PinterestSearchView extends ConsumerStatefulWidget {
  final MediaSearchSource source;
  final bool inEditorSheet;
  final bool forBackground;
  final Future<void> Function(String localPath, PinterestPin pin)?
      onInsertLocalFile;
  final VoidCallback? onOpenLocalShapes;

  const PinterestSearchView({
    super.key,
    this.source = MediaSearchSource.pinterest,
    this.inEditorSheet = false,
    this.forBackground = false,
    this.onInsertLocalFile,
    this.onOpenLocalShapes,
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

  // Stack for "Similar" drill-down navigation (with Back button!)
  final List<({PinterestPin sourcePin, List<PinterestPin> pins})> _similarStack =
      [];
  bool _loadingSimilar = false;

  // Pixabay Elements state: category filter + Arabic->English translation banner
  String _pixabayType = 'all'; // all | illustration | vector | photo
  String? _translatedQuery;

  // Smart Suggestions + Strict Cancellation Token (zero background network on exit!)
  SmartSuggestionPick? _activeSuggestion;
  int _requestGen = 0;

  bool get _isPicsart => widget.source == MediaSearchSource.picsart;
  bool get _isPixabay => widget.source == MediaSearchSource.pixabay;

  bool _needsCheckerboard(PinterestPin pin) =>
      _isPicsart || (_isPixabay && PixabayService.isTransparentImage(pin));

  StateNotifierProvider<PinterestFavoritesNotifier, List<PinterestPin>>
      get _favProvider => switch (widget.source) {
            MediaSearchSource.picsart => picsartFavoritesProvider,
            MediaSearchSource.pixabay => pixabayFavoritesProvider,
            MediaSearchSource.pinterest => pinterestFavoritesProvider,
          };

  StateNotifierProvider<PinterestUsedHistoryNotifier, List<PinterestPin>>
      get _usedProvider => switch (widget.source) {
            MediaSearchSource.picsart => picsartUsedHistoryProvider,
            MediaSearchSource.pixabay => pixabayUsedHistoryProvider,
            MediaSearchSource.pinterest => pinterestUsedHistoryProvider,
          };

  StateNotifierProvider<PinterestSearchHistoryNotifier, List<String>>
      get _historyProvider => switch (widget.source) {
            MediaSearchSource.picsart => picsartSearchHistoryProvider,
            MediaSearchSource.pixabay => pixabaySearchHistoryProvider,
            MediaSearchSource.pinterest => pinterestSearchHistoryProvider,
          };

  String get _userAgent => switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.userAgent,
        MediaSearchSource.pixabay => PixabayService.userAgent,
        MediaSearchSource.pinterest => PinterestService.userAgent,
      };

  Future<PinterestSearchResult> _serviceSearch(
    String query, {
    String? bookmark,
  }) =>
      switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.search(
            query,
            bookmark: bookmark,
            backgroundsOnly: widget.forBackground,
          ),
        MediaSearchSource.pixabay => PixabayService.search(
            query,
            imageType: _pixabayType,
            bookmark: bookmark,
          ),
        MediaSearchSource.pinterest =>
          PinterestService.search(query, bookmark: bookmark),
      };

  Future<List<PinterestPin>> _serviceSimilar(
    PinterestPin pin, {
    String? backQuery,
  }) =>
      switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.getSimilarPins(
            pin,
            backQuery: backQuery,
            backgroundsOnly: widget.forBackground,
          ),
        MediaSearchSource.pixabay => PixabayService.getSimilarPins(
            pin,
            backQuery: backQuery,
            imageType: _pixabayType,
          ),
        MediaSearchSource.pinterest =>
          PinterestService.getSimilarPins(pin, backQuery: backQuery),
      };

  Future<String> _serviceDownloadLocal(PinterestPin pin) =>
      switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.downloadPinToLocalFile(pin),
        MediaSearchSource.pixabay => PixabayService.downloadPinToLocalFile(pin),
        MediaSearchSource.pinterest =>
          PinterestService.downloadPinToLocalFile(pin),
      };

  Future<String> _serviceDownloadTemp(PinterestPin pin) =>
      switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.downloadPinToTempFile(pin),
        MediaSearchSource.pixabay => PixabayService.downloadPinToTempFile(pin),
        MediaSearchSource.pinterest =>
          PinterestService.downloadPinToTempFile(pin),
      };

  Future<void> _serviceDeleteTemp(String? path) => switch (widget.source) {
        MediaSearchSource.picsart => PicsartService.deleteTempFile(path),
        MediaSearchSource.pixabay => PixabayService.deleteTempFile(path),
        MediaSearchSource.pinterest => PinterestService.deleteTempFile(path),
      };

  void _serviceResetSession() {
    switch (widget.source) {
      case MediaSearchSource.picsart:
        PicsartService.resetSession();
      case MediaSearchSource.pixabay:
        PixabayService.resetSession();
      case MediaSearchSource.pinterest:
        PinterestService.resetSession();
    }
  }

  void _serviceCancelActiveRequests() {
    switch (widget.source) {
      case MediaSearchSource.picsart:
        PicsartService.cancelActiveRequests();
      case MediaSearchSource.pixabay:
        PixabayService.cancelActiveRequests();
      case MediaSearchSource.pinterest:
        PinterestService.cancelActiveRequests();
    }
  }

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

  static const _picsartTagsAr = [
    'ورود',
    'قلوب',
    'نجوم',
    'إطارات',
    'فراشات',
    'زخارف',
    'نيون',
    'عيد ميلاد',
    'رمضان',
    'سهام',
  ];

  static const _picsartTagsEn = [
    'flower',
    'heart',
    'frame',
    'butterfly',
    'sparkle',
    'neon',
    'gold',
    'crown',
    'ribbon',
    'smoke',
  ];

  static const _pixabayTagsAr = [
    'ورود',
    'أيقونات',
    'إطارات',
    'زخارف',
    'قلوب',
    'نجوم',
    'فراشات',
    'شعارات',
    'عروض',
    'طبيعة',
  ];

  static const _pixabayTagsEn = [
    'flower',
    'icon',
    'frame',
    'ornament',
    'heart',
    'star',
    'butterfly',
    'logo',
    'sale badge',
    'abstract',
  ];

  static const _bgTagsAr = [
    'خلفيات فخمة',
    'خلفيات ناعمة',
    'رخام وذهبي',
    'خلفيات سادة جمالية',
    'سماء ونجوم',
    'خلفية ورقية',
    'خلفيات نيون',
    'ورود ناعمة',
    'خلفيات إسلامية',
    'طبيعة جمالية',
  ];

  static const _bgTagsEn = [
    'aesthetic background',
    'luxury dark background',
    'pastel gradient wallpaper',
    'marble gold texture',
    'minimal paper texture',
    'starry night sky',
    'neon abstract background',
    'floral aesthetic wallpaper',
    'nature bokeh background',
    'studio backdrop',
  ];

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    // Load smart suggestions (or curated backgrounds when opened from Background Panel)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.forBackground) {
        final isArUi = AppStrings.of(context).isAr;
        _runSearch(
          isArUi ? 'خلفيات فخمة للتصميم' : 'aesthetic background wallpaper',
          saveToHistory: false,
          fillSearchBox: false,
        );
      } else {
        _loadSmartSuggestions();
      }
    });
  }

  Future<void> _loadSmartSuggestions({bool shuffle = false}) async {
    final gen = ++_requestGen;
    _serviceCancelActiveRequests();

    setState(() {
      _viewMode = _PinViewMode.search;
      _similarStack.clear();
      _activeQuery = '';
      _translatedQuery = null;
      _loading = true;
      _errorMsg = null;
      _pins = const [];
      _nextBookmark = null;
    });

    // Give Hive-backed providers a brief moment to finish initial disk hydration on first open
    var ownHistory = ref.read(_historyProvider);
    var ownFavs = ref.read(_favProvider);
    var ownUsed = ref.read(_usedProvider);
    if (ownHistory.isEmpty && ownFavs.isEmpty && ownUsed.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 65));
      if (!mounted || gen != _requestGen) return;
      ownHistory = ref.read(_historyProvider);
      ownFavs = ref.read(_favProvider);
      ownUsed = ref.read(_usedProvider);
    }

    // Gentle cross-source taste signal from the other two tools
    final otherHistory = <String>[
      if (widget.source != MediaSearchSource.pinterest)
        ...ref.read(pinterestSearchHistoryProvider),
      if (widget.source != MediaSearchSource.picsart)
        ...ref.read(picsartSearchHistoryProvider),
      if (widget.source != MediaSearchSource.pixabay)
        ...ref.read(pixabaySearchHistoryProvider),
    ];
    final otherFavs = <PinterestPin>[
      if (widget.source != MediaSearchSource.pinterest)
        ...ref.read(pinterestFavoritesProvider),
      if (widget.source != MediaSearchSource.picsart)
        ...ref.read(picsartFavoritesProvider),
      if (widget.source != MediaSearchSource.pixabay)
        ...ref.read(pixabayFavoritesProvider),
    ];

    final isArUi = AppStrings.of(context).isAr;
    final pick = SmartSuggestionsService.pickFor(
      source: widget.source,
      isArabicUi: isArUi,
      ownSearchHistory: ownHistory,
      ownFavorites: ownFavs,
      ownUsed: ownUsed,
      otherSearchHistory: otherHistory,
      otherFavorites: otherFavs,
      excludeQuery: shuffle ? _activeSuggestion?.query : null,
    );

    if (!mounted || gen != _requestGen) return;
    setState(() => _activeSuggestion = pick);

    final res = await _serviceSearch(pick.query);
    if (!mounted || gen != _requestGen) return;

    // If a personalized query returned 0 results (e.g. a very niche phrase), fall back cleanly to general discovery
    if (res.pins.isEmpty && res.error == null && pick.isPersonalized) {
      final fallbackPick = SmartSuggestionsService.pickFor(
        source: widget.source,
        isArabicUi: isArUi,
        ownSearchHistory: const [],
        ownFavorites: const [],
        ownUsed: const [],
        excludeQuery: pick.query,
      );
      final fallbackRes = await _serviceSearch(fallbackPick.query);
      if (!mounted || gen != _requestGen) return;
      setState(() {
        _activeSuggestion = fallbackPick;
        _loading = false;
        _pins = fallbackRes.pins;
        _nextBookmark = fallbackRes.nextBookmark;
        _errorMsg = fallbackRes.error;
      });
      return;
    }

    setState(() {
      _loading = false;
      _pins = res.pins;
      _nextBookmark = res.nextBookmark;
      _errorMsg = res.error;
    });
  }

  Future<void> _selectPixabayType(String type) async {
    if (_pixabayType == type &&
        _viewMode == _PinViewMode.search &&
        _similarStack.isEmpty) {
      return;
    }
    setState(() {
      _pixabayType = type;
      _viewMode = _PinViewMode.search;
      _similarStack.clear();
    });
    if (_activeQuery.isNotEmpty) {
      await _runSearch(_activeQuery);
    } else {
      await _loadSmartSuggestions();
    }
  }

  @override
  void dispose() {
    // STRICT ZERO-DATA-ON-EXIT: immediately invalidate callbacks & abort all in-flight HTTP sockets!
    _requestGen++;
    _serviceCancelActiveRequests();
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

  Future<void> _runSearch(
    String query, {
    bool saveToHistory = true,
    bool fillSearchBox = true,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      await _loadSmartSuggestions();
      return;
    }
    FocusScope.of(context).unfocus();
    final gen = ++_requestGen;
    _serviceCancelActiveRequests();
    if (saveToHistory) {
      ref.read(_historyProvider.notifier).addQuery(q);
    }
    setState(() {
      _viewMode = _PinViewMode.search;
      _similarStack.clear();
      _activeQuery = q;
      _activeSuggestion = null;
      _translatedQuery = null;
      if (fillSearchBox) {
        _searchCtrl.text = q;
      }
      _loading = true;
      _errorMsg = null;
      _pins = const [];
      _nextBookmark = null;
    });

    final res = await _serviceSearch(q);
    if (!mounted || gen != _requestGen) return;
    setState(() {
      _loading = false;
      _pins = res.pins;
      _nextBookmark = res.nextBookmark;
      _errorMsg = res.error;
      _translatedQuery = res.translatedQuery;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _nextBookmark == null) return;
    final effectiveQuery = _activeQuery.isNotEmpty
        ? _activeQuery
        : (_activeSuggestion?.query ?? '');
    if (effectiveQuery.isEmpty && !_isPixabay) return;
    final gen = _requestGen;
    setState(() => _loadingMore = true);
    final res = await _serviceSearch(
      effectiveQuery,
      bookmark: _nextBookmark,
    );
    if (!mounted || gen != _requestGen) return;
    final existingIds = _pins.map((e) => e.id).toSet();
    final fresh = res.pins.where((p) => !existingIds.contains(p.id)).toList();
    setState(() {
      _loadingMore = false;
      _pins = [..._pins, ...fresh];
      _nextBookmark = fresh.isEmpty ? null : res.nextBookmark;
    });
  }

  Future<void> _openSimilar(PinterestPin pin) async {
    final gen = ++_requestGen;
    _serviceCancelActiveRequests();
    setState(() {
      _viewMode = _PinViewMode.search;
      _loadingSimilar = true;
    });
    final related = await _serviceSimilar(
      pin,
      backQuery: _activeQuery.isNotEmpty
          ? _activeQuery
          : (_activeSuggestion?.query ?? ''),
    );
    if (!mounted || gen != _requestGen) return;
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
    setState(() => _downloadingPinId = pin.id);
    try {
      final localPath = await _serviceDownloadLocal(pin);
      // If this item is in the user's Favorites (e.g. synced lazily from cloud),
      // cache its local path now that the user actually used it!
      if (ref.read(_favProvider.notifier).isFavorite(pin.id)) {
        await ref
            .read(_favProvider.notifier)
            .cacheLocalPath(pin.id, localPath);
      }
      // Used list keeps a link-only history entry (no offline copy).
      await ref.read(_usedProvider.notifier).recordUsed(pin);
      if (!mounted) return;
      if (widget.onInsertLocalFile != null) {
        await widget.onInsertLocalFile!(localPath, pin);
      } else {
        final dim = await ImageHelper.readImageDimensions(localPath);
        ref.read(editorProvider.notifier).startFromPhoto(
              previewPath: localPath,
              fullResPath: localPath,
              name: pin.title.isNotEmpty
                  ? pin.title
                  : (_isPicsart
                      ? 'Picsart Sticker'
                      : _isPixabay
                          ? 'Pixabay Element'
                          : 'Pinterest Photo'),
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
    final res = await ref.read(_favProvider.notifier).toggle(pin);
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
  ) {
    if (pin.hasOfflineFile) return pin.localPath;
    for (final f in favorites) {
      if (f.id == pin.id && f.hasOfflineFile) return f.localPath;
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
    final fallbackUrl = preferOriginal ? pin.thumbUrl : pin.origUrl;
    final transparentBg = _needsCheckerboard(pin);
    return Image.network(
      primaryUrl,
      fit: fit,
      cacheWidth: preferOriginal ? null : 480,
      headers: {'User-Agent': _userAgent},
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return Container(
          color: transparentBg ? Colors.transparent : AppColors.chipFill(isDark),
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
        if (fallbackUrl.isNotEmpty && fallbackUrl != primaryUrl) {
          return Image.network(
            fallbackUrl,
            fit: fit,
            headers: {'User-Agent': _userAgent},
            errorBuilder: (_, __, ___) => Container(
              color: transparentBg
                  ? Colors.transparent
                  : AppColors.chipFill(isDark),
              child: const Center(
                child: Icon(Icons.broken_image_outlined, size: 28),
              ),
            ),
          );
        }
        return Container(
          color: transparentBg ? Colors.transparent : AppColors.chipFill(isDark),
          child: const Center(
            child: Icon(Icons.broken_image_outlined, size: 28),
          ),
        );
      },
    );
  }

  Future<void> _savePinToGallery(PinterestPin pin, AppStrings s) async {
    if (_downloadingPinId != null) return;
    setState(() => _downloadingPinId = pin.id);
    try {
      final tempPath = await _serviceDownloadTemp(pin);
      try {
        await Gal.putImage(tempPath, album: 'warda editor');
      } finally {
        await _serviceDeleteTemp(tempPath);
      }
      await ref.read(_usedProvider.notifier).recordUsed(pin);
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Consumer(
        builder: (ctx, cRef, _) {
          final favs = cRef.watch(_favProvider);
          final isFav = favs.any((f) => f.id == pin.id);
          final offlinePath = _resolveOfflinePath(pin, favs);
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
                    child: _needsCheckerboard(pin)
                        ? CustomPaint(
                            painter: _StickerCheckerboardPainter(isDark: isDark),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: _buildPinImage(
                                pin,
                                offlinePath: offlinePath,
                                fit: BoxFit.contain,
                                isDark: isDark,
                                preferOriginal: true,
                              ),
                            ),
                          )
                        : _buildPinImage(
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
                          widget.forBackground
                              ? Icons.wallpaper_rounded
                              : widget.inEditorSheet
                                  ? Icons.add_photo_alternate_rounded
                                  : Icons.edit_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          widget.forBackground
                              ? (s.isAr
                                  ? 'تعيين كخلفية للتصميم'
                                  : 'Set as Background')
                              : widget.inEditorSheet
                                  ? (s.isAr
                                      ? 'إضافة لسبورة التصميم'
                                      : 'Add to Canvas')
                                  : (s.isAr
                                      ? 'استخدام في التصميم'
                                      : 'Use in Design'),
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
                          _isPicsart
                              ? (s.isAr ? 'ستيكرات مشابهة' : 'Similar')
                              : _isPixabay
                                  ? (s.isAr ? 'عناصر مشابهة' : 'Similar')
                                  : (s.isAr ? 'صور مشابهة' : 'Similar'),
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
    final favorites = ref.watch(_favProvider);
    final usedPins = ref.watch(_usedProvider);
    final searchHistory = ref.watch(_historyProvider);
    final quickTags = widget.forBackground
        ? (s.isAr ? _bgTagsAr : _bgTagsEn)
        : _isPicsart
            ? (s.isAr ? _picsartTagsAr : _picsartTagsEn)
            : _isPixabay
                ? (s.isAr ? _pixabayTagsAr : _pixabayTagsEn)
                : (s.isAr ? _quickTagsAr : _quickTagsEn);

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
                      child: Icon(
                        _isPicsart
                            ? Icons.auto_awesome_rounded
                            : _isPixabay
                                ? Icons.category_rounded
                                : Icons.image_search_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        inSimilarMode
                            ? (_isPicsart
                                ? (s.isAr ? 'ستيكرات مشابهة' : 'Similar Stickers')
                                : _isPixabay
                                    ? (s.isAr ? 'عناصر مشابهة' : 'Similar Elements')
                                    : (s.isAr ? 'صور مشابهة' : 'Similar Photos'))
                            : _viewMode == _PinViewMode.favorites
                                ? (s.isAr
                                    ? 'المفضلة (${favorites.length})'
                                    : 'Favorites (${favorites.length})')
                                : _viewMode == _PinViewMode.used
                                    ? (s.isAr
                                        ? 'المستخدمة (${usedPins.length})'
                                        : 'Used (${usedPins.length})')
                                    : _isPicsart
                                        ? (widget.forBackground
                                            ? (s.isAr
                                                ? 'خلفيات بيكس ارت Picsart'
                                                : 'Picsart Backgrounds')
                                            : (s.isAr
                                                ? 'بحث ستيكرات Picsart'
                                                : 'Picsart Stickers'))
                                        : _isPixabay
                                            ? (s.isAr
                                                ? 'العناصر'
                                                : 'Elements')
                                            : (widget.forBackground
                                                ? (s.isAr
                                                    ? 'خلفيات بنترست Pinterest'
                                                    : 'Pinterest Backgrounds')
                                                : (s.isAr
                                                    ? 'بحث صور Pinterest'
                                                    : 'Pinterest Search')),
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
                        final goingToUsed = _viewMode != _PinViewMode.used;
                        if (goingToUsed) _serviceCancelActiveRequests();
                        setState(() {
                          _similarStack.clear();
                          _errorMsg = null;
                          _viewMode = goingToUsed
                              ? _PinViewMode.used
                              : _PinViewMode.search;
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
                        final goingToFavs = _viewMode != _PinViewMode.favorites;
                        if (goingToFavs) _serviceCancelActiveRequests();
                        setState(() {
                          _similarStack.clear();
                          _errorMsg = null;
                          _viewMode = goingToFavs
                              ? _PinViewMode.favorites
                              : _PinViewMode.search;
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
                            hintText: widget.forBackground
                                ? (s.isAr
                                    ? 'ابحث عن خلفية للتصميم...'
                                    : 'Search backgrounds & wallpapers...')
                                : _isPicsart
                                    ? (s.isAr
                                        ? 'ابحث عن ستيكرات، ملصقات، زخارف...'
                                        : 'Search transparent stickers, icons...')
                                    : _isPixabay
                                        ? (s.isAr
                                            ? 'ابحث بالعربي أو الإنجليزي عن عناصر، رسومات، أيقونات...'
                                            : 'Search elements, illustrations, icons, photos...')
                                        : (s.isAr
                                            ? 'ابحث عن صور، خلفيات، عناصر...'
                                            : 'Search photos, backgrounds, ideas...'),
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
                                      _loadSmartSuggestions();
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

                // ---- PIXABAY CATEGORY TABS (All / Illustrations / Icons / Photos + Local Shapes/Library) ----
                if (_isPixabay &&
                    _viewMode == _PinViewMode.search &&
                    !inSimilarMode) ...[
                  SizedBox(
                    height: 34,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final entry in [
                          ('all', s.isAr ? 'الكل' : 'All', Icons.apps_rounded),
                          (
                            'illustration',
                            s.isAr ? 'رسومات' : 'Illustrations',
                            Icons.brush_rounded
                          ),
                          (
                            'vector',
                            s.isAr ? 'أيقونات' : 'Icons',
                            Icons.interests_rounded
                          ),
                          (
                            'photo',
                            s.isAr ? 'صور' : 'Photos',
                            Icons.photo_outlined
                          ),
                        ])
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 7),
                            child: GestureDetector(
                              onTap: () => _selectPixabayType(entry.$1),
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  gradient: _pixabayType == entry.$1
                                      ? AppColors.primaryGradient
                                      : null,
                                  color: _pixabayType == entry.$1
                                      ? null
                                      : AppColors.chipFill(isDark),
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(
                                    color: _pixabayType == entry.$1
                                        ? AppColors.primaryViolet
                                        : AppColors.borderSubtle(isDark),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      entry.$3,
                                      size: 14,
                                      color: _pixabayType == entry.$1
                                          ? Colors.white
                                          : AppColors.primaryViolet,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      entry.$2,
                                      style: TextStyle(
                                        fontSize: 11.8,
                                        fontWeight: _pixabayType == entry.$1
                                            ? FontWeight.w800
                                            : FontWeight.w700,
                                        color: _pixabayType == entry.$1
                                            ? Colors.white
                                            : AppColors.textPrimary(isDark),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (widget.onOpenLocalShapes != null)
                          GestureDetector(
                            onTap: () {
                              widget.onOpenLocalShapes!();
                            },
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: AppColors.primaryViolet
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.star_rounded,
                                    size: 14,
                                    color: AppColors.primaryViolet,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    s.isAr ? 'أشكال ومكتبتي' : 'Shapes & Mine',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryViolet,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_translatedQuery != null && _activeQuery.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.primaryViolet.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.translate_rounded,
                            size: 13,
                            color: AppColors.primaryViolet,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              s.isAr
                                  ? 'مترجمة من «$_activeQuery» إلى «$_translatedQuery»'
                                  : 'Translated "$_activeQuery" → "$_translatedQuery"',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryViolet,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                ],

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
                          ref
                              .read(_historyProvider.notifier)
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
                                  ref
                                      .read(_historyProvider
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
                              ? (_isPicsart
                                  ? (s.isAr
                                      ? 'جاري جلب ستيكرات مشابهة...'
                                      : 'Finding similar stickers...')
                                  : _isPixabay
                                      ? (s.isAr
                                          ? 'جاري جلب عناصر مشابهة...'
                                          : 'Finding similar elements...')
                                      : (s.isAr
                                          ? 'جاري جلب صور مشابهة...'
                                          : 'Finding similar photos...'))
                                  : _activeQuery.isEmpty
                                      ? (s.isAr
                                          ? 'جاري تجهيز مقترحات ذكية لك...'
                                          : 'Loading smart suggestions...')
                                      : (_isPicsart
                                          ? (s.isAr
                                              ? 'جاري البحث في Picsart...'
                                              : 'Searching Picsart...')
                                          : _isPixabay
                                              ? (s.isAr
                                                  ? 'جاري البحث في العناصر...'
                                                  : 'Searching elements...')
                                              : (s.isAr
                                                  ? 'جاري البحث في Pinterest...'
                                                  : 'Searching Pinterest...')),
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
                          if (_activeQuery.isEmpty &&
                              _viewMode == _PinViewMode.search &&
                              !inSimilarMode)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 8),
                                child: Row(
                                  children: [
                                    Icon(
                                      _activeSuggestion?.isPersonalized == true
                                          ? Icons.auto_awesome_rounded
                                          : Icons.explore_rounded,
                                      size: 14,
                                      color: AppColors.primaryViolet,
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        _activeSuggestion?.isPersonalized ==
                                                true
                                            ? (s.isAr
                                                ? 'مقترح لك بناءً على اهتماماتك («${_activeSuggestion!.displayTopic}»)'
                                                : 'Picked for you ("${_activeSuggestion!.displayTopic}")')
                                            : (_activeSuggestion
                                                        ?.displayTopic
                                                        .isNotEmpty ==
                                                    true
                                                ? (s.isAr
                                                    ? 'مقترحات مميزة («${_activeSuggestion!.displayTopic}»)'
                                                    : 'Featured picks ("${_activeSuggestion!.displayTopic}")')
                                                : (s.isAr
                                                    ? 'عناصر مقترحة عشوائياً • اضغط للإضافة'
                                                    : 'Curated random picks • Tap to add')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textMuted(isDark),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: () {
                                        _loadSmartSuggestions(shuffle: true);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: AppColors.primaryViolet
                                              .withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(99),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.shuffle_rounded,
                                              size: 13.5,
                                              color: AppColors.primaryViolet,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              s.isAr ? 'تبديل' : 'Shuffle',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.primaryViolet,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (_activeQuery.isNotEmpty &&
                              _viewMode == _PinViewMode.search &&
                              !inSimilarMode)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 8),
                                child: Text(
                                  _isPicsart
                                      ? (s.isAr
                                          ? '${displayPins.length} ستيكر لـ «$_activeQuery» • اضغط على أي ستيكر لإضافته للتصميم'
                                          : '${displayPins.length} stickers for "$_activeQuery" • Tap any sticker to use')
                                      : _isPixabay
                                          ? (s.isAr
                                              ? '${displayPins.length} عنصر لـ «$_activeQuery» • اضغط على أي عنصر لإضافته للتصميم'
                                              : '${displayPins.length} elements for "$_activeQuery" • Tap any element to use')
                                          : (s.isAr
                                              ? '${displayPins.length} نتيجة لـ «$_activeQuery» • اضغط على أي صورة لإضافتها للتصميم'
                                              : '${displayPins.length} results for "$_activeQuery" • Tap any photo to use'),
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
                                              ref
                                                  .read(_favProvider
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
                                        _isPicsart
                                            ? (s.isAr
                                                ? 'كل الستيكرات التي استخدمتها في تصاميمك (${usedPins.length})'
                                                : 'All stickers you used in designs (${usedPins.length})')
                                            : _isPixabay
                                                ? (s.isAr
                                                    ? 'كل العناصر التي استخدمتها في تصاميمك (${usedPins.length})'
                                                    : 'All elements you used in designs (${usedPins.length})')
                                                : (s.isAr
                                                    ? 'كل الصور التي استخدمتها في تصاميمك (${usedPins.length})'
                                                    : 'All photos you used in designs (${usedPins.length})'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textMuted(isDark),
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () {
                                        ref
                                            .read(_usedProvider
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
                                    _resolveOfflinePath(pin, favorites);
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
                  aspectRatio: _isPicsart ? 1.0 : pin.aspectRatio,
                  child: _needsCheckerboard(pin)
                      ? CustomPaint(
                          painter: _StickerCheckerboardPainter(isDark: isDark),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: _buildPinImage(
                              pin,
                              offlinePath: offlinePath,
                              fit: BoxFit.contain,
                              isDark: isDark,
                            ),
                          ),
                        )
                      : _buildPinImage(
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
                _isPicsart
                    ? (s.isAr
                        ? 'مفيش ستيكرات في المفضلة لسه — أي ستيكر تضيفه للمفضلة هيتحفظ على الهاتف ويشتغل بدون إنترنت'
                        : 'No favorite stickers yet — any sticker you favorite is saved locally on your phone for offline use')
                    : _isPixabay
                        ? (s.isAr
                            ? 'مفيش عناصر في المفضلة لسه — أي عنصر تضيفه للمفضلة هيتحفظ على الهاتف ويشتغل بدون إنترنت'
                            : 'No favorite elements yet — any element you favorite is saved locally on your phone for offline use')
                        : (s.isAr
                            ? 'مفيش صور في المفضلة لسه — أي صورة تضيفها للمفضلة هتتحفظ على الهاتف وتشتغل بدون إنترنت'
                            : 'No favorites yet — any photo you favorite is saved locally on your phone for offline use'),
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
                _isPicsart
                    ? (s.isAr
                        ? 'مفيش ستيكرات مستخدمة لسه — أي ستيكر تضيفه لتصميمك أو تحفظه هيظهر هنا كسجل سريع'
                        : 'No used stickers yet — any sticker you add to a design or save appears here as quick history')
                    : _isPixabay
                        ? (s.isAr
                            ? 'مفيش عناصر مستخدمة لسه — أي عنصر تضيفه لتصميمك أو تحفظه هيظهر هنا كسجل سريع'
                            : 'No used elements yet — any element you add to a design or save appears here as quick history')
                        : (s.isAr
                            ? 'مفيش صور مستخدمة لسه — أي صورة تضيفها لتصميمك أو تحفظها هتظهر هنا كسجل سريع'
                            : 'No used photos yet — any photo you add to a design or save appears here as quick history'),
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
                _isPicsart
                    ? (s.isAr
                        ? 'تعذر الاتصال بـ Picsart، تأكد من الإنترنت وحاول مرة أخرى'
                        : 'Could not reach Picsart — check your connection and retry')
                    : _isPixabay
                        ? (s.isAr
                            ? 'تعذر تحميل العناصر حالياً، تأكد من الإنترنت وحاول مرة أخرى'
                            : 'Could not load elements right now — check your connection and retry')
                        : (s.isAr
                            ? 'تعذر الاتصال بـ Pinterest، تأكد من الإنترنت وحاول مرة أخرى'
                            : 'Could not reach Pinterest — check your connection and retry'),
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
                  _serviceResetSession();
                  if (_activeQuery.isNotEmpty) {
                    _runSearch(_activeQuery);
                  } else {
                    _loadSmartSuggestions();
                  }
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
          _isPicsart
              ? (s.isAr ? 'مفيش ستيكرات مشابهة متاحة' : 'No similar stickers found')
              : _isPixabay
                  ? (s.isAr ? 'مفيش عناصر مشابهة متاحة' : 'No similar elements found')
                  : (s.isAr ? 'مفيش صور مشابهة متاحة' : 'No similar photos found'),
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
              child: Icon(
                _isPicsart
                    ? Icons.auto_awesome_rounded
                    : _isPixabay
                        ? Icons.category_rounded
                        : Icons.image_search_rounded,
                size: 34,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _isPicsart
                  ? (s.isAr
                      ? 'ابحث عن ملايين ستيكرات Picsart الشفافة مباشرة'
                      : 'Search millions of transparent Picsart stickers right here')
                  : _isPixabay
                      ? (s.isAr
                          ? 'مفيش عناصر مطابقة للبحث في القسم ده'
                          : 'No matching elements in this tab')
                      : (s.isAr
                          ? 'ابحث عن ملايين الصور من Pinterest مباشرة'
                          : 'Search millions of Pinterest photos right here'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
                color: AppColors.textPrimary(isDark),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _isPicsart
                  ? (s.isAr
                      ? 'اكتب أي كلمة فوق أو اضغط على أي تصنيف لإضافة ملصقات PNG شفافة لتصميمك فورًا'
                      : 'Type any keyword above or tap a quick tag to drop transparent PNG stickers onto your canvas')
                  : _isPixabay
                      ? (s.isAr
                          ? 'جرب كلمة تانية أو بدّل بين الكل / رسومات / أيقونات / صور'
                          : 'Try another keyword or switch between All / Illustrations / Icons / Photos')
                      : (s.isAr
                          ? 'اكتب أي كلمة فوق أو اضغط على أي تصنيف لإضافة صور عالية الجودة لتصميمك فورًا'
                          : 'Type any keyword above or tap a quick tag to drop high-res photos straight onto your canvas'),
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

/// Subtle checkerboard pattern for transparent PNG stickers in Picsart search.
class _StickerCheckerboardPainter extends CustomPainter {
  final bool isDark;
  const _StickerCheckerboardPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final c1 = isDark ? const Color(0xFF232230) : const Color(0xFFF6F6FA);
    final c2 = isDark ? const Color(0xFF2D2B3D) : const Color(0xFFEAEAF2);
    final bgPaint = Paint()..color = c1;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final cellPaint = Paint()..color = c2;
    const double cell = 12;
    for (double y = 0; y < size.height; y += cell) {
      final row = (y / cell).floor();
      for (double x = 0; x < size.width; x += cell) {
        final col = (x / cell).floor();
        if ((row + col).isOdd) {
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), cellPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StickerCheckerboardPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
