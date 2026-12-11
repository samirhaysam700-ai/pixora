import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

class ExportSheet extends ConsumerStatefulWidget {
  final GlobalKey exportBoundaryKey;
  const ExportSheet({super.key, required this.exportBoundaryKey});

  @override
  ConsumerState<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<ExportSheet> {
  ExportFormat _format = ExportFormat.png;
  int _quality = 100; // Default: 100% Ultra Print Quality!
  int _scale = 4;     // Default: Ultra 4K Print Quality (300+ DPI)!
  bool _transparent = false;
  bool _exportAllPagesPdf = true;
  bool _busy = false;
  String? _progressLabel;
  bool _success = false;
  File? _savedFile;
  String? _error;

  Future<void> _export({required bool share}) async {
    setState(() {
      _busy = true;
      _error = null;
      _progressLabel = null;
    });

    final notifier = ref.read(editorProvider.notifier);
    final initialState = ref.read(editorProvider);
    final prevBg = initialState.background;
    final prevPageIndex = initialState.currentPageIndex;

    try {
      notifier.selectLayer(null);
      notifier.exitInnerCrop();

      final options = ExportOptions(
        format: _format,
        quality: _quality,
        scaleMultiplier: _scale,
        transparentBackground: _transparent,
      );

      Uint8List? bytes;

      // Multi-page Print-Ready PDF export (just like Canva!)
      if (_format == ExportFormat.pdf &&
          _exportAllPagesPdf &&
          initialState.pageCount > 1) {
        final pagePngs = <Uint8List>[];
        for (int i = 0; i < initialState.pageCount; i++) {
          if (mounted) {
            setState(() {
              _progressLabel = '${i + 1} / ${initialState.pageCount}';
            });
          }
          notifier.switchToPage(i);
          notifier.selectLayer(null);
          await Future<void>.delayed(const Duration(milliseconds: 140));
          final png = await ExportService.captureCleanPng(
            boundaryKey: widget.exportBoundaryKey,
            options: options,
            designWidth: initialState.canvasWidth,
            designHeight: initialState.canvasHeight,
          );
          if (png != null) pagePngs.add(png);
        }
        notifier.switchToPage(prevPageIndex);
        if (pagePngs.isEmpty) {
          throw Exception('Could not render PDF pages');
        }
        bytes = await ExportService.buildPrintReadyPdf(
          pagePngList: pagePngs,
          designWidth: initialState.canvasWidth,
          designHeight: initialState.canvasHeight,
          title: initialState.projectName,
        );
      } else {
        if (_transparent && _format == ExportFormat.png) {
          notifier.setBackground(
            prevBg.copyWith(type: BackgroundType.transparent),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 110));

        bytes = await ExportService.captureAndEncode(
          boundaryKey: widget.exportBoundaryKey,
          options: options,
          designWidth: initialState.canvasWidth,
          designHeight: initialState.canvasHeight,
        );

        if (_transparent && _format == ExportFormat.png) {
          notifier.setBackground(prevBg);
        }
      }

      if (bytes == null) {
        throw Exception('Could not render canvas');
      }

      final projectName = ref.read(editorProvider).projectName;
      final file = await ExportService.saveDesign(
        bytes: bytes,
        options: options,
        projectName: projectName,
        saveToGallery: _format != ExportFormat.pdf,
      );

      if (file != null && (share || _format == ExportFormat.pdf)) {
        // For PDF, always offer instant share/open/print in addition to saving to Downloads!
        if (share) {
          await ExportService.shareFile(file, subject: projectName);
        }
      }

      if (mounted) {
        setState(() {
          _busy = false;
          _progressLabel = null;
          _savedFile = file;
          _success = true;
        });
      }
    } catch (e) {
      if (_transparent && _format == ExportFormat.png) {
        notifier.setBackground(prevBg);
      }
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

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppSpacing.sheetRadius),
        ),
      ),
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
                          color: AppColors.primaryViolet.withValues(alpha: 0.16),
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
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: () {
                              setState(() => _format = f);
                            },
                            child: AnimatedContainer(
                              duration: AppSpacing.fastAnim,
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                gradient:
                                    active ? AppColors.primaryGradient : null,
                                color: active ? null : AppColors.chipFill(isDark),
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
                          padding: const EdgeInsets.symmetric(horizontal: 3),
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
                                    ? AppColors.primaryViolet
                                        .withValues(alpha: isDark ? 0.28 : 0.14)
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
                  const SizedBox(height: 12),

                  // JPG Quality slider (only relevant for JPG; PNG & PDF are always 100% lossless!)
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

                  // Export all pages switch for multi-page PDF
                  if (_format == ExportFormat.pdf && state.pageCount > 1)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        s.isAr
                            ? 'تصدير كل الصفحات (${state.pageCount} صفحات) في ملف PDF واحد'
                            : 'Export all ${state.pageCount} pages into one PDF',
                        style: const TextStyle(fontSize: 13),
                      ),
                      value: _exportAllPagesPdf,
                      onChanged: (v) => setState(() => _exportAllPagesPdf = v),
                    ),

                  if (_error != null) ...[
                    const SizedBox(height: 6),
                    Text(_error!,
                        style: const TextStyle(
                            color: AppColors.danger, fontSize: 12)),
                  ],
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      Expanded(
                        child: GradientButton(
                          label: _busy && _progressLabel != null
                              ? (s.isAr
                                  ? 'جاري الحفظ ($_progressLabel)...'
                                  : 'Saving ($_progressLabel)...')
                              : _format == ExportFormat.pdf
                                  ? (s.isAr ? 'حفظ PDF' : 'Save PDF')
                                  : s.saveToGallery,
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
                          onPressed: _busy ? null : () => _export(share: true),
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                            side:
                                const BorderSide(color: AppColors.secondaryTeal),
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
                              final proj = ProjectModel.fromEditorState(state);
                              await ProjectShareService.exportAndShareProject(
                                context,
                                ref,
                                proj,
                              );
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryViolet,
                        side: BorderSide(
                          color: AppColors.primaryViolet.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.folder_zip_outlined, size: 18),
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
    );
  }

  Widget _buildSuccessState(AppStrings s) {
    final isPdf = _format == ExportFormat.pdf;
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
            isPdf
                ? (s.isAr ? 'تم حفظ ملف PDF بنجاح!' : 'PDF saved successfully!')
                : s.exportSuccess,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          if (isPdf && _savedFile != null) ...[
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
          ],
          if (isPdf && _savedFile != null) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () {
                final f = _savedFile!;
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PdfReaderScreen(
                      filePath: f.path,
                      displayName: f.path.split('/').last,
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
              if (_savedFile != null) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => ExportService.shareFile(_savedFile!),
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
