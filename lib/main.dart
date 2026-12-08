import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  // Initialize Hive local boxes for settings, editable JSON projects, and custom filters
  await Hive.initFlutter();
  await Hive.openBox('pixora_settings');
  await Hive.openBox<String>('pixora_projects');
  await Hive.openBox<String>('pixora_custom_filters');

  runApp(const ProviderScope(child: PixoraApp()));
}
