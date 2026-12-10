import 'adjustment_state.dart';
import 'background_state.dart';
import 'crop_state.dart';
import 'draw_stroke.dart';
import 'editor_layer.dart';
import 'editor_page.dart';
import 'effect_state.dart';

enum SaveStatus { idle, saving, saved }

enum EditorTool {
  none,
  canvasSize,
  collage,
  innerCrop,
  align,
  adjust,
  filters,
  crop,
  text,
  stickers,
  shapes,
  draw,
  background,
  layers,
  effects,
  templates,
}

class EditorState {
  final String projectId;
  final String projectName;
  final int canvasWidth;
  final int canvasHeight;
  final String? baseImagePath;
  final String? baseFullResPath;
  final BackgroundState background;
  final AdjustmentState adjustments;
  final String activeFilterId;
  final double filterIntensity; // 0..1
  final EffectState effects;
  final CropState crop;
  final List<EditorLayer> layers;
  final List<DrawStroke> strokes;
  final String? selectedLayerId;
  final Set<String> selectedLayerIds; // Multi-selection support
  final bool multiSelectMode;
  final String? innerCropLayerId; // Active Canva-style inner image crop mode
  final String? editingTextLayerId; // Active direct on-canvas inline text editing
  final EditorTool activeTool;
  final bool showGrid;
  final bool comparingOriginal;
  final double canvasZoom;
  final String? thumbnailPath;

  // Collage grid studio parameters
  final String? activeCollageLayoutId;
  final double collageSpacing;
  final double collageRadius;

  // Drawing brush settings
  final BrushType activeBrush;
  final int brushColor;
  final double brushSize;
  final double brushOpacity;
  final double brushSmoothing;

  // Instant debounced autosave indicator
  final DateTime? lastSavedAt;
  final SaveStatus saveStatus;

  // Multi-page Canva-style project pages
  final List<EditorPage> pages;
  final int currentPageIndex;

  const EditorState({
    required this.projectId,
    this.projectName = 'Untitled Design',
    this.canvasWidth = 1080,
    this.canvasHeight = 1080,
    this.baseImagePath,
    this.baseFullResPath,
    this.background = const BackgroundState(),
    this.adjustments = const AdjustmentState(),
    this.activeFilterId = 'original',
    this.filterIntensity = 1.0,
    this.effects = const EffectState(),
    this.crop = const CropState(),
    this.layers = const [],
    this.strokes = const [],
    this.selectedLayerId,
    this.selectedLayerIds = const {},
    this.multiSelectMode = false,
    this.innerCropLayerId,
    this.editingTextLayerId,
    this.activeTool = EditorTool.none,
    this.showGrid = false,
    this.comparingOriginal = false,
    this.canvasZoom = 1.0,
    this.thumbnailPath,
    this.activeCollageLayoutId,
    this.collageSpacing = 8.0,
    this.collageRadius = 10.0,
    this.activeBrush = BrushType.pen,
    this.brushColor = 0xFFFF5CA8,
    this.brushSize = 10.0,
    this.brushOpacity = 1.0,
    this.brushSmoothing = 0.6,
    this.lastSavedAt,
    this.saveStatus = SaveStatus.saved,
    this.pages = const [],
    this.currentPageIndex = 0,
  });

  /// Snapshot of the currently active page fields as an [EditorPage].
  EditorPage currentPageSnapshot() {
    final existing = (currentPageIndex >= 0 && currentPageIndex < pages.length)
        ? pages[currentPageIndex]
        : null;
    return EditorPage(
      id: existing?.id ?? 'page_0',
      name: existing?.name ?? 'Page ${currentPageIndex + 1}',
      baseImagePath: baseImagePath,
      baseFullResPath: baseFullResPath,
      background: background,
      adjustments: adjustments,
      activeFilterId: activeFilterId,
      filterIntensity: filterIntensity,
      effects: effects,
      crop: crop,
      layers: layers,
      strokes: strokes,
      activeCollageLayoutId: activeCollageLayoutId,
      collageSpacing: collageSpacing,
      collageRadius: collageRadius,
    );
  }

  /// Always returns the live up-to-date list of all pages (>= 1) with active edits synced.
  List<EditorPage> get resolvedPages {
    final activeSnap = currentPageSnapshot();
    if (pages.isEmpty) return [activeSnap];
    final safeIdx = currentPageIndex.clamp(0, pages.length - 1);
    final result = List<EditorPage>.from(pages);
    result[safeIdx] = activeSnap;
    return result;
  }

  int get pageCount => pages.isEmpty ? 1 : pages.length;

  EditorLayer? get selectedLayer {
    if (selectedLayerId == null) return null;
    for (final l in layers) {
      if (l.id == selectedLayerId) return l;
    }
    return null;
  }

  /// All currently selected layers (1 or more when multi-selecting).
  Set<String> get effectiveSelectedIds {
    if (selectedLayerIds.isNotEmpty) return selectedLayerIds;
    if (selectedLayerId != null) return {selectedLayerId!};
    return const {};
  }

  bool isLayerSelected(String id) =>
      id == selectedLayerId || selectedLayerIds.contains(id);

  int get selectedCount => effectiveSelectedIds.length;

  /// All currently selected visible layers in stack order.
  List<EditorLayer> get selectedLayers {
    final ids = effectiveSelectedIds;
    if (ids.isEmpty) return const [];
    return layers.where((l) => ids.contains(l.id) && l.visible).toList();
  }

  /// Non-null when 2+ selected layers all share the exact same Canva `groupId`.
  String? get activeGroupId {
    final sel = selectedLayers;
    if (sel.length < 2) return null;
    final firstGid = sel.first.groupId;
    if (firstGid == null || firstGid.isEmpty) return null;
    for (final l in sel) {
      if (l.groupId != firstGid) return null;
    }
    return firstGid;
  }

  bool get isSelectionGrouped => activeGroupId != null;

  EditorLayer? get innerCropLayer {
    if (innerCropLayerId == null) return null;
    for (final l in layers) {
      if (l.id == innerCropLayerId) return l;
    }
    return null;
  }

  double get effectiveAspectRatio {
    final target = crop.targetAspectRatio;
    final raw = target ?? (canvasWidth / canvasHeight);
    return crop.quarterTurns.isOdd ? (1 / raw) : raw;
  }

  EditorState copyWith({
    String? projectId,
    String? projectName,
    int? canvasWidth,
    int? canvasHeight,
    String? baseImagePath,
    bool clearBaseImage = false,
    String? baseFullResPath,
    BackgroundState? background,
    AdjustmentState? adjustments,
    String? activeFilterId,
    double? filterIntensity,
    EffectState? effects,
    CropState? crop,
    List<EditorLayer>? layers,
    List<DrawStroke>? strokes,
    String? selectedLayerId,
    Set<String>? selectedLayerIds,
    bool? multiSelectMode,
    bool clearSelection = false,
    String? innerCropLayerId,
    bool clearInnerCrop = false,
    String? editingTextLayerId,
    bool clearEditingText = false,
    EditorTool? activeTool,
    bool? showGrid,
    bool? comparingOriginal,
    double? canvasZoom,
    String? thumbnailPath,
    String? activeCollageLayoutId,
    bool clearCollageLayout = false,
    double? collageSpacing,
    double? collageRadius,
    BrushType? activeBrush,
    int? brushColor,
    double? brushSize,
    double? brushOpacity,
    double? brushSmoothing,
    DateTime? lastSavedAt,
    SaveStatus? saveStatus,
    List<EditorPage>? pages,
    int? currentPageIndex,
  }) {
    return EditorState(
      projectId: projectId ?? this.projectId,
      projectName: projectName ?? this.projectName,
      canvasWidth: canvasWidth ?? this.canvasWidth,
      canvasHeight: canvasHeight ?? this.canvasHeight,
      baseImagePath: clearBaseImage ? null : (baseImagePath ?? this.baseImagePath),
      baseFullResPath: clearBaseImage ? null : (baseFullResPath ?? this.baseFullResPath),
      background: background ?? this.background,
      adjustments: adjustments ?? this.adjustments,
      activeFilterId: activeFilterId ?? this.activeFilterId,
      filterIntensity: filterIntensity ?? this.filterIntensity,
      effects: effects ?? this.effects,
      crop: crop ?? this.crop,
      layers: layers ?? this.layers,
      strokes: strokes ?? this.strokes,
      selectedLayerId: clearSelection ? null : (selectedLayerId ?? this.selectedLayerId),
      selectedLayerIds: clearSelection
          ? const {}
          : (selectedLayerIds ??
              (selectedLayerId != null && this.selectedLayerIds.isEmpty
                  ? {selectedLayerId}
                  : this.selectedLayerIds)),
      multiSelectMode: clearSelection ? false : (multiSelectMode ?? this.multiSelectMode),
      innerCropLayerId:
          clearInnerCrop ? null : (innerCropLayerId ?? this.innerCropLayerId),
      editingTextLayerId: (clearSelection || clearEditingText)
          ? null
          : (editingTextLayerId ?? this.editingTextLayerId),
      activeTool: activeTool ?? this.activeTool,
      showGrid: showGrid ?? this.showGrid,
      comparingOriginal: comparingOriginal ?? this.comparingOriginal,
      canvasZoom: canvasZoom ?? this.canvasZoom,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      activeCollageLayoutId: clearCollageLayout
          ? null
          : (activeCollageLayoutId ?? this.activeCollageLayoutId),
      collageSpacing: collageSpacing ?? this.collageSpacing,
      collageRadius: collageRadius ?? this.collageRadius,
      activeBrush: activeBrush ?? this.activeBrush,
      brushColor: brushColor ?? this.brushColor,
      brushSize: brushSize ?? this.brushSize,
      brushOpacity: brushOpacity ?? this.brushOpacity,
      brushSmoothing: brushSmoothing ?? this.brushSmoothing,
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      saveStatus: saveStatus ?? this.saveStatus,
      pages: pages ?? this.pages,
      currentPageIndex: currentPageIndex ?? this.currentPageIndex,
    );
  }

  Map<String, dynamic> toDocumentJson() {
    final allPages = resolvedPages;
    final safeIdx = currentPageIndex.clamp(0, allPages.length - 1);
    return {
      'projectId': projectId,
      'projectName': projectName,
      'canvasWidth': canvasWidth,
      'canvasHeight': canvasHeight,
      'baseImagePath': baseImagePath,
      'baseFullResPath': baseFullResPath,
      'background': background.toJson(),
      'adjustments': adjustments.toJson(),
      'activeFilterId': activeFilterId,
      'filterIntensity': filterIntensity,
      'effects': effects.toJson(),
      'crop': crop.toJson(),
      'layers': layers.map((l) => l.toJson()).toList(),
      'strokes': strokes.map((s) => s.toJson()).toList(),
      'activeCollageLayoutId': activeCollageLayoutId,
      'collageSpacing': collageSpacing,
      'collageRadius': collageRadius,
      'pages': allPages.map((p) => p.toJson()).toList(),
      'currentPageIndex': safeIdx,
    };
  }

  factory EditorState.fromDocumentJson(Map<String, dynamic> json) {
    final rawPages = (json['pages'] as List?)
        ?.map((e) => EditorPage.fromJson(e as Map<String, dynamic>))
        .toList();
    final idx = (json['currentPageIndex'] as int?) ?? 0;

    if (rawPages != null && rawPages.isNotEmpty) {
      final safeIdx = idx.clamp(0, rawPages.length - 1);
      final active = rawPages[safeIdx];
      return EditorState(
        projectId: json['projectId'] as String,
        projectName: (json['projectName'] as String?) ?? 'Untitled Design',
        canvasWidth: (json['canvasWidth'] as int?) ?? 2480,
        canvasHeight: (json['canvasHeight'] as int?) ?? 3508,
        baseImagePath: active.baseImagePath,
        baseFullResPath: active.baseFullResPath,
        background: active.background,
        adjustments: active.adjustments,
        activeFilterId: active.activeFilterId,
        filterIntensity: active.filterIntensity,
        effects: active.effects,
        crop: active.crop,
        layers: active.layers,
        strokes: active.strokes,
        activeCollageLayoutId: active.activeCollageLayoutId,
        collageSpacing: active.collageSpacing,
        collageRadius: active.collageRadius,
        pages: rawPages,
        currentPageIndex: safeIdx,
      );
    }

    final singleState = EditorState(
      projectId: json['projectId'] as String,
      projectName: (json['projectName'] as String?) ?? 'Untitled Design',
      canvasWidth: (json['canvasWidth'] as int?) ?? 2480,
      canvasHeight: (json['canvasHeight'] as int?) ?? 3508,
      baseImagePath: json['baseImagePath'] as String?,
      baseFullResPath: json['baseFullResPath'] as String?,
      background: json['background'] is Map<String, dynamic>
          ? BackgroundState.fromJson(json['background'] as Map<String, dynamic>)
          : const BackgroundState(),
      adjustments: json['adjustments'] is Map<String, dynamic>
          ? AdjustmentState.fromJson(json['adjustments'] as Map<String, dynamic>)
          : const AdjustmentState(),
      activeFilterId: (json['activeFilterId'] as String?) ?? 'original',
      filterIntensity: (json['filterIntensity'] as num?)?.toDouble() ?? 1.0,
      effects: json['effects'] is Map<String, dynamic>
          ? EffectState.fromJson(json['effects'] as Map<String, dynamic>)
          : const EffectState(),
      crop: json['crop'] is Map<String, dynamic>
          ? CropState.fromJson(json['crop'] as Map<String, dynamic>)
          : const CropState(),
      layers: (json['layers'] as List? ?? const [])
          .map((e) => EditorLayer.fromJson(e as Map<String, dynamic>))
          .toList(),
      strokes: (json['strokes'] as List? ?? const [])
          .map((e) => DrawStroke.fromJson(e as Map<String, dynamic>))
          .toList(),
      activeCollageLayoutId: json['activeCollageLayoutId'] as String?,
      collageSpacing: (json['collageSpacing'] as num?)?.toDouble() ?? 8.0,
      collageRadius: (json['collageRadius'] as num?)?.toDouble() ?? 10.0,
    );
    return singleState.copyWith(
      pages: [singleState.currentPageSnapshot()],
      currentPageIndex: 0,
    );
  }
}
