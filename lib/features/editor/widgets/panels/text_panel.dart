import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/editor_layer.dart';
import '../../providers/editor_provider.dart';
import '../../services/google_fonts_library_service.dart';
import '../layer_renderer.dart';
import 'font_library_sheet.dart';

class TextPanel extends ConsumerStatefulWidget {
  final VoidCallback onOpenTextDialog;
  const TextPanel({super.key, required this.onOpenTextDialog});

  @override
  ConsumerState<TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends ConsumerState<TextPanel> {
  int _tab = 1; // 0: Presets, 1: Fonts (96), 2: Style, 3: Effects
  int _fontGroup = 0; // 0: Arabic (34), 1: English (62), 2: All (96)
  String _fontQuery = '';

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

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
                final recent = ref.read(recentUsedFontsProvider);
                final chosenFont = recent.isNotEmpty
                    ? recent.first
                    : (s.isAr ? 'Cairo' : 'Inter');
                notifier.closeTool();
                notifier.addTextLayer(
                  fontFamily: chosenFont,
                  startInlineEdit: true,
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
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
              const SizedBox(width: 6),
              GestureDetector(
                onTap: widget.onOpenTextDialog,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    s.editText,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary(_isDark),
                    ),
                  ),
                ),
              ),
            ],
            const Spacer(),
            _subTab(s.font, 1),
            const SizedBox(width: 3),
            _subTab(s.style, 2),
            const SizedBox(width: 3),
            _subTab(s.glow, 3),
            const SizedBox(width: 3),
            _subTab(s.presets, 0),
          ],
        ),
        const SizedBox(height: 8),

        if (textLayer == null && _tab != 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              s.isAr
                  ? 'اضغط "إضافة نص" أو اختر طبقة نص لتغيير الخط واللون'
                  : 'Tap "Add Text" or select a text layer to customize',
              style: TextStyle(color: AppColors.textMuted(_isDark), fontSize: 12),
            ),
          )
        else if (_tab == 0)
          _buildPresets(notifier, textLayer, s.isAr)
        else if (_tab == 1)
          _buildFonts(notifier, textLayer!, s)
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: _isDark ? 0.28 : 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            color: active ? AppColors.primaryViolet : AppColors.textMuted(_isDark),
          ),
        ),
      ),
    );
  }

  Widget _buildPresets(EditorNotifier notifier, EditorLayer? target, bool isAr) {
    final presets = [
      ('NEON', 'Orbitron', 0xFFFFFFFF, [0xFF7C5CFF, 0xFFFF5CA8], true, false, null),
      (isAr ? 'عنوان فاخر' : 'LUXURY', isAr ? 'Amiri' : 'Playfair Display', 0xFFB45309, null, false, false, null),
      ('3D POP', 'Montserrat', 0xFF00E0C6, null, false, true, null),
      (isAr ? 'شارة عرض' : 'BADGE', 'Cairo', 0xFFFFFFFF, null, false, false, 0xFF7C5CFF),
      (isAr ? 'خط رقعة' : 'SCRIPT', isAr ? 'Aref Ruqaa' : 'Pacifico', 0xFFFF5CA8, null, false, false, null),
    ];

    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: presets.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = presets[i];
          return GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              ref.read(recentUsedFontsProvider.notifier).recordUsed(p.$2);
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
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              decoration: BoxDecoration(
                color: p.$3 == 0xFFFFFFFF
                    ? const Color(0xFF1F2435)
                    : AppColors.chipFill(_isDark),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.borderSubtle(_isDark)),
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

  Widget _buildFonts(EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final recentFonts = ref.watch(recentUsedFontsProvider);
    final source = _fontGroup == 0
        ? arabicFontCatalog
        : _fontGroup == 1
            ? latinFontCatalog
            : pixoraFontCatalog;
    final qLower = _fontQuery.trim().toLowerCase();
    final ordered = <String>[];
    final seenLower = <String>{};
    for (final r in recentFonts) {
      final clean = r.trim();
      final key = clean.toLowerCase();
      if (clean.isEmpty || seenLower.contains(key)) continue;
      if (qLower.isEmpty || key.contains(qLower)) {
        seenLower.add(key);
        ordered.add(clean);
      }
    }
    for (final f in source) {
      final key = f.toLowerCase();
      if (seenLower.contains(key)) continue;
      if (qLower.isEmpty || key.contains(qLower)) {
        seenLower.add(key);
        ordered.add(f);
      }
    }
    final filtered = ordered;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                showCanvaFontLibrarySheet(
                  context,
                  currentFontFamily: layer.fontFamily,
                  previewText: layer.text ?? '',
                  onSelectFont: (fam) {
                    ref.read(recentUsedFontsProvider.notifier).recordUsed(fam);
                    notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(fontFamily: fam),
                    );
                  },
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.font_download_rounded,
                        size: 13, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      s.isAr ? 'المكتبة' : 'Library',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 5),
            _fontCatChip(s.isAr ? 'عربي' : 'Arabic', 0),
            const SizedBox(width: 4),
            _fontCatChip(s.isAr ? 'إنجليزي' : 'English', 1),
            const SizedBox(width: 4),
            _fontCatChip(s.all, 2),
            const SizedBox(width: 6),
            Expanded(
              child: SizedBox(
                height: 30,
                child: TextField(
                  onChanged: (v) => setState(() => _fontQuery = v),
                  style: const TextStyle(fontSize: 11.5),
                  decoration: InputDecoration(
                    hintText: s.search,
                    prefixIcon: const Icon(Icons.search_rounded, size: 15),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    filled: true,
                    fillColor: AppColors.chipFill(_isDark),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(99),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final family = filtered[idx];
              final active = layer.fontFamily == family;
              final isArabicFont = arabicFontCatalog.contains(family);
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  ref.read(recentUsedFontsProvider.notifier).recordUsed(family);
                  notifier.updateLayer(layer.id, (l) => l.copyWith(fontFamily: family));
                  ref
                      .read(downloadedGoogleFontsProvider.notifier)
                      .ensureDownloaded(family);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: active ? AppColors.primaryGradient : null,
                    color: active ? null : AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        isArabicFont && s.isAr ? 'وردة • $family' : family,
                        style: resolvePixoraFont(
                          family,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: active
                              ? Colors.white
                              : AppColors.textPrimary(_isDark),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _fontCatChip(String label, int group) {
    final active = _fontGroup == group;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _fontGroup = group);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: _isDark ? 0.28 : 0.14)
              : AppColors.chipFill(_isDark),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(_isDark),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: active ? AppColors.primaryViolet : AppColors.textMuted(_isDark),
          ),
        ),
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
                color: layer.fontWeight >= 700
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
                color: layer.italic
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
                color: layer.underline
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
            Text('Spacing',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(_isDark))),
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
                color: layer.textAlign == 0
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
                color: layer.textAlign == 1
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
                color: layer.textAlign == 2
                    ? AppColors.primaryViolet
                    : AppColors.textMuted(_isDark),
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
            _togglePill('3D', layer.extrude3d, () {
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
          ],
        ),
        Row(
          children: [
            Text('Curve',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(_isDark))),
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
          color: active ? null : AppColors.chipFill(_isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : AppColors.textPrimary(_isDark),
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
