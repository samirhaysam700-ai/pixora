import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../shared/widgets/glass_panel.dart';
import '../collage/widgets/size_and_collage_sheet.dart';
import '../editor/providers/editor_provider.dart';
import '../editor/screens/editor_screen.dart';
import '../projects/data/atomic_project_storage.dart';
import '../projects/providers/projects_provider.dart';
import '../projects/screens/projects_screen.dart';
import '../templates/screens/templates_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _index = 0;
  bool _checkedRestore = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hydrateAndAutoRestore());
  }

  Future<void> _hydrateAndAutoRestore() async {
    if (_checkedRestore) return;
    _checkedRestore = true;
    await ref.read(projectsProvider.notifier).hydrateFromDisk();
    final session = await AtomicProjectStorage.loadLastSession();
    if (!mounted || session == null) return;

    // Automatically restore last active editing session if app was closed mid-edit
    if (session.activeInEditor) {
      ref.read(editorProvider.notifier).openProject(session.project);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    }
  }

  void _openCreateSheet() {
    HapticFeedback.mediumImpact();
    final s = AppStrings.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              s.createNew,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                _sheetOption(
                  Icons.photo_library_outlined,
                  s.editPhoto,
                  AppColors.primaryViolet,
                  () async {
                    Navigator.pop(ctx);
                    final picker = ImagePicker();
                    final picked = await picker.pickImage(
                      source: ImageSource.gallery,
                      maxWidth: 1800,
                      maxHeight: 1800,
                      imageQuality: 92,
                    );
                    if (picked == null) return;
                    ref.read(editorProvider.notifier).startFromPhoto(
                          previewPath: picked.path,
                          fullResPath: picked.path,
                        );
                    if (mounted) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const EditorScreen()),
                      );
                    }
                  },
                ),
                const SizedBox(width: 10),
                _sheetOption(
                  Icons.aspect_ratio_rounded,
                  s.blankCanvas,
                  AppColors.primaryPink,
                  () {
                    Navigator.pop(ctx);
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => const SizeAndCollageSheet(collageMode: false),
                    );
                  },
                ),
                const SizedBox(width: 10),
                _sheetOption(
                  Icons.grid_view_rounded,
                  s.collage,
                  AppColors.secondaryTeal,
                  () {
                    Navigator.pop(ctx);
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => const SizeAndCollageSheet(collageMode: true),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetOption(
    IconData icon,
    String label,
    Color accent,
    VoidCallback onTap,
  ) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Column(
            children: [
              Icon(icon, size: 28, color: accent),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final pages = [
      HomeScreen(
        onOpenTemplatesTab: () => setState(() => _index = 1),
        onOpenProjectsTab: () => setState(() => _index = 2),
      ),
      const TemplatesScreen(),
      const ProjectsScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: GlassPanel(
            borderRadius: AppSpacing.pillRadius,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _navItem(Icons.home_rounded, s.navHome, 0),
                _navItem(Icons.dashboard_customize_outlined, s.navTemplates, 1),
                GestureDetector(
                  onTap: _openCreateSheet,
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      gradient: AppColors.primaryGradient,
                      shape: BoxShape.circle,
                      boxShadow: AppColors.primaryGlow(opacity: 0.5, blur: 18),
                    ),
                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
                  ),
                ),
                _navItem(Icons.folder_outlined, s.navProjects, 2),
                _navItem(Icons.settings_outlined, s.navProfile, 3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(IconData icon, String label, int idx) {
    final active = _index == idx;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _index = idx);
      },
      child: SizedBox(
        width: 60,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: active ? AppColors.secondaryTeal : AppColors.darkMutedText,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                color: active ? AppColors.secondaryTeal : AppColors.darkMutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
