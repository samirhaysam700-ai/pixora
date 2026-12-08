import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/collage_layout.dart';

/// Sleek modal sheet shown BEFORE opening a Collage or Custom-Size canvas.
/// Asks for exact Design Dimensions (px or cm, presets or custom W×H) and,
/// when [collageMode] is true, lets the user pick a collage grid — then opens
/// directly inside the main EditorStudio canvas!
class SizeAndCollageSheet extends ConsumerStatefulWidget {
  final bool collageMode;
  const SizeAndCollageSheet({super.key, required this.collageMode});

  @override
  ConsumerState<SizeAndCollageSheet> createState() => _SizeAndCollageSheetState();
}

class _SizeAndCollageSheetState extends ConsumerState<SizeAndCollageSheet> {
  static const double _pxPerCm = 118.11;
  bool _useCm = false;
  int _widthPx = 1080;
  int _heightPx = 1080;
  CollageLayout _layout = CollageLayouts.all[11]; // 2x2 default

  late final TextEditingController _wCtrl;
  late final TextEditingController _hCtrl;

  @override
  void initState() {
    super.initState();
    _wCtrl = TextEditingController(text: '$_widthPx');
    _hCtrl = TextEditingController(text: '$_heightPx');
  }

  @override
  void dispose() {
    _wCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  void _syncFields() {
    if (_useCm) {
      _wCtrl.text = (_widthPx / _pxPerCm).toStringAsFixed(1);
      _hCtrl.text = (_heightPx / _pxPerCm).toStringAsFixed(1);
    } else {
      _wCtrl.text = '$_widthPx';
      _hCtrl.text = '$_heightPx';
    }
  }

  void _readFields() {
    final w = double.tryParse(_wCtrl.text.trim());
    final h = double.tryParse(_hCtrl.text.trim());
    if (w != null && w > 0) {
      _widthPx = (_useCm ? (w * _pxPerCm).round() : w.round()).clamp(200, 6000);
    }
    if (h != null && h > 0) {
      _heightPx = (_useCm ? (h * _pxPerCm).round() : h.round()).clamp(200, 6000);
    }
  }

  void _launchEditor() {
    _readFields();
    HapticFeedback.mediumImpact();
    final notifier = ref.read(editorProvider.notifier);
    if (widget.collageMode) {
      notifier.startCollageProject(
        width: _widthPx,
        height: _heightPx,
        layout: _layout,
        name: 'Collage ${_widthPx}x$_heightPx',
      );
    } else {
      notifier.startBlank(
        width: _widthPx,
        height: _heightPx,
        name: 'Design ${_widthPx}x$_heightPx',
      );
    }
    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final presets = [
      ('1:1', 1080, 1080),
      ('5×5 cm', 591, 591),
      ('10×15 cm', 1181, 1772),
      ('4:5 IG', 1080, 1350),
      ('9:16 Story', 1080, 1920),
      ('16:9 YT', 1280, 720),
      ('3:4 Poster', 1200, 1600),
      ('A4', 1240, 1754),
      ('9×5 Card', 1063, 591),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.collageMode ? s.chooseSizeAndGrid : s.canvasSizeTitle,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  _unitToggle('px', !_useCm, () {
                    _readFields();
                    setState(() => _useCm = false);
                    _syncFields();
                  }),
                  const SizedBox(width: 6),
                  _unitToggle('cm', _useCm, () {
                    _readFields();
                    setState(() => _useCm = true);
                    _syncFields();
                  }),
                ],
              ),
              const SizedBox(height: 14),

              // Width × Height inputs + Swap
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _wCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: '${s.width} (${_useCm ? 'cm' : 'px'})',
                        filled: true,
                        fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.swap_horiz_rounded),
                    onPressed: () {
                      _readFields();
                      setState(() {
                        final tmp = _widthPx;
                        _widthPx = _heightPx;
                        _heightPx = tmp;
                      });
                      _syncFields();
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: _hCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: '${s.height} (${_useCm ? 'cm' : 'px'})',
                        filled: true,
                        fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Quick size presets
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: presets.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final p = presets[idx];
                    final active = _widthPx == p.$2 && _heightPx == p.$3;
                    return GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _widthPx = p.$2;
                          _heightPx = p.$3;
                        });
                        _syncFields();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: active ? AppColors.primaryGradient : null,
                          color: active
                              ? null
                              : Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              p.$1,
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: active ? Colors.white : null,
                              ),
                            ),
                            Text(
                              '${p.$2}×${p.$3}',
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontSize: 9.5,
                                color: active ? Colors.white70 : Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              if (widget.collageMode) ...[
                const SizedBox(height: 16),
                Text(
                  s.collageTitle,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
                const SizedBox(height: 8),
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
                            color: active
                                ? null
                                : Theme.of(context).colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: CustomPaint(painter: _SheetGridPainter(lay.cells)),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 20),

              GradientButton(
                label: s.openStudio,
                icon: Icons.brush_rounded,
                fullWidth: true,
                onTap: _launchEditor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _unitToggle(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.white : null,
          ),
        ),
      ),
    );
  }
}

class _SheetGridPainter extends CustomPainter {
  final List<Rect> cells;
  const _SheetGridPainter(this.cells);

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
  bool shouldRepaint(covariant _SheetGridPainter oldDelegate) =>
      oldDelegate.cells != cells;
}
