import 'dart:async';
import 'dart:ui';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../../templates/models/template_model.dart';
import '../models/adjustment_state.dart';
import '../models/background_state.dart';
import '../models/crop_state.dart';
import '../models/draw_stroke.dart';
import '../models/editor_command.dart';
import '../models/editor_layer.dart';
import '../models/editor_state.dart';
import '../models/effect_state.dart';
import '../services/ai_service.dart';

final aiServiceProvider = Provider<AiService>((ref) => AiService());

/// Core Riverpod state controller for Pixora Editor.
/// Implements Command-Pattern Undo/Redo and 10-second automatic Hive JSON saving.
class EditorNotifier extends StateNotifier<EditorState> {
  final Ref _ref;
  final List<EditorCommand> _undoStack = [];
  final List<EditorCommand> _redoStack = [];
  static const int _maxHistory = 60;

  Timer? _autosaveTimer;
  bool _dirty = false;
  EditorState? _gestureStartSnapshot;

  EditorNotifier(this._ref)
      : super(EditorState(projectId: const Uuid().v4())) {
    _startAutosaveLoop();
  }

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void _startAutosaveLoop() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_dirty) {
        saveProjectNow();
      }
    });
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    super.dispose();
  }

  /// Pushes a reversible command onto the history stack.
  void _commit(String description, EditorState next) {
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
    _dirty = true;
  }

  /// Live mutation during drags/sliders without spamming history; call
  /// [beginTransientEdit] before and [commitTransientEdit] on end.
  void beginTransientEdit() {
    _gestureStartSnapshot ??= state;
  }

  void updateTransient(EditorState next) {
    state = next;
    _dirty = true;
  }

  void commitTransientEdit(String description) {
    final before = _gestureStartSnapshot;
    _gestureStartSnapshot = null;
    if (before == null || identical(before, state)) return;
    _undoStack.add(SnapshotCommand(
      description: description,
      before: before,
      after: state,
    ));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _dirty = true;
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    final cmd = _undoStack.removeLast();
    _redoStack.add(cmd);
    state = cmd.undo(state);
    _dirty = true;
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    final cmd = _redoStack.removeLast();
    _undoStack.add(cmd);
    state = cmd.execute(state);
    _dirty = true;
  }

  Future<void> saveProjectNow() async {
    final project = ProjectModel.fromEditorState(state);
    await _ref.read(projectsProvider.notifier).upsert(project);
    _dirty = false;
    state = state.copyWith(lastSavedAt: DateTime.now());
  }

  // ---- Project initialization ----

  void startBlank({
    String name = 'New Design',
    int width = 1080,
    int height = 1080,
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
    _dirty = true;
    saveProjectNow();
  }

  void startFromPhoto({
    required String previewPath,
    required String fullResPath,
    String name = 'Photo Edit',
  }) {
    _undoStack.clear();
    _redoStack.clear();
    final photoLayer = EditorLayer(
      id: const Uuid().v4(),
      name: name,
      type: LayerType.image,
      imagePath: previewPath,
      fullResImagePath: fullResPath,
      x: 0.5,
      y: 0.5,
      width: 280,
      height: 280,
      cornerRadius: 0,
    );
    state = EditorState(
      projectId: const Uuid().v4(),
      projectName: name,
      canvasWidth: 1080,
      canvasHeight: 1350,
      background: const BackgroundState(
        type: BackgroundType.solid,
        solidColor: 0xFFFFFFFF,
      ),
      layers: [photoLayer],
      selectedLayerId: photoLayer.id,
    );
    _dirty = true;
    saveProjectNow();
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
    _dirty = true;
    saveProjectNow();
  }

  void applyTemplateToCurrent(TemplateModel template) {
    _commit(
      'Apply Template',
      state.copyWith(
        canvasWidth: template.width,
        canvasHeight: template.height,
        background: template.background,
        layers: template.layers
            .map((l) => l.copyWith(id: const Uuid().v4()))
            .toList(),
        clearSelection: true,
      ),
    );
  }

  void openProject(ProjectModel project) {
    _undoStack.clear();
    _redoStack.clear();
    if (project.documentJson.isNotEmpty) {
      state = EditorState.fromDocumentJson(project.documentJson);
    } else {
      state = EditorState(
        projectId: project.id,
        projectName: project.name,
        canvasWidth: project.canvasWidth,
        canvasHeight: project.canvasHeight,
      );
    }
    _dirty = false;
  }

  // ---- UI state ----

  void setTool(EditorTool tool) {
    state = state.copyWith(
      activeTool: state.activeTool == tool ? EditorTool.none : tool,
    );
  }

  void closeTool() {
    state = state.copyWith(activeTool: EditorTool.none);
  }

  void selectLayer(String? id) {
    if (id == null) {
      state = state.copyWith(clearSelection: true);
    } else {
      state = state.copyWith(selectedLayerId: id);
    }
  }

  void toggleGrid() {
    state = state.copyWith(showGrid: !state.showGrid);
  }

  void setComparing(bool comparing) {
    state = state.copyWith(comparingOriginal: comparing);
  }

  void setZoom(double zoom) {
    state = state.copyWith(canvasZoom: zoom.clamp(0.4, 5.0));
  }

  void renameProject(String name) {
    state = state.copyWith(projectName: name);
    _dirty = true;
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
      _commit('Crop & Transform', state.copyWith(crop: crop));
    } else {
      updateTransient(state.copyWith(crop: crop));
    }
  }

  void setBackground(BackgroundState bg) {
    _commit('Background', state.copyWith(background: bg));
  }

  // ---- Layers ----

  EditorLayer addTextLayer({String text = 'warda editor', String fontFamily = 'Cairo'}) {
    final isLightCanvas = state.background.type == BackgroundType.solid &&
        state.background.solidColor == 0xFFFFFFFF;
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: text.split('\n').first,
      type: LayerType.text,
      text: text,
      fontFamily: fontFamily,
      fontSize: 38,
      fontWeight: 800,
      color: isLightCanvas ? 0xFF12121F : 0xFFFFFFFF,
      hasShadow: !isLightCanvas,
    );
    _commit(
      'Add Text',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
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
      ),
    );
    return layer;
  }

  EditorLayer addImageLayer(String previewPath, {String? fullResPath}) {
    final layer = EditorLayer(
      id: const Uuid().v4(),
      name: 'Image',
      type: LayerType.image,
      imagePath: previewPath,
      fullResImagePath: fullResPath ?? previewPath,
      width: 220,
      height: 220,
      cornerRadius: 8,
    );
    _commit(
      'Add Image',
      state.copyWith(
        layers: [...state.layers, layer],
        selectedLayerId: layer.id,
      ),
    );
    return layer;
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

  void deleteLayer(String id) {
    final remaining = state.layers.where((l) => l.id != id).toList();
    _commit(
      'Delete Layer',
      state.copyWith(
        layers: remaining,
        clearSelection: state.selectedLayerId == id,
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
      x: (target.x + 0.05).clamp(0.1, 0.9),
      y: (target.y + 0.05).clamp(0.1, 0.9),
    );
    _commit(
      'Duplicate Layer',
      state.copyWith(
        layers: [...state.layers, copy],
        selectedLayerId: copy.id,
      ),
    );
  }

  void reorderLayers(int oldIndex, int newIndex) {
    // UI displays top-most layer first (reversed order)
    final reversed = state.layers.reversed.toList();
    if (newIndex > oldIndex) newIndex -= 1;
    final item = reversed.removeAt(oldIndex);
    reversed.insert(newIndex, item);
    _commit('Reorder Layers', state.copyWith(layers: reversed.reversed.toList()));
  }

  void groupVisibleLayers() {
    final groupId = 'grp_${const Uuid().v4().substring(0, 6)}';
    final next = state.layers
        .map((l) => l.visible ? l.copyWith(groupId: groupId) : l)
        .toList();
    _commit('Group Layers', state.copyWith(layers: next));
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
