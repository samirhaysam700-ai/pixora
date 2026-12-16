import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/providers/custom_fonts_provider.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../../projects/models/project_model.dart';
import '../../projects/providers/projects_provider.dart';
import '../../projects/services/cloud_sync_service.dart';
import '../providers/auth_provider.dart';

/// Opens a project in [EditorScreen].
/// - If all images & custom fonts are already cached locally -> opens in 0ms!
/// - If this project was synced lazily from Firebase (only metadata + thumbnail so far),
///   downloads ONLY this project's images & custom fonts ONCE on demand, caches them
///   permanently on disk, and opens the editor seamlessly!
Future<void> openProjectWithCloudHydration(
  BuildContext context,
  WidgetRef ref,
  ProjectModel project,
) async {
  final s = AppStrings.of(context);
  final uid = ref.read(authProvider).uid;
  final needsAssets =
      uid != null && CloudSyncService.hasPendingCloudAssets(project);

  // Check if any custom font used inside this project is still cloud-pending
  final rawDoc = jsonEncode(project.documentJson);
  final customFonts = ref.read(customFontsProvider);
  final pendingFonts = customFonts
      .where((f) => f.isCloudPending && rawDoc.contains(f.familyName))
      .toList();

  if (!needsAssets && pendingFonts.isEmpty) {
    ref.read(editorProvider.notifier).openProject(project);
    if (context.mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    }
    return;
  }

  // Show a sleek lightweight loading dialog while fetching ONLY this project's files
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 40),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
          decoration: BoxDecoration(
            color: AppColors.cardSurface(
                Theme.of(context).brightness == Brightness.dark),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Text(
                  s.isAr
                      ? 'جاري تحميل ملفات التصميم...'
                      : 'Downloading design assets...',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  ProjectModel hydrated = project;
  try {
    if (needsAssets) {
      hydrated = await CloudSyncService.hydrateProjectAssetsOnDemand(
        uid: uid,
        project: project,
      );
      await ref
          .read(projectsProvider.notifier)
          .upsert(hydrated, activeInEditor: false, syncToCloud: false);
    }
    for (final pf in pendingFonts) {
      await ref.read(customFontsProvider.notifier).ensureFontLoaded(pf);
    }
  } catch (_) {}

  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
    ref.read(editorProvider.notifier).openProject(hydrated);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }
}

/// Opens a sleek Royal-Violet bottom sheet for Gmail & Email Sign-In / Cloud Backup status.
void showAccountCloudSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _AccountCloudBottomSheet(),
  );
}

/// Opens a dedicated Email & Password Sign-Up / Sign-In bottom sheet.
void showEmailAuthSheet(BuildContext context, {bool startInSignUp = true}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _EmailAuthBottomSheet(startInSignUp: startInSignUp),
  );
}

class _AccountCloudBottomSheet extends ConsumerWidget {
  const _AccountCloudBottomSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: AppColors.borderSubtle(isDark))),
      ),
      padding: EdgeInsets.fromLTRB(
        18,
        12,
        18,
        20 + MediaQuery.paddingOf(context).bottom,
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
          const SizedBox(height: 14),
          const AccountCloudCard(compact: false),
        ],
      ),
    );
  }
}

/// Compact circular Google Avatar / Cloud Account button for the Home header.
class HomeAccountAvatarButton extends ConsumerWidget {
  const HomeAccountAvatarButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final sync = ref.watch(cloudSyncProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = AppStrings.of(context);

    return GestureDetector(
      onTap: () => showAccountCloudSheet(context),
      child: Tooltip(
        message: auth.isSignedIn
            ? auth.email
            : (s.isAr ? 'تسجيل الدخول بـ Gmail' : 'Sign in with Google'),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: auth.isSignedIn ? null : AppColors.primaryGradient,
                color: auth.isSignedIn
                    ? AppColors.primaryViolet.withValues(alpha: 0.16)
                    : null,
                border: Border.all(
                  color: auth.isSignedIn
                      ? AppColors.primaryViolet
                      : Colors.white.withValues(alpha: isDark ? 0.25 : 0.7),
                  width: 1.8,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: auth.isSignedIn && auth.photoUrl != null
                  ? Image.network(
                      auth.photoUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(
                        child: Text(
                          auth.displayName.isNotEmpty
                              ? auth.displayName[0].toUpperCase()
                              : 'W',
                          style: const TextStyle(
                            color: AppColors.primaryViolet,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    )
                  : Icon(
                      auth.isSignedIn
                          ? Icons.person_rounded
                          : Icons.cloud_outlined,
                      size: 18,
                      color: auth.isSignedIn
                          ? AppColors.primaryViolet
                          : Colors.white,
                    ),
            ),
            if (auth.isSignedIn)
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: sync.isSyncing
                        ? AppColors.primaryViolet
                        : const Color(0xFF10B981),
                    border: Border.all(
                      color: AppColors.cardSurface(isDark),
                      width: 1.6,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Full Account & Firebase Cloud Sync card used in ProfileScreen and the Home sheet.
class AccountCloudCard extends ConsumerWidget {
  final bool compact;

  const AccountCloudCard({super.key, this.compact = false});

  String _formatLastSync(DateTime? dt, bool isAr) {
    if (dt == null) {
      return isAr ? 'لم تتم المزامنة بعد' : 'Not synced yet';
    }
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 45) {
      return isAr ? 'تمت المزامنة الآن ✓' : 'Synced just now ✓';
    }
    if (diff.inMinutes < 60) {
      return isAr
          ? 'آخر مزامنة منذ ${diff.inMinutes} د ✓'
          : 'Synced ${diff.inMinutes}m ago ✓';
    }
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return isAr ? 'آخر مزامنة $hh:$mm ✓' : 'Last sync $hh:$mm ✓';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = ref.watch(authProvider);
    final authNotifier = ref.read(authProvider.notifier);
    final sync = ref.watch(cloudSyncProvider);
    final syncNotifier = ref.read(cloudSyncProvider.notifier);
    final totalProjects = ref.watch(projectsProvider).length;

    if (!auth.isSignedIn) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? 14 : 18),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? const [Color(0xFF231942), Color(0xFF1A162D)]
                : const [Color(0xFFF5F0FF), Color(0xFFFDF2F8)],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppColors.primaryViolet.withValues(alpha: 0.25),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                    Icons.cloud_done_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.isAr
                            ? 'احفظ مشاريعك سحابياً'
                            : 'Cloud Backup & Sync',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.isAr
                            ? 'سجّل بحساب Gmail أو بريدك الإلكتروني لمزامنة تصاميمك تلقائياً واستعادتها على أي جهاز'
                            : 'Sign in with Gmail or Email to auto-save and restore designs across devices',
                        style: TextStyle(
                          fontSize: 11.8,
                          color: AppColors.textMuted(isDark),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (totalProjects > 0) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.30),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.cloud_upload_rounded,
                      size: 16,
                      color: AppColors.success,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.isAr
                            ? (totalProjects == 1
                                ? 'سيتم نقل وحفظ تصميمك الموجود على الجهاز تلقائياً إلى حسابك بدون مسح أي شيء ☁️'
                                : 'سيتم نقل وحفظ $totalProjects تصاميم موجودة على الجهاز تلقائياً إلى حسابك بدون مسح أي شيء ☁️')
                            : 'Your $totalProjects device design${totalProjects == 1 ? '' : 's'} will automatically transfer & upload to your account.',
                        style: TextStyle(
                          fontSize: 11.4,
                          color: isDark
                              ? const Color(0xFF86EFAC)
                              : const Color(0xFF15803D),
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (auth.error != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  auth.error!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (!auth.isFirebaseReady) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  s.isAr
                      ? 'في انتظار ربط ملف Firebase (google-services.json) لتفعيل الدخول السحابي.'
                      : 'Waiting for Firebase google-services.json to activate cloud sign-in.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.amber[200] : Colors.amber[900],
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (!kIsWeb && !Platform.isWindows && !Platform.isLinux) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  onPressed: auth.isLoading
                      ? null
                      : () async {
                          final guestCount = ref.read(projectsProvider).length;
                          final ok =
                              await authNotifier.signInWithGoogle(isAr: s.isAr);
                          if (ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  guestCount > 0
                                      ? (s.isAr
                                          ? (guestCount == 1
                                              ? 'أهلاً بك! تم نقل تصميمك من الجهاز إلى حسابك وجاري رفعه سحابياً ☁️✓'
                                              : 'أهلاً بك! تم نقل $guestCount تصاميم من الجهاز إلى حسابك وجاري رفعها سحابياً ☁️✓')
                                          : 'Welcome! Migrating $guestCount device design${guestCount == 1 ? '' : 's'} & uploading to your account ☁️✓')
                                      : (s.isAr
                                          ? 'أهلاً بك! جاري مزامنة مشاريعك سحابياً ☁️'
                                          : 'Welcome! Syncing your projects to the cloud ☁️'),
                                ),
                              ),
                            );
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        isDark ? Colors.white : const Color(0xFF1F1F24),
                    foregroundColor: isDark ? Colors.black87 : Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: auth.isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.3),
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                'G',
                                style: TextStyle(
                                  color: Color(0xFF4285F4),
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              s.isAr
                                  ? 'تسجيل الدخول بحساب Gmail'
                                  : 'Continue with Google',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: auth.isLoading
                          ? null
                          : () {
                              authNotifier.clearError();
                              showEmailAuthSheet(context, startInSignUp: true);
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
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                      label: Text(
                        s.isAr ? 'حساب بالبريد' : 'Email Sign Up',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.2,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: auth.isLoading
                          ? null
                          : () {
                              authNotifier.clearError();
                              showEmailAuthSheet(context, startInSignUp: false);
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary(isDark),
                        side: BorderSide(color: AppColors.borderSubtle(isDark)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.mail_outline_rounded, size: 17),
                      label: Text(
                        s.isAr ? 'دخول بالبريد' : 'Email Sign In',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // ---- SIGNED-IN USER CARD ----
    final syncedCount = sync.syncedProjectIds.length;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF231942), Color(0xFF1A162D)]
              : const [Color(0xFFF5F0FF), Color(0xFFFDF2F8)],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryViolet.withValues(alpha: 0.30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.primaryViolet.withValues(alpha: 0.2),
                backgroundImage:
                    auth.photoUrl != null ? NetworkImage(auth.photoUrl!) : null,
                child: auth.photoUrl == null
                    ? Text(
                        auth.displayName.isNotEmpty
                            ? auth.displayName[0].toUpperCase()
                            : 'W',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                          color: AppColors.primaryViolet,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      auth.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      auth.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: sync.isSyncing
                      ? AppColors.primaryViolet.withValues(alpha: 0.14)
                      : const Color(0xFF10B981).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (sync.isSyncing)
                      const SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      const Icon(
                        Icons.cloud_done_rounded,
                        size: 13,
                        color: Color(0xFF10B981),
                      ),
                    const SizedBox(width: 4),
                    Text(
                      sync.isSyncing
                          ? (s.isAr ? 'مزامنة...' : 'Syncing...')
                          : (s.isAr ? 'متصل' : 'Synced'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: sync.isSyncing
                            ? AppColors.primaryViolet
                            : const Color(0xFF10B981),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark).withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: AppColors.borderSubtle(isDark)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.backup_rounded,
                  size: 17,
                  color: AppColors.primaryViolet,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    sync.isSyncing
                        ? (s.isAr
                            ? 'جاري رفع ومزامنة التصاميم مع Firebase...'
                            : 'Syncing your designs with Firebase...')
                        : '${_formatLastSync(sync.lastSyncedAt, s.isAr)} • '
                            '${s.isAr ? '$syncedCount/$totalProjects مشروع' : '$syncedCount/$totalProjects projects'}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(isDark),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (sync.error != null) ...[
            const SizedBox(height: 8),
            Text(
              s.isAr
                  ? 'ملاحظة المزامنة: تأكد من تفعيل Cloud Firestore وقواعد الأمان.'
                  : 'Sync notice: verify Firestore is enabled and accessible.',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: sync.isSyncing
                      ? null
                      : () async {
                          final ok = await syncNotifier.syncAllNow();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? (s.isAr
                                          ? 'تمت مزامنة جميع مشاريعك بنجاح ✓'
                                          : 'All projects synced to cloud ✓')
                                      : (s.isAr
                                          ? 'تعذّرت المزامنة، تحقق من الاتصال وإعداد Firestore.'
                                          : 'Sync failed, check internet & Firestore rules.'),
                                ),
                              ),
                            );
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryViolet,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.sync_rounded, size: 17),
                  label: Text(
                    s.isAr ? 'مزامنة الآن' : 'Sync Now',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: auth.isLoading
                    ? null
                    : () async {
                        await authNotifier.signOut();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                s.isAr
                                    ? 'تم تسجيل الخروج وإخفاء مشاريع هذا الحساب (محفوظة بأمان على حسابك السحابي ✓).'
                                    : 'Signed out — this account\'s projects are now hidden and safely saved in the cloud ✓.',
                              ),
                            ),
                          );
                        }
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: BorderSide(
                    color: AppColors.danger.withValues(alpha: 0.4),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 16),
                label: Text(
                  s.isAr ? 'خروج' : 'Sign out',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmailAuthBottomSheet extends ConsumerStatefulWidget {
  final bool startInSignUp;

  const _EmailAuthBottomSheet({required this.startInSignUp});

  @override
  ConsumerState<_EmailAuthBottomSheet> createState() =>
      _EmailAuthBottomSheetState();
}

class _EmailAuthBottomSheetState extends ConsumerState<_EmailAuthBottomSheet> {
  late bool _isSignUp;
  bool _obscurePassword = true;
  bool _sendingReset = false;
  String? _localMessage;
  bool _localMessageIsSuccess = false;

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _isSignUp = widget.startInSignUp;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = AppStrings.of(context);
    FocusScope.of(context).unfocus();
    setState(() {
      _localMessage = null;
      _localMessageIsSuccess = false;
    });

    final guestCount =
        ref.read(authProvider).isSignedIn ? 0 : ref.read(projectsProvider).length;
    final notifier = ref.read(authProvider.notifier);
    final bool ok;
    if (_isSignUp) {
      ok = await notifier.signUpWithEmail(
        name: _nameCtrl.text,
        email: _emailCtrl.text,
        password: _passCtrl.text,
        isAr: s.isAr,
      );
    } else {
      ok = await notifier.signInWithEmail(
        email: _emailCtrl.text,
        password: _passCtrl.text,
        isAr: s.isAr,
      );
    }

    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            guestCount > 0
                ? (s.isAr
                    ? (guestCount == 1
                        ? 'تم حفظ ونقل تصميمك من الجهاز إلى حسابك وجاري رفعه سحابياً ☁️✓'
                        : 'تم حفظ ونقل $guestCount تصاميم من الجهاز إلى حسابك وجاري رفعها سحابياً ☁️✓')
                    : 'Migrated $guestCount device design${guestCount == 1 ? '' : 's'} to your account — uploading to cloud ☁️✓')
                : (_isSignUp
                    ? (s.isAr
                        ? 'تم إنشاء حسابك بنجاح! جاري مزامنة مشاريعك سحابياً ☁️'
                        : 'Account created! Syncing your projects to the cloud ☁️')
                    : (s.isAr
                        ? 'أهلاً بعودتك! جاري مزامنة مشاريعك سحابياً ☁️'
                        : 'Welcome back! Syncing your projects to the cloud ☁️')),
          ),
        ),
      );
    }
  }

  Future<void> _resetPassword() async {
    final s = AppStrings.of(context);
    FocusScope.of(context).unfocus();
    setState(() {
      _sendingReset = true;
      _localMessage = null;
    });
    final err = await ref.read(authProvider.notifier).sendPasswordResetEmail(
          email: _emailCtrl.text,
          isAr: s.isAr,
        );
    if (!mounted) return;
    setState(() {
      _sendingReset = false;
      if (err == null) {
        _localMessageIsSuccess = true;
        _localMessage = s.isAr
            ? 'تم إرسال رابط استعادة كلمة المرور إلى بريدك الإلكتروني ✓'
            : 'Password reset link sent to your email ✓';
      } else {
        _localMessageIsSuccess = false;
        _localMessage = err;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = ref.watch(authProvider);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    final String? displayMsg = _localMessage ?? auth.error;
    final bool isSuccessMsg = _localMessage != null && _localMessageIsSuccess;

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
        20 + bottomInset + MediaQuery.paddingOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle(isDark),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Mode toggle: Create Account | Sign In
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        ref.read(authProvider.notifier).clearError();
                        setState(() {
                          _isSignUp = true;
                          _localMessage = null;
                        });
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          gradient:
                              _isSignUp ? AppColors.primaryGradient : null,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          s.isAr ? 'إنشاء حساب جديد' : 'Create Account',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: _isSignUp
                                ? Colors.white
                                : AppColors.textMuted(isDark),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        ref.read(authProvider.notifier).clearError();
                        setState(() {
                          _isSignUp = false;
                          _localMessage = null;
                        });
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          gradient:
                              !_isSignUp ? AppColors.primaryGradient : null,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          s.isAr ? 'تسجيل الدخول' : 'Sign In',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: !_isSignUp
                                ? Colors.white
                                : AppColors.textMuted(isDark),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            if (_isSignUp) ...[
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.isAr ? 'الاسم' : 'Display Name',
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                  filled: true,
                  fillColor: AppColors.chipFill(isDark),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: s.isAr ? 'البريد الإلكتروني' : 'Email Address',
                hintText: 'name@example.com',
                prefixIcon: const Icon(Icons.mail_outline_rounded),
                filled: true,
                fillColor: AppColors.chipFill(isDark),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),

            TextField(
              controller: _passCtrl,
              obscureText: _obscurePassword,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: s.isAr ? 'كلمة المرور' : 'Password',
                hintText: _isSignUp
                    ? (s.isAr ? '6 أحرف على الأقل' : 'At least 6 characters')
                    : null,
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
                filled: true,
                fillColor: AppColors.chipFill(isDark),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),

            if (!_isSignUp) ...[
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: _sendingReset ? null : _resetPassword,
                  child: Text(
                    _sendingReset
                        ? (s.isAr ? 'جاري الإرسال...' : 'Sending...')
                        : (s.isAr
                            ? 'نسيت كلمة المرور؟'
                            : 'Forgot password?'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryViolet,
                    ),
                  ),
                ),
              ),
            ] else
              const SizedBox(height: 14),

            if (displayMsg != null) ...[
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: (isSuccessMsg
                          ? const Color(0xFF10B981)
                          : AppColors.danger)
                      .withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  displayMsg,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isSuccessMsg
                        ? const Color(0xFF10B981)
                        : AppColors.danger,
                  ),
                ),
              ),
            ],

            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: auth.isLoading ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryViolet,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: auth.isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.3,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _isSignUp
                            ? (s.isAr
                                ? 'إنشاء الحساب وحفظ مشاريعي'
                                : 'Create Account & Sync')
                            : (s.isAr ? 'تسجيل الدخول' : 'Sign In'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: Colors.white,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
