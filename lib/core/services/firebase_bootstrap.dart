import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Initializes Firebase safely on startup.
/// If `google-services.json` is not bundled yet, the app continues smoothly
/// in full offline mode and reports `isReady == false` to the Account UI.
class FirebaseBootstrap {
  FirebaseBootstrap._();

  static bool _isReady = false;
  static String? _initError;

  static bool get isReady => _isReady;
  static String? get initError => _initError;

  static Future<bool> initializeSafely() async {
    if (_isReady) return true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      // Enable generous offline Firestore persistence so synced designs
      // remain fast and accessible even with flaky mobile connectivity.
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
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
