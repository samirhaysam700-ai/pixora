import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../providers/custom_fonts_provider.dart';

/// Metadata for a font in the Google Fonts library (1,900+ Arabic & Latin fonts).
class GoogleFontEntry {
  final String family;
  final String category; // sans-serif | serif | display | handwriting | monospace
  final bool isArabic;
  final String? arabicStyle; // نسخ | كوفي | رقعة | إعلان | حديث | فارسي/أوردو | أخرى
  final int popularity;
  final int trending;

  const GoogleFontEntry({
    required this.family,
    required this.category,
    required this.isArabic,
    required this.arabicStyle,
    required this.popularity,
    required this.trending,
  });

  Map<String, dynamic> toJson() => {
        'f': family,
        'c': category,
        'a': isArabic,
        if (arabicStyle != null) 's': arabicStyle,
        'p': popularity,
        't': trending,
      };

  factory GoogleFontEntry.fromJson(Map<String, dynamic> j) => GoogleFontEntry(
        family: (j['f'] ?? j['family'] ?? '').toString(),
        category: (j['c'] ?? j['category'] ?? '').toString(),
        isArabic: j['a'] == true || j['is_arabic'] == true,
        arabicStyle: (j['s'] ?? j['arabic_style'])?.toString(),
        popularity: (j['p'] as num?)?.toInt() ?? 99999,
        trending: (j['t'] as num?)?.toInt() ?? 99999,
      );
}

/// Native Dart Google Fonts Library & Permanent Offline Font Manager:
/// - Fetches the full 1,900+ Google Fonts catalog (`fonts.google.com/metadata/fonts`)
///   with 24h Hive disk caching so browsing works even offline
/// - Classifies Arabic fonts into (نسخ / كوفي / رقعة / إعلان / حديث / فارسي/أوردو / أخرى)
/// - Downloads & permanently saves real `.ttf` files on phone storage (`warda_google_fonts/`)
///   the moment a user uses any font, and preloads them at startup so they work 100% OFFLINE!
class GoogleFontsLibraryService {
  GoogleFontsLibraryService._();

  static const String _metaBoxName = 'warda_gfonts_catalog_cache';
  static const String _downloadedBoxName = 'warda_gfonts_downloaded';
  static const Duration _catalogTtl = Duration(hours: 24);

  static const Map<String, List<String>> arabicStylesMap = {
    'نسخ': [
      'Amiri',
      'Amiri Quran',
      'Noto Naskh Arabic',
      'Scheherazade New',
      'Lateef',
      'Harmattan',
      'Katibeh',
      'Alkalami',
    ],
    'كوفي': [
      'Noto Kufi Arabic',
      'Reem Kufi',
      'Reem Kufi Ink',
      'Kufam',
      'Qahiri',
    ],
    'رقعة': [
      'Aref Ruqaa',
      'Aref Ruqaa Ink',
      'Rakkas',
    ],
    'إعلان': [
      'Lalezar',
      'Lemonada',
      'Changa',
      'El Messiri',
      'Baloo Bhaijaan 2',
      'Jomhuria',
      'Marhey',
      'Mirza',
      'Vibes',
      'Eidi',
      'Blaka',
    ],
    'حديث': [
      'Cairo',
      'Cairo Play',
      'Tajawal',
      'Almarai',
      'Readex Pro',
      'Noto Sans Arabic',
      'Noto Serif Arabic',
      'IBM Plex Sans Arabic',
      'Alexandria',
      'Mada',
      'Markazi Text',
      'Vazirmatn',
      'Rubik',
    ],
    'فارسي/أوردو': [
      'Gulzar',
      'Noto Nastaliq Urdu',
    ],
  };

  static const List<String> arabicStyleOrder = [
    'نسخ',
    'كوفي',
    'رقعة',
    'إعلان',
    'حديث',
    'فارسي/أوردو',
    'أخرى',
  ];

  static const List<String> englishCategoryOrder = [
    'sans-serif',
    'serif',
    'display',
    'handwriting',
    'monospace',
  ];

  static final Map<String, String> _arabicLookup = () {
    final map = <String, String>{};
    arabicStylesMap.forEach((style, families) {
      for (final f in families) {
        map[f.toLowerCase()] = style;
      }
    });
    return map;
  }();

  static List<GoogleFontEntry>? _memoryCatalog;
  static DateTime? _memoryCatalogAt;
  static final Map<String, Future<bool>> _inFlightDownloads = {};

  /// Fast lookup set of Google Fonts permanently downloaded on device storage.
  static final Set<String> downloadedFamilies = <String>{};

  static String? classifyArabicStyle(String family) =>
      _arabicLookup[family.toLowerCase()];

  static String _normalizeCategory(String raw) {
    final c = raw.trim().toLowerCase().replaceAll(' ', '-');
    if (c.contains('sans')) return 'sans-serif';
    if (c.contains('serif')) return 'serif';
    if (c.contains('display')) return 'display';
    if (c.contains('handwriting')) return 'handwriting';
    if (c.contains('mono')) return 'monospace';
    return c.isEmpty ? 'sans-serif' : c;
  }

  static String _safeFamilyKey(String family) =>
      family.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static Future<Box<String>> _openMetaBox() async {
    if (Hive.isBoxOpen(_metaBoxName)) return Hive.box<String>(_metaBoxName);
    return Hive.openBox<String>(_metaBoxName);
  }

  static Future<Box<String>> _openDownloadedBox() async {
    if (Hive.isBoxOpen(_downloadedBoxName)) {
      return Hive.box<String>(_downloadedBoxName);
    }
    return Hive.openBox<String>(_downloadedBoxName);
  }

  /// Called once at app startup in `main()` so every previously used Google Font
  /// is registered into Flutter's FontLoader 100% offline before any design renders!
  static Future<void> preloadDownloadedFontsOnStartup() async {
    try {
      final box = await _openDownloadedBox();
      for (final key in box.keys) {
        final family = key.toString();
        final raw = box.get(key);
        if (raw == null || raw.isEmpty) continue;
        try {
          final paths = (jsonDecode(raw) as List<dynamic>)
              .map((e) => e.toString())
              .where((p) => p.isNotEmpty)
              .toList();
          final ok = await _loadFilesIntoEngine(family, paths);
          if (ok) {
            downloadedFamilies.add(family);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<bool> _loadFilesIntoEngine(
    String family,
    List<String> filePaths,
  ) async {
    if (filePaths.isEmpty) return false;
    final loader = FontLoader(family);
    int loadedCount = 0;
    for (final p in filePaths) {
      try {
        final f = File(p);
        if (!await f.exists()) continue;
        final bytes = await f.readAsBytes();
        if (bytes.length < 128) continue;
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        loadedCount++;
      } catch (_) {}
    }
    if (loadedCount == 0) return false;
    await loader.load();
    CustomFontsNotifier.loadedFamilies.add(family);
    return true;
  }

  /// Fetches the full Google Fonts catalog (memory -> fresh Hive cache -> network -> stale Hive fallback).
  static Future<List<GoogleFontEntry>> fetchCatalog({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh &&
        _memoryCatalog != null &&
        _memoryCatalogAt != null &&
        DateTime.now().difference(_memoryCatalogAt!) < _catalogTtl) {
      return _memoryCatalog!;
    }

    final box = await _openMetaBox();
    List<GoogleFontEntry>? diskFallback;
    try {
      final tsRaw = box.get('ts');
      final listRaw = box.get('catalog_json');
      if (listRaw != null && listRaw.isNotEmpty) {
        final decoded = jsonDecode(listRaw) as List<dynamic>;
        diskFallback = decoded
            .whereType<Map<String, dynamic>>()
            .map(GoogleFontEntry.fromJson)
            .where((e) => e.family.isNotEmpty)
            .toList();
        if (!forceRefresh && tsRaw != null) {
          final ts = DateTime.tryParse(tsRaw);
          if (ts != null && DateTime.now().difference(ts) < _catalogTtl) {
            _memoryCatalog = diskFallback;
            _memoryCatalogAt = ts;
            return diskFallback;
          }
        }
      }
    } catch (_) {}

    // Fetch live from Google Fonts metadata endpoint
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(
        Uri.parse('https://fonts.google.com/metadata/fonts'),
      );
      req.headers.set(HttpHeaders.userAgentHeader, 'WardaFontLib/2.18');
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        if (diskFallback != null && diskFallback.isNotEmpty) {
          _memoryCatalog = diskFallback;
          return diskFallback;
        }
        throw Exception('HTTP ${resp.statusCode}');
      }
      var raw = await resp.transform(utf8.decoder).join();
      if (raw.startsWith(")]}'")) {
        final nl = raw.indexOf('\n');
        raw = nl >= 0 ? raw.substring(nl + 1) : raw.substring(4);
      }
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final list = data['familyMetadataList'] as List<dynamic>? ?? const [];

      final out = <GoogleFontEntry>[];
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final family = (item['family'] ?? '').toString().trim();
        if (family.isEmpty) continue;
        final subsets = (item['subsets'] as List<dynamic>? ?? const [])
            .map((e) => e.toString().toLowerCase())
            .toList();
        final isAr = subsets.contains('arabic');
        final style = isAr ? (classifyArabicStyle(family) ?? 'أخرى') : null;
        out.add(
          GoogleFontEntry(
            family: family,
            category: _normalizeCategory((item['category'] ?? '').toString()),
            isArabic: isAr,
            arabicStyle: style,
            popularity: (item['popularity'] as num?)?.toInt() ?? 99999,
            trending: (item['trending'] as num?)?.toInt() ?? 99999,
          ),
        );
      }
      out.sort((a, b) => a.popularity.compareTo(b.popularity));

      _memoryCatalog = out;
      _memoryCatalogAt = DateTime.now();

      // Persist catalog to Hive so it loads instantaneously & works offline next time!
      try {
        await box.put(
          'catalog_json',
          jsonEncode(out.map((e) => e.toJson()).toList()),
        );
        await box.put('ts', DateTime.now().toIso8601String());
      } catch (_) {}

      return out;
    } catch (e) {
      if (diskFallback != null && diskFallback.isNotEmpty) {
        _memoryCatalog = diskFallback;
        return diskFallback;
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads (if needed), permanently saves on device storage, and loads [family]
  /// into Flutter's engine so it works 100% offline forever!
  static Future<bool> downloadAndLoadFont(String family) {
    final cleanFamily = family.trim();
    if (cleanFamily.isEmpty) return Future.value(false);
    if (downloadedFamilies.contains(cleanFamily) &&
        CustomFontsNotifier.loadedFamilies.contains(cleanFamily)) {
      return Future.value(true);
    }
    return _inFlightDownloads.putIfAbsent(cleanFamily, () async {
      try {
        return await _doDownloadAndLoad(cleanFamily);
      } finally {
        _inFlightDownloads.remove(cleanFamily);
      }
    });
  }

  static Future<bool> _doDownloadAndLoad(String family) async {
    final box = await _openDownloadedBox();

    // 1. Already saved on device storage? Load straight offline!
    final existingRaw = box.get(family);
    if (existingRaw != null && existingRaw.isNotEmpty) {
      try {
        final paths = (jsonDecode(existingRaw) as List<dynamic>)
            .map((e) => e.toString())
            .toList();
        if (await _loadFilesIntoEngine(family, paths)) {
          downloadedFamilies.add(family);
          return true;
        }
      } catch (_) {}
    }

    // 2. Fetch CSS from Google Fonts using classic Android UA so Google returns direct `.ttf` URLs!
    final encoded = Uri.encodeComponent(family).replaceAll('%20', '+');
    final cssUrls = [
      'https://fonts.googleapis.com/css2?family=$encoded:wght@400;700',
      'https://fonts.googleapis.com/css2?family=$encoded',
    ];

    final fontUrls = <String>[];
    for (final cssUrl in cssUrls) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12);
      try {
        final req = await client.getUrl(Uri.parse(cssUrl));
        // Older Android UA prompts Google Fonts to serve standard TrueType (.ttf) files
        // which Flutter's FontLoader supports natively on all devices!
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 4.4)',
        );
        final resp = await req.close().timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          continue;
        }
        final css = await resp.transform(utf8.decoder).join();
        final matches = RegExp(
          r'url\((https://[^)\s]+\.(?:ttf|otf))\)',
          caseSensitive: false,
        ).allMatches(css);
        for (final m in matches) {
          final u = m.group(1);
          if (u != null && u.isNotEmpty && !fontUrls.contains(u)) {
            fontUrls.add(u);
          }
        }
        if (fontUrls.isNotEmpty) break;
      } catch (_) {
      } finally {
        client.close(force: true);
      }
    }

    if (fontUrls.isEmpty) return false;

    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_google_fonts');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final safeKey = _safeFamilyKey(family);
    final savedPaths = <String>[];

    for (int i = 0; i < fontUrls.length && i < 2; i++) {
      final url = fontUrls[i];
      final ext = url.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';
      final finalFile = File('${dir.path}/${safeKey}_$i.$ext');
      final tmpFile = File('${dir.path}/${safeKey}_$i.$ext.tmp');

      if (await finalFile.exists() && await finalFile.length() > 128) {
        savedPaths.add(finalFile.path);
        continue;
      }

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set(HttpHeaders.userAgentHeader, 'WardaFontLib/2.18');
        final resp = await req.close().timeout(const Duration(seconds: 25));
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          continue;
        }
        final sink = tmpFile.openWrite();
        await resp.pipe(sink);
        await sink.close();
        if (await tmpFile.length() > 128) {
          if (await finalFile.exists()) await finalFile.delete();
          await tmpFile.rename(finalFile.path);
          savedPaths.add(finalFile.path);
        } else {
          if (await tmpFile.exists()) await tmpFile.delete();
        }
      } catch (_) {
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      } finally {
        client.close(force: true);
      }
    }

    if (savedPaths.isEmpty) return false;

    final loaded = await _loadFilesIntoEngine(family, savedPaths);
    if (!loaded) return false;

    downloadedFamilies.add(family);
    try {
      await box.put(family, jsonEncode(savedPaths));
    } catch (_) {}
    return true;
  }

  /// Removes a downloaded Google Font from offline device storage.
  static Future<void> removeDownloadedFont(String family) async {
    try {
      final box = await _openDownloadedBox();
      final raw = box.get(family);
      if (raw != null && raw.isNotEmpty) {
        final paths = (jsonDecode(raw) as List<dynamic>)
            .map((e) => e.toString())
            .toList();
        for (final p in paths) {
          try {
            final f = File(p);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
      await box.delete(family);
      downloadedFamilies.remove(family);
    } catch (_) {}
  }
}

/// Riverpod notifier tracking downloaded offline Google Font families so UI badges update live!
class DownloadedGoogleFontsNotifier extends StateNotifier<Set<String>> {
  DownloadedGoogleFontsNotifier()
      : super(Set<String>.from(GoogleFontsLibraryService.downloadedFamilies));

  Future<bool> ensureDownloaded(String family) async {
    final ok = await GoogleFontsLibraryService.downloadAndLoadFont(family);
    if (ok && !state.contains(family)) {
      state = {...state, family};
    }
    return ok;
  }

  Future<void> remove(String family) async {
    await GoogleFontsLibraryService.removeDownloadedFont(family);
    if (state.contains(family)) {
      final next = Set<String>.from(state)..remove(family);
      state = next;
    }
  }

  void syncFromDisk() {
    state = Set<String>.from(GoogleFontsLibraryService.downloadedFamilies);
  }
}

final downloadedGoogleFontsProvider =
    StateNotifierProvider<DownloadedGoogleFontsNotifier, Set<String>>(
  (_) => DownloadedGoogleFontsNotifier(),
);

/// Persists and exposes Most-Recently-Used (MRU) font families across restarts
/// so the latest font used by the user is ALWAYS at index 0 (very top of every font list!).
class RecentUsedFontsNotifier extends StateNotifier<List<String>> {
  static const String _settingsBoxName = 'pixora_settings';
  static const String _storageKey = 'recent_used_fonts';
  static const int _maxRecent = 60;

  RecentUsedFontsNotifier() : super(_loadInitial());

  static List<String> _loadInitial() {
    try {
      if (!Hive.isBoxOpen(_settingsBoxName)) return const [];
      final raw = Hive.box(_settingsBoxName).get(_storageKey);
      if (raw is List) {
        final out = <String>[];
        final seen = <String>{};
        for (final item in raw) {
          final fam = item?.toString().trim() ?? '';
          if (fam.isNotEmpty && seen.add(fam.toLowerCase())) {
            out.add(fam);
          }
        }
        return out;
      }
    } catch (_) {}
    return const [];
  }

  Future<void> recordUsed(String family) async {
    final clean = family.trim();
    if (clean.isEmpty) return;
    final lower = clean.toLowerCase();
    final next = <String>[
      clean,
      for (final existing in state)
        if (existing.toLowerCase() != lower) existing,
    ];
    if (next.length > _maxRecent) {
      next.removeRange(_maxRecent, next.length);
    }
    state = next;
    try {
      final box = Hive.isBoxOpen(_settingsBoxName)
          ? Hive.box(_settingsBoxName)
          : await Hive.openBox(_settingsBoxName);
      await box.put(_storageKey, next);
    } catch (_) {}
  }

  Future<void> removeFont(String family) async {
    final lower = family.trim().toLowerCase();
    if (lower.isEmpty) return;
    final next = state.where((f) => f.toLowerCase() != lower).toList();
    if (next.length == state.length) return;
    state = next;
    try {
      if (Hive.isBoxOpen(_settingsBoxName)) {
        await Hive.box(_settingsBoxName).put(_storageKey, next);
      }
    } catch (_) {}
  }
}

final recentUsedFontsProvider =
    StateNotifierProvider<RecentUsedFontsNotifier, List<String>>(
  (_) => RecentUsedFontsNotifier(),
);
