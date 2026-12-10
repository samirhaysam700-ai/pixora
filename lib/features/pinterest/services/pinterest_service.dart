import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/pinterest_pin.dart';

/// Native Dart Pinterest Search, Pagination, Related Pins & Downloader Client.
/// Uses a real cookie-jar HttpClient session matching browser CSRF & headers directly
/// inside the app — zero external backend or localhost server required!
class PinterestService {
  PinterestService._();

  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';

  static final Map<String, String> _cookies = <String, String>{};
  static String? _csrfToken;
  static DateTime? _sessionAt;
  static final Set<HttpClient> _activeSearchClients = <HttpClient>{};

  /// Immediately aborts all in-flight search / discovery / similar HTTP requests
  /// when the user closes the Pinterest sheet so ZERO data is consumed after exit!
  static void cancelActiveRequests() {
    for (final c in _activeSearchClients.toList()) {
      try {
        c.close(force: true);
      } catch (_) {}
    }
    _activeSearchClients.clear();
  }

  static String _cookieHeader() =>
      _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static void _captureCookies(HttpClientResponse response) {
    for (final c in response.cookies) {
      if (c.name.isNotEmpty) {
        _cookies[c.name] = c.value;
        if (c.name == 'csrftoken' && c.value.isNotEmpty) {
          _csrfToken = c.value;
        }
      }
    }
  }

  static void resetSession() {
    _cookies.clear();
    _csrfToken = null;
    _sessionAt = null;
  }

  static Future<void> _ensureSession({bool forceRefresh = false}) async {
    final expired = _sessionAt == null ||
        DateTime.now().difference(_sessionAt!).inMinutes > 20;
    if (!forceRefresh && !expired && _csrfToken != null && _cookies.isNotEmpty) {
      return;
    }

    resetSession();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _activeSearchClients.add(client);
    try {
      Uri currentUri = Uri.parse('https://www.pinterest.com/');
      for (int hop = 0; hop < 5; hop++) {
        final req = await client.getUrl(currentUri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, userAgent);
        req.headers.set(HttpHeaders.acceptLanguageHeader, 'ar-EG,ar;q=0.9,en;q=0.8');
        if (_cookies.isNotEmpty) {
          req.headers.set(HttpHeaders.cookieHeader, _cookieHeader());
        }
        final resp = await req.close().timeout(const Duration(seconds: 25));
        _captureCookies(resp);
        await resp.drain<void>();

        if (resp.isRedirect) {
          final loc = resp.headers.value(HttpHeaders.locationHeader);
          if (loc != null && loc.isNotEmpty) {
            currentUri = currentUri.resolve(loc);
            continue;
          }
        }
        break;
      }
      _sessionAt = DateTime.now();
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>?> _postResource({
    required String endpointUrl,
    required String sourceUrl,
    required String pwsHandler,
    required Map<String, dynamic> options,
    required String referer,
    bool retried = false,
  }) async {
    await _ensureSession(forceRefresh: retried);
    final csrf = _csrfToken ?? '';

    final formBody = Uri(
      queryParameters: {
        'source_url': sourceUrl,
        'data': jsonEncode({'options': options, 'context': <String, dynamic>{}}),
      },
    ).query;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _activeSearchClients.add(client);
    try {
      final req = await client.postUrl(Uri.parse(endpointUrl));
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      req.headers.set(HttpHeaders.acceptLanguageHeader, 'ar-EG,ar;q=0.9,en;q=0.8');
      req.headers.set(
        HttpHeaders.acceptHeader,
        'application/json, text/javascript, */*, q=0.01',
      );
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/x-www-form-urlencoded; charset=UTF-8',
      );
      if (csrf.isNotEmpty) {
        req.headers.set('X-CSRFToken', csrf);
      }
      req.headers.set('X-Requested-With', 'XMLHttpRequest');
      req.headers.set('X-Pinterest-AppState', 'active');
      req.headers.set('X-Pinterest-Source-Url', sourceUrl);
      req.headers.set('X-Pinterest-PWS-Handler', pwsHandler);
      req.headers.set('Origin', 'https://www.pinterest.com');
      req.headers.set(HttpHeaders.refererHeader, referer);
      if (_cookies.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, _cookieHeader());
      }

      final bytes = utf8.encode(formBody);
      req.headers.contentLength = bytes.length;
      req.add(bytes);

      final resp = await req.close().timeout(const Duration(seconds: 28));
      _captureCookies(resp);
      final bodyStr = await utf8.decodeStream(resp);

      if ((resp.statusCode == 403 || resp.statusCode == 401) && !retried) {
        return _postResource(
          endpointUrl: endpointUrl,
          sourceUrl: sourceUrl,
          pwsHandler: pwsHandler,
          options: options,
          referer: referer,
          retried: true,
        );
      }
      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(bodyStr);
      if (decoded is Map<String, dynamic>) {
        return decoded['resource_response'] as Map<String, dynamic>?;
      }
      return null;
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  /// Searches Pinterest pins with full bookmark pagination.
  static Future<PinterestSearchResult> search(
    String query, {
    String? bookmark,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      return const PinterestSearchResult(pins: []);
    }
    try {
      final encoded = Uri.encodeComponent(q);
      final sourceUrl = '/search/pins/?q=$encoded&rs=typed';
      final resp = await _postResource(
        endpointUrl:
            'https://www.pinterest.com/resource/BaseSearchResource/get/',
        sourceUrl: sourceUrl,
        pwsHandler: 'www/search/[scope].js',
        referer: 'https://www.pinterest.com$sourceUrl',
        options: {
          'query': q,
          'scope': 'pins',
          'bookmarks': bookmark != null && bookmark.isNotEmpty ? [bookmark] : <String>[],
          'rs': 'typed',
        },
      );

      if (resp == null) {
        return const PinterestSearchResult(
          pins: [],
          error: 'Could not reach Pinterest right now',
        );
      }

      final data = resp['data'];
      final rawList = data is Map<String, dynamic>
          ? (data['results'] as List<dynamic>? ?? const [])
          : const <dynamic>[];
      final pins = _parsePins(rawList);

      String? bm = resp['bookmark'] as String?;
      if (bm == '-end-' || (bm != null && bm.isEmpty)) {
        bm = null;
      }

      return PinterestSearchResult(pins: pins, nextBookmark: bm);
    } catch (e) {
      return PinterestSearchResult(pins: const [], error: e.toString());
    }
  }

  /// Fetches visually related/similar pins (with automatic cleaned-title fallback!).
  static Future<List<PinterestPin>> getSimilarPins(
    PinterestPin pin, {
    String? backQuery,
  }) async {
    try {
      if (RegExp(r'^\d+$').hasMatch(pin.id)) {
        final sourceUrl = '/pin/${pin.id}/';
        final resp = await _postResource(
          endpointUrl:
              'https://www.pinterest.com/resource/RelatedModulesResource/get/',
          sourceUrl: sourceUrl,
          pwsHandler: 'www/pin/[id].js',
          referer: 'https://www.pinterest.com$sourceUrl',
          options: {
            'pin_id': pin.id,
            'page_size': 25,
            'field_set_key': 'grid_item',
            'prepend': false,
            'source': 'search',
            'top_level_source': 'search',
            'top_level_source_depth': 1,
          },
        );
        if (resp != null) {
          final data = resp['data'];
          List<dynamic> rawList = const [];
          if (data is Map<String, dynamic>) {
            rawList = (data['results'] as List<dynamic>?) ??
                (data['pins'] as List<dynamic>?) ??
                const [];
          } else if (data is List<dynamic>) {
            rawList = data;
          }
          final related = _parsePins(rawList);
          if (related.isNotEmpty) return related;
        }
      }

      // Fallback: clean title (first 6 words) or backQuery
      final cleaned = cleanTitleForSearch(pin.title);
      final fallbackQuery = cleaned ?? (backQuery?.trim() ?? '');
      if (fallbackQuery.isNotEmpty) {
        final res = await search(fallbackQuery);
        return res.pins.where((p) => p.id != pin.id).toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  static String? cleanTitleForSearch(String rawTitle) {
    final t = rawTitle.trim();
    if (t.isEmpty || t == '(بدون عنوان)') return null;
    var clean = t.replaceAll(RegExp(r'[|·•—–_/\\]'), ' ');
    clean = clean.replaceAll(RegExp(r'[^\w\s\u0600-\u06FF]'), '');
    final words = clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return null;
    return words.take(6).join(' ');
  }

  static List<PinterestPin> _parsePins(List<dynamic> rawList) {
    final out = <PinterestPin>[];
    final seen = <String>{};

    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] ?? '').toString().trim();
      if (id.isEmpty || seen.contains(id)) continue;

      final images = item['images'];
      if (images is! Map<String, dynamic>) continue;

      String? pickUrl(List<String> keys) {
        for (final k in keys) {
          final entry = images[k];
          if (entry is Map<String, dynamic>) {
            final u = (entry['url'] ?? '').toString().trim();
            if (u.isNotEmpty) return u;
          }
        }
        return null;
      }

      final thumb = pickUrl(const ['474x', '236x', '564x', 'orig']);
      final orig = pickUrl(const ['orig', '736x', '564x', '474x']);
      if (thumb == null || orig == null) continue;

      double aspect = 0.75;
      for (final k in const ['474x', '236x', 'orig']) {
        final entry = images[k];
        if (entry is Map<String, dynamic>) {
          final w = (entry['width'] as num?)?.toDouble() ?? 0;
          final h = (entry['height'] as num?)?.toDouble() ?? 0;
          if (w > 0 && h > 0) {
            aspect = (w / h).clamp(0.40, 2.2);
            break;
          }
        }
      }

      String title = (item['grid_title'] ?? item['title'] ?? '').toString().trim();
      if (title.isEmpty) {
        final desc = (item['description'] ?? '').toString().trim();
        title = desc.length > 70 ? desc.substring(0, 70) : desc;
      }
      if (title.isEmpty) title = '';

      seen.add(id);
      out.add(
        PinterestPin(
          id: id,
          thumbUrl: thumb,
          origUrl: orig,
          title: title,
          aspectRatio: aspect,
        ),
      );
    }
    return out;
  }

  static String _safePinId(String pinId) =>
      pinId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static Future<String?> _findExistingInDir(Directory dir, String safeId) async {
    if (!await dir.exists()) return null;
    for (final ext in const ['png', 'jpg', 'webp']) {
      final candidate = File('${dir.path}/pin_$safeId.$ext');
      try {
        if (await candidate.exists() && await candidate.length() > 1024) {
          return candidate.path;
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<String> _downloadToDirectory(
    PinterestPin pin,
    Directory dir,
  ) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final safeId = _safePinId(pin.id);
    final existing = await _findExistingInDir(dir, safeId);
    if (existing != null) return existing;

    final urlsToTry = <String>[pin.origUrl, pin.thumbUrl];
    Exception? lastErr;

    for (final url in urlsToTry) {
      if (url.isEmpty) continue;
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader, userAgent);
        final resp = await req.close().timeout(const Duration(seconds: 28));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          lastErr = Exception('HTTP ${resp.statusCode}');
          continue;
        }
        final lower = url.toLowerCase();
        final ext = lower.contains('.png')
            ? 'png'
            : lower.contains('.webp')
                ? 'webp'
                : 'jpg';
        final finalFile = File('${dir.path}/pin_$safeId.$ext');
        final tmpFile = File('${dir.path}/pin_$safeId.$ext.tmp');
        final sink = tmpFile.openWrite();
        await resp.pipe(sink);
        await sink.close();
        if (await tmpFile.length() > 1024) {
          if (await finalFile.exists()) {
            await finalFile.delete();
          }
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
    throw lastErr ?? Exception('Failed to download image');
  }

  /// Downloads & permanently stores a Favorite pin in `warda_pinterest_favorites/`
  /// on device storage so it opens, previews, and inserts into designs 100% OFFLINE!
  static Future<String> downloadFavoriteOffline(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_pinterest_favorites');
    if (!await favDir.exists()) {
      await favDir.create(recursive: true);
    }

    final safeId = _safePinId(pin.id);

    // 1. Already cached in favorites folder? Return immediately (0 network!).
    final alreadyFav = await _findExistingInDir(favDir, safeId);
    if (alreadyFav != null) return alreadyFav;

    // 2. Already downloaded in pin.localPath or warda_pinterest? Copy instantly offline!
    final designDir = Directory('${docs.path}/warda_pinterest');
    final existingSource = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(designDir, safeId);
    if (existingSource != null) {
      final srcFile = File(existingSource);
      if (await srcFile.exists() && await srcFile.length() > 1024) {
        final dot = existingSource.lastIndexOf('.');
        final ext = (dot > 0 && dot < existingSource.length - 1)
            ? existingSource.substring(dot + 1)
            : 'jpg';
        final target = File('${favDir.path}/pin_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    // 3. Download high-res image permanently to offline favorites folder.
    return _downloadToDirectory(pin, favDir);
  }

  /// Safely deletes a favorite's cached offline file when the user unfavorites it.
  /// Never touches `warda_pinterest/` so existing saved design projects stay intact!
  static Future<void> deleteFavoriteOfflineFile(String? localPath) async {
    if (localPath == null || localPath.isEmpty) return;
    if (!localPath.contains('warda_pinterest_favorites')) return;
    try {
      final f = File(localPath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// Returns a guaranteed local file inside `warda_pinterest/` for inserting into
  /// a design canvas or saving to gallery. Works 100% OFFLINE if already cached
  /// in Favorites or Used history — zero internet needed!
  static Future<String> downloadPinToLocalFile(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final designDir = Directory('${docs.path}/warda_pinterest');
    if (!await designDir.exists()) {
      await designDir.create(recursive: true);
    }

    final safeId = _safePinId(pin.id);

    // 1. Already in warda_pinterest/? Instant return (offline!).
    final existingDesign = await _findExistingInDir(designDir, safeId);
    if (existingDesign != null) return existingDesign;

    // 2. Cached in pin.localPath or warda_pinterest_favorites/? Copy to warda_pinterest/
    //    so unfavoriting later can NEVER break any design project! (100% offline!)
    final favDir = Directory('${docs.path}/warda_pinterest_favorites');
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final srcFile = File(offlineSrc);
      if (await srcFile.exists() && await srcFile.length() > 1024) {
        final dot = offlineSrc.lastIndexOf('.');
        final ext = (dot > 0 && dot < offlineSrc.length - 1)
            ? offlineSrc.substring(dot + 1)
            : 'jpg';
        final target = File('${designDir.path}/pin_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    // 3. Otherwise download fresh from Pinterest.
    return _downloadToDirectory(pin, designDir);
  }

  /// Downloads a pin to the temporary cache only (for one-off gallery saves).
  /// Uses the Favorites offline copy when available. Caller deletes it afterwards.
  static Future<String> downloadPinToTempFile(PinterestPin pin) async {
    final tmpRoot = await getTemporaryDirectory();
    final tmpDir = Directory('${tmpRoot.path}/warda_pin_tmp');
    if (!await tmpDir.exists()) {
      await tmpDir.create(recursive: true);
    }
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_pinterest_favorites');
    final safeId = _safePinId(pin.id);
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final dot = offlineSrc.lastIndexOf('.');
      final ext = (dot > 0 && dot < offlineSrc.length - 1)
          ? offlineSrc.substring(dot + 1)
          : 'jpg';
      final target = File('${tmpDir.path}/pin_$safeId.$ext');
      await File(offlineSrc).copy(target.path);
      return target.path;
    }
    return _downloadToDirectory(pin, tmpDir);
  }

  static Future<void> deleteTempFile(String? path) async {
    if (path == null || !path.contains('warda_pin_tmp')) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Startup cleanup: removes Pinterest images in `warda_pinterest/` that no saved
  /// design references anymore (e.g. old "Used" copies). Favorites live in their own
  /// folder and are never touched. [referencedText] = all saved project JSON text.
  static Future<void> cleanupUnusedDesignFiles(String referencedText) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final designDir = Directory('${docs.path}/warda_pinterest');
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
