import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/editor_layer.dart';
import '../../providers/editor_provider.dart';
import '../layer_renderer.dart';

class TextPanel extends ConsumerStatefulWidget {
  final VoidCallback onOpenTextDialog;
  const TextPanel({super.key, required this.onOpenTextDialog});

  @override
  ConsumerState<TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends ConsumerState<TextPanel> {
  int _tab = 0; // 0: Presets, 1: Fonts (52), 2: Style, 3: Effects

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);
    final selected = state.selectedLayer;
    final textLayer = selected?.type == LayerType.text ? selected : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top actions row
        Row(
          children: [
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                notifier.addTextLayer(
                  text: s.isAr ? 'أضف نصك هنا' : 'Your Headline',
                  fontFamily: s.isAr ? 'Cairo' : 'Inter',
                );
                widget.onOpenTextDialog();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      s.addText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (textLayer != null) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: widget.onOpenTextDialog,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(s.editText, style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
            const Spacer(),
            _subTab(s.presets, 0),
            const SizedBox(width: 4),
            _subTab(s.font, 1),
            const SizedBox(width: 4),
            _subTab(s.style, 2),
            const SizedBox(width: 4),
            _subTab(s.glow, 3),
          ],
        ),
        const SizedBox(height: 10),

        if (textLayer == null && _tab != 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              s.isAr ? 'أضف نصاً أو اختر طبقة نص لتعديلها' : 'Add or tap a text layer to customize',
              style: const TextStyle(color: Colors.white60, fontSize: 12.5),
            ),
          )
        else if (_tab == 0)
          _buildPresets(notifier, textLayer, s.isAr)
        else if (_tab == 1)
          _buildFonts(notifier, textLayer!)
        else if (_tab == 2)
          _buildStyleControls(context, notifier, textLayer!)
        else
          _buildEffectsControls(notifier, textLayer!),
      ],
    );
  }

  Widget _subTab(String label, int index) {
    final active = _tab == index;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _tab = index);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: 0.35)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? AppColors.secondaryTeal : Colors.white70,
          ),
        ),
      ),
    );
  }

  Widget _buildPresets(EditorNotifier notifier, EditorLayer? target, bool isAr) {
    final presets = [
      (
        'NEON',
        'Orbitron',
        0xFFFFFFFF,
        [0xFF7C5CFF, 0xFFFF5CA8],
        true,
        false,
        null,
      ),
      (
        isAr ? 'عنوان ذهبي' : 'LUXURY',
        isAr ? 'Amiri' : 'Playfair Display',
        0xFFFFD166,
        null,
        false,
        false,
        null,
      ),
      (
        '3D POP',
        'Montserrat',
        0xFF00E0C6,
        null,
        false,
        true,
        null,
      ),
      (
        isAr ? 'شارة عرض' : 'BADGE',
        'Cairo',
        0xFF0B0B12,
        null,
        false,
        false,
        0xFF00E0C6,
      ),
      (
        'RETRO',
        'Pacifico',
        0xFFFF5CA8,
        [0xFFFFC857, 0xFFFF5CA8],
        true,
        false,
        null,
      ),
    ];

    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: presets.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = presets[i];
          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              final layer = target ?? notifier.addTextLayer(text: p.$1, fontFamily: p.$2);
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(
                  fontFamily: p.$2,
                  color: p.$3,
                  gradientColors: p.$4,
                  clearGradient: p.$4 == null,
                  hasGlow: p.$5,
                  extrude3d: p.$6,
                  backgroundColor: p.$7,
                  clearBackground: p.$7 == null,
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
              ),
              alignment: Alignment.center,
              child: Text(
                p.$1,
                style: resolvePixoraFont(
                  p.$2,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(p.$3),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFonts(EditorNotifier notifier, EditorLayer layer) {
    return SizedBox(
      height: 68,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pixoraFontCatalog.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, idx) {
          final family = pixoraFontCatalog[idx];
          final active = layer.fontFamily == family;
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              notifier.updateLayer(layer.id, (l) => l.copyWith(fontFamily: family));
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                gradient: active ? AppColors.primaryGradient : null,
                color: active ? null : Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
              ),
              alignment: Alignment.center,
              child: Text(
                family,
                style: resolvePixoraFont(
                  family,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStyleControls(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(Icons.format_size_rounded, size: 16),
            Expanded(
              child: Slider(
                value: layer.fontSize.clamp(12, 96),
                min: 12,
                max: 96,
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(fontSize: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Font Size'),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_bold_rounded,
                color: layer.fontWeight >= 700 ? AppColors.secondaryTeal : Colors.white70,
                size: 19,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(fontWeight: l.fontWeight >= 700 ? 400 : 800),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_italic_rounded,
                color: layer.italic ? AppColors.secondaryTeal : Colors.white70,
                size: 19,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(italic: !l.italic),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_underlined_rounded,
                color: layer.underline ? AppColors.secondaryTeal : Colors.white70,
                size: 19,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(underline: !l.underline),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.palette_outlined, size: 19),
              onPressed: () {
                showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => ColorPickerSheet(
                    initialColor: Color(layer.color),
                    allowGradient: true,
                    onColorSelected: (c) => notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(color: c.toArgbInt(), clearGradient: true),
                      commit: false,
                    ),
                    onGradientSelected: (colors) => notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(
                        gradientColors: colors.map((c) => c.toArgbInt()).toList(),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        Row(
          children: [
            const Text('Spacing', style: TextStyle(fontSize: 11, color: Colors.white70)),
            Expanded(
              child: Slider(
                value: layer.letterSpacing.clamp(-2, 12),
                min: -2,
                max: 12,
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(letterSpacing: v),
                  commit: false,
                ),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_align_left_rounded,
                size: 18,
                color: layer.textAlign == 0 ? AppColors.secondaryTeal : Colors.white54,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(textAlign: 0),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_align_center_rounded,
                size: 18,
                color: layer.textAlign == 1 ? AppColors.secondaryTeal : Colors.white54,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(textAlign: 1),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.format_align_right_rounded,
                size: 18,
                color: layer.textAlign == 2 ? AppColors.secondaryTeal : Colors.white54,
              ),
              onPressed: () => notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(textAlign: 2),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildEffectsControls(EditorNotifier notifier, EditorLayer layer) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _togglePill('Stroke', layer.strokeWidth > 0, () {
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(
                  strokeColor: l.strokeWidth > 0 ? null : 0xFF0B0B12,
                  clearStroke: l.strokeWidth > 0,
                  strokeWidth: l.strokeWidth > 0 ? 0 : 3.5,
                ),
              );
            }),
            _togglePill('Shadow', layer.hasShadow, () {
              notifier.updateLayer(layer.id, (l) => l.copyWith(hasShadow: !l.hasShadow));
            }),
            _togglePill('Glow', layer.hasGlow, () {
              notifier.updateLayer(layer.id, (l) => l.copyWith(hasGlow: !l.hasGlow));
            }),
            _togglePill('3D Extrude', layer.extrude3d, () {
              notifier.updateLayer(layer.id, (l) => l.copyWith(extrude3d: !l.extrude3d));
            }),
            _togglePill('BG Box', layer.backgroundColor != null, () {
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(
                  backgroundColor: l.backgroundColor == null ? 0xCC7C5CFF : null,
                  clearBackground: l.backgroundColor != null,
                ),
              );
            }),
            _togglePill('Pulse Anim', layer.textAnimation == 'pulse', () {
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(
                  textAnimation: l.textAnimation == 'pulse' ? 'none' : 'pulse',
                ),
              );
            }),
          ],
        ),
        Row(
          children: [
            const Text('Curve', style: TextStyle(fontSize: 11.5, color: Colors.white70)),
            Expanded(
              child: Slider(
                value: layer.curveAmount.clamp(-1.0, 1.0),
                min: -1.0,
                max: 1.0,
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(curveAmount: v),
                  commit: false,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _togglePill(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
