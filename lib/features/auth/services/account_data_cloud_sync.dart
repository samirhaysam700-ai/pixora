import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../../core/services/firebase_bootstrap.dart';
import '../../editor/models/editor_layer.dart';
import '../../editor/providers/custom_assets_provider.dart';
import '../../editor/providers/custom_fonts_provider.dart';
import '../../editor/services/google_fonts_library_service.dart';
import '../../filters/models/pixora_filter.dart';
import '../../filters/providers/custom_filters_provider.dart';
import '../../pinterest/models/pinterest_pin.dart';
import '../../pinterest/providers/pinterest_favorites_provider.dart';
import '../../projects/data/atomic_project_storage.dart';

/// Top-level isolate worker: generates a tiny <= 160px preview thumbnail off the UI thread.
Map<String, dynamic>? _makeTinyPreviewThumbIsolate(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    final raw = file.readAsBytesSync();
    if (raw.isEmpty) return null;
    final decoded = img.decodeImage(raw);
    if (decoded == null) return null;
    final oriented = img.bakeOrientation(decoded);
    const int maxThumb = 160;
    final resized = (oriented.width > maxThumb || oriented.height > maxThumb)
        ? (oriented.width >= oriented.height
            ? img.copyResize(oriented, width: maxThumb)
            : img.copyResize(oriented, height: maxThumb))
        : oriented;
    if (resized.hasAlpha) {
      return {
        'ext': 'png',
        'bytes': Uint8List.fromList(img.encodePng(resized, level: 7)),
      };
    }
    return {
      'ext': 'jpg',
      'bytes': Uint8List.fromList(img.encodeJpg(resized, quality: 72)),
    };
  } catch (_) {
    return null;
  }
}

/// Top-level isolate worker: compresses an element/favorite image off the UI thread.
Map<String, dynamic>? _compressAccountImageIsolate(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    final raw = file.readAsBytesSync();
    if (raw.isEmpty) return null;
    final decoded = img.decodeImage(raw);
    if (decoded == null) {
      final ext = path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
      return {'ext': ext, 'bytes': raw};
    }
    final oriented = img.bakeOrientation(decoded);
    const int maxEdge = 1200;
    img.Image resized = oriented;
    if (oriented.width > maxEdge || oriented.height > maxEdge) {
      resized = oriented.width >= oriented.height
          ? img.copyResize(oriented, width: maxEdge)
          : img.copyResize(oriented, height: maxEdge);
    }
    bool hasAlpha = false;
    if (resized.hasAlpha) {
      final sx = (resized.width / 32).ceil().clamp(1, 32);
      final sy = (resized.height / 32).ceil().clamp(1, 32);
      outer:
      for (int y = 0; y < resized.height; y += sy) {
        for (int x = 0; x < resized.width; x += sx) {
          if (resized.getPixel(x, y).a < 250) {
            hasAlpha = true;
            break outer;
          }
        }
      }
    }
    if (hasAlpha) {
      return {
        'ext': 'png',
        'bytes': Uint8List.fromList(img.encodePng(resized, level: 6)),
      };
    }
    return {
      'ext': 'jpg',
      'bytes': Uint8List.fromList(img.encodeJpg(resized, quality: 85)),
    };
  } catch (_) {
    return null;
  }
}

/// Complete 2-way Firebase Cloud Sync for ALL personal account data beyond projects:
/// - Search history (Pinterest, Picsart, Pixabay)
/// - Recently used items history (Pinterest, Picsart, Pixabay)
/// - Favorites (Pinterest, Picsart, Pixabay — auto-re-caches offline copies on new devices!)
/// - Recently used fonts & downloaded Google Fonts
/// - Imported custom `.ttf` / `.otf` fonts (binary synced + registered via FontLoader!)
/// - Custom filters, saved styled texts, saved custom templates
/// - Custom imported elements/stickers & Universal Canvas Favorites (with images!)
///
/// 100% Spark-plan compatible (Firestore only, safely chunked under 1 MiB) and
/// strictly isolated per signed-in `uid`!
class AccountDataCloudSync {
  AccountDataCloudSync._();

  static const int _chunkCharLimit = 520 * 1024;
  static Timer? _workspaceDebounce;
  static String? _workspaceDebounceUid;

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static String? get _activeUid {
    if (!FirebaseBootstrap.isReady) return null;
    return FirebaseAuth.instance.currentUser?.uid;
  }

  static DocumentReference<Map<String, dynamic>> _workspaceDoc(String uid) =>
      _db.collection('users').doc(uid).collection('account_data').doc('workspace');

  static CollectionReference<Map<String, dynamic>> _fontsCol(String uid) =>
      _db.collection('users').doc(uid).collection('custom_fonts');

  static CollectionReference<Map<String, dynamic>> _libraryCol(String uid) =>
      _db.collection('users').doc(uid).collection('custom_library');

  /// Cancels any pending debounced workspace upload (called immediately on sign-out / account switch).
  static void cancelPending() {
    _workspaceDebounce?.cancel();
    _workspaceDebounce = null;
    _workspaceDebounceUid = null;
  }

  /// Debounced upload of lightweight account workspace data whenever the user
  /// searches, favorites an element, uses a font, saves a filter/text/template, etc.
  static void scheduleWorkspaceSync(Ref ref) {
    final uid = _activeUid;
    if (uid == null) return;
    _workspaceDebounce?.cancel();
    _workspaceDebounceUid = uid;
    _workspaceDebounce = Timer(const Duration(seconds: 8), () async {
      final scheduledUid = _workspaceDebounceUid;
      _workspaceDebounce = null;
      if (scheduledUid == null || _activeUid != scheduledUid) return;
      try {
        await pushWorkspaceSnapshot(ref, scheduledUid);
      } catch (e) {
        debugPrint('AccountDataCloudSync: pushWorkspaceSnapshot error: $e');
      }
    });
  }

  /// Runs a full 2-way sync of ALL account workspace data, custom fonts, and custom library
  /// strictly for [uid]. Aborts immediately if [isStillValid] returns false.
  static Future<void> syncAllAccountData(
    Ref ref,
    String uid, {
    required bool Function() isStillValid,
  }) async {
    final expectedScope = AtomicProjectStorage.scopeForUid(uid);

    // 1. Pull & merge lightweight workspace doc (searches, used history, favorites, fonts, filters, texts, templates)
    try {
      final snap = await _workspaceDoc(uid).get();
      if (!isStillValid()) return;
      if (snap.exists && snap.data() != null) {
        await _applyWorkspaceFromCloud(
          ref,
          snap.data()!,
          expectedScope: expectedScope,
          isStillValid: isStillValid,
        );
      }
      if (!isStillValid()) return;
      // Push merged workspace snapshot back so local additions sync to other devices
      await pushWorkspaceSnapshot(ref, uid);
    } catch (e) {
      debugPrint('AccountDataCloudSync: workspace sync error: $e');
    }

    if (!isStillValid()) return;

    // 2. Sync imported custom `.ttf` / `.otf` fonts (2-way)
    try {
      await _syncCustomFonts(
        ref,
        uid,
        expectedScope: expectedScope,
        isStillValid: isStillValid,
      );
    } catch (e) {
      debugPrint('AccountDataCloudSync: custom fonts sync error: $e');
    }

    if (!isStillValid()) return;

    // 3. Sync custom imported elements & Universal Canvas Favorites (2-way)
    try {
      await _syncCustomLibrary(
        ref,
        uid,
        expectedScope: expectedScope,
        isStillValid: isStillValid,
      );
    } catch (e) {
      debugPrint('AccountDataCloudSync: custom library sync error: $e');
    }
  }

  /// Uploads the current account's lightweight workspace snapshot to Firestore.
  static Future<void> pushWorkspaceSnapshot(Ref ref, String uid) async {
    if (_activeUid != uid) return;

    final pinSearch = ref.read(pinterestSearchHistoryProvider);
    final picSearch = ref.read(picsartSearchHistoryProvider);
    final pixSearch = ref.read(pixabaySearchHistoryProvider);

    final pinUsed = ref.read(pinterestUsedHistoryProvider);
    final picUsed = ref.read(picsartUsedHistoryProvider);
    final pixUsed = ref.read(pixabayUsedHistoryProvider);

    final pinFavs = ref.read(pinterestFavoritesProvider);
    final picFavs = ref.read(picsartFavoritesProvider);
    final pixFavs = ref.read(pixabayFavoritesProvider);

    final recentFonts = ref.read(recentUsedFontsProvider);
    final googleFonts = ref.read(downloadedGoogleFontsProvider).toList();
    final customFilters = ref.read(customFiltersProvider);
    final customAssets = ref.read(customAssetsProvider);

    List<Map<String, dynamic>> stripPinPaths(List<PinterestPin> pins) => pins
        .map((p) => p.copyWith(clearLocalPath: true).toJson())
        .toList();

    final payload = <String, dynamic>{
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      'pinterestSearch': pinSearch,
      'picsartSearch': picSearch,
      'pixabaySearch': pixSearch,
      'pinterestUsedJson': jsonEncode(stripPinPaths(pinUsed)),
      'picsartUsedJson': jsonEncode(stripPinPaths(picUsed)),
      'pixabayUsedJson': jsonEncode(stripPinPaths(pixUsed)),
      'pinterestFavoritesJson': jsonEncode(stripPinPaths(pinFavs)),
      'picsartFavoritesJson': jsonEncode(stripPinPaths(picFavs)),
      'pixabayFavoritesJson': jsonEncode(stripPinPaths(pixFavs)),
      'recentUsedFonts': recentFonts,
      'downloadedGoogleFonts': googleFonts,
      'customFiltersJson':
          jsonEncode(customFilters.map((f) => f.toJson()).toList()),
      'savedTextsJson':
          jsonEncode(customAssets.texts.map((t) => t.toJson()).toList()),
      'savedTemplatesJson': jsonEncode(
          customAssets.customTemplates.map((t) => t.toJson()).toList()),
      'syncedAt': FieldValue.serverTimestamp(),
    };

    if (_activeUid != uid) return;
    await _workspaceDoc(uid).set(payload, SetOptions(merge: true));
  }

  static Future<void> _applyWorkspaceFromCloud(
    Ref ref,
    Map<String, dynamic> data, {
    required String expectedScope,
    required bool Function() isStillValid,
  }) async {
    List<String> strList(String key) {
      final raw = data[key];
      if (raw is List) {
        return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      }
      return const [];
    }

    List<PinterestPin> pinList(String key) {
      final raw = data[key];
      if (raw is! String || raw.isEmpty) return const [];
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        return decoded
            .whereType<Map>()
            .map((m) => PinterestPin.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      } catch (_) {
        return const [];
      }
    }

    // Search histories
    await ref.read(pinterestSearchHistoryProvider.notifier).mergeFromCloud(
          strList('pinterestSearch'),
          expectedScope: expectedScope,
        );
    await ref.read(picsartSearchHistoryProvider.notifier).mergeFromCloud(
          strList('picsartSearch'),
          expectedScope: expectedScope,
        );
    await ref.read(pixabaySearchHistoryProvider.notifier).mergeFromCloud(
          strList('pixabaySearch'),
          expectedScope: expectedScope,
        );
    if (!isStillValid()) return;

    // Used histories
    await ref.read(pinterestUsedHistoryProvider.notifier).mergeFromCloud(
          pinList('pinterestUsedJson'),
          expectedScope: expectedScope,
        );
    await ref.read(picsartUsedHistoryProvider.notifier).mergeFromCloud(
          pinList('picsartUsedJson'),
          expectedScope: expectedScope,
        );
    await ref.read(pixabayUsedHistoryProvider.notifier).mergeFromCloud(
          pinList('pixabayUsedJson'),
          expectedScope: expectedScope,
        );
    if (!isStillValid()) return;

    // Media favorites (auto-backfills offline files on the new phone!)
    await ref.read(pinterestFavoritesProvider.notifier).mergeFromCloud(
          pinList('pinterestFavoritesJson'),
          expectedScope: expectedScope,
        );
    await ref.read(picsartFavoritesProvider.notifier).mergeFromCloud(
          pinList('picsartFavoritesJson'),
          expectedScope: expectedScope,
        );
    await ref.read(pixabayFavoritesProvider.notifier).mergeFromCloud(
          pinList('pixabayFavoritesJson'),
          expectedScope: expectedScope,
        );
    if (!isStillValid()) return;

    // Recent used fonts + merge synced Google Font names into recent list (LAZY: zero eager font downloads!)
    final cloudRecentFonts = strList('recentUsedFonts');
    final cloudGoogleFonts = strList('downloadedGoogleFonts');
    final mergedFontNames = <String>[
      ...cloudRecentFonts,
      ...cloudGoogleFonts,
    ];
    await ref.read(recentUsedFontsProvider.notifier).mergeFromCloud(
          mergedFontNames,
          expectedScope: expectedScope,
        );

    // Custom filters
    final filtersRaw = data['customFiltersJson'];
    if (filtersRaw is String && filtersRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(filtersRaw) as List<dynamic>;
        final filters = decoded
            .whereType<Map>()
            .map((m) => PixoraFilter.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        await ref.read(customFiltersProvider.notifier).mergeFromCloud(
              filters,
              expectedScope: expectedScope,
            );
      } catch (_) {}
    }

    // Saved styled texts & custom templates
    final texts = <SavedTextAsset>[];
    final textsRaw = data['savedTextsJson'];
    if (textsRaw is String && textsRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(textsRaw) as List<dynamic>;
        for (final m in decoded.whereType<Map>()) {
          texts.add(SavedTextAsset.fromJson(Map<String, dynamic>.from(m)));
        }
      } catch (_) {}
    }

    final templates = <SavedCustomTemplate>[];
    final tplRaw = data['savedTemplatesJson'];
    if (tplRaw is String && tplRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(tplRaw) as List<dynamic>;
        for (final m in decoded.whereType<Map>()) {
          templates.add(
              SavedCustomTemplate.fromJson(Map<String, dynamic>.from(m)));
        }
      } catch (_) {}
    }

    if (texts.isNotEmpty || templates.isNotEmpty) {
      await ref.read(customAssetsProvider.notifier).mergeFromCloud(
            expectedScope: expectedScope,
            cloudTexts: texts,
            cloudTemplates: templates,
          );
    }
  }

  // ==================== CUSTOM FONTS (.ttf / .otf) CLOUD SYNC ====================

  static void uploadCustomFontInBackground(Ref ref, CustomFontAsset font) {
    final uid = _activeUid;
    if (uid == null) return;
    unawaited(_uploadCustomFont(uid, font));
  }

  static void deleteCustomFontInBackground(Ref ref, String fontId) {
    final uid = _activeUid;
    if (uid == null) return;
    unawaited(_deleteDocWithChunks(_fontsCol(uid).doc(fontId)));
  }

  static Future<void> _uploadCustomFont(String uid, CustomFontAsset font) async {
    try {
      if (font.isCloudPending) return;
      final f = File(font.filePath);
      if (!await f.exists()) return;
      final bytes = await f.readAsBytes();
      if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) return;
      final ext = font.filePath.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';

      final docRef = _fontsCol(uid).doc(font.id);
      // Store binary payload inside sub-doc `payload/bin` so listing custom_fonts
      // downloads ONLY tiny ~120-byte metadata on login (zero heavy binary transfer!).
      await _writeBinaryDoc(
        docRef: docRef.collection('payload').doc('bin'),
        meta: {'ext': ext},
        bytes: bytes,
      );
      await docRef.set({
        'id': font.id,
        'familyName': font.familyName,
        'displayName': font.displayName,
        'ext': ext,
        'byteLength': bytes.length,
        'createdAt': font.createdAt.toIso8601String(),
        'syncedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('AccountDataCloudSync: _uploadCustomFont error: $e');
    }
  }

  /// Lazy on-demand download of ONE custom `.ttf`/`.otf` font when the user actually selects it.
  static Future<String?> downloadCustomFontOnDemand(
    CustomFontAsset font, {
    required String expectedScope,
  }) async {
    final uid = _activeUid;
    if (uid == null) return null;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final fontsDir =
          Directory('${docs.path}/warda_custom_fonts/$expectedScope');
      if (!await fontsDir.exists()) {
        await fontsDir.create(recursive: true);
      }
      for (final ext in const ['ttf', 'otf']) {
        final existing = File('${fontsDir.path}/${font.id}.$ext');
        if (await existing.exists() && await existing.length() >= 16) {
          return existing.path;
        }
      }

      final docRef = _fontsCol(uid).doc(font.id);
      final payloadSnap = await docRef.collection('payload').doc('bin').get();
      Uint8List? bytes;
      String ext = font.filePath.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';

      if (payloadSnap.exists && payloadSnap.data() != null) {
        final pd = payloadSnap.data()!;
        ext = ((pd['ext'] as String?) ?? ext) == 'otf' ? 'otf' : 'ttf';
        bytes = await _readBinaryDoc(payloadSnap.reference, pd);
      } else {
        // Backwards-compatible fallback for docs uploaded in v2.34.0
        final parentSnap = await docRef.get();
        if (parentSnap.exists && parentSnap.data() != null) {
          final d = parentSnap.data()!;
          ext = ((d['ext'] as String?) ?? ext) == 'otf' ? 'otf' : 'ttf';
          bytes = await _readBinaryDoc(docRef, d);
        }
      }

      if (bytes == null || bytes.length < 16) return null;
      final target = File('${fontsDir.path}/${font.id}.$ext');
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      return target.path;
    } catch (e) {
      debugPrint('AccountDataCloudSync: downloadCustomFontOnDemand error: $e');
      return null;
    }
  }

  static Future<void> _syncCustomFonts(
    Ref ref,
    String uid, {
    required String expectedScope,
    required bool Function() isStillValid,
  }) async {
    final snap = await _fontsCol(uid).get();
    if (!isStillValid()) return;

    final localFonts = ref.read(customFontsProvider);
    final localById = {for (final f in localFonts) f.id: f};
    final cloudIds = <String>{};
    final restored = <CustomFontAsset>[];

    final docs = await getApplicationDocumentsDirectory();
    final fontsDir = Directory('${docs.path}/warda_custom_fonts/$expectedScope');

    for (final doc in snap.docs) {
      if (!isStillValid()) return;
      cloudIds.add(doc.id);
      if (localById.containsKey(doc.id)) continue;
      try {
        final data = doc.data();
        final ext = ((data['ext'] as String?) ?? 'ttf') == 'otf' ? 'otf' : 'ttf';
        // Check if already cached locally; otherwise keep lightweight cloud token (0 bytes downloaded!)
        final cachedFile = File('${fontsDir.path}/${doc.id}.$ext');
        final path = (await cachedFile.exists() && await cachedFile.length() >= 16)
            ? cachedFile.path
            : 'cloud://font/${doc.id}.$ext';
        restored.add(
          CustomFontAsset(
            id: (data['id'] as String?) ?? doc.id,
            familyName: (data['familyName'] as String?) ?? 'WardaFont_${doc.id}',
            displayName: (data['displayName'] as String?) ?? 'Custom Font',
            filePath: path,
            createdAt: DateTime.tryParse((data['createdAt'] as String?) ?? '') ??
                DateTime.now(),
          ),
        );
      } catch (_) {}
    }

    if (restored.isNotEmpty && isStillValid()) {
      await ref.read(customFontsProvider.notifier).mergeFromCloud(
            restored,
            expectedScope: expectedScope,
          );
    }

    // Upload any local (non-cloud-pending) custom fonts not yet in Firebase
    for (final lf in localFonts) {
      if (!isStillValid()) return;
      if (!lf.isCloudPending && !cloudIds.contains(lf.id)) {
        await _uploadCustomFont(uid, lf);
      }
    }
  }

  // ==================== CUSTOM ELEMENTS & CANVAS FAVORITES CLOUD SYNC ====================

  static void uploadCustomElementInBackground(
      Ref ref, CustomElementAsset elem) {
    final uid = _activeUid;
    if (uid == null) return;
    unawaited(_uploadCustomElement(uid, elem));
  }

  static void uploadCanvasFavoriteInBackground(
      Ref ref, FavoriteCanvasItem fav) {
    final uid = _activeUid;
    if (uid == null) return;
    unawaited(_uploadCanvasFavorite(uid, fav));
  }

  static void deleteCustomLibraryItemInBackground(Ref ref, String docId) {
    final uid = _activeUid;
    if (uid == null) return;
    unawaited(_deleteDocWithChunks(_libraryCol(uid).doc(docId)));
  }

  static Future<void> _uploadCustomElement(
      String uid, CustomElementAsset elem) async {
    try {
      if (elem.isCloudPending) return;
      final f = File(elem.filePath);
      if (!await f.exists()) return;
      final prepared = await _compressImageForCloud(f);
      if (prepared == null) return;
      final tinyThumb = await _makeTinyPreviewThumb(f);

      final docRef = _libraryCol(uid).doc('img_${elem.id}');
      // Put heavy full-res bytes in `payload/bin` sub-doc; parent doc keeps ONLY tiny ~4 KB preview!
      await _writeBinaryDoc(
        docRef: docRef.collection('payload').doc('bin'),
        meta: {'ext': prepared.ext},
        bytes: prepared.bytes,
      );
      await docRef.set({
        'kind': 'image',
        'id': elem.id,
        'name': elem.name,
        'pixelW': elem.pixelW,
        'pixelH': elem.pixelH,
        'aspectRatio': elem.aspectRatio,
        'category': elem.category,
        'ext': prepared.ext,
        if (tinyThumb != null) 'thumbB64': base64Encode(tinyThumb.bytes),
        if (tinyThumb != null) 'thumbExt': tinyThumb.ext,
        'createdAt': elem.createdAt.toIso8601String(),
        'syncedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('AccountDataCloudSync: _uploadCustomElement error: $e');
    }
  }

  /// Downloads ONE custom element's full-res image on demand when the user taps to insert it.
  static Future<String?> downloadCustomElementOnDemand(
    CustomElementAsset elem, {
    required String expectedScope,
  }) async {
    final uid = _activeUid;
    if (uid == null) return null;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final libDir = Directory('${docs.path}/warda_cloud_library/$expectedScope');
      if (!await libDir.exists()) {
        await libDir.create(recursive: true);
      }
      for (final ext in const ['png', 'jpg']) {
        final existing = File('${libDir.path}/elem_${elem.id}.$ext');
        if (await existing.exists() && await existing.length() > 0) {
          return existing.path;
        }
      }

      final docRef = _libraryCol(uid).doc('img_${elem.id}');
      final payloadSnap = await docRef.collection('payload').doc('bin').get();
      Uint8List? bytes;
      String ext = 'png';
      if (payloadSnap.exists && payloadSnap.data() != null) {
        final pd = payloadSnap.data()!;
        ext = ((pd['ext'] as String?) ?? 'png') == 'jpg' ? 'jpg' : 'png';
        bytes = await _readBinaryDoc(payloadSnap.reference, pd);
      } else {
        final parentSnap = await docRef.get();
        if (parentSnap.exists && parentSnap.data() != null) {
          final d = parentSnap.data()!;
          ext = ((d['ext'] as String?) ?? 'png') == 'jpg' ? 'jpg' : 'png';
          bytes = await _readBinaryDoc(docRef, d);
        }
      }
      if (bytes == null || bytes.isEmpty) return null;
      final target = File('${libDir.path}/elem_${elem.id}.$ext');
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      return target.path;
    } catch (e) {
      debugPrint('AccountDataCloudSync: downloadCustomElementOnDemand error: $e');
      return null;
    }
  }

  /// Downloads ONE canvas favorite's images on demand when the user taps to insert it.
  static Future<FavoriteCanvasItem?> downloadCanvasFavoriteOnDemand(
    FavoriteCanvasItem fav, {
    required String expectedScope,
  }) async {
    final uid = _activeUid;
    if (uid == null) return null;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final libDir = Directory('${docs.path}/warda_cloud_library/$expectedScope');
      if (!await libDir.exists()) {
        await libDir.create(recursive: true);
      }
      final docRef = _libraryCol(uid).doc('fav_${fav.id}');
      final hydratedLayers = <EditorLayer>[];

      for (final layer in fav.layers) {
        final imgToken = layer.imagePath;
        if (layer.type == LayerType.image &&
            imgToken != null &&
            imgToken.startsWith('cloud://fav_img/')) {
          final imgKey = imgToken.substring('cloud://fav_img/'.length);
          String? localPath;
          for (final ext in const ['png', 'jpg']) {
            final existing =
                File('${libDir.path}/fav_${fav.id}_$imgKey.$ext');
            if (await existing.exists() && await existing.length() > 0) {
              localPath = existing.path;
              break;
            }
          }
          if (localPath == null) {
            final imgDoc =
                await docRef.collection('images').doc(imgKey).get();
            if (imgDoc.exists && imgDoc.data() != null) {
              final imgData = imgDoc.data()!;
              final ext = ((imgData['ext'] as String?) ?? 'png') == 'jpg'
                  ? 'jpg'
                  : 'png';
              final bytes = await _readBinaryDoc(imgDoc.reference, imgData);
              if (bytes != null && bytes.isNotEmpty) {
                final target =
                    File('${libDir.path}/fav_${fav.id}_$imgKey.$ext');
                final tmp = File('${target.path}.tmp');
                await tmp.writeAsBytes(bytes, flush: true);
                await tmp.rename(target.path);
                localPath = target.path;
              }
            }
          }
          hydratedLayers.add(
            localPath != null
                ? layer.copyWith(
                    imagePath: localPath,
                    fullResImagePath: localPath,
                  )
                : layer,
          );
        } else {
          hydratedLayers.add(layer);
        }
      }
      return fav.copyWith(layers: hydratedLayers);
    } catch (e) {
      debugPrint(
          'AccountDataCloudSync: downloadCanvasFavoriteOnDemand error: $e');
      return null;
    }
  }

  static Future<void> _uploadCanvasFavorite(
      String uid, FavoriteCanvasItem fav) async {
    try {
      final docRef = _libraryCol(uid).doc('fav_${fav.id}');
      final clonedLayers = <Map<String, dynamic>>[];

      for (int i = 0; i < fav.layers.length; i++) {
        final l = fav.layers[i];
        final j = l.toJson();
        if (l.type == LayerType.image &&
            l.imagePath != null &&
            l.imagePath!.isNotEmpty) {
          final f = File(l.imagePath!);
          if (await f.exists()) {
            final prepared = await _compressImageForCloud(f);
            if (prepared != null) {
              final imgKey = 'layer_$i';
              await _writeBinaryDoc(
                docRef: docRef.collection('images').doc(imgKey),
                meta: {'ext': prepared.ext},
                bytes: prepared.bytes,
              );
              j['imagePath'] = 'cloud://fav_img/$imgKey';
              j['fullResImagePath'] = 'cloud://fav_img/$imgKey';
            }
          }
        }
        clonedLayers.add(j);
      }

      await docRef.set({
        'kind': 'favorite',
        'id': fav.id,
        'name': fav.name,
        'category': fav.category,
        'layersJson': jsonEncode(clonedLayers),
        'createdAt': fav.createdAt.toIso8601String(),
        'syncedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('AccountDataCloudSync: _uploadCanvasFavorite error: $e');
    }
  }

  static Future<void> _syncCustomLibrary(
    Ref ref,
    String uid, {
    required String expectedScope,
    required bool Function() isStillValid,
  }) async {
    final snap = await _libraryCol(uid).get();
    if (!isStillValid()) return;

    final localState = ref.read(customAssetsProvider);
    final localElemIds = {for (final e in localState.elements) e.id};
    final localFavIds = {for (final f in localState.favorites) f.id};
    final cloudDocIds = <String>{};

    final restoredElements = <CustomElementAsset>[];
    final restoredFavorites = <FavoriteCanvasItem>[];

    final docs = await getApplicationDocumentsDirectory();
    final libDir = Directory('${docs.path}/warda_cloud_library/$expectedScope');
    if (!await libDir.exists()) {
      await libDir.create(recursive: true);
    }

    for (final doc in snap.docs) {
      if (!isStillValid()) return;
      cloudDocIds.add(doc.id);
      final data = doc.data();
      final kind = data['kind'] as String?;

      if (kind == 'image') {
        final id = (data['id'] as String?) ?? doc.id.replaceFirst('img_', '');
        if (localElemIds.contains(id)) continue;
        try {
          final ext = ((data['ext'] as String?) ?? 'png') == 'jpg' ? 'jpg' : 'png';
          // Check if full-res already cached locally; otherwise save ONLY tiny ~4 KB preview thumb!
          final cachedFull = File('${libDir.path}/elem_$id.$ext');
          String filePath = 'cloud://elem/$id';
          if (await cachedFull.exists() && await cachedFull.length() > 0) {
            filePath = cachedFull.path;
          }

          String? previewPath;
          final thumbB64 = data['thumbB64'] as String?;
          if (thumbB64 != null && thumbB64.isNotEmpty) {
            final tExt =
                ((data['thumbExt'] as String?) ?? 'png') == 'jpg' ? 'jpg' : 'png';
            final thumbFile = File('${libDir.path}/thumb_elem_$id.$tExt');
            if (!await thumbFile.exists()) {
              await thumbFile.writeAsBytes(base64Decode(thumbB64), flush: true);
            }
            previewPath = thumbFile.path;
          }

          restoredElements.add(
            CustomElementAsset(
              id: id,
              name: (data['name'] as String?) ?? 'Element',
              filePath: filePath,
              previewPath: previewPath,
              pixelW: (data['pixelW'] as num?)?.toInt() ?? 500,
              pixelH: (data['pixelH'] as num?)?.toInt() ?? 500,
              aspectRatio: (data['aspectRatio'] as num?)?.toDouble() ?? 1.0,
              category: (data['category'] as String?) ?? 'element',
              createdAt:
                  DateTime.tryParse((data['createdAt'] as String?) ?? '') ??
                      DateTime.now(),
            ),
          );
        } catch (_) {}
      } else if (kind == 'favorite') {
        final id = (data['id'] as String?) ?? doc.id.replaceFirst('fav_', '');
        if (localFavIds.contains(id)) continue;
        try {
          final layersRaw = data['layersJson'] as String?;
          if (layersRaw == null || layersRaw.isEmpty) continue;
          final rawList = jsonDecode(layersRaw) as List<dynamic>;
          final layers = <EditorLayer>[];
          for (final item in rawList.whereType<Map>()) {
            final j = Map<String, dynamic>.from(item);
            // Lazy mode: if already cached on disk use it, otherwise keep `cloud://fav_img/...`
            // so ZERO heavy images download until the user actually taps this favorite!
            final imgToken = j['imagePath'] as String?;
            if (imgToken != null && imgToken.startsWith('cloud://fav_img/')) {
              final imgKey = imgToken.substring('cloud://fav_img/'.length);
              for (final ext in const ['png', 'jpg']) {
                final cached = File('${libDir.path}/fav_${id}_$imgKey.$ext');
                if (await cached.exists() && await cached.length() > 0) {
                  j['imagePath'] = cached.path;
                  j['fullResImagePath'] = cached.path;
                  break;
                }
              }
            }
            layers.add(EditorLayer.fromJson(j));
          }
          if (layers.isNotEmpty) {
            restoredFavorites.add(
              FavoriteCanvasItem(
                id: id,
                name: (data['name'] as String?) ?? 'Favorite',
                category: (data['category'] as String?) ?? 'element',
                layers: layers,
                createdAt:
                    DateTime.tryParse((data['createdAt'] as String?) ?? '') ??
                        DateTime.now(),
              ),
            );
          }
        } catch (_) {}
      }
    }

    if ((restoredElements.isNotEmpty || restoredFavorites.isNotEmpty) &&
        isStillValid()) {
      await ref.read(customAssetsProvider.notifier).mergeFromCloud(
            expectedScope: expectedScope,
            cloudElements: restoredElements,
            cloudFavorites: restoredFavorites,
          );
    }

    // Upload any local (non-cloud-pending) elements/favorites not yet in cloud
    for (final le in localState.elements) {
      if (!isStillValid()) return;
      if (!le.isCloudPending && !cloudDocIds.contains('img_${le.id}')) {
        await _uploadCustomElement(uid, le);
      }
    }
    for (final lf in localState.favorites) {
      if (!isStillValid()) return;
      if (!lf.isCloudPending && !cloudDocIds.contains('fav_${lf.id}')) {
        await _uploadCanvasFavorite(uid, lf);
      }
    }
  }

  // ==================== BINARY CHUNKED FIRESTORE HELPERS ====================

  static Future<void> _writeBinaryDoc({
    required DocumentReference<Map<String, dynamic>> docRef,
    required Map<String, dynamic> meta,
    required Uint8List bytes,
  }) async {
    final b64 = base64Encode(bytes);
    if (b64.length <= _chunkCharLimit) {
      await docRef.set({
        ...meta,
        'byteLength': bytes.length,
        'chunkCount': 1,
        'data': b64,
        'syncedAt': FieldValue.serverTimestamp(),
      });
      return;
    }
    final chunks = <String>[];
    for (int i = 0; i < b64.length; i += _chunkCharLimit) {
      final end = (i + _chunkCharLimit < b64.length)
          ? i + _chunkCharLimit
          : b64.length;
      chunks.add(b64.substring(i, end));
    }
    for (int i = 0; i < chunks.length; i++) {
      await docRef.collection('chunks').doc('c_$i').set({
        'index': i,
        'data': chunks[i],
      });
    }
    await docRef.set({
      ...meta,
      'byteLength': bytes.length,
      'chunkCount': chunks.length,
      'syncedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<Uint8List?> _readBinaryDoc(
    DocumentReference<Map<String, dynamic>> docRef,
    Map<String, dynamic> data,
  ) async {
    final chunkCount = (data['chunkCount'] as num?)?.toInt() ?? 1;
    String b64;
    if (chunkCount <= 1) {
      b64 = (data['data'] as String?) ?? '';
    } else {
      final snap = await docRef.collection('chunks').orderBy('index').get();
      final sb = StringBuffer();
      for (final c in snap.docs) {
        sb.write((c.data()['data'] as String?) ?? '');
      }
      b64 = sb.toString();
    }
    if (b64.isEmpty) return null;
    return base64Decode(b64);
  }

  static Future<void> _deleteDocWithChunks(
    DocumentReference<Map<String, dynamic>> docRef,
  ) async {
    try {
      final chunks = await docRef.collection('chunks').get();
      for (final c in chunks.docs) {
        await c.reference.delete();
      }
      final payloads = await docRef.collection('payload').get();
      for (final p in payloads.docs) {
        await _deleteDocWithChunks(p.reference);
      }
      final images = await docRef.collection('images').get();
      for (final im in images.docs) {
        await _deleteDocWithChunks(im.reference);
      }
      await docRef.delete();
    } catch (_) {}
  }

  /// Generates a tiny <= 160px preview thumbnail (~4-8 KB) in a background isolate
  /// so users see every custom element immediately on login without ever stalling UI!
  static Future<({String ext, Uint8List bytes})?> _makeTinyPreviewThumb(
      File file) async {
    final res = await compute(_makeTinyPreviewThumbIsolate, file.path);
    if (res == null) return null;
    return (
      ext: res['ext'] as String,
      bytes: res['bytes'] as Uint8List,
    );
  }

  static Future<({String ext, Uint8List bytes})?> _compressImageForCloud(
      File file) async {
    final res = await compute(_compressAccountImageIsolate, file.path);
    if (res == null) return null;
    return (
      ext: res['ext'] as String,
      bytes: res['bytes'] as Uint8List,
    );
  }
}
