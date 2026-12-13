import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_version.dart';
import '../l10n/app_strings.dart';
import '../theme/app_colors.dart';

/// Lets the user share **warda editor** with friends either by:
/// 1. Sending the actual installed signed APK file directly (WhatsApp, Telegram, Nearby Share...)
/// 2. Sharing the direct GitHub latest-release download link!
class AppShareService {
  AppShareService._();

  static const MethodChannel _filesChannel =
      MethodChannel('com.pixora.app/files');

  static Future<void> showShareAppSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ShareAppBottomSheet(),
    );
  }

  static Future<void> shareDownloadLink(BuildContext context) async {
    final s = AppStrings.of(context);
    final msg = s.isAr
        ? 'جرّب تطبيق warda editor (${AppVersion.displayLabel}) للتصميم وتعديل الصور وإزالة الخلفية بالذكاء الاصطناعي وقراءة PDF!\n\nرابط التحميل المباشر:\n${AppVersion.releasesPageUrl}'
        : 'Try warda editor (${AppVersion.displayLabel}) — graphic design, AI background removal, cloud sync & built-in PDF reader!\n\nDirect download:\n${AppVersion.releasesPageUrl}';
    if (!kIsWeb && Platform.isWindows) {
      await Clipboard.setData(ClipboardData(text: AppVersion.releasesPageUrl));
      await launchUrl(
        Uri.parse(AppVersion.releasesPageUrl),
        mode: LaunchMode.externalApplication,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr
                  ? 'تم نسخ رابط التحميل وفتح صفحة الإصدار ✓'
                  : 'Copied download link & opened release page ✓',
            ),
          ),
        );
      }
      return;
    }
    await Share.share(
      msg,
      subject: s.isAr ? 'تطبيق warda editor للتصميم' : 'warda editor App',
    );
  }

  static Future<String?> shareInstalledApk(BuildContext context) async {
    final s = AppStrings.of(context);
    try {
      final path = await _filesChannel.invokeMethod<String>(
        'prepareShareableApk',
        {'version': AppVersion.versionName},
      );
      if (path == null || path.isEmpty || !await File(path).exists()) {
        return s.isAr
            ? 'تعذّر تجهيز ملف التطبيق للمشاركة.'
            : 'Could not prepare app APK for sharing.';
      }
      await Share.shareXFiles(
        [
          XFile(
            path,
            mimeType: 'application/vnd.android.package-archive',
            name: 'warda-editor-v${AppVersion.versionName}.apk',
          ),
        ],
        subject: 'warda editor ${AppVersion.displayLabel}',
        text: s.isAr
            ? 'تطبيق warda editor (${AppVersion.displayLabel}) — ثبّته وافتح مشاريعي عليه!'
            : 'warda editor (${AppVersion.displayLabel}) — install it to design & open shared .warda projects!',
      );
      return null;
    } catch (e) {
      return s.isAr
          ? 'تعذّر إرسال ملف التطبيق: $e'
          : 'Failed to share APK: $e';
    }
  }
}

class _ShareAppBottomSheet extends StatefulWidget {
  const _ShareAppBottomSheet();

  @override
  State<_ShareAppBottomSheet> createState() => _ShareAppBottomSheetState();
}

class _ShareAppBottomSheetState extends State<_ShareAppBottomSheet> {
  bool _preparingApk = false;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: AppColors.borderSubtle(isDark))),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        22 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.borderSubtle(isDark),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.share_rounded,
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
                          ? 'شارك warda editor مع أصدقائك'
                          : 'Share warda editor',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      s.isAr
                          ? 'أرسل ملف التطبيق مباشرة أو رابط التحميل (${AppVersion.displayLabel})'
                          : 'Send the APK file directly or share the download link (${AppVersion.displayLabel})',
                      style: TextStyle(
                        fontSize: 11.8,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          if (!kIsWeb && Platform.isAndroid) ...[
            // Option 1: Send Actual Installed APK File Directly (Android)
            SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                onPressed: _preparingApk
                    ? null
                    : () async {
                        setState(() => _preparingApk = true);
                        final err =
                            await AppShareService.shareInstalledApk(context);
                        if (!mounted) return;
                        setState(() => _preparingApk = false);
                        if (err != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(err)),
                          );
                        } else if (context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryViolet,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                icon: _preparingApk
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.android_rounded, color: Colors.white),
                label: Text(
                  _preparingApk
                      ? (s.isAr
                          ? 'جاري تجهيز ملف التطبيق...'
                          : 'Preparing APK file...')
                      : (s.isAr
                          ? 'إرسال ملف التطبيق (APK) مباشرة'
                          : 'Send App File (APK) Directly'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // Option 2: Share Direct Download Link
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _preparingApk
                  ? null
                  : () async {
                      Navigator.of(context).pop();
                      await AppShareService.shareDownloadLink(context);
                    },
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryViolet,
                side: BorderSide(
                  color: AppColors.primaryViolet.withValues(alpha: 0.4),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
              icon: const Icon(Icons.link_rounded),
              label: Text(
                s.isAr
                    ? 'مشاركة رابط التحميل المباشر'
                    : 'Share Direct Download Link',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
