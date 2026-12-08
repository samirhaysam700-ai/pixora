import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';

/// Primary pill button with Pixora's violet-to-pink gradient, soft glowing shadow,
/// haptic feedback, and tactile spring-bounce press animation.
class GradientButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final double height;
  final EdgeInsetsGeometry? padding;
  final bool loading;
  final bool fullWidth;

  const GradientButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.gradient,
    this.height = 50,
    this.padding,
    this.loading = false,
    this.fullWidth = false,
  });

  @override
  State<GradientButton> createState() => _GradientButtonState();
}

class _GradientButtonState extends State<GradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null || widget.loading;

    return GestureDetector(
      onTapDown: disabled ? null : (_) => setState(() => _pressed = true),
      onTapUp: disabled
          ? null
          : (_) {
              setState(() => _pressed = false);
              HapticFeedback.lightImpact();
              widget.onTap?.call();
            },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: AppSpacing.fastAnim,
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: disabled ? 0.55 : 1.0,
          duration: AppSpacing.fastAnim,
          child: Container(
            height: widget.height,
            width: widget.fullWidth ? double.infinity : null,
            padding: widget.padding ?? const EdgeInsets.symmetric(horizontal: 22),
            decoration: BoxDecoration(
              gradient: widget.gradient ?? AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(AppSpacing.pillRadius),
              boxShadow: disabled ? const [] : AppColors.primaryGlow(opacity: 0.36, blur: 20),
            ),
            child: Row(
              mainAxisSize: widget.fullWidth ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.loading) ...[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  ),
                ] else ...[
                  if (widget.icon != null) ...[
                    Icon(widget.icon, color: Colors.white, size: 19),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    widget.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
