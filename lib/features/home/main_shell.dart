import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/services/incoming_file_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/image_helper.dart';
import '../../core/theme/app_spacing.dart';
import '../collage/widgets/size_and_collage_sheet.dart';
import '../editor/providers/editor_provider.dart';
import '../editor/screens/editor_screen.dart';
import '../projects/data/atomic_project_storage.dart';
import '../projects/providers/projects_provider.dart';
import '../projects/screens/projects_screen.dart';
import '../tools/screens/tools_hub_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

/// Clean Canva-inspired root navigation shell:
/// Crisp flat white (or dark slate) bottom navigation bar with hairline border
/// + floating violet (+) Quick Create action button.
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
    if (!mounted) return;

    // If the user opened a .pdf or .warda file directly from WhatsApp/Files, open that first!
    final openedExternal =
        await IncomingFileService.attachAndCheckInitial(context, ref);
    if (openedExternal || !mounted) return;

    final session = await AtomicProjectStorage.loadLastSession();
    if (!mounted || session == null) return;

    if (session.activeInEditor) {
      ref.read(editorProvider.notifier).openProject(session.project);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    }
  }

  void _openCreateSheet() {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 30),
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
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
            Text(
              s.createNew,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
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
                    );
                    if (picked == null) return;
                    final dim = await ImageHelper.readImageDimensions(picked.path);
                    ref.read(editorProvider.notifier).startFromPhoto(
                          previewPath: picked.path,
                          fullResPath: picked.path,
                          width: dim.width,
                          height: dim.height,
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
                  AppColors.primaryBlue,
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
            color: accent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.25)),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pages = [
      HomeScreen(
        onOpenProjectsTab: () => setState(() => _index = 2),
        onOpenToolsTab: () => setState(() => _index = 1),
      ),
      const ToolsHubScreen(),
      const ProjectsScreen(),
      const ProfileScreen(),
    ];
    final safeIndex = _index.clamp(0, pages.length - 1);

    return Scaffold(
      body: IndexedStack(index: safeIndex, children: pages),
      floatingActionButton: FloatingActionButton(
        onPressed: _openCreateSheet,
        backgroundColor: AppColors.primaryViolet,
        foregroundColor: Colors.white,
        elevation: 6,
        shape: const CircleBorder(),
        child: const Icon(Icons.add_rounded, size: 30),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: AppColors.cardSurface(isDark),
          border: Border(
            top: BorderSide(color: AppColors.borderSubtle(isDark), width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 62,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _navItem(Icons.home_rounded, Icons.home_outlined, s.navHome, 0, isDark),
                _navItem(Icons.handyman_rounded, Icons.handyman_outlined,
                    s.isAr ? 'أدوات' : 'Tools', 1, isDark),
                _navItem(Icons.folder_rounded, Icons.folder_outlined,
                    s.isAr ? 'تصاميمك' : s.navProjects, 2, isDark),
                _navItem(Icons.settings_rounded, Icons.settings_outlined,
                    s.navProfile, 3, isDark),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(
    IconData activeIcon,
    IconData inactiveIcon,
    String label,
    int idx,
    bool isDark,
  ) {
    final active = _index == idx;
    final color = active ? AppColors.primaryViolet : AppColors.textMuted(isDark);
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _index = idx);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(active ? activeIcon : inactiveIcon, size: 23, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
