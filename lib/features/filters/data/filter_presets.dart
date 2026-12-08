import '../../../core/utils/color_matrix_utils.dart';
import '../models/pixora_filter.dart';

/// 45 curated studio-grade ColorMatrix filters across all 11 categories.
class FilterPresets {
  FilterPresets._();

  static List<double> _compose(List<List<double>> mats) {
    var acc = ColorMatrixUtils.identity();
    for (final m in mats) {
      acc = ColorMatrixUtils.multiply(m, acc);
    }
    return acc;
  }

  static final PixoraFilter original = PixoraFilter(
    id: 'original',
    name: 'Original',
    category: FilterCategory.popular,
    matrix: ColorMatrixUtils.identity(),
  );

  static final List<PixoraFilter> all = [
    original,
    // --- POPULAR ---
    PixoraFilter(
      id: 'pixora_vivid',
      name: 'Pixora Vivid',
      category: FilterCategory.popular,
      matrix: _compose([
        ColorMatrixUtils.contrast(0.18),
        ColorMatrixUtils.saturation(0.28),
        ColorMatrixUtils.warmth(0.08),
      ]),
    ),
    PixoraFilter(
      id: 'golden_hour',
      name: 'Golden Hour',
      category: FilterCategory.popular,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.45),
        ColorMatrixUtils.contrast(0.12),
        ColorMatrixUtils.saturation(0.22),
        ColorMatrixUtils.brightness(0.06),
      ]),
    ),
    PixoraFilter(
      id: 'velvet_glow',
      name: 'Velvet Glow',
      category: FilterCategory.popular,
      matrix: _compose([
        ColorMatrixUtils.fade(0.22),
        ColorMatrixUtils.tint(0.18),
        ColorMatrixUtils.contrast(0.14),
      ]),
    ),
    PixoraFilter(
      id: 'crisp_hd',
      name: 'Crisp HD',
      category: FilterCategory.popular,
      matrix: _compose([
        ColorMatrixUtils.contrast(0.28),
        ColorMatrixUtils.saturation(0.16),
        ColorMatrixUtils.exposure(0.08),
      ]),
    ),

    // --- CINEMATIC ---
    PixoraFilter(
      id: 'teal_orange',
      name: 'Teal & Orange',
      category: FilterCategory.cinematic,
      matrix: const [
        1.22, -0.06, -0.08, 0, 8,
        -0.02, 1.06, 0.08, 0, 2,
        -0.12, 0.14, 1.18, 0, 12,
        0, 0, 0, 1, 0,
      ],
      defaultVignette: 0.25,
    ),
    PixoraFilter(
      id: 'cinema_noir',
      name: 'Noir',
      category: FilterCategory.cinematic,
      matrix: _compose([
        ColorMatrixUtils.saturation(-1.0),
        ColorMatrixUtils.contrast(0.48),
        ColorMatrixUtils.brightness(-0.08),
      ]),
      defaultVignette: 0.4,
      defaultGrain: 0.25,
    ),
    PixoraFilter(
      id: 'blockbuster',
      name: 'Blockbuster',
      category: FilterCategory.cinematic,
      matrix: const [
        1.18, 0.04, -0.10, 0, -4,
        -0.04, 1.08, 0.06, 0, -2,
        -0.06, 0.12, 1.24, 0, 10,
        0, 0, 0, 1, 0,
      ],
      defaultVignette: 0.3,
    ),
    PixoraFilter(
      id: 'anamorphic',
      name: 'Anamorphic',
      category: FilterCategory.cinematic,
      matrix: _compose([
        ColorMatrixUtils.warmth(-0.22),
        ColorMatrixUtils.contrast(0.24),
        ColorMatrixUtils.fade(0.16),
      ]),
    ),
    PixoraFilter(
      id: 'blade_2049',
      name: 'Dune Amber',
      category: FilterCategory.cinematic,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.55),
        ColorMatrixUtils.saturation(-0.18),
        ColorMatrixUtils.contrast(0.22),
      ]),
    ),

    // --- VINTAGE ---
    PixoraFilter(
      id: 'kodak_gold',
      name: 'Kodak Gold',
      category: FilterCategory.vintage,
      matrix: const [
        1.14, 0.06, -0.06, 0, 12,
        0.02, 1.05, -0.02, 0, 6,
        -0.08, 0.04, 0.86, 0, 14,
        0, 0, 0, 1, 0,
      ],
      defaultGrain: 0.2,
    ),
    PixoraFilter(
      id: 'polaroid_600',
      name: 'Polaroid',
      category: FilterCategory.vintage,
      matrix: _compose([
        ColorMatrixUtils.fade(0.32),
        ColorMatrixUtils.warmth(0.24),
        ColorMatrixUtils.tint(-0.12),
        ColorMatrixUtils.saturation(-0.15),
      ]),
      defaultVignette: 0.2,
    ),
    PixoraFilter(
      id: 'retro_70s',
      name: '70s Summer',
      category: FilterCategory.vintage,
      matrix: const [
        1.18, 0.10, 0.0, 0, 16,
        0.04, 1.02, 0.0, 0, 8,
        -0.06, 0.08, 0.78, 0, 18,
        0, 0, 0, 1, 0,
      ],
      defaultGrain: 0.28,
    ),
    PixoraFilter(
      id: 'sepia_chrome',
      name: 'Sepia Chrome',
      category: FilterCategory.vintage,
      matrix: const [
        0.55, 0.50, 0.15, 0, 14,
        0.35, 0.55, 0.14, 0, 8,
        0.22, 0.35, 0.25, 0, 4,
        0, 0, 0, 1, 0,
      ],
    ),
    PixoraFilter(
      id: 'faded_80s',
      name: '80s Fade',
      category: FilterCategory.vintage,
      matrix: _compose([
        ColorMatrixUtils.fade(0.45),
        ColorMatrixUtils.tint(0.22),
        ColorMatrixUtils.contrast(-0.12),
      ]),
    ),

    // --- PORTRAIT ---
    PixoraFilter(
      id: 'skin_soft',
      name: 'Skin Soft',
      category: FilterCategory.portrait,
      matrix: _compose([
        ColorMatrixUtils.brightness(0.10),
        ColorMatrixUtils.contrast(-0.08),
        ColorMatrixUtils.warmth(0.14),
        ColorMatrixUtils.fade(0.10),
      ]),
    ),
    PixoraFilter(
      id: 'studio_glow',
      name: 'Glow',
      category: FilterCategory.portrait,
      matrix: _compose([
        ColorMatrixUtils.exposure(0.14),
        ColorMatrixUtils.warmth(0.12),
        ColorMatrixUtils.tint(0.10),
        ColorMatrixUtils.saturation(0.12),
      ]),
    ),
    PixoraFilter(
      id: 'peach_beauty',
      name: 'Peach Tone',
      category: FilterCategory.portrait,
      matrix: const [
        1.08, 0.04, 0.0, 0, 12,
        0.02, 1.02, 0.0, 0, 6,
        0.0, 0.02, 0.94, 0, 8,
        0, 0, 0, 1, 0,
      ],
    ),
    PixoraFilter(
      id: 'editorial',
      name: 'Editorial',
      category: FilterCategory.portrait,
      matrix: _compose([
        ColorMatrixUtils.contrast(0.22),
        ColorMatrixUtils.saturation(-0.20),
        ColorMatrixUtils.brightness(0.04),
      ]),
    ),

    // --- B&W ---
    PixoraFilter(
      id: 'bw_classic',
      name: 'Classic B&W',
      category: FilterCategory.bw,
      matrix: ColorMatrixUtils.saturation(-1.0),
    ),
    PixoraFilter(
      id: 'bw_high_contrast',
      name: 'High Contrast',
      category: FilterCategory.bw,
      matrix: _compose([
        ColorMatrixUtils.saturation(-1.0),
        ColorMatrixUtils.contrast(0.55),
      ]),
    ),
    PixoraFilter(
      id: 'bw_silver',
      name: 'Silver Matte',
      category: FilterCategory.bw,
      matrix: _compose([
        ColorMatrixUtils.saturation(-1.0),
        ColorMatrixUtils.fade(0.32),
        ColorMatrixUtils.contrast(0.15),
      ]),
      defaultGrain: 0.25,
    ),
    PixoraFilter(
      id: 'bw_infrared',
      name: 'Infrared',
      category: FilterCategory.bw,
      matrix: const [
        0.15, 0.85, 0.0, 0, 10,
        0.15, 0.85, 0.0, 0, 10,
        0.15, 0.85, 0.0, 0, 10,
        0, 0, 0, 1, 0,
      ],
    ),

    // --- FILM GRAIN ---
    PixoraFilter(
      id: 'portra_400',
      name: 'Portra 400',
      category: FilterCategory.filmGrain,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.18),
        ColorMatrixUtils.fade(0.16),
        ColorMatrixUtils.saturation(0.08),
      ]),
      defaultGrain: 0.32,
    ),
    PixoraFilter(
      id: 'cinestill_800t',
      name: 'CineStill 800T',
      category: FilterCategory.filmGrain,
      matrix: _compose([
        ColorMatrixUtils.warmth(-0.30),
        ColorMatrixUtils.tint(0.14),
        ColorMatrixUtils.contrast(0.24),
      ]),
      defaultGrain: 0.36,
    ),
    PixoraFilter(
      id: 'fuji_superia',
      name: 'Superia 400',
      category: FilterCategory.filmGrain,
      matrix: _compose([
        ColorMatrixUtils.tint(-0.18),
        ColorMatrixUtils.saturation(0.18),
        ColorMatrixUtils.fade(0.14),
      ]),
      defaultGrain: 0.30,
    ),
    PixoraFilter(
      id: 'ilford_hp5',
      name: 'Ilford HP5',
      category: FilterCategory.filmGrain,
      matrix: _compose([
        ColorMatrixUtils.saturation(-1.0),
        ColorMatrixUtils.contrast(0.26),
        ColorMatrixUtils.fade(0.18),
      ]),
      defaultGrain: 0.45,
    ),

    // --- NEON & CYBERPUNK ---
    PixoraFilter(
      id: 'cyber_pink',
      name: 'Cyber Pink',
      category: FilterCategory.neonCyberpunk,
      matrix: const [
        1.28, 0.0, 0.22, 0, 10,
        -0.08, 0.92, 0.14, 0, -4,
        0.18, 0.10, 1.32, 0, 18,
        0, 0, 0, 1, 0,
      ],
    ),
    PixoraFilter(
      id: 'tokyo_night',
      name: 'Tokyo Night',
      category: FilterCategory.neonCyberpunk,
      matrix: const [
        1.10, -0.05, 0.25, 0, -8,
        0.0, 1.12, 0.18, 0, 4,
        0.20, 0.15, 1.38, 0, 16,
        0, 0, 0, 1, 0,
      ],
      defaultVignette: 0.3,
    ),
    PixoraFilter(
      id: 'synthwave',
      name: 'Synthwave',
      category: FilterCategory.neonCyberpunk,
      matrix: ColorMatrixUtils.duotone(0xFF1A0B3B, 0xFFFF5CA8, 0.65),
    ),
    PixoraFilter(
      id: 'acid_teal',
      name: 'Acid Teal',
      category: FilterCategory.neonCyberpunk,
      matrix: ColorMatrixUtils.duotone(0xFF0A122A, 0xFF00E0C6, 0.58),
    ),

    // --- PASTEL ---
    PixoraFilter(
      id: 'cotton_candy',
      name: 'Cotton Candy',
      category: FilterCategory.pastel,
      matrix: _compose([
        ColorMatrixUtils.fade(0.28),
        ColorMatrixUtils.tint(0.25),
        ColorMatrixUtils.brightness(0.12),
        ColorMatrixUtils.saturation(-0.12),
      ]),
    ),
    PixoraFilter(
      id: 'mint_breeze',
      name: 'Mint Breeze',
      category: FilterCategory.pastel,
      matrix: _compose([
        ColorMatrixUtils.fade(0.22),
        ColorMatrixUtils.warmth(-0.22),
        ColorMatrixUtils.tint(-0.18),
        ColorMatrixUtils.brightness(0.10),
      ]),
    ),
    PixoraFilter(
      id: 'lavender_haze',
      name: 'Lavender',
      category: FilterCategory.pastel,
      matrix: const [
        1.04, 0.04, 0.10, 0, 14,
        0.02, 0.98, 0.08, 0, 10,
        0.10, 0.06, 1.14, 0, 22,
        0, 0, 0, 1, 0,
      ],
    ),
    PixoraFilter(
      id: 'cream_milk',
      name: 'Cream',
      category: FilterCategory.pastel,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.20),
        ColorMatrixUtils.fade(0.30),
        ColorMatrixUtils.contrast(-0.12),
      ]),
    ),

    // --- MOODY ---
    PixoraFilter(
      id: 'dark_academia',
      name: 'Dark Academia',
      category: FilterCategory.moody,
      matrix: _compose([
        ColorMatrixUtils.brightness(-0.14),
        ColorMatrixUtils.contrast(0.28),
        ColorMatrixUtils.saturation(-0.32),
        ColorMatrixUtils.warmth(0.22),
      ]),
      defaultVignette: 0.42,
    ),
    PixoraFilter(
      id: 'obsidian',
      name: 'Obsidian',
      category: FilterCategory.moody,
      matrix: _compose([
        ColorMatrixUtils.brightness(-0.18),
        ColorMatrixUtils.contrast(0.35),
        ColorMatrixUtils.saturation(-0.45),
        ColorMatrixUtils.warmth(-0.18),
      ]),
      defaultVignette: 0.38,
    ),
    PixoraFilter(
      id: 'forest_mist',
      name: 'Forest Mist',
      category: FilterCategory.moody,
      matrix: _compose([
        ColorMatrixUtils.tint(-0.22),
        ColorMatrixUtils.saturation(-0.28),
        ColorMatrixUtils.fade(0.24),
        ColorMatrixUtils.brightness(-0.08),
      ]),
    ),
    PixoraFilter(
      id: 'stormy_blue',
      name: 'Stormy',
      category: FilterCategory.moody,
      matrix: _compose([
        ColorMatrixUtils.warmth(-0.38),
        ColorMatrixUtils.contrast(0.26),
        ColorMatrixUtils.saturation(-0.26),
      ]),
    ),

    // --- FOOD ---
    PixoraFilter(
      id: 'fresh_bite',
      name: 'Fresh Bite',
      category: FilterCategory.food,
      matrix: _compose([
        ColorMatrixUtils.saturation(0.32),
        ColorMatrixUtils.brightness(0.10),
        ColorMatrixUtils.warmth(0.18),
        ColorMatrixUtils.contrast(0.14),
      ]),
    ),
    PixoraFilter(
      id: 'espresso',
      name: 'Espresso',
      category: FilterCategory.food,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.36),
        ColorMatrixUtils.contrast(0.24),
        ColorMatrixUtils.saturation(-0.10),
        ColorMatrixUtils.brightness(-0.06),
      ]),
    ),
    PixoraFilter(
      id: 'citrus_pop',
      name: 'Citrus Pop',
      category: FilterCategory.food,
      matrix: _compose([
        ColorMatrixUtils.saturation(0.42),
        ColorMatrixUtils.exposure(0.10),
        ColorMatrixUtils.warmth(0.12),
      ]),
    ),

    // --- TRAVEL ---
    PixoraFilter(
      id: 'santorini',
      name: 'Santorini',
      category: FilterCategory.travel,
      matrix: const [
        1.02, 0.0, 0.0, 0, 8,
        0.0, 1.08, 0.06, 0, 8,
        -0.04, 0.12, 1.24, 0, 14,
        0, 0, 0, 1, 0,
      ],
    ),
    PixoraFilter(
      id: 'sahara_sun',
      name: 'Sahara',
      category: FilterCategory.travel,
      matrix: _compose([
        ColorMatrixUtils.warmth(0.48),
        ColorMatrixUtils.contrast(0.16),
        ColorMatrixUtils.fade(0.12),
      ]),
    ),
    PixoraFilter(
      id: 'alpine_crisp',
      name: 'Alpine',
      category: FilterCategory.travel,
      matrix: _compose([
        ColorMatrixUtils.warmth(-0.20),
        ColorMatrixUtils.contrast(0.24),
        ColorMatrixUtils.saturation(0.18),
      ]),
    ),
    PixoraFilter(
      id: 'tropical_teal',
      name: 'Tropical',
      category: FilterCategory.travel,
      matrix: _compose([
        ColorMatrixUtils.saturation(0.36),
        ColorMatrixUtils.tint(-0.16),
        ColorMatrixUtils.brightness(0.08),
      ]),
    ),
  ];

  static PixoraFilter byId(String id, [List<PixoraFilter> custom = const []]) {
    for (final f in custom) {
      if (f.id == id) return f;
    }
    return all.firstWhere((f) => f.id == id, orElse: () => original);
  }
}
