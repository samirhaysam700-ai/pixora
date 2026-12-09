import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/glass_panel.dart';
import '../../shared/widgets/gradient_button.dart';
import '../home/main_shell.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController();
  late final AnimationController _floatCtrl;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  void _finish() {
    ref.read(appSettingsProvider.notifier).completeOnboarding();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const MainShell()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pages = [
      (s.onboard1Title, s.onboard1Body, Icons.auto_awesome_rounded, AppColors.primaryViolet),
      (s.onboard2Title, s.onboard2Body, Icons.layers_rounded, AppColors.primaryPink),
      (s.onboard3Title, s.onboard3Body, Icons.rocket_launch_rounded, AppColors.secondaryTeal),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Top bar: language switch + Skip
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref.read(appSettingsProvider.notifier).toggleLocale();
                    },
                    child: GlassPanel(
                      borderRadius: 99,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      child: Text(
                        s.isAr ? 'EN' : 'العربية',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                      ),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _finish,
                    child: Text(
                      s.skip,
                      style: TextStyle(color: AppColors.textMuted(isDark)),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: pages.length,
                onPageChanged: (idx) => setState(() => _page = idx),
                itemBuilder: (_, idx) {
                  final item = pages[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedBuilder(
                          animation: _floatCtrl,
                          builder: (_, child) {
                            final dy = math.sin(_floatCtrl.value * math.pi) * 10;
                            return Transform.translate(
                              offset: Offset(0, -dy),
                              child: child,
                            );
                          },
                          child: _IllustrationOrb(
                            icon: item.$3,
                            accent: item.$4,
                            pageIndex: idx,
                          ),
                        ),
                        const SizedBox(height: 36),
                        Text(
                          item.$1,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          item.$2,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: AppColors.textMuted(isDark),
                                height: 1.55,
                              ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

            // Page indicator + CTA
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
              child: Row(
                children: [
                  Row(
                    children: List.generate(pages.length, (i) {
                      final active = i == _page;
                      return AnimatedContainer(
                        duration: AppSpacing.normalAnim,
                        margin: const EdgeInsets.only(right: 6),
                        width: active ? 28 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          gradient: active ? AppColors.primaryGradient : null,
                          color: active ? null : AppColors.borderSubtle(isDark),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      );
                    }),
                  ),
                  const Spacer(),
                  GradientButton(
                    label: _page == pages.length - 1 ? s.getStarted : s.next,
                    icon: _page == pages.length - 1
                        ? Icons.auto_awesome_rounded
                        : Icons.arrow_forward_rounded,
                    onTap: () {
                      if (_page < pages.length - 1) {
                        _pageController.nextPage(
                          duration: AppSpacing.slowAnim,
                          curve: Curves.easeOutCubic,
                        );
                      } else {
                        _finish();
                      }
                    },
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

class _IllustrationOrb extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final int pageIndex;

  const _IllustrationOrb({
    required this.icon,
    required this.accent,
    required this.pageIndex,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 240,
      height: 240,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 210,
            height: 210,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  accent.withValues(alpha: 0.35),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          GlassPanel(
            width: 152,
            height: 152,
            borderRadius: 42,
            child: Center(
              child: Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: AppColors.primaryGlow(opacity: 0.48),
                ),
                child: Icon(icon, size: 42, color: Colors.white),
              ),
            ),
          ),
          // Floating accent badges
          Positioned(
            top: 24,
            right: 26,
            child: GlassPanel(
              borderRadius: 16,
              padding: const EdgeInsets.all(10),
              child: Icon(
                pageIndex == 0
                    ? Icons.tune_rounded
                    : pageIndex == 1
                        ? Icons.title_rounded
                        : Icons.hd_rounded,
                size: 18,
                color: AppColors.secondaryTeal,
              ),
            ),
          ),
          Positioned(
            bottom: 24,
            left: 22,
            child: GlassPanel(
              borderRadius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                pageIndex == 0
                    ? '60 FPS'
                    : pageIndex == 1
                        ? '95+ Fonts'
                        : '4K Export',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary(
                    Theme.of(context).brightness == Brightness.dark,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
