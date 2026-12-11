import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../../core/services/firebase_bootstrap.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/project_model.dart';

class WardaUserProfile {
  final String uid;
  final String displayName;
  final String email;
  final String? photoUrl;

  const WardaUserProfile({
    required this.uid,
    required this.displayName,
    required this.email,
    this.photoUrl,
  });

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'displayName': displayName,
        'email': email,
        if (photoUrl != null) 'photoUrl': photoUrl,
      };

  factory WardaUserProfile.fromMap(Map<String, dynamic> map) {
    final email = (map['email'] as String?)?.trim() ?? '';
    final rawName = (map['displayName'] as String?)?.trim() ?? '';
    final name = rawName.isNotEmpty
        ? rawName
        : (email.contains('@') ? email.split('@').first : 'Warda User');
    return WardaUserProfile(
      uid: (map['uid'] as String?) ?? '',
      displayName: name,
      email: email,
      photoUrl: map['photoUrl'] as String?,
    );
  }
}

class ProjectInviteModel {
  final String id;
  final String sharedProjectId;
  final String projectName;
  final int canvasWidth;
  final int canvasHeight;
  final int accentColor;
  final String fromUid;
  final String fromName;
  final String fromEmail;
  final String? fromPhotoUrl;
  final String toUid;
  final String status; // pending | accepted | declined
  final int createdAtMs;

  const ProjectInviteModel({
    required this.id,
    required this.sharedProjectId,
    required this.projectName,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.accentColor,
    required this.fromUid,
    required this.fromName,
    required this.fromEmail,
    this.fromPhotoUrl,
    required this.toUid,
    required this.status,
    required this.createdAtMs,
  });

  factory ProjectInviteModel.fromDoc(String id, Map<String, dynamic> d) {
    return ProjectInviteModel(
      id: id,
      sharedProjectId: (d['sharedProjectId'] as String?) ?? '',
      projectName: (d['projectName'] as String?) ?? 'Shared Design',
      canvasWidth: (d['canvasWidth'] as num?)?.toInt() ?? 1080,
      canvasHeight: (d['canvasHeight'] as num?)?.toInt() ?? 1080,
      accentColor: (d['accentColor'] as num?)?.toInt() ?? 0xFF7C3AED,
      fromUid: (d['fromUid'] as String?) ?? '',
      fromName: (d['fromName'] as String?) ?? 'Warda User',
      fromEmail: (d['fromEmail'] as String?) ?? '',
      fromPhotoUrl: d['fromPhotoUrl'] as String?,
      toUid: (d['toUid'] as String?) ?? '',
      status: (d['status'] as String?) ?? 'pending',
      createdAtMs: (d['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SharedProjectSummary {
  final String id;
  final String ownerUid;
  final String ownerName;
  final List<String> memberUids;
  final List<WardaUserProfile> members;
  final String name;
  final int canvasWidth;
  final int canvasHeight;
  final int accentColor;
  final String? thumbnailAssetId;
  final int revision;
  final String? lastEditedByUid;
  final String? lastEditedByName;
  final DateTime updatedAt;

  const SharedProjectSummary({
    required this.id,
    required this.ownerUid,
    required this.ownerName,
    required this.memberUids,
    required this.members,
    required this.name,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.accentColor,
    this.thumbnailAssetId,
    required this.revision,
    this.lastEditedByUid,
    this.lastEditedByName,
    required this.updatedAt,
  });

  factory SharedProjectSummary.fromDoc(String id, Map<String, dynamic> d) {
    final rawMembers = (d['members'] as List?) ?? const [];
    final members = rawMembers
        .whereType<Map>()
        .map((m) => WardaUserProfile.fromMap(Map<String, dynamic>.from(m)))
        .where((u) => u.uid.isNotEmpty)
        .toList();
    final memberUids = ((d['memberUids'] as List?) ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final ms = (d['updatedAtMs'] as num?)?.toInt();
    return SharedProjectSummary(
      id: (d['id'] as String?) ?? id,
      ownerUid: (d['ownerUid'] as String?) ?? '',
      ownerName: (d['ownerName'] as String?) ?? 'Owner',
      memberUids: memberUids,
      members: members,
      name: (d['name'] as String?) ?? 'Shared Design',
      canvasWidth: (d['canvasWidth'] as num?)?.toInt() ?? 1080,
      canvasHeight: (d['canvasHeight'] as num?)?.toInt() ?? 1080,
      accentColor: (d['accentColor'] as num?)?.toInt() ?? 0xFF7C3AED,
      thumbnailAssetId: d['thumbnailAssetId'] as String?,
      revision: (d['revision'] as num?)?.toInt() ?? 1,
      lastEditedByUid: d['lastEditedByUid'] as String?,
      lastEditedByName: d['lastEditedByName'] as String?,
      updatedAt: ms != null
          ? DateTime.fromMillisecondsSinceEpoch(ms)
          : (DateTime.tryParse((d['updatedAt'] as String?) ?? '') ??
              DateTime.now()),
    );
  }
}

class LiveSharedProjectUpdate {
  final ProjectModel project;
  final int revision;
  final String? editedByUid;
  final String? editedByName;
  final List<WardaUserProfile> members;

  const LiveSharedProjectUpdate({
    required this.project,
    required this.revision,
    this.editedByUid,
    this.editedByName,
    required this.members,
  });
}

/// Top-level background isolate worker for compressing, hashing, and base64-encoding
/// a shared collaborative image asset completely OFF the UI thread.
Map<String, dynamic>? _prepareSharedAssetIsolate(Map<String, dynamic> args) {
  try {
    final path = args['path'] as String;
    final isThumb = args['isThumb'] as bool;
    final file = File(path);
    if (!file.existsSync()) return null;
    final raw = file.readAsBytesSync();
    if (raw.isEmpty) return null;

    final decoded = img.decodeImage(raw);
    Uint8List outBytes = raw;
    String ext = path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';

    if (decoded != null) {
      final oriented = img.bakeOrientation(decoded);
      final maxSide = isThumb ? 380 : 1600;
      img.Image work = oriented;
      if (oriented.width > maxSide || oriented.height > maxSide) {
        work = oriented.width >= oriented.height
            ? img.copyResize(oriented, width: maxSide)
            : img.copyResize(oriented, height: maxSide);
      }
      if (work.hasAlpha && !isThumb) {
        outBytes = Uint8List.fromList(img.encodePng(work, level: 6));
        ext = 'png';
      } else {
        outBytes = Uint8List.fromList(
          img.encodeJpg(work, quality: isThumb ? 78 : 86),
        );
        ext = 'jpg';
      }
    }

    int h1 = 0x811c9dc5;
    int h2 = 0x9e3779b9;
    final step = (outBytes.length ~/ 4096).clamp(1, 64);
    for (int i = 0; i < outBytes.length; i += step) {
      h1 = ((h1 ^ outBytes[i]) * 0x01000193) & 0x7fffffff;
      h2 = ((h2 + outBytes[i] * (i + 1)) * 31) & 0x7fffffff;
    }
    final assetId =
        'a_${outBytes.length.toRadixString(16)}_${h1.toRadixString(16)}_${h2.toRadixString(16)}';
    return {
      'assetId': assetId,
      'ext': ext,
      'byteLength': outBytes.length,
      'b64': base64Encode(outBytes),
    };
  } catch (_) {
    return null;
  }
}

/// Real-Time Canva-Style Collaborative Project Sharing Engine for warda editor
/// (100% Spark-plan FREE using Cloud Firestore + isolate-backed on-demand assets!).
class CollaborationService {
  CollaborationService._();

  static const String _sharedAssetPrefix = 'cloud://shared_asset/';
  static const int _chunkCharLimit = 500 * 1024;
  static const Set<String> _imagePathKeys = {
    'imagePath',
    'fullResImagePath',
    'baseImagePath',
    'baseFullResPath',
  };

  // In-memory session caches so collaborative edits never re-read/re-encode
  // unchanged images, never scan `assetsCol.get()`, and never push duplicates!
  static final Map<String, String> _localFileAssetCache = {};
  static final Map<String, Set<String>> _knownSharedAssets = {};
  static final Map<String, int> _knownSharedRevisions = {};
  static final Map<String, String> _lastPushedDigest = {};

  static void clearSessionCaches() {
    _localFileAssetCache.clear();
    _knownSharedAssets.clear();
    _knownSharedRevisions.clear();
    _lastPushedDigest.clear();
  }

  static FirebaseFirestore get _db => FirebaseFirestore.instance;

  static CollectionReference<Map<String, dynamic>> get _profilesCol =>
      _db.collection('user_profiles');
  static CollectionReference<Map<String, dynamic>> get _invitesCol =>
      _db.collection('project_invites');
  static CollectionReference<Map<String, dynamic>> get _sharedCol =>
      _db.collection('shared_projects');

  /// Searches registered warda editor users strictly matching [query] by name OR email.
  /// Never lists all registered accounts when [query] is empty or too short (< 2 chars).
  static Future<List<WardaUserProfile>> searchUsers({
    required String query,
    required String excludeUid,
  }) async {
    if (!FirebaseBootstrap.isReady) return const [];
    final q = query.trim().toLowerCase();
    if (q.length < 2) return const [];
    final found = <String, WardaUserProfile>{};

    try {
      // Fast prefix match on emailLower
      final byEmail = await _profilesCol
          .where('emailLower', isGreaterThanOrEqualTo: q)
          .where('emailLower', isLessThanOrEqualTo: '$q\uf8ff')
          .limit(15)
          .get();
      for (final doc in byEmail.docs) {
        final u = WardaUserProfile.fromMap(doc.data());
        if (u.uid.isNotEmpty && u.uid != excludeUid) found[u.uid] = u;
      }

      // Fast prefix match on displayNameLower
      final byName = await _profilesCol
          .where('displayNameLower', isGreaterThanOrEqualTo: q)
          .where('displayNameLower', isLessThanOrEqualTo: '$q\uf8ff')
          .limit(15)
          .get();
      for (final doc in byName.docs) {
        final u = WardaUserProfile.fromMap(doc.data());
        if (u.uid.isNotEmpty && u.uid != excludeUid) found[u.uid] = u;
      }

      // Substring fallback (handles middle-of-name matches in Arabic & English, ONLY for matching query!)
      if (found.length < 8) {
        final recent = await _profilesCol.limit(60).get();
        for (final doc in recent.docs) {
          final u = WardaUserProfile.fromMap(doc.data());
          if (u.uid.isEmpty || u.uid == excludeUid) continue;
          if (u.displayName.toLowerCase().contains(q) ||
              u.email.toLowerCase().contains(q)) {
            found[u.uid] = u;
          }
        }
      }
    } catch (e) {
      debugPrint('searchUsers failed: $e');
    }

    return found.values.take(20).toList();
  }

  /// Shares [project] into `shared_projects/{project.id}` (if not already live) and sends
  /// a real-time invitation to [invitee].
  static Future<void> inviteUserToProject({
    required WardaUserProfile sender,
    required WardaUserProfile invitee,
    required ProjectModel project,
  }) async {
    final sharedRef = _sharedCol.doc(project.id);

    // Probing a non-existent `shared_projects/{id}` doc throws `permission-denied`
    // under strict Firestore rules (`resource.data.memberUids`). Catch it cleanly
    // and treat as not-yet-created!
    bool alreadyExists = false;
    try {
      final existingSnap = await sharedRef.get();
      alreadyExists = existingSnap.exists;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' || e.code == 'not-found') {
        alreadyExists = false;
      } else {
        rethrow;
      }
    }

    if (!alreadyExists) {
      await _writeSharedProjectData(
        sharedRef: sharedRef,
        project: project,
        editorUid: sender.uid,
        editorName: sender.displayName,
        owner: sender,
        extraPendingUid: invitee.uid,
        isInitialCreate: true,
      );
    } else {
      await sharedRef.update({
        'pendingMemberUids': FieldValue.arrayUnion([invitee.uid]),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }

    final inviteId = '${project.id}_${invitee.uid}';
    await _invitesCol.doc(inviteId).set({
      'id': inviteId,
      'sharedProjectId': project.id,
      'projectName': project.name,
      'canvasWidth': project.canvasWidth,
      'canvasHeight': project.canvasHeight,
      'accentColor': project.accentColor,
      'fromUid': sender.uid,
      'fromName': sender.displayName,
      'fromEmail': sender.email,
      'fromPhotoUrl': sender.photoUrl,
      'toUid': invitee.uid,
      'toName': invitee.displayName,
      'toEmail': invitee.email,
      'status': 'pending',
      'createdAtMs': DateTime.now().millisecondsSinceEpoch,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Accepts a pending invitation, adds [me] to the shared project's live members,
  /// and downloads/hydrates the full collaborative project ready to open in the Editor!
  static Future<ProjectModel?> acceptInvite({
    required ProjectInviteModel invite,
    required WardaUserProfile me,
  }) async {
    final sharedRef = _sharedCol.doc(invite.sharedProjectId);
    final snap = await sharedRef.get();
    if (!snap.exists || snap.data() == null) {
      await _invitesCol.doc(invite.id).update({'status': 'declined'});
      return null;
    }

    final data = snap.data()!;
    final rawMembers = (data['members'] as List?) ?? const [];
    final members = rawMembers
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    if (!members.any((m) => m['uid'] == me.uid)) {
      members.add(me.toMap());
    }

    await sharedRef.update({
      'memberUids': FieldValue.arrayUnion([me.uid]),
      'pendingMemberUids': FieldValue.arrayRemove([me.uid]),
      'members': members,
    });

    await _invitesCol.doc(invite.id).update({
      'status': 'accepted',
      'updatedAt': FieldValue.serverTimestamp(),
    });

    final fresh = await sharedRef.get();
    if (!fresh.exists || fresh.data() == null) return null;
    return _hydrateSharedProjectDoc(invite.sharedProjectId, fresh.data()!);
  }

  static Future<void> declineInvite({
    required ProjectInviteModel invite,
    required String myUid,
  }) async {
    try {
      await _sharedCol.doc(invite.sharedProjectId).update({
        'pendingMemberUids': FieldValue.arrayRemove([myUid]),
      });
    } catch (_) {}
    await _invitesCol.doc(invite.id).update({
      'status': 'declined',
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  static Future<void> removeMemberOrLeave({
    required String sharedProjectId,
    required String targetUid,
  }) async {
    final ref = _sharedCol.doc(sharedProjectId);
    final snap = await ref.get();
    if (!snap.exists || snap.data() == null) return;
    final data = snap.data()!;
    final members = ((data['members'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .where((m) => m['uid'] != targetUid)
        .toList();
    await ref.update({
      'memberUids': FieldValue.arrayRemove([targetUid]),
      'pendingMemberUids': FieldValue.arrayRemove([targetUid]),
      'members': members,
    });
  }

  /// Pushes a live collaborative edit so ALL collaborators see the change in real time!
  static Future<int> pushCollaborativeUpdate({
    required ProjectModel project,
    required String editorUid,
    required String editorName,
  }) async {
    final sharedRef = _sharedCol.doc(project.id);
    return _writeSharedProjectData(
      sharedRef: sharedRef,
      project: project,
      editorUid: editorUid,
      editorName: editorName,
      isInitialCreate: false,
    );
  }

  /// Loads & hydrates a shared project on-demand (downloads only assets not yet cached locally).
  static Future<ProjectModel?> fetchSharedProjectFull(String sharedProjectId) async {
    final snap = await _sharedCol.doc(sharedProjectId).get();
    if (!snap.exists || snap.data() == null) return null;
    return _hydrateSharedProjectDoc(sharedProjectId, snap.data()!);
  }

  /// Downloads ONLY the tiny thumbnail for a shared project card in Projects list.
  static Future<String?> fetchSharedThumbnail({
    required String sharedProjectId,
    required String? thumbnailAssetId,
  }) async {
    if (thumbnailAssetId == null || thumbnailAssetId.isEmpty) return null;
    return _downloadSharedAssetToLocal(
      sharedProjectId: sharedProjectId,
      assetId: thumbnailAssetId,
    );
  }

  /// Live real-time Firestore stream of a shared project while open inside EditorScreen!
  /// Ignores local pending echoes and self-authored snapshots BEFORE hydrating/decoding JSON!
  static Stream<LiveSharedProjectUpdate> watchSharedProject(
    String sharedProjectId, {
    String? ignoreUid,
  }) {
    int lastEmittedRev = _knownSharedRevisions[sharedProjectId] ?? 0;

    return _sharedCol.doc(sharedProjectId).snapshots().asyncExpand((snap) async* {
      final data = snap.data();
      if (!snap.exists || data == null) return;

      // Keep local revision & known asset IDs warm with zero extra reads
      final rev = (data['revision'] as num?)?.toInt() ?? 0;
      if (rev > (_knownSharedRevisions[sharedProjectId] ?? 0)) {
        _knownSharedRevisions[sharedProjectId] = rev;
      }
      final knownSet = _knownSharedAssets.putIfAbsent(
        sharedProjectId,
        () => <String>{},
      );
      final rawIds = data['assetIds'];
      if (rawIds is List) {
        for (final id in rawIds) {
          if (id is String && id.isNotEmpty) knownSet.add(id);
        }
      }
      final tId = data['thumbnailAssetId'];
      if (tId is String && tId.isNotEmpty) knownSet.add(tId);

      // Skip local optimistic writes & our own echoed saves BEFORE jsonDecode/hydration!
      if (snap.metadata.hasPendingWrites) return;
      final editedByUid = data['lastEditedByUid'] as String?;
      if (ignoreUid != null && editedByUid == ignoreUid) {
        if (rev > lastEmittedRev) lastEmittedRev = rev;
        return;
      }
      if (rev <= lastEmittedRev) return;

      final hydrated = await _hydrateSharedProjectDoc(sharedProjectId, data);
      final summary = SharedProjectSummary.fromDoc(sharedProjectId, data);
      lastEmittedRev = summary.revision;
      yield LiveSharedProjectUpdate(
        project: hydrated,
        revision: summary.revision,
        editedByUid: summary.lastEditedByUid,
        editedByName: summary.lastEditedByName,
        members: summary.members,
      );
    });
  }

  // ==================== ASSET UPLOAD & ON-DEMAND HYDRATION ====================

  static Future<int> _writeSharedProjectData({
    required DocumentReference<Map<String, dynamic>> sharedRef,
    required ProjectModel project,
    required String editorUid,
    required String editorName,
    WardaUserProfile? owner,
    String? extraPendingUid,
    required bool isInitialCreate,
  }) async {
    final assetsCol = sharedRef.collection('assets');

    // CRITICAL FOR FIRESTORE SECURITY RULES:
    // On initial share, create the parent `shared_projects/{id}` doc FIRST with
    // `ownerUid` & `memberUids` BEFORE writing any `assets/` or `chunks/` sub-docs
    // so subcollection rules checking `get(.../shared_projects/$(id)).data.memberUids` succeed!
    if (isInitialCreate && owner != null) {
      await sharedRef.set({
        'id': project.id,
        'name': project.name,
        'canvasWidth': project.canvasWidth,
        'canvasHeight': project.canvasHeight,
        'accentColor': project.accentColor,
        'ownerUid': owner.uid,
        'ownerName': owner.displayName,
        'memberUids': [owner.uid],
        'pendingMemberUids':
            extraPendingUid != null ? [extraPendingUid] : <String>[],
        'members': [owner.toMap()],
        'assetIds': <String>[],
        'revision': 0,
        'lastEditedByUid': editorUid,
        'lastEditedByName': editorName,
        'updatedAt': project.updatedAt.toUtc().toIso8601String(),
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
        'syncedAt': FieldValue.serverTimestamp(),
      });
    }

    // Seed known asset IDs & revision ONCE per session from the tiny project doc
    // (NEVER call `assetsCol.get()`, which downloads megabytes of base64 images!).
    Set<String>? existingIds = _knownSharedAssets[project.id];
    int prevRev = _knownSharedRevisions[project.id] ?? 0;
    if (!isInitialCreate && (existingIds == null || prevRev == 0)) {
      existingIds ??= <String>{};
      try {
        final metaSnap = await sharedRef.get();
        final data = metaSnap.data();
        if (data != null) {
          final rev = (data['revision'] as num?)?.toInt() ?? 1;
          if (rev > prevRev) prevRev = rev;
          final rawIds = data['assetIds'];
          if (rawIds is List) {
            for (final id in rawIds) {
              if (id is String && id.isNotEmpty) existingIds.add(id);
            }
          }
          final tId = data['thumbnailAssetId'];
          if (tId is String && tId.isNotEmpty) existingIds.add(tId);
        }
      } catch (_) {}
      _knownSharedAssets[project.id] = existingIds;
      _knownSharedRevisions[project.id] = prevRev;
    } else {
      existingIds ??= _knownSharedAssets.putIfAbsent(project.id, () => <String>{});
    }
    final Set<String> knownIds = existingIds;

    final pathToAssetId = <String, String>{};
    final referencedIds = <String>{};

    Future<String?> ensureUploaded(String? localPath, {required bool isThumb}) async {
      if (localPath == null || localPath.trim().isEmpty) return null;
      if (localPath.startsWith(_sharedAssetPrefix)) {
        final id = localPath.substring(_sharedAssetPrefix.length);
        referencedIds.add(id);
        return localPath;
      }
      if (pathToAssetId.containsKey(localPath)) {
        final id = pathToAssetId[localPath]!;
        referencedIds.add(id);
        return '$_sharedAssetPrefix$id';
      }

      final file = File(localPath);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound || stat.size <= 0) {
        return null;
      }

      // Ultra-fast O(1) hit: unchanged photo already compressed & uploaded!
      final statKey =
          '$localPath|${stat.size}|${stat.modified.millisecondsSinceEpoch}|$isThumb';
      final cachedId = _localFileAssetCache[statKey];
      if (cachedId != null && knownIds.contains(cachedId)) {
        pathToAssetId[localPath] = cachedId;
        referencedIds.add(cachedId);
        return '$_sharedAssetPrefix$cachedId';
      }

      // Run heavy decode/resize/encode/base64 100% OFF the UI thread!
      final prepared = await compute(_prepareSharedAssetIsolate, {
        'path': localPath,
        'isThumb': isThumb,
      });
      if (prepared == null) return null;

      final id = prepared['assetId'] as String;
      final ext = prepared['ext'] as String;
      final byteLength = prepared['byteLength'] as int;
      final b64 = prepared['b64'] as String;

      _localFileAssetCache[statKey] = id;
      pathToAssetId[localPath] = id;
      referencedIds.add(id);

      if (!knownIds.contains(id)) {
        await _writeAssetB64ToFirestore(
          assetsCol: assetsCol,
          assetId: id,
          ext: ext,
          byteLength: byteLength,
          b64: b64,
        );
        knownIds.add(id);
      }
      return '$_sharedAssetPrefix$id';
    }

    String? thumbAssetId;
    if (project.thumbnailPath != null && project.thumbnailPath!.isNotEmpty) {
      final token = await ensureUploaded(project.thumbnailPath, isThumb: true);
      if (token != null && token.startsWith(_sharedAssetPrefix)) {
        thumbAssetId = token.substring(_sharedAssetPrefix.length);
      }
    }

    final clonedDoc =
        jsonDecode(jsonEncode(project.documentJson)) as Map<String, dynamic>;
    await _rewritePaths(clonedDoc, ensureUploaded);

    final docJsonStr = jsonEncode(clonedDoc);
    final payloadDigest =
        '${project.name}|${project.canvasWidth}x${project.canvasHeight}|'
        '${project.accentColor}|$thumbAssetId|${docJsonStr.length}|${docJsonStr.hashCode}';
    if (!isInitialCreate && _lastPushedDigest[project.id] == payloadDigest) {
      return prevRev;
    }

    final int nextRevision = isInitialCreate ? 1 : (prevRev + 1);
    _knownSharedRevisions[project.id] = nextRevision;

    final payload = <String, dynamic>{
      'id': project.id,
      'name': project.name,
      'canvasWidth': project.canvasWidth,
      'canvasHeight': project.canvasHeight,
      'accentColor': project.accentColor,
      if (thumbAssetId != null) 'thumbnailAssetId': thumbAssetId,
      'documentJsonString': docJsonStr,
      'assetIds': referencedIds.toList(),
      'revision': nextRevision,
      'lastEditedByUid': editorUid,
      'lastEditedByName': editorName,
      'updatedAt': project.updatedAt.toUtc().toIso8601String(),
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      'syncedAt': FieldValue.serverTimestamp(),
    };

    if (isInitialCreate && owner != null) {
      payload['ownerUid'] = owner.uid;
      payload['ownerName'] = owner.displayName;
      payload['memberUids'] = [owner.uid];
      payload['pendingMemberUids'] =
          extraPendingUid != null ? [extraPendingUid] : <String>[];
      payload['members'] = [owner.toMap()];
    }

    await sharedRef.set(payload, SetOptions(merge: true));
    _lastPushedDigest[project.id] = payloadDigest;
    return nextRevision;
  }

  static Future<ProjectModel> _hydrateSharedProjectDoc(
    String sharedId,
    Map<String, dynamic> data,
  ) async {
    final docStr = (data['documentJsonString'] as String?) ?? '{}';
    final docMap =
        Map<String, dynamic>.from((jsonDecode(docStr) as Map?) ?? const {});

    Future<String?> resolveToken(String? val, {required bool isThumb}) async {
      if (val == null || val.trim().isEmpty) return val;
      if (!val.startsWith(_sharedAssetPrefix)) return val;
      final assetId = val.substring(_sharedAssetPrefix.length);
      return await _downloadSharedAssetToLocal(
            sharedProjectId: sharedId,
            assetId: assetId,
          ) ??
          val;
    }

    await _rewritePaths(docMap, resolveToken);

    String? localThumb;
    final thumbId = data['thumbnailAssetId'] as String?;
    if (thumbId != null && thumbId.isNotEmpty) {
      localThumb = await _downloadSharedAssetToLocal(
        sharedProjectId: sharedId,
        assetId: thumbId,
      );
    }

    final ms = (data['updatedAtMs'] as num?)?.toInt();
    return ProjectModel(
      id: (data['id'] as String?) ?? sharedId,
      name: (data['name'] as String?) ?? 'Shared Design',
      updatedAt: ms != null
          ? DateTime.fromMillisecondsSinceEpoch(ms)
          : DateTime.now(),
      canvasWidth: (data['canvasWidth'] as num?)?.toInt() ?? 1080,
      canvasHeight: (data['canvasHeight'] as num?)?.toInt() ?? 1080,
      accentColor: (data['accentColor'] as num?)?.toInt() ?? 0xFF7C3AED,
      thumbnailPath: localThumb,
      documentJson: docMap,
    );
  }

  static Future<String?> _downloadSharedAssetToLocal({
    required String sharedProjectId,
    required String assetId,
  }) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/warda_shared_assets/$sharedProjectId');
      if (!await dir.exists()) await dir.create(recursive: true);

      // Return instantly if already cached locally!
      for (final ext in const ['png', 'jpg', 'webp']) {
        final existing = File('${dir.path}/$assetId.$ext');
        if (await existing.exists() && await existing.length() > 0) {
          return existing.path;
        }
      }

      final assetRef = _sharedCol
          .doc(sharedProjectId)
          .collection('assets')
          .doc(assetId);
      final snap = await assetRef.get();
      if (!snap.exists || snap.data() == null) return null;
      final d = snap.data()!;
      final ext = (d['ext'] as String?) ?? 'png';
      final chunkCount = (d['chunkCount'] as num?)?.toInt() ?? 0;

      String b64;
      if (chunkCount <= 1 && d['data'] is String) {
        b64 = d['data'] as String;
      } else {
        final chunksSnap = await assetRef.collection('chunks').orderBy('i').get();
        final sb = StringBuffer();
        for (final c in chunksSnap.docs) {
          final part = c.data()['d'] as String?;
          if (part != null) sb.write(part);
        }
        b64 = sb.toString();
      }
      if (b64.isEmpty) return null;

      final bytes = base64Decode(b64);
      final outFile = File('${dir.path}/$assetId.$ext');
      await outFile.writeAsBytes(bytes, flush: true);
      return outFile.path;
    } catch (e) {
      debugPrint('downloadSharedAsset failed: $e');
      return null;
    }
  }

  static Future<void> _rewritePaths(
    dynamic node,
    Future<String?> Function(String? path, {required bool isThumb}) transform,
  ) async {
    if (node is Map<String, dynamic>) {
      for (final key in node.keys.toList()) {
        final val = node[key];
        if (_imagePathKeys.contains(key) && val is String && val.isNotEmpty) {
          final updated = await transform(val, isThumb: false);
          if (updated != null) node[key] = updated;
        } else {
          await _rewritePaths(val, transform);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        await _rewritePaths(item, transform);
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
        'ext': ext,
        'chunkCount': 1,
        'data': b64,
        'bytes': byteLength,
      });
    } else {
      final totalChunks = (b64.length / _chunkCharLimit).ceil();
      await docRef.set({
        'ext': ext,
        'chunkCount': totalChunks,
        'bytes': byteLength,
      });
      final chunksCol = docRef.collection('chunks');
      for (int i = 0; i < totalChunks; i++) {
        final start = i * _chunkCharLimit;
        final end = (start + _chunkCharLimit).clamp(0, b64.length);
        await chunksCol.doc('$i').set({
          'i': i,
          'd': b64.substring(start, end),
        });
      }
    }
  }
}

// ==================== RIVERPOD LIVE COLLABORATION PROVIDER ====================

class CollaborationState {
  final List<ProjectInviteModel> incomingInvites;
  final List<SharedProjectSummary> sharedProjects;
  final Map<String, String> sharedThumbPaths;

  const CollaborationState({
    this.incomingInvites = const [],
    this.sharedProjects = const [],
    this.sharedThumbPaths = const {},
  });

  bool isSharedProject(String projectId) =>
      sharedProjects.any((p) => p.id == projectId);

  SharedProjectSummary? sharedById(String projectId) {
    for (final p in sharedProjects) {
      if (p.id == projectId) return p;
    }
    return null;
  }

  CollaborationState copyWith({
    List<ProjectInviteModel>? incomingInvites,
    List<SharedProjectSummary>? sharedProjects,
    Map<String, String>? sharedThumbPaths,
  }) {
    return CollaborationState(
      incomingInvites: incomingInvites ?? this.incomingInvites,
      sharedProjects: sharedProjects ?? this.sharedProjects,
      sharedThumbPaths: sharedThumbPaths ?? this.sharedThumbPaths,
    );
  }
}

class CollaborationNotifier extends StateNotifier<CollaborationState> {
  final Ref _ref;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _invitesSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _sharedSub;
  String? _activeUid;

  CollaborationNotifier(this._ref) : super(const CollaborationState()) {
    _ref.listen<AuthState>(authProvider, (_, next) {
      _bindToUser(next.uid);
    }, fireImmediately: true);
  }

  void _bindToUser(String? uid) {
    if (uid == _activeUid) return;
    _activeUid = uid;
    CollaborationService.clearSessionCaches();
    _invitesSub?.cancel();
    _sharedSub?.cancel();
    _invitesSub = null;
    _sharedSub = null;

    if (uid == null || !FirebaseBootstrap.isReady) {
      state = const CollaborationState();
      return;
    }

    // 1. Live pending collaboration invites for this signed-in user
    _invitesSub = FirebaseFirestore.instance
        .collection('project_invites')
        .where('toUid', isEqualTo: uid)
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .listen(
      (snap) {
        final list = snap.docs
            .map((d) => ProjectInviteModel.fromDoc(d.id, d.data()))
            .toList()
          ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
        state = state.copyWith(incomingInvites: list);
      },
      onError: (Object e) => debugPrint('invites stream error: $e'),
    );

    // 2. Live shared collaborative projects where this user is a member
    _sharedSub = FirebaseFirestore.instance
        .collection('shared_projects')
        .where('memberUids', arrayContains: uid)
        .snapshots()
        .listen(
      (snap) {
        final list = snap.docs
            .map((d) => SharedProjectSummary.fromDoc(d.id, d.data()))
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        state = state.copyWith(sharedProjects: list);
        // Lazy-fetch tiny thumbnails for shared project cards
        for (final p in list) {
          if (p.thumbnailAssetId != null &&
              !state.sharedThumbPaths.containsKey(p.id)) {
            _loadThumb(p);
          }
        }
      },
      onError: (Object e) => debugPrint('shared projects stream error: $e'),
    );
  }

  Future<void> _loadThumb(SharedProjectSummary p) async {
    final path = await CollaborationService.fetchSharedThumbnail(
      sharedProjectId: p.id,
      thumbnailAssetId: p.thumbnailAssetId,
    );
    if (path != null && mounted) {
      state = state.copyWith(
        sharedThumbPaths: {...state.sharedThumbPaths, p.id: path},
      );
    }
  }

  @override
  void dispose() {
    _invitesSub?.cancel();
    _sharedSub?.cancel();
    super.dispose();
  }
}

final collaborationProvider =
    StateNotifierProvider<CollaborationNotifier, CollaborationState>((ref) {
  return CollaborationNotifier(ref);
});
