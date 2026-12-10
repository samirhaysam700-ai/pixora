import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/image_helper.dart';
import '../../../../shared/widgets/color_picker_sheet.dart';
import '../../models/editor_layer.dart';
import '../../providers/custom_assets_provider.dart';
import '../../providers/custom_fonts_provider.dart';
import '../../providers/editor_provider.dart';
import '../../services/google_fonts_library_service.dart';
import '../layer_renderer.dart';
import 'font_library_sheet.dart';
import 'background_panel.dart';
import 'canvas_size_panel.dart';
import 'inner_crop_panel.dart';
import 'nudge_panel.dart';

/// Smart Contextual Properties Panel for warda editor.
/// Strictly shows ONLY the properties relevant to the current selection:
/// - No selection  -> Page Settings ONLY (Size, Background Color, Grid)
/// - Text layer    -> Font, Size, Weight, Italic, Underline, Color/Gradient,
///                    Letter Spacing, Line Height, Alignment, Shadow, Stroke,
///                    Glow, Text Background, RTL/LTR Direction + Common Element
/// - Image layer   -> Crop, Rotate, Flip, Brightness, Contrast, Saturation,
///                    Sharpness, Blur, Opacity, Corner Radius, Border, Shadow,
///                    Replace Image + Common Element
/// - Shape layer   -> Fill Color, Gradient, Stroke & Width, Corner Radius,
///                    Shadow + Common Element
/// - Sticker layer -> Size, Opacity, Shadow, Glow + Common Element
class ContextualPropertiesPanel extends ConsumerStatefulWidget {
  final VoidCallback onEditSelectedText;
  final int? controlledSubTab;
  final ValueChanged<int>? onSubTabChanged;

  const ContextualPropertiesPanel({
    super.key,
    required this.onEditSelectedText,
    this.controlledSubTab,
    this.onSubTabChanged,
  });

  @override
  ConsumerState<ContextualPropertiesPanel> createState() =>
      _ContextualPropertiesPanelState();
}

class _ContextualPropertiesPanelState
    extends ConsumerState<ContextualPropertiesPanel> {
  String _selectionCategory = 'page';
  int _subTab = 0;

  // Text font search & language filter (0: Arabic, 1: English, 2: All, 3: My Fonts)
  int _fontGroup = 0;
  String _fontQuery = '';
  bool _importingFont = false;

  Future<void> _importCustomFont(EditorLayer layer, AppStrings s) async {
    if (_importingFont) return;
    setState(() => _importingFont = true);
    try {
      // Use FileType.any so Android OEM file pickers never grey out .ttf/.otf files!
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;
      final paths = result.files
          .map((f) => f.path)
          .whereType<String>()
          .toList();
      final added =
          await ref.read(customFontsProvider.notifier).importFontFiles(paths);
      if (!mounted) return;
      if (added.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'يرجى اختيار ملف خط بصيغة .ttf أو .otf'
                  : 'Please pick a .ttf or .otf font file',
            ),
          ),
        );
      } else {
        HapticFeedback.mediumImpact();
        for (final item in added.reversed) {
          ref.read(recentUsedFontsProvider.notifier).recordUsed(item.familyName);
        }
        ref.read(editorProvider.notifier).updateLayer(
              layer.id,
              (l) => l.copyWith(fontFamily: added.first.familyName),
            );
        setState(() => _fontGroup = 3);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'تم استيراد ${added.length} خط وحفظه في خطوطك!'
                  : 'Imported ${added.length} custom font(s)!',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import font: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importingFont = false);
    }
  }

  // Image tonal adjustment selected slider index
  int _imgAdjIdx = 0;

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  void _syncCategory(EditorLayer? selected) {
    final nextCat = selected == null ? 'page' : selected.type.name;
    if (nextCat != _selectionCategory) {
      _selectionCategory = nextCat;
      _subTab = widget.controlledSubTab ?? 0;
    } else if (widget.controlledSubTab != null && widget.controlledSubTab != _subTab) {
      _subTab = widget.controlledSubTab!;
    }
  }

  void _selectSubTab(int index) {
    setState(() => _subTab = index);
    widget.onSubTabChanged?.call(index);
  }

  Future<void> _replaceImage(EditorLayer layer) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null) return;
      final ratio = await ImageHelper.readAspectRatio(picked.path);
      ref.read(editorProvider.notifier).updateLayer(
            layer.id,
            (l) => l.copyWith(
              imagePath: picked.path,
              fullResImagePath: picked.path,
              imageAspectRatio: ratio,
              imageScale: 1.0,
              imageOffsetX: 0.0,
              imageOffsetY: 0.0,
            ),
          );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final state = ref.watch(editorProvider);
    final selected = state.selectedLayer;
    _syncCategory(selected);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey('ctx_$_selectionCategory'),
        child: selected == null
            ? _buildPageSettings(s)
            : switch (selected.type) {
                LayerType.text => _buildTextProperties(context, s, selected),
                LayerType.image => _buildImageProperties(context, s, selected),
                LayerType.shape => _buildShapeProperties(context, s, selected),
                LayerType.sticker => _buildStickerProperties(context, s, selected),
              },
      ),
    );
  }

  // ===========================================================================
  // 1. NO SELECTION -> PAGE SETTINGS ONLY (Size, Background Color, Grid)
  // ===========================================================================
  Widget _buildPageSettings(AppStrings s) {
    final state = ref.watch(editorProvider);
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _headerRow(
          icon: Icons.layers_clear_rounded,
          title: s.isAr ? 'إعدادات الصفحة' : 'Page Settings',
          tabs: [
            (s.isAr ? 'الحجم' : 'Size', 0),
            (s.isAr ? 'لون الخلفية' : 'Background', 1),
            (s.grid, 2),
          ],
        ),
        const SizedBox(height: 10),
        if (_subTab == 0)
          const CanvasSizePanel()
        else if (_subTab == 1)
          const BackgroundPanel()
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.chipFill(_isDark),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderSubtle(_isDark)),
            ),
            child: Row(
              children: [
                const Icon(Icons.grid_4x4_rounded, color: AppColors.primaryViolet),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.isAr ? 'شبكة المحاذاة والمسطرة' : 'Alignment Grid & Rulers',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: AppColors.textPrimary(_isDark),
                        ),
                      ),
                      Text(
                        s.isAr
                            ? 'إظهار خطوط التثليث والمسطرة على السبورة'
                            : 'Show rule-of-thirds grid and rulers on canvas',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textMuted(_isDark),
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: state.showGrid,
                  onChanged: (_) {
                    HapticFeedback.selectionClick();
                    notifier.toggleGrid();
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ===========================================================================
  // 2. TEXT SELECTED -> TEXT PROPERTIES ONLY + COMMON ELEMENT
  // ===========================================================================
  Widget _buildTextProperties(
    BuildContext context,
    AppStrings s,
    EditorLayer layer,
  ) {
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _headerRow(
          icon: Icons.title_rounded,
          title: s.isAr ? 'خصائص النص' : 'Text',
          extraAction: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _pillAction(
                Icons.bookmark_add_outlined,
                s.isAr ? 'حفظ' : 'Save',
                () async {
                  await ref
                      .read(customAssetsProvider.notifier)
                      .saveTextFromLayer(layer);
                  HapticFeedback.mediumImpact();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          s.isAr
                              ? 'تم حفظ النص في مكتبتك!'
                              : 'Saved to My Library!',
                        ),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(width: 5),
              _pillAction(
                Icons.edit_rounded,
                s.editText,
                widget.onEditSelectedText,
              ),
            ],
          ),
          tabs: [
            (s.isAr ? 'الخط' : 'Font', 0),
            (s.isAr ? 'مقاس الخط' : 'Size', 7),
            (s.isAr ? 'التنسيق' : 'Style', 1),
            (s.isAr ? 'الألوان' : 'Color', 2),
            (s.isAr ? 'التباعد' : 'Spacing', 3),
            (s.isAr ? 'التأثيرات' : 'Effects', 4),
            (s.isAr ? 'تحريك' : 'Nudge', 5),
            (s.isAr ? 'العنصر' : 'Element', 6),
          ],
        ),
        const SizedBox(height: 8),

        if (_subTab == 0)
          _buildTextFontsTab(notifier, layer, s)
        else if (_subTab == 7)
          _buildTextSizeTab(context, notifier, layer, s)
        else if (_subTab == 1)
          _buildTextStyleTab(notifier, layer, s)
        else if (_subTab == 2)
          _buildTextColorTab(context, notifier, layer, s)
        else if (_subTab == 3)
          _buildTextSpacingTab(notifier, layer, s)
        else if (_subTab == 4)
          _buildTextEffectsTab(context, notifier, layer, s)
        else if (_subTab == 5)
          const NudgePanel()
        else
          _buildCommonElementTab(notifier, layer, s),
      ],
    );
  }

  Widget _buildTextFontsTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final customFonts = ref.watch(customFontsProvider);
    final downloadedGFonts = ref.watch(downloadedGoogleFontsProvider);
    final recentFonts = ref.watch(recentUsedFontsProvider);
    final q = _fontQuery.trim().toLowerCase();

    final customByFamilyLower = <String, CustomFontAsset>{
      for (final cf in customFonts) cf.familyName.toLowerCase(): cf,
    };

    final List<({String family, String label, String? customId, bool isOffline})>
        entries = [];
    final addedFamiliesLower = <String>{};

    // 1) Pin ALL recently used fonts at the VERY START in exact MRU order (index 0 = last used!)
    for (final rawFam in recentFonts) {
      final key = rawFam.trim().toLowerCase();
      if (key.isEmpty || addedFamiliesLower.contains(key)) continue;

      final cf = customByFamilyLower[key];
      if (cf != null) {
        if (q.isEmpty ||
            cf.displayName.toLowerCase().contains(q) ||
            cf.familyName.toLowerCase().contains(q)) {
          addedFamiliesLower.add(key);
          entries.add((
            family: cf.familyName,
            label: cf.displayName,
            customId: cf.id,
            isOffline: true,
          ));
        }
        continue;
      }

      if (_fontGroup == 3 && !downloadedGFonts.any((d) => d.toLowerCase() == key)) {
        continue;
      }
      if (q.isEmpty || key.contains(q)) {
        final isArFont = arabicFontCatalog.any((a) => a.toLowerCase() == key);
        addedFamiliesLower.add(key);
        entries.add((
          family: rawFam.trim(),
          label: isArFont && s.isAr ? 'وردة • ${rawFam.trim()}' : rawFam.trim(),
          customId: null,
          isOffline: downloadedGFonts.any((d) => d.toLowerCase() == key),
        ));
      }
    }

    // 2) Remaining saved/custom fonts & catalog fonts (deduplicated)
    if (_fontGroup == 3 || _fontGroup == 2) {
      for (final cf in customFonts) {
        final key = cf.familyName.toLowerCase();
        if (addedFamiliesLower.contains(key)) continue;
        if (q.isEmpty || cf.displayName.toLowerCase().contains(q)) {
          addedFamiliesLower.add(key);
          entries.add((
            family: cf.familyName,
            label: cf.displayName,
            customId: cf.id,
            isOffline: true,
          ));
        }
      }
      for (final gf in downloadedGFonts) {
        final key = gf.toLowerCase();
        if (addedFamiliesLower.contains(key)) continue;
        if (q.isEmpty || key.contains(q)) {
          addedFamiliesLower.add(key);
          entries.add((
            family: gf,
            label: gf,
            customId: null,
            isOffline: true,
          ));
        }
      }
    }
    if (_fontGroup != 3) {
      final source = _fontGroup == 0
          ? arabicFontCatalog
          : _fontGroup == 1
              ? latinFontCatalog
              : pixoraFontCatalog;
      for (final f in source) {
        final key = f.toLowerCase();
        if (addedFamiliesLower.contains(key)) continue;
        if (q.isEmpty || key.contains(q)) {
          final isArFont = arabicFontCatalog.contains(f);
          addedFamiliesLower.add(key);
          entries.add((
            family: f,
            label: isArFont && s.isAr ? 'وردة • $f' : f,
            customId: null,
            isOffline: downloadedGFonts.contains(f),
          ));
        }
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Font Library (1900+ Canva Browser) + Import TTF/OTF + Quick Category Pills
        SizedBox(
          height: 30,
          child: ListView(
            scrollDirection: Axis.horizontal,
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
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.font_download_rounded,
                          size: 13.5, color: Colors.white),
                      const SizedBox(width: 4),
                      Text(
                        s.isAr ? 'مكتبة الخطوط (+1900)' : 'Font Library (1900+)',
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
              const SizedBox(width: 6),
              GestureDetector(
                onTap: _importingFont ? null : () => _importCustomFont(layer, s),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: AppColors.primaryViolet.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_importingFont)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: AppColors.primaryViolet,
                          ),
                        )
                      else
                        const Icon(Icons.upload_file_rounded,
                            size: 13.5, color: AppColors.primaryViolet),
                      const SizedBox(width: 4),
                      Text(
                        s.isAr ? '+ استيراد خط' : '+ Import Font',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryViolet,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _smallTabChip(
                s.isAr
                    ? 'المحفوظة (${customFonts.length + downloadedGFonts.length})'
                    : 'Saved (${customFonts.length + downloadedGFonts.length})',
                _fontGroup == 3,
                () => setState(() => _fontGroup = 3),
              ),
              const SizedBox(width: 4),
              _smallTabChip(s.isAr ? 'عربي' : 'Arabic', _fontGroup == 0,
                  () => setState(() => _fontGroup = 0)),
              const SizedBox(width: 4),
              _smallTabChip(s.isAr ? 'إنجليزي' : 'Latin', _fontGroup == 1,
                  () => setState(() => _fontGroup = 1)),
              const SizedBox(width: 4),
              _smallTabChip(s.all, _fontGroup == 2,
                  () => setState(() => _fontGroup = 2)),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 30,
          child: TextField(
            onChanged: (v) => setState(() => _fontQuery = v),
            style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary(_isDark)),
            decoration: InputDecoration(
              hintText: s.isAr ? 'ابحث في الخطوط…' : s.search,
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
        const SizedBox(height: 8),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _fontGroup == 3
                  ? (s.isAr
                      ? 'اضغط «+ استيراد خط» لاختيار ملفات خطوط (.ttf / .otf) من جهازك وحفظها دائماً'
                      : 'Tap "+ Import Font" to load .ttf / .otf fonts permanently')
                  : (s.isAr ? 'لا توجد خطوط مطابقة' : 'No matching fonts'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(_isDark)),
            ),
          )
        else
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final item = entries[idx];
                final active = layer.fontFamily == item.family;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref
                            .read(recentUsedFontsProvider.notifier)
                            .recordUsed(item.family);
                        notifier.updateLayer(
                            layer.id, (l) => l.copyWith(fontFamily: item.family));
                        if (item.customId == null) {
                          ref
                              .read(downloadedGoogleFontsProvider.notifier)
                              .ensureDownloaded(item.family);
                        }
                      },
                      child: Container(
                        height: 52,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: active ? AppColors.primaryGradient : null,
                          color: active ? null : AppColors.chipFill(_isDark),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: active
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(_isDark),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          item.label,
                          style: resolvePixoraFont(
                            item.family,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? Colors.white
                                : AppColors.textPrimary(_isDark),
                          ),
                        ),
                      ),
                    ),
                    if (item.customId != null && _fontGroup == 3)
                      Positioned(
                        top: -4,
                        right: -4,
                        child: GestureDetector(
                          onTap: () => ref
                              .read(customFontsProvider.notifier)
                              .removeFont(item.customId!),
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: const BoxDecoration(
                              color: AppColors.danger,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close_rounded,
                                size: 12, color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }

  Future<void> _openExactFontSizeDialog(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s,
  ) async {
    final safeScale = math.max(0.15, layer.scale);
    final currentVisual = (layer.fontSize * safeScale).round();
    final ctrl = TextEditingController(text: '$currentVisual');
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isAr ? 'مقاس الخط' : 'Font Size'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            hintText: '8 - 240',
            suffixText: 'pt',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(ctrl.text.trim());
              Navigator.pop(ctx, parsed);
            },
            child: Text(s.done),
          ),
        ],
      ),
    );
    if (result != null && result.isFinite) {
      final clamped = result.clamp(8.0, 240.0).toDouble();
      final nextRaw = (clamped / safeScale).clamp(6.0, 420.0).toDouble();
      HapticFeedback.selectionClick();
      notifier.updateLayer(layer.id, (l) => l.copyWith(fontSize: nextRaw));
    }
  }

  Widget _buildTextSizeTab(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s,
  ) {
    const presets = <int>[
      10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 42, 48, 56, 64, 72, 84, 96, 120, 150, 180,
    ];
    final safeScale = math.max(0.15, layer.scale);
    final double visualSize =
        (layer.fontSize * safeScale).clamp(8.0, 240.0).toDouble();
    final int roundedVisual = visualSize.round();

    void applyVisualSize(double target, {bool commit = true}) {
      final clamped = target.clamp(8.0, 240.0).toDouble();
      final nextRaw = (clamped / safeScale).clamp(6.0, 420.0).toDouble();
      notifier.updateLayer(
        layer.id,
        (l) => l.copyWith(fontSize: nextRaw),
        commit: commit,
      );
    }

    final double step = roundedVisual <= 20 ? 1.0 : 2.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Stepper (-  [38 pt]  +) + Smooth Full-Range Slider (8..220)
        Row(
          children: [
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                applyVisualSize(visualSize - step);
              },
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.chipFill(_isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle(_isDark)),
                ),
                child: Icon(
                  Icons.remove_rounded,
                  size: 18,
                  color: AppColors.textPrimary(_isDark),
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                _openExactFontSizeDialog(context, notifier, layer, s);
              },
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: AppColors.primaryViolet.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.primaryViolet.withValues(alpha: 0.45),
                  ),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$roundedVisual',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.primaryViolet,
                      ),
                    ),
                    const SizedBox(width: 3),
                    const Icon(
                      Icons.edit_outlined,
                      size: 12,
                      color: AppColors.primaryViolet,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                applyVisualSize(visualSize + step);
              },
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.chipFill(_isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle(_isDark)),
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 18,
                  color: AppColors.textPrimary(_isDark),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Slider(
                value: visualSize.clamp(8.0, 220.0),
                min: 8.0,
                max: 220.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => applyVisualSize(v, commit: false),
                onChangeEnd: (_) => notifier.commitTransientEdit('Font Size'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // 1-Tap Quick Font Size Presets
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: presets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, idx) {
              final p = presets[idx];
              final active = (roundedVisual - p).abs() <= 0;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  applyVisualSize(p.toDouble());
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: active ? AppColors.primaryGradient : null,
                    color: active ? null : AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: active
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                    ),
                  ),
                  child: Text(
                    '$p',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: active
                          ? Colors.white
                          : AppColors.textPrimary(_isDark),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTextStyleTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final isRtlEffective = layer.isRtl ?? s.isAr;
    final safeScale = math.max(0.15, layer.scale);
    final visualSize = (layer.fontSize * safeScale).clamp(8.0, 220.0).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Size + Weight sliders
        Row(
          children: [
            Text('${s.size} ${visualSize.round()}',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryViolet)),
            Expanded(
              child: Slider(
                value: visualSize,
                min: 8.0,
                max: 220.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(
                    fontSize: (v / safeScale).clamp(6.0, 420.0).toDouble(),
                  ),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Text Size'),
              ),
            ),
            Text('${s.isAr ? 'الوزن' : 'Weight'} ${layer.fontWeight}',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(_isDark))),
            Expanded(
              child: Slider(
                value: layer.fontWeight.toDouble().clamp(300.0, 900.0),
                min: 300.0,
                max: 900.0,
                divisions: 6,
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(fontWeight: (v / 100).round() * 100),
                ),
              ),
            ),
          ],
        ),
        // Italic, Underline, Align, RTL/LTR Direction
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _toggleIconBtn(Icons.format_italic_rounded, s.isAr ? 'مائل' : 'Italic',
                  layer.italic, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(italic: !l.italic));
              }),
              const SizedBox(width: 6),
              _toggleIconBtn(Icons.format_underlined_rounded,
                  s.isAr ? 'تسطير' : 'Underline', layer.underline, () {
                notifier.updateLayer(
                    layer.id, (l) => l.copyWith(underline: !l.underline));
              }),
              const SizedBox(width: 8),
              _toggleIconBtn(Icons.format_align_right_rounded, '',
                  layer.textAlign == 2, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(textAlign: 2));
              }),
              const SizedBox(width: 4),
              _toggleIconBtn(Icons.format_align_center_rounded, '',
                  layer.textAlign == 1, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(textAlign: 1));
              }),
              const SizedBox(width: 4),
              _toggleIconBtn(Icons.format_align_left_rounded, '',
                  layer.textAlign == 0, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(textAlign: 0));
              }),
              const SizedBox(width: 8),
              _smallTabChip('RTL', isRtlEffective, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(isRtl: true));
              }),
              const SizedBox(width: 4),
              _smallTabChip('LTR', !isRtlEffective, () {
                notifier.updateLayer(layer.id, (l) => l.copyWith(isRtl: false));
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTextColorTab(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _pillAction(Icons.palette_outlined, s.isAr ? 'لون / تدرج' : 'Color / Gradient',
                () {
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
            }),
            const SizedBox(width: 8),
            _toggleIconBtn(
              Icons.format_color_fill_rounded,
              s.backgroundBox,
              layer.backgroundColor != null,
              () {
                if (layer.backgroundColor != null) {
                  notifier.updateLayer(
                      layer.id, (l) => l.copyWith(clearBackground: true));
                } else {
                  notifier.updateLayer(
                      layer.id, (l) => l.copyWith(backgroundColor: 0xCC7C5CFF));
                }
              },
            ),
            if (layer.backgroundColor != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    builder: (_) => ColorPickerSheet(
                      initialColor: Color(layer.backgroundColor!),
                      onColorSelected: (c) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(backgroundColor: c.toArgbInt()),
                        commit: false,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: Color(layer.backgroundColor!),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        _quickColorAndGradientStrip(
          selectedColor: layer.gradientColors == null ? layer.color : null,
          onColor: (c) => notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(color: c.toArgbInt(), clearGradient: true),
          ),
          onGradient: (g) => notifier.updateLayer(
            layer.id,
            (l) => l.copyWith(
              gradientColors: g.map((c) => c.toArgbInt()).toList(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTextSpacingTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                s.isAr ? 'تباعد الحروف' : 'Letter Space',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(_isDark)),
              ),
            ),
            Expanded(
              child: Slider(
                value: layer.letterSpacing.clamp(-2.0, 14.0),
                min: -2.0,
                max: 14.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(letterSpacing: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Letter Spacing'),
              ),
            ),
            Text(
              layer.letterSpacing.toStringAsFixed(1),
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryViolet),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                s.isAr ? 'ارتفاع السطر' : 'Line Height',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(_isDark)),
              ),
            ),
            Expanded(
              child: Slider(
                value: layer.lineHeight.clamp(0.8, 2.5),
                min: 0.8,
                max: 2.5,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(lineHeight: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Line Height'),
              ),
            ),
            Text(
              layer.lineHeight.toStringAsFixed(2),
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryViolet),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTextEffectsTab(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s,
  ) {
    final activeFx = layer.textEffect != 'none'
        ? layer.textEffect
        : layer.hasGlow
            ? 'neon'
            : layer.extrude3d
                ? 'extrude3d'
                : layer.hasShadow
                    ? 'shadow'
                    : 'none';

    final effects = [
      ('none', s.isAr ? 'بدون' : 'None', Icons.block_rounded, false, 0xFF000000),
      ('neon', s.isAr ? 'نيون' : 'Neon', Icons.bolt_rounded, true, 0xFFFF2EE6),
      ('shadow', s.isAr ? 'ظل' : 'Shadow', Icons.layers_rounded, true, 0xFF1A1625),
      ('lift', s.isAr ? 'بروز ناعم' : 'Lift', Icons.blur_on_rounded, false, 0xFF000000),
      ('hollow', s.isAr ? 'مفرّغ' : 'Hollow', Icons.text_fields_rounded, false, 0xFF7C3AED),
      ('splice', s.isAr ? 'سبلايس' : 'Splice', Icons.filter_none_rounded, true, 0xFFA855F7),
      ('echo', s.isAr ? 'صدى' : 'Echo', Icons.dynamic_feed_rounded, true, 0xFF7C3AED),
      ('glitch', s.isAr ? 'جليتش' : 'Glitch', Icons.broken_image_outlined, false, 0xFF00F0FF),
      ('extrude3d', s.isAr ? '3D بارز' : '3D Block', Icons.view_in_ar_rounded, true, 0xFF4C1D95),
      ('retro', s.isAr ? 'ريترو' : 'Retro', Icons.auto_fix_high_rounded, true, 0xFFF59E0B),
      ('doubleOutline', s.isAr ? 'حدود مزدوجة' : 'Sticker', Icons.border_style_rounded, true, 0xFF7C3AED),
    ];

    final activeInfo = effects.firstWhere(
      (e) => e.$1 == activeFx,
      orElse: () => effects.first,
    );
    final supportsColor = activeInfo.$4;

    const neonPalette = <Color>[
      Color(0xFFFF2EE6), // Hot Neon Pink
      Color(0xFF00F0FF), // Electric Cyan
      Color(0xFF7C3AED), // Laser Violet
      Color(0xFF39FF14), // Neon Lime
      Color(0xFFFFD60A), // Electric Gold
      Color(0xFFFF5400), // Neon Orange
      Color(0xFFFF0054), // Laser Crimson
      Color(0xFF3B82F6), // Electric Blue
      Color(0xFFFFFFFF), // Pure White
      Color(0xFF1A1625), // Deep Ink
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 11 Visual Canva-Style Text Effect Cards
        SizedBox(
          height: 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: effects.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (_, idx) {
              final fx = effects[idx];
              final sel = activeFx == fx.$1;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(
                      textEffect: fx.$1,
                      hasShadow: fx.$1 == 'shadow',
                      hasGlow: fx.$1 == 'neon',
                      extrude3d: fx.$1 == 'extrude3d',
                      effectColor: fx.$1 != activeFx && fx.$4 ? fx.$5 : l.effectColor,
                    ),
                  );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 72,
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: sel ? AppColors.primaryGradient : null,
                    color: sel ? null : AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: sel
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        fx.$3,
                        size: 18,
                        color: sel ? Colors.white : AppColors.primaryViolet,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        fx.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                          color: sel ? Colors.white : AppColors.textPrimary(_isDark),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        // Dedicated Effect / Neon Color Customizer Row!
        if (supportsColor) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                GestureDetector(
                  onTap: () {
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.transparent,
                      builder: (_) => ColorPickerSheet(
                        initialColor: Color(layer.effectColor),
                        onColorSelected: (c) => notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(effectColor: c.toArgbInt()),
                          commit: false,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    margin: const EdgeInsetsDirectional.only(end: 7),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(_isDark),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: AppColors.primaryViolet),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: Color(layer.effectColor),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          activeFx == 'neon'
                              ? (s.isAr ? 'لون النيون' : 'Neon Color')
                              : (s.isAr ? 'لون التأثير' : 'Effect Color'),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryViolet,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ...neonPalette.map((c) {
                  final isSel = layer.effectColor == c.toArgbInt();
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(effectColor: c.toArgbInt()),
                        );
                      },
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSel
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(_isDark),
                            width: isSel ? 2.6 : 1.2,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],

        // Intensity Slider (for any active effect) + Stroke & Curve controls
        if (activeFx != 'none')
          Row(
            children: [
              Text(
                s.isAr
                    ? 'شدة التأثير ${(layer.effectIntensity * 100).round()}%'
                    : 'Intensity ${(layer.effectIntensity * 100).round()}%',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted(_isDark),
                ),
              ),
              Expanded(
                child: Slider(
                  value: layer.effectIntensity.clamp(0.1, 1.0),
                  min: 0.1,
                  max: 1.0,
                  onChangeStart: (_) => notifier.beginTransientEdit(),
                  onChanged: (v) => notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(effectIntensity: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) =>
                      notifier.commitTransientEdit('Text Effect Intensity'),
                ),
              ),
            ],
          ),

        // Stroke toggle + Curved Text slider row
        Row(
          children: [
            _toggleIconBtn(
                Icons.border_color_rounded, s.stroke, layer.strokeWidth > 0, () {
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(
                  strokeColor: l.strokeWidth > 0 ? null : 0xFF1A1625,
                  clearStroke: l.strokeWidth > 0,
                  strokeWidth: l.strokeWidth > 0 ? 0.0 : 3.0,
                ),
              );
            }),
            if (layer.strokeWidth > 0) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    builder: (_) => ColorPickerSheet(
                      initialColor: Color(layer.strokeColor ?? 0xFF1A1625),
                      onColorSelected: (c) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(strokeColor: c.toArgbInt()),
                        commit: false,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: Color(layer.strokeColor ?? 0xFF1A1625),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.borderSubtle(_isDark),
                      width: 2,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Slider(
                  value: layer.strokeWidth.clamp(0.5, 12.0),
                  min: 0.5,
                  max: 12.0,
                  onChanged: (v) => notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(strokeWidth: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) => notifier.commitTransientEdit('Text Stroke'),
                ),
              ),
            ] else ...[
              const SizedBox(width: 10),
              Text(
                s.isAr ? 'تقويس' : 'Curve',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(_isDark)),
              ),
              Expanded(
                child: Slider(
                  value: layer.curveAmount.clamp(-1.0, 1.0),
                  min: -1.0,
                  max: 1.0,
                  onChangeStart: (_) => notifier.beginTransientEdit(),
                  onChanged: (v) => notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(curveAmount: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) => notifier.commitTransientEdit('Curve Text'),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // 3. IMAGE SELECTED -> IMAGE PROPERTIES ONLY + COMMON ELEMENT
  // ===========================================================================
  Widget _buildImageProperties(
    BuildContext context,
    AppStrings s,
    EditorLayer layer,
  ) {
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _headerRow(
          icon: Icons.image_outlined,
          title: s.isAr ? 'خصائص الصورة' : 'Image',
          extraAction: _pillAction(
            Icons.photo_library_outlined,
            s.isAr ? 'استبدال' : 'Replace',
            () => _replaceImage(layer),
          ),
          tabs: [
            (s.isAr ? 'قص وتدوير' : 'Crop', 0),
            (s.isAr ? 'تعديل' : 'Adjust', 1),
            (s.isAr ? 'إطار ومظهر' : 'Style', 2),
            (s.isAr ? 'تحريك' : 'Nudge', 3),
            (s.isAr ? 'العنصر' : 'Element', 4),
          ],
        ),
        const SizedBox(height: 8),

        if (_subTab == 0)
          _buildImageCropRotateTab(notifier, layer, s)
        else if (_subTab == 1)
          _buildImageAdjustTab(notifier, layer, s)
        else if (_subTab == 2)
          _buildImageStyleTab(context, notifier, layer, s)
        else if (_subTab == 3)
          const NudgePanel()
        else
          _buildCommonElementTab(notifier, layer, s),
      ],
    );
  }

  Widget _buildImageCropRotateTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final deg = ((layer.rotation * 180 / math.pi) % 360).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              '${s.isAr ? 'تدوير' : 'Rotate'} $deg°',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.secondaryTeal,
              ),
            ),
            Expanded(
              child: Slider(
                value: layer.rotation.clamp(-math.pi, math.pi),
                min: -math.pi,
                max: math.pi,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(rotation: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Rotate Image'),
              ),
            ),
            _toggleIconBtn(Icons.rotate_right_rounded, '90°', false, () {
              notifier.updateLayer(
                layer.id,
                (l) => l.copyWith(rotation: l.rotation + math.pi / 2),
              );
            }),
          ],
        ),
        const InnerCropPanel(),
      ],
    );
  }

  Widget _buildImageAdjustTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final controls = [
      (
        s.brightness,
        Icons.wb_sunny_outlined,
        -1.0,
        1.0,
        layer.imageBrightness,
        (double v) => notifier.updateLayer(
            layer.id, (l) => l.copyWith(imageBrightness: v),
            commit: false),
      ),
      (
        s.contrast,
        Icons.contrast_rounded,
        -1.0,
        1.0,
        layer.imageContrast,
        (double v) => notifier.updateLayer(
            layer.id, (l) => l.copyWith(imageContrast: v),
            commit: false),
      ),
      (
        s.saturation,
        Icons.palette_outlined,
        -1.0,
        1.0,
        layer.imageSaturation,
        (double v) => notifier.updateLayer(
            layer.id, (l) => l.copyWith(imageSaturation: v),
            commit: false),
      ),
      (
        s.sharpness,
        Icons.details_rounded,
        0.0,
        1.0,
        layer.imageSharpness,
        (double v) => notifier.updateLayer(
            layer.id, (l) => l.copyWith(imageSharpness: v),
            commit: false),
      ),
      (
        s.blur,
        Icons.blur_on_rounded,
        0.0,
        1.0,
        layer.imageBlur,
        (double v) => notifier.updateLayer(
            layer.id, (l) => l.copyWith(imageBlur: v),
            commit: false),
      ),
    ];

    final active = controls[_imgAdjIdx.clamp(0, controls.length - 1)];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              '${active.$1}: ${(active.$5 * 100).round()}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.secondaryTeal,
              ),
            ),
            Expanded(
              child: Slider(
                value: active.$5.clamp(active.$3, active.$4),
                min: active.$3,
                max: active.$4,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: active.$6,
                onChangeEnd: (_) => notifier.commitTransientEdit('Image ${active.$1}'),
              ),
            ),
            TextButton(
              onPressed: () {
                notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(
                    imageBrightness: 0,
                    imageContrast: 0,
                    imageSaturation: 0,
                    imageSharpness: 0,
                    imageBlur: 0,
                  ),
                );
              },
              child: Text(s.reset, style: const TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
        SizedBox(
          height: 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: controls.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final c = controls[idx];
              final sel = idx == _imgAdjIdx;
              final modified = c.$5.abs() > 0.01;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _imgAdjIdx = idx);
                },
                child: Container(
                  width: 68,
                  decoration: BoxDecoration(
                    gradient: sel ? AppColors.primaryGradient : null,
                    color: sel ? null : AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: modified && !sel
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        c.$2,
                        size: 17,
                        color: sel ? Colors.white : AppColors.textPrimary(_isDark),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        c.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: sel ? Colors.white : AppColors.textPrimary(_isDark),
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

  Widget _buildImageStyleTab(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Opacity & Corner Radius
        Row(
          children: [
            Text('${s.opacity} ${(layer.opacity * 100).round()}%',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(_isDark))),
            Expanded(
              child: Slider(
                value: layer.opacity.clamp(0.05, 1.0),
                min: 0.05,
                max: 1.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(opacity: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Image Opacity'),
              ),
            ),
            Text(s.cornerRadius,
                style: TextStyle(fontSize: 11, color: AppColors.textMuted(_isDark))),
            Expanded(
              child: Slider(
                value: layer.cornerRadius.clamp(0.0, 80.0),
                min: 0.0,
                max: 80.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(cornerRadius: v, imageMask: ImageMaskShape.rect),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Image Radius'),
              ),
            ),
          ],
        ),
        // Frame Border + Width + Shadow
        Row(
          children: [
            _toggleIconBtn(
              Icons.border_outer_rounded,
              s.isAr ? 'إطار' : 'Border',
              layer.strokeWidth > 0,
              () {
                notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(
                    strokeColor: l.strokeWidth > 0 ? null : 0xFF7C5CFF,
                    clearStroke: l.strokeWidth > 0,
                    strokeWidth: l.strokeWidth > 0 ? 0.0 : 4.0,
                  ),
                );
              },
            ),
            if (layer.strokeWidth > 0) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    builder: (_) => ColorPickerSheet(
                      initialColor: Color(layer.strokeColor ?? 0xFF7C5CFF),
                      onColorSelected: (c) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(strokeColor: c.toArgbInt()),
                        commit: false,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: Color(layer.strokeColor ?? 0xFF7C5CFF),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
              Expanded(
                child: Slider(
                  value: layer.strokeWidth.clamp(1.0, 18.0),
                  min: 1.0,
                  max: 18.0,
                  onChanged: (v) => notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(strokeWidth: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) => notifier.commitTransientEdit('Border Width'),
                ),
              ),
            ] else
              const Spacer(),
            const SizedBox(width: 6),
            _toggleIconBtn(Icons.layers_rounded, s.shadow, layer.hasShadow, () {
              notifier.updateLayer(layer.id, (l) => l.copyWith(hasShadow: !l.hasShadow));
            }),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // 4. SHAPE SELECTED -> FILL/GRADIENT, STROKE, PRO EFFECTS, NUDGE, ELEMENT
  // ===========================================================================
  Widget _buildShapeProperties(
    BuildContext context,
    AppStrings s,
    EditorLayer layer,
  ) {
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _headerRow(
          icon: Icons.category_outlined,
          title: s.isAr ? 'خصائص الشكل' : 'Shape',
          tabs: [
            (s.isAr ? 'التعبئة والتدرج' : 'Fill', 0),
            (s.isAr ? 'الحدود والزوايا' : 'Stroke & Radius', 1),
            (s.isAr ? 'تأثيرات' : 'Effects', 2),
            (s.isAr ? 'تحريك' : 'Nudge', 3),
            (s.isAr ? 'العنصر' : 'Element', 4),
          ],
        ),
        const SizedBox(height: 8),

        if (_subTab == 0)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _pillAction(
                    Icons.palette_outlined,
                    s.isAr ? 'لون / تدرج مخصص' : 'Custom Fill / Gradient',
                    () {
                      showModalBottomSheet(
                        context: context,
                        backgroundColor: Colors.transparent,
                        builder: (_) => ColorPickerSheet(
                          initialColor: Color(layer.color),
                          allowGradient: true,
                          onColorSelected: (c) => notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(
                              color: c.toArgbInt(),
                              clearGradient: true,
                            ),
                            commit: false,
                          ),
                          onGradientSelected: (colors) => notifier.updateLayer(
                            layer.id,
                            (l) => l.copyWith(
                              gradientColors:
                                  colors.map((c) => c.toArgbInt()).toList(),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  _toggleIconBtn(
                    Icons.flip_rounded,
                    s.isAr ? 'قلب أفقي' : 'Flip H',
                    layer.imageFlipH,
                    () => notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(imageFlipH: !l.imageFlipH),
                    ),
                  ),
                  const SizedBox(width: 5),
                  _toggleIconBtn(
                    Icons.flip_camera_android_rounded,
                    s.isAr ? 'قلب رأسي' : 'Flip V',
                    layer.imageFlipV,
                    () => notifier.updateLayer(
                      layer.id,
                      (l) => l.copyWith(imageFlipV: !l.imageFlipV),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _quickColorAndGradientStrip(
                selectedColor: layer.gradientColors == null ? layer.color : null,
                onColor: (c) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(color: c.toArgbInt(), clearGradient: true),
                ),
                onGradient: (g) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(
                    gradientColors: g.map((c) => c.toArgbInt()).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    '${s.opacity} ${(layer.opacity * 100).round()}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted(_isDark),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: layer.opacity.clamp(0.05, 1.0),
                      min: 0.05,
                      max: 1.0,
                      onChangeStart: (_) => notifier.beginTransientEdit(),
                      onChanged: (v) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(opacity: v),
                        commit: false,
                      ),
                      onChangeEnd: (_) =>
                          notifier.commitTransientEdit('Shape Opacity'),
                    ),
                  ),
                ],
              ),
            ],
          )
        else if (_subTab == 1)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _toggleIconBtn(
                    Icons.border_outer_rounded,
                    s.stroke,
                    layer.strokeWidth > 0,
                    () {
                      notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(
                          strokeColor: l.strokeWidth > 0 ? null : 0xFF12121F,
                          clearStroke: l.strokeWidth > 0,
                          strokeWidth: l.strokeWidth > 0 ? 0.0 : 4.0,
                        ),
                      );
                    },
                  ),
                  if (layer.strokeWidth > 0) ...[
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          builder: (_) => ColorPickerSheet(
                            initialColor: Color(layer.strokeColor ?? 0xFF12121F),
                            onColorSelected: (c) => notifier.updateLayer(
                              layer.id,
                              (l) => l.copyWith(strokeColor: c.toArgbInt()),
                              commit: false,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Color(layer.strokeColor ?? 0xFF12121F),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: layer.strokeWidth.clamp(1.0, 18.0),
                        min: 1.0,
                        max: 18.0,
                        onChanged: (v) => notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(strokeWidth: v),
                          commit: false,
                        ),
                        onChangeEnd: (_) => notifier.commitTransientEdit('Shape Stroke'),
                      ),
                    ),
                  ],
                ],
              ),
              Row(
                children: [
                  Text(s.isAr ? 'نصف قطر الزوايا' : 'Corner Radius',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(_isDark))),
                  Expanded(
                    child: Slider(
                      value: layer.cornerRadius.clamp(0.0, 80.0),
                      min: 0.0,
                      max: 80.0,
                      onChangeStart: (_) => notifier.beginTransientEdit(),
                      onChanged: (v) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(cornerRadius: v),
                        commit: false,
                      ),
                      onChangeEnd: (_) => notifier.commitTransientEdit('Corner Radius'),
                    ),
                  ),
                ],
              ),
            ],
          )
        else if (_subTab == 2)
          _buildElementEffectsTab(
            context,
            notifier,
            layer,
            s,
            isSticker: false,
          )
        else if (_subTab == 3)
          const NudgePanel()
        else
          _buildCommonElementTab(notifier, layer, s),
      ],
    );
  }

  // ===========================================================================
  // 5. STICKER SELECTED -> COLOR/GRADIENT, PRO EFFECTS, NUDGE, ELEMENT
  // ===========================================================================
  Widget _buildStickerProperties(
    BuildContext context,
    AppStrings s,
    EditorLayer layer,
  ) {
    final notifier = ref.read(editorProvider.notifier);
    final isOriginalColor =
        layer.gradientColors == null && layer.color == 0xFFFFFFFF;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _headerRow(
          icon: Icons.emoji_emotions_outlined,
          title: s.isAr ? 'خصائص الملصق' : 'Sticker',
          tabs: [
            (s.isAr ? 'اللون والمظهر' : 'Color & Style', 0),
            (s.isAr ? 'تأثيرات' : 'Effects', 1),
            (s.isAr ? 'تحريك' : 'Nudge', 2),
            (s.isAr ? 'العنصر' : 'Element', 3),
          ],
        ),
        const SizedBox(height: 8),
        if (_subTab == 0)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _toggleIconBtn(
                      Icons.restore_rounded,
                      s.isAr ? 'اللون الأصلي' : 'Original',
                      isOriginalColor,
                      () => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(
                          color: 0xFFFFFFFF,
                          clearGradient: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _pillAction(
                      Icons.palette_outlined,
                      s.isAr ? 'لون / تدرج' : 'Color / Gradient',
                      () {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          builder: (_) => ColorPickerSheet(
                            initialColor: Color(
                              isOriginalColor ? 0xFF7C3AED : layer.color,
                            ),
                            allowGradient: true,
                            onColorSelected: (c) => notifier.updateLayer(
                              layer.id,
                              (l) => l.copyWith(
                                color: c.toArgbInt(),
                                clearGradient: true,
                              ),
                              commit: false,
                            ),
                            onGradientSelected: (colors) => notifier.updateLayer(
                              layer.id,
                              (l) => l.copyWith(
                                gradientColors:
                                    colors.map((c) => c.toArgbInt()).toList(),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                    _toggleIconBtn(
                      Icons.circle_outlined,
                      s.isAr ? 'خلفية شارة' : 'Badge',
                      layer.backgroundColor != null,
                      () => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(
                          backgroundColor:
                              l.backgroundColor != null ? null : 0xFFF3E8FF,
                          clearBackground: l.backgroundColor != null,
                        ),
                      ),
                    ),
                    if (layer.backgroundColor != null) ...[
                      const SizedBox(width: 5),
                      GestureDetector(
                        onTap: () {
                          showModalBottomSheet(
                            context: context,
                            backgroundColor: Colors.transparent,
                            builder: (_) => ColorPickerSheet(
                              initialColor: Color(layer.backgroundColor!),
                              onColorSelected: (c) => notifier.updateLayer(
                                layer.id,
                                (l) => l.copyWith(backgroundColor: c.toArgbInt()),
                                commit: false,
                              ),
                            ),
                          );
                        },
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: Color(layer.backgroundColor!),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.primaryViolet,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    _toggleIconBtn(
                      Icons.flip_rounded,
                      s.isAr ? 'قلب أفقي' : 'Flip H',
                      layer.imageFlipH,
                      () => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(imageFlipH: !l.imageFlipH),
                      ),
                    ),
                    const SizedBox(width: 5),
                    _toggleIconBtn(
                      Icons.flip_camera_android_rounded,
                      s.isAr ? 'قلب رأسي' : 'Flip V',
                      layer.imageFlipV,
                      () => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(imageFlipV: !l.imageFlipV),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _quickColorAndGradientStrip(
                selectedColor: isOriginalColor ? null : layer.color,
                onColor: (c) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(color: c.toArgbInt(), clearGradient: true),
                ),
                onGradient: (g) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(
                    gradientColors: g.map((c) => c.toArgbInt()).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    '${s.opacity} ${(layer.opacity * 100).round()}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textMuted(_isDark),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: layer.opacity.clamp(0.1, 1.0),
                      min: 0.1,
                      max: 1.0,
                      onChangeStart: (_) => notifier.beginTransientEdit(),
                      onChanged: (v) => notifier.updateLayer(
                        layer.id,
                        (l) => l.copyWith(opacity: v),
                        commit: false,
                      ),
                      onChangeEnd: (_) =>
                          notifier.commitTransientEdit('Sticker Opacity'),
                    ),
                  ),
                ],
              ),
            ],
          )
        else if (_subTab == 1)
          _buildElementEffectsTab(
            context,
            notifier,
            layer,
            s,
            isSticker: true,
          )
        else if (_subTab == 2)
          const NudgePanel()
        else
          _buildCommonElementTab(notifier, layer, s),
      ],
    );
  }

  /// Pro Visual Effects Tab shared by Shapes AND Stickers:
  /// Neon (customizable color!), Die-Cut Sticker Outline / Double Border,
  /// Drop Shadow, Soft Lift, 3D Block, Echo, Glitch, Hollow + Intensity & Blur!
  Widget _buildElementEffectsTab(
    BuildContext context,
    EditorNotifier notifier,
    EditorLayer layer,
    AppStrings s, {
    required bool isSticker,
  }) {
    final activeFx = layer.textEffect != 'none'
        ? layer.textEffect
        : layer.hasGlow
            ? 'neon'
            : layer.extrude3d
                ? 'extrude3d'
                : layer.hasShadow
                    ? 'shadow'
                    : 'none';

    final effects = <(String, String, IconData, bool, int)>[
      ('none', s.isAr ? 'بدون' : 'None', Icons.block_rounded, false, 0xFF000000),
      ('neon', s.isAr ? 'نيون' : 'Neon', Icons.bolt_rounded, true, 0xFFFF2EE6),
      if (isSticker)
        (
          'stickerOutline',
          s.isAr ? 'إطار ملصق' : 'Outline',
          Icons.border_style_rounded,
          true,
          0xFFFFFFFF,
        )
      else ...[
        (
          'hollow',
          s.isAr ? 'مفرّغ' : 'Hollow',
          Icons.crop_square_rounded,
          false,
          0xFF7C3AED,
        ),
        (
          'doubleOutline',
          s.isAr ? 'حدود مزدوجة' : 'Double',
          Icons.border_style_rounded,
          true,
          0xFF7C3AED,
        ),
      ],
      ('shadow', s.isAr ? 'ظل' : 'Shadow', Icons.layers_rounded, true, 0xFF1A1625),
      ('lift', s.isAr ? 'بروز ناعم' : 'Lift', Icons.blur_on_rounded, false, 0xFF000000),
      ('extrude3d', s.isAr ? '3D بارز' : '3D Block', Icons.view_in_ar_rounded, true, 0xFF4C1D95),
      ('echo', s.isAr ? 'صدى' : 'Echo', Icons.dynamic_feed_rounded, true, 0xFF7C3AED),
      ('glitch', s.isAr ? 'جليتش' : 'Glitch', Icons.broken_image_outlined, false, 0xFF00F0FF),
    ];

    final activeInfo = effects.firstWhere(
      (e) => e.$1 == activeFx,
      orElse: () => effects.first,
    );
    final supportsColor = activeInfo.$4;

    const fxPalette = <Color>[
      Color(0xFFFF2EE6),
      Color(0xFF00F0FF),
      Color(0xFF7C3AED),
      Color(0xFF39FF14),
      Color(0xFFFFD60A),
      Color(0xFFFF5400),
      Color(0xFFFF0054),
      Color(0xFF3B82F6),
      Color(0xFFFFFFFF),
      Color(0xFF1A1625),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: effects.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (_, idx) {
              final fx = effects[idx];
              final sel = activeFx == fx.$1;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(
                      textEffect: fx.$1,
                      hasShadow: fx.$1 == 'shadow',
                      hasGlow: fx.$1 == 'neon',
                      extrude3d: fx.$1 == 'extrude3d',
                      effectColor:
                          fx.$1 != activeFx && fx.$4 ? fx.$5 : l.effectColor,
                    ),
                  );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 72,
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: sel ? AppColors.primaryGradient : null,
                    color: sel ? null : AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: sel
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        fx.$3,
                        size: 18,
                        color: sel ? Colors.white : AppColors.primaryViolet,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        fx.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                          color: sel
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
        if (supportsColor) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                GestureDetector(
                  onTap: () {
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.transparent,
                      builder: (_) => ColorPickerSheet(
                        initialColor: Color(layer.effectColor),
                        onColorSelected: (c) => notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(effectColor: c.toArgbInt()),
                          commit: false,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    margin: const EdgeInsetsDirectional.only(end: 7),
                    decoration: BoxDecoration(
                      color: AppColors.chipFill(_isDark),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: AppColors.primaryViolet),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: Color(layer.effectColor),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          activeFx == 'neon'
                              ? (s.isAr ? 'لون النيون' : 'Neon Color')
                              : (s.isAr ? 'لون التأثير' : 'Effect Color'),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryViolet,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ...fxPalette.map((c) {
                  final isSel = layer.effectColor == c.toArgbInt();
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        notifier.updateLayer(
                          layer.id,
                          (l) => l.copyWith(effectColor: c.toArgbInt()),
                        );
                      },
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSel
                                ? AppColors.primaryViolet
                                : AppColors.borderSubtle(_isDark),
                            width: isSel ? 2.6 : 1.2,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
        if (activeFx != 'none')
          Row(
            children: [
              Text(
                s.isAr
                    ? 'شدة التأثير ${(layer.effectIntensity * 100).round()}%'
                    : 'Intensity ${(layer.effectIntensity * 100).round()}%',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted(_isDark),
                ),
              ),
              Expanded(
                child: Slider(
                  value: layer.effectIntensity.clamp(0.1, 1.0),
                  min: 0.1,
                  max: 1.0,
                  onChangeStart: (_) => notifier.beginTransientEdit(),
                  onChanged: (v) => notifier.updateLayer(
                    layer.id,
                    (l) => l.copyWith(effectIntensity: v),
                    commit: false,
                  ),
                  onChangeEnd: (_) =>
                      notifier.commitTransientEdit('Effect Intensity'),
                ),
              ),
            ],
          ),
        Row(
          children: [
            Text(
              '${s.blur} ${(layer.imageBlur * 100).round()}%',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted(_isDark),
              ),
            ),
            Expanded(
              child: Slider(
                value: layer.imageBlur.clamp(0.0, 1.0),
                min: 0.0,
                max: 1.0,
                onChangeStart: (_) => notifier.beginTransientEdit(),
                onChanged: (v) => notifier.updateLayer(
                  layer.id,
                  (l) => l.copyWith(imageBlur: v),
                  commit: false,
                ),
                onChangeEnd: (_) => notifier.commitTransientEdit('Element Blur'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // COMMON ELEMENT TAB (Shared across ANY selected element!)
  // Layer ordering, Lock, Hide, Duplicate, Delete, Align, Group
  // ===========================================================================
  Widget _buildCommonElementTab(
      EditorNotifier notifier, EditorLayer layer, AppStrings s) {
    final layers = ref.watch(editorProvider.select((e) => e.layers));
    final layerIdx = layers.indexWhere((l) => l.id == layer.id);
    final total = layers.length;
    final canMoveUp = layerIdx >= 0 && layerIdx < total - 1;
    final canMoveDown = layerIdx > 0;

    final alignItems = [
      (Icons.align_horizontal_left_rounded, s.isAr ? 'يسار' : 'Left', LayerAlignment.left),
      (Icons.align_horizontal_center_rounded, s.isAr ? 'وسط أفقي' : 'Center X', LayerAlignment.centerH),
      (Icons.align_horizontal_right_rounded, s.isAr ? 'يمين' : 'Right', LayerAlignment.right),
      (Icons.align_vertical_top_rounded, s.isAr ? 'أعلى' : 'Top', LayerAlignment.top),
      (Icons.align_vertical_center_rounded, s.isAr ? 'وسط رأسي' : 'Center Y', LayerAlignment.centerV),
      (Icons.align_vertical_bottom_rounded, s.isAr ? 'أسفل' : 'Bottom', LayerAlignment.bottom),
      (Icons.fit_screen_rounded, s.isAr ? 'ملء' : 'Fit', LayerAlignment.fitCanvas),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Live Z-Order badge when multiple layers exist
        if (total > 1 && layerIdx >= 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Text(
                  s.isAr
                      ? 'ترتيب الطبقة: ${layerIdx + 1} من $total'
                      : 'Layer Order: ${layerIdx + 1} of $total',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryViolet,
                  ),
                ),
              ],
            ),
          ),
        // Row 1: Layer Z-Order + Lock + Hide + Group + Duplicate + Delete
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Opacity(
                opacity: canMoveUp ? 1.0 : 0.38,
                child: _toggleIconBtn(Icons.flip_to_front_rounded,
                    s.isAr ? 'للمقدمة' : 'Front', false, () {
                  if (canMoveUp) notifier.bringLayerToFront(layer.id);
                }),
              ),
              const SizedBox(width: 5),
              Opacity(
                opacity: canMoveUp ? 1.0 : 0.38,
                child: _toggleIconBtn(Icons.arrow_upward_rounded,
                    s.isAr ? 'أمام' : 'Up', false, () {
                  if (canMoveUp) notifier.moveLayerForward(layer.id);
                }),
              ),
              const SizedBox(width: 5),
              Opacity(
                opacity: canMoveDown ? 1.0 : 0.38,
                child: _toggleIconBtn(Icons.arrow_downward_rounded,
                    s.isAr ? 'خلف' : 'Down', false, () {
                  if (canMoveDown) notifier.moveLayerBackward(layer.id);
                }),
              ),
              const SizedBox(width: 5),
              Opacity(
                opacity: canMoveDown ? 1.0 : 0.38,
                child: _toggleIconBtn(Icons.flip_to_back_rounded,
                    s.isAr ? 'للخلفية' : 'Back', false, () {
                  if (canMoveDown) notifier.sendLayerToBack(layer.id);
                }),
              ),
              const SizedBox(width: 8),
              _toggleIconBtn(
                layer.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                s.isAr ? 'قفل' : 'Lock',
                layer.locked,
                () => notifier.updateLayer(
                    layer.id, (l) => l.copyWith(locked: !l.locked)),
              ),
              const SizedBox(width: 5),
              _toggleIconBtn(
                Icons.visibility_off_outlined,
                s.isAr ? 'إخفاء' : 'Hide',
                false,
                () {
                  notifier.updateLayer(layer.id, (l) => l.copyWith(visible: false));
                  notifier.selectLayer(null);
                },
              ),
              const SizedBox(width: 5),
              _toggleIconBtn(
                Icons.group_work_outlined,
                layer.groupId != null
                    ? (s.isAr ? 'فك تجميع' : 'Ungroup')
                    : s.groupSelected,
                layer.groupId != null,
                () => notifier.toggleGroupLayer(layer.id),
              ),
              const SizedBox(width: 5),
              _toggleIconBtn(Icons.content_copy_rounded, s.duplicate, false,
                  () => notifier.duplicateLayer(layer.id)),
              const SizedBox(width: 5),
              _toggleIconBtn(
                Icons.delete_outline_rounded,
                s.delete,
                false,
                () => notifier.deleteLayer(layer.id),
                color: AppColors.danger,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Row 2: Quick Alignment
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: alignItems.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, idx) {
              final a = alignItems[idx];
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  notifier.alignLayer(layer.id, a.$3);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(_isDark),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderSubtle(_isDark)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(a.$1, size: 15, color: AppColors.primaryViolet),
                      const SizedBox(width: 5),
                      Text(
                        a.$2,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary(_isDark),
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

  // ===========================================================================
  // SHARED MICRO-COMPONENTS
  // ===========================================================================
  Widget _headerRow({
    required IconData icon,
    required String title,
    required List<(String, int)> tabs,
    Widget? extraAction,
  }) {
    // When controlled by the bottom contextual dock, do NOT repeat the tabs!
    // Show ONLY the active tab label + optional quick action (e.g. Edit / Replace).
    final activeMatches = tabs.where((t) => t.$2 == _subTab);
    final activeLabel =
        activeMatches.isNotEmpty ? activeMatches.first.$1 : title;
    final hideDuplicateTabs = widget.controlledSubTab != null;

    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.primaryViolet),
        const SizedBox(width: 6),
        Text(
          hideDuplicateTabs ? '$title • $activeLabel' : title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary(_isDark),
          ),
        ),
        if (hideDuplicateTabs) const Spacer(),
        if (extraAction != null) ...[
          const SizedBox(width: 8),
          extraAction,
        ],
        if (!hideDuplicateTabs) ...[
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: tabs
                    .map((t) => Padding(
                          padding: const EdgeInsetsDirectional.only(start: 4),
                          child: _smallTabChip(
                            t.$1,
                            _subTab == t.$2,
                            () => _selectSubTab(t.$2),
                          ),
                        ))
                    .toList(),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _smallTabChip(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(_isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? Colors.white : AppColors.textPrimary(_isDark),
          ),
        ),
      ),
    );
  }

  Widget _pillAction(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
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
            Icon(icon, size: 13.5, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggleIconBtn(
    IconData icon,
    String label,
    bool active,
    VoidCallback onTap, {
    Color? color,
  }) {
    final fg = color ?? AppColors.textPrimary(_isDark);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: label.isEmpty ? 9 : 10,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: _isDark ? 0.35 : 0.14)
              : AppColors.chipFill(_isDark),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(_isDark),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? AppColors.primaryViolet : fg),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active ? AppColors.primaryViolet : fg,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _quickColorAndGradientStrip({
    required int? selectedColor,
    required ValueChanged<Color> onColor,
    required ValueChanged<List<Color>> onGradient,
  }) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          ...ColorPickerSheet.palette.map((c) {
            final sel = selectedColor == c.toArgbInt();
            return Padding(
              padding: const EdgeInsets.only(right: 7),
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onColor(c);
                },
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: sel
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(_isDark),
                      width: sel ? 2.5 : 1.2,
                    ),
                  ),
                ),
              ),
            );
          }),
          ...ColorPickerSheet.gradients.map((grad) {
            return Padding(
              padding: const EdgeInsets.only(right: 7),
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onGradient(grad);
                },
                child: Container(
                  width: 40,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: grad),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderSubtle(_isDark)),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
