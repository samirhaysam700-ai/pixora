import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

/// Official Warda Editor emblem rendered from the branded icon artwork.
class PixoraLogo extends StatelessWidget {
  final double size;
  final bool showGlow;

  const PixoraLogo({
    super.key,
    this.size = 76,
    this.showGlow = true,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.26);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: showGlow ? AppColors.primaryGlow(opacity: 0.40, blur: 24) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/images/warda_icon.png',
        fit: BoxFit.cover,
      ),
    );
  }
}
