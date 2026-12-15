import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../agent/agent_controller.dart';

/// Floating semi-transparent glassmorphic AI Copilot launcher on the editor canvas.
class AiCopilotFab extends ConsumerStatefulWidget {
  final VoidCallback onTap;

  const AiCopilotFab({super.key, required this.onTap});

  @override
  ConsumerState<AiCopilotFab> createState() => _AiCopilotFabState();
}

class _AiCopilotFabState extends ConsumerState<AiCopilotFab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
        : (isRunning ? 0.90 : 0.68);
    final double fillAlpha = hasPendingConfirmation
        ? 0.95
        : (isRunning ? 0.84 : 0.62);

    return AnimatedOpacity(
      opacity: targetOpacity,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      child: AnimatedBuilder(
        animation: _pulseCtrl,
        builder: (_, child) {
          final baseGlow = isIdle ? 0.16 : 0.34;
          final glow = baseGlow + _pulseCtrl.value * (isIdle ? 0.12 : 0.24);
          return GestureDetector(
            onTap: widget.onTap,
            child: Tooltip(
              message: isAr ? 'المساعد الذكي AI Copilot' : 'AI Copilot',
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  boxShadow: [
                    BoxShadow(
                      color: (hasPendingConfirmation
                              ? AppColors.primaryPink
                              : AppColors.primaryViolet)
                          .withValues(alpha: glow),
                      blurRadius: isIdle ? 12 : 18,
                      spreadRadius: isIdle ? 0 : 1,
                      offset: const Offset(0, 4),
                    ),
                    BoxShadow(
                      color: AppColors.primaryPink.withValues(alpha: glow * 0.7),
                      blurRadius: isIdle ? 10 : 14,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            AppColors.primaryViolet
                                .withValues(alpha: fillAlpha),
                            AppColors.primaryPink.withValues(alpha: fillAlpha),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: Colors.white
                              .withValues(alpha: isIdle ? 0.32 : 0.48),
                          width: 1.1,
                        ),
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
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
    );
  }
}
