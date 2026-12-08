# Pixora — Creative Photo Editing & Graphic Design Studio

Production-grade Flutter (Dart) mobile studio built with Clean Architecture, Riverpod, Arabic (RTL) & English localization, Dark & Light themes, Glassmorphism UI, GLSL Fragment Shaders, 44+ Filters, 20 JSON Templates, 32 Collage Layouts, Full Layer Engine, and Command-Pattern Undo/Redo.

## Architecture
- `lib/core/` — Theme, Glassmorphism tokens, Arabic/English localization, ColorMatrix math, Canvas presets, Image utilities
- `lib/shared/widgets/` — Reusable `GlassPanel`, `GradientButton`, `PixoraLogo`, `ShimmerBox`, `ColorPickerSheet`
- `lib/features/onboarding/` — Animated Splash & 3-page Onboarding
- `lib/features/home/` — Floating glass bottom nav, Home studio hub, Profile & Settings
- `lib/features/editor/` — Infinite canvas, gestures, 12 tool panels, GLSL shader pipeline, AI service layer, Export sheet
- `lib/features/filters/` — 44+ categorized filters + custom saved filters in Hive
- `lib/features/templates/` — JSON-based template schema + 20 built-in templates
- `lib/features/collage/` — 32 interactive grid layouts with drag-to-swap
- `lib/features/projects/` — 10-second Hive JSON autosave & project manager

## Build APK Locally
1. Install Flutter SDK 3.24+ and Java 17.
2. Run:
   ```bash
   flutter pub get
   flutter analyze
   flutter build apk --release
   ```
3. The APK will be generated at `build/app/outputs/flutter-apk/app-release.apk`.

## Build APK via GitHub Actions
Push to `main` (or trigger `Build Pixora APK` from the Actions tab) to automatically analyze, compile, and publish `pixora-release-apk`.
