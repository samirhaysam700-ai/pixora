import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
import '../services/image_enhancer_service.dart';

/// 4-Corner Perspective Straightener & Printed-Photo Scanner:
/// - Auto-detects the 4 corners of any photographed printed paper photo on a table/hand
/// - Pro 2.8× Floating Precision Magnifying Loupe (auto-dodges your finger + shows live corner edges & crosshair!)
/// - Flattens via true Homography warp into a razor-sharp flat rectangle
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
  ui.Image? _decodedImage;
  double _aspectRatio = 0.75;
  bool _loading = true;
  bool _detecting = false;
  bool _applying = false;
  bool _autoDetected = false;
  int? _activeCorner;
  int? _activeEdge;
  Offset? _lastEdgeGlobalPos;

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

  @override
  void dispose() {
    _decodedImage?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final dim = await ImageHelper.readImageDimensions(widget.imagePath);
      final detection =
          await ImageEnhancerService.detectPaperCornersDetailed(widget.imagePath);

      ui.Image? decoded;
      try {
        final bytes = await File(widget.imagePath).readAsBytes();
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: dim.width > 1400 ? 1400 : null,
        );
        final frame = await codec.getNextFrame();
        decoded = frame.image;
        codec.dispose();
      } catch (_) {}

      if (!mounted) {
        decoded?.dispose();
        return;
      }
      final exactRatio = (decoded != null && decoded.height > 0)
          ? (decoded.width / decoded.height)
          : dim.aspectRatio;
      setState(() {
        _decodedImage = decoded;
        _aspectRatio = exactRatio.clamp(0.25, 4.0);
        _corners = List<Offset>.from(detection.corners);
        _autoDetected = detection.detected;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _runAutoDetect() async {
    if (_loading || _detecting || _applying) return;
    setState(() => _detecting = true);
    try {
      final res = await ImageEnhancerService.detectPaperCornersDetailed(
        widget.imagePath,
      );
      if (!mounted) return;
      setState(() {
        _corners = List<Offset>.from(res.corners);
        _autoDetected = res.detected;
        _detecting = false;
      });
      final s = AppStrings.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            res.detected
                ? (s.isAr
                    ? 'تم الكشف التلقائي عن حدود الصورة/الكارت ✓'
                    : 'Card / document edges auto-detected ✓')
                : (s.isAr
                    ? 'لم تُرصد حدود واضحة — يمكنك سحب الزوايا أو الأضلاع للضبط'
                    : 'Clear border not found — drag corners or edges to adjust'),
          ),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _detecting = false);
    }
  }

  /// Live human-friendly format hint based on the currently selected quad's proportions
  String _quadFormatHint(AppStrings s) {
    final topW = math.sqrt(
      math.pow((_corners[1].dx - _corners[0].dx) * _aspectRatio, 2) +
          math.pow(_corners[1].dy - _corners[0].dy, 2),
    );
    final botW = math.sqrt(
      math.pow((_corners[2].dx - _corners[3].dx) * _aspectRatio, 2) +
          math.pow(_corners[2].dy - _corners[3].dy, 2),
    );
    final leftH = math.sqrt(
      math.pow((_corners[3].dx - _corners[0].dx) * _aspectRatio, 2) +
          math.pow(_corners[3].dy - _corners[0].dy, 2),
    );
    final rightH = math.sqrt(
      math.pow((_corners[2].dx - _corners[1].dx) * _aspectRatio, 2) +
          math.pow(_corners[2].dy - _corners[1].dy, 2),
    );
    final w = math.max(topW, botW);
    final h = math.max(leftH, rightH);
    if (w <= 0.001 || h <= 0.001) return '';
    final r = w / h;
    final big = math.max(r, 1 / r);
    final ratioText = '${r.toStringAsFixed(2)}:1';
    if ((big - 1.586).abs() < 0.14) {
      return s.isAr ? 'كارت / بطاقة ($ratioText)' : 'ID / Card ($ratioText)';
    }
    if ((big - 1.414).abs() < 0.09) {
      return s.isAr ? 'مستند A4 ($ratioText)' : 'A4 Document ($ratioText)';
    }
    if ((big - 1.0).abs() < 0.08) {
      return s.isAr ? 'مربع ($ratioText)' : 'Square ($ratioText)';
    }
    return ratioText;
  }

  void _updateEdge(int edgeIdx, Offset globalPos) {
    final box = _imgKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || _lastEdgeGlobalPos == null) return;
    final deltaPx = globalPos - _lastEdgeGlobalPos!;
    _lastEdgeGlobalPos = globalPos;
    final dnx = deltaPx.dx / math.max(1.0, box.size.width);
    final dny = deltaPx.dy / math.max(1.0, box.size.height);

    final i1 = edgeIdx;
    final i2 = (edgeIdx + 1) % 4;
    setState(() {
      final next = List<Offset>.from(_corners);
      next[i1] = Offset(
        (next[i1].dx + dnx).clamp(0.0, 1.0),
        (next[i1].dy + dny).clamp(0.0, 1.0),
      );
      next[i2] = Offset(
        (next[i2].dx + dnx).clamp(0.0, 1.0),
        (next[i2].dy + dny).clamp(0.0, 1.0),
      );
      _corners = next;
    });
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

  String _cornerLabel(int index, AppStrings s) {
    if (s.isAr) {
      return switch (index) {
        0 => 'أعلى يسار • 2.8×',
        1 => 'أعلى يمين • 2.8×',
        2 => 'أسفل يمين • 2.8×',
        _ => 'أسفل يسار • 2.8×',
      };
    }
    return switch (index) {
      0 => 'Top-Left • 2.8×',
      1 => 'Top-Right • 2.8×',
      2 => 'Bottom-Right • 2.8×',
      _ => 'Bottom-Left • 2.8×',
    };
  }

  Widget _buildCornerPrecisionLoupe({
    required AppStrings s,
    required int cornerIdx,
  }) {
    const double loupeSize = 128.0;
    const double magnification = 2.8;
    final cornerPt = _corners[cornerIdx];
    final bool placeOnRight = cornerPt.dx < 0.5;
    const accentColor = AppColors.secondaryTeal;

    return Positioned(
      top: 14,
      left: placeOnRight ? null : 14,
      right: placeOnRight ? 14 : null,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: loupeSize,
              height: loupeSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.36),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                  BoxShadow(
                    color: accentColor.withValues(alpha: 0.45),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: ClipOval(
                child: CustomPaint(
                  size: const Size(loupeSize, loupeSize),
                  painter: _CornerMagnifierLoupePainter(
                    image: _decodedImage!,
                    corners: _corners,
                    cornerIndex: cornerIdx,
                    magnification: magnification,
                    accentColor: accentColor,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
              decoration: BoxDecoration(
                color: const Color(0xFF181926).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: accentColor.withValues(alpha: 0.72),
                  width: 1,
                ),
              ),
              child: Text(
                _cornerLabel(cornerIdx, s),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
                                ? 'اسحب الزوايا الأربعة بدقة باستخدام العدسة المكبرة'
                                : 'Drag the 4 corners precisely using the loupe',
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
                                      // 4 Edge Midpoint Slide Bars (CamScanner-style whole-edge adjustment!)
                                      for (int e = 0; e < 4; e++)
                                        Positioned(
                                          left: ((_corners[e].dx +
                                                      _corners[(e + 1) % 4].dx) *
                                                  0.5) *
                                              w -
                                              22,
                                          top: ((_corners[e].dy +
                                                      _corners[(e + 1) % 4].dy) *
                                                  0.5) *
                                              h -
                                              22,
                                          width: 44,
                                          height: 44,
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            dragStartBehavior: DragStartBehavior.down,
                                            onPanStart: (d) {
                                              setState(() {
                                                _activeEdge = e;
                                                _lastEdgeGlobalPos = d.globalPosition;
                                              });
                                            },
                                            onPanUpdate: (d) =>
                                                _updateEdge(e, d.globalPosition),
                                            onPanEnd: (_) => setState(() {
                                              _activeEdge = null;
                                              _lastEdgeGlobalPos = null;
                                            }),
                                            onPanCancel: () => setState(() {
                                              _activeEdge = null;
                                              _lastEdgeGlobalPos = null;
                                            }),
                                            child: Center(
                                              child: Transform.rotate(
                                                angle: math.atan2(
                                                  (_corners[(e + 1) % 4].dy -
                                                          _corners[e].dy) *
                                                      h,
                                                  (_corners[(e + 1) % 4].dx -
                                                          _corners[e].dx) *
                                                      w,
                                                ),
                                                child: Container(
                                                  width: _activeEdge == e ? 26 : 20,
                                                  height: _activeEdge == e ? 9 : 7,
                                                  decoration: BoxDecoration(
                                                    color: _activeEdge == e
                                                        ? AppColors.secondaryTeal
                                                        : Colors.white,
                                                    borderRadius:
                                                        BorderRadius.circular(99),
                                                    border: Border.all(
                                                      color: AppColors.primaryViolet,
                                                      width: 2,
                                                    ),
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color: Colors.black
                                                            .withValues(alpha: 0.30),
                                                        blurRadius: 6,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      // 4 Large easy-to-grab draggable corner handles (56x56 forgiving target!)
                              for (int i = 0; i < 4; i++)
                                Positioned(
                                  left: _corners[i].dx * w - 28,
                                  top: _corners[i].dy * h - 28,
                                  width: 56,
                                  height: 56,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    dragStartBehavior: DragStartBehavior.down,
                                    onPanStart: (_) {
                                      setState(() => _activeCorner = i);
                                    },
                                    onPanUpdate: (d) =>
                                        _updateCorner(i, d.globalPosition),
                                    onPanEnd: (_) =>
                                        setState(() => _activeCorner = null),
                                    onPanCancel: () =>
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

                // ---- LIVE AUTO-DETECT & PROPORTION STATUS PILL ----
                if (!_loading && !_applying && _activeCorner == null)
                  Positioned(
                    top: 10,
                    left: 16,
                    right: 16,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF181926).withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: _autoDetected
                                ? const Color(0xFF00E0C6).withValues(alpha: 0.7)
                                : Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _autoDetected
                                  ? Icons.auto_awesome_rounded
                                  : Icons.crop_free_rounded,
                              size: 14,
                              color: _autoDetected
                                  ? const Color(0xFF00E0C6)
                                  : Colors.white70,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _autoDetected
                                  ? (s.isAr
                                      ? 'كشف تلقائي ✓ • ${_quadFormatHint(s)}'
                                      : 'Auto-Detected ✓ • ${_quadFormatHint(s)}')
                                  : (s.isAr
                                      ? 'ضبط يدوي • ${_quadFormatHint(s)}'
                                      : 'Manual • ${_quadFormatHint(s)}'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // ---- PRO 2.8× FLOATING PRECISION MAGNIFYING LOUPE (AWAY FROM FINGER!) ----
                if (_activeCorner != null &&
                    _decodedImage != null &&
                    !_loading &&
                    !_applying)
                  _buildCornerPrecisionLoupe(
                    s: s,
                    cornerIdx: _activeCorner!,
                  ),

                if (_loading || _applying || _detecting)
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
                    onPressed: (_loading || _detecting) ? null : _runAutoDetect,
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

class _CornerMagnifierLoupePainter extends CustomPainter {
  final ui.Image image;
  final List<Offset> corners;
  final int cornerIndex;
  final double magnification;
  final Color accentColor;

  const _CornerMagnifierLoupePainter({
    required this.image,
    required this.corners,
    required this.cornerIndex,
    required this.magnification,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Dark neutral background when corner approaches image borders
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF141520),
    );

    final double imgW = image.width.toDouble();
    final double imgH = image.height.toDouble();
    final Offset normCenter = corners[cornerIndex];
    final double pxX = normCenter.dx * imgW;
    final double pxY = normCenter.dy * imgH;

    final double patchSpanPx = (math.min(imgW, imgH) / 1.45) / magnification;
    final double halfSpan = patchSpanPx * 0.5;
    final srcRect = Rect.fromLTRB(
      pxX - halfSpan,
      pxY - halfSpan,
      pxX + halfSpan,
      pxY + halfSpan,
    );
    final dstRect = Offset.zero & size;

    // 2. Zoomed crisp image patch centered right on the corner
    canvas.drawImageRect(
      image,
      srcRect,
      dstRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final double pxToLoupe = size.width / math.max(1.0, patchSpanPx);
    Offset toLoupePt(Offset norm) {
      return Offset(
        (norm.dx * imgW - srcRect.left) * pxToLoupe,
        (norm.dy * imgH - srcRect.top) * pxToLoupe,
      );
    }

    // 3. Draw the two live quad edges meeting at this corner inside the loupe!
    final center = Offset(size.width / 2, size.height / 2);
    final prevPt = toLoupePt(corners[(cornerIndex + 3) % 4]);
    final nextPt = toLoupePt(corners[(cornerIndex + 1) % 4]);

    final edgeHalo = Paint()
      ..color = Colors.black.withValues(alpha: 0.6)
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round;
    final edgePaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(center, prevPt, edgeHalo);
    canvas.drawLine(center, nextPt, edgeHalo);
    canvas.drawLine(center, prevPt, edgePaint);
    canvas.drawLine(center, nextPt, edgePaint);

    // 4. Razor-sharp precision crosshair (+) right on the exact corner pixel
    final crossHalo = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round;
    final crossLine = Paint()
      ..color = accentColor
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    const double arm = 10.0;
    canvas.drawLine(
        center + const Offset(-arm, 0), center + const Offset(arm, 0), crossHalo);
    canvas.drawLine(
        center + const Offset(0, -arm), center + const Offset(0, arm), crossHalo);
    canvas.drawLine(
        center + const Offset(-arm, 0), center + const Offset(arm, 0), crossLine);
    canvas.drawLine(
        center + const Offset(0, -arm), center + const Offset(0, arm), crossLine);

    // Outer center target ring + inner rim highlight
    canvas.drawCircle(
      center,
      5.5,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(
      center,
      size.width / 2 - 1.5,
      Paint()
        ..color = accentColor.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _CornerMagnifierLoupePainter oldDelegate) => true;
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
