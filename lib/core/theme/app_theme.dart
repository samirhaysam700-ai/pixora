import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app_colors.dart';
import 'app_spacing.dart';

class AppSettingsState {
  final ThemeMode themeMode;
  final Locale locale;
  final bool onboardingSeen;

  const AppSettingsState({
    this.themeMode = ThemeMode.light,
    this.locale = const Locale('ar'),
    this.onboardingSeen = false,
  });

  AppSettingsState copyWith({
    ThemeMode? themeMode,
    Locale? locale,
    bool? onboardingSeen,
  }) {
    return AppSettingsState(
      themeMode: themeMode ?? this.themeMode,
      locale: locale ?? this.locale,
      onboardingSeen: onboardingSeen ?? this.onboardingSeen,
    );
  }
}

class AppSettingsNotifier extends StateNotifier<AppSettingsState> {
  static const _boxName = 'pixora_settings';

  AppSettingsNotifier() : super(_loadInitial());

  static AppSettingsState _loadInitial() {
    if (!Hive.isBoxOpen(_boxName)) {
      return const AppSettingsState();
    }
    final box = Hive.box(_boxName);
    final isDark = box.get('isDark_v2', defaultValue: false) as bool;
    final lang = box.get('lang', defaultValue: 'ar') as String;
    final seen = box.get('onboardingSeen', defaultValue: false) as bool;
    return AppSettingsState(
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(lang),
      onboardingSeen: seen,
    );
  }

  void toggleTheme() {
    final next = state.themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    state = state.copyWith(themeMode: next);
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box(_boxName).put('isDark_v2', next == ThemeMode.dark);
    }
  }

  void setThemeMode(ThemeMode mode) {
    state = state.copyWith(themeMode: mode);
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box(_boxName).put('isDark_v2', mode == ThemeMode.dark);
    }
  }

  void setLocale(Locale locale) {
    state = state.copyWith(locale: locale);
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box(_boxName).put('lang', locale.languageCode);
    }
  }

  void toggleLocale() {
    setLocale(state.locale.languageCode == 'ar' ? const Locale('en') : const Locale('ar'));
  }

  void completeOnboarding() {
    state = state.copyWith(onboardingSeen: true);
    if (Hive.isBoxOpen(_boxName)) {
      Hive.box(_boxName).put('onboardingSeen', true);
    }
  }
}

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettingsState>((ref) {
  return AppSettingsNotifier();
});

class AppTheme {
  AppTheme._();

  static TextTheme _textTheme(bool isArabic, bool isDark) {
    final base = isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme;
    final textColor = isDark ? AppColors.darkText : AppColors.lightText;
    final muted = isDark ? AppColors.darkMutedText : AppColors.lightMutedText;

    final themed = isArabic
        ? GoogleFonts.cairoTextTheme(base)
        : GoogleFonts.interTextTheme(base);

    return themed.apply(
      bodyColor: textColor,
      displayColor: textColor,
    ).copyWith(
      bodySmall: themed.bodySmall?.copyWith(color: muted),
      labelSmall: themed.labelSmall?.copyWith(color: muted),
    );
  }

  static ThemeData build(Brightness brightness, Locale locale) {
    final isDark = brightness == Brightness.dark;
    final isArabic = locale.languageCode == 'ar';
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final surface = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final elevated = isDark ? AppColors.darkElevated : AppColors.lightElevated;
    final onSurface = isDark ? AppColors.darkText : AppColors.lightText;
    final muted = isDark ? AppColors.darkMutedText : AppColors.lightMutedText;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: bg,
      canvasColor: surface,
      textTheme: _textTheme(isArabic, isDark),
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: AppColors.primaryViolet,
        onPrimary: Colors.white,
        secondary: AppColors.secondaryTeal,
        onSecondary: AppColors.darkBackground,
        tertiary: AppColors.primaryPink,
        onTertiary: Colors.white,
        error: AppColors.danger,
        onError: Colors.white,
        surface: surface,
        onSurface: onSurface,
        surfaceContainerHighest: elevated,
        onSurfaceVariant: muted,
        outline: AppColors.glassBorder(isDark),
      ),
      cardTheme: CardTheme(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppSpacing.sheetRadius),
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.primaryViolet,
        inactiveTrackColor: muted.withValues(alpha: 0.25),
        thumbColor: Colors.white,
        overlayColor: AppColors.primaryViolet.withValues(alpha: 0.2),
        trackHeight: 3.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: onSurface,
        centerTitle: false,
      ),
    );
  }
}
