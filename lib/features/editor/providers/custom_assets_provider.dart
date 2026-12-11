import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/image_helper.dart';
import '../../auth/providers/auth_provider.dart';
import '../../projects/data/atomic_project_storage.dart';
import '../../templates/models/template_model.dart';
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

/// Universal Favorite Element saved from ANY canvas item (Photo/Cutout, Styled Text,
/// Shape, Sticker, or a complete multi-element Group!) — reusable across every project forever!
class FavoriteCanvasItem {
  final String id;
  final String name;
  final String category; // 'image' | 'text' | 'shape' | 'sticker' | 'group'
  final List<EditorLayer> layers;
  final DateTime createdAt;

  const FavoriteCanvasItem({
    required this.id,
    required this.name,
    required this.category,
    required this.layers,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'kind': 'favorite',
        'id': id,
        'name': name,
        'category': category,
        'layers': layers.map((l) => l.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory FavoriteCanvasItem.fromJson(Map<String, dynamic> j) {
    final rawLayers = (j['layers'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => EditorLayer.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    return FavoriteCanvasItem(
      id: j['id'] as String,
      name: j['name'] as String? ?? 'عنصر مفضل',
      category: j['category'] as String? ?? 'element',
      layers: rawLayers,
      createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// A permanently saved custom / cloned empty photo-frame template in «قوالبي ★».
class SavedCustomTemplate {
  final String id;
  final TemplateModel template;
  final DateTime createdAt;

  const SavedCustomTemplate({
    required this.id,
    required this.template,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'kind': 'template',
        'id': id,
        'template': template.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory SavedCustomTemplate.fromJson(Map<String, dynamic> j) =>
      SavedCustomTemplate(
        id: j['id'] as String,
        template: TemplateModel.fromJson(
          Map<String, dynamic>.from(j['template'] as Map),
        ),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

class CustomAssetsState {
  final List<CustomElementAsset> elements;
  final List<SavedTextAsset> texts;
  final List<FavoriteCanvasItem> favorites;
  final List<SavedCustomTemplate> customTemplates;

  const CustomAssetsState({
    this.elements = const [],
    this.texts = const [],
    this.favorites = const [],
    this.customTemplates = const [],
  });

  CustomAssetsState copyWith({
    List<CustomElementAsset>? elements,
    List<SavedTextAsset>? texts,
    List<FavoriteCanvasItem>? favorites,
    List<SavedCustomTemplate>? customTemplates,
  }) =>
      CustomAssetsState(
        elements: elements ?? this.elements,
        texts: texts ?? this.texts,
        favorites: favorites ?? this.favorites,
        customTemplates: customTemplates ?? this.customTemplates,
      );
}

/// Permanent Hive + App-Documents-Backed User Asset, Favorites & Custom Templates Library:
/// Copies every imported or favorited image into permanent app storage so it NEVER
/// disappears and stays available across every future project & update!
class CustomAssetsNotifier extends StateNotifier<CustomAssetsState> {
  static const String _boxName = 'warda_custom_assets';
  final Ref _ref;
  String _scope;

  CustomAssetsNotifier(this._ref)
      : _scope = AtomicProjectStorage.scopeForUid(_ref.read(authProvider).uid),
        super(const CustomAssetsState()) {
    _load();
    _ref.listen<String?>(
      authProvider.select((a) => a.uid),
      (prevUid, nextUid) {
        if (prevUid != nextUid) {
          _scope = AtomicProjectStorage.scopeForUid(nextUid);
          _load();
        }
      },
    );
  }

  Box<String>? get _box =>
      Hive.isBoxOpen(_boxName) ? Hive.box<String>(_boxName) : null;

  String _scopedKey(String rawKey) => '$_scope::$rawKey';

  void _load() {
    final box = _box;
    if (box == null) return;
    final prefix = '$_scope::';
    final loadedElements = <CustomElementAsset>[];
    final loadedTexts = <SavedTextAsset>[];
    final loadedFavorites = <FavoriteCanvasItem>[];
    final loadedTemplates = <SavedCustomTemplate>[];

    for (final key in box.keys) {
      if (key is! String || !key.startsWith(prefix)) continue;
      final raw = box.get(key);
      if (raw == null) continue;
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
        } else if (kind == 'favorite') {
          final fav = FavoriteCanvasItem.fromJson(j);
          if (fav.layers.isNotEmpty) {
            // Keep if non-image or image file still exists
            final allValid = fav.layers.every((l) =>
                l.type != LayerType.image ||
                l.imagePath == null ||
                File(l.imagePath!).existsSync());
            if (allValid) {
              loadedFavorites.add(fav);
            }
          }
        } else if (kind == 'template') {
          loadedTemplates.add(SavedCustomTemplate.fromJson(j));
        }
      } catch (_) {}
    }

    loadedElements.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    loadedTexts.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    loadedFavorites.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    loadedTemplates.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    state = CustomAssetsState(
      elements: loadedElements,
      texts: loadedTexts,
      favorites: loadedFavorites,
      customTemplates: loadedTemplates,
    );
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
        final baseName =
            srcPath.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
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
        await box?.put(_scopedKey('img_$id'), jsonEncode(asset.toJson()));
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
    await _box?.delete(_scopedKey('img_$id'));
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
    await _box?.put(_scopedKey('txt_$id'), jsonEncode(asset.toJson()));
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
    await _box?.delete(_scopedKey('txt_$id'));
    state = state.copyWith(
      texts: state.texts.where((t) => t.id != id).toList(),
    );
  }

  // ==================== UNIVERSAL CANVAS ELEMENT FAVORITES ====================

  /// Saves ANY selected canvas element (image/cutout, styled text, shape, sticker)
  /// OR an entire multi-element Group permanently into Favorites!
  Future<FavoriteCanvasItem?> saveFavoriteLayers(
    List<EditorLayer> rawLayers, {
    String? customName,
  }) async {
    if (rawLayers.isEmpty) return null;
    final id = const Uuid().v4();
    final docs = await getApplicationDocumentsDirectory();
    final favDir = Directory('${docs.path}/warda_favorites');
    if (!await favDir.exists()) {
      await favDir.create(recursive: true);
    }

    // Center the element(s) around (0.5, 0.5) preserving relative offsets inside a group!
    double sumX = 0, sumY = 0;
    for (final l in rawLayers) {
      sumX += l.x;
      sumY += l.y;
    }
    final avgX = sumX / rawLayers.length;
    final avgY = sumY / rawLayers.length;

    final savedLayers = <EditorLayer>[];
    for (int i = 0; i < rawLayers.length; i++) {
      final l = rawLayers[i];
      String? copiedPath = l.imagePath;
      String? copiedFull = l.fullResImagePath;

      if (l.type == LayerType.image && l.imagePath != null) {
        try {
          final src = File(l.imagePath!);
          if (await src.exists()) {
            final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(l.imagePath!);
            final ext = extMatch != null ? extMatch.group(1)!.toLowerCase() : 'png';
            final dest = '${favDir.path}/fav_${id}_$i.$ext';
            await src.copy(dest);
            copiedPath = dest;
            copiedFull = dest;
          }
        } catch (_) {}
      }

      savedLayers.add(
        l.copyWith(
          id: const Uuid().v4(),
          x: (0.5 + (l.x - avgX)).clamp(0.05, 0.95),
          y: (0.5 + (l.y - avgY)).clamp(0.05, 0.95),
          locked: false,
          visible: true,
          clearGroupId: true,
          imagePath: copiedPath,
          fullResImagePath: copiedFull,
        ),
      );
    }

    final isGroup = savedLayers.length > 1;
    final primary = savedLayers.first;
    final category = isGroup ? 'group' : primary.type.name;

    String resolvedName = customName?.trim() ?? '';
    if (resolvedName.isEmpty) {
      if (isGroup) {
        resolvedName = 'مجموعة (${savedLayers.length} عناصر)';
      } else if (primary.type == LayerType.text) {
        final firstLine = (primary.text ?? '').split('\n').first.trim();
        resolvedName = firstLine.isEmpty ? 'نص مفضل' : firstLine;
      } else if (primary.type == LayerType.sticker) {
        resolvedName = 'ملصق ${primary.stickerGlyph ?? ''}'.trim();
      } else if (primary.type == LayerType.shape) {
        resolvedName = primary.name.isNotEmpty ? primary.name : 'شكل مفضل';
      } else {
        resolvedName = primary.name.isNotEmpty ? primary.name : 'صورة مفضلة';
      }
    }

    final item = FavoriteCanvasItem(
      id: id,
      name: resolvedName,
      category: category,
      layers: savedLayers,
      createdAt: DateTime.now(),
    );
    await _box?.put(_scopedKey('fav_$id'), jsonEncode(item.toJson()));
    state = state.copyWith(favorites: [item, ...state.favorites]);
    return item;
  }

  Future<void> removeFavorite(String id) async {
    final matches = state.favorites.where((f) => f.id == id);
    if (matches.isNotEmpty) {
      for (final l in matches.first.layers) {
        if (l.imagePath != null && l.imagePath!.contains('warda_favorites')) {
          try {
            final f = File(l.imagePath!);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    await _box?.delete(_scopedKey('fav_$id'));
    state = state.copyWith(
      favorites: state.favorites.where((f) => f.id != id).toList(),
    );
  }

  // ==================== SAVED CUSTOM / CLONED TEMPLATES («قوالبي ★») ====================

  Future<SavedCustomTemplate> saveCustomTemplate(TemplateModel template) async {
    final id = template.id.isNotEmpty ? template.id : 'custom_${const Uuid().v4()}';
    final entry = SavedCustomTemplate(
      id: id,
      template: template,
      createdAt: DateTime.now(),
    );
    await _box?.put(_scopedKey('tpl_$id'), jsonEncode(entry.toJson()));
    final filtered = state.customTemplates.where((t) => t.id != id).toList();
    state = state.copyWith(customTemplates: [entry, ...filtered]);
    return entry;
  }

  Future<void> removeCustomTemplate(String id) async {
    await _box?.delete(_scopedKey('tpl_$id'));
    state = state.copyWith(
      customTemplates:
          state.customTemplates.where((t) => t.id != id).toList(),
    );
  }
}

final customAssetsProvider =
    StateNotifierProvider<CustomAssetsNotifier, CustomAssetsState>(
  (ref) => CustomAssetsNotifier(ref),
);
