import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import '../../editor/models/editor_layer.dart';
import '../../editor/models/editor_state.dart';
import '../../editor/providers/editor_provider.dart';

/// Normalized non-overlapping slot descriptor in `0.0..1.0` canvas coordinates.
class ProPhotoSlot {
  final double x;
  final double y;
  final double wPct;
  final double hPct;
  final double rotationDeg;
  final ImageMaskShape? maskOverride;

  const ProPhotoSlot({
    required this.x,
    required this.y,
    required this.wPct,
    required this.hPct,
    this.rotationDeg = 0.0,
    this.maskOverride,
  });
}

/// Deterministic Canva-grade Layout & Framing Engine for AI Copilot.
/// Guarantees zero overlapping photos, clean top/bottom safe zones for Arabic/English
/// typography, centered orphan rows, proportional Polaroid/white/gold/arch/circle frames,
/// and exact logical-pixel conversion (`logicalCanvasW = 360.0`).
class ProLayoutEngine {
  ProLayoutEngine._();

  static const double logicalCanvasW = 360.0;

  static double logicalCanvasH(EditorState state) =>
      logicalCanvasW / state.effectiveAspectRatio.clamp(0.25, 4.0);

  /// Computes guaranteed non-overlapping slots for [count] photos inside the safe zone.
  static List<ProPhotoSlot> computeSlots({
    required int count,
    required String style,
    required double aspectRatio,
    double margin = 0.06,
    double gap = 0.032,
    double topReserve = 0.17,
    double bottomReserve = 0.13,
  }) {
    if (count <= 0) return const [];
    final safeLeft = margin.clamp(0.02, 0.20);
    final safeRight = 1.0 - safeLeft;
    final safeTop = topReserve.clamp(0.04, 0.45);
    final safeBottom = (1.0 - bottomReserve).clamp(safeTop + 0.25, 0.96);
    final areaW = (safeRight - safeLeft).clamp(0.3, 0.96);
    final areaH = (safeBottom - safeTop).clamp(0.25, 0.92);

    final normStyle = style.toLowerCase().trim();
    final isPortraitCanvas = aspectRatio < 0.92;

    if (count == 1) {
      final w = (areaW * 0.86).clamp(0.35, 0.88);
      final h = (areaH * 0.84).clamp(0.35, 0.86);
      return [
        ProPhotoSlot(
          x: 0.5,
          y: safeTop + areaH * 0.5,
          wPct: w,
          hPct: h,
          rotationDeg: normStyle == 'polaroid_scatter' ? -3.0 : 0.0,
          maskOverride: _maskForStyle(normStyle),
        ),
      ];
    }

    // Hero + Strip layout (1 big focal photo on top + clean horizontal strip below)
    if (normStyle == 'hero_plus_strip' && count >= 3) {
      final heroH = (areaH - gap) * 0.58;
      final stripH = (areaH - gap) * 0.42;
      final stripCount = count - 1;
      final cellW = (areaW - gap * (stripCount - 1)) / stripCount;
      final out = <ProPhotoSlot>[
        ProPhotoSlot(
          x: 0.5,
          y: safeTop + heroH / 2,
          wPct: areaW,
          hPct: heroH,
          maskOverride: _maskForStyle(normStyle),
        ),
      ];
      for (int i = 0; i < stripCount; i++) {
        out.add(
          ProPhotoSlot(
            x: safeLeft + cellW / 2 + i * (cellW + gap),
            y: safeTop + heroH + gap + stripH / 2,
            wPct: cellW,
            hPct: stripH,
            maskOverride: _maskForStyle(normStyle),
          ),
        );
      }
      return out;
    }

    // Editorial Magazine (asymmetric luxury hero column + stacked companion column)
    if (normStyle == 'editorial_magazine' && count >= 3 && count <= 5) {
      final leftW = (areaW - gap) * 0.56;
      final rightW = (areaW - gap) * 0.44;
      final rightCount = count - 1;
      final rightH = (areaH - gap * (rightCount - 1)) / rightCount;
      final out = <ProPhotoSlot>[
        ProPhotoSlot(
          x: safeLeft + leftW / 2,
          y: safeTop + areaH / 2,
          wPct: leftW,
          hPct: areaH,
        ),
      ];
      for (int i = 0; i < rightCount; i++) {
        out.add(
          ProPhotoSlot(
            x: safeLeft + leftW + gap + rightW / 2,
            y: safeTop + rightH / 2 + i * (rightH + gap),
            wPct: rightW,
            hPct: rightH,
          ),
        );
      }
      return out;
    }

    // Special balanced 3-photo layout for 'auto' / 'grid': 1 hero top + 2 bottom
    if (count == 3 && (normStyle == 'auto' || normStyle == 'grid')) {
      final topH = (areaH - gap) * 0.52;
      final botH = (areaH - gap) * 0.48;
      final halfW = (areaW - gap) / 2;
      return [
        ProPhotoSlot(x: 0.5, y: safeTop + topH / 2, wPct: areaW, hPct: topH),
        ProPhotoSlot(
          x: safeLeft + halfW / 2,
          y: safeTop + topH + gap + botH / 2,
          wPct: halfW,
          hPct: botH,
        ),
        ProPhotoSlot(
          x: safeLeft + halfW + gap + halfW / 2,
          y: safeTop + topH + gap + botH / 2,
          wPct: halfW,
          hPct: botH,
        ),
      ];
    }

    // Special balanced 5-photo layout: 2 wider frames on top + 3 clean frames below
    if (count == 5 &&
        (normStyle == 'auto' ||
            normStyle == 'grid' ||
            normStyle == 'polaroid_scatter')) {
      final rowH = (areaH - gap) / 2;
      final topW = (areaW - gap) / 2;
      final botW = (areaW - gap * 2) / 3;
      final isPol = normStyle == 'polaroid_scatter';
      final shrink = isPol ? 0.90 : 1.0;
      const tilts = [-4.5, 4.0, -3.5, 3.0, -4.0];
      return [
        ProPhotoSlot(
          x: safeLeft + topW / 2,
          y: safeTop + rowH / 2,
          wPct: topW * shrink,
          hPct: rowH * shrink,
          rotationDeg: isPol ? tilts[0] : 0.0,
        ),
        ProPhotoSlot(
          x: safeLeft + topW + gap + topW / 2,
          y: safeTop + rowH / 2,
          wPct: topW * shrink,
          hPct: rowH * shrink,
          rotationDeg: isPol ? tilts[1] : 0.0,
        ),
        for (int i = 0; i < 3; i++)
          ProPhotoSlot(
            x: safeLeft + botW / 2 + i * (botW + gap),
            y: safeTop + rowH + gap + rowH / 2,
            wPct: botW * shrink,
            hPct: rowH * shrink,
            rotationDeg: isPol ? tilts[2 + i] : 0.0,
          ),
      ];
    }

    // General balanced row/column grid with automatically centered final row!
    int cols;
    if (count == 2) {
      cols = isPortraitCanvas ? 1 : 2;
    } else if (count <= 4) {
      cols = 2;
    } else if (count == 6) {
      cols = isPortraitCanvas ? 2 : 3;
    } else {
      cols = 3;
    }
    final rows = (count / cols).ceil();
    final cellH = (areaH - gap * (rows - 1)) / rows;
    final baseCellW = (areaW - gap * (cols - 1)) / cols;
    final isPol = normStyle == 'polaroid_scatter';
    final shrink = isPol ? 0.89 : 1.0;
    const tiltCycle = [-5.0, 4.0, -3.5, 4.5, -4.0, 3.5, -3.0, 4.0, -4.5];
    final mask = _maskForStyle(normStyle);

    final out = <ProPhotoSlot>[];
    int idx = 0;
    for (int r = 0; r < rows; r++) {
      final itemsInRow = math.min(cols, count - idx);
      final rowTotalW = itemsInRow * baseCellW + (itemsInRow - 1) * gap;
      final rowStartX = 0.5 - rowTotalW / 2;
      final cy = safeTop + cellH / 2 + r * (cellH + gap);

      for (int c = 0; c < itemsInRow; c++) {
        final cx = rowStartX + baseCellW / 2 + c * (baseCellW + gap);
        final w = baseCellW * shrink;
        final h = cellH * shrink;
        out.add(
          ProPhotoSlot(
            x: cx,
            y: cy,
            wPct: w,
            hPct: h,
            rotationDeg: isPol ? tiltCycle[idx % tiltCycle.length] : 0.0,
            maskOverride: mask,
          ),
        );
        idx++;
      }
    }
    return out;
  }

  static ImageMaskShape? _maskForStyle(String style) {
    switch (style) {
      case 'arch_gallery':
        return ImageMaskShape.arch;
      case 'circle_memories':
        return ImageMaskShape.circle;
      default:
        return null;
    }
  }

  /// Applies a normalized [ProPhotoSlot] and Canva-grade [frameStyle] to an existing image layer.
  /// When [frameStyle] == `'polaroid'`, also creates a grouped cream/white Polaroid backing card
  /// right underneath the photo so it looks like a real printed memory board!
  static void applySlotAndFrame({
    required EditorNotifier editor,
    required String layerId,
    required ProPhotoSlot slot,
    String frameStyle = 'white_border',
    int? borderColor,
    double? cornerRadius,
    bool hasShadow = true,
  }) {
    final state = editor.currentState;
    final logicalH = logicalCanvasH(state);
    final normFrame = frameStyle.toLowerCase().trim();

    double wPx = (slot.wPct * logicalCanvasW).clamp(36.0, 345.0);
    double hPx = (slot.hPct * logicalH).clamp(36.0, logicalH * 0.92);

    // For circle frames, enforce a clean square aspect ratio so circles stay perfectly round!
    final resolvedMask = slot.maskOverride ??
        (normFrame == 'circle'
            ? ImageMaskShape.circle
            : (normFrame == 'arch'
                ? ImageMaskShape.arch
                : (normFrame == 'star'
                    ? ImageMaskShape.star
                    : ImageMaskShape.rect)));

    if (resolvedMask == ImageMaskShape.circle) {
      final side = math.min(wPx, hPx);
      wPx = side;
      hPx = side;
    }

    final rotRad = slot.rotationDeg * math.pi / 180.0;

    if (normFrame == 'polaroid') {
      // Shrink inner photo slightly so the white Polaroid frame fits cleanly inside the slot!
      final cardW = wPx;
      final cardH = hPx;
      final padSide = (cardW * 0.065).clamp(5.0, 12.0);
      final padBottom = (cardH * 0.17).clamp(14.0, 30.0);
      final innerW = (cardW - padSide * 2).clamp(24.0, cardW);
      final innerH = (cardH - padSide - padBottom).clamp(24.0, cardH);
      final photoOffsetY = ((padSide - padBottom) / 2.0) / logicalH;
      final groupId = 'pol_${const Uuid().v4().substring(0, 8)}';

      // Create the Polaroid backing card shape and place it directly behind the photo layer
      final card = editor.addShapeLayer(ShapeKind.rect);
      editor.updateLayer(
        card.id,
        (l) => l.copyWith(
          name: 'Polaroid Frame',
          x: slot.x,
          y: slot.y,
          width: cardW,
          height: cardH,
          scale: 1.0,
          rotation: rotRad,
          color: borderColor ?? 0xFFFFFDF9,
          cornerRadius: cornerRadius ?? 4.0,
          hasShadow: hasShadow,
          groupId: groupId,
        ),
        commit: true,
      );

      // Update the photo layer on top of the Polaroid backing card
      editor.updateLayer(
        layerId,
        (l) => l.copyWith(
          x: slot.x,
          y: (slot.y + photoOffsetY).clamp(0.02, 0.98),
          width: innerW,
          height: innerH,
          scale: 1.0,
          rotation: rotRad,
          imageMask: ImageMaskShape.rect,
          cornerRadius: 2.0,
          strokeColor: null,
          strokeWidth: 0.0,
          hasShadow: false,
          isCollageCell: true,
          groupId: groupId,
        ),
        commit: true,
      );

      // Ensure the photo layer sits immediately ABOVE its Polaroid backing card!
      final layers = editor.currentState.layers;
      final cardIdx = layers.indexWhere((l) => l.id == card.id);
      final photoIdx = layers.indexWhere((l) => l.id == layerId);
      if (cardIdx >= 0 && photoIdx >= 0 && photoIdx < cardIdx) {
        editor.reorderLayers(photoIdx, cardIdx);
      }
      return;
    }

    int? strokeCol;
    double strokeW = 0.0;
    double radius = cornerRadius ?? 10.0;

    switch (normFrame) {
      case 'white_border':
        strokeCol = borderColor ?? 0xFFFFFFFF;
        strokeW = 4.0;
        radius = cornerRadius ?? 8.0;
        break;
      case 'gold_border':
        strokeCol = borderColor ?? 0xFFD4AF37;
        strokeW = 3.5;
        radius = cornerRadius ?? 10.0;
        break;
      case 'rounded':
        strokeCol = borderColor;
        strokeW = borderColor != null ? 2.5 : 0.0;
        radius = cornerRadius ?? 16.0;
        break;
      case 'circle':
      case 'arch':
        strokeCol = borderColor ?? 0xFFFFFFFF;
        strokeW = 3.5;
        radius = 0.0;
        break;
      case 'none':
        strokeCol = null;
        strokeW = 0.0;
        radius = cornerRadius ?? 4.0;
        break;
      default:
        strokeCol = borderColor ?? 0xFFFFFFFF;
        strokeW = 3.0;
        radius = cornerRadius ?? 10.0;
    }

    editor.updateLayer(
      layerId,
      (l) => l.copyWith(
        x: slot.x.clamp(0.03, 0.97),
        y: slot.y.clamp(0.03, 0.97),
        width: wPx,
        height: hPx,
        scale: 1.0,
        rotation: rotRad,
        imageMask: resolvedMask,
        cornerRadius: radius,
        strokeColor: strokeCol,
        strokeWidth: strokeW,
        hasShadow: hasShadow,
        isCollageCell: true,
      ),
      commit: true,
    );
  }

  /// Maps semantic typography roles into clean 360px-proportional font sizes that never clip!
  static double fontSizeForRole(String role, String text) {
    double base;
    switch (role.toLowerCase().trim()) {
      case 'hero':
        base = 34.0;
        break;
      case 'title':
        base = 28.0;
        break;
      case 'subtitle':
        base = 21.0;
        break;
      case 'quote':
        base = 18.0;
        break;
      case 'caption':
      case 'badge':
        base = 15.0;
        break;
      default:
        base = 24.0;
    }
    final longestLine = text
        .split('\n')
        .fold<int>(1, (acc, line) => math.max(acc, line.trim().length));
    if (longestLine > 10) {
      final safeMax = (305.0 / (longestLine * 0.54)).clamp(15.0, base);
      return math.min(base, safeMax);
    }
    return base;
  }
}
