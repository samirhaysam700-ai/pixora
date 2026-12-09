import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/pixora_logo.dart';
import '../home/main_shell.dart';
import 'onboarding_screen.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _scale = CurvedAnimation(parent: _controller, curve: Curves.easeOutBack);
    _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    _controller.forward();

    Future<void>.delayed(const Duration(milliseconds: 1650), _navigateNext);
  }

  void _navigateNext() {
    if (!mounted) return;
    final seen = ref.read(appSettingsProvider).onboardingSeen;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (_, __, ___) =>
            seen ? const MainShell() : const OnboardingScreen(),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Soft pastel wash in Light Mode / ambient glow in Dark Mode
          if (!isDark)
            Container(
              decoration: const BoxDecoration(
                gradient: AppColors.homePastelWashLight,
              ),
            ),
          Positioned(
            top: -80,
            right: -60,
            child: _glowOrb(
              260,
              AppColors.primaryViolet.withValues(alpha: isDark ? 0.25 : 0.14),
            ),
          ),
          Positioned(
            bottom: -90,
            left: -60,
            child: _glowOrb(
              280,
              AppColors.secondaryTeal.withValues(alpha: isDark ? 0.20 : 0.14),
            ),
          ),
          Center(
            child: FadeTransition(
              opacity: _fade,
              child: ScaleTransition(
                scale: _scale,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Hero(
                      tag: 'pixora_logo',
                      child: PixoraLogo(size: 96),
                    ),
                    const SizedBox(height: 22),
                    ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (b) => AppColors.primaryGradient.createShader(b),
                      child: Text(
                        s.appName,
                        style: const TextStyle(
                          fontSize: 36,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.tagline,
                      style: TextStyle(
                        color: AppColors.textMuted(isDark),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _glowOrb(double size, Color color) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [color, Colors.transparent]),
      ),
    );
  }
}
