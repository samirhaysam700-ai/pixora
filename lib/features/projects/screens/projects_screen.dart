import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/canvas_presets.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../models/project_model.dart';
import '../providers/projects_provider.dart';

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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final projects = ref.watch(projectsProvider);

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
                  Text(
                    s.storageInfo,
                    style: const TextStyle(fontSize: 11, color: AppColors.secondaryTeal),
                  ),
                ],
              ),
              const SizedBox(height: 16),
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
                          return GestureDetector(
                            onTap: () {
                              ref.read(editorProvider.notifier).openProject(p);
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => const EditorScreen()),
                              );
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
                                            if (val == 'rename') {
                                              _showRenameDialog(context, ref, p);
                                            } else if (val == 'dup') {
                                              ref.read(projectsProvider.notifier).duplicate(p.id);
                                            } else if (val == 'del') {
                                              ref.read(projectsProvider.notifier).delete(p.id);
                                            }
                                          },
                                          itemBuilder: (_) => [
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
