import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app.dart';
import 'features/editor/providers/custom_fonts_provider.dart';
import 'features/projects/data/atomic_project_storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  // Initialize Hive & crash-safe two-phase atomic project storage
  await Hive.initFlutter();
  await Hive.openBox('pixora_settings');
  await Hive.openBox<String>('pixora_projects');
  await Hive.openBox<String>('pixora_custom_filters');
  await Hive.openBox<String>('warda_custom_assets');
  await Hive.openBox<String>(CustomFontsNotifier.boxName);
  await CustomFontsNotifier.preloadAllOnStartup();
  await AtomicProjectStorage.initialize();

  runApp(const ProviderScope(child: PixoraApp()));
}
