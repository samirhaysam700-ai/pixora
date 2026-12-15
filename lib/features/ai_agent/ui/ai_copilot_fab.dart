import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../agent/agent_controller.dart';

/// Lightweight semi-transparent AI Copilot launcher on the editor canvas.
/// Zero infinite animations and zero BackdropFilter passes so weak phones
/// stay silky-smooth at 60 FPS!
class AiCopilotFab extends ConsumerWidget {
  final VoidCallback onTap;

  const AiCopilotFab({super.key, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRunning = ref.watch(
      agentControllerProvider.select((s) => s.isRunning),
    );
    final hasPendingConfirmation = ref.watch(
      agentControllerProvider.select((s) => s.pendingConfirmation != null),
    );
    final isAr = AppStrings.of(context).isAr;

    final bool isIdle = !isRunning && !hasPendingConfirmation;
    final double targetOpacity = hasPendingConfirmation
        ? 1.0
        : (isRunning ? 0.92 : 0.72);
    final double fillAlpha = hasPendingConfirmation
        ? 0.96
        : (isRunning ? 0.88 : 0.76);

    return AnimatedOpacity(
      opacity: targetOpacity,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: GestureDetector(
        onTap: onTap,
        child: Tooltip(
          message: isAr ? 'المساعد الذكي AI Copilot' : 'AI Copilot',
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppColors.primaryViolet.withValues(alpha: fillAlpha),
                  AppColors.primaryPink.withValues(alpha: fillAlpha),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: Colors.white.withValues(alpha: isIdle ? 0.36 : 0.55),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: (hasPendingConfirmation
                          ? AppColors.primaryPink
                          : AppColors.primaryViolet)
                      .withValues(alpha: isIdle ? 0.22 : 0.36),
                  blurRadius: isIdle ? 10 : 14,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasPendingConfirmation)
                  const Icon(
                    Icons.shield_rounded,
                    color: Colors.white,
                    size: 18,
                  )
                else if (isRunning)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                else
                  const Icon(
                    Icons.auto_awesome_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                const SizedBox(width: 6),
                Text(
                  hasPendingConfirmation
                      ? (isAr ? 'طلب إذن' : 'Approve?')
                      : isRunning
                          ? (isAr ? 'يعمل...' : 'Working...')
                          : (isAr ? 'مساعد AI' : 'AI Copilot'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.2,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.2,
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
