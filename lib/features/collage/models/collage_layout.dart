import 'dart:ui';

/// Defines a collage grid layout as normalized 0..1 cell rectangles.
class CollageLayout {
  final String id;
  final String name;
  final List<Rect> cells;

  const CollageLayout({
    required this.id,
    required this.name,
    required this.cells,
  });
}

/// 32 curated collage grid layouts (2 to 9 cells).
class CollageLayouts {
  CollageLayouts._();

  static List<Rect> _grid(int cols, int rows) {
    final rects = <Rect>[];
    final w = 1.0 / cols;
    final h = 1.0 / rows;
    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        rects.add(Rect.fromLTWH(c * w, r * h, w, h));
      }
    }
    return rects;
  }

  static final List<CollageLayout> all = [
    // 2 cells (5 variations)
    CollageLayout(id: 'c2_v', name: '2 Split V', cells: _grid(2, 1)),
    CollageLayout(id: 'c2_h', name: '2 Split H', cells: _grid(1, 2)),
    const CollageLayout(id: 'c2_70_30', name: '2 Wide Left', cells: [
      Rect.fromLTWH(0, 0, 0.68, 1),
      Rect.fromLTWH(0.68, 0, 0.32, 1),
    ]),
    const CollageLayout(id: 'c2_30_70', name: '2 Wide Right', cells: [
      Rect.fromLTWH(0, 0, 0.32, 1),
      Rect.fromLTWH(0.32, 0, 0.68, 1),
    ]),
    const CollageLayout(id: 'c2_top_heavy', name: '2 Feature Top', cells: [
      Rect.fromLTWH(0, 0, 1, 0.68),
      Rect.fromLTWH(0, 0.68, 1, 0.32),
    ]),

    // 3 cells (6 variations)
    CollageLayout(id: 'c3_cols', name: '3 Columns', cells: _grid(3, 1)),
    CollageLayout(id: 'c3_rows', name: '3 Rows', cells: _grid(1, 3)),
    const CollageLayout(id: 'c3_left_hero', name: '3 Hero Left', cells: [
      Rect.fromLTWH(0, 0, 0.55, 1),
      Rect.fromLTWH(0.55, 0, 0.45, 0.5),
      Rect.fromLTWH(0.55, 0.5, 0.45, 0.5),
    ]),
    const CollageLayout(id: 'c3_right_hero', name: '3 Hero Right', cells: [
      Rect.fromLTWH(0, 0, 0.45, 0.5),
      Rect.fromLTWH(0, 0.5, 0.45, 0.5),
      Rect.fromLTWH(0.45, 0, 0.55, 1),
    ]),
    const CollageLayout(id: 'c3_top_hero', name: '3 Hero Top', cells: [
      Rect.fromLTWH(0, 0, 1, 0.56),
      Rect.fromLTWH(0, 0.56, 0.5, 0.44),
      Rect.fromLTWH(0.5, 0.56, 0.5, 0.44),
    ]),
    const CollageLayout(id: 'c3_bot_hero', name: '3 Hero Bottom', cells: [
      Rect.fromLTWH(0, 0, 0.5, 0.44),
      Rect.fromLTWH(0.5, 0, 0.5, 0.44),
      Rect.fromLTWH(0, 0.44, 1, 0.56),
    ]),

    // 4 cells (6 variations)
    CollageLayout(id: 'c4_grid', name: '4 Grid 2x2', cells: _grid(2, 2)),
    CollageLayout(id: 'c4_cols', name: '4 Strips V', cells: _grid(4, 1)),
    CollageLayout(id: 'c4_rows', name: '4 Strips H', cells: _grid(1, 4)),
    const CollageLayout(id: 'c4_top_hero', name: '4 Banner Top', cells: [
      Rect.fromLTWH(0, 0, 1, 0.58),
      Rect.fromLTWH(0, 0.58, 0.333, 0.42),
      Rect.fromLTWH(0.333, 0.58, 0.334, 0.42),
      Rect.fromLTWH(0.667, 0.58, 0.333, 0.42),
    ]),
    const CollageLayout(id: 'c4_left_hero', name: '4 Sidebar Left', cells: [
      Rect.fromLTWH(0, 0, 0.6, 1),
      Rect.fromLTWH(0.6, 0, 0.4, 0.333),
      Rect.fromLTWH(0.6, 0.333, 0.4, 0.334),
      Rect.fromLTWH(0.6, 0.667, 0.4, 0.333),
    ]),
    const CollageLayout(id: 'c4_asym', name: '4 Magazine', cells: [
      Rect.fromLTWH(0, 0, 0.62, 0.55),
      Rect.fromLTWH(0.62, 0, 0.38, 0.55),
      Rect.fromLTWH(0, 0.55, 0.38, 0.45),
      Rect.fromLTWH(0.38, 0.55, 0.62, 0.45),
    ]),

    // 5 cells (5 variations)
    const CollageLayout(id: 'c5_2_3', name: '5 Duo + Trio', cells: [
      Rect.fromLTWH(0, 0, 0.5, 0.5),
      Rect.fromLTWH(0.5, 0, 0.5, 0.5),
      Rect.fromLTWH(0, 0.5, 0.333, 0.5),
      Rect.fromLTWH(0.333, 0.5, 0.334, 0.5),
      Rect.fromLTWH(0.667, 0.5, 0.333, 0.5),
    ]),
    const CollageLayout(id: 'c5_3_2', name: '5 Trio + Duo', cells: [
      Rect.fromLTWH(0, 0, 0.333, 0.5),
      Rect.fromLTWH(0.333, 0, 0.334, 0.5),
      Rect.fromLTWH(0.667, 0, 0.333, 0.5),
      Rect.fromLTWH(0, 0.5, 0.5, 0.5),
      Rect.fromLTWH(0.5, 0.5, 0.5, 0.5),
    ]),
    const CollageLayout(id: 'c5_center', name: '5 Spotlight', cells: [
      Rect.fromLTWH(0, 0, 0.5, 0.35),
      Rect.fromLTWH(0.5, 0, 0.5, 0.35),
      Rect.fromLTWH(0, 0.35, 1, 0.3),
      Rect.fromLTWH(0, 0.65, 0.5, 0.35),
      Rect.fromLTWH(0.5, 0.65, 0.5, 0.35),
    ]),
    const CollageLayout(id: 'c5_l_stack', name: '5 Editorial L', cells: [
      Rect.fromLTWH(0, 0, 0.55, 0.6),
      Rect.fromLTWH(0, 0.6, 0.55, 0.4),
      Rect.fromLTWH(0.55, 0, 0.45, 0.333),
      Rect.fromLTWH(0.55, 0.333, 0.45, 0.334),
      Rect.fromLTWH(0.55, 0.667, 0.45, 0.333),
    ]),
    const CollageLayout(id: 'c5_cross', name: '5 Mosaic', cells: [
      Rect.fromLTWH(0, 0, 0.333, 0.5),
      Rect.fromLTWH(0.333, 0, 0.667, 0.5),
      Rect.fromLTWH(0, 0.5, 0.333, 0.5),
      Rect.fromLTWH(0.333, 0.5, 0.334, 0.5),
      Rect.fromLTWH(0.667, 0.5, 0.333, 0.5),
    ]),

    // 6 cells (4 variations)
    CollageLayout(id: 'c6_3x2', name: '6 Grid 3x2', cells: _grid(3, 2)),
    CollageLayout(id: 'c6_2x3', name: '6 Grid 2x3', cells: _grid(2, 3)),
    const CollageLayout(id: 'c6_hero_tl', name: '6 Feature Corner', cells: [
      Rect.fromLTWH(0, 0, 0.667, 0.667),
      Rect.fromLTWH(0.667, 0, 0.333, 0.333),
      Rect.fromLTWH(0.667, 0.333, 0.333, 0.334),
      Rect.fromLTWH(0, 0.667, 0.333, 0.333),
      Rect.fromLTWH(0.333, 0.667, 0.334, 0.333),
      Rect.fromLTWH(0.667, 0.667, 0.333, 0.333),
    ]),
    const CollageLayout(id: 'c6_hero_br', name: '6 Reverse Corner', cells: [
      Rect.fromLTWH(0, 0, 0.333, 0.333),
      Rect.fromLTWH(0.333, 0, 0.334, 0.333),
      Rect.fromLTWH(0.667, 0, 0.333, 0.333),
      Rect.fromLTWH(0, 0.333, 0.333, 0.334),
      Rect.fromLTWH(0, 0.667, 0.333, 0.333),
      Rect.fromLTWH(0.333, 0.333, 0.667, 0.667),
    ]),

    // 7, 8, 9 cells (6 variations)
    const CollageLayout(id: 'c7_top1_6', name: '7 Banner + 6', cells: [
      Rect.fromLTWH(0, 0, 1, 0.4),
      Rect.fromLTWH(0, 0.4, 0.333, 0.3),
      Rect.fromLTWH(0.333, 0.4, 0.334, 0.3),
      Rect.fromLTWH(0.667, 0.4, 0.333, 0.3),
      Rect.fromLTWH(0, 0.7, 0.333, 0.3),
      Rect.fromLTWH(0.333, 0.7, 0.334, 0.3),
      Rect.fromLTWH(0.667, 0.7, 0.333, 0.3),
    ]),
    const CollageLayout(id: 'c7_film', name: '7 Cinema Strip', cells: [
      Rect.fromLTWH(0, 0, 0.333, 0.35),
      Rect.fromLTWH(0.333, 0, 0.334, 0.35),
      Rect.fromLTWH(0.667, 0, 0.333, 0.35),
      Rect.fromLTWH(0, 0.35, 0.5, 0.3),
      Rect.fromLTWH(0.5, 0.35, 0.5, 0.3),
      Rect.fromLTWH(0, 0.65, 0.5, 0.35),
      Rect.fromLTWH(0.5, 0.65, 0.5, 0.35),
    ]),
    CollageLayout(id: 'c8_4x2', name: '8 Grid 4x2', cells: _grid(4, 2)),
    CollageLayout(id: 'c8_2x4', name: '8 Grid 2x4', cells: _grid(2, 4)),
    CollageLayout(id: 'c9_3x3', name: '9 Grid 3x3', cells: _grid(3, 3)),
    const CollageLayout(id: 'c9_mosaic', name: '9 Studio Mosaic', cells: [
      Rect.fromLTWH(0, 0, 0.5, 0.333),
      Rect.fromLTWH(0.5, 0, 0.25, 0.333),
      Rect.fromLTWH(0.75, 0, 0.25, 0.333),
      Rect.fromLTWH(0, 0.333, 0.25, 0.334),
      Rect.fromLTWH(0.25, 0.333, 0.5, 0.334),
      Rect.fromLTWH(0.75, 0.333, 0.25, 0.334),
      Rect.fromLTWH(0, 0.667, 0.25, 0.333),
      Rect.fromLTWH(0.25, 0.667, 0.25, 0.333),
      Rect.fromLTWH(0.5, 0.667, 0.5, 0.333),
    ]),
  ];
}
