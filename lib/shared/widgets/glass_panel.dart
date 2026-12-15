import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';

/// Lightweight translucent glass-styled panel optimized for 60 FPS on low-end
/// Android GPUs (avoids expensive per-card BackdropFilter framebuffer copies).
class GlassPanel extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;
  final Color? tint;
  final Color? borderColor;
  final List<BoxShadow>? boxShadow;
  final double? width;
  final double? height;

  const GlassPanel({
    super.key,
    required this.child,
    this.borderRadius = AppSpacing.cardRadius,
    this.padding,
    this.margin,
    this.blur = 20.0,
    this.tint,
    this.borderColor,
    this.boxShadow,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);

    return Container(
      width: width,
      height: height,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: tint ??
            (isDark
                ? AppColors.darkSurface.withValues(alpha: 0.92)
                : Colors.white.withValues(alpha: 0.95)),
        borderRadius: radius,
        border: Border.all(
          color: borderColor ?? AppColors.glassBorder(isDark),
          width: 1.0,
        ),
        boxShadow: boxShadow ??
            [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.06),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
      ),
      child: child,
    );
  }
}
