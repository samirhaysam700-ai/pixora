import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_version.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/app_colors.dart';

/// Flagship Royal-Violet Glassmorphic Update Banner shown on the Home Screen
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
          showAppUpdateDialog(context, ref);
        },
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF4C1D95), Color(0xFF7C3AED), Color(0xFFDB2777)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryViolet.withValues(alpha: 0.34),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                // Subtle decorative glow orb
                Positioned(
                  top: -26,
                  right: -18,
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.12),
                    ),
                  ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          // Official app icon badge
                          Container(
                            width: 44,
                            height: 44,
                            padding: const EdgeInsets.all(2.5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(11),
                              child: Image.asset(
                                'assets/images/warda_icon.png',
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.auto_awesome_rounded,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF00E0C6),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        s.isAr ? 'جديد' : 'NEW',
                                        style: const TextStyle(
                                          color: Color(0xFF0B0B12),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        s.isAr
                                            ? 'الإصدار v${update.versionName} متاح الآن'
                                            : 'Version v${update.versionName} is live',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  updateState.isApplyingPatch
                                      ? (s.isAr
                                          ? '⚡ جاري دمج التحديث الذكي...'
                                          : '⚡ Applying smart delta patch...')
                                      : updateState.isDownloading
                                          ? (s.isAr
                                              ? 'جاري التحميل... ${(updateState.downloadProgress * 100).round()}%'
                                              : 'Downloading... ${(updateState.downloadProgress * 100).round()}%')
                                          : update.hasDeltaPatch
                                              ? (s.isAr
                                                  ? '⚡ تحديث ذكي ${update.formattedDeltaSize} فقط (توفير ${update.savedPercent}% من النت!)'
                                                  : '⚡ Smart delta ${update.formattedDeltaSize} only (${update.savedPercent}% saved!)')
                                              : (s.isAr
                                                  ? 'اضغط لعرض المميزات الجديدة والتحديث'
                                                  : 'Tap to view new features & update'),
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.88),
                                    fontSize: 11.2,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(99),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.14),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Text(
                              s.isAr ? 'تحديث' : 'Update',
                              style: const TextStyle(
                                color: Color(0xFF5B21B6),
                                fontSize: 11.8,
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
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.25),
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              Color(0xFF00E0C6),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the flagship chic In-App Update Dialog with smooth scale + fade transition.
Future<void> showAppUpdateDialog(BuildContext context, WidgetRef ref) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Update',
    barrierColor: Colors.black.withValues(alpha: 0.58),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, __, ___) => const _AppUpdateDialog(),
    transitionBuilder: (_, anim, __, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _AppUpdateDialog extends ConsumerWidget {
  const _AppUpdateDialog();

  /// Parses GitHub release notes into clean bilingual (Arabic + English) items.
  List<({String text, bool isHeader})> _parseCleanHighlights(String raw) {
    final result = <({String text, bool isHeader})>[];
    for (final rawLine in raw.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      final isHeader = trimmed.startsWith('#');
      final cleaned = trimmed
          .replaceAll(RegExp(r'^#{1,6}\s*'), '')
          .replaceAll(RegExp(r'^[-*•]\s*'), '')
          .replaceAll('**', '')
          .trim();
      if (cleaned.isEmpty) continue;
      if (cleaned.startsWith('تحديث جديد لتطبيق') ||
          cleaned.contains('موقّعة') ||
          cleaned.contains('موقعة') ||
          cleaned.toLowerCase().contains('officially signed')) {
        continue;
      }
      result.add((text: cleaned, isHeader: isHeader));
    }
    return result.take(14).toList();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final state = ref.watch(appUpdateProvider);
    final notifier = ref.read(appUpdateProvider.notifier);
    final update = state.availableUpdate;
    if (update == null) return const SizedBox.shrink();

    final pct = (state.downloadProgress * 100).round();
    final downloadedMb =
        (state.downloadedBytes / (1024 * 1024)).toStringAsFixed(1);
    final totalMb = state.totalBytes > 0
        ? (state.totalBytes / (1024 * 1024)).toStringAsFixed(1)
        : '';
    final highlights = _parseCleanHighlights(update.releaseNotes);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF4C1D95).withValues(alpha: 0.34),
              blurRadius: 34,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: AppColors.cardSurface(isDark),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ---- LUXURY ROYAL-VIOLET HERO HEADER (crisp symmetrical top corners) ----
                  Container(
                    width: double.infinity,
                    clipBehavior: Clip.hardEdge,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFF3B0764),
                          Color(0xFF6D28D9),
                          Color(0xFFEC4899),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                  child: Stack(
                    children: [
                      // Soft glowing decorative circles
                      Positioned(
                        top: -36,
                        left: -24,
                        child: Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: -44,
                        right: -16,
                        child: Container(
                          width: 136,
                          height: 136,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF00E0C6)
                                .withValues(alpha: 0.16),
                          ),
                        ),
                      ),
                      // Close icon
                      PositionedDirectional(
                        top: 10,
                        end: 10,
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.22),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                        child: Column(
                          children: [
                            // Glowing App Icon Squircle
                            Container(
                              width: 68,
                              height: 68,
                              padding: const EdgeInsets.all(3.5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.22),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  width: 1.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.28),
                                    blurRadius: 18,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Image.asset(
                                  'assets/images/warda_icon.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Icon(
                                    Icons.rocket_launch_rounded,
                                    color: Colors.white,
                                    size: 32,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              s.isAr
                                  ? 'تحديث جديد لتطبيق warda editor'
                                  : 'New warda editor Update',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            // Sleek Version Upgrade Stepper + Size Pill
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.26),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.24),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    textDirection: TextDirection.ltr,
                                    children: [
                                      Text(
                                        AppVersion.displayLabel,
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.78),
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(horizontal: 6),
                                        child: Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 13,
                                          color: Color(0xFF00E0C6),
                                        ),
                                      ),
                                      Text(
                                        'v${update.versionName}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (update.effectiveFormattedSize.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: update.hasDeltaPatch
                                          ? const Color(0xFF00E0C6)
                                              .withValues(alpha: 0.28)
                                          : Colors.white.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(99),
                                      border: update.hasDeltaPatch
                                          ? Border.all(
                                              color: const Color(0xFF00E0C6),
                                            )
                                          : null,
                                    ),
                                    child: Text(
                                      update.hasDeltaPatch
                                          ? (s.isAr
                                              ? '⚡ ${update.formattedDeltaSize} فقط (بدل ${update.formattedSize})'
                                              : '⚡ ${update.formattedDeltaSize} delta (was ${update.formattedSize})')
                                          : update.formattedSize,
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w900,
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
                ),

                // ---- BODY CONTENT ----
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Clean Bilingual Release Notes Card (Arabic + English)
                      if (highlights.isNotEmpty) ...[
                        Text(
                          s.isAr
                              ? 'ما الجديد في هذا الإصدار • What\'s New'
                              : 'What\'s New • ما الجديد',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          constraints: const BoxConstraints(maxHeight: 220),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: AppColors.chipFill(isDark),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: AppColors.borderSubtle(isDark),
                            ),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: highlights.map((item) {
                                final isArabicLine = RegExp(r'[\u0600-\u06FF]')
                                    .hasMatch(item.text);
                                final dir = isArabicLine
                                    ? TextDirection.rtl
                                    : TextDirection.ltr;
                                if (item.isHeader) {
                                  return Padding(
                                    padding: const EdgeInsets.only(
                                        top: 4, bottom: 5),
                                    child: Text(
                                      item.text,
                                      textDirection: dir,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.primaryViolet,
                                      ),
                                    ),
                                  );
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Directionality(
                                    textDirection: dir,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Padding(
                                          padding: EdgeInsets.only(top: 3),
                                          child: Icon(
                                            Icons.auto_awesome_rounded,
                                            size: 13,
                                            color: AppColors.primaryViolet,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            item.text,
                                            style: TextStyle(
                                              fontSize: 12,
                                              height: 1.42,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  AppColors.textPrimary(isDark),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ],

                      // Live Animated Download or Smart Patching Progress Card
                      if (state.isDownloading || state.isApplyingPatch) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.primaryViolet
                                .withValues(alpha: isDark ? 0.16 : 0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.25),
                            ),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    state.isApplyingPatch
                                        ? (s.isAr
                                            ? '⚡ جاري دمج التحديث الذكي...'
                                            : '⚡ Merging smart delta patch...')
                                        : (s.isAr
                                            ? (update.hasDeltaPatch
                                                ? '⚡ جاري تنزيل التعديلات فقط...'
                                                : 'جاري تحميل التحديث...')
                                            : (update.hasDeltaPatch
                                                ? '⚡ Downloading delta patch...'
                                                : 'Downloading update...')),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary(isDark),
                                    ),
                                  ),
                                  Text(
                                    state.isApplyingPatch
                                        ? 'SHA-256 ✓'
                                        : (totalMb.isNotEmpty
                                            ? '$pct% • $downloadedMb/$totalMb MB'
                                            : '$pct%'),
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w900,
                                      color: AppColors.primaryViolet,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: LinearProgressIndicator(
                                  value: state.isApplyingPatch
                                      ? null
                                      : (state.downloadProgress > 0
                                          ? state.downloadProgress
                                          : null),
                                  minHeight: 8,
                                  backgroundColor: isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.white,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    state.isApplyingPatch
                                        ? AppColors.secondaryTeal
                                        : AppColors.primaryViolet,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.notifications_active_outlined,
                                    size: 13.5,
                                    color: AppColors.primaryViolet,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      s.isAr
                                          ? 'يمكنك الخروج من التطبيق وسيستمر التنزيل في الخلفية'
                                          : 'You can leave the app — download continues in background',
                                      style: TextStyle(
                                        fontSize: 10.8,
                                        fontWeight: FontWeight.w600,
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

                      if (state.needsInstallPermission) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color:
                                AppColors.primaryViolet.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            s.isAr
                                ? 'فعّل إذن «تثبيت التطبيقات غير المعروفة» لتطبيق warda editor ثم اضغط «تثبيت التحديث الآن».'
                                : 'Allow "Install unknown apps" for warda editor, then tap Install Now.',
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

                      // Primary Action(s): Merging status, OR Background Minimize + Cancel while downloading, OR Download & Install CTA
                      if (state.isApplyingPatch)
                        Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.secondaryTeal.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: AppColors.secondaryTeal.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            s.isAr
                                ? '⚡ جاري تجهيز التحديث الذكي للتثبيت...'
                                : '⚡ Preparing smart update for install...',
                            style: const TextStyle(
                              fontSize: 12.8,
                              fontWeight: FontWeight.w800,
                              color: AppColors.secondaryTeal,
                            ),
                          ),
                        )
                      else if (state.isDownloading)
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: GestureDetector(
                                onTap: () {
                                  Navigator.of(context).pop();
                                },
                                child: Container(
                                  height: 48,
                                  decoration: BoxDecoration(
                                    gradient: AppColors.primaryGradient,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        Icons.open_in_new_off_rounded,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        s.isAr
                                            ? 'إكمال في الخلفية'
                                            : 'Run in Background',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: OutlinedButton(
                                onPressed: () {
                                  notifier.cancelDownload();
                                },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                  foregroundColor: AppColors.danger,
                                  side: BorderSide(
                                    color:
                                        AppColors.danger.withValues(alpha: 0.4),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                child: Text(
                                  s.isAr ? 'إلغاء' : 'Cancel',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        GestureDetector(
                          onTap: () {
                            notifier.downloadAndInstallUpdate();
                          },
                          child: Container(
                            height: 52,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFF6D28D9),
                                  Color(0xFF9333EA),
                                  Color(0xFFEC4899),
                                ],
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.primaryViolet
                                      .withValues(alpha: 0.38),
                                  blurRadius: 18,
                                  offset: const Offset(0, 7),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  state.downloadedApkPath != null
                                      ? Icons.install_mobile_rounded
                                      : Icons.download_rounded,
                                  size: 20,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  state.downloadedApkPath != null
                                      ? (s.isAr
                                          ? 'تثبيت التحديث الآن'
                                          : 'Install Update Now')
                                      : (s.isAr
                                          ? 'تحميل وتثبيت الآن'
                                          : 'Download & Install Now'),
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                      const SizedBox(height: 10),

                      // Clean Secondary Actions Row
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                notifier.openDirectDownloadInBrowser();
                              },
                              icon: const Icon(Icons.open_in_browser_rounded,
                                  size: 16),
                              label: Text(
                                s.isAr ? 'تحميل بالمتصفح' : 'Browser',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.textPrimary(isDark),
                                side: BorderSide(
                                    color: AppColors.borderSubtle(isDark)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: update.downloadUrl),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    s.isAr
                                        ? 'تم نسخ رابط التحميل المباشر ✓'
                                        : 'Direct download link copied ✓',
                                  ),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                            icon: const Icon(Icons.link_rounded, size: 16),
                            label: Text(
                              s.isAr ? 'نسخ الرابط' : 'Copy Link',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.textPrimary(isDark),
                              side: BorderSide(
                                  color: AppColors.borderSubtle(isDark)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 11),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 2),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          s.isAr ? 'تذكيري لاحقًا' : 'Remind Me Later',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textMuted(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
