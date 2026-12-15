import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/account_cloud_widgets.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/project_model.dart';
import '../providers/projects_provider.dart';
import '../services/cloud_sync_service.dart';
import '../services/collaboration_service.dart';
import '../services/project_share_service.dart';
import '../widgets/share_collaborate_sheet.dart';

class ProjectsScreen extends ConsumerWidget {
  const ProjectsScreen({super.key});

  Future<void> _showRenameDialog(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final s = AppStrings.of(context);
    final ctrl = TextEditingController(text: project.name);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.rename),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (next != null && next.trim().isNotEmpty) {
      await ref.read(projectsProvider.notifier).rename(project.id, next.trim());
    }
  }

  Future<void> _openSharedProject(
    BuildContext context,
    WidgetRef ref,
    SharedProjectSummary summary,
  ) async {
    final s = AppStrings.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    try {
      final proj = await CollaborationService.fetchSharedProjectFull(summary.id);
      if (context.mounted) Navigator.pop(context);
      if (proj == null || !context.mounted) return;
      await ref
          .read(projectsProvider.notifier)
          .upsert(proj, activeInEditor: true, syncToCloud: false);
      if (!context.mounted) return;
      ref.read(editorProvider.notifier).openProject(proj);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.isAr ? 'تعذّر فتح التصميم المشترك: $e' : '$e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final projects = ref.watch(projectsProvider);
    final auth = ref.watch(authProvider);
    final sync = ref.watch(cloudSyncProvider);
    final collab = ref.watch(collaborationProvider);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    s.navProjects,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => ProjectShareService.pickAndImportWardaFile(
                      context,
                      ref,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      margin: const EdgeInsetsDirectional.only(end: 6),
                      decoration: BoxDecoration(
                        color: AppColors.chipFill(isDark),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: AppColors.borderSubtle(isDark),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.file_download_outlined,
                            size: 15,
                            color: AppColors.textPrimary(isDark),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            s.isAr ? 'استيراد' : 'Import',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      if (!auth.isSignedIn) {
                        showAccountCloudSheet(context);
                      } else if (!sync.isSyncing) {
                        ref.read(cloudSyncProvider.notifier).syncAllNow();
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: auth.isSignedIn
                            ? const Color(0xFF10B981).withValues(alpha: 0.13)
                            : AppColors.primaryViolet.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: auth.isSignedIn
                              ? const Color(0xFF10B981).withValues(alpha: 0.35)
                              : AppColors.primaryViolet.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (sync.isSyncing)
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            Icon(
                              auth.isSignedIn
                                  ? Icons.cloud_done_rounded
                                  : Icons.cloud_upload_outlined,
                              size: 15,
                              color: auth.isSignedIn
                                  ? const Color(0xFF10B981)
                                  : AppColors.primaryViolet,
                            ),
                          const SizedBox(width: 5),
                          Text(
                            sync.isSyncing
                                ? (s.isAr ? 'مزامنة...' : 'Syncing...')
                                : auth.isSignedIn
                                    ? (s.isAr ? 'متزامن' : 'Synced')
                                    : (s.isAr ? 'حفظ سحابي' : 'Cloud Sync'),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: auth.isSignedIn
                                  ? const Color(0xFF10B981)
                                  : AppColors.primaryViolet,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const CollaborationInvitesBanner(),
              if (collab.sharedProjects.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.groups_rounded,
                          size: 18, color: AppColors.primaryViolet),
                      const SizedBox(width: 6),
                      Text(
                        s.isAr
                            ? 'تصاميم مشتركة مباشرة (${collab.sharedProjects.length})'
                            : 'Shared Live Designs (${collab.sharedProjects.length})',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 118,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: collab.sharedProjects.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, idx) {
                      final sp = collab.sharedProjects[idx];
                      final thumb = collab.sharedThumbPaths[sp.id];
                      return GestureDetector(
                        onTap: () => _openSharedProject(context, ref, sp),
                        child: Container(
                          width: 158,
                          decoration: BoxDecoration(
                            color: AppColors.cardSurface(isDark),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (thumb != null &&
                                        File(thumb).existsSync())
                                      Image.file(
                                        File(thumb),
                                        cacheWidth: 380,
                                        gaplessPlayback: true,
                                        fit: BoxFit.cover,
                                      )
                                    else
                                      Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [
                                              Color(sp.accentColor),
                                              AppColors.primaryViolet,
                                            ],
                                          ),
                                        ),
                                      ),
                                    Positioned(
                                      top: 6,
                                      right: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.black
                                              .withValues(alpha: 0.62),
                                          borderRadius:
                                              BorderRadius.circular(99),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.group_rounded,
                                                size: 11, color: Colors.white),
                                            const SizedBox(width: 3),
                                            Text(
                                              '${sp.members.length}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(8, 5, 8, 6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sp.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                    if (sp.lastEditedByName != null)
                                      Text(
                                        s.isAr
                                            ? 'آخر تعديل: ${sp.lastEditedByName}'
                                            : 'Edited by ${sp.lastEditedByName}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          color: AppColors.textMuted(isDark),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Expanded(
                child: projects.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_open_rounded,
                              size: 56,
                              color: AppColors.textMuted(isDark).withValues(alpha: 0.45),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              s.noProjects,
                              style: TextStyle(color: AppColors.textMuted(isDark)),
                            ),
                          ],
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.only(bottom: 110),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.85,
                        ),
                        itemCount: projects.length,
                        itemBuilder: (_, idx) {
                          final p = projects[idx];
                          final isCloudLazy =
                              CloudSyncService.hasPendingCloudAssets(p);
                          return GestureDetector(
                            onTap: () {
                              openProjectWithCloudHydration(context, ref, p);
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.cardSurface(isDark),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.borderSubtle(isDark),
                                ),
                                boxShadow: isDark
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.04),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        if (p.thumbnailPath != null &&
                                            File(p.thumbnailPath!).existsSync())
                                          Image.file(
                                            File(p.thumbnailPath!),
                                            key: ValueKey(
                                                '${p.id}_${p.updatedAt.millisecondsSinceEpoch}'),
                                            cacheWidth: 380,
                                            gaplessPlayback: true,
                                            fit: BoxFit.cover,
                                          )
                                        else
                                          Container(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                colors: [
                                                  Color(p.accentColor),
                                                  AppColors.primaryViolet
                                                      .withValues(alpha: 0.7),
                                                ],
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                              ),
                                            ),
                                          ),
                                        Positioned(
                                          bottom: 8,
                                          left: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 7, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: 0.58),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              CanvasPresets.formatCm(
                                                p.canvasWidth,
                                                p.canvasHeight,
                                                s.isAr,
                                              ),
                                              textDirection: TextDirection.ltr,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 10,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (auth.isSignedIn &&
                                            (sync.syncedProjectIds
                                                    .contains(p.id) ||
                                                isCloudLazy))
                                          Positioned(
                                            top: 8,
                                            right: 8,
                                            child: Container(
                                              padding: const EdgeInsets.all(4),
                                              decoration: BoxDecoration(
                                                color: Colors.black
                                                    .withValues(alpha: 0.55),
                                                shape: BoxShape.circle,
                                              ),
                                              child: Icon(
                                                isCloudLazy
                                                    ? Icons
                                                        .cloud_download_outlined
                                                    : Icons.cloud_done_rounded,
                                                size: 13,
                                                color: isCloudLazy
                                                    ? const Color(0xFF38BDF8)
                                                    : const Color(0xFF34D399),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            p.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                        PopupMenuButton<String>(
                                          iconSize: 18,
                                          onSelected: (val) {
                                            if (val == 'share_project') {
                                              showShareCollaborateSheet(
                                                  context, ref, p);
                                            } else if (val == 'rename') {
                                              _showRenameDialog(context, ref, p);
                                            } else if (val == 'dup') {
                                              ref.read(projectsProvider.notifier).duplicate(p.id);
                                            } else if (val == 'del') {
                                              ref.read(projectsProvider.notifier).delete(p.id);
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            PopupMenuItem(
                                              value: 'share_project',
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons.share_rounded,
                                                    size: 16,
                                                    color: AppColors
                                                        .primaryViolet,
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Text(
                                                    s.isAr
                                                        ? 'مشاركة وتعاون 👥'
                                                        : 'Share & Collaborate',
                                                  ),
                                                ],
                                              ),
                                            ),
                                            PopupMenuItem(value: 'rename', child: Text(s.rename)),
                                            PopupMenuItem(value: 'dup', child: Text(s.duplicate)),
                                            PopupMenuItem(
                                              value: 'del',
                                              child: Text(
                                                s.delete,
                                                style: const TextStyle(color: AppColors.danger),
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
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
