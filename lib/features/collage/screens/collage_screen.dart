import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/color_picker_sheet.dart';
import '../../../shared/widgets/glass_panel.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../../editor/services/export_service.dart';
import '../models/collage_layout.dart';

class CollageScreen extends ConsumerStatefulWidget {
  const CollageScreen({super.key});

  @override
  ConsumerState<CollageScreen> createState() => _CollageScreenState();
}

class _CollageScreenState extends ConsumerState<CollageScreen> {
  final GlobalKey _collageKey = GlobalKey();
  final ImagePicker _picker = ImagePicker();

  CollageLayout _layout = CollageLayouts.all[11]; // 2x2 grid default
  final Map<int, String> _cellImages = {};
  int? _swapSourceIndex; // Tap-to-swap helper in addition to drag-and-drop
  double _spacing = 8.0;
  double _radius = 14.0;
  List<Color> _bgGradient = const [Color(0xFFFFFFFF), Color(0xFFFFFFFF)];
  bool _busy = false;
  bool _exporting = false;

  Future<void> _pickSingleForCell(int index) async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked != null && mounted) {
        setState(() {
          _cellImages[index] = picked.path;
          _swapSourceIndex = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر فتح المعرض: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickMultiplePhotos() async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    try {
      final picked = await _picker.pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked.isNotEmpty && mounted) {
        setState(() {
          for (int i = 0; i < picked.length && i < _layout.cells.length; i++) {
            _cellImages[i] = picked[i].path;
          }
          _swapSourceIndex = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر اختيار الصور: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _swapCells(int from, int to) {
    if (from == to) return;
    HapticFeedback.mediumImpact();
    setState(() {
      final a = _cellImages[from];
      final b = _cellImages[to];
      if (b != null) {
        _cellImages[from] = b;
      } else {
        _cellImages.remove(from);
      }
      if (a != null) {
        _cellImages[to] = a;
      } else {
        _cellImages.remove(to);
      }
      _swapSourceIndex = null;
    });
  }

  void _onCellTap(int idx) {
    // If swap mode is active, swap with tapped cell immediately
    if (_swapSourceIndex != null) {
      if (_swapSourceIndex == idx) {
        setState(() => _swapSourceIndex = null);
      } else {
        _swapCells(_swapSourceIndex!, idx);
      }
      return;
    }

    // Empty cell -> directly open gallery picker!
    if (!_cellImages.containsKey(idx)) {
      _pickSingleForCell(idx);
      return;
    }

    // Filled cell -> quick sheet to Replace, Swap, or Remove
    final s = AppStrings.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 14),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: AppColors.secondaryTeal),
              title: Text(s.isAr ? 'استبدال الصورة' : 'Replace Photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickSingleForCell(idx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz_rounded, color: AppColors.primaryViolet),
              title: Text(s.isAr ? 'تبديل المكان مع خانة أخرى' : 'Swap with Another Cell'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _swapSourceIndex = idx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      s.isAr
                          ? 'اضغط الآن على الخانة الأخرى لتبديل الصورتين'
                          : 'Now tap another cell to swap photos',
                    ),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
              title: Text(s.delete, style: const TextStyle(color: AppColors.danger)),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _cellImages.remove(idx));
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openInEditor() async {
    setState(() {
      _exporting = true;
      _swapSourceIndex = null;
    });
    // Wait one frame so UI overlays hide cleanly before capturing
    await Future<void>.delayed(const Duration(milliseconds: 60));
    try {
      final bytes = await ExportService.captureAndEncode(
        boundaryKey: _collageKey,
        options: const ExportOptions(format: ExportFormat.png, scaleMultiplier: 2),
      );
      if (bytes != null) {
        final file = await ExportService.saveDesign(
          bytes: bytes,
          options: const ExportOptions(format: ExportFormat.png),
          projectName: 'collage',
          saveToGallery: false,
        );
        if (file != null && mounted) {
          ref.read(editorProvider.notifier).startFromPhoto(
                previewPath: file.path,
                fullResPath: file.path,
                name: 'warda collage',
              );
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const EditorScreen()),
          );
          return;
        }
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.collageTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          TextButton.icon(
            onPressed: _busy ? null : _pickMultiplePhotos,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(
              s.isAr ? 'اختر صور' : 'Pick All',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: GestureDetector(
              onTap: _exporting ? null : _openInEditor,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                alignment: Alignment.center,
                child: _exporting
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        s.openInEditor,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _swapSourceIndex != null
                  ? (s.isAr
                      ? 'اختر الخانة الثانية للتبديل معها...'
                      : 'Tap destination cell to swap...')
                  : s.collageTip,
              style: TextStyle(
                fontSize: 12,
                color: _swapSourceIndex != null
                    ? AppColors.secondaryTeal
                    : AppColors.darkMutedText,
                fontWeight:
                    _swapSourceIndex != null ? FontWeight.w700 : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Live interactive collage canvas
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: RepaintBoundary(
                    key: _collageKey,
                    child: LayoutBuilder(
                      builder: (_, constraints) {
                        final w = constraints.maxWidth;
                        final h = constraints.maxHeight;
                        return Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: _bgGradient,
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.35),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Stack(
                            children: List.generate(_layout.cells.length, (idx) {
                              final r = _layout.cells[idx];
                              final pad = _spacing / 2;
                              final left = r.left * w + pad;
                              final top = r.top * h + pad;
                              final cw = (r.width * w - _spacing).clamp(16.0, w);
                              final ch = (r.height * h - _spacing).clamp(16.0, h);
                              final imgPath = _cellImages[idx];
                              final hasImg = imgPath != null && File(imgPath).existsSync();
                              final isSwapOrigin = _swapSourceIndex == idx;

                              Widget cellContent = Container(
                                width: cw,
                                height: ch,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE8E8F2),
                                  borderRadius: BorderRadius.circular(_radius),
                                  border: Border.all(
                                    color: isSwapOrigin
                                        ? AppColors.secondaryTeal
                                        : Colors.black12,
                                    width: isSwapOrigin ? 3 : 1,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: hasImg
                                    ? Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.file(File(imgPath), fit: BoxFit.cover),
                                          if (!_exporting)
                                            Positioned(
                                              top: 6,
                                              right: 6,
                                              child: Container(
                                                padding: const EdgeInsets.all(5),
                                                decoration: BoxDecoration(
                                                  color: Colors.black.withValues(alpha: 0.55),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  Icons.edit_rounded,
                                                  size: 13,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                        ],
                                      )
                                    : Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.add_photo_alternate_rounded,
                                              color: AppColors.primaryViolet,
                                              size: 28,
                                            ),
                                            if (cw > 85 && ch > 70 && !_exporting) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                s.isAr ? 'أضف صورة' : 'Add Photo',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF4B4B66),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                              );

                              return Positioned(
                                left: left,
                                top: top,
                                width: cw,
                                height: ch,
                                child: DragTarget<int>(
                                  onAcceptWithDetails: (details) =>
                                      _swapCells(details.data, idx),
                                  builder: (_, candidate, __) {
                                    return LongPressDraggable<int>(
                                      data: idx,
                                      delay: const Duration(milliseconds: 350),
                                      feedback: Material(
                                        color: Colors.transparent,
                                        child: Opacity(
                                          opacity: 0.85,
                                          child: SizedBox(
                                            width: cw * 0.85,
                                            height: ch * 0.85,
                                            child: cellContent,
                                          ),
                                        ),
                                      ),
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(_radius),
                                          onTap: () => _onCellTap(idx),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 160),
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(_radius),
                                              border: candidate.isNotEmpty
                                                  ? Border.all(
                                                      color: AppColors.secondaryTeal,
                                                      width: 3,
                                                    )
                                                  : null,
                                            ),
                                            child: cellContent,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              );
                            }),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Controls glass panel
          GlassPanel(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 32 Layouts picker
                SizedBox(
                  height: 62,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: CollageLayouts.all.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final lay = CollageLayouts.all[idx];
                      final active = lay.id == _layout.id;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _layout = lay);
                        },
                        child: Container(
                          width: 56,
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            gradient: active ? AppColors.primaryGradient : null,
                            color: active ? null : Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: CustomPaint(
                            painter: _MiniLayoutPainter(lay.cells),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),

                // Spacing & Corner radius sliders + background color picker
                Row(
                  children: [
                    Text(s.spacing, style: const TextStyle(fontSize: 11.5)),
                    Expanded(
                      child: Slider(
                        value: _spacing,
                        min: 0,
                        max: 24,
                        onChanged: (v) => setState(() => _spacing = v),
                      ),
                    ),
                    Text(s.cornerRadius, style: const TextStyle(fontSize: 11.5)),
                    Expanded(
                      child: Slider(
                        value: _radius,
                        min: 0,
                        max: 40,
                        onChanged: (v) => setState(() => _radius = v),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.palette_outlined, size: 20),
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          builder: (_) => ColorPickerSheet(
                            initialColor: _bgGradient.first,
                            allowGradient: true,
                            onColorSelected: (c) => setState(() => _bgGradient = [c, c]),
                            onGradientSelected: (g) => setState(() => _bgGradient = g),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniLayoutPainter extends CustomPainter {
  final List<Rect> cells;
  const _MiniLayoutPainter(this.cells);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.85);
    for (final c in cells) {
      final rect = Rect.fromLTWH(
        c.left * size.width + 1.5,
        c.top * size.height + 1.5,
        c.width * size.width - 3,
        c.height * size.height - 3,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniLayoutPainter oldDelegate) =>
      oldDelegate.cells != cells;
}
