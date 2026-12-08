import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

/// Vector Pixora emblem with soft ambient gradient glow.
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
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: showGlow ? AppColors.primaryGlow(opacity: 0.55, blur: 32) : null,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size * 0.62, size * 0.62),
            painter: _PixoraGlyphPainter(),
          ),
        ],
      ),
    );
  }
}

class _PixoraGlyphPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.16
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(size.width * 0.24, size.height * 0.85)
      ..lineTo(size.width * 0.24, size.height * 0.16)
      ..lineTo(size.width * 0.56, size.height * 0.16)
      ..cubicTo(
        size.width * 0.82,
        size.height * 0.16,
        size.width * 0.82,
        size.height * 0.56,
        size.width * 0.56,
        size.height * 0.56,
      )
      ..lineTo(size.width * 0.24, size.height * 0.56);

    canvas.drawPath(path, pPaint);

    // Teal spark accent
    final sparkPaint = Paint()
      ..color = AppColors.secondaryTeal
      ..style = PaintingStyle.fill;

    final cx = size.width * 0.76;
    final cy = size.height * 0.76;
    final r = size.width * 0.18;
    final spark = Path()
      ..moveTo(cx, cy - r)
      ..quadraticBezierTo(cx, cy, cx + r, cy)
      ..quadraticBezierTo(cx, cy, cx, cy + r)
      ..quadraticBezierTo(cx, cy, cx - r, cy)
      ..quadraticBezierTo(cx, cy, cx, cy - r)
      ..close();

    canvas.drawPath(spark, sparkPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
