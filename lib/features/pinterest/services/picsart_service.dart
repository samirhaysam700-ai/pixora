import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/pinterest_pin.dart';

/// Native Dart Picsart Stickers Search, Pagination, Similar Stickers & Downloader Client.
/// Runs 100% natively inside the app — zero external server or localhost required!
class PicsartService {
  PicsartService._();

  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 17; 2602BRT18C Build/CP2A.260605.016) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/150.0.7871.181 Mobile Safari/537.36';

  static const String _deviceId =
      'a.c.mxgpjhab.d26a2219-a0b5-4423-a552-d65bcc5f1e82';

  static final Map<String, String> _cookies = <String, String>{};
  static DateTime? _sessionAt;
  static final Set<HttpClient> _activeSearchClients = <HttpClient>{};

  /// Immediately aborts all in-flight search / discovery / similar HTTP requests
  /// when the user closes the Picsart sheet so ZERO data is consumed after exit!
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
      }
    }
  }

  static void resetSession() {
    _cookies.clear();
    _sessionAt = null;
  }

  static void _applyCommonHeaders(HttpClientRequest req, {String? referer}) {
    req.headers.set(HttpHeaders.userAgentHeader, userAgent);
    req.headers.set(HttpHeaders.acceptLanguageHeader, 'ar-EG,ar;q=0.9,en;q=0.8');
    req.headers.set('language-code', 'ar');
    req.headers.set('country-code', 'EG');
    req.headers.set('market', 'website');
    req.headers.set('platform', 'website');
    req.headers.set('platform-version', 'v18');
    req.headers.set('deviceid', _deviceId);
    req.headers.set('x-touchpoint', 'com.picsart.social.search');
    req.headers.set('x-touchpoint-referrer', 'create-and-home');
    req.headers.set('origin', 'https://picsart.com');
    req.headers.set('referer', referer ?? 'https://picsart.com/');
    if (_cookies.isNotEmpty) {
      req.headers.set(HttpHeaders.cookieHeader, _cookieHeader());
    }
  }

  static Future<void> _ensureSession({bool forceRefresh = false}) async {
    final expired = _sessionAt == null ||
        DateTime.now().difference(_sessionAt!).inMinutes > 25;
    if (!forceRefresh && !expired) return;

    if (forceRefresh) {
      resetSession();
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    _activeSearchClients.add(client);
    try {
      final req = await client.getUrl(Uri.parse('https://picsart.com/'));
      _applyCommonHeaders(req);
      final resp = await req.close().timeout(const Duration(seconds: 15));
      _captureCookies(resp);
      await resp.drain<void>();
    } catch (_) {
      // API works even if homepage warmup fails; proceed gracefully.
    } finally {
      _sessionAt = DateTime.now();
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  /// Searches Picsart stickers (or HD photo/background images when [backgroundsOnly] is true).
  /// Uses Picsart's `metadata.next_page` cursor as [bookmark] so infinite scrolling always
  /// fetches genuinely new pages without duplicates.
  static Future<PinterestSearchResult> search(
    String query, {
    String? bookmark,
    int limit = 60,
    bool backgroundsOnly = false,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      return const PinterestSearchResult(pins: []);
    }

    await _ensureSession();

    final endpointPath =
        backgroundsOnly ? '/web-search/image' : '/web-search/sticker';
    final Uri uri = (bookmark != null && bookmark.startsWith('https://'))
        ? Uri.parse(bookmark)
        : Uri.https(
            'api.picsart.com',
            endpointPath,
            <String, String>{
              'q': q,
              'limit': '$limit',
              'offset': '0',
              'premium_formula_name': 'hs_seq_default',
            },
          );

    final encodedQ = Uri.encodeComponent(q);
    final category = backgroundsOnly ? 'images' : 'stickers';
    final referer =
        'https://picsart.com/search?category=$category&keyword=$encodedQ';

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 18);
    _activeSearchClients.add(client);
    try {
      final req = await client.getUrl(uri);
      _applyCommonHeaders(req, referer: referer);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 28));
      _captureCookies(resp);
      final body = await resp.transform(utf8.decoder).join();

      if (resp.statusCode != 200) {
        return PinterestSearchResult(
          pins: const [],
          error: 'Picsart HTTP ${resp.statusCode}',
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return const PinterestSearchResult(
          pins: [],
          error: 'Unexpected response from Picsart',
        );
      }

      final responseMap = decoded['response'];
      final rawItems = responseMap is Map<String, dynamic>
          ? (responseMap['items'] as List<dynamic>? ?? const [])
          : const <dynamic>[];

      final pins = _parseStickers(rawItems);

      String? nextPage;
      final meta = decoded['metadata'];
      if (meta is Map<String, dynamic>) {
        final np = (meta['next_page'] ?? '').toString().trim();
        if (np.startsWith('https://') && rawItems.isNotEmpty) {
          nextPage = np;
        }
      }

      return PinterestSearchResult(pins: pins, nextBookmark: nextPage);
    } catch (e) {
      return PinterestSearchResult(pins: const [], error: e.toString());
    } finally {
      _activeSearchClients.remove(client);
      client.close(force: true);
    }
  }

  /// Fetches similar items based on the item's title (cleaned) or [backQuery].
  static Future<List<PinterestPin>> getSimilarPins(
    PinterestPin pin, {
    String? backQuery,
    bool backgroundsOnly = false,
  }) async {
    try {
      final cleaned = cleanTitleForSearch(pin.title);
      final primaryQuery = cleaned ?? (backQuery?.trim() ?? '');
      if (primaryQuery.isEmpty) return const [];

      final res = await search(
        primaryQuery,
        limit: 60,
        backgroundsOnly: backgroundsOnly,
      );
      final filtered = res.pins.where((p) => p.id != pin.id).toList();
      if (filtered.isNotEmpty) return filtered;

      final fallback = backQuery?.trim() ?? '';
      if (fallback.isNotEmpty && fallback != primaryQuery) {
        final res2 = await search(
          fallback,
          limit: 60,
          backgroundsOnly: backgroundsOnly,
        );
        return res2.pins.where((p) => p.id != pin.id).toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  static String? cleanTitleForSearch(String rawTitle) {
    final t = rawTitle.trim();
    if (t.isEmpty || t == '(بدون عنوان)') return null;
    var clean = t.replaceAll(RegExp(r'[#|·•—–_/\\]'), ' ');
    clean = clean.replaceAll(RegExp(r'[^\w\s\u0600-\u06FF]'), ' ');
    final words =
        clean.split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
    if (words.isEmpty) return null;
    return words.take(5).join(' ');
  }

  static List<PinterestPin> _parseStickers(List<dynamic> rawList) {
    final out = <PinterestPin>[];
    final seen = <String>{};

    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] ?? '').toString().trim();
      if (id.isEmpty || seen.contains(id)) continue;

      final rawUrl = (item['url'] ?? '').toString().trim();
      final dataUrl = (item['data_url'] ?? '').toString().trim();
      final orig = dataUrl.isNotEmpty ? dataUrl : rawUrl;
      if (orig.isEmpty) continue;

      final baseThumb = rawUrl.isNotEmpty ? rawUrl : orig;
      final thumb = baseThumb.contains('?')
          ? baseThumb
          : '$baseThumb?type=webp&to=min&r=320';

      double aspect = 1.0;
      final w = (item['width'] as num?)?.toDouble() ?? 0;
      final h = (item['height'] as num?)?.toDouble() ?? 0;
      if (w > 0 && h > 0) {
        aspect = (w / h).clamp(0.65, 1.5);
      }

      var title = (item['title'] ?? '').toString().trim();
      if (title == '(بدون عنوان)') title = '';
      if (title.length > 70) {
        title = title.substring(0, 70).trim();
      }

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

  static Future<String?> _findExistingInDir(
    Directory dir,
    String safeId,
  ) async {
    if (!await dir.exists()) return null;
    for (final ext in const ['png', 'webp', 'jpg']) {
      final candidate = File('${dir.path}/pa_$safeId.$ext');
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
    if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'jpg';
    if (path.endsWith('.webp')) return 'webp';
    return 'png';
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

    final rawThumbNoQuery = pin.thumbUrl.split('?').first;
    final urlsToTry = <String>{
      pin.origUrl,
      rawThumbNoQuery,
      pin.thumbUrl,
    }.where((u) => u.isNotEmpty).toList();

    Exception? lastErr;

    for (final url in urlsToTry) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader, userAgent);
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          lastErr = Exception('HTTP ${resp.statusCode}');
          continue;
        }
        final ext = _extForUrl(
          url,
          contentType: resp.headers.contentType?.mimeType,
        );
        final finalFile = File('${dir.path}/pa_$safeId.$ext');
        final tmpFile = File('${dir.path}/pa_$safeId.$ext.tmp');
        final sink = tmpFile.openWrite();
        await resp.pipe(sink);
        await sink.close();
        if (await tmpFile.length() > 512) {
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
    throw lastErr ?? Exception('Failed to download sticker');
  }

  /// Downloads & permanently stores a Favorite sticker in `warda_picsart_favorites/`
  /// on device storage so it works 100% OFFLINE.
  static Future<String> downloadFavoriteOffline(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_picsart_favorites');
    if (!await favDir.exists()) {
      await favDir.create(recursive: true);
    }

    final safeId = _safePinId(pin.id);

    final alreadyFav = await _findExistingInDir(favDir, safeId);
    if (alreadyFav != null) return alreadyFav;

    final designDir = Directory('${docs.path}/warda_picsart');
    final existingSource = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(designDir, safeId);
    if (existingSource != null) {
      final srcFile = File(existingSource);
      if (await srcFile.exists() && await srcFile.length() > 512) {
        final dot = existingSource.lastIndexOf('.');
        final ext = (dot > 0 && dot < existingSource.length - 1)
            ? existingSource.substring(dot + 1)
            : 'png';
        final target = File('${favDir.path}/pa_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    return _downloadToDirectory(pin, favDir);
  }

  /// Safely deletes a favorite's cached offline file when the user unfavorites it.
  static Future<void> deleteFavoriteOfflineFile(String? localPath) async {
    if (localPath == null || localPath.isEmpty) return;
    if (!localPath.contains('warda_picsart_favorites')) return;
    try {
      final f = File(localPath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// Returns a guaranteed local file inside `warda_picsart/` for inserting into
  /// a design canvas. Works 100% OFFLINE if already cached in Favorites.
  static Future<String> downloadPinToLocalFile(PinterestPin pin) async {
    final docs = await getApplicationDocumentsDirectory();
    final designDir = Directory('${docs.path}/warda_picsart');
    if (!await designDir.exists()) {
      await designDir.create(recursive: true);
    }

    final safeId = _safePinId(pin.id);

    final existingDesign = await _findExistingInDir(designDir, safeId);
    if (existingDesign != null) return existingDesign;

    final favDir = Directory('${docs.path}/warda_picsart_favorites');
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final srcFile = File(offlineSrc);
      if (await srcFile.exists() && await srcFile.length() > 512) {
        final dot = offlineSrc.lastIndexOf('.');
        final ext = (dot > 0 && dot < offlineSrc.length - 1)
            ? offlineSrc.substring(dot + 1)
            : 'png';
        final target = File('${designDir.path}/pa_$safeId.$ext');
        await srcFile.copy(target.path);
        return target.path;
      }
    }

    return _downloadToDirectory(pin, designDir);
  }

  /// Downloads a sticker to temp cache only (for one-off gallery saves).
  static Future<String> downloadPinToTempFile(PinterestPin pin) async {
    final tmpRoot = await getTemporaryDirectory();
    final tmpDir = Directory('${tmpRoot.path}/warda_picsart_tmp');
    if (!await tmpDir.exists()) {
      await tmpDir.create(recursive: true);
    }
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_picsart_favorites');
    final safeId = _safePinId(pin.id);
    final offlineSrc = (pin.hasOfflineFile ? pin.localPath : null) ??
        await _findExistingInDir(favDir, safeId);
    if (offlineSrc != null) {
      final dot = offlineSrc.lastIndexOf('.');
      final ext = (dot > 0 && dot < offlineSrc.length - 1)
          ? offlineSrc.substring(dot + 1)
          : 'png';
      final target = File('${tmpDir.path}/pa_$safeId.$ext');
      await File(offlineSrc).copy(target.path);
      return target.path;
    }
    return _downloadToDirectory(pin, tmpDir);
  }

  static Future<void> deleteTempFile(String? path) async {
    if (path == null || !path.contains('warda_picsart_tmp')) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Startup cleanup: removes Picsart stickers in `warda_picsart/` that no saved
  /// design references anymore. Favorites live in `warda_picsart_favorites/` and
  /// are never touched.
  static Future<void> cleanupUnusedDesignFiles(String referencedText) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final designDir = Directory('${docs.path}/warda_picsart');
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
