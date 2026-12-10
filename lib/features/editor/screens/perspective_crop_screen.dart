import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
import '../services/image_enhancer_service.dart';

/// 4-Corner Perspective Straightener & Printed-Photo Scanner:
/// Auto-detects the 4 corners of any photographed printed paper photo on a table/hand,
/// lets the user drag each corner precisely, and flattens it via true Homography warp!
class PerspectiveCropScreen extends StatefulWidget {
  final String imagePath;

  const PerspectiveCropScreen({
    super.key,
    required this.imagePath,
  });

  @override
  State<PerspectiveCropScreen> createState() => _PerspectiveCropScreenState();
}

class _PerspectiveCropScreenState extends State<PerspectiveCropScreen> {
  final GlobalKey _imgKey = GlobalKey();
  double _aspectRatio = 0.75;
  bool _loading = true;
  bool _applying = false;
  int? _activeCorner;

  // [TL, TR, BR, BL] normalized 0..1
  List<Offset> _corners = const [
    Offset(0.06, 0.06),
    Offset(0.94, 0.06),
    Offset(0.94, 0.94),
    Offset(0.06, 0.94),
  ];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final dim = await ImageHelper.readImageDimensions(widget.imagePath);
      final detected =
          await ImageEnhancerService.detectPaperCorners(widget.imagePath);
      if (!mounted) return;
      setState(() {
        _aspectRatio = dim.aspectRatio.clamp(0.35, 2.5);
        _corners = List<Offset>.from(detected);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _updateCorner(int index, Offset globalPos) {
    final box = _imgKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPos);
    final nx = (local.dx / math.max(1.0, box.size.width)).clamp(0.0, 1.0);
    final ny = (local.dy / math.max(1.0, box.size.height)).clamp(0.0, 1.0);
    setState(() {
      final next = List<Offset>.from(_corners);
      next[index] = Offset(nx, ny);
      _corners = next;
    });
  }

  Future<void> _apply() async {
    if (_applying) return;
    HapticFeedback.mediumImpact();
    setState(() => _applying = true);
    try {
      final outPath = await ImageEnhancerService.applyPerspectiveCrop(
        imagePath: widget.imagePath,
        corners: _corners,
      );
      if (mounted) {
        Navigator.of(context).pop<String>(outPath);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _applying = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Perspective crop failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: isDark ? null : AppColors.canvaHeaderGradient,
              color: isDark ? AppColors.darkSurface : null,
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 10, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.isAr
                                ? 'تصحيح زاوية الصورة المطبوعة'
                                : 'Straighten Printed Photo',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            s.isAr
                                ? 'اسحب الزوايا الأربعة على حدود الصورة الورقية'
                                : 'Drag the 4 corners onto the photo edges',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: (_loading || _applying) ? null : _apply,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: AppColors.primaryViolet,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              s.isAr ? 'تسطيح' : 'Flatten',
                              style: const TextStyle(
                                color: AppColors.primaryViolet,
                                fontWeight: FontWeight.w900,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          Expanded(
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AspectRatio(
                      aspectRatio: _aspectRatio,
                      child: LayoutBuilder(
                        builder: (_, box) {
                          final w = box.maxWidth;
                          final h = box.maxHeight;
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned.fill(
                                child: Container(
                                  key: _imgKey,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            Colors.black.withValues(alpha: 0.25),
                                        blurRadius: 16,
                                      ),
                                    ],
                                  ),
                                  child: Image.file(
                                    File(widget.imagePath),
                                    fit: BoxFit.fill,
                                  ),
                                ),
                              ),
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _QuadOverlayPainter(_corners),
                                  ),
                                ),
                              ),
                              // 4 Large easy-to-grab draggable corner handles
                              for (int i = 0; i < 4; i++)
                                Positioned(
                                  left: _corners[i].dx * w - 24,
                                  top: _corners[i].dy * h - 24,
                                  width: 48,
                                  height: 48,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onPanStart: (_) {
                                      HapticFeedback.selectionClick();
                                      setState(() => _activeCorner = i);
                                    },
                                    onPanUpdate: (d) =>
                                        _updateCorner(i, d.globalPosition),
                                    onPanEnd: (_) =>
                                        setState(() => _activeCorner = null),
                                    child: Center(
                                      child: Container(
                                        width: _activeCorner == i ? 28 : 22,
                                        height: _activeCorner == i ? 28 : 22,
                                        decoration: BoxDecoration(
                                          color: _activeCorner == i
                                              ? AppColors.secondaryTeal
                                              : Colors.white,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: AppColors.primaryViolet,
                                            width: 3,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withValues(alpha: 0.35),
                                              blurRadius: 8,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (_loading || _applying)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                  ),
              ],
            ),
          ),

          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              border: Border(
                top: BorderSide(color: AppColors.borderSubtle(isDark)),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    onPressed: _loading
                        ? null
                        : () async {
                            HapticFeedback.selectionClick();
                            final c =
                                await ImageEnhancerService.detectPaperCorners(
                                    widget.imagePath);
                            if (mounted) {
                              setState(() => _corners = List<Offset>.from(c));
                            }
                          },
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                    label: Text(
                      s.isAr ? 'كشف تلقائي' : 'Auto Detect',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loading
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _corners = const [
                                Offset(0.0, 0.0),
                                Offset(1.0, 0.0),
                                Offset(1.0, 1.0),
                                Offset(0.0, 1.0),
                              ];
                            });
                          },
                    icon: const Icon(Icons.fullscreen_rounded, size: 18),
                    label: Text(
                      s.isAr ? 'الصورة كاملة' : 'Full Image',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuadOverlayPainter extends CustomPainter {
  final List<Offset> corners;
  const _QuadOverlayPainter(this.corners);

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length < 4) return;
    final pts =
        corners.map((c) => Offset(c.dx * size.width, c.dy * size.height)).toList();

    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // Darken area outside the selected printed photo
    final outer = Path()
      ..addRect(Offset.zero & size)
      ..addPath(quadPath, Offset.zero)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outer, Paint()..color = Colors.black.withValues(alpha: 0.45));

    // Crisp violet-teal frame border
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = const Color(0xFF00E0C6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    // Subtle 3x3 alignment grid inside the quad
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 0.9;
    for (final t in const [1 / 3, 2 / 3]) {
      final top = Offset.lerp(pts[0], pts[1], t)!;
      final bot = Offset.lerp(pts[3], pts[2], t)!;
      final left = Offset.lerp(pts[0], pts[3], t)!;
      final right = Offset.lerp(pts[1], pts[2], t)!;
      canvas.drawLine(top, bot, gridPaint);
      canvas.drawLine(left, right, gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _QuadOverlayPainter oldDelegate) =>
      oldDelegate.corners != corners;
}
