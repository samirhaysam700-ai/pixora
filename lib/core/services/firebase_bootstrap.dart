import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Initializes Firebase safely on startup.
/// - On Android, reads `android/app/google-services.json` automatically.
/// - On Windows/Desktop, supplies explicit `FirebaseOptions` for `warda-editor`.
/// If initialization fails (e.g., missing config), the app continues smoothly
/// in full offline mode and reports `isReady == false` to the Account UI.
class FirebaseBootstrap {
  FirebaseBootstrap._();

  static bool _isReady = false;
  static String? _initError;

  static bool get isReady => _isReady;
  static String? get initError => _initError;

  static const FirebaseOptions _desktopOptions = FirebaseOptions(
    apiKey: 'AIzaSyArfemgWOymEuqpvIuPIFtsXc7zF_alzE8',
    appId: '1:502105063573:android:4f5a9138bd278991405b9c',
    messagingSenderId: '502105063573',
    projectId: 'warda-editor',
    storageBucket: 'warda-editor.firebasestorage.app',
  );

  static Future<bool> initializeSafely() async {
    if (_isReady) return true;
    try {
      if (Firebase.apps.isEmpty) {
        if (!kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
          await Firebase.initializeApp(options: _desktopOptions);
        } else {
          await Firebase.initializeApp();
        }
      }
      // Enable generous offline Firestore persistence so synced designs
      // remain fast and accessible even with flaky connectivity.
      try {
        FirebaseFirestore.instance.settings = const Settings(
          persistenceEnabled: true,
          cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
        );
      } catch (_) {}
      _isReady = true;
      _initError = null;
      return true;
    } catch (e) {
      _isReady = false;
      _initError = e.toString();
      debugPrint('FirebaseBootstrap: running in offline mode ($e)');
      return false;
    }
  }
}
