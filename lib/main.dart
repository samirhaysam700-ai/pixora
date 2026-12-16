import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app.dart';
import 'core/services/firebase_bootstrap.dart';
import 'features/editor/providers/custom_fonts_provider.dart';
import 'features/editor/services/google_fonts_library_service.dart';
import 'features/pinterest/services/picsart_service.dart';
import 'features/pinterest/services/pinterest_service.dart';
import 'features/pinterest/services/pixabay_service.dart';
import 'features/projects/data/atomic_project_storage.dart';
import 'features/projects/data/project_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Keep decoded image RAM lean so low-end 2-4 GB Android phones stay fast & crash-free!
  PaintingBinding.instance.imageCache.maximumSizeBytes = 56 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 110;

  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));
  }

  // Initialize Firebase safely (falls back cleanly to offline mode if unconfigured)
  await FirebaseBootstrap.initializeSafely();

  // Initialize Hive & crash-safe two-phase atomic project storage
  await Hive.initFlutter();
  await Hive.openBox('pixora_settings');
  await Hive.openBox<String>('pixora_projects');
  await Hive.openBox<String>('pixora_custom_filters');
  await Hive.openBox<String>('warda_custom_assets');
  await Hive.openBox<String>(CustomFontsNotifier.boxName);
  await CustomFontsNotifier.preloadAllOnStartup();

  // Strictly isolate projects per account (guest vs signed-in uid)
  final initialUid =
      FirebaseBootstrap.isReady ? FirebaseAuth.instance.currentUser?.uid : null;
  final initialScope = AtomicProjectStorage.scopeForUid(initialUid);
  await AtomicProjectStorage.initialize(initialScope: initialScope);
  await ProjectRepository.migrateLegacyIfNeeded(initialScope);
  if (initialUid != null) {
    await ProjectRepository().migrateGuestProjectsToScope(initialScope);
  }

  runApp(const ProviderScope(child: PixoraApp()));

  // Defer heavy disk/font preloading & cache cleanup after first frame paints for instant startup!
  unawaited(Future.microtask(() async {
    try {
      await GoogleFontsLibraryService.preloadDownloadedFontsOnStartup();
    } catch (_) {}
    try {
      await _cleanupUnusedPinterestFiles();
    } catch (_) {}
  }));
}

/// Only Favorites are kept offline: delete old Pinterest copies that no saved
/// design uses anymore. Runs before the UI starts so nothing in-flight is touched.
Future<void> _cleanupUnusedPinterestFiles() async {
  try {
    final buf = StringBuffer(await AtomicProjectStorage.readAllRawText());
    void addValues(Iterable<dynamic> values) {
      for (final v in values) {
        buf.writeln(v.toString());
      }
    }

    // Any read failure throws and skips the cleanup entirely (never risk designs).
    addValues(Hive.box('pixora_settings').values);
    addValues(Hive.box<String>('pixora_projects').values);
    addValues(Hive.box<String>('warda_custom_assets').values);
    final referenced = buf.toString();
    await PinterestService.cleanupUnusedDesignFiles(referenced);
    await PicsartService.cleanupUnusedDesignFiles(referenced);
    await PixabayService.cleanupUnusedDesignFiles(referenced);
  } catch (_) {}
}
