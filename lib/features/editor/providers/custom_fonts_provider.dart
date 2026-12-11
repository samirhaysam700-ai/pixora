import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../auth/providers/auth_provider.dart';
import '../../auth/services/account_data_cloud_sync.dart';
import '../../projects/data/atomic_project_storage.dart';

/// Metadata for a permanently imported user TTF / OTF custom font.
class CustomFontAsset {
  final String id;
  final String familyName;
  final String displayName;
  final String filePath;
  final DateTime createdAt;

  const CustomFontAsset({
    required this.id,
    required this.familyName,
    required this.displayName,
    required this.filePath,
    required this.createdAt,
  });

  bool get isCloudPending =>
      filePath.startsWith('cloud://font/') || !File(filePath).existsSync();

  CustomFontAsset copyWith({String? filePath}) => CustomFontAsset(
        id: id,
        familyName: familyName,
        displayName: displayName,
        filePath: filePath ?? this.filePath,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'familyName': familyName,
        'displayName': displayName,
        'filePath': filePath,
        'createdAt': createdAt.toIso8601String(),
      };

  factory CustomFontAsset.fromJson(Map<String, dynamic> j) => CustomFontAsset(
        id: j['id'] as String,
        familyName: j['familyName'] as String,
        displayName: j['displayName'] as String? ?? (j['familyName'] as String),
        filePath: j['filePath'] as String,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// Manages permanent user-imported TTF / OTF fonts, strictly isolated per account
/// AND synced to Firebase so custom fonts follow you to every device!
class CustomFontsNotifier extends StateNotifier<List<CustomFontAsset>> {
  static const String boxName = 'warda_custom_fonts';

  /// Global fast-lookup set of all custom font family names registered via FontLoader.
  static final Set<String> loadedFamilies = <String>{};

  final Ref _ref;
  String _scope;

  CustomFontsNotifier(this._ref)
      : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const []) {
    _loadFromBox();
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          _scope = AtomicProjectStorage.scopeForUid(nextUid);
          _loadFromBox();
        }
      },
    );
  }

  Box<String>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.box<String>(boxName) : null;

  String _scopedKey(String id) => '$_scope::$id';

  /// Called once in `main()` right after Hive opens so every imported font is
  /// ready before any saved project renders.
  static Future<void> preloadAllOnStartup() async {
    if (!Hive.isBoxOpen(boxName)) return;
    final box = Hive.box<String>(boxName);
    for (final raw in box.values) {
      try {
        final item = CustomFontAsset.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
        await registerWithEngine(item.familyName, item.filePath);
      } catch (_) {}
    }
  }

  static Future<bool> registerWithEngine(
      String familyName, String filePath) async {
    try {
      final f = File(filePath);
      if (!await f.exists()) return false;
      final bytes = await f.readAsBytes();
      if (bytes.length < 16) return false;
      final loader = FontLoader(familyName)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
      loadedFamilies.add(familyName);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _loadFromBox() {
    final box = _box;
    if (box == null) return;
    final loadScope = _scope;

    // One-time safe migration of pre-v2.34 un-scoped custom fonts into active scope
    final legacyKeys = box.keys
        .whereType<String>()
        .where((k) => !k.contains('::'))
        .toList();
    if (legacyKeys.isNotEmpty) {
      for (final k in legacyKeys) {
        final raw = box.get(k);
        if (raw != null) {
          final nextKey = '$loadScope::$k';
          if (!box.containsKey(nextKey)) {
            box.put(nextKey, raw);
          }
        }
        box.delete(k);
      }
    }

    final prefix = '$loadScope::';
    final list = <CustomFontAsset>[];
    for (final key in box.keys) {
      if (key is! String || !key.startsWith(prefix)) continue;
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        final item = CustomFontAsset.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
        if (item.filePath.startsWith('cloud://font/')) {
          list.add(item);
        } else if (File(item.filePath).existsSync()) {
          list.add(item);
          if (!loadedFamilies.contains(item.familyName)) {
            registerWithEngine(item.familyName, item.filePath);
          }
        }
      } catch (_) {}
    }
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    state = list;
  }

  /// Imports one or more `.ttf` / `.otf` files permanently and loads them immediately.
  Future<List<CustomFontAsset>> importFontFiles(List<String> sourcePaths) async {
    if (sourcePaths.isEmpty) return const [];
    final sc = _scope;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_custom_fonts/$sc');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final box = _box;
    final added = <CustomFontAsset>[];

    for (final srcPath in sourcePaths) {
      try {
        final lower = srcPath.toLowerCase();
        if (!lower.endsWith('.ttf') && !lower.endsWith('.otf')) {
          continue;
        }
        final srcFile = File(srcPath);
        if (!await srcFile.exists()) continue;

        final id = const Uuid().v4();
        final ext = lower.endsWith('.otf') ? 'otf' : 'ttf';
        final rawFileName = srcPath.split('/').last;
        final cleanDisplay = rawFileName
            .replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), '')
            .replaceAll(RegExp(r'[_\-]+'), ' ')
            .trim();
        final displayName = cleanDisplay.isEmpty ? 'Custom Font' : cleanDisplay;
        final familyName = 'WardaFont_${id.substring(0, 8)}';

        final destPath = '${dir.path}/$id.$ext';
        await srcFile.copy(destPath);

        final ok = await registerWithEngine(familyName, destPath);
        if (!ok) {
          try {
            await File(destPath).delete();
          } catch (_) {}
          continue;
        }

        final asset = CustomFontAsset(
          id: id,
          familyName: familyName,
          displayName: displayName,
          filePath: destPath,
          createdAt: DateTime.now(),
        );
        await box?.put('$sc::$id', jsonEncode(asset.toJson()));
        added.add(asset);
        AccountDataCloudSync.uploadCustomFontInBackground(_ref, asset);
      } catch (_) {}
    }

    if (added.isNotEmpty && mounted && _scope == sc) {
      state = [...added, ...state];
    }
    return added;
  }

  Future<void> removeFont(String id) async {
    final matches = state.where((f) => f.id == id);
    if (matches.isNotEmpty) {
      try {
        final file = File(matches.first.filePath);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    await _box?.delete(_scopedKey(id));
    state = state.where((f) => f.id != id).toList();
    AccountDataCloudSync.deleteCustomFontInBackground(_ref, id);
  }

  /// Saves custom font metadata restored from Firebase in lazy mode (downloads binary only when used!).
  Future<void> mergeFromCloud(
    List<CustomFontAsset> cloudFonts, {
    required String expectedScope,
  }) async {
    if (cloudFonts.isEmpty || _scope != expectedScope) return;
    final box = _box;
    final existingIds = {for (final f in state) f.id};
    final added = <CustomFontAsset>[];

    for (final cf in cloudFonts) {
      if (_scope != expectedScope) return;
      if (existingIds.contains(cf.id)) continue;
      if (!cf.isCloudPending) {
        await registerWithEngine(cf.familyName, cf.filePath);
      }
      await box?.put('$expectedScope::${cf.id}', jsonEncode(cf.toJson()));
      added.add(cf);
      existingIds.add(cf.id);
    }
    if (added.isNotEmpty && mounted && _scope == expectedScope) {
      final merged = [...added, ...state]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = merged;
    }
  }

  /// Ensures a cloud custom font is downloaded ONCE on demand when the user selects it,
  /// saved permanently on disk, and registered into Flutter's FontLoader!
  Future<bool> ensureFontLoaded(CustomFontAsset font) async {
    if (!font.isCloudPending) {
      if (!loadedFamilies.contains(font.familyName)) {
        return registerWithEngine(font.familyName, font.filePath);
      }
      return true;
    }
    final sc = _scope;
    final localPath = await AccountDataCloudSync.downloadCustomFontOnDemand(
      font,
      expectedScope: sc,
    );
    if (localPath == null) return false;
    final ok = await registerWithEngine(font.familyName, localPath);
    if (!ok) return false;
    final updated = font.copyWith(filePath: localPath);
    await _box?.put('$sc::${updated.id}', jsonEncode(updated.toJson()));
    if (mounted && _scope == sc) {
      state = [
        for (final f in state) f.id == updated.id ? updated : f,
      ];
    }
    return true;
  }

  /// Ensures any custom font matching [familyName] (e.g., when opening a cloud project) is loaded.
  Future<void> ensureFontFamilyLoaded(String familyName) async {
    for (final f in state) {
      if (f.familyName == familyName && f.isCloudPending) {
        await ensureFontLoaded(f);
        break;
      }
    }
  }
}

final customFontsProvider =
    StateNotifierProvider<CustomFontsNotifier, List<CustomFontAsset>>(
  (ref) => CustomFontsNotifier(ref),
);
