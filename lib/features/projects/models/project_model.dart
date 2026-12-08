import '../../editor/models/editor_state.dart';

class ProjectModel {
  final String id;
  final String name;
  final DateTime updatedAt;
  final int canvasWidth;
  final int canvasHeight;
  final int accentColor;
  final Map<String, dynamic> documentJson;

  const ProjectModel({
    required this.id,
    required this.name,
    required this.updatedAt,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.accentColor,
    required this.documentJson,
  });

  factory ProjectModel.fromEditorState(EditorState state) {
    final accent = state.background.type.name == 'gradient' &&
            state.background.gradientColors.isNotEmpty
        ? state.background.gradientColors.first
        : state.background.solidColor;
    return ProjectModel(
      id: state.projectId,
      name: state.projectName,
      updatedAt: DateTime.now(),
      canvasWidth: state.canvasWidth,
      canvasHeight: state.canvasHeight,
      accentColor: accent,
      documentJson: state.toDocumentJson(),
    );
  }

  ProjectModel copyWith({
    String? id,
    String? name,
    DateTime? updatedAt,
    int? canvasWidth,
    int? canvasHeight,
    int? accentColor,
    Map<String, dynamic>? documentJson,
  }) {
    return ProjectModel(
      id: id ?? this.id,
      name: name ?? this.name,
      updatedAt: updatedAt ?? this.updatedAt,
      canvasWidth: canvasWidth ?? this.canvasWidth,
      canvasHeight: canvasHeight ?? this.canvasHeight,
      accentColor: accentColor ?? this.accentColor,
      documentJson: documentJson ?? this.documentJson,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAt': updatedAt.toIso8601String(),
        'canvasWidth': canvasWidth,
        'canvasHeight': canvasHeight,
        'accentColor': accentColor,
        'documentJson': documentJson,
      };

  factory ProjectModel.fromJson(Map<String, dynamic> json) {
    return ProjectModel(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Untitled Design',
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      canvasWidth: (json['canvasWidth'] as int?) ?? 1080,
      canvasHeight: (json['canvasHeight'] as int?) ?? 1080,
      accentColor: (json['accentColor'] as int?) ?? 0xFF7C5CFF,
      documentJson: Map<String, dynamic>.from(
        (json['documentJson'] as Map?) ?? const {},
      ),
    );
  }
}
