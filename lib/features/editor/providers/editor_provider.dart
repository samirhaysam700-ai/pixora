import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../auth/providers/auth_provider.dart';
import '../../collage/models/collage_layout.dart';
import '../../projects/data/atomic_project_storage.dart';
import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../../projects/services/cloud_sync_service.dart';
import '../../projects/services/collaboration_service.dart';
import '../../templates/models/template_model.dart';
import '../models/adjustment_state.dart';
import '../models/background_state.dart';
import '../models/crop_state.dart';
import '../models/draw_stroke.dart';
import '../models/editor_command.dart';
import '../models/editor_layer.dart';
import '../models/editor_page.dart';
import '../models/editor_state.dart';
import '../models/effect_state.dart';

enum LayerAlignment { left, centerH, right, top, centerV, bottom, fitCanvas }

/// Core Riverpod state controller for warda editor.
/// Command-Pattern Undo/Redo, zero-lag 60fps gesture editing, calm 1.5s debounced
/// local autosave, decoupled background Firebase sync, and throttled live collaboration.
class EditorNotifier extends StateNotifier<EditorState> {
  final Ref _ref;
  final List<EditorCommand> _undoStack = [];
  final List<EditorCommand> _redoStack = [];
  List<EditorLayer> _clipboardLayers = const [];
  static const int _maxHistory = 60;
  static const Duration _debounceDelay = Duration(milliseconds: 1500);
  static const Duration _collabDebounceDelay = Duration(milliseconds: 2200);

  Timer? _debounceTimer;
  Timer? _collabDebounceTimer;
  EditorState? _gestureStartSnapshot;
  EditorState? _undoGroupBeforeSnapshot;
  int _undoGroupDepth = 0;
  bool _hasUnsavedLocalChanges = false;
  bool _dirtyForCollab = false;
  bool _collabPushInFlight = false;
  ProjectModel? _collabPendingProject;
  int lastPushedCollabRevision = 0;

  EditorNotifier(this._ref)
      : super(EditorState(projectId: const Uuid().v4()));

  EditorState get currentState => state;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get hasClipboardLayers => _clipboardLayers.isNotEmpty;
  int get clipboardCount => _clipboardLayers.length;

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _collabDebounceTimer?.cancel();
    super.dispose();
  }

  /// Schedules a crash-safe local save 1.5s after edits settle — NEVER runs
  /// mid-gesture and avoids unnecessary extra Riverpod rebuilds!
  void _scheduleDebouncedSave() {
    _hasUnsavedLocalChanges = true;
    _dirtyForCollab = true;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDelay, () {
      _debounceTimer = null;
      // If user started another drag/slider gesture right as timer fired, defer!
      if (_gestureStartSnapshot != null) {
        _scheduleDebouncedSave();
        return;
      }
      saveProjectNow(activeInEditor: true);
    });
  }

  void _commit(String description, EditorState next) {
    if (_undoGroupDepth > 0) {
      // Live canvas update inside an active AI/batch undo group without
      // polluting individual undo entries — committed as ONE Undo step at end.
      state = next;
      _hasUnsavedLocalChanges = true;
      _dirtyForCollab = true;
      return;
    }
    final cmd = SnapshotCommand(
      description: description,
      before: state,
      after: next,
    );
    _undoStack.add(cmd);
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    state = next;
    _scheduleDebouncedSave();
  }

  /// Begins a grouped undo transaction (e.g., an entire multi-step AI Agent run).
  /// All mutations update the canvas live immediately, and a single [undo()]
  /// reverts the whole group once [commitUndoGroup] is called.
  void beginUndoGroup() {
    if (_undoGroupDepth == 0) {
      _undoGroupBeforeSnapshot = state;
      _debounceTimer?.cancel();
      _debounceTimer = null;
    }
    _undoGroupDepth++;
  }

  /// Commits all live mutations since [beginUndoGroup] as ONE atomic Undo step.
  void commitUndoGroup(String description) {
    if (_undoGroupDepth <= 0) return;
    _undoGroupDepth--;
    if (_undoGroupDepth > 0) return;
    final before = _undoGroupBeforeSnapshot;
    _undoGroupBeforeSnapshot = null;
    if (before == null || identical(before, state)) {
      if (_hasUnsavedLocalChanges) _scheduleDebouncedSave();
      return;
    }
    _undoStack.add(SnapshotCommand(
      description: description,
      before: before,
      after: state,
    ));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _scheduleDebouncedSave();
  }

  /// Aborts an open undo group, optionally reverting to the pre-group snapshot.
  void cancelUndoGroup({bool revert = false}) {
    if (_undoGroupDepth <= 0) return;
    final before = _undoGroupBeforeSnapshot;
    _undoGroupDepth = 0;
    _undoGroupBeforeSnapshot = null;
    if (revert && before != null) {
      state = before;
    }
    if (_hasUnsavedLocalChanges) _scheduleDebouncedSave();
  }

  void beginTransientEdit() {
    _gestureStartSnapshot ??= state;
    // Cancel any pending disk save while the user's finger is actively moving!
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void updateTransient(EditorState next) {
    state = next;
    _hasUnsavedLocalChanges = true;
    _dirtyForCollab = true;
    // Zero disk/cloud work during active drag/resize/rotate/slider/draw gestures!
    if (_gestureStartSnapshot == null) {
      _scheduleDebouncedSave();
    }
  }

  void commitTransientEdit(String description) {
    final before = _gestureStartSnapshot;
    _gestureStartSnapshot = null;
    if (before == null || identical(before, state)) {
      if (_hasUnsavedLocalChanges) _scheduleDebouncedSave();
      return;
    }
    _undoStack.add(SnapshotCommand(
      description: description,
      before: before,
      after: state,
    ));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _scheduleDebouncedSave();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    final cmd = _undoStack.removeLast();
    _redoStack.add(cmd);
    state = cmd.undo(state).copyWith(clearInnerCrop: true, clearEditingText: true);
    _scheduleDebouncedSave();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    final cmd = _redoStack.removeLast();
    _undoStack.add(cmd);
    state = cmd.execute(state).copyWith(clearInnerCrop: true, clearEditingText: true);
    _scheduleDebouncedSave();
  }

  /// Writes project atomically (`.tmp` -> rename) + optional PNG thumbnail preview.
  ///
  /// During active editing ([activeInEditor] = true):
  /// - Local save is fast & non-blocking.
  /// - Personal Firebase backup is gently debounced (15s) in background isolates.
  /// - Live collaboration push (only if shared) is throttled to 2.2s after edits settle.
  ///
  /// When leaving the editor ([activeInEditor] = false):
  /// - Flushes local disk save with fsync + immediately kicks off background cloud & collab sync!
  Future<void> saveProjectNow({
    bool activeInEditor = true,
    Uint8List? thumbnailBytes,
    bool syncToCloud = true,
    bool pushCollab = true,
  }) async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _hasUnsavedLocalChanges = false;

    String? thumbPath = state.thumbnailPath;
    if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
      thumbPath =
          await AtomicProjectStorage.saveThumbnail(state.projectId, thumbnailBytes) ??
              thumbPath;
    }
    final project = ProjectModel.fromEditorState(state, thumbnailPath: thumbPath);
    await _ref.read(projectsProvider.notifier).upsert(
          project,
          activeInEditor: activeInEditor,
          syncToCloud: syncToCloud,
          immediateCloudSync: !activeInEditor,
        );
    if (!mounted) return;
    if (thumbPath != state.thumbnailPath ||
        state.saveStatus != SaveStatus.saved) {
      state = state.copyWith(
        lastSavedAt: DateTime.now(),
        saveStatus: SaveStatus.saved,
        thumbnailPath: thumbPath,
      );
    }

    // Real-time two-way collaborative sync ONLY if this project is actually shared!
    if (pushCollab) {
      final collab = _ref.read(collaborationProvider);
      final auth = _ref.read(authProvider);
      if (collab.isSharedProject(project.id) && auth.uid != null) {
        if (!activeInEditor) {
          // Exiting editor: flush any pending collab update immediately in background!
          _collabDebounceTimer?.cancel();
          _collabDebounceTimer = null;
          if (_dirtyForCollab || thumbnailBytes != null) {
            _dirtyForCollab = false;
            _enqueueCollabPush(project, auth.uid!, auth.displayName);
          }
        } else if (_dirtyForCollab) {
          _scheduleDebouncedCollabPush(project, auth.uid!, auth.displayName);
        }
      }
    }
  }

  void _scheduleDebouncedCollabPush(
    ProjectModel proj,
    String uid,
    String name,
  ) {
    _collabPendingProject = proj;
    _collabDebounceTimer?.cancel();
    _collabDebounceTimer = Timer(_collabDebounceDelay, () {
      _collabDebounceTimer = null;
      if (!mounted) return;
      // Don't interrupt an active gesture; reschedule cleanly until finger lifts
      if (_gestureStartSnapshot != null) {
        _scheduleDebouncedCollabPush(proj, uid, name);
        return;
      }
      final latest = _collabPendingProject;
      if (latest == null) return;
      _dirtyForCollab = false;
      _enqueueCollabPush(latest, uid, name);
    });
  }

  void _enqueueCollabPush(ProjectModel proj, String uid, String name) {
    _collabPendingProject = proj;
    if (_collabPushInFlight) return;
    _collabPushInFlight = true;
    unawaited(_drainCollabPush(uid, name));
  }

  Future<void> _drainCollabPush(String uid, String name) async {
    try {
      while (_collabPendingProject != null && mounted) {
        final next = _collabPendingProject!;
        _collabPendingProject = null;
        try {
          final rev = await CollaborationService.pushCollaborativeUpdate(
            project: next,
            editorUid: uid,
            editorName: name,
          );
          if (rev > lastPushedCollabRevision) {
            lastPushedCollabRevision = rev;
          }
        } catch (_) {}
      }
    } finally {
      _collabPushInFlight = false;
    }
  }

  /// Applies an incoming real-time edit from a collaborator WITHOUT echoing back!
  void applyRemoteCollaborativeUpdate(ProjectModel remote) {
    if (!mounted || remote.id != state.projectId) return;
    // Do not interrupt active text typing or active drag gesture mid-stroke
    if (state.editingTextLayerId != null || _gestureStartSnapshot != null) return;
    final parsed = EditorState.fromDocumentJson(remote.documentJson);
    final safePageIdx = parsed.pages.isEmpty
        ? 0
        : state.currentPageIndex.clamp(0, parsed.pages.length - 1);
    final activePage =
        parsed.pages.isNotEmpty ? parsed.pages[safePageIdx] : null;
    state = parsed.copyWith(
      currentPageIndex: safePageIdx,
      layers: activePage?.layers ?? parsed.layers,
      strokes: activePage?.strokes ?? parsed.strokes,
      background: activePage?.background ?? parsed.background,
      canvasZoom: state.canvasZoom,
      activeTool: state.activeTool,
      showGrid: state.showGrid,
      thumbnailPath: remote.thumbnailPath ?? state.thumbnailPath,
      lastSavedAt: DateTime.now(),
      saveStatus: SaveStatus.saved,
    );
    _hasUnsavedLocalChanges = false;
    _dirtyForCollab = false;
    unawaited(
      _ref
          .read(projectsProvider.notifier)
          .upsert(remote, activeInEditor: true, syncToCloud: false),
    );
  }

  /// Mandatory immediate emergency save invoked on app background / pause / close.
  void forceSaveSyncEmergency({bool activeInEditor = true}) {
    final hadPending = _hasUnsavedLocalChanges || _debounceTimer != null;
    final hadCollabPending = _dirtyForCollab || _collabDebounceTimer != null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _collabDebounceTimer?.cancel();
    _collabDebounceTimer = null;

    if (!hadPending && !hadCollabPending) return;

    _hasUnsavedLocalChanges = false;
    final project = ProjectModel.fromEditorState(state);
    if (hadPending) {
      _ref
          .read(projectRepositoryProvider)
          .saveSyncEmergency(project, activeInEditor: activeInEditor);
      // Kick off immediate background cloud backup when leaving app!
      _ref
          .read(cloudSyncProvider.notifier)
          .scheduleProjectUpload(project, immediate: true);
    }
    if (hadCollabPending) {
      _dirtyForCollab = false;
      final collab = _ref.read(collaborationProvider);
      final auth = _ref.read(authProvider);
      if (collab.isSharedProject(project.id) && auth.uid != null) {
        _enqueueCollabPush(project, auth.uid!, auth.displayName);
      }
    }
    if (mounted && state.saveStatus != SaveStatus.saved) {
      state = state.copyWith(
        lastSavedAt: DateTime.now(),
        saveStatus: SaveStatus.saved,
      );
    }
  }

  // ---- Project initialization ----

  void startBlank({
    String name = 'New Design',
    int width = 2480,
    int height = 3508,
    BackgroundState? background,
  }) {
    _undoStack.clear();
    _redoStack.clear();
    state = EditorState(
      projectId: const Uuid().v4(),
      projectName: name,
      canvasWidth: width,
      canvasHeight: height,
      background: background ??
          const BackgroundState(
            type: BackgroundType.solid,
            solidColor: 0xFFFFFFFF,
          ),
    );
    saveProjectNow(activeInEditor: true);
  }

  void startFromPhoto({
    required String previewPath,
    required String fullResPath,
    String name = 'Photo Edit',
    int width = 1080,
    int height = 1350,
  }) {
    _undoStack.clear();
    _redoStack.clear();
    final safeW = width.clamp(200, 6000);
    final safeH = height.clamp(200, 6000);
    final aspect = safeW / safeH;
    const double refW = 360.0;
    final double refH = refW / aspect;
    final photoLayer = EditorLayer(
      id: const Uuid().v4(),
      name: name,
      type: LayerType.image,
      imagePath: previewPath,
      fullResImagePath: fullResPath,
      imageAspectRatio: aspect,
      x: 0.5,
      y: 0.5,
      width: refW,
      height: refH,
      cornerRadius: 0,
    );
    state = EditorState(
      projectId: const Uuid().v4(),
      projectName: name,
      canvasWidth: safeW,
      canvasHeight: safeH,
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
      layers: [photoLayer],
      selectedLayerId: photoLayer.id,
    );
    saveProjectNow(activeInEditor: true);
  }

  /// Creates a new Collage design directly inside the main Editor canvas
  /// with the user's chosen dimensions and grid layout. Every cell is a full
  /// interactive ImageLayer supporting tap-to-pick and double-tap inner crop!
  void startCollageProject({
    required int width,
    required int height,
    required CollageLayout layout,
    double spacing = 8.0,
    double radius = 10.0,
    String name = 'Collage Design',
  }) {
    _undoStack.clear();
    _redoStack.clear();
    final cells = _buildCollageLayers(
      width: width,
      height: height,
      layout: layout,
      spacing: spacing,
      radius: radius,
      existingImages: const [],
    );
    state = EditorState(
      projectId: const Uuid().v4(),
      projectName: name,
      canvasWidth: width,
      canvasHeight: height,
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
      layers: cells,
      activeCollageLayoutId: layout.id,
      collageSpacing: spacing,
      collageRadius: radius,
      activeTool: EditorTool.collage,
    );
    saveProjectNow(activeInEditor: true);
  }

  List<EditorLayer> _buildCollageLayers({
    required int width,
    required int height,
    required CollageLayout layout,
    required double spacing,
    required double radius,
    required List<EditorLayer> existingImages,
  }) {
    // Reference canvas logical dimensions match EditorCanvas scaleFactor = canvasW / 360.0
    const double refW = 360.0;
    final double refH = refW / (width / height);
    final double outerPad = spacing;

    final result = <EditorLayer>[];
    for (int i = 0; i < layout.cells.length; i++) {
      final r = layout.cells[i];
      final cellLeft = outerPad + r.left * (refW - outerPad * 2) + spacing / 2;
      final cellTop = outerPad + r.top * (refH - outerPad * 2) + spacing / 2;
      final cellW = (r.width * (refW - outerPad * 2) - spacing).clamp(24.0, refW);
      final cellH = (r.height * (refH - outerPad * 2) - spacing).clamp(24.0, refH);

      final cx = (cellLeft + cellW / 2) / refW;
      final cy = (cellTop + cellH / 2) / refH;

      final prev = i < existingImages.length ? existingImages[i] : null;
      result.add(EditorLayer(
        id: prev?.id ?? const Uuid().v4(),
        name: 'Cell ${i + 1}',
        type: LayerType.image,
        x: cx,
        y: cy,
        scale: 1.0,
        rotation: 0.0,
        width: cellW,
        height: cellH,
        cornerRadius: radius,
        imagePath: prev?.imagePath,
        fullResImagePath: prev?.fullResImagePath,
        imageScale: prev?.imageScale ?? 1.0,
        imageOffsetX: prev?.imageOffsetX ?? 0.0,
        imageOffsetY: prev?.imageOffsetY ?? 0.0,
        imageFlipH: prev?.imageFlipH ?? false,
        imageFlipV: prev?.imageFlipV ?? false,
        imageMask: prev?.imageMask ?? ImageMaskShape.rect,
        isCollageCell: true,
      ));
    }
    return result;
  }

  /// Applies or updates a collage grid.
  /// If the current page already has non-collage content (and is NOT a collage page),
  /// automatically creates a NEW page in the same project for the collage so existing
  /// artwork is NEVER overwritten!
  void applyCollageLayout(
    CollageLayout layout, {
    double? spacing,
    double? radius,
    bool commit = true,
    bool forceNewPage = false,
  }) {
    final sp = spacing ?? state.collageSpacing;
    final rad = radius ?? state.collageRadius;
    final hasNonCollageDesign =
        state.activeCollageLayoutId == null &&
        (state.layers.isNotEmpty || state.strokes.isNotEmpty);

    if (forceNewPage || (commit && hasNonCollageDesign)) {
      addCollagePage(layout, spacing: sp, radius: rad);
      return;
    }

    final existingCollageCells =
        state.layers.where((l) => l.isCollageCell).toList();
    final nonCollageLayers =
        state.layers.where((l) => !l.isCollageCell).toList();

    final rebuiltCells = _buildCollageLayers(
      width: state.canvasWidth,
      height: state.canvasHeight,
      layout: layout,
      spacing: sp,
      radius: rad,
      existingImages: existingCollageCells,
    );

    final next = state.copyWith(
      layers: [...rebuiltCells, ...nonCollageLayers],
      activeCollageLayoutId: layout.id,
      collageSpacing: sp,
      collageRadius: rad,
    );
    if (commit) {
      _commit('Collage Grid', next);
    } else {
      updateTransient(next);
    }
  }

  // ---- Multi-Page Project Engine (Canva-style!) ----

  EditorState _loadPageIntoState(
    EditorState base,
    List<EditorPage> pages,
    int targetIndex,
  ) {
    final safeIdx = targetIndex.clamp(0, pages.length - 1);
    final page = pages[safeIdx];
    return base.copyWith(
      baseImagePath: page.baseImagePath,
      clearBaseImage: page.baseImagePath == null,
      baseFullResPath: page.baseFullResPath,
      background: page.background,
      adjustments: page.adjustments,
      activeFilterId: page.activeFilterId,
      filterIntensity: page.filterIntensity,
      effects: page.effects,
      crop: page.crop,
      layers: page.layers,
      strokes: page.strokes,
      activeCollageLayoutId: page.activeCollageLayoutId,
      clearCollageLayout: page.activeCollageLayoutId == null,
      collageSpacing: page.collageSpacing,
      collageRadius: page.collageRadius,
      pages: pages,
      currentPageIndex: safeIdx,
      clearSelection: true,
      clearInnerCrop: true,
    );
  }

  void switchToPage(int index) {
    final pages = state.resolvedPages;
    if (index < 0 || index >= pages.length) return;
    if (index == state.currentPageIndex && state.pages.isNotEmpty) return;
    state = _loadPageIntoState(state, pages, index);
    _scheduleDebouncedSave();
  }

  void addBlankPage({String? name}) {
    final pages = state.resolvedPages;
    final newPage = EditorPage(
      id: const Uuid().v4(),
      name: name ?? 'Page ${pages.length + 1}',
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
    );
    final insertIdx = (state.currentPageIndex + 1).clamp(0, pages.length);
    final updated = [...pages]..insert(insertIdx, newPage);
    _commit('Add Blank Page', _loadPageIntoState(state, updated, insertIdx));
  }

  /// Applies an AI-enhanced / upscaled full-design image either as a new page
  /// (preserving original editable layers) or directly onto the current page (undoable!).
  void applyEnhancedWholePage(
    String enhancedPath, {
    required double aspectRatio,
    required bool asNewPage,
    String? pageName,
  }) {
    const double refW = 360.0;
    final double canvasAspect = state.canvasWidth / math.max(1, state.canvasHeight);
    final double refH = refW / canvasAspect;
    final enhancedLayer = EditorLayer(
      id: const Uuid().v4(),
      name: pageName ?? 'Enhanced HD Design',
      type: LayerType.image,
      imagePath: enhancedPath,
      fullResImagePath: enhancedPath,
      imageAspectRatio: aspectRatio,
      x: 0.5,
      y: 0.5,
      width: refW,
      height: refH,
      cornerRadius: 0,
    );

    final pages = state.resolvedPages;
    if (asNewPage) {
      final newPage = EditorPage(
        id: const Uuid().v4(),
        name: pageName ?? 'HD ${pages.length + 1}',
        background: const BackgroundState(
          type: BackgroundType.solid,
          solidColor: 0xFFFFFFFF,
        ),
        layers: [enhancedLayer],
      );
      final insertIdx = (state.currentPageIndex + 1).clamp(0, pages.length);
      final updated = [...pages]..insert(insertIdx, newPage);
      _commit(
        'Enhance Whole Design (New Page)',
        _loadPageIntoState(state, updated, insertIdx),
      );
      return;
    }

    final safeIdx = state.currentPageIndex.clamp(0, pages.length - 1);
    final replacedPage = pages[safeIdx].copyWith(
      clearBaseImage: true,
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
      adjustments: const AdjustmentState(),
      activeFilterId: 'original',
      filterIntensity: 1.0,
      effects: const EffectState(),
      layers: [enhancedLayer],
      strokes: const [],
      clearCollageLayout: true,
    );
    final updated = [...pages]..[safeIdx] = replacedPage;
    _commit(
      'Enhance Whole Design',
      _loadPageIntoState(state, updated, safeIdx),
    );
  }

  void addCollagePage(
    CollageLayout layout, {
    double spacing = 8.0,
    double radius = 10.0,
  }) {
    final pages = state.resolvedPages;
    final cells = _buildCollageLayers(
      width: state.canvasWidth,
      height: state.canvasHeight,
      layout: layout,
      spacing: spacing,
      radius: radius,
      existingImages: const [],
    );
    final newPage = EditorPage(
      id: const Uuid().v4(),
      name: 'Collage ${pages.length + 1}',
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
      layers: cells,
      activeCollageLayoutId: layout.id,
      collageSpacing: spacing,
      collageRadius: radius,
    );
    final insertIdx = (state.currentPageIndex + 1).clamp(0, pages.length);
    final updated = [...pages]..insert(insertIdx, newPage);
    _commit(
      'New Collage Page',
      _loadPageIntoState(state, updated, insertIdx)
          .copyWith(activeTool: EditorTool.collage),
    );
  }

  void duplicatePage(int index) {
    final pages = state.resolvedPages;
    if (index < 0 || index >= pages.length) return;
    final src = pages[index];
    final copy = src.copyWith(
      id: const Uuid().v4(),
      name: '${src.name} Copy',
      layers: src.layers.map((l) => l.copyWith(id: const Uuid().v4())).toList(),
    );
    final insertIdx = index + 1;
    final updated = [...pages]..insert(insertIdx, copy);
    _commit('Duplicate Page', _loadPageIntoState(state, updated, insertIdx));
  }

  void deletePage(int index) {
    final pages = state.resolvedPages;
    if (pages.length <= 1 || index < 0 || index >= pages.length) return;
    final updated = [...pages]..removeAt(index);
    final nextIdx = index >= updated.length ? updated.length - 1 : index;
    _commit('Delete Page', _loadPageIntoState(state, updated, nextIdx));
  }

  void reorderPages(int oldIndex, int newIndex) {
    final pages = state.resolvedPages;
    if (oldIndex < 0 || oldIndex >= pages.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    final clampedNew = newIndex.clamp(0, pages.length - 1);
    final activeId = pages[state.currentPageIndex.clamp(0, pages.length - 1)].id;
    final updated = [...pages];
    final moved = updated.removeAt(oldIndex);
    updated.insert(clampedNew, moved);
    final nextActiveIdx = updated.indexWhere((p) => p.id == activeId);
    _commit(
      'Reorder Pages',
      _loadPageIntoState(state, updated, nextActiveIdx < 0 ? 0 : nextActiveIdx),
    );
  }

  /// Fills collage cells with a list of picked image paths.
  void fillCollageCells(List<String> imagePaths) {
    if (imagePaths.isEmpty) return;
    final cells = state.layers.where((l) => l.isCollageCell).toList();
    if (cells.isEmpty) {
      // No collage grid yet -> add picked photos as image layers
      final added = <EditorLayer>[];
      for (int i = 0; i < imagePaths.length; i++) {
        added.add(EditorLayer(
          id: const Uuid().v4(),
          name: 'Image ${i + 1}',
          type: LayerType.image,
          imagePath: imagePaths[i],
          fullResImagePath: imagePaths[i],
          x: (0.35 + (i % 3) * 0.15).clamp(0.2, 0.8),
          y: (0.35 + (i ~/ 3) * 0.15).clamp(0.2, 0.8),
          width: 200,
          height: 200,
        ));
      }
      _commit('Add Photos', state.copyWith(layers: [...state.layers, ...added]));
      return;
    }

    // Fill empty photo frames first; if more photos were picked, fill remaining frames in order!
    final emptyIds = state.layers
        .where((l) => l.isCollageCell && l.imagePath == null)
        .map((l) => l.id)
        .toList();
    final targetIds = emptyIds.isNotEmpty
        ? emptyIds
        : state.layers.where((l) => l.isCollageCell).map((l) => l.id).toList();

    final assigned = <String, String>{};
    for (int i = 0; i < targetIds.length && i < imagePaths.length; i++) {
      assigned[targetIds[i]] = imagePaths[i];
    }

    final updated = state.layers.map((l) {
      final p = assigned[l.id];
      if (p != null) {
        return l.copyWith(
          imagePath: p,
          fullResImagePath: p,
          imageScale: 1.0,
          imageOffsetX: 0.0,
          imageOffsetY: 0.0,
        );
      }
      return l;
    }).toList();
    _commit('Fill Collage Photos', state.copyWith(layers: updated));
  }

  /// Live canvas dimension resize (px or cm converted to px) at any time!
  void resizeCanvas(int width, int height) {
    final w = width.clamp(200, 6000);
    final h = height.clamp(200, 6000);
    var next = state.copyWith(
      canvasWidth: w,
      canvasHeight: h,
      crop: state.crop.copyWith(ratioId: 'free'),
    );

    // If a collage grid is active, cleanly reflow collage cell boxes to the new ratio!
    if (state.activeCollageLayoutId != null) {
      final layout = CollageLayouts.all.firstWhere(
        (l) => l.id == state.activeCollageLayoutId,
        orElse: () => CollageLayouts.all[11],
      );
      final existingCells = state.layers.where((l) => l.isCollageCell).toList();
      final otherLayers = state.layers.where((l) => !l.isCollageCell).toList();
      final rebuilt = _buildCollageLayers(
        width: w,
        height: h,
        layout: layout,
        spacing: state.collageSpacing,
        radius: state.collageRadius,
        existingImages: existingCells,
      );
      next = next.copyWith(layers: [...rebuilt, ...otherLayers]);
    }
    _commit('Resize Canvas ${w}x$h', next);
  }

  void startFromTemplate(TemplateModel template, {bool isAr = false}) {
    _undoStack.clear();
    _redoStack.clear();
    state = EditorState(
      projectId: const Uuid().v4(),
      projectName: template.title(isAr),
      canvasWidth: template.width,
      canvasHeight: template.height,
      background: template.background,
      layers: template.layers
          .map((l) => l.copyWith(id: const Uuid().v4()))
          .toList(),
    );
    saveProjectNow(activeInEditor: true);
  }

  void applyTemplateToCurrent(TemplateModel template) {
    // If current page already has content, insert template as a NEW page in this project!
    if (state.layers.isNotEmpty || state.strokes.isNotEmpty) {
      final double curRefH = 360.0 / (state.canvasWidth / math.max(1, state.canvasHeight));
      final double tplRefH = 360.0 / (template.width / math.max(1, template.height));
      final double vScale = curRefH < tplRefH * 0.94 ? (curRefH / tplRefH) : 1.0;

      final tplLayers = template.layers.map((l) {
        return l.copyWith(
          id: const Uuid().v4(),
          width: l.width * vScale,
          height: l.height * vScale,
          fontSize: l.fontSize * vScale,
        );
      }).toList();

      final pages = state.resolvedPages;
      final newPage = EditorPage(
        id: const Uuid().v4(),
        name: template.titleAr,
        background: template.background,
        layers: tplLayers,
      );
      final insertIdx = (state.currentPageIndex + 1).clamp(0, pages.length);
      final updated = [...pages]..insert(insertIdx, newPage);
      _commit(
        'Add Template Page',
        _loadPageIntoState(state, updated, insertIdx),
      );
      return;
    }

    final tplLayers = template.layers
        .map((l) => l.copyWith(id: const Uuid().v4()))
        .toList();

    _commit(
      'Apply Template',
      state.copyWith(
        canvasWidth: template.width,
        canvasHeight: template.height,
        background: template.background,
        layers: tplLayers,
        clearSelection: true,
        clearInnerCrop: true,
        clearCollageLayout: true,
      ),
    );
  }

  /// Replaces the current page's canvas size, background, and layers with [template]
  /// in a single undoable commit (used by AI Copilot 1:1 Reference Cloning).
  void replaceCanvasWithTemplate(TemplateModel template) {
    final tplLayers = template.layers
        .map((l) => l.copyWith(id: const Uuid().v4()))
        .toList();

    _commit(
      'Clone Reference Design',
      state.copyWith(
        canvasWidth: template.width,
        canvasHeight: template.height,
        background: template.background,
        layers: tplLayers,
        strokes: const [],
        clearSelection: true,
        clearInnerCrop: true,
        clearCollageLayout: true,
      ),
    );
  }

  void openProject(ProjectModel project) {
    _undoStack.clear();
    _redoStack.clear();
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _collabDebounceTimer?.cancel();
    _collabDebounceTimer = null;
    _hasUnsavedLocalChanges = false;
    _dirtyForCollab = false;
    if (project.documentJson.isNotEmpty) {
      state = EditorState.fromDocumentJson(project.documentJson).copyWith(
        thumbnailPath: project.thumbnailPath,
      );
    } else {
      state = EditorState(
        projectId: project.id,
        projectName: project.name,
        canvasWidth: project.canvasWidth,
        canvasHeight: project.canvasHeight,
        thumbnailPath: project.thumbnailPath,
      );
    }
    // Just mark local active session — do NOT trigger cloud upload or collab push on open!
    saveProjectNow(
      activeInEditor: true,
      syncToCloud: false,
      pushCollab: false,
    );
  }

  // ---- UI state & Inner Crop Mode ----

  void setTool(EditorTool tool) {
    final nextTool = state.activeTool == tool ? EditorTool.none : tool;
    state = state.copyWith(
      activeTool: nextTool,
      clearInnerCrop: nextTool != EditorTool.innerCrop,
    );
  }

  void closeTool() {
    state = state.copyWith(
      activeTool: EditorTool.none,
      clearInnerCrop: true,
    );
  }

  void selectLayer(String? id) {
    if (state.editingTextLayerId != null && state.editingTextLayerId != id) {
      finishInlineTextEdit();
    }
    if (id == null) {
      state = state.copyWith(
        clearSelection: true,
        clearInnerCrop: true,
        clearEditingText: true,
      );
      return;
    }
    EditorLayer? target;
    for (final l in state.layers) {
      if (l.id == id) {
        target = l;
        break;
      }
    }
    // Canva-style Grouping: tapping ANY member of a group automatically selects the ENTIRE group!
    Set<String> idsToSelect = {id};
    final gid = target?.groupId;
    if (gid != null && gid.isNotEmpty) {
      final groupMembers = state.layers
          .where((l) => l.visible && l.groupId == gid)
          .map((l) => l.id)
          .toSet();
      if (groupMembers.length >= 2) {
        idsToSelect = groupMembers;
      }
    }
    state = state.copyWith(
      selectedLayerId: id,
      selectedLayerIds: idsToSelect,
      multiSelectMode: false,
      clearInnerCrop: state.innerCropLayerId != id,
      clearEditingText: state.editingTextLayerId != id,
    );
  }

  /// Enters direct on-canvas inline text editing for [layerId] (no popup modal!).
  void startInlineTextEdit(String layerId) {
    if (state.editingTextLayerId == layerId) return;
    if (state.editingTextLayerId != null) {
      finishInlineTextEdit();
    }
    EditorLayer? target;
    for (final l in state.layers) {
      if (l.id == layerId) {
        target = l;
        break;
      }
    }
    if (target == null || target.type != LayerType.text || target.locked) {
      return;
    }
    beginTransientEdit();
    state = state.copyWith(
      selectedLayerId: layerId,
      selectedLayerIds: {layerId},
      multiSelectMode: false,
      clearInnerCrop: true,
      editingTextLayerId: layerId,
    );
  }

  /// Commits or discards direct on-canvas inline text editing cleanly.
  void finishInlineTextEdit({bool removeIfEmpty = true}) {
    final editId = state.editingTextLayerId;
    if (editId == null) return;

    EditorLayer? current;
    for (final l in state.layers) {
      if (l.id == editId) {
        current = l;
        break;
      }
    }

    final rawText = current?.text ?? '';
    if (removeIfEmpty && current != null && rawText.trim().isEmpty) {
      final before = _gestureStartSnapshot;
      _gestureStartSnapshot = null;
      final existedBefore =
          before != null && before.layers.any((l) => l.id == editId);
      if (before != null && !existedBefore) {
        // Brand-new empty text layer cancelled without typing -> revert cleanly with 0 ghost undo steps!
        state = before.copyWith(clearEditingText: true);
        _scheduleDebouncedSave();
        return;
      }
      final remaining = state.layers.where((l) => l.id != editId).toList();
      final next = state.copyWith(
        layers: remaining,
        clearSelection: true,
        clearInnerCrop: true,
        clearEditingText: true,
      );
      if (before != null) {
        _undoStack.add(SnapshotCommand(
          description: 'Delete Empty Text',
          before: before,
          after: next,
        ));
        if (_undoStack.length > _maxHistory) _undoStack.removeAt(0);
        _redoStack.clear();
      }
      state = next;
      _scheduleDebouncedSave();
      return;
    }

    if (current != null) {
      final firstLine = rawText.trim().split('\n').first;
      final updatedLayers = state.layers
          .map((l) => l.id == editId
              ? l.copyWith(name: firstLine.isEmpty ? l.name : firstLine)
              : l)
          .toList();
      state = state.copyWith(
        layers: updatedLayers,
        clearEditingText: true,
      );
    } else {
      state = state.copyWith(clearEditingText: true);
    }
    commitTransientEdit('Edit Text');
  }

  void toggleMultiSelectMode() {
    final next = !state.multiSelectMode;
    final currentIds = state.effectiveSelectedIds;
    state = state.copyWith(
      multiSelectMode: next,
      selectedLayerIds: currentIds,
      clearInnerCrop: true,
    );
  }

  /// Adds or removes [id] (or its whole group if grouped) from multi-selection cleanly.
  void toggleLayerInSelection(String id) {
    final next = Set<String>.from(state.effectiveSelectedIds);
    EditorLayer? target;
    for (final l in state.layers) {
      if (l.id == id) {
        target = l;
        break;
      }
    }
    final gid = target?.groupId;
    final Set<String> unitIds = (gid != null && gid.isNotEmpty)
        ? state.layers
            .where((l) => l.visible && l.groupId == gid)
            .map((l) => l.id)
            .toSet()
        : {id};

    if (next.contains(id)) {
      next.removeAll(unitIds);
    } else {
      next.addAll(unitIds);
    }
    if (next.isEmpty) {
      state = state.copyWith(clearSelection: true, clearInnerCrop: true);
    } else {
      state = state.copyWith(
        selectedLayerId: next.contains(id) ? id : next.last,
        selectedLayerIds: next,
        multiSelectMode: next.length > 1 || state.multiSelectMode,
        clearInnerCrop: true,
      );
    }
  }

  /// Computes exact logical (width, height) for a photo so it lands on the canvas
  /// at its TRUE physical proportions & exact original aspect ratio without cropping.
  ({double width, double height}) _computeTruePhotoBox({
    required int pixelW,
    required int pixelH,
    required double aspectRatio,
    double? maxLogicalW,
    double? maxLogicalH,
  }) {
    const double logicalCanvasW = 360.0;
    final double logicalCanvasH = logicalCanvasW / state.effectiveAspectRatio;
    final double ratio = (pixelW > 0 && pixelH > 0)
        ? (pixelW / pixelH).clamp(0.1, 10.0)
        : aspectRatio.clamp(0.1, 10.0);

    final double capW = maxLogicalW ?? (logicalCanvasW * 0.90);
    final double capH = maxLogicalH ?? (logicalCanvasH * 0.90);

    // Map the photo's real pixels directly into this canvas's real pixel dimensions
    double w = pixelW > 0
        ? (pixelW / state.canvasWidth) * logicalCanvasW
        : capW * 0.85;
    double h = w / ratio;

    // If the photo is larger than its available slot, shrink strictly proportionally
    // so 100% of its true aspect ratio is preserved AND sibling photos NEVER overlap!
    if (w > capW || h > capH) {
      final double fit = math.min(capW / w, capH / h);
      w *= fit;
      h *= fit;
    }

    // Ensure tiny icons/stickers remain comfortably grabbable while keeping exact ratio
    final double longest = math.max(w, h);
    if (longest < 52.0 && longest > 0.0) {
      final double up = 52.0 / longest;
      w *= up;
      h *= up;
    }

    return (width: w, height: h);
  }

  /// Adds one or multiple photos at their TRUE aspect ratio & physical dimensions.
  /// When adding multiple photos, arranges them in a clean, generously spaced
  /// non-overlapping grid so EVERY photo is completely separated and easy to control!
  void addMultipleImageLayers(
    List<({String path, int pixelW, int pixelH, double aspectRatio})> photos,
  ) {
    if (photos.isEmpty) return;
    const double logicalCanvasW = 360.0;
    final double logicalCanvasH = logicalCanvasW / state.effectiveAspectRatio;
    final newLayers = <EditorLayer>[];
    final count = photos.length;

    if (count == 1) {
      final p = photos.first;
      final box = _computeTruePhotoBox(
        pixelW: p.pixelW,
        pixelH: p.pixelH,
        aspectRatio: p.aspectRatio,
      );
      newLayers.add(EditorLayer(
        id: const Uuid().v4(),
        name: 'Photo ${state.layers.length + 1}',
        type: LayerType.image,
        imagePath: p.path,
        fullResImagePath: p.path,
        imageAspectRatio: p.aspectRatio,
        x: 0.5,
        y: 0.5,
        width: box.width,
        height: box.height,
        cornerRadius: 0,
      ));
    } else {
      final int cols = count <= 4 ? 2 : 3;
      final int rows = (count / cols).ceil();
      const double outerPad = 0.06;
      const double gap = 0.055;
      final double slotNormW =
          ((1.0 - outerPad * 2 - gap * (cols - 1)) / cols).clamp(0.18, 0.45);
      final double slotNormH =
          ((1.0 - outerPad * 2 - gap * (rows - 1)) / rows).clamp(0.14, 0.45);
      final double maxSlotW = slotNormW * logicalCanvasW;
      final double maxSlotH = slotNormH * logicalCanvasH;

      for (int i = 0; i < count; i++) {
        final p = photos[i];
        final col = i % cols;
        final row = i ~/ cols;
        final cx =
            (outerPad + col * (slotNormW + gap) + slotNormW / 2).clamp(0.10, 0.90);
        final cy =
            (outerPad + row * (slotNormH + gap) + slotNormH / 2).clamp(0.10, 0.90);
        final box = _computeTruePhotoBox(
          pixelW: p.pixelW,
          pixelH: p.pixelH,
          aspectRatio: p.aspectRatio,
          maxLogicalW: maxSlotW,
          maxLogicalH: maxSlotH,
        );
        newLayers.add(EditorLayer(
          id: const Uuid().v4(),
          name: 'Photo ${state.layers.length + i + 1}',
          type: LayerType.image,
          imagePath: p.path,
          fullResImagePath: p.path,
          imageAspectRatio: p.aspectRatio,
          x: cx,
          y: cy,
          width: box.width,
          height: box.height,
          cornerRadius: 0,
        ));
      }
    }

    _commit(
      'Add ${photos.length} Photo(s)',
      state.copyWith(
        layers: [...state.layers, ...newLayers],
        selectedLayerId: newLayers.first.id,
        selectedLayerIds: {newLayers.first.id},
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  /// Moves ALL selected layers together by a normalized canvas delta.
  void moveSelectedLayersBy(double dxNorm, double dyNorm,
      {Map<String, Offset>? basePositions, bool commit = false}) {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final updated = state.layers.map((l) {
      if (!ids.contains(l.id) || l.locked) return l;
      final base = basePositions?[l.id] ?? Offset(l.x, l.y);
      return l.copyWith(
        x: (base.dx + dxNorm).clamp(-0.35, 1.35),
        y: (base.dy + dyNorm).clamp(-0.35, 1.35),
      );
    }).toList();
    if (commit) {
      _commit('Move Elements', state.copyWith(layers: updated));
    } else {
      updateTransient(state.copyWith(layers: updated));
    }
  }

  /// Atomically transforms (position, scale, rotation) all layers in a Group / Multi-Selection!
  void transformSelectedLayers(
    Map<String, ({double x, double y, double scale, double rotation})>
        transforms, {
    bool commit = false,
    String label = 'Transform Group',
  }) {
    if (transforms.isEmpty) return;
    final updated = state.layers.map((l) {
      final t = transforms[l.id];
      if (t == null || l.locked) return l;
      return l.copyWith(
        x: t.x.clamp(-0.45, 1.45),
        y: t.y.clamp(-0.45, 1.45),
        scale: t.scale.clamp(0.15, 6.0),
        rotation: t.rotation,
      );
    }).toList();
    if (commit) {
      _commit(label, state.copyWith(layers: updated));
    } else {
      updateTransient(state.copyWith(layers: updated));
    }
  }

  /// Locks or unlocks ALL currently selected / grouped layers together!
  void toggleLockSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final anyUnlocked = state.layers.any((l) => ids.contains(l.id) && !l.locked);
    final next = state.layers
        .map((l) => ids.contains(l.id) ? l.copyWith(locked: anyUnlocked) : l)
        .toList();
    _commit(anyUnlocked ? 'Lock Elements' : 'Unlock Elements',
        state.copyWith(layers: next));
  }

  void duplicateSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final groupRemap = <String, String>{};
    final copies = <EditorLayer>[];
    for (final l in state.layers) {
      if (!ids.contains(l.id)) continue;
      String? nextGid;
      if (l.groupId != null && l.groupId!.isNotEmpty) {
        nextGid = groupRemap.putIfAbsent(
          l.groupId!,
          () => 'grp_${const Uuid().v4().substring(0, 6)}',
        );
      }
      copies.add(l.copyWith(
        id: const Uuid().v4(),
        name: '${l.name} Copy',
        groupId: nextGid,
        clearGroupId: nextGid == null,
        isCollageCell: false,
        x: (l.x + 0.05).clamp(0.05, 0.95),
        y: (l.y + 0.05).clamp(0.05, 0.95),
      ));
    }
    if (copies.isEmpty) return;
    final copyIds = copies.map((c) => c.id).toSet();
    final isNewGroup =
        copies.length > 1 && copies.every((c) => c.groupId != null && c.groupId == copies.first.groupId);
    _commit(
      'Duplicate Selected',
      state.copyWith(
        layers: [...state.layers, ...copies],
        selectedLayerId: copies.last.id,
        selectedLayerIds: copyIds,
        multiSelectMode: copies.length > 1 && !isNewGroup,
        clearInnerCrop: true,
      ),
    );
  }

  /// Copies currently selected layer(s) into the in-editor clipboard (works across pages!).
  void copySelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    _clipboardLayers = state.layers.where((l) => ids.contains(l.id)).toList();
    state = state.copyWith();
  }

  /// Cuts currently selected layer(s) into the clipboard and removes them from the current page.
  void cutSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    _clipboardLayers = state.layers.where((l) => ids.contains(l.id)).toList();
    final remaining = state.layers.where((l) => !ids.contains(l.id)).toList();
    _commit(
      'Cut Layer',
      state.copyWith(
        layers: remaining,
        clearSelection: true,
        clearInnerCrop: true,
      ),
    );
  }

  /// Pastes copied/cut layer(s) onto the current page cleanly with fresh IDs (preserving Groups!).
  void pasteClipboardLayers() {
    if (_clipboardLayers.isEmpty) return;
    final groupRemap = <String, String>{};
    final pasted = <EditorLayer>[];
    for (final l in _clipboardLayers) {
      String? nextGid;
      if (l.groupId != null && l.groupId!.isNotEmpty) {
        nextGid = groupRemap.putIfAbsent(
          l.groupId!,
          () => 'grp_${const Uuid().v4().substring(0, 6)}',
        );
      }
      pasted.add(l.copyWith(
        id: const Uuid().v4(),
        groupId: nextGid,
        clearGroupId: nextGid == null,
        isCollageCell: false,
        x: (l.x + 0.04).clamp(0.05, 0.95),
        y: (l.y + 0.04).clamp(0.05, 0.95),
      ));
    }
    final pastedIds = pasted.map((p) => p.id).toSet();
    final isNewGroup =
        pasted.length > 1 && pasted.every((p) => p.groupId != null && p.groupId == pasted.first.groupId);
    _commit(
      'Paste Layer',
      state.copyWith(
        layers: [...state.layers, ...pasted],
        selectedLayerId: pasted.last.id,
        selectedLayerIds: pastedIds,
        multiSelectMode: pasted.length > 1 && !isNewGroup,
        clearInnerCrop: true,
      ),
    );
  }

  /// Inserts a favorited canvas element (image/cutout, styled text, shape, sticker)
  /// OR an entire favorited Group onto the current page cleanly with fresh IDs!
  void addLayersFromFavorite(List<EditorLayer> favLayers) {
    if (favLayers.isEmpty) return;
    final String? sharedGroupId = favLayers.length > 1
        ? 'grp_${const Uuid().v4().substring(0, 6)}'
        : null;
    final inserted = favLayers
        .map(
          (l) => l.copyWith(
            id: const Uuid().v4(),
            groupId: sharedGroupId,
            clearGroupId: sharedGroupId == null,
            isCollageCell: false,
            locked: false,
            visible: true,
          ),
        )
        .toList();
    final ids = inserted.map((e) => e.id).toSet();
    _commit(
      'Insert Favorite',
      state.copyWith(
        layers: [...state.layers, ...inserted],
        selectedLayerId: inserted.last.id,
        selectedLayerIds: ids,
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  void clearClipboard() {
    if (_clipboardLayers.isEmpty) return;
    _clipboardLayers = const [];
    state = state.copyWith();
  }

  void deleteSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final remaining = state.layers.where((l) => !ids.contains(l.id)).toList();
    _commit(
      'Delete Selected',
      state.copyWith(
        layers: remaining,
        clearSelection: true,
        clearInnerCrop: true,
      ),
    );
  }

  /// Groups all currently selected elements into one Canva-style Group!
  /// If fewer than 2 elements are selected, enables Multi-Select mode so the user can tap more items.
  void groupSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.length < 2) {
      if (!state.multiSelectMode) {
        toggleMultiSelectMode();
      }
      return;
    }
    final groupId = 'grp_${const Uuid().v4().substring(0, 6)}';
    final next = state.layers
        .map((l) => ids.contains(l.id) ? l.copyWith(groupId: groupId) : l)
        .toList();
    _commit(
      'Group Elements',
      state.copyWith(
        layers: next,
        selectedLayerIds: ids,
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  /// Ungroups all grouped elements in the current selection (Canva Ungroup!).
  void ungroupSelectedLayers() {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final targetGroupIds = state.layers
        .where((l) => ids.contains(l.id) && l.groupId != null)
        .map((l) => l.groupId!)
        .toSet();
    if (targetGroupIds.isEmpty) return;

    final next = state.layers
        .map((l) => (l.groupId != null && targetGroupIds.contains(l.groupId))
            ? l.copyWith(clearGroupId: true)
            : l)
        .toList();
    final keepId = state.selectedLayerId ?? ids.first;
    _commit(
      'Ungroup Elements',
      state.copyWith(
        layers: next,
        selectedLayerId: keepId,
        selectedLayerIds: {keepId},
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  /// Enters Canva-style Inner Photo Crop/Pan/Zoom mode for an ImageLayer.
  void enterInnerCrop(String layerId) {
    state = state.copyWith(
      selectedLayerId: layerId,
      innerCropLayerId: layerId,
      activeTool: EditorTool.innerCrop,
    );
  }

  void exitInnerCrop() {
    commitTransientEdit('Inner Photo Crop');
    state = state.copyWith(
      clearInnerCrop: true,
      activeTool: state.activeTool == EditorTool.innerCrop
          ? EditorTool.none
          : state.activeTool,
    );
  }

  void toggleGrid() {
    state = state.copyWith(showGrid: !state.showGrid);
  }

  void setComparing(bool comparing) {
    state = state.copyWith(comparingOriginal: comparing);
  }

  void setZoom(double zoom) {
    state = state.copyWith(canvasZoom: zoom.clamp(1.0, 5.5));
  }

  void renameProject(String name) {
    state = state.copyWith(projectName: name);
    _scheduleDebouncedSave();
  }

  // ---- Adjustments & Filters ----

  void setAdjustments(AdjustmentState adjustments, {bool commit = false}) {
    if (commit) {
      _commit('Adjust', state.copyWith(adjustments: adjustments));
    } else {
      updateTransient(state.copyWith(adjustments: adjustments));
    }
  }

  void resetAdjustments() {
    _commit('Reset Adjustments', state.copyWith(adjustments: const AdjustmentState()));
  }

  void setFilter(String filterId, {double? intensity}) {
    _commit(
      'Filter',
      state.copyWith(
        activeFilterId: filterId,
        filterIntensity: intensity ?? state.filterIntensity,
      ),
    );
  }

  void setFilterIntensity(double value) {
    updateTransient(state.copyWith(filterIntensity: value.clamp(0.0, 1.0)));
  }

  // ---- Effects & Crop & Background ----

  void setEffects(EffectState effects, {bool commit = false}) {
    if (commit) {
      _commit('Effects', state.copyWith(effects: effects));
    } else {
      updateTransient(state.copyWith(effects: effects));
    }
  }

  void setCrop(CropState crop, {bool commit = true}) {
    if (commit) {
      _commit('Transform', state.copyWith(crop: crop));
    } else {
      updateTransient(state.copyWith(crop: crop));
    }
  }

  void setBackground(BackgroundState bg) {
    _commit('Background', state.copyWith(background: bg));
  }

  /// Promotes an image layer to become the full canvas background in ONE atomic
  /// undoable step (Canva-style): sets the image as `BackgroundType.image` and
  /// removes the duplicate foreground layer cleanly.
  void setLayerAsBackground(String layerId) {
    final idx = state.layers.indexWhere((l) => l.id == layerId);
    if (idx < 0) return;
    final layer = state.layers[idx];
    final path = layer.imagePath?.trim();
    if (layer.type != LayerType.image || path == null || path.isEmpty) return;

    final nextLayers = state.layers.where((l) => l.id != layerId).toList();
    final nextBg = state.background.copyWith(
      type: BackgroundType.image,
      imagePath: path,
    );
    _commit(
      'Set as Background',
      state.copyWith(
        background: nextBg,
        layers: nextLayers,
        clearSelection: true,
        selectedLayerIds: const {},
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  // ---- Layers ----

  EditorLayer addTextLayer({
    String text = 'warda editor',
    String fontFamily = 'Cairo',
    bool startInlineEdit = false,
  }) {
    if (state.editingTextLayerId != null) {
      finishInlineTextEdit();
    }
    final isLightCanvas = state.background.type == BackgroundType.solid &&
        state.background.solidColor == 0xFFFFFFFF;
    final initialText = startInlineEdit ? '' : text;
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: initialText.isEmpty ? 'Text' : initialText.split('\n').first,
      type: LayerType.text,
      text: initialText,
      width: 280,
      height: 1,
      fontFamily: fontFamily,
      fontSize: 38,
      fontWeight: 800,
      color: isLightCanvas ? 0xFF12121F : 0xFFFFFFFF,
      hasShadow: !isLightCanvas,
    );
    if (startInlineEdit) {
      _gestureStartSnapshot = state;
      state = state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
        selectedLayerIds: {layer.id},
        multiSelectMode: false,
        clearInnerCrop: true,
        editingTextLayerId: layer.id,
      );
      _scheduleDebouncedSave();
      return layer;
    }
    _commit(
      'Add Text',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
        selectedLayerIds: {layer.id},
        multiSelectMode: false,
        clearInnerCrop: true,
        clearEditingText: true,
      ),
    );
    return layer;
  }

  EditorLayer addShapeLayer(ShapeKind kind) {
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: kind.name.toUpperCase(),
      type: LayerType.shape,
      shapeKind: kind,
      width: kind == ShapeKind.line ? 200 : 140,
      height: kind == ShapeKind.line ? 12 : 140,
      color: 0xFF7C5CFF,
      gradientColors: const [0xFF7C5CFF, 0xFFFF5CA8],
      cornerRadius: 20,
    );
    _commit(
      'Add Shape',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
        clearInnerCrop: true,
      ),
    );
    return layer;
  }

  EditorLayer addStickerLayer(String glyph) {
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: 'Sticker $glyph',
      type: LayerType.sticker,
      stickerGlyph: glyph,
      width: 110,
      height: 110,
      fontSize: 64,
    );
    _commit(
      'Add Sticker',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
        clearInnerCrop: true,
      ),
    );
    return layer;
  }

  EditorLayer addImageLayer(
    String previewPath, {
    String? fullResPath,
    int pixelW = 0,
    int pixelH = 0,
    double aspectRatio = 1.0,
  }) {
    final box = _computeTruePhotoBox(
      pixelW: pixelW,
      pixelH: pixelH,
      aspectRatio: aspectRatio,
    );
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: 'Image',
      type: LayerType.image,
      imagePath: previewPath,
      fullResImagePath: fullResPath ?? previewPath,
      imageAspectRatio: aspectRatio,
      width: box.width,
      height: box.height,
      cornerRadius: 0,
    );
    _commit(
      'Add Image',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
        clearInnerCrop: true,
      ),
    );
    return layer;
  }

  /// Directly inserts any pre-styled layer (e.g. from Saved Custom Texts or Canva Shape Presets).
  EditorLayer addLayerDirect(EditorLayer templateLayer, {String actionName = 'Add Element'}) {
    final fresh = templateLayer.copyWith(id: const Uuid().v4());
    _commit(
      actionName,
      state.copyWith(
        layers: [...state.layers, fresh],
        selectedLayerId: fresh.id,
        selectedLayerIds: {fresh.id},
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
    return fresh;
  }

  void updateLayer(String id, EditorLayer Function(EditorLayer) transform,
      {bool commit = true}) {
    final updated = state.layers.map((l) => l.id == id ? transform(l) : l).toList();
    if (commit) {
      _commit('Edit Layer', state.copyWith(layers: updated));
    } else {
      updateTransient(state.copyWith(layers: updated));
    }
  }

  void alignLayer(String id, LayerAlignment alignment) {
    final matches = state.layers.where((l) => l.id == id);
    if (matches.isEmpty) return;
    final target = matches.first;
    final refH = 360.0 / state.effectiveAspectRatio;

    EditorLayer next;
    switch (alignment) {
      case LayerAlignment.left:
        next = target.copyWith(x: 0.22);
      case LayerAlignment.centerH:
        next = target.copyWith(x: 0.5);
      case LayerAlignment.right:
        next = target.copyWith(x: 0.78);
      case LayerAlignment.top:
        next = target.copyWith(y: 0.22);
      case LayerAlignment.centerV:
        next = target.copyWith(y: 0.5);
      case LayerAlignment.bottom:
        next = target.copyWith(y: 0.78);
      case LayerAlignment.fitCanvas:
        next = target.copyWith(
          x: 0.5,
          y: 0.5,
          scale: 1.0,
          rotation: 0.0,
          width: 360.0,
          height: refH,
        );
    }
    updateLayer(id, (_) => next);
  }

  /// Nudges selected layer(s) by exact canvas pixel offsets (Canva-style Nudge buttons!).
  void nudgeSelectedLayers(double dxPx, double dyPx, {bool commit = true}) {
    final ids = state.effectiveSelectedIds;
    if (ids.isEmpty) return;
    final dxNorm = dxPx / math.max(1, state.canvasWidth);
    final dyNorm = dyPx / math.max(1, state.canvasHeight);
    final updated = state.layers.map((l) {
      if (!ids.contains(l.id) || l.locked) return l;
      return l.copyWith(
        x: (l.x + dxNorm).clamp(0.01, 0.99),
        y: (l.y + dyNorm).clamp(0.01, 0.99),
      );
    }).toList();
    if (commit) {
      _commit('Nudge Element', state.copyWith(layers: updated));
    } else {
      updateTransient(state.copyWith(layers: updated));
    }
  }

  void bringLayerToFront(String id) {
    final idx = state.layers.indexWhere((l) => l.id == id);
    if (idx < 0 || idx == state.layers.length - 1) return;
    final next = [...state.layers];
    final target = next.removeAt(idx);
    next.add(target);
    _commit('Bring to Front', state.copyWith(layers: next));
  }

  void sendLayerToBack(String id) {
    final idx = state.layers.indexWhere((l) => l.id == id);
    if (idx <= 0) return;
    final next = [...state.layers];
    final target = next.removeAt(idx);
    next.insert(0, target);
    _commit('Send to Back', state.copyWith(layers: next));
  }

  void moveLayerForward(String id) {
    final idx = state.layers.indexWhere((l) => l.id == id);
    if (idx < 0 || idx >= state.layers.length - 1) return;
    // Skip past any hidden layers so every tap produces an immediate visible swap
    int dest = idx + 1;
    while (dest < state.layers.length - 1 && !state.layers[dest].visible) {
      dest++;
    }
    final next = [...state.layers];
    final item = next.removeAt(idx);
    next.insert(dest, item);
    _commit('Move Layer Forward', state.copyWith(layers: next));
  }

  void moveLayerBackward(String id) {
    final idx = state.layers.indexWhere((l) => l.id == id);
    if (idx <= 0) return;
    // Skip past any hidden layers so every tap produces an immediate visible swap
    int dest = idx - 1;
    while (dest > 0 && !state.layers[dest].visible) {
      dest--;
    }
    final next = [...state.layers];
    final item = next.removeAt(idx);
    next.insert(dest, item);
    _commit('Move Layer Backward', state.copyWith(layers: next));
  }

  void toggleGroupLayer(String id) {
    final matches = state.layers.where((l) => l.id == id);
    if (matches.isEmpty) return;
    final target = matches.first;
    if (target.groupId != null) {
      ungroupSelectedLayers();
    } else if (state.effectiveSelectedIds.length >= 2) {
      groupSelectedLayers();
    } else {
      toggleMultiSelectMode();
    }
  }

  void deleteLayer(String id) {
    final remaining = state.layers.where((l) => l.id != id).toList();
    _commit(
      'Delete Layer',
      state.copyWith(
        layers: remaining,
        clearSelection: state.selectedLayerId == id,
        clearInnerCrop: state.innerCropLayerId == id,
      ),
    );
  }

  void duplicateLayer(String id) {
    final matches = state.layers.where((l) => l.id == id);
    if (matches.isEmpty) return;
    final target = matches.first;
    final copy = target.copyWith(
      id: const Uuid().v4(),
      name: '${target.name} Copy',
      isCollageCell: false,
      x: (target.x + 0.05).clamp(0.1, 0.9),
      y: (target.y + 0.05).clamp(0.1, 0.9),
    );
    _commit(
      'Duplicate Layer',
      state.copyWith(
        layers: [...state.layers, copy],
        selectedLayerId: copy.id,
        clearInnerCrop: true,
      ),
    );
  }

  void reorderLayers(int oldIndex, int newIndex) {
    final reversed = state.layers.reversed.toList();
    if (newIndex > oldIndex) newIndex -= 1;
    final item = reversed.removeAt(oldIndex);
    reversed.insert(newIndex, item);
    _commit('Reorder Layers', state.copyWith(layers: reversed.reversed.toList()));
  }

  void groupVisibleLayers() {
    final visible = state.layers.where((l) => l.visible).toList();
    if (visible.length < 2) return;
    final groupId = 'grp_${const Uuid().v4().substring(0, 6)}';
    final next = state.layers
        .map((l) => l.visible ? l.copyWith(groupId: groupId) : l)
        .toList();
    final visibleIds = visible.map((l) => l.id).toSet();
    _commit(
      'Group Layers',
      state.copyWith(
        layers: next,
        selectedLayerId: visible.last.id,
        selectedLayerIds: visibleIds,
        multiSelectMode: false,
        clearInnerCrop: true,
      ),
    );
  }

  void mergeVisibleLayers() {
    final visible = state.layers.where((l) => l.visible).toList();
    if (visible.length < 2) return;
    final lockedTop = visible.last.copyWith(
      name: 'Merged (${visible.length})',
      groupId: null,
      clearGroupId: true,
    );
    final hidden = state.layers.where((l) => !l.visible).toList();
    _commit(
      'Merge Visible',
      state.copyWith(
        layers: [...hidden, lockedTop],
        selectedLayerId: lockedTop.id,
      ),
    );
  }

  // ---- Drawing ----

  void setBrush({
    BrushType? type,
    int? color,
    double? size,
    double? opacity,
    double? smoothing,
  }) {
    state = state.copyWith(
      activeBrush: type ?? state.activeBrush,
      brushColor: color ?? state.brushColor,
      brushSize: size ?? state.brushSize,
      brushOpacity: opacity ?? state.brushOpacity,
      brushSmoothing: smoothing ?? state.brushSmoothing,
    );
  }

  void startStroke(Offset normalizedPoint) {
    beginTransientEdit();
    final stroke = DrawStroke(
      id: const Uuid().v4(),
      brushType: state.activeBrush,
      points: [normalizedPoint],
      color: state.brushColor,
      size: state.brushSize,
      opacity: state.brushOpacity,
      smoothing: state.brushSmoothing,
    );
    updateTransient(state.copyWith(strokes: [...state.strokes, stroke]));
  }

  void appendStrokePoint(Offset normalizedPoint) {
    if (state.strokes.isEmpty) return;
    final last = state.strokes.last;
    final updated = last.copyWith(points: [...last.points, normalizedPoint]);
    final next = [...state.strokes]..[state.strokes.length - 1] = updated;
    updateTransient(state.copyWith(strokes: next));
  }

  void endStroke() {
    commitTransientEdit('Draw Stroke');
  }

  void undoStroke() {
    if (state.strokes.isEmpty) return;
    _commit(
      'Undo Stroke',
      state.copyWith(strokes: state.strokes.sublist(0, state.strokes.length - 1)),
    );
  }

  void clearStrokes() {
    if (state.strokes.isEmpty) return;
    _commit('Clear Drawing', state.copyWith(strokes: const []));
  }
}

final editorProvider = StateNotifierProvider<EditorNotifier, EditorState>((ref) {
  return EditorNotifier(ref);
});
