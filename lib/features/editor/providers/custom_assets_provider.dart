import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/image_helper.dart';
import '../models/editor_layer.dart';

/// A permanently saved custom image/icon/sticker/element imported by the user.
class CustomElementAsset {
  final String id;
  final String name;
  final String filePath;
  final int pixelW;
  final int pixelH;
  final double aspectRatio;
  final String category; // 'element' | 'sticker' | 'icon'
  final DateTime createdAt;

  const CustomElementAsset({
    required this.id,
    required this.name,
    required this.filePath,
    required this.pixelW,
    required this.pixelH,
    required this.aspectRatio,
    this.category = 'element',
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'kind': 'image',
        'id': id,
        'name': name,
        'filePath': filePath,
        'pixelW': pixelW,
        'pixelH': pixelH,
        'aspectRatio': aspectRatio,
        'category': category,
        'createdAt': createdAt.toIso8601String(),
      };

  factory CustomElementAsset.fromJson(Map<String, dynamic> j) =>
      CustomElementAsset(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Element',
        filePath: j['filePath'] as String,
        pixelW: (j['pixelW'] as num?)?.toInt() ?? 500,
        pixelH: (j['pixelH'] as num?)?.toInt() ?? 500,
        aspectRatio: (j['aspectRatio'] as num?)?.toDouble() ?? 1.0,
        category: j['category'] as String? ?? 'element',
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// A permanently saved reusable styled text / signature / watermark preset.
class SavedTextAsset {
  final String id;
  final String name;
  final EditorLayer templateLayer;
  final DateTime createdAt;

  const SavedTextAsset({
    required this.id,
    required this.name,
    required this.templateLayer,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'kind': 'text',
        'id': id,
        'name': name,
        'layer': templateLayer.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory SavedTextAsset.fromJson(Map<String, dynamic> j) => SavedTextAsset(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Text',
        templateLayer: EditorLayer.fromJson(
            Map<String, dynamic>.from(j['layer'] as Map)),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

class CustomAssetsState {
  final List<CustomElementAsset> elements;
  final List<SavedTextAsset> texts;

  const CustomAssetsState({
    this.elements = const [],
    this.texts = const [],
  });

  CustomAssetsState copyWith({
    List<CustomElementAsset>? elements,
    List<SavedTextAsset>? texts,
  }) =>
      CustomAssetsState(
        elements: elements ?? this.elements,
        texts: texts ?? this.texts,
      );
}

/// Permanent Hive + App-Documents-Backed User Asset Library:
/// Copies every imported PNG/icon/sticker/photo into permanent app storage so
/// it NEVER disappears and stays available across every future project & update!
class CustomAssetsNotifier extends StateNotifier<CustomAssetsState> {
  static const String _boxName = 'warda_custom_assets';

  CustomAssetsNotifier() : super(const CustomAssetsState()) {
    _load();
  }

  Box<String>? get _box =>
      Hive.isBoxOpen(_boxName) ? Hive.box<String>(_boxName) : null;

  void _load() {
    final box = _box;
    if (box == null) return;
    final loadedElements = <CustomElementAsset>[];
    final loadedTexts = <SavedTextAsset>[];

    for (final raw in box.values) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final kind = j['kind'] as String?;
        if (kind == 'image') {
          final item = CustomElementAsset.fromJson(j);
          if (File(item.filePath).existsSync()) {
            loadedElements.add(item);
          }
        } else if (kind == 'text') {
          loadedTexts.add(SavedTextAsset.fromJson(j));
        }
      } catch (_) {}
    }

    loadedElements.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    loadedTexts.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    state = CustomAssetsState(elements: loadedElements, texts: loadedTexts);
  }

  /// Copies picked images/PNGs/icons permanently into app storage and registers them.
  Future<List<CustomElementAsset>> importImages(
    List<String> sourcePaths, {
    String category = 'element',
  }) async {
    if (sourcePaths.isEmpty) return const [];
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/warda_custom_assets');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final box = _box;
    final added = <CustomElementAsset>[];

    for (final srcPath in sourcePaths) {
      try {
        final srcFile = File(srcPath);
        if (!await srcFile.exists()) continue;

        final id = const Uuid().v4();
        final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(srcPath);
        final ext = extMatch != null ? extMatch.group(1)!.toLowerCase() : 'png';
        final destPath = '${dir.path}/$id.$ext';
        await srcFile.copy(destPath);

        final dim = await ImageHelper.readImageDimensions(destPath);
        final baseName = srcPath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
        final asset = CustomElementAsset(
          id: id,
          name: baseName.isEmpty ? 'Element' : baseName,
          filePath: destPath,
          pixelW: dim.width,
          pixelH: dim.height,
          aspectRatio: dim.aspectRatio,
          category: category,
          createdAt: DateTime.now(),
        );
        await box?.put('img_$id', jsonEncode(asset.toJson()));
        added.add(asset);
      } catch (_) {}
    }

    if (added.isNotEmpty) {
      state = state.copyWith(elements: [...added, ...state.elements]);
    }
    return added;
  }

  Future<void> removeElement(String id) async {
    final matches = state.elements.where((e) => e.id == id);
    if (matches.isNotEmpty) {
      try {
        final f = File(matches.first.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _box?.delete('img_$id');
    state = state.copyWith(
      elements: state.elements.where((e) => e.id != id).toList(),
    );
  }

  Future<SavedTextAsset> saveTextFromLayer(EditorLayer layer) async {
    final id = const Uuid().v4();
    final cleanTemplate = layer.copyWith(
      x: 0.5,
      y: 0.5,
      rotation: 0.0,
      locked: false,
      visible: true,
      clearGroupId: true,
    );
    final label = (layer.text ?? 'Text').split('\n').first.trim();
    final asset = SavedTextAsset(
      id: id,
      name: label.isEmpty ? 'Text' : label,
      templateLayer: cleanTemplate,
      createdAt: DateTime.now(),
    );
    await _box?.put('txt_$id', jsonEncode(asset.toJson()));
    state = state.copyWith(texts: [asset, ...state.texts]);
    return asset;
  }

  Future<SavedTextAsset> saveQuickText({
    required String text,
    String fontFamily = 'Cairo',
    int color = 0xFF1A1625,
  }) async {
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: text.split('\n').first,
      type: LayerType.text,
      text: text,
      fontFamily: fontFamily,
      fontSize: 36,
      fontWeight: 800,
      color: color,
    );
    return saveTextFromLayer(layer);
  }

  Future<void> removeText(String id) async {
    await _box?.delete('txt_$id');
    state = state.copyWith(
      texts: state.texts.where((t) => t.id != id).toList(),
    );
  }
}

final customAssetsProvider =
    StateNotifierProvider<CustomAssetsNotifier, CustomAssetsState>(
  (_) => CustomAssetsNotifier(),
);
