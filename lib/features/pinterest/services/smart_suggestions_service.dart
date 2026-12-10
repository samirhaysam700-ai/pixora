import 'dart:math';

import '../models/pinterest_pin.dart';
import '../providers/pinterest_favorites_provider.dart';

/// Result of picking a smart suggestion query for Pinterest, Picsart, or Pixabay Elements.
class SmartSuggestionPick {
  /// The actual search query sent to the service (empty means Pixabay general popular discovery).
  final String query;

  /// Friendly display label shown in the subtle "Recommended for you" banner.
  final String displayTopic;

  /// True when derived from the user's own searches, favorites, or used items.
  final bool isPersonalized;

  const SmartSuggestionPick({
    required this.query,
    required this.displayTopic,
    required this.isPersonalized,
  });
}

/// 100% On-Device Smart Suggestions Engine (zero tracking, zero background network!).
/// Learns from the user's own search history, Favorites, and Used items across
/// Pinterest, Picsart, and Elements to surface relevant, fresh suggestions
/// every time the user opens one of those tools.
class SmartSuggestionsService {
  SmartSuggestionsService._();

  static final Random _rng = Random();

  static const Set<String> _stopWords = {
    'the',
    'and',
    'for',
    'with',
    'from',
    'this',
    'that',
    'your',
    'free',
    'png',
    'jpg',
    'jpeg',
    'webp',
    'transparent',
    'sticker',
    'stickers',
    'image',
    'photo',
    'photos',
    'picture',
    'background',
    'design',
    'art',
    'clipart',
    'vector',
    'illustration',
    'generated',
    'ai',
    'freetoedit',
    'remix',
    'من',
    'في',
    'على',
    'عن',
    'مع',
    'إلى',
    'الى',
    'بدون',
    'عنوان',
    'صورة',
    'صور',
    'تصميم',
  };

  static const List<String> _pinterestCuratedAr = [
    'خلفيات تصميم',
    'ورود',
    'بوستر احترافي',
    'تصوير منتجات',
    'خط عربي',
    'ديكور مودرن',
    'شعارات',
    'أزياء',
    'طبيعة هادئة',
    'قهوة',
  ];

  static const List<String> _pinterestCuratedEn = [
    'aesthetic poster design',
    'floral aesthetic',
    'minimalist background',
    'product photography',
    'graphic design inspiration',
    'modern typography',
    'pastel wallpaper',
    'luxury packaging',
  ];

  static const List<String> _picsartCuratedAr = [
    'ورود',
    'إطارات ذهبية',
    'قلوب',
    'فراشات',
    'نجوم لامعة',
    'زخارف',
    'نيون',
    'تاج',
  ];

  static const List<String> _picsartCuratedEn = [
    'flower',
    'gold frame',
    'sparkle',
    'butterfly',
    'heart',
    'neon glow',
    'ribbon',
    'watercolor floral',
    'crown',
    'leaf',
  ];

  /// Picks a smart suggestion topic tailored to the user's real history & taste.
  /// Pass [excludeQuery] on Shuffle so the user always gets a fresh different topic!
  static SmartSuggestionPick pickFor({
    required MediaSearchSource source,
    required bool isArabicUi,
    required List<String> ownSearchHistory,
    required List<PinterestPin> ownFavorites,
    required List<PinterestPin> ownUsed,
    List<String> otherSearchHistory = const [],
    List<PinterestPin> otherFavorites = const [],
    String? excludeQuery,
  }) {
    final scores = <String, ({int score, String label})>{};

    void addCandidate(String raw, int weight) {
      final cleaned = _cleanPhrase(raw);
      if (cleaned == null) return;
      final key = cleaned.toLowerCase();
      final prev = scores[key];
      scores[key] = (
        score: (prev?.score ?? 0) + weight,
        label: prev?.label ?? cleaned,
      );
    }

    // 1. Own search history (strongest direct intent; newest queries weigh more!)
    for (int i = 0; i < ownSearchHistory.length && i < 15; i++) {
      final recencyBonus = i < 4 ? 5 : 3;
      addCandidate(ownSearchHistory[i], recencyBonus);
    }

    // 2. Own Favorites (strong signal of what the user actually loves!)
    for (int i = 0; i < ownFavorites.length && i < 20; i++) {
      final kw = _extractKeywordFromTitle(ownFavorites[i].title);
      if (kw != null) addCandidate(kw, 4);
    }

    // 3. Own Used history (what the user actively inserts into designs!)
    for (int i = 0; i < ownUsed.length && i < 20; i++) {
      final kw = _extractKeywordFromTitle(ownUsed[i].title);
      if (kw != null) addCandidate(kw, 2);
    }

    // 4. Gentle cross-source taste signal (e.g. searching "رمضان" in Pinterest
    //    helps Picsart & Elements suggest relevant Ramadan stickers/elements too!)
    for (int i = 0; i < otherSearchHistory.length && i < 8; i++) {
      addCandidate(otherSearchHistory[i], 2);
    }
    for (int i = 0; i < otherFavorites.length && i < 10; i++) {
      final kw = _extractKeywordFromTitle(otherFavorites[i].title);
      if (kw != null) addCandidate(kw, 1);
    }

    final excludedLower = excludeQuery?.trim().toLowerCase();
    final ranked = scores.entries
        .where((e) => e.key != excludedLower)
        .toList()
      ..sort((a, b) => b.value.score.compareTo(a.value.score));

    // If user has built up interests: 80% personalized weighted pick, 20% fresh curated discovery
    // (100% personalized when there are >= 3 distinct interests and random roll passes)
    final usePersonalized = ranked.isNotEmpty &&
        (ranked.length == 1
            ? _rng.nextDouble() < 0.72
            : _rng.nextDouble() < 0.85);

    if (usePersonalized) {
      final topPool = ranked.take(8).toList();
      final totalWeight =
          topPool.fold<int>(0, (sum, item) => sum + item.value.score);
      int roll = _rng.nextInt(max(1, totalWeight));
      var chosen = topPool.first;
      for (final item in topPool) {
        roll -= item.value.score;
        if (roll < 0) {
          chosen = item;
          break;
        }
      }
      return SmartSuggestionPick(
        query: chosen.value.label,
        displayTopic: chosen.value.label,
        isPersonalized: true,
      );
    }

    // Curated fresh fallback (or Pixabay general popular random discovery)
    if (source == MediaSearchSource.pixabay) {
      return const SmartSuggestionPick(
        query: '',
        displayTopic: '',
        isPersonalized: false,
      );
    }

    final curated = source == MediaSearchSource.picsart
        ? (isArabicUi ? _picsartCuratedAr : _picsartCuratedEn)
        : (isArabicUi ? _pinterestCuratedAr : _pinterestCuratedEn);
    final options = curated
        .where((q) => q.toLowerCase() != excludedLower)
        .toList();
    final pick = options.isNotEmpty
        ? options[_rng.nextInt(options.length)]
        : curated.first;

    return SmartSuggestionPick(
      query: pick,
      displayTopic: pick,
      isPersonalized: false,
    );
  }

  static String? _cleanPhrase(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t == '(بدون عنوان)') return null;
    var clean = t.replaceAll(RegExp(r'[#|·•—–_/\\,]'), ' ');
    clean = clean.replaceAll(RegExp(r'[^\w\s\u0600-\u06FF]'), ' ');
    final words = clean
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2 && !_stopWords.contains(w.toLowerCase()))
        .toList();
    if (words.isEmpty) return null;
    return words.take(3).join(' ');
  }

  static String? _extractKeywordFromTitle(String title) {
    final t = title.trim();
    if (t.isEmpty || t == '(بدون عنوان)') return null;
    // Pixabay uses comma-separated tags; Picsart often uses hashtags; Pinterest uses titles.
    final parts = t
        .replaceAll(RegExp(r'[#|·•—–_/\\]'), ' ')
        .split(RegExp(r'[,،\s]+'))
        .map((w) => w.replaceAll(RegExp(r'[^\w\u0600-\u06FF]'), '').trim())
        .where((w) =>
            w.length >= 3 &&
            !RegExp(r'^\d+$').hasMatch(w) &&
            !_stopWords.contains(w.toLowerCase()))
        .toList();
    if (parts.isEmpty) return null;
    return parts.take(2).join(' ');
  }
}
