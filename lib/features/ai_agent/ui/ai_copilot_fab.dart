import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../agent/agent_controller.dart';

/// Floating glowing violet-to-pink AI Copilot launcher on the editor canvas.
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
    final isAr = AppStrings.of(context).isAr;

    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, child) {
        final glow = 0.34 + _pulseCtrl.value * 0.24;
        return GestureDetector(
          onTap: widget.onTap,
          child: Tooltip(
            message: isAr ? 'المساعد الذكي AI Copilot' : 'AI Copilot',
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                gradient: AppColors.primaryGradient,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.38),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryViolet.withValues(alpha: glow),
                    blurRadius: 18,
                    spreadRadius: 1,
                    offset: const Offset(0, 5),
                  ),
                  BoxShadow(
                    color: AppColors.primaryPink.withValues(alpha: glow * 0.8),
                    blurRadius: 14,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: child,
            ),
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isRunning)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white,
              ),
            )
          else
            const Icon(
              Icons.auto_awesome_rounded,
              color: Colors.white,
              size: 19,
            ),
          const SizedBox(width: 6),
          Text(
            isRunning
                ? (isAr ? 'يعمل...' : 'Working...')
                : (isAr ? 'مساعد AI' : 'AI Copilot'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}
