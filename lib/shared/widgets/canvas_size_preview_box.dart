import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/constants/canvas_presets.dart';
import '../../core/theme/app_colors.dart';

/// Proportional mini artboard preview icon (Canva / Photoshop style) that visually
/// demonstrates the exact aspect ratio & orientation (A4 tall, 1:1 square, 9:16 story,
/// 16:9 wide, 9×5 business card, etc.) inside a fixed bounding box!
class CanvasSizeMiniPreview extends StatelessWidget {
  final int widthPx;
  final int heightPx;
  final double boxSize;
  final bool active;
  final bool isDark;

  const CanvasSizeMiniPreview({
    super.key,
    required this.widthPx,
    required this.heightPx,
    this.boxSize = 36,
    this.active = false,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final safeW = math.max(1, widthPx).toDouble();
    final safeH = math.max(1, heightPx).toDouble();
    final aspect = (safeW / safeH).clamp(0.32, 3.1);
    final maxDim = boxSize - 6;

    double drawW;
    double drawH;
    if (aspect >= 1.0) {
      drawW = maxDim;
      drawH = (maxDim / aspect).clamp(9.0, maxDim);
    } else {
      drawH = maxDim;
      drawW = (maxDim * aspect).clamp(9.0, maxDim);
    }

    final fillColor = active
        ? Colors.white.withValues(alpha: 0.24)
        : (isDark ? const Color(0xFF25243A) : Colors.white);
    final borderColor = active
        ? Colors.white
        : AppColors.primaryViolet.withValues(alpha: isDark ? 0.85 : 0.72);

    return SizedBox(
      width: boxSize,
      height: boxSize,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: drawW,
          height: drawH,
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(3.5),
            border: Border.all(color: borderColor, width: 1.5),
            boxShadow: active
                ? null
                : [
                    BoxShadow(
                      color: AppColors.primaryViolet.withValues(alpha: 0.14),
                      blurRadius: 5,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: Center(
            child: Container(
              width: (drawW * 0.45).clamp(4.0, 14.0),
              height: 1.4,
              decoration: BoxDecoration(
                color: borderColor.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live animated visual preview card for Custom Size & Preset sheets:
/// shows the exact proportional artboard shape with horizontal/vertical dimension callouts
/// and orientation badge (Portrait / Landscape / Square), updating in real time as the user types!
class CanvasSizeLivePreviewCard extends StatelessWidget {
  final int widthPx;
  final int heightPx;
  final bool isAr;
  final bool isDark;
  final bool useCm;

  const CanvasSizeLivePreviewCard({
    super.key,
    required this.widthPx,
    required this.heightPx,
    required this.isAr,
    required this.isDark,
    required this.useCm,
  });

  @override
  Widget build(BuildContext context) {
    final safeW = math.max(100, widthPx);
    final safeH = math.max(100, heightPx);
    final aspect = (safeW / safeH).clamp(0.32, 3.0);

    const double maxBoxW = 108.0;
    const double maxBoxH = 74.0;
    double drawW;
    double drawH;
    if (aspect >= maxBoxW / maxBoxH) {
      drawW = maxBoxW;
      drawH = (maxBoxW / aspect).clamp(22.0, maxBoxH);
    } else {
      drawH = maxBoxH;
      drawW = (maxBoxH * aspect).clamp(22.0, maxBoxW);
    }

    final orientationLabel = (safeW - safeH).abs() <= (math.max(safeW, safeH) * 0.03)
        ? (isAr ? 'مربع (1:1)' : 'Square (1:1)')
        : (safeW > safeH
            ? (isAr ? 'أفقي (بالعرض)' : 'Landscape')
            : (isAr ? 'عمودي (بالطول)' : 'Portrait'));

    final cmText = CanvasPresets.formatCm(safeW, safeH, isAr);
    final pxText = '$safeW × $safeH px';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: AppColors.chipFill(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryViolet.withValues(alpha: 0.24),
        ),
      ),
      child: Row(
        children: [
          // Live morphing artboard preview box with subtle grid & dimension ratio
          Container(
            width: maxBoxW + 16,
            height: maxBoxH + 14,
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF151424)
                  : AppColors.primaryViolet.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                width: drawW,
                height: drawH,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF282642) : Colors.white,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: AppColors.primaryViolet,
                    width: 1.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryViolet.withValues(alpha: 0.20),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Center(
                  child: Text(
                    _ratioLabel(safeW, safeH),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: AppColors.primaryViolet,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    orientationLabel,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: AppColors.primaryViolet,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  useCm ? cmText : pxText,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w900,
                    color: AppColors.textPrimary(isDark),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  useCm ? pxText : cmText,
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _ratioLabel(int w, int h) {
    final r = w / h;
    if ((r - 1.0).abs() < 0.03) return '1:1';
    if ((r - 0.707).abs() < 0.025) return 'A4';
    if ((r - 1.414).abs() < 0.04) return 'A4 ↔';
    if ((r - 0.8).abs() < 0.03) return '4:5';
    if ((r - 0.5625).abs() < 0.03) return '9:16';
    if ((r - 1.777).abs() < 0.05) return '16:9';
    if ((r - 0.666).abs() < 0.03) return '2:3';
    if ((r - 1.5).abs() < 0.04) return '3:2';
    return r >= 1.0 ? '${r.toStringAsFixed(1)}:1' : '1:${(1 / r).toStringAsFixed(1)}';
  }
}
