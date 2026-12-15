import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_version.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/app_share_service.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/glass_panel.dart';
import '../../shared/widgets/pixora_logo.dart';
import '../../shared/widgets/update_notice_widgets.dart';
import '../ai_agent/settings/ai_settings_provider.dart';
import '../ai_agent/settings/ai_settings_screen.dart';
import '../auth/widgets/account_cloud_widgets.dart';
import '../filters/providers/custom_filters_provider.dart';
import '../projects/providers/projects_provider.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final settings = ref.watch(appSettingsProvider);
    final settingsNotifier = ref.read(appSettingsProvider.notifier);
    final projectCount = ref.watch(projectsProvider).length;
    final customFilterCount = ref.watch(customFiltersProvider).length;
    final updateState = ref.watch(appUpdateProvider);
    final updateNotifier = ref.read(appUpdateProvider.notifier);
    final aiSettings = ref.watch(aiSettingsProvider);

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 110),
          children: [
            Row(
              children: [
                const PixoraLogo(size: 56, showGlow: false),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.appName,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    Text(
                      s.tagline,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Google / Gmail Account & Firebase Cloud Sync Card
            const AccountCloudCard(),
            const SizedBox(height: 16),

            // Quick stats
            Row(
              children: [
                Expanded(
                  child: GlassPanel(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text(
                          '$projectCount',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: AppColors.secondaryTeal,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(s.navProjects, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GlassPanel(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text(
                          '$customFilterCount',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: AppColors.primaryPink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(s.customFilters, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Settings card
            GlassPanel(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.dark_mode_outlined),
                    title: Text(s.darkMode),
                    value: settings.themeMode == ThemeMode.dark,
                    onChanged: (_) {
                      settingsNotifier.toggleTheme();
                    },
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(Icons.translate_rounded),
                    title: Text(s.language),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        settings.locale.languageCode == 'ar' ? 'العربية' : 'English',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    onTap: () {
                      settingsNotifier.toggleLocale();
                    },
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(
                      Icons.auto_awesome_rounded,
                      color: AppColors.primaryViolet,
                    ),
                    title: Text(
                      s.isAr ? 'إعدادات المساعد الذكي (AI)' : 'AI Settings',
                    ),
                    subtitle: Text(
                      aiSettings.hasApiKey
                          ? '${aiSettings.config.modelName} ✓'
                          : (s.isAr
                              ? 'اربط مفتاح OpenAI / Gemini / Claude لتشغيل مساعد التصميم'
                              : 'Connect OpenAI, Gemini, Claude, or custom model'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Text(
                        'AI',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const AiSettingsScreen(),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(
                      Icons.share_rounded,
                      color: AppColors.primaryViolet,
                    ),
                    title: Text(
                      s.isAr ? 'شارك التطبيق مع أصدقائك' : 'Share warda editor',
                    ),
                    subtitle: Text(
                      s.isAr
                          ? 'أرسل ملف التطبيق (APK) مباشرة أو رابط التحميل'
                          : 'Send the app APK directly or share download link',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: AppColors.primaryGradient,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        s.isAr ? 'مشاركة' : 'Share',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                    onTap: () => AppShareService.showShareAppSheet(context),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(
                      Icons.system_update_rounded,
                      color: AppColors.primaryViolet,
                    ),
                    title: Text(
                      s.isAr ? 'التحديثات التلقائية' : 'App Updates',
                    ),
                    subtitle: Text(
                      updateState.checking
                          ? (s.isAr ? 'جاري التحقق من GitHub...' : 'Checking GitHub...')
                          : updateState.hasUpdate
                              ? (s.isAr
                                  ? 'تحديث جديد متاح: v${updateState.availableUpdate!.versionName}'
                                  : 'New update ready: v${updateState.availableUpdate!.versionName}')
                              : updateState.upToDateChecked
                                  ? (s.isAr
                                      ? 'أنت تستخدم أحدث إصدار (${AppVersion.displayLabel}) ✓'
                                      : 'Up to date (${AppVersion.displayLabel}) ✓')
                                  : (s.isAr
                                      ? 'اضغط للتحقق من وجود إصدار أحدث'
                                      : 'Tap to check for new updates'),
                      style: TextStyle(
                        fontSize: 12,
                        color: updateState.hasUpdate
                            ? AppColors.primaryViolet
                            : null,
                        fontWeight:
                            updateState.hasUpdate ? FontWeight.w700 : null,
                      ),
                    ),
                    trailing: updateState.checking
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              gradient: updateState.hasUpdate
                                  ? AppColors.primaryGradient
                                  : null,
                              color: updateState.hasUpdate
                                  ? null
                                  : AppColors.primaryViolet
                                      .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              updateState.hasUpdate
                                  ? (s.isAr ? 'تحميل' : 'Update')
                                  : (s.isAr ? 'تحقق' : 'Check'),
                              style: TextStyle(
                                color: updateState.hasUpdate
                                    ? Colors.white
                                    : AppColors.primaryViolet,
                                fontWeight: FontWeight.w800,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                    onTap: () async {
                      if (updateState.hasUpdate) {
                        showAppUpdateDialog(context, ref);
                        return;
                      }
                      final info =
                          await updateNotifier.checkForUpdates(manual: true);
                      if (!context.mounted) return;
                      if (info != null) {
                        showAppUpdateDialog(context, ref);
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              s.isAr
                                  ? 'التطبيق محدث لآخر إصدار (${AppVersion.displayLabel}) ✓'
                                  : 'You already have the latest version (${AppVersion.displayLabel}) ✓',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: Text(s.isAr ? 'إصدار التطبيق' : 'App Version'),
                    subtitle: Text('warda editor • ${AppVersion.displayLabel}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
