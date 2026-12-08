import 'dart:ui';

enum BrushType { pen, marker, highlighter, spray, neonGlow, eraser }

class DrawStroke {
  final String id;
  final BrushType brushType;
  final List<Offset> points; // normalized 0..1 relative to canvas size
  final int color;
  final double size; // 2..60
  final double opacity; // 0.1..1.0
  final double smoothing; // 0..1

  const DrawStroke({
    required this.id,
    required this.brushType,
    required this.points,
    required this.color,
    required this.size,
    required this.opacity,
    this.smoothing = 0.5,
  });

  DrawStroke copyWith({List<Offset>? points}) {
    return DrawStroke(
      id: id,
      brushType: brushType,
      points: points ?? this.points,
      color: color,
      size: size,
      opacity: opacity,
      smoothing: smoothing,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'brushType': brushType.name,
        'points': points.map((p) => [p.dx, p.dy]).toList(),
        'color': color,
        'size': size,
        'opacity': opacity,
        'smoothing': smoothing,
      };

  factory DrawStroke.fromJson(Map<String, dynamic> json) {
    final pts = (json['points'] as List? ?? const []).map((p) {
      final pair = p as List;
      return Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble());
    }).toList();

    return DrawStroke(
      id: json['id'] as String,
      brushType: BrushType.values.firstWhere(
        (b) => b.name == json['brushType'],
        orElse: () => BrushType.pen,
      ),
      points: pts,
      color: (json['color'] as int?) ?? 0xFFFFFFFF,
      size: (json['size'] as num?)?.toDouble() ?? 8.0,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.5,
    );
  }
}
