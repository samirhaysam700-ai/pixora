import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_version.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/app_colors.dart';

/// Sleek Royal-Violet In-App Update Notification Banner shown on the Home Screen
/// whenever a newer signed GitHub Release is available!
class UpdateBannerCard extends ConsumerWidget {
  const UpdateBannerCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final updateState = ref.watch(appUpdateProvider);
    final update = updateState.availableUpdate;
    if (update == null || !updateState.shouldShowBanner) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.lightImpact();
          showAppUpdateDialog(context, ref);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6D28D9), Color(0xFFA855F7), Color(0xFFEC4899)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryViolet.withValues(alpha: 0.30),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isAr
                              ? 'تحديث جديد متاح • v${update.versionName}'
                              : 'New Update Available • v${update.versionName}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          updateState.isDownloading
                              ? (s.isAr
                                  ? 'جاري التحميل... ${(updateState.downloadProgress * 100).round()}%'
                                  : 'Downloading... ${(updateState.downloadProgress * 100).round()}%')
                              : (s.isAr
                                  ? 'اضغط للتحميل والتثبيت المباشر بدون مسح مشاريعك'
                                  : 'Tap for direct download & seamless in-place update'),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.90),
                            fontSize: 11.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      s.isAr ? 'تحديث' : 'Update',
                      style: const TextStyle(
                        color: Color(0xFF6D28D9),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              if (updateState.isDownloading) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: updateState.downloadProgress > 0
                        ? updateState.downloadProgress
                        : null,
                    minHeight: 5,
                    backgroundColor: Colors.white.withValues(alpha: 0.28),
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive Update Dialog showing release notes, direct download link,
/// live streaming APK download progress bar, and 1-tap native install!
Future<void> showAppUpdateDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const _AppUpdateDialog(),
  );
}

class _AppUpdateDialog extends ConsumerWidget {
  const _AppUpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(appUpdateProvider);
    final notifier = ref.read(appUpdateProvider.notifier);
    final update = state.availableUpdate;
    if (update == null) return const SizedBox.shrink();

    final pct = (state.downloadProgress * 100).round();
    final downloadedMb = (state.downloadedBytes / (1024 * 1024)).toStringAsFixed(1);
    final totalMb = state.totalBytes > 0
        ? (state.totalBytes / (1024 * 1024)).toStringAsFixed(1)
        : '';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: AppColors.borderSubtle(isDark)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Icon & Version Pill
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.rocket_launch_rounded,
                      color: Colors.white,
                      size: 25,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.isAr ? 'تحديث جديد متاح!' : 'New Update Ready!',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: AppColors.primaryViolet
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '${AppVersion.displayLabel}  →  v${update.versionName}',
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primaryViolet,
                                ),
                              ),
                            ),
                            if (update.formattedSize.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: AppColors.chipFill(isDark),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  update.formattedSize,
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textMuted(isDark),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              if (update.releaseNotes.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  constraints: const BoxConstraints(maxHeight: 150),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle(isDark)),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      update.releaseNotes,
                      style: TextStyle(
                        fontSize: 12.2,
                        height: 1.5,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                ),
              ],

              // Live Download Progress Section
              if (state.isDownloading) ...[
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      s.isAr ? 'جاري تحميل التحديث...' : 'Downloading APK...',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    Text(
                      totalMb.isNotEmpty
                          ? '$pct% ($downloadedMb / $totalMb MB)'
                          : '$pct%',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryViolet,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: state.downloadProgress > 0
                        ? state.downloadProgress
                        : null,
                    minHeight: 7,
                    backgroundColor: AppColors.chipFill(isDark),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.primaryViolet,
                    ),
                  ),
                ),
              ],

              if (state.needsInstallPermission) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    s.isAr
                        ? 'فعّل إذن «تثبيت التطبيقات غير المعروفة» لتطبيق warda editor ثم اضغط «تثبيت التحديث» مرة أخرى.'
                        : 'Allow "Install unknown apps" for warda editor, then tap Install Update again.',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                ),
              ],

              if (state.errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  s.isAr
                      ? 'تعذر التحميل المباشر، يمكنك التحميل من المتصفح بالزر أدناه.'
                      : 'Direct download failed — try opening in browser below.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // Primary CTA: Direct Download & Install inside the app!
              GestureDetector(
                onTap: () {
                  HapticFeedback.mediumImpact();
                  if (state.isDownloading) {
                    notifier.cancelDownload();
                  } else {
                    notifier.downloadAndInstallUpdate();
                  }
                },
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: state.isDownloading
                        ? null
                        : AppColors.primaryGradient,
                    color: state.isDownloading ? AppColors.chipFill(isDark) : null,
                    borderRadius: BorderRadius.circular(99),
                    boxShadow: state.isDownloading
                        ? null
                        : [
                            BoxShadow(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.32),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        state.isDownloading
                            ? Icons.close_rounded
                            : state.downloadedApkPath != null
                                ? Icons.install_mobile_rounded
                                : Icons.download_rounded,
                        size: 20,
                        color: state.isDownloading
                            ? AppColors.textPrimary(isDark)
                            : Colors.white,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        state.isDownloading
                            ? (s.isAr ? 'إلغاء التحميل' : 'Cancel Download')
                            : state.downloadedApkPath != null
                                ? (s.isAr ? 'تثبيت التحديث الآن' : 'Install Update Now')
                                : (s.isAr ? 'تحميل وتثبيت مباشر' : 'Download & Install'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: state.isDownloading
                              ? AppColors.textPrimary(isDark)
                              : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 10),

              // Secondary Row: Open Direct Link in Browser + Copy Direct Link
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        notifier.openDirectDownloadInBrowser();
                      },
                      icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                      label: Text(
                        s.isAr ? 'رابط مباشر' : 'Direct Link',
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      Clipboard.setData(ClipboardData(text: update.downloadUrl));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            s.isAr
                                ? 'تم نسخ رابط التحميل المباشر!'
                                : 'Direct download link copied!',
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(
                      s.isAr ? 'نسخ' : 'Copy',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  s.isAr ? 'لاحقًا' : 'Later',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textMuted(isDark),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
