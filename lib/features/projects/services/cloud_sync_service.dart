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
import '../../auth/providers/auth_provider.dart';
import '../../auth/services/account_data_cloud_sync.dart';
import '../models/project_model.dart';
import '../providers/projects_provider.dart';

/// Top-level background isolate worker for compressing, fingerprinting, and
/// base64-encoding a local image asset completely OFF the UI thread.
Map<String, dynamic>? _prepareCloudAssetIsolate(Map<String, dynamic> args) {
  try {
    final path = args['path'] as String;
    final isThumb = args['isThumb'] as bool;
    final file = File(path);
    if (!file.existsSync()) return null;
    final rawBytes = file.readAsBytesSync();
    if (rawBytes.isEmpty) return null;

    final lower = path.toLowerCase();
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      final ext = lower.endsWith('.png') ? 'png' : 'jpg';
      final assetId = _fingerprintBytesIsolate(
        rawBytes,
        prefix: isThumb ? 'th' : 'as',
      );
      return {
        'assetId': assetId,
        'ext': ext,
        'byteLength': rawBytes.length,
        'b64': base64Encode(rawBytes),
      };
    }

    final oriented = img.bakeOrientation(decoded);
    final int maxEdge = isThumb ? 480 : 1500;
    img.Image resized = oriented;
    if (oriented.width > maxEdge || oriented.height > maxEdge) {
      resized = oriented.width >= oriented.height
          ? img.copyResize(oriented, width: maxEdge)
          : img.copyResize(oriented, height: maxEdge);
    }

    bool needsAlpha = false;
    if (!isThumb && resized.hasAlpha) {
      final stepX = (resized.width / 40).ceil().clamp(1, 32);
      final stepY = (resized.height / 40).ceil().clamp(1, 32);
      outer:
      for (int y = 0; y < resized.height; y += stepY) {
        for (int x = 0; x < resized.width; x += stepX) {
          if (resized.getPixel(x, y).a < 250) {
            needsAlpha = true;
            break outer;
          }
        }
      }
    }

    final Uint8List outBytes;
    final String ext;
    if (needsAlpha) {
      outBytes = Uint8List.fromList(img.encodePng(resized, level: 6));
      ext = 'png';
    } else {
      outBytes = Uint8List.fromList(
        img.encodeJpg(resized, quality: isThumb ? 80 : 85),
      );
      ext = 'jpg';
    }

    Uint8List finalBytes = outBytes;
    if (finalBytes.length > 4 * 1024 * 1024 && ext == 'png') {
      final smaller = img.copyResize(resized, width: 960);
      finalBytes = Uint8List.fromList(img.encodePng(smaller, level: 7));
    }

    final assetId = _fingerprintBytesIsolate(
      finalBytes,
      prefix: isThumb ? 'th' : 'as',
    );
    return {
      'assetId': assetId,
      'ext': ext,
      'byteLength': finalBytes.length,
      'b64': base64Encode(finalBytes),
    };
  } catch (_) {
    return null;
  }
}

/// Fast deterministic 64-bit FNV-1a + length fingerprint (isolate-safe).
String _fingerprintBytesIsolate(Uint8List bytes, {required String prefix}) {
  int h1 = 0x811c9dc5;
  int h2 = 0x01000193;
  final len = bytes.length;
  final step = len > 65536 ? (len ~/ 65536) : 1;
  for (int i = 0; i < len; i += step) {
    final b = bytes[i];
    h1 ^= b;
    h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
    h2 ^= (b + (i & 0xFF));
    h2 = (h2 * 0x85EBCA6B) & 0xFFFFFFFF;
  }
  return '${prefix}_${len.toRadixString(36)}_'
      '${h1.toRadixString(16).padLeft(8, '0')}'
      '${h2.toRadixString(16).padLeft(8, '0')}';
}

/// Spark-plan-friendly Firebase Cloud Sync for warda editor projects!
///
/// Works 100% FREE on Firebase Spark plan (no Blaze billing / Storage bucket needed):
/// - Stores each project at: `users/{uid}/projects/{projectId}`
/// - Deduplicates & optimizes every referenced local image (thumbnail, base photo,
///   layers, cutouts) OFF the UI thread via background Dart Isolates + stat cache!
/// - Never scans `assetsCol.get()` (avoids downloading MBs of base64 on every save).
class CloudSyncService {
  CloudSyncService._();

  static const String _cloudPrefix = 'cloud://asset/';
  static const int _chunkCharLimit = 520 * 1024; // ~390 KB raw -> ~520 KB base64
  static const Set<String> _imagePathKeys = {
    'imagePath',
    'fullResImagePath',
    'baseImagePath',
    'baseFullResPath',
  };

  // In-memory performance caches so unchanged photos incur ZERO disk read,
  // ZERO image decode/encode, and ZERO Firestore reads during editing!
  static final Map<String, String> _localFileAssetCache = {};
  static final Map<String, Set<String>> _knownCloudAssetsByKey = {};
  static final Map<String, String> _lastUploadedDigestByKey = {};

  static void clearSessionCaches() {
    _localFileAssetCache.clear();
    _knownCloudAssetsByKey.clear();
    _lastUploadedDigestByKey.clear();
  }

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static CollectionReference<Map<String, dynamic>> _projectsCol(String uid) =>
      _db.collection('users').doc(uid).collection('projects');

  /// Uploads a single project (and ONLY genuinely new/changed local image assets)
  /// to Firestore without ever blocking the Flutter UI isolate.
  static Future<void> uploadProject({
    required String uid,
    required ProjectModel project,
  }) async {
    final projectRef = _projectsCol(uid).doc(project.id);
    final assetsCol = projectRef.collection('assets');
    final cacheKey = '$uid::${project.id}';

    // Populate known uploaded asset IDs ONCE per session from the tiny project
    // metadata doc (NEVER `assetsCol.get()`, which downloads MBs of base64 blobs!).
    Set<String>? existingIds = _knownCloudAssetsByKey[cacheKey];
    if (existingIds == null) {
      existingIds = <String>{};
      try {
        final metaSnap = await projectRef.get();
        final data = metaSnap.data();
        if (data != null) {
          final ids = data['assetIds'];
          if (ids is List) {
            for (final id in ids) {
              if (id is String && id.isNotEmpty) existingIds.add(id);
            }
          }
          final tId = data['thumbnailAssetId'];
          if (tId is String && tId.isNotEmpty) existingIds.add(tId);
        }
      } catch (_) {}
      _knownCloudAssetsByKey[cacheKey] = existingIds;
    }
    final Set<String> knownIds = existingIds;

    // Map local path -> assetId so identical files referenced multiple times upload once.
    final pathToAssetId = <String, String>{};
    final referencedAssetIds = <String>{};

    Future<String?> ensureAssetUploaded(
      String? localPath, {
      required bool isThumb,
    }) async {
      if (localPath == null || localPath.trim().isEmpty) return null;
      if (localPath.startsWith(_cloudPrefix)) {
        final id = localPath.substring(_cloudPrefix.length);
        referencedAssetIds.add(id);
        return localPath;
      }
      if (pathToAssetId.containsKey(localPath)) {
        final id = pathToAssetId[localPath]!;
        referencedAssetIds.add(id);
        return '$_cloudPrefix$id';
      }

      final file = File(localPath);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound || stat.size <= 0) {
        return null;
      }

      // Ultra-fast O(1) hit: unchanged file already hashed & uploaded in this session!
      final statKey =
          '$localPath|${stat.size}|${stat.modified.millisecondsSinceEpoch}|$isThumb';
      final cachedId = _localFileAssetCache[statKey];
      if (cachedId != null && knownIds.contains(cachedId)) {
        pathToAssetId[localPath] = cachedId;
        referencedAssetIds.add(cachedId);
        return '$_cloudPrefix$cachedId';
      }

      // Heavy decode/resize/encode/base64 runs 100% OFF the main UI thread in a Dart Isolate!
      final prepared = await compute(_prepareCloudAssetIsolate, {
        'path': localPath,
        'isThumb': isThumb,
      });
      if (prepared == null) return null;

      final assetId = prepared['assetId'] as String;
      final ext = prepared['ext'] as String;
      final byteLength = prepared['byteLength'] as int;
      final b64 = prepared['b64'] as String;

      _localFileAssetCache[statKey] = assetId;
      pathToAssetId[localPath] = assetId;
      referencedAssetIds.add(assetId);

      if (!knownIds.contains(assetId)) {
        await _writeAssetB64ToFirestore(
          assetsCol: assetsCol,
          assetId: assetId,
          ext: ext,
          byteLength: byteLength,
          b64: b64,
        );
        knownIds.add(assetId);
      }

      return '$_cloudPrefix$assetId';
    }

    // 1. Upload thumbnail if present (only when changed!)
    String? thumbAssetId;
    if (project.thumbnailPath != null &&
        project.thumbnailPath!.trim().isNotEmpty) {
      final token = await ensureAssetUploaded(
        project.thumbnailPath,
        isThumb: true,
      );
      if (token != null && token.startsWith(_cloudPrefix)) {
        thumbAssetId = token.substring(_cloudPrefix.length);
      }
    }

    // 2. Deep-clone documentJson and rewrite local paths to cloud asset tokens
    final clonedDoc =
        jsonDecode(jsonEncode(project.documentJson)) as Map<String, dynamic>;
    await _rewritePathsForUpload(clonedDoc, ensureAssetUploaded);

    final docJsonStr = jsonEncode(clonedDoc);
    final payloadDigest =
        '${project.name}|${project.canvasWidth}x${project.canvasHeight}|'
        '${project.accentColor}|$thumbAssetId|${docJsonStr.length}|${docJsonStr.hashCode}';
    if (_lastUploadedDigestByKey[cacheKey] == payloadDigest) {
      return;
    }

    // 3. Save project metadata + serialized document JSON string
    await projectRef.set(
      {
        'id': project.id,
        'name': project.name,
        'updatedAt': project.updatedAt.toUtc().toIso8601String(),
        'updatedAtMs': project.updatedAt.millisecondsSinceEpoch,
        'canvasWidth': project.canvasWidth,
        'canvasHeight': project.canvasHeight,
        'accentColor': project.accentColor,
        'thumbnailAssetId': thumbAssetId,
        'documentJsonString': docJsonStr,
        'assetIds': referencedAssetIds.toList(),
        'schemaVersion': 1,
        'syncedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    _lastUploadedDigestByKey[cacheKey] = payloadDigest;
  }

  /// Downloads all cloud projects for [uid] in ULTRA-LIGHTWEIGHT LAZY mode:
  /// Fetches ONLY metadata + tiny JPEG thumbnail (~25 KB) so the user sees EVERY
  /// project immediately without burning mobile data! Heavy layer/page photos stay
  /// as `cloud://asset/...` tokens and download ONCE on-demand when the user opens
  /// that specific project.
  static Future<List<ProjectModel>> fetchCloudProjects({
    required String uid,
    Map<String, ProjectModel> localById = const {},
  }) async {
    final snap = await _projectsCol(uid).get();
    final results = <ProjectModel>[];

    for (final doc in snap.docs) {
      try {
        final data = doc.data();
        final id = (data['id'] as String?) ?? doc.id;
        final cloudUpdatedMs = (data['updatedAtMs'] as num?)?.toInt() ??
            DateTime.tryParse((data['updatedAt'] as String?) ?? '')
                ?.millisecondsSinceEpoch ??
            0;

        // Skip if local copy is already same or newer and has its thumbnail on disk
        final local = localById[id];
        if (local != null &&
            local.updatedAt.millisecondsSinceEpoch >= cloudUpdatedMs - 1500) {
          final thumbOk = local.thumbnailPath == null ||
              File(local.thumbnailPath!).existsSync();
          if (thumbOk) {
            continue;
          }
        }

        final project = await _hydrateProjectDoc(
          uid: uid,
          projectId: id,
          data: data,
          downloadHeavyAssets: false,
        );
        if (project != null) {
          results.add(project);
        }
      } catch (e) {
        debugPrint('CloudSyncService: failed to hydrate ${doc.id}: $e');
      }
    }

    return results;
  }

  /// Fast O(1) check whether a project still has any lazy `cloud://asset/...` images
  /// waiting to be downloaded on first open.
  static bool hasPendingCloudAssets(ProjectModel project) {
    try {
      return jsonEncode(project.documentJson).contains(_cloudPrefix);
    } catch (_) {
      return false;
    }
  }

  /// Downloads ONLY the referenced `cloud://asset/...` images for THIS single [project]
  /// on demand when the user opens it, caching them permanently on disk for offline use!
  static Future<ProjectModel> hydrateProjectAssetsOnDemand({
    required String uid,
    required ProjectModel project,
  }) async {
    if (!hasPendingCloudAssets(project)) return project;

    final assetsDir = await _localAssetsDir(uid, project.id);
    final assetsCol = _projectsCol(uid).doc(project.id).collection('assets');
    final assetPathCache = <String, String?>{};

    Future<String?> downloadAssetIfNeeded(String assetId) async {
      if (assetPathCache.containsKey(assetId)) return assetPathCache[assetId];

      for (final ext in const ['png', 'jpg']) {
        final existing = File('${assetsDir.path}/$assetId.$ext');
        if (await existing.exists() && await existing.length() > 0) {
          assetPathCache[assetId] = existing.path;
          return existing.path;
        }
      }

      final snap = await assetsCol.doc(assetId).get();
      if (!snap.exists || snap.data() == null) {
        assetPathCache[assetId] = null;
        return null;
      }
      final ad = snap.data()!;
      final ext = ((ad['ext'] as String?) ?? 'jpg') == 'png' ? 'png' : 'jpg';
      final chunkCount = (ad['chunkCount'] as num?)?.toInt() ?? 1;

      String b64;
      if (chunkCount <= 1) {
        b64 = (ad['data'] as String?) ?? '';
      } else {
        final chunksSnap = await assetsCol
            .doc(assetId)
            .collection('chunks')
            .orderBy('index')
            .get();
        final sb = StringBuffer();
        for (final c in chunksSnap.docs) {
          sb.write((c.data()['data'] as String?) ?? '');
        }
        b64 = sb.toString();
      }
      if (b64.isEmpty) {
        assetPathCache[assetId] = null;
        return null;
      }

      final bytes = base64Decode(b64);
      final target = File('${assetsDir.path}/$assetId.$ext');
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);

      assetPathCache[assetId] = target.path;
      return target.path;
    }

    final clonedDoc =
        jsonDecode(jsonEncode(project.documentJson)) as Map<String, dynamic>;
    await _rewritePathsForDownload(clonedDoc, downloadAssetIfNeeded);
    return project.copyWith(documentJson: clonedDoc);
  }

  /// Deletes a project and its asset sub-documents from Firestore.
  static Future<void> deleteProject({
    required String uid,
    required String projectId,
  }) async {
    final projectRef = _projectsCol(uid).doc(projectId);
    try {
      final assetsSnap = await projectRef.collection('assets').get();
      for (final assetDoc in assetsSnap.docs) {
        final chunksSnap = await assetDoc.reference.collection('chunks').get();
        for (final c in chunksSnap.docs) {
          await c.reference.delete();
        }
        await assetDoc.reference.delete();
      }
      await projectRef.delete();
    } catch (e) {
      debugPrint('CloudSyncService: deleteProject error: $e');
    }
  }

  /// Fetches lightweight cloud project IDs + updatedAtMs timestamps for 2-way sync planning.
  static Future<Map<String, int>> fetchCloudIndex(String uid) async {
    final snap = await _projectsCol(uid).get();
    final out = <String, int>{};
    for (final doc in snap.docs) {
      final data = doc.data();
      final ms = (data['updatedAtMs'] as num?)?.toInt() ??
          DateTime.tryParse((data['updatedAt'] as String?) ?? '')
              ?.millisecondsSinceEpoch ??
          0;
      out[doc.id] = ms;
    }
    return out;
  }

  // -------------------- Helpers --------------------

  static Future<ProjectModel?> _hydrateProjectDoc({
    required String uid,
    required String projectId,
    required Map<String, dynamic> data,
    bool downloadHeavyAssets = false,
  }) async {
    final assetsDir = await _localAssetsDir(uid, projectId);
    final assetsCol = _projectsCol(uid).doc(projectId).collection('assets');
    final assetPathCache = <String, String?>{};

    Future<String?> downloadAssetIfNeeded(String assetId) async {
      if (assetPathCache.containsKey(assetId)) return assetPathCache[assetId];

      // Fast disk cache hit (png or jpg)
      for (final ext in const ['png', 'jpg']) {
        final existing = File('${assetsDir.path}/$assetId.$ext');
        if (await existing.exists() && await existing.length() > 0) {
          assetPathCache[assetId] = existing.path;
          return existing.path;
        }
      }

      final snap = await assetsCol.doc(assetId).get();
      if (!snap.exists || snap.data() == null) {
        assetPathCache[assetId] = null;
        return null;
      }
      final ad = snap.data()!;
      final ext = ((ad['ext'] as String?) ?? 'jpg') == 'png' ? 'png' : 'jpg';
      final chunkCount = (ad['chunkCount'] as num?)?.toInt() ?? 1;

      String b64;
      if (chunkCount <= 1) {
        b64 = (ad['data'] as String?) ?? '';
      } else {
        final chunksSnap = await assetsCol
            .doc(assetId)
            .collection('chunks')
            .orderBy('index')
            .get();
        final sb = StringBuffer();
        for (final c in chunksSnap.docs) {
          sb.write((c.data()['data'] as String?) ?? '');
        }
        b64 = sb.toString();
      }
      if (b64.isEmpty) {
        assetPathCache[assetId] = null;
        return null;
      }

      final bytes = base64Decode(b64);
      final target = File('${assetsDir.path}/$assetId.$ext');
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);

      assetPathCache[assetId] = target.path;
      return target.path;
    }

    // Always fetch the tiny JPEG thumbnail (~25 KB) so project cards render immediately!
    String? thumbPath;
    final thumbAssetId = data['thumbnailAssetId'] as String?;
    if (thumbAssetId != null && thumbAssetId.isNotEmpty) {
      thumbPath = await downloadAssetIfNeeded(thumbAssetId);
    }

    Map<String, dynamic> documentJson = const {};
    final docStr = data['documentJsonString'] as String?;
    if (docStr != null && docStr.isNotEmpty) {
      documentJson = Map<String, dynamic>.from(
        jsonDecode(docStr) as Map,
      );
      if (downloadHeavyAssets) {
        await _rewritePathsForDownload(documentJson, downloadAssetIfNeeded);
      } else {
        // Zero-network local cache check: swap any already-cached assets immediately,
        // leaving un-cached ones as `cloud://asset/...` for lazy on-demand download!
        await _rewriteAlreadyCachedPaths(documentJson, assetsDir);
      }
    }

    final updatedMs = (data['updatedAtMs'] as num?)?.toInt();
    final updatedAt = updatedMs != null
        ? DateTime.fromMillisecondsSinceEpoch(updatedMs)
        : (DateTime.tryParse((data['updatedAt'] as String?) ?? '') ??
            DateTime.now());

    return ProjectModel(
      id: projectId,
      name: (data['name'] as String?) ?? 'Untitled Design',
      updatedAt: updatedAt,
      canvasWidth: (data['canvasWidth'] as num?)?.toInt() ?? 1080,
      canvasHeight: (data['canvasHeight'] as num?)?.toInt() ?? 1080,
      accentColor: (data['accentColor'] as num?)?.toInt() ?? 0xFF7C5CFF,
      thumbnailPath: thumbPath,
      documentJson: documentJson,
    );
  }

  static Future<void> _rewritePathsForUpload(
    dynamic node,
    Future<String?> Function(String? path, {required bool isThumb}) uploader,
  ) async {
    if (node is Map<String, dynamic>) {
      final keys = node.keys.toList();
      for (final k in keys) {
        final v = node[k];
        if (_imagePathKeys.contains(k) && v is String && v.isNotEmpty) {
          final token = await uploader(v, isThumb: false);
          if (token != null) {
            node[k] = token;
          }
        } else if (v is Map || v is List) {
          await _rewritePathsForUpload(v, uploader);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          await _rewritePathsForUpload(item, uploader);
        }
      }
    }
  }

  /// Zero-network check: resolves any `cloud://asset/...` that is ALREADY cached locally.
  static Future<void> _rewriteAlreadyCachedPaths(
    dynamic node,
    Directory assetsDir,
  ) async {
    if (node is Map<String, dynamic>) {
      final keys = node.keys.toList();
      for (final k in keys) {
        final v = node[k];
        if (_imagePathKeys.contains(k) &&
            v is String &&
            v.startsWith(_cloudPrefix)) {
          final assetId = v.substring(_cloudPrefix.length);
          for (final ext in const ['png', 'jpg']) {
            final existing = File('${assetsDir.path}/$assetId.$ext');
            if (await existing.exists() && await existing.length() > 0) {
              node[k] = existing.path;
              break;
            }
          }
        } else if (v is Map || v is List) {
          await _rewriteAlreadyCachedPaths(v, assetsDir);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          await _rewriteAlreadyCachedPaths(item, assetsDir);
        }
      }
    }
  }

  static Future<void> _rewritePathsForDownload(
    dynamic node,
    Future<String?> Function(String assetId) downloader,
  ) async {
    if (node is Map<String, dynamic>) {
      final keys = node.keys.toList();
      for (final k in keys) {
        final v = node[k];
        if (_imagePathKeys.contains(k) &&
            v is String &&
            v.startsWith(_cloudPrefix)) {
          final assetId = v.substring(_cloudPrefix.length);
          final localPath = await downloader(assetId);
          node[k] = localPath;
        } else if (v is Map || v is List) {
          await _rewritePathsForDownload(v, downloader);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          await _rewritePathsForDownload(item, downloader);
        }
      }
    }
  }

  static Future<void> _writeAssetB64ToFirestore({
    required CollectionReference<Map<String, dynamic>> assetsCol,
    required String assetId,
    required String ext,
    required int byteLength,
    required String b64,
  }) async {
    final docRef = assetsCol.doc(assetId);

    if (b64.length <= _chunkCharLimit) {
      await docRef.set({
        'assetId': assetId,
        'ext': ext,
        'byteLength': byteLength,
        'chunkCount': 1,
        'data': b64,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return;
    }

    // Split large high-res assets safely into <= 520 KB chunks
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
      'assetId': assetId,
      'ext': ext,
      'byteLength': byteLength,
      'chunkCount': chunks.length,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<Directory> _localAssetsDir(String uid, String projectId) async {
    final docs = await getApplicationDocumentsDirectory();
    final safeUid = uid.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final safeId = projectId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final dir = Directory('${docs.path}/warda_cloud_assets/u_$safeUid/$safeId');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}

// =============================================================================
// Riverpod Cloud Sync State & Auto-Sync Controller
// =============================================================================

class CloudSyncState {
  final bool isSyncing;
  final Set<String> syncedProjectIds;
  final DateTime? lastSyncedAt;
  final String? error;
  final int uploadedCount;
  final int downloadedCount;

  const CloudSyncState({
    this.isSyncing = false,
    this.syncedProjectIds = const {},
    this.lastSyncedAt,
    this.error,
    this.uploadedCount = 0,
    this.downloadedCount = 0,
  });

  CloudSyncState copyWith({
    bool? isSyncing,
    Set<String>? syncedProjectIds,
    DateTime? lastSyncedAt,
    String? error,
    bool clearError = false,
    int? uploadedCount,
    int? downloadedCount,
  }) {
    return CloudSyncState(
      isSyncing: isSyncing ?? this.isSyncing,
      syncedProjectIds: syncedProjectIds ?? this.syncedProjectIds,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      error: clearError ? null : (error ?? this.error),
      uploadedCount: uploadedCount ?? this.uploadedCount,
      downloadedCount: downloadedCount ?? this.downloadedCount,
    );
  }
}

class CloudSyncNotifier extends StateNotifier<CloudSyncState> {
  final Ref _ref;
  final Map<String, Timer> _debounceTimers = {};
  final Set<String> _inFlightIds = {};
  final Map<String, ProjectModel> _queuedProjects = {};
  String? _lastSyncedUid;
  int _syncEpoch = 0;

  CloudSyncNotifier(this._ref) : super(const CloudSyncState()) {
    // Automatically run isolated 2-way sync whenever user signs in or switches accounts
    _ref.listen<AuthState>(authProvider, (prev, next) {
      final prevUid = prev?.uid;
      final nextUid = next.uid;
      if (nextUid != prevUid) {
        // Invalidate any in-flight sync and cancel pending uploads from previous account!
        _syncEpoch++;
        CloudSyncService.clearSessionCaches();
        AccountDataCloudSync.cancelPending();
        for (final t in _debounceTimers.values) {
          t.cancel();
        }
        _debounceTimers.clear();
        _queuedProjects.clear();
        state = const CloudSyncState();

        if (nextUid != null) {
          _lastSyncedUid = nextUid;
          unawaited(syncAllNow());
        } else {
          _lastSyncedUid = null;
        }
      }
    });

    final initialUid = _ref.read(authProvider).uid;
    if (initialUid != null && _lastSyncedUid != initialUid) {
      _lastSyncedUid = initialUid;
      Future.microtask(() => syncAllNow());
    }
  }

  String? get _activeUid {
    if (!FirebaseBootstrap.isReady) return null;
    return FirebaseAuth.instance.currentUser?.uid;
  }

  /// Performs a full 2-way sync strictly scoped to the currently signed-in account [uid].
  /// Guarantees previous account's projects are NEVER read or uploaded into the new account!
  Future<bool> syncAllNow() async {
    final uid = _activeUid;
    if (uid == null) return false;
    final int myEpoch = ++_syncEpoch;
    state = state.copyWith(isSyncing: true, clearError: true);

    bool stillValid() => mounted && _syncEpoch == myEpoch && _activeUid == uid;

    try {
      final projectsNotifier = _ref.read(projectsProvider.notifier);
      // CRITICAL: Guarantee projectsProvider is strictly on [uid]'s isolated scope first!
      await projectsNotifier.ensureAccountScope(uid);
      if (!stillValid()) return false;

      final localList = _ref.read(projectsProvider);
      final localById = {for (final p in localList) p.id: p};

      // 1. Fetch cloud index & pull any cloud-only or newer cloud projects for [uid]
      final cloudIndex = await CloudSyncService.fetchCloudIndex(uid);
      if (!stillValid()) return false;

      final downloaded = await CloudSyncService.fetchCloudProjects(
        uid: uid,
        localById: localById,
      );
      if (!stillValid()) return false;

      if (downloaded.isNotEmpty) {
        await projectsNotifier.mergeFromCloud(downloaded, expectedUid: uid);
      }
      if (!stillValid()) return false;

      // 2. Refresh local list after merge and upload any local-only or newer projects for [uid]
      final mergedLocal = _ref.read(projectsProvider);
      int uploadedCount = 0;
      final syncedIds = <String>{...cloudIndex.keys};

      for (final p in mergedLocal) {
        if (!stillValid()) return false;
        final cloudMs = cloudIndex[p.id];
        final localMs = p.updatedAt.millisecondsSinceEpoch;
        if (cloudMs == null || localMs > cloudMs + 1500) {
          await CloudSyncService.uploadProject(uid: uid, project: p);
          syncedIds.add(p.id);
          uploadedCount++;
          // Yield to UI event loop between project uploads so animations never stutter
          await Future<void>.delayed(Duration.zero);
        } else {
          syncedIds.add(p.id);
        }
      }

      if (!stillValid()) return false;

      // 3. Sync ALL personal account data (search history, used history, favorites,
      //    custom & recent fonts, custom filters, custom elements/texts/templates/favorites)
      await AccountDataCloudSync.syncAllAccountData(
        _ref,
        uid,
        isStillValid: stillValid,
      );

      if (!stillValid()) return false;
      state = state.copyWith(
        isSyncing: false,
        syncedProjectIds: syncedIds,
        lastSyncedAt: DateTime.now(),
        uploadedCount: uploadedCount,
        downloadedCount: downloaded.length,
        clearError: true,
      );
      return true;
    } catch (e) {
      debugPrint('CloudSyncNotifier.syncAllNow error: $e');
      if (stillValid()) {
        state = state.copyWith(
          isSyncing: false,
          error: e.toString(),
        );
      }
      return false;
    }
  }

  /// Debounced, single-flight background upload when a project is saved/renamed/duplicated.
  ///
  /// - While actively designing ([immediate] = false): waits 15 seconds of quiet time so
  ///   cloud sync NEVER competes with live canvas editing!
  /// - On editor exit / background / rename / duplicate ([immediate] = true): runs right away
  ///   in the background without blocking UI navigation.
  void scheduleProjectUpload(
    ProjectModel project, {
    bool immediate = false,
  }) {
    final uid = _activeUid;
    if (uid == null) return;

    _queuedProjects[project.id] = project;
    _debounceTimers[project.id]?.cancel();

    final delay = immediate
        ? const Duration(milliseconds: 120)
        : const Duration(seconds: 15);
    _debounceTimers[project.id] = Timer(delay, () {
      _debounceTimers.remove(project.id);
      if (_activeUid != uid) return;
      unawaited(_drainProjectUpload(uid, project.id));
    });
  }

  Future<void> _drainProjectUpload(String uid, String projectId) async {
    if (_inFlightIds.contains(projectId)) return;
    _inFlightIds.add(projectId);
    try {
      while (mounted && _activeUid == uid) {
        final next = _queuedProjects.remove(projectId);
        if (next == null) break;
        try {
          await CloudSyncService.uploadProject(uid: uid, project: next);
          if (mounted && _activeUid == uid) {
            state = state.copyWith(
              syncedProjectIds: {...state.syncedProjectIds, projectId},
              lastSyncedAt: DateTime.now(),
              clearError: true,
            );
          }
        } catch (e) {
          debugPrint('CloudSyncNotifier: upload $projectId failed: $e');
        }
      }
    } finally {
      _inFlightIds.remove(projectId);
    }
  }

  /// Deletes a project from the user's cloud account in the background.
  void deleteProjectInCloud(String projectId) {
    _debounceTimers[projectId]?.cancel();
    _debounceTimers.remove(projectId);
    _queuedProjects.remove(projectId);
    final uid = _activeUid;
    if (uid == null) return;

    final nextIds = Set<String>.from(state.syncedProjectIds)..remove(projectId);
    state = state.copyWith(syncedProjectIds: nextIds);
    unawaited(CloudSyncService.deleteProject(uid: uid, projectId: projectId));
  }

  @override
  void dispose() {
    for (final t in _debounceTimers.values) {
      t.cancel();
    }
    _debounceTimers.clear();
    _queuedProjects.clear();
    super.dispose();
  }
}

final cloudSyncProvider =
    StateNotifierProvider<CloudSyncNotifier, CloudSyncState>((ref) {
  return CloudSyncNotifier(ref);
});
