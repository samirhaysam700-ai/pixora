import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../collage/models/collage_layout.dart';
import '../../providers/editor_provider.dart';

/// Live In-Editor Collage Panel: pick any of 32 grid layouts directly on the
/// design canvas, batch-pick photos into cells, and adjust spacing & radius live.
class CollagePanel extends ConsumerStatefulWidget {
  const CollagePanel({super.key});

  @override
  ConsumerState<CollagePanel> createState() => _CollagePanelState();
}

class _CollagePanelState extends ConsumerState<CollagePanel> {
  bool _picking = false;

  Future<void> _pickMultiplePhotos() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picker = ImagePicker();
      final files = await picker.pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (files.isNotEmpty) {
        ref
            .read(editorProvider.notifier)
            .fillCollageCells(files.map((e) => e.path).toList());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photos: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    final activeLayout = CollageLayouts.all.firstWhere(
      (l) => l.id == state.activeCollageLayoutId,
      orElse: () => CollageLayouts.all[11],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: _picking ? null : _pickMultiplePhotos,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_picking)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    else
                      const Icon(Icons.add_photo_alternate_rounded,
                          size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(
                      s.fillPhotos,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.doubleTapHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, color: Colors.white60),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // 32 Grid Layouts carousel
        SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CollageLayouts.all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final lay = CollageLayouts.all[idx];
              final selected = lay.id == state.activeCollageLayoutId;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.applyCollageLayout(lay);
                },
                child: Container(
                  width: 52,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    gradient: selected ? AppColors.primaryGradient : null,
                    color: selected ? null : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? AppColors.secondaryTeal : Colors.white12,
                    ),
                  ),
                  child: CustomPaint(painter: _GridThumbPainter(lay.cells)),
                ),
              );
            },
          ),
        ),

        // Live Spacing & Corner Radius controls
        Row(
          children: [
            Text(s.spacing, style: const TextStyle(fontSize: 11, color: Colors.white70)),
            Expanded(
              child: Slider(
                value: state.collageSpacing.clamp(0.0, 24.0),
                min: 0,
                max: 24,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.applyCollageLayout(
                  activeLayout,
                  spacing: v,
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Collage Spacing'),
              ),
            ),
            Text(s.cornerRadius, style: const TextStyle(fontSize: 11, color: Colors.white70)),
            Expanded(
              child: Slider(
                value: state.collageRadius.clamp(0.0, 40.0),
                min: 0,
                max: 40,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.applyCollageLayout(
                  activeLayout,
                  radius: v,
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Collage Radius'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _GridThumbPainter extends CustomPainter {
  final List<Rect> cells;
  const _GridThumbPainter(this.cells);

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
  bool shouldRepaint(covariant _GridThumbPainter oldDelegate) =>
      oldDelegate.cells != cells;
}
