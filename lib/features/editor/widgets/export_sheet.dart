import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../../projects/models/project_model.dart';
import '../../projects/services/project_share_service.dart';
import '../models/background_state.dart';
import '../providers/editor_provider.dart';
import '../services/export_service.dart';

enum ExportPageScope { current, all, custom }

class ExportSheet extends ConsumerStatefulWidget {
  final GlobalKey exportBoundaryKey;
  const ExportSheet({super.key, required this.exportBoundaryKey});

  @override
  ConsumerState<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<ExportSheet> {
  ExportFormat _format = ExportFormat.png;
  int _quality = 100; // Default: 100% Ultra Print Quality!
  int _scale = 4; // Default: Ultra 4K Print Quality (300+ DPI)!
  bool _transparent = false;
  ExportPageScope _pageScope = ExportPageScope.current;
  final Set<int> _selectedPages = <int>{};
  final TextEditingController _customRangeCtrl = TextEditingController();
  bool _busy = false;
  String? _progressLabel;
  bool _success = false;
  List<File> _savedFiles = const [];
  int _exportedPageCount = 1;
  String? _error;

  @override
  void initState() {
    super.initState();
    final st = ref.read(editorProvider);
    _selectedPages.add(st.currentPageIndex);
    _customRangeCtrl.text = '${st.currentPageIndex + 1}';
  }

  @override
  void dispose() {
    _customRangeCtrl.dispose();
    super.dispose();
  }

  /// Parses strings like "1, 3, 5-7" (1-based) into sorted 0-based page indices.
  Set<int> _parsePageRangeInput(String raw, int totalPages) {
    final out = <int>{};
    // Support both English & Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩) and Arabic comma (،)
    const arDigits = '٠١٢٣٤٥٦٧٨٩';
    final normalized = raw.replaceAll('،', ',').split('').map((ch) {
      final idx = arDigits.indexOf(ch);
      return idx >= 0 ? '$idx' : ch;
    }).join();

    for (final part in normalized.split(',')) {
      final p = part.trim();
      if (p.isEmpty) continue;
      if (p.contains('-')) {
        final bounds = p.split('-');
        if (bounds.length == 2) {
          final a = int.tryParse(bounds[0].trim());
          final b = int.tryParse(bounds[1].trim());
          if (a != null && b != null) {
            final start = (a < b ? a : b).clamp(1, totalPages);
            final end = (a < b ? b : a).clamp(1, totalPages);
            for (int n = start; n <= end; n++) {
              out.add(n - 1);
            }
          }
        }
      } else {
        final n = int.tryParse(p);
        if (n != null && n >= 1 && n <= totalPages) {
          out.add(n - 1);
        }
      }
    }
    return out;
  }

  void _syncTextFromSelectedPages() {
    final sorted = _selectedPages.toList()..sort();
    _customRangeCtrl.text = sorted.map((i) => '${i + 1}').join(', ');
  }

  List<int> _resolveTargetPageIndices(int currentPageIndex, int pageCount) {
    if (pageCount <= 1) return [0];
    switch (_pageScope) {
      case ExportPageScope.current:
        return [currentPageIndex.clamp(0, pageCount - 1)];
      case ExportPageScope.all:
        return List<int>.generate(pageCount, (i) => i);
      case ExportPageScope.custom:
        final parsed = _customRangeCtrl.text.trim().isNotEmpty
            ? _parsePageRangeInput(_customRangeCtrl.text, pageCount)
            : _selectedPages;
        final valid = parsed.where((i) => i >= 0 && i < pageCount).toList()
          ..sort();
        return valid;
    }
  }

  Future<void> _export({required bool share}) async {
    final s = AppStrings.of(context);
    final notifier = ref.read(editorProvider.notifier);
    final initialState = ref.read(editorProvider);
    final prevPageIndex = initialState.currentPageIndex;

    final targetIndices = _resolveTargetPageIndices(
      prevPageIndex,
      initialState.pageCount,
    );
    if (targetIndices.isEmpty) {
      setState(() {
        _error = s.isAr
            ? 'اختر صفحة واحدة على الأقل (مثلاً: 1 أو 1, 3 أو 1-4)'
            : 'Please select at least one valid page number (e.g. 1 or 1, 3).';
      });
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _progressLabel = null;
    });

    try {
      notifier.selectLayer(null);
      notifier.exitInnerCrop();

      final options = ExportOptions(
        format: _format,
        quality: _quality,
        scaleMultiplier: _scale,
        transparentBackground: _transparent,
      );

      final projectName = initialState.projectName;
      final exportedFiles = <File>[];

      if (_format == ExportFormat.pdf) {
        // Print-Ready PDF containing the exact selected page(s)!
        final pagePngs = <Uint8List>[];
        for (int step = 0; step < targetIndices.length; step++) {
          final pageIdx = targetIndices[step];
          if (mounted && targetIndices.length > 1) {
            setState(() {
              _progressLabel = '${step + 1} / ${targetIndices.length}';
            });
          }
          if (ref.read(editorProvider).currentPageIndex != pageIdx) {
            notifier.switchToPage(pageIdx);
            notifier.selectLayer(null);
            await Future<void>.delayed(const Duration(milliseconds: 140));
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          final pageState = ref.read(editorProvider);
          final png = await ExportService.captureCleanPng(
            boundaryKey: widget.exportBoundaryKey,
            options: options,
            designWidth: pageState.canvasWidth,
            designHeight: pageState.canvasHeight,
          );
          if (png != null) pagePngs.add(png);
        }
        if (ref.read(editorProvider).currentPageIndex != prevPageIndex) {
          notifier.switchToPage(prevPageIndex);
        }
        if (pagePngs.isEmpty) {
          throw Exception('Could not render PDF pages');
        }
        final pdfBytes = await ExportService.buildPrintReadyPdf(
          pagePngList: pagePngs,
          designWidth: initialState.canvasWidth,
          designHeight: initialState.canvasHeight,
          title: projectName,
        );
        final saved = await ExportService.saveDesign(
          bytes: pdfBytes,
          options: options,
          projectName: projectName,
          saveToGallery: false,
        );
        if (saved != null) exportedFiles.add(saved);
      } else {
        // PNG / JPG export for 1 or multiple selected pages!
        for (int step = 0; step < targetIndices.length; step++) {
          final pageIdx = targetIndices[step];
          if (mounted && targetIndices.length > 1) {
            setState(() {
              _progressLabel = '${step + 1} / ${targetIndices.length}';
            });
          }
          if (ref.read(editorProvider).currentPageIndex != pageIdx) {
            notifier.switchToPage(pageIdx);
            notifier.selectLayer(null);
            await Future<void>.delayed(const Duration(milliseconds: 140));
          }
          final pageState = ref.read(editorProvider);
          final pagePrevBg = pageState.background;

          if (_transparent && _format == ExportFormat.png) {
            notifier.setBackground(
              pagePrevBg.copyWith(type: BackgroundType.transparent),
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 110));

          Uint8List? bytes;
          try {
            bytes = await ExportService.captureAndEncode(
              boundaryKey: widget.exportBoundaryKey,
              options: options,
              designWidth: pageState.canvasWidth,
              designHeight: pageState.canvasHeight,
            );
          } finally {
            if (_transparent && _format == ExportFormat.png) {
              notifier.setBackground(pagePrevBg);
            }
          }

          if (bytes == null) continue;
          final pageFileName = targetIndices.length == 1
              ? projectName
              : '$projectName (${pageIdx + 1})';
          final saved = await ExportService.saveDesign(
            bytes: bytes,
            options: options,
            projectName: pageFileName,
            saveToGallery: true,
          );
          if (saved != null) exportedFiles.add(saved);
        }

        if (ref.read(editorProvider).currentPageIndex != prevPageIndex) {
          notifier.switchToPage(prevPageIndex);
        }
      }

      if (exportedFiles.isEmpty) {
        throw Exception('Could not render canvas');
      }

      if (share) {
        await ExportService.shareFiles(exportedFiles, subject: projectName);
      }

      if (mounted) {
        setState(() {
          _busy = false;
          _progressLabel = null;
          _savedFiles = exportedFiles;
          _exportedPageCount = targetIndices.length;
          _success = true;
        });
      }
    } catch (e) {
      if (ref.read(editorProvider).currentPageIndex != prevPageIndex) {
        notifier.switchToPage(prevPageIndex);
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _progressLabel = null;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(editorProvider);
    final options = ExportOptions(
      format: _format,
      quality: _quality,
      scaleMultiplier: _scale,
      transparentBackground: _transparent,
    );
    final targetPx =
        options.resolveTargetPixels(state.canvasWidth, state.canvasHeight);
    final cmStr =
        CanvasPresets.formatCm(state.canvasWidth, state.canvasHeight, s.isAr);

    final tiers = [
      (1, s.isAr ? 'عادية' : 'Standard'),
      (2, s.isAr ? 'عالية' : 'High'),
      (4, s.isAr ? 'فائقة' : 'Ultra'),
    ];

    final selectedIndices = _resolveTargetPageIndices(
      state.currentPageIndex,
      state.pageCount,
    );
    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: kbBottom),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
        ),
        child: SingleChildScrollView(
          child: AnimatedSwitcher(
            duration: AppSpacing.normalAnim,
            child: _success
                ? _buildSuccessState(s)
                : Column(
                    key: const ValueKey('form'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 42,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.borderSubtle(isDark),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Text(
                            s.exportTitle,
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '${targetPx.width}×${targetPx.height} px • ${options.estimateSizeLabel(state.canvasWidth, state.canvasHeight)}',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                color: AppColors.primaryViolet,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        cmStr,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMuted(isDark),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Format selector (PNG / JPG / PDF)
                      Text(s.format,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 8),
                      Row(
                        children: ExportFormat.values.map((f) {
                          final active = _format == f;
                          final label = f.name.toUpperCase();
                          return Expanded(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _format = f;
                                    // Smart default: when switching to PDF on multi-page, default to All pages if still on current
                                    if (f == ExportFormat.pdf &&
                                        state.pageCount > 1 &&
                                        _pageScope == ExportPageScope.current) {
                                      _pageScope = ExportPageScope.all;
                                    }
                                  });
                                },
                                child: AnimatedContainer(
                                  duration: AppSpacing.fastAnim,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 11),
                                  decoration: BoxDecoration(
                                    gradient: active
                                        ? AppColors.primaryGradient
                                        : null,
                                    color: active
                                        ? null
                                        : AppColors.chipFill(isDark),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: active
                                          ? Colors.transparent
                                          : AppColors.borderSubtle(isDark),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      color: active
                                          ? Colors.white
                                          : AppColors.textPrimary(isDark),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),

                      // ===== PAGE SELECTION SCOPE (Current / All / Custom Page Numbers) =====
                      _buildPageScopeSection(
                        s: s,
                        isDark: isDark,
                        currentPageIndex: state.currentPageIndex,
                        pageCount: state.pageCount,
                        selectedCount: selectedIndices.length,
                      ),
                      const SizedBox(height: 14),

                      // Resolution Quality Tier (Default: Ultra Print 4K!)
                      Text(s.resolution,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 8),
                      Row(
                        children: tiers.map((tier) {
                          final active = _scale == tier.$1;
                          return Expanded(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 3),
                              child: GestureDetector(
                                onTap: () {
                                  setState(() => _scale = tier.$1);
                                },
                                child: AnimatedContainer(
                                  duration: AppSpacing.fastAnim,
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 10, horizontal: 4),
                                  decoration: BoxDecoration(
                                    color: active
                                        ? AppColors.primaryViolet.withValues(
                                            alpha: isDark ? 0.28 : 0.14)
                                        : AppColors.chipFill(isDark),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: active
                                          ? AppColors.primaryViolet
                                          : AppColors.borderSubtle(isDark),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    tier.$2,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: active
                                          ? AppColors.primaryViolet
                                          : AppColors.textPrimary(isDark),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),

                      // JPG Quality slider
                      if (_format == ExportFormat.jpg)
                        Row(
                          children: [
                            Text('${s.quality}: $_quality%',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: _quality.toDouble(),
                                min: 60,
                                max: 100,
                                onChanged: (v) =>
                                    setState(() => _quality = v.round()),
                              ),
                            ),
                          ],
                        ),

                      // Transparent background switch for PNG
                      if (_format == ExportFormat.png)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(s.transparent,
                              style: const TextStyle(fontSize: 13.5)),
                          value: _transparent,
                          onChanged: (v) => setState(() => _transparent = v),
                        ),

                      if (_error != null) ...[
                        const SizedBox(height: 6),
                        Text(_error!,
                            style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 12,
                                fontWeight: FontWeight.w700)),
                      ],
                      const SizedBox(height: 14),

                      Row(
                        children: [
                          Expanded(
                            child: GradientButton(
                              label: _busy && _progressLabel != null
                                  ? (s.isAr
                                      ? 'جاري الحفظ ($_progressLabel)...'
                                      : 'Saving ($_progressLabel)...')
                                  : _primaryButtonLabel(
                                      s,
                                      selectedIndices.length,
                                      state.pageCount,
                                    ),
                              icon: Icons.download_rounded,
                              loading: _busy,
                              fullWidth: true,
                              onTap: () => _export(share: false),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 50,
                            child: OutlinedButton.icon(
                              onPressed:
                                  _busy ? null : () => _export(share: true),
                              style: OutlinedButton.styleFrom(
                                shape: const StadiumBorder(),
                                side: const BorderSide(
                                    color: AppColors.secondaryTeal),
                              ),
                              icon: const Icon(Icons.share_rounded, size: 18),
                              label: Text(s.shareDesign),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      // Share Full Editable Project Bundle (.warda) at 100% Original Quality!
                      SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final proj =
                                      ProjectModel.fromEditorState(state);
                                  await ProjectShareService
                                      .exportAndShareProject(
                                    context,
                                    ref,
                                    proj,
                                  );
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primaryViolet,
                            side: BorderSide(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon:
                              const Icon(Icons.folder_zip_outlined, size: 18),
                          label: Text(
                            s.isAr
                                ? 'مشاركة ملف المشروع للتعديل بالجودة الأصلية (.warda)'
                                : 'Share Editable Full-Quality Project (.warda)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  String _primaryButtonLabel(AppStrings s, int selectedCount, int totalPages) {
    if (_format == ExportFormat.pdf) {
      if (totalPages > 1 && selectedCount > 0) {
        return s.isAr
            ? 'حفظ PDF ($selectedCount ${selectedCount == 1 ? 'صفحة' : 'صفحات'})'
            : 'Save PDF ($selectedCount ${selectedCount == 1 ? 'page' : 'pages'})';
      }
      return s.isAr ? 'حفظ PDF' : 'Save PDF';
    }
    if (totalPages > 1 && selectedCount > 1) {
      return s.isAr
          ? 'حفظ $selectedCount صفحات في المعرض'
          : 'Save $selectedCount Pages';
    }
    if (totalPages > 1 && selectedCount == 1) {
      final pageNum = _resolveTargetPageIndices(
                ref.read(editorProvider).currentPageIndex,
                totalPages,
              ).first +
              1;
      return s.isAr
          ? 'حفظ صفحة $pageNum في المعرض'
          : 'Save Page $pageNum';
    }
    return s.saveToGallery;
  }

  Widget _buildPageScopeSection({
    required AppStrings s,
    required bool isDark,
    required int currentPageIndex,
    required int pageCount,
    required int selectedCount,
  }) {
    final isAr = s.isAr;
    final currentNum = currentPageIndex + 1;

    // Single-page project: clean compact indicator pill
    if (pageCount <= 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
        ),
        child: Row(
          children: [
            const Icon(Icons.layers_outlined,
                size: 17, color: AppColors.primaryViolet),
            const SizedBox(width: 8),
            Text(
              isAr
                  ? 'نطاق الحفظ: الصفحة الحالية (1 من 1)'
                  : 'Pages to export: Current page (1 of 1)',
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      );
    }

    // Multi-page project: clear 3-way selector (Current / All / Custom Page Numbers)
    final options = [
      (
        ExportPageScope.current,
        isAr ? 'الحالية ($currentNum)' : 'Current ($currentNum)',
        Icons.crop_portrait_rounded,
      ),
      (
        ExportPageScope.all,
        isAr ? 'الكل ($pageCount)' : 'All ($pageCount)',
        Icons.collections_outlined,
      ),
      (
        ExportPageScope.custom,
        isAr ? 'تحديد صفحات' : 'Pick Pages',
        Icons.filter_none_rounded,
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.chipFill(isDark).withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryViolet.withValues(alpha: 0.22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_stories_outlined,
                  size: 16, color: AppColors.primaryViolet),
              const SizedBox(width: 6),
              Text(
                isAr ? 'الصفحات المطلوب حفظها' : 'Pages to Save',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: AppColors.textPrimary(isDark),
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: AppColors.primaryViolet.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  isAr
                      ? '$selectedCount من $pageCount'
                      : '$selectedCount of $pageCount',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primaryViolet,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: options.map((opt) {
              final active = _pageScope == opt.$1;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _pageScope = opt.$1;
                        _error = null;
                        if (opt.$1 == ExportPageScope.custom &&
                            _selectedPages.isEmpty) {
                          _selectedPages.add(currentPageIndex);
                          _syncTextFromSelectedPages();
                        }
                      });
                    },
                    child: AnimatedContainer(
                      duration: AppSpacing.fastAnim,
                      padding: const EdgeInsets.symmetric(
                          vertical: 9, horizontal: 4),
                      decoration: BoxDecoration(
                        gradient: active ? AppColors.primaryGradient : null,
                        color: active ? null : AppColors.cardSurface(isDark),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active
                              ? Colors.transparent
                              : AppColors.borderSubtle(isDark),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            opt.$3,
                            size: 16,
                            color: active
                                ? Colors.white
                                : AppColors.primaryViolet,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            opt.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: active
                                  ? Colors.white
                                  : AppColors.textPrimary(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          if (_pageScope == ExportPageScope.custom) ...[
            const SizedBox(height: 10),
            // Tap numbered page chips directly (1..N)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: List<Widget>.generate(pageCount, (idx) {
                final checked = _selectedPages.contains(idx);
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      if (checked) {
                        _selectedPages.remove(idx);
                      } else {
                        _selectedPages.add(idx);
                      }
                      _syncTextFromSelectedPages();
                      _error = null;
                    });
                  },
                  child: AnimatedContainer(
                    duration: AppSpacing.fastAnim,
                    width: 38,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: checked
                          ? AppColors.primaryViolet
                          : AppColors.cardSurface(isDark),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: checked
                            ? AppColors.primaryViolet
                            : AppColors.borderSubtle(isDark),
                      ),
                    ),
                    child: Text(
                      '${idx + 1}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: checked
                            ? Colors.white
                            : AppColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 10),
            // Or type exact page numbers / ranges (e.g. "2" or "1, 3, 5-7")
            TextField(
              controller: _customRangeCtrl,
              keyboardType: TextInputType.text,
              textDirection: TextDirection.ltr,
              onChanged: (val) {
                final parsed = _parsePageRangeInput(val, pageCount);
                setState(() {
                  _selectedPages
                    ..clear()
                    ..addAll(parsed);
                  _error = null;
                });
              },
              decoration: InputDecoration(
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                labelText: isAr
                    ? 'أو اكتب أرقام الصفحات (مثلاً: 2 أو 1, 3 أو 1-4)'
                    : 'Or enter page numbers (e.g. 2 or 1, 3 or 1-4)',
                prefixIcon: const Icon(Icons.tag_rounded, size: 18),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuccessState(AppStrings s) {
    final isPdf = _format == ExportFormat.pdf;
    final primaryFile = _savedFiles.isNotEmpty ? _savedFiles.first : null;

    final successMsg = isPdf
        ? (s.isAr
            ? 'تم حفظ ملف PDF ($_exportedPageCount ${_exportedPageCount == 1 ? 'صفحة' : 'صفحات'}) بنجاح!'
            : 'PDF ($_exportedPageCount ${_exportedPageCount == 1 ? 'page' : 'pages'}) saved successfully!')
        : (_exportedPageCount > 1
            ? (s.isAr
                ? 'تم حفظ $_exportedPageCount صفحات في المعرض بنجاح!'
                : 'Saved $_exportedPageCount pages to Gallery!')
            : s.exportSuccess);

    return Padding(
      key: const ValueKey('success'),
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.4, end: 1.0),
            duration: const Duration(milliseconds: 420),
            curve: Curves.elasticOut,
            builder: (_, val, child) => Transform.scale(scale: val, child: child),
            child: Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                gradient: AppColors.tealGradient,
                shape: BoxShape.circle,
                boxShadow: AppColors.primaryGlow(opacity: 0.45),
              ),
              child: const Icon(Icons.check_rounded,
                  size: 42, color: Colors.white),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            successMsg,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          if (isPdf && primaryFile != null) ...[
            const SizedBox(height: 6),
            Text(
              s.isAr
                  ? 'المحفوظ في: التنزيلات / warda_editor'
                  : 'Saved in: Downloads / warda_editor',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textMuted(
                    Theme.of(context).brightness == Brightness.dark),
              ),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PdfReaderScreen(
                      filePath: primaryFile.path,
                      displayName: primaryFile.path.split('/').last,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.picture_as_pdf_rounded,
                  size: 18, color: AppColors.primaryViolet),
              label: Text(
                s.isAr ? 'فتح في قارئ PDF' : 'Open in PDF Reader',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryViolet,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              if (_savedFiles.isNotEmpty) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => ExportService.shareFiles(_savedFiles),
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: Text(
                      isPdf
                          ? (s.isAr ? 'مشاركة / طباعة PDF' : 'Share / Print PDF')
                          : s.shareDesign,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: GradientButton(
                  label: s.done,
                  fullWidth: true,
                  onTap: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
