import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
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
  CollageLayout _layout = CollageLayouts.all[11]; // 2x2 default
  final Map<int, String> _cellImages = {};
  double _spacing = 8.0;
  double _radius = 16.0;
  List<Color> _bgGradient = const [Color(0xFF14141F), Color(0xFF1C1C2B)];
  bool _busy = false;

  Future<void> _pickForCell(int index) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final preview = await ImageHelper.createPreviewCopy(picked.path);
    setState(() => _cellImages[index] = preview);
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
    });
  }

  Future<void> _openInEditor() async {
    setState(() => _busy = true);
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
                name: 'Pixora Collage',
              );
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const EditorScreen()),
          );
          return;
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(s.collageTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: GestureDetector(
              onTap: _busy ? null : _openInEditor,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                alignment: Alignment.center,
                child: _busy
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
              s.collageTip,
              style: const TextStyle(fontSize: 12, color: AppColors.darkMutedText),
            ),
          ),
          const SizedBox(height: 12),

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
                          ),
                          child: Stack(
                            children: List.generate(_layout.cells.length, (idx) {
                              final r = _layout.cells[idx];
                              final pad = _spacing / 2;
                              final left = r.left * w + pad;
                              final top = r.top * h + pad;
                              final cw = (r.width * w - _spacing).clamp(12.0, w);
                              final ch = (r.height * h - _spacing).clamp(12.0, h);
                              final imgPath = _cellImages[idx];

                              Widget cellTile = Container(
                                width: cw,
                                height: ch,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(_radius),
                                  border: Border.all(color: Colors.white12),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: imgPath != null && File(imgPath).existsSync()
                                    ? Image.file(File(imgPath), fit: BoxFit.cover)
                                    : Center(
                                        child: Icon(
                                          Icons.add_photo_alternate_outlined,
                                          color: Colors.white.withValues(alpha: 0.45),
                                          size: 26,
                                        ),
                                      ),
                              );

                              return Positioned(
                                left: left,
                                top: top,
                                child: DragTarget<int>(
                                  onAcceptWithDetails: (details) =>
                                      _swapCells(details.data, idx),
                                  builder: (_, candidate, __) {
                                    return LongPressDraggable<int>(
                                      data: idx,
                                      feedback: Opacity(
                                        opacity: 0.8,
                                        child: SizedBox(
                                          width: cw * 0.85,
                                          height: ch * 0.85,
                                          child: cellTile,
                                        ),
                                      ),
                                      child: GestureDetector(
                                        onTap: () => _pickForCell(idx),
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 160),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(_radius),
                                            border: candidate.isNotEmpty
                                                ? Border.all(
                                                    color: AppColors.secondaryTeal,
                                                    width: 2.5,
                                                  )
                                                : null,
                                          ),
                                          child: cellTile,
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

                // Spacing & Corner radius sliders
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
