import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/image_helper.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/services/account_data_cloud_sync.dart';
import '../../projects/data/atomic_project_storage.dart';
import '../../projects/data/project_repository.dart';
import '../../templates/models/template_model.dart';
import '../models/editor_layer.dart';

/// A permanently saved custom image/icon/sticker/element imported by the user.
class CustomElementAsset {
  final String id;
  final String name;
  final String filePath;
  final String? previewPath;
  final int pixelW;
  final int pixelH;
  final double aspectRatio;
  final String category; // 'element' | 'sticker' | 'icon'
  final DateTime createdAt;

  const CustomElementAsset({
    required this.id,
    required this.name,
    required this.filePath,
    this.previewPath,
    required this.pixelW,
    required this.pixelH,
    required this.aspectRatio,
    this.category = 'element',
    required this.createdAt,
  });

  bool get isCloudPending =>
      filePath.startsWith('cloud://elem/') || !File(filePath).existsSync();

  String get displayImagePath =>
      !isCloudPending ? filePath : (previewPath ?? filePath);

  CustomElementAsset copyWith({String? filePath, String? previewPath}) =>
      CustomElementAsset(
        id: id,
        name: name,
        filePath: filePath ?? this.filePath,
        previewPath: previewPath ?? this.previewPath,
        pixelW: pixelW,
        pixelH: pixelH,
        aspectRatio: aspectRatio,
        category: category,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'kind': 'image',
        'id': id,
        'name': name,
        'filePath': filePath,
        if (previewPath != null) 'previewPath': previewPath,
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
        previewPath: j['previewPath'] as String?,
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

  bool get isCloudPending => layers.any((l) =>
      l.type == LayerType.image &&
      l.imagePath != null &&
      l.imagePath!.startsWith('cloud://fav_img/'));

  FavoriteCanvasItem copyWith({List<EditorLayer>? layers}) =>
      FavoriteCanvasItem(
        id: id,
        name: name,
        category: category,
        layers: layers ?? this.layers,
        createdAt: createdAt,
      );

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
          final nextScope = AtomicProjectStorage.scopeForUid(nextUid);
          _scope = nextScope;
          if (nextUid != null) {
            ProjectRepository.migrateGuestBoxKeysToScope(_boxName, nextScope)
                .then((_) {
              if (mounted && _scope == nextScope) {
                _load();
              }
            });
          }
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
          if (item.filePath.startsWith('cloud://elem/') ||
              File(item.filePath).existsSync()) {
            loadedElements.add(item);
          }
        } else if (kind == 'text') {
          loadedTexts.add(SavedTextAsset.fromJson(j));
        } else if (kind == 'favorite') {
          final fav = FavoriteCanvasItem.fromJson(j);
          if (fav.layers.isNotEmpty) {
            final allValid = fav.layers.every((l) =>
                l.type != LayerType.image ||
                l.imagePath == null ||
                l.imagePath!.startsWith('cloud://fav_img/') ||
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
      for (final a in added) {
        AccountDataCloudSync.uploadCustomElementInBackground(_ref, a);
      }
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
    AccountDataCloudSync.deleteCustomLibraryItemInBackground(_ref, 'img_$id');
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
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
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
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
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
    AccountDataCloudSync.uploadCanvasFavoriteInBackground(_ref, item);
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
    AccountDataCloudSync.deleteCustomLibraryItemInBackground(_ref, 'fav_$id');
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
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
    return entry;
  }

  Future<void> removeCustomTemplate(String id) async {
    await _box?.delete(_scopedKey('tpl_$id'));
    state = state.copyWith(
      customTemplates:
          state.customTemplates.where((t) => t.id != id).toList(),
    );
    AccountDataCloudSync.scheduleWorkspaceSync(_ref);
  }

  /// Merges texts, templates, custom elements, and canvas favorites restored from Firebase.
  Future<void> mergeFromCloud({
    required String expectedScope,
    List<SavedTextAsset> cloudTexts = const [],
    List<SavedCustomTemplate> cloudTemplates = const [],
    List<CustomElementAsset> cloudElements = const [],
    List<FavoriteCanvasItem> cloudFavorites = const [],
  }) async {
    if (_scope != expectedScope) return;
    final box = _box;

    final nextTexts = [...state.texts];
    final textIds = {for (final t in nextTexts) t.id};
    bool textsChanged = false;
    for (final ct in cloudTexts) {
      if (textIds.add(ct.id)) {
        await box?.put('$expectedScope::txt_${ct.id}', jsonEncode(ct.toJson()));
        nextTexts.add(ct);
        textsChanged = true;
      }
    }

    final nextTemplates = [...state.customTemplates];
    final tplIds = {for (final t in nextTemplates) t.id};
    bool tplChanged = false;
    for (final ct in cloudTemplates) {
      if (tplIds.add(ct.id)) {
        await box?.put('$expectedScope::tpl_${ct.id}', jsonEncode(ct.toJson()));
        nextTemplates.add(ct);
        tplChanged = true;
      }
    }

    final nextElements = [...state.elements];
    final elemIds = {for (final e in nextElements) e.id};
    bool elemChanged = false;
    for (final ce in cloudElements) {
      if (elemIds.add(ce.id) &&
          (ce.filePath.startsWith('cloud://elem/') ||
              File(ce.filePath).existsSync())) {
        await box?.put('$expectedScope::img_${ce.id}', jsonEncode(ce.toJson()));
        nextElements.add(ce);
        elemChanged = true;
      }
    }

    final nextFavs = [...state.favorites];
    final favIds = {for (final f in nextFavs) f.id};
    bool favChanged = false;
    for (final cf in cloudFavorites) {
      if (favIds.add(cf.id)) {
        await box?.put('$expectedScope::fav_${cf.id}', jsonEncode(cf.toJson()));
        nextFavs.add(cf);
        favChanged = true;
      }
    }

    if ((textsChanged || tplChanged || elemChanged || favChanged) &&
        mounted &&
        _scope == expectedScope) {
      nextTexts.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      nextTemplates.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      nextElements.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      nextFavs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = CustomAssetsState(
        elements: nextElements,
        texts: nextTexts,
        favorites: nextFavs,
        customTemplates: nextTemplates,
      );
    }
  }

  /// Downloads a cloud custom element's full-res image ONCE on demand when the user taps to insert it!
  Future<CustomElementAsset?> ensureElementReady(CustomElementAsset el) async {
    if (!el.isCloudPending) return el;
    final sc = _scope;
    final localPath = await AccountDataCloudSync.downloadCustomElementOnDemand(
      el,
      expectedScope: sc,
    );
    if (localPath == null) return null;
    final updated = el.copyWith(filePath: localPath);
    await _box?.put('$sc::img_${updated.id}', jsonEncode(updated.toJson()));
    if (mounted && _scope == sc) {
      state = state.copyWith(
        elements: [
          for (final e in state.elements) e.id == updated.id ? updated : e,
        ],
      );
    }
    return updated;
  }

  /// Downloads a cloud canvas favorite's images ONCE on demand when the user taps to insert it!
  Future<FavoriteCanvasItem?> ensureFavoriteReady(
      FavoriteCanvasItem fav) async {
    if (!fav.isCloudPending) return fav;
    final sc = _scope;
    final hydrated = await AccountDataCloudSync.downloadCanvasFavoriteOnDemand(
      fav,
      expectedScope: sc,
    );
    if (hydrated == null) return null;
    await _box?.put('$sc::fav_${hydrated.id}', jsonEncode(hydrated.toJson()));
    if (mounted && _scope == sc) {
      state = state.copyWith(
        favorites: [
          for (final f in state.favorites) f.id == hydrated.id ? hydrated : f,
        ],
      );
    }
    return hydrated;
  }
}

final customAssetsProvider =
    StateNotifierProvider<CustomAssetsNotifier, CustomAssetsState>(
  (ref) => CustomAssetsNotifier(ref),
);
