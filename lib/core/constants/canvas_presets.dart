import 'package:flutter/material.dart';

class CanvasPreset {
  final String id;
  final String nameEn;
  final String nameAr;
  final int width;
  final int height;
  final IconData icon;
  final Color accent;

  const CanvasPreset({
    required this.id,
    required this.nameEn,
    required this.nameAr,
    required this.width,
    required this.height,
    required this.icon,
    required this.accent,
  });

  String label(bool isAr) => isAr ? nameAr : nameEn;
  double get aspectRatio => width / height;
  String get dimensionsText => '$width × $height';
}

class CanvasPresets {
  CanvasPresets._();

  static const List<CanvasPreset> all = [
    CanvasPreset(
      id: 'ig_post',
      nameEn: 'Instagram Post',
      nameAr: 'منشور إنستغرام',
      width: 1080,
      height: 1080,
      icon: Icons.grid_on_rounded,
      accent: Color(0xFFFF5CA8),
    ),
    CanvasPreset(
      id: 'story',
      nameEn: 'Story',
      nameAr: 'ستوري',
      width: 1080,
      height: 1920,
      icon: Icons.amp_stories_rounded,
      accent: Color(0xFF7C5CFF),
    ),
    CanvasPreset(
      id: 'yt_thumb',
      nameEn: 'YouTube Thumbnail',
      nameAr: 'صورة يوتيوب',
      width: 1280,
      height: 720,
      icon: Icons.play_circle_outline_rounded,
      accent: Color(0xFFFF4D6D),
    ),
    CanvasPreset(
      id: 'logo',
      nameEn: 'Logo',
      nameAr: 'شعار',
      width: 1000,
      height: 1000,
      icon: Icons.auto_awesome_rounded,
      accent: Color(0xFF00E0C6),
    ),
    CanvasPreset(
      id: 'poster',
      nameEn: 'Poster',
      nameAr: 'بوستر',
      width: 1200,
      height: 1600,
      icon: Icons.article_outlined,
      accent: Color(0xFFFFB703),
    ),
    CanvasPreset(
      id: 'cv',
      nameEn: 'CV / Resume',
      nameAr: 'سيرة ذاتية',
      width: 1240,
      height: 1754,
      icon: Icons.badge_outlined,
      accent: Color(0xFF38BDF8),
    ),
    CanvasPreset(
      id: 'fb_cover',
      nameEn: 'Facebook Cover',
      nameAr: 'غلاف فيسبوك',
      width: 1640,
      height: 624,
      icon: Icons.panorama_outlined,
      accent: Color(0xFF6366F1),
    ),
    CanvasPreset(
      id: 'a4',
      nameEn: 'A4 Print',
      nameAr: 'ورق A4',
      width: 1240,
      height: 1754,
      icon: Icons.description_outlined,
      accent: Color(0xFFA78BFA),
    ),
  ];
}
