import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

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

/// Manages permanent user-imported TTF / OTF fonts:
/// - Copies each font file into `<appDocDir>/warda_custom_fonts/`
/// - Registers it natively into Flutter via [FontLoader] both on import AND at startup
/// - Tracks [loadedFamilies] so [resolvePixoraFont] renders custom fonts natively!
class CustomFontsNotifier extends StateNotifier<List<CustomFontAsset>> {
  static const String boxName = 'warda_custom_fonts';

  /// Global fast-lookup set of all custom font family names registered via FontLoader.
  static final Set<String> loadedFamilies = <String>{};

  CustomFontsNotifier() : super(const []) {
    _loadFromBox();
  }

  Box<String>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.box<String>(boxName) : null;

  /// Called once in `main()` right after Hive opens so every imported font is
  /// ready before any saved project renders.
  static Future<void> preloadAllOnStartup() async {
    if (!Hive.isBoxOpen(boxName)) return;
    final box = Hive.box<String>(boxName);
    for (final raw in box.values) {
      try {
        final item = CustomFontAsset.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
        await _registerWithEngine(item.familyName, item.filePath);
      } catch (_) {}
    }
  }

  static Future<bool> _registerWithEngine(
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
    final list = <CustomFontAsset>[];
    for (final raw in box.values) {
      try {
        final item = CustomFontAsset.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
        if (File(item.filePath).existsSync()) {
          list.add(item);
          if (!loadedFamilies.contains(item.familyName)) {
            _registerWithEngine(item.familyName, item.filePath);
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
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_custom_fonts');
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

        final ok = await _registerWithEngine(familyName, destPath);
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
        await box?.put(id, jsonEncode(asset.toJson()));
        added.add(asset);
      } catch (_) {}
    }

    if (added.isNotEmpty) {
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
    await _box?.delete(id);
    state = state.where((f) => f.id != id).toList();
  }
}

final customFontsProvider =
    StateNotifierProvider<CustomFontsNotifier, List<CustomFontAsset>>(
  (_) => CustomFontsNotifier(),
);
