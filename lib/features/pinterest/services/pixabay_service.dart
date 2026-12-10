import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../models/pinterest_pin.dart';

/// Native Dart Pixabay Elements Client (Photos, Illustrations, Vectors/Icons)
/// with automatic Arabic -> English translation, 24h in-memory caching,
/// random discovery feed on open, infinite pagination, similar items & offline Favorites.
class PixabayService {
  PixabayService._();

  static const String apiKey = '59085405-ca4046c8f9653ac2736497e78';
  static const String userAgent = 'WardaEditor/2.17 (Android; Flutter)';
  static const Duration _cacheTtl = Duration(hours: 24);
  static const int _perPage = 30;

  static final Random _rng = Random();

  static final Map<String, ({DateTime ts, PinterestSearchResult result})>
      _searchCache = {};
  static final Map<String, String> _translationCache = {};
  static final Set<HttpClient> _activeSearchClients = <HttpClient>{};

  /// Immediately aborts all in-flight search / translation / discovery HTTP requests
  /// when the user closes the Elements sheet so ZERO data is consumed after exit!
  static void cancelActiveRequests() {
    for (final c in _activeSearchClients.toList()) {
      try {
        c.close(force: true);
      } catch (_) {}
    }
    _activeSearchClients.clear();
  }

  /// Instant local dictionary for common Arabic design keywords (0ms fallback).
  static const Map<String, String> _quickArDict = {
    'ورود': 'flower',
    'ورد': 'flower',
    'وردة': 'rose flower',
    'زهرة': 'flower',
    'إطارات': 'frame border',
    'اطارات': 'frame border',
    'إطار': 'frame',
    'أيقونات': 'icon',
    'ايقونات': 'icon',
    'قلوب': 'heart',
    'قلب': 'heart',
    'نجوم': 'star',
    'نجمة': 'star',
    'زخارف': 'ornament floral',
    'زخرفة': 'ornament',
    'فراشات': 'butterfly',
    'فراشة': 'butterfly',
    'تاج': 'crown',
    'سهام': 'arrow',
    'سهم': 'arrow',
    'شعارات': 'logo emblem',
    'شعار': 'logo',
    'رمضان': 'ramadan lantern',
    'عيد': 'eid celebration',
    'عيد ميلاد': 'birthday cake balloon',
    'طبيعة': 'nature leaf',
    'أشجار': 'tree leaf',
    'خلفيات': 'abstract background',
    'خلفيات تصميم': 'abstract design background',
    'نيون': 'neon glow',
    'ذهبي': 'gold luxury',
    'قطة': 'cat',
    'قهوة': 'coffee',
    'أكل': 'food',
    'طعام': 'food',
    'رياضة': 'sport fitness',
    'سفر': 'travel',
    'موسيقى': 'music',
    'تخرج': 'graduation',
    'خصم': 'sale badge discount',
    'عروض': 'sale offer badge',
  };

  static void resetSession() {
    _searchCache.clear();
  }

  static bool containsArabic(String text) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  static bool _hasLatinLetters(String text) =>
      RegExp(r'[A-Za-z]').hasMatch(text);

  static Future<String?> _translateGoogle(String text) async {
    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': 'ar',
      'tl': 'en',
      'dt': 't',
      'q': text,
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    _activeSearchClients.add(client);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! List || decoded.isEmpty || decoded[0] is! List) {
        return null;
      }
      final buf = StringBuffer();
      for (final seg in decoded[0] as List) {
        if (seg is List && seg.isNotEmpty && seg[0] is String) {
          buf.write(seg[0] as String);
        }
      }
      final out = buf.toString().trim();
      return out.isNotEmpty ? out : null;
    } catch (_) {
      return null;
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  static Future<String?> _translateMyMemory(String text) async {
    final uri = Uri.https('api.mymemory.translated.net', '/get', {
      'q': text,
      'langpair': 'ar|en',
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    _activeSearchClients.add(client);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['responseStatus'] != 200) return null;
      final data = decoded['responseData'];
      if (data is Map<String, dynamic>) {
        final txt = (data['translatedText'] ?? '').toString().trim();
        return txt.isNotEmpty ? txt : null;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  /// Translates Arabic search queries into clean English for Pixabay.
  static Future<String?> translateToEnglish(String text) async {
    final key = text.trim().toLowerCase();
    if (key.isEmpty) return null;
    final quick = _quickArDict[key];
    if (quick != null) return quick;
    final cached = _translationCache[key];
    if (cached != null) return cached;

    for (final fn in [_translateGoogle, _translateMyMemory]) {
      final out = await fn(text);
      if (out != null && !containsArabic(out) && _hasLatinLetters(out)) {
        final cleaned = out
            .replaceAll(RegExp(r'[^\w\s-]'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (cleaned.isNotEmpty) {
          _translationCache[key] = cleaned;
          return cleaned;
        }
      }
    }
    return null;
  }

  /// Fetches randomized curated/popular elements immediately when opening the Elements tab.
  /// Supports infinite scrolling via [bookmark] (e.g. `'discover:3'`).
  static Future<PinterestSearchResult> discoverRandom({
    String imageType = 'all',
    String? bookmark,
  }) async {
    int page;
    bool shuffle;
    if (bookmark != null && bookmark.startsWith('discover:')) {
      page = int.tryParse(bookmark.substring('discover:'.length)) ?? 1;
      shuffle = false;
    } else {
      // Pick a fresh random starting page (1..7) so opening Elements always feels vibrant & varied!
      page = 1 + _rng.nextInt(7);
      shuffle = true;
    }

    final res = await _fetchPixabay(
      query: '',
      imageType: imageType,
      page: page,
      perPage: _perPage,
      shuffleResult: shuffle,
      bookmarkPrefix: 'discover:',
    );
    return res;
  }

  /// Searches Pixabay images/illustrations/vectors with automatic Arabic translation & pagination.
  static Future<PinterestSearchResult> search(
    String query, {
    String imageType = 'all',
    String? bookmark,
  }) async {
    final rawQ = query.trim();
    if (rawQ.isEmpty) {
      return discoverRandom(imageType: imageType, bookmark: bookmark);
    }

    int page = 1;
    if (bookmark != null) {
      final stripped = bookmark.startsWith('search:')
          ? bookmark.substring('search:'.length)
          : bookmark;
      page = int.tryParse(stripped) ?? 1;
    }

    String usedQ = rawQ;
    String? translated;
    if (containsArabic(rawQ)) {
      final tr = await translateToEnglish(rawQ);
      if (tr == null) {
        return const PinterestSearchResult(
          pins: [],
          error: 'Could not translate Arabic query — try another word or English',
        );
      }
      usedQ = tr;
      translated = tr;
    }

    return _fetchPixabay(
      query: usedQ,
      imageType: imageType,
      page: page,
      perPage: _perPage,
      translatedQuery: translated,
      bookmarkPrefix: 'search:',
    );
  }

  static Future<PinterestSearchResult> _fetchPixabay({
    required String query,
    required String imageType,
    required int page,
    required int perPage,
    String? translatedQuery,
    bool shuffleResult = false,
    String bookmarkPrefix = 'search:',
  }) async {
    final validType = const {'all', 'photo', 'illustration', 'vector'}
            .contains(imageType)
        ? imageType
        : 'all';

    final cacheKey = '$query|$validType|$page|$perPage';
    final cached = _searchCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.ts) < _cacheTtl) {
      final list = List<PinterestPin>.from(cached.result.pins);
      if (shuffleResult) list.shuffle(_rng);
      return PinterestSearchResult(
        pins: list,
        nextBookmark: cached.result.nextBookmark,
        translatedQuery: translatedQuery ?? cached.result.translatedQuery,
      );
    }

    final params = <String, String>{
      'key': apiKey,
      'q': query,
      'lang': 'en',
      'image_type': validType,
      'safesearch': 'true',
      'order': 'popular',
      'page': '$page',
      'per_page': '$perPage',
    };
    final uri = Uri.https('pixabay.com', '/api/', params);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    _activeSearchClients.add(client);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 22));
      final body = await resp.transform(utf8.decoder).join();

      if (resp.statusCode != 200) {
        return PinterestSearchResult(
          pins: const [],
          error: 'Pixabay HTTP ${resp.statusCode}',
          translatedQuery: translatedQuery,
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return const PinterestSearchResult(
          pins: [],
          error: 'Unexpected response from Pixabay',
        );
      }

      final rawHits = decoded['hits'] as List<dynamic>? ?? const [];
      final totalHits = (decoded['totalHits'] as num?)?.toInt() ?? 0;
      final pins = _parseHits(rawHits);

      final maxPages = totalHits > 0
          ? ((totalHits + perPage - 1) ~/ perPage).clamp(1, 16)
          : 1;
      String? nextBm;
      if (rawHits.isNotEmpty && page < maxPages) {
        nextBm = '$bookmarkPrefix${page + 1}';
      }

      final baseResult = PinterestSearchResult(
        pins: pins,
        nextBookmark: nextBm,
        translatedQuery: translatedQuery,
      );
      _searchCache[cacheKey] = (ts: DateTime.now(), result: baseResult);

      if (shuffleResult) {
        final shuffled = List<PinterestPin>.from(pins)..shuffle(_rng);
        return PinterestSearchResult(
          pins: shuffled,
          nextBookmark: nextBm,
          translatedQuery: translatedQuery,
        );
      }
      return baseResult;
    } catch (e) {
      return PinterestSearchResult(
        pins: const [],
        error: e.toString(),
        translatedQuery: translatedQuery,
      );
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  /// Fetches similar elements using the hit's Pixabay tags (or [backQuery]).
  static Future<List<PinterestPin>> getSimilarPins(
    PinterestPin pin, {
    String? backQuery,
    String imageType = 'all',
  }) async {
    try {
      final tags = pin.title
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty && t.length >= 2)
          .toList();
      final primary = tags.isNotEmpty
          ? tags.take(2).join(' ')
          : (backQuery?.trim() ?? '');
      if (primary.isEmpty) return const [];

      final res = await search(primary, imageType: imageType);
      final filtered = res.pins.where((p) => p.id != pin.id).toList();
      if (filtered.isNotEmpty) return filtered;

      if (tags.isNotEmpty) {
        final res2 = await search(tags.first, imageType: imageType);
        return res2.pins.where((p) => p.id != pin.id).toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  static List<PinterestPin> _parseHits(List<dynamic> rawHits) {
    final out = <PinterestPin>[];
    final seen = <String>{};

    for (final item in rawHits) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] ?? '').toString().trim();
      if (id.isEmpty || seen.contains(id)) continue;

      final preview = (item['previewURL'] ?? '').toString().trim();
      final web = (item['webformatURL'] ?? '').toString().trim();
      final large = (item['largeImageURL'] ?? '').toString().trim();

      final thumb = web.isNotEmpty ? web : (preview.isNotEmpty ? preview : large);
      final orig = large.isNotEmpty ? large : (web.isNotEmpty ? web : preview);
      if (orig.isEmpty || thumb.isEmpty) continue;

      double aspect = 1.0;
      final w = (item['webformatWidth'] as num?)?.toDouble() ??
          (item['imageWidth'] as num?)?.toDouble() ??
          0;
      final h = (item['webformatHeight'] as num?)?.toDouble() ??
          (item['imageHeight'] as num?)?.toDouble() ??
          0;
      if (w > 0 && h > 0) {
        aspect = (w / h).clamp(0.55, 1.85);
      }

      var tags = (item['tags'] ?? '').toString().trim();
      if (tags.length > 70) {
        tags = tags.substring(0, 70).trim();
      }

      seen.add(id);
      out.add(
        PinterestPin(
          id: id,
          thumbUrl: thumb,
          origUrl: orig,
          title: tags,
          aspectRatio: aspect,
        ),
      );
    }
    return out;
  }

  static String _safeId(String id) =>
      id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static bool isTransparentImage(PinterestPin pin) {
    final origPath =
        Uri.tryParse(pin.origUrl)?.path.toLowerCase() ?? pin.origUrl.toLowerCase();
    final thumbPath =
        Uri.tryParse(pin.thumbUrl)?.path.toLowerCase() ?? pin.thumbUrl.toLowerCase();
    return origPath.endsWith('.png') || thumbPath.endsWith('.png');
  }

  static Future<String?> _findExistingInDir(Directory dir, String safeId) async {
    if (!await dir.exists()) return null;
    for (final ext in const ['png', 'jpg', 'webp']) {
      final candidate = File('${dir.path}/px_$safeId.$ext');
      try {
        if (await candidate.exists() && await candidate.length() > 512) {
          return candidate.path;
        }
      } catch (_) {}
    }
    return null;
  }

  static String _extForUrl(String url, {String? contentType}) {
    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('png')) return 'png';
    if (ct.contains('webp')) return 'webp';
    if (ct.contains('jpeg') || ct.contains('jpg')) return 'jpg';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (path.endsWith('.png')) return 'png';
    if (path.endsWith('.webp')) return 'webp';
    return 'jpg';
  }

  static Future<String> _downloadToDirectory(
    PinterestPin pin,
    Directory dir,
  ) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final safeId = _safeId(pin.id);
    final existing = await _findExistingInDir(dir, safeId);
    if (existing != null) return existing;

    final urlsToTry = <String>{pin.origUrl, pin.thumbUrl}
        .where((u) => u.isNotEmpty)
        .toList();
    Exception? lastErr;

    for (final url in urlsToTry) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader, userAgent);
        final resp = await req.close().timeout(const Duration(seconds: 28));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          lastErr = Exception('HTTP ${resp.statusCode}');
          continue;
        }
        final ext = _extForUrl(
          url,
          contentType: resp.headers.contentType?.mimeType,
        );
        final finalFile = File('${dir.path}/px_$safeId.$ext');
        final tmpFile = File('${dir.path}/px_$safeId.$ext.tmp');
        final sink = tmpFile.openWrite();
        await resp.pipe(sink);
        await sink.close();
        if (await tmpFile.length() > 512) {
          if (await finalFile.exists()) await finalFile.delete();
          await tmpFile.rename(finalFile.path);
          return finalFile.path;
        } else {
          if (await tmpFile.exists()) await tmpFile.delete();
        }
      } catch (e) {
        lastErr = Exception('$e');
      } finally {
        client.close(force: true);
      }
    }
    throw lastErr ?? Exception('Failed to download Pixabay element');
  }

  /// Permanently caches a Favorite Pixabay element offline in `warda_pixabay_favorites/`.
  static Future<String> downloadFavoriteOffline(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_pixabay_favorites');
    if (!await favDir.exists()) {
      await favDir.create(recursive: true);
    }

    final safeId = _safeId(pin.id);
    final alreadyFav = await _findExistingInDir(favDir, safeId);
    if (alreadyFav != null) return alreadyFav;

    final designDir = Directory('${docs.path}/warda_pixabay');
    final existingSource = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(designDir, safeId);
    if (existingSource != null) {
      final srcFile = File(existingSource);
      if (await srcFile.exists() && await srcFile.length() > 512) {
        final dot = existingSource.lastIndexOf('.');
        final ext = (dot > 0 && dot < existingSource.length - 1)
            ? existingSource.substring(dot + 1)
            : 'png';
        final target = File('${favDir.path}/px_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    return _downloadToDirectory(pin, favDir);
  }

  static Future<void> deleteFavoriteOfflineFile(String? localPath) async {
    if (localPath == null || localPath.isEmpty) return;
    if (!localPath.contains('warda_pixabay_favorites')) return;
    try {
      final f = File(localPath);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Downloads element to `warda_pixabay/` for inserting into a design canvas.
  static Future<String> downloadPinToLocalFile(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final designDir = Directory('${docs.path}/warda_pixabay');
    if (!await designDir.exists()) {
      await designDir.create(recursive: true);
    }

    final safeId = _safeId(pin.id);
    final existingDesign = await _findExistingInDir(designDir, safeId);
    if (existingDesign != null) return existingDesign;

    final favDir = Directory('${docs.path}/warda_pixabay_favorites');
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final srcFile = File(offlineSrc);
      if (await srcFile.exists() && await srcFile.length() > 512) {
        final dot = offlineSrc.lastIndexOf('.');
        final ext = (dot > 0 && dot < offlineSrc.length - 1)
            ? offlineSrc.substring(dot + 1)
            : 'png';
        final target = File('${designDir.path}/px_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    return _downloadToDirectory(pin, designDir);
  }

  /// Temporary download for one-off gallery save (deleted immediately after).
  static Future<String> downloadPinToTempFile(PinterestPin pin) async {
    final tmpRoot = await getTemporaryDirectory();
    final tmpDir = Directory('${tmpRoot.path}/warda_pixabay_tmp');
    if (!await tmpDir.exists()) {
      await tmpDir.create(recursive: true);
    }
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_pixabay_favorites');
    final safeId = _safeId(pin.id);
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final dot = offlineSrc.lastIndexOf('.');
      final ext = (dot > 0 && dot < offlineSrc.length - 1)
          ? offlineSrc.substring(dot + 1)
          : 'png';
      final target = File('${tmpDir.path}/px_$safeId.$ext');
      await File(offlineSrc).copy(target.path);
      return target.path;
    }
    return _downloadToDirectory(pin, tmpDir);
  }

  static Future<void> deleteTempFile(String? path) async {
    if (path == null || !path.contains('warda_pixabay_tmp')) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Startup cleanup of old Pixabay files not referenced by any saved design.
  static Future<void> cleanupUnusedDesignFiles(String referencedText) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final designDir = Directory('${docs.path}/warda_pixabay');
      if (!await designDir.exists()) return;
      final sw = Stopwatch()..start();
      await for (final entity in designDir.list(followLinks: false)) {
        if (sw.elapsed > const Duration(seconds: 4)) break;
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (name.isEmpty || referencedText.contains(name)) continue;
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
