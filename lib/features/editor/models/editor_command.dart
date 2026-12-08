import 'editor_state.dart';

/// Command pattern abstraction for deterministic Undo / Redo history.
abstract class EditorCommand {
  String get description;
  EditorState execute(EditorState current);
  EditorState undo(EditorState current);
}

/// Snapshot-backed state transition command ensuring every complex mutation
/// (layer reorder, adjust batch, draw stroke, AI edit, template apply) is
/// cleanly reversible and replayable.
class SnapshotCommand implements EditorCommand {
  @override
  final String description;
  final EditorState before;
  final EditorState after;

  const SnapshotCommand({
    required this.description,
    required this.before,
    required this.after,
  });

  @override
  EditorState execute(EditorState current) => after;

  @override
  EditorState undo(EditorState current) => before;
}
