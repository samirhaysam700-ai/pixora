import 'package:flutter/material.dart';

/// Smooth shimmer loading placeholder for template cards and thumbnails.
class ShimmerBox extends StatefulWidget {
  final double width;
  final double height;
  final double borderRadius;

  const ShimmerBox({
    super.key,
    required this.width,
    required this.height,
    this.borderRadius = 16,
  });

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = isDark ? const Color(0xFF1C1C2B) : const Color(0xFFE6E6F2);
    final highlight = isDark ? const Color(0xFF2B2B42) : const Color(0xFFF5F5FC);

    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final v = _controller.value * 2 - 1;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(v - 1, -0.3),
              end: Alignment(v + 1, 0.3),
              colors: [base, highlight, base],
            ),
          ),
        );
      },
    );
  }
}
