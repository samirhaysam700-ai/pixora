import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/effect_state.dart';
import '../../providers/editor_provider.dart';

class EffectsPanel extends ConsumerStatefulWidget {
  const EffectsPanel({super.key});

  @override
  ConsumerState<EffectsPanel> createState() => _EffectsPanelState();
}

class _EffectsPanelState extends ConsumerState<EffectsPanel> {
  String _selectedFx = 'glitch';

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fx = ref.watch(editorProvider.select((e) => e.effects));
    final notifier = ref.read(editorProvider.notifier);

    final fxList = [
      ('gaussian', s.fxGaussian, Icons.blur_on_rounded, fx.blurType == BlurEffectType.gaussian),
      ('motion', s.fxMotion, Icons.blur_linear_rounded, fx.blurType == BlurEffectType.motion),
      ('radial', s.fxRadial, Icons.blur_circular_rounded, fx.blurType == BlurEffectType.radial),
      ('glitch', s.fxGlitch, Icons.broken_image_outlined, fx.glitch > 0.01),
      ('duotone', s.fxDuotone, Icons.contrast_rounded, fx.duotoneEnabled),
      ('halftone', s.fxHalftone, Icons.grain_rounded, fx.halftone > 0.01),
      ('doubleExp', s.fxDoubleExp, Icons.filter_b_and_w_rounded, fx.doubleExposure > 0.01),
      ('lightLeak', s.fxLightLeak, Icons.flare_rounded, fx.lightLeak > 0.01),
      ('dust', s.fxDust, Icons.auto_awesome_outlined, fx.overlayType == OverlayEffectType.dust),
      ('bokeh', s.fxBokeh, Icons.lens_blur_rounded, fx.overlayType == OverlayEffectType.bokeh),
      ('rain', s.fxRain, Icons.water_drop_outlined, fx.overlayType == OverlayEffectType.rain),
      ('mirror', s.fxMirror, Icons.flip_rounded, fx.mirrorHorizontal || fx.mirrorVertical),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildActiveSlider(fx, notifier, s),
        const SizedBox(height: 6),
        SizedBox(
          height: 68,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: fxList.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final item = fxList[idx];
              final selected = _selectedFx == item.$1;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _selectedFx = item.$1);
                  _activateEffect(item.$1, fx, notifier);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 74,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: selected ? AppColors.primaryGradient : null,
                    color: selected ? null : AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: item.$4 && !selected
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        item.$3,
                        size: 19,
                        color: selected
                            ? Colors.white
                            : AppColors.textPrimary(isDark),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? Colors.white
                              : AppColors.textPrimary(isDark),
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
    );
  }

  void _activateEffect(String id, EffectState fx, EditorNotifier notifier) {
    switch (id) {
      case 'gaussian':
        notifier.setEffects(
          fx.copyWith(
            blurType: BlurEffectType.gaussian,
            blurAmount: fx.blurAmount == 0 ? 0.35 : fx.blurAmount,
          ),
          commit: true,
        );
      case 'motion':
        notifier.setEffects(
          fx.copyWith(
            blurType: BlurEffectType.motion,
            blurAmount: fx.blurAmount == 0 ? 0.35 : fx.blurAmount,
          ),
          commit: true,
        );
      case 'radial':
        notifier.setEffects(
          fx.copyWith(
            blurType: BlurEffectType.radial,
            blurAmount: fx.blurAmount == 0 ? 0.35 : fx.blurAmount,
          ),
          commit: true,
        );
      case 'duotone':
        notifier.setEffects(fx.copyWith(duotoneEnabled: !fx.duotoneEnabled), commit: true);
      case 'dust':
        notifier.setEffects(
          fx.copyWith(
            overlayType: fx.overlayType == OverlayEffectType.dust
                ? OverlayEffectType.none
                : OverlayEffectType.dust,
          ),
          commit: true,
        );
      case 'bokeh':
        notifier.setEffects(
          fx.copyWith(
            overlayType: fx.overlayType == OverlayEffectType.bokeh
                ? OverlayEffectType.none
                : OverlayEffectType.bokeh,
          ),
          commit: true,
        );
      case 'rain':
        notifier.setEffects(
          fx.copyWith(
            overlayType: fx.overlayType == OverlayEffectType.rain
                ? OverlayEffectType.none
                : OverlayEffectType.rain,
          ),
          commit: true,
        );
      case 'mirror':
        notifier.setEffects(
          fx.copyWith(mirrorHorizontal: !fx.mirrorHorizontal),
          commit: true,
        );
      default:
        break;
    }
  }

  Widget _buildActiveSlider(EffectState fx, EditorNotifier notifier, AppStrings s) {
    double value = 0;
    ValueChanged<double> onChange = (_) {};

    switch (_selectedFx) {
      case 'gaussian':
      case 'motion':
      case 'radial':
        value = fx.blurAmount;
        onChange = (v) => notifier.setEffects(fx.copyWith(blurAmount: v));
      case 'glitch':
        value = fx.glitch;
        onChange = (v) => notifier.setEffects(fx.copyWith(glitch: v));
      case 'duotone':
        value = fx.duotoneStrength;
        onChange = (v) =>
            notifier.setEffects(fx.copyWith(duotoneEnabled: true, duotoneStrength: v));
      case 'halftone':
        value = fx.halftone;
        onChange = (v) => notifier.setEffects(fx.copyWith(halftone: v));
      case 'doubleExp':
        value = fx.doubleExposure;
        onChange = (v) => notifier.setEffects(fx.copyWith(doubleExposure: v));
      case 'lightLeak':
        value = fx.lightLeak;
        onChange = (v) => notifier.setEffects(fx.copyWith(lightLeak: v));
      case 'dust':
      case 'bokeh':
      case 'rain':
        value = fx.overlayOpacity;
        onChange = (v) => notifier.setEffects(fx.copyWith(overlayOpacity: v));
      case 'mirror':
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ChoiceChip(
              label: const Text('Mirror H'),
              selected: fx.mirrorHorizontal,
              onSelected: (v) =>
                  notifier.setEffects(fx.copyWith(mirrorHorizontal: v), commit: true),
            ),
            const SizedBox(width: 10),
            ChoiceChip(
              label: const Text('Mirror V'),
              selected: fx.mirrorVertical,
              onSelected: (v) =>
                  notifier.setEffects(fx.copyWith(mirrorVertical: v), commit: true),
            ),
            const SizedBox(width: 10),
            TextButton(
              onPressed: () => notifier.setEffects(const EffectState(), commit: true),
              child: Text(s.reset),
            ),
          ],
        );
    }

    return Row(
      children: [
        Text(
          '${(value * 100).round()}%',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.secondaryTeal,
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(0.0, 1.0),
            min: 0.0,
            max: 1.0,
            onChangeStart: (_) => notifier.beginTransientEdit(),
            onChanged: onChange,
            onChangeEnd: (_) => notifier.commitTransientEdit('Effect $_selectedFx'),
          ),
        ),
        TextButton(
          onPressed: () => notifier.setEffects(const EffectState(), commit: true),
          child: Text(s.reset, style: const TextStyle(fontSize: 11.5)),
        ),
      ],
    );
  }
}
