import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/gradient_button.dart';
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
  int _quality = 92;
  int _scale = 2;
  bool _transparent = false;
  bool _busy = false;
  bool _success = false;
  String? _error;

  Future<void> _export({required bool share}) async {
    setState(() {
      _busy = true;
      _error = null;
    });

    final notifier = ref.read(editorProvider.notifier);
    final prevBg = ref.read(editorProvider).background;

    try {
      // Clear selection and optionally set transparent background cleanly
      notifier.selectLayer(null);
      if (_transparent && _format == ExportFormat.png) {
        notifier.setBackground(prevBg.copyWith(type: BackgroundType.transparent));
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final options = ExportOptions(
        format: _format,
        quality: _quality,
        scaleMultiplier: _scale,
        transparentBackground: _transparent,
      );

      final bytes = await ExportService.captureAndEncode(
        boundaryKey: widget.exportBoundaryKey,
        options: options,
      );

      if (_transparent && _format == ExportFormat.png) {
        notifier.setBackground(prevBg);
      }

      if (bytes == null) {
        throw Exception('Could not render canvas');
      }

      final projectName = ref.read(editorProvider).projectName;
      final file = await ExportService.saveDesign(
        bytes: bytes,
        options: options,
        projectName: projectName,
        saveToGallery: !share || _format != ExportFormat.pdf,
      );

      if (file != null && share) {
        await ExportService.shareFile(file, subject: projectName);
      }

      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(() {
          _busy = false;
          _success = true;
        });
      }
    } catch (e) {
      if (_transparent && _format == ExportFormat.png) {
        notifier.setBackground(prevBg);
      }
      if (mounted) {
        setState(() {
          _busy = false;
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
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.primaryViolet.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '${s.estimatedSize}: ${options.estimateSizeLabel(state.canvasWidth, state.canvasHeight)}',
                          style: const TextStyle(
                            color: AppColors.secondaryTeal,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Format selector
                  Text(s.format, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 8),
                  Row(
                    children: ExportFormat.values.map((f) {
                      final active = _format == f;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _format = f);
                            },
                            child: AnimatedContainer(
                              duration: AppSpacing.fastAnim,
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                gradient: active ? AppColors.primaryGradient : null,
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
                                f.name.toUpperCase(),
                                style: TextStyle(
                                  color: active
                                      ? Colors.white
                                      : AppColors.textPrimary(isDark),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),

                  // Resolution multiplier (1x, 2x, 4x)
                  Text(s.resolution, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 8),
                  Row(
                    children: [1, 2, 4].map((mult) {
                      final active = _scale == mult;
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _scale = mult);
                            },
                            child: AnimatedContainer(
                              duration: AppSpacing.fastAnim,
                              padding: const EdgeInsets.symmetric(vertical: 10),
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
                                '${mult}x',
                                style: TextStyle(
                                  color: active
                                      ? AppColors.primaryViolet
                                      : AppColors.textPrimary(isDark),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),

                  // Quality slider
                  Row(
                    children: [
                      Text('${s.quality}: $_quality%',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      Expanded(
                        child: Slider(
                          value: _quality.toDouble(),
                          min: 50,
                          max: 100,
                          onChanged: (v) => setState(() => _quality = v.round()),
                        ),
                      ),
                    ],
                  ),

                  // Transparent background switch for PNG
                  if (_format == ExportFormat.png)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(s.transparent, style: const TextStyle(fontSize: 13.5)),
                      value: _transparent,
                      onChanged: (v) => setState(() => _transparent = v),
                    ),

                  if (_error != null) ...[
                    const SizedBox(height: 6),
                    Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                  ],
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      Expanded(
                        child: GradientButton(
                          label: s.saveToGallery,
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
                            side: const BorderSide(color: AppColors.secondaryTeal),
                          ),
                          icon: const Icon(Icons.share_rounded, size: 18),
                          label: Text(s.shareDesign),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildSuccessState(AppStrings s) {
    return Padding(
      key: const ValueKey('success'),
      padding: const EdgeInsets.symmetric(vertical: 28),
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
              child: const Icon(Icons.check_rounded, size: 42, color: Colors.white),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            s.exportSuccess,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 18),
          GradientButton(
            label: s.done,
            onTap: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
