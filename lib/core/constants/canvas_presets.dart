import 'package:flutter/material.dart';

class CanvasPreset {
  final String id;
  final String nameEn;
  final String nameAr;
  final int width;
  final int height;
  final String? cmLabel;
  final IconData icon;
  final List<Color> gradient;

  const CanvasPreset({
    required this.id,
    required this.nameEn,
    required this.nameAr,
    required this.width,
    required this.height,
    this.cmLabel,
    required this.icon,
    required this.gradient,
  });

  String label(bool isAr) => isAr ? nameAr : nameEn;
  Color get accent => gradient.first;
  double get aspectRatio => width / height;
  String get dimensionsText => cmLabel ?? CanvasPresets.formatCm(width, height, false);
  String cmText(bool isAr) => CanvasPresets.formatCm(width, height, isAr);
}

/// Exact ISO-216 (300 DPI, 118.110236 px/cm) print sizes & standard social formats.
class CanvasPresets {
  CanvasPresets._();

  static const double pxPerCm300Dpi = 118.110236;

  static String _fmtNum(double v) {
    final s = v.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  /// Formats any pixel width × height cleanly in exact centimeters (at 300 DPI).
  static String formatCm(int widthPx, int heightPx, bool isAr) {
    final wCm = widthPx / pxPerCm300Dpi;
    final hCm = heightPx / pxPerCm300Dpi;
    final unit = isAr ? 'سم' : 'cm';
    return '${_fmtNum(wCm)} × ${_fmtNum(hCm)} $unit';
  }

  static const List<CanvasPreset> all = [
    CanvasPreset(
      id: 'a4',
      nameEn: 'A4 Document',
      nameAr: 'مستند A4',
      width: 2480,
      height: 3508,
      cmLabel: '21 × 29.7 cm',
      icon: Icons.description_outlined,
      gradient: [Color(0xFF3B82F6), Color(0xFF7C3AED)],
    ),
    CanvasPreset(
      id: 'ig_post',
      nameEn: 'Instagram Post',
      nameAr: 'منشور إنستغرام',
      width: 1080,
      height: 1080,
      icon: Icons.photo_camera_outlined,
      gradient: [Color(0xFFF58529), Color(0xFFDD2A7B)],
    ),
    CanvasPreset(
      id: 'ig_portrait',
      nameEn: 'Instagram 4:5',
      nameAr: 'منشور 4:5',
      width: 1080,
      height: 1350,
      icon: Icons.crop_portrait_rounded,
      gradient: [Color(0xFFEC4899), Color(0xFF8B5CF6)],
    ),
    CanvasPreset(
      id: 'story',
      nameEn: 'Story / Reels',
      nameAr: 'ستوري',
      width: 1080,
      height: 1920,
      icon: Icons.amp_stories_rounded,
      gradient: [Color(0xFFFF4D6D), Color(0xFFFF758F)],
    ),
    CanvasPreset(
      id: 'photo_10x15',
      nameEn: 'Photo 10×15 cm',
      nameAr: 'صورة 10×15 سم',
      width: 1181,
      height: 1772,
      cmLabel: '10 × 15 cm',
      icon: Icons.photo_size_select_actual_outlined,
      gradient: [Color(0xFF00C4CC), Color(0xFF0EA5E9)],
    ),
    CanvasPreset(
      id: 'square_5x5',
      nameEn: 'Square 5×5 cm',
      nameAr: 'مربع 5×5 سم',
      width: 591,
      height: 591,
      cmLabel: '5 × 5 cm',
      icon: Icons.crop_square_rounded,
      gradient: [Color(0xFF10B981), Color(0xFF06B6D4)],
    ),
    CanvasPreset(
      id: 'a5',
      nameEn: 'A5 Flyer',
      nameAr: 'ورق A5',
      width: 1748,
      height: 2480,
      cmLabel: '14.8 × 21 cm',
      icon: Icons.article_outlined,
      gradient: [Color(0xFF6366F1), Color(0xFF00C4CC)],
    ),
    CanvasPreset(
      id: 'a3',
      nameEn: 'A3 Poster',
      nameAr: 'بوستر A3',
      width: 3508,
      height: 4961,
      cmLabel: '29.7 × 42 cm',
      icon: Icons.aspect_ratio_rounded,
      gradient: [Color(0xFFF97316), Color(0xFFEF4444)],
    ),
    CanvasPreset(
      id: 'logo',
      nameEn: 'Logo',
      nameAr: 'شعار',
      width: 1080,
      height: 1080,
      icon: Icons.auto_awesome_rounded,
      gradient: [Color(0xFF00C4CC), Color(0xFF5E2BFF)],
    ),
    CanvasPreset(
      id: 'yt_thumb',
      nameEn: 'YouTube HD',
      nameAr: 'صورة يوتيوب',
      width: 1920,
      height: 1080,
      icon: Icons.play_circle_outline_rounded,
      gradient: [Color(0xFFEF4444), Color(0xFFF97316)],
    ),
    CanvasPreset(
      id: 'biz_card',
      nameEn: 'Business Card',
      nameAr: 'كارت شخصي',
      width: 1063,
      height: 591,
      cmLabel: '9 × 5 cm',
      icon: Icons.badge_outlined,
      gradient: [Color(0xFF8B5CF6), Color(0xFF6366F1)],
    ),
    CanvasPreset(
      id: 'fb_cover',
      nameEn: 'Facebook Cover',
      nameAr: 'غلاف فيسبوك',
      width: 1640,
      height: 624,
      icon: Icons.panorama_outlined,
      gradient: [Color(0xFF2563EB), Color(0xFF06B6D4)],
    ),
  ];
}
