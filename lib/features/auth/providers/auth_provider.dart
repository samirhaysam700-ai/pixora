import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/constants/app_version.dart';
import '../../../core/services/firebase_bootstrap.dart';

class AuthState {
  final bool isFirebaseReady;
  final bool isLoading;
  final User? user;
  final String? error;

  const AuthState({
    required this.isFirebaseReady,
    this.isLoading = false,
    this.user,
    this.error,
  });

  bool get isSignedIn => user != null;

  String get displayName {
    final u = user;
    if (u == null) return '';
    if (u.displayName != null && u.displayName!.trim().isNotEmpty) {
      return u.displayName!.trim();
    }
    final email = u.email ?? '';
    if (email.contains('@')) return email.split('@').first;
    return 'Warda User';
  }

  String get email => user?.email ?? '';
  String? get photoUrl => user?.photoURL;
  String? get uid => user?.uid;

  AuthState copyWith({
    bool? isFirebaseReady,
    bool? isLoading,
    User? user,
    bool clearUser = false,
    String? error,
    bool clearError = false,
  }) {
    return AuthState(
      isFirebaseReady: isFirebaseReady ?? this.isFirebaseReady,
      isLoading: isLoading ?? this.isLoading,
      user: clearUser ? null : (user ?? this.user),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  StreamSubscription<User?>? _authSub;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: const ['email', 'profile'],
  );

  AuthNotifier()
      : super(
          AuthState(
            isFirebaseReady: FirebaseBootstrap.isReady,
            user: FirebaseBootstrap.isReady
                ? FirebaseAuth.instance.currentUser
                : null,
          ),
        ) {
    if (FirebaseBootstrap.isReady) {
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        state = state.copyWith(
          isFirebaseReady: true,
          user: user,
          clearUser: user == null,
          isLoading: false,
        );
      });
    }
  }

  Future<bool> signInWithGoogle({required bool isAr}) async {
    if (!FirebaseBootstrap.isReady) {
      state = state.copyWith(
        error: isAr
            ? 'لم يتم ربط ملف Firebase (google-services.json) بهذه النسخة بعد.'
            : 'Firebase is not configured in this build yet.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      // Allow picking a different Gmail account smoothly if previously cancelled.
      final googleAccount = await _googleSignIn.signIn();
      if (googleAccount == null) {
        state = state.copyWith(isLoading: false);
        return false;
      }

      final googleAuth = await googleAccount.authentication;
      if (googleAuth.idToken == null && googleAuth.accessToken == null) {
        state = state.copyWith(
          isLoading: false,
          error: isAr
              ? 'تعذّر الحصول على رمز الدخول من Google. تأكد من تفعيل Google Sign-In في Firebase.'
              : 'Could not obtain Google auth tokens. Check Firebase Google Sign-In settings.',
        );
        return false;
      }

      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final userCred =
          await FirebaseAuth.instance.signInWithCredential(credential);
      final user = userCred.user;

      if (user != null) {
        // Save/refresh basic profile metadata in Firestore (non-blocking if offline)
        unawaited(_upsertUserProfile(user));
      }

      state = state.copyWith(
        isLoading: false,
        user: user,
        clearUser: user == null,
        clearError: true,
      );
      return user != null;
    } on PlatformException catch (e) {
      final msg = _friendlyPlatformError(e, isAr: isAr);
      state = state.copyWith(isLoading: false, error: msg);
      return false;
    } on FirebaseAuthException catch (e) {
      final msg = _friendlyFirebaseAuthError(e, isAr: isAr);
      state = state.copyWith(isLoading: false, error: msg);
      return false;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: isAr
            ? 'تعذّر تسجيل الدخول بحساب Gmail، تأكد من الاتصال بالإنترنت وحاول مجدداً.'
            : 'Google Sign-In failed. Check your connection and try again.',
      );
      return false;
    }
  }

  Future<void> signOut() async {
    if (!FirebaseBootstrap.isReady) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {}
    state = state.copyWith(
      isLoading: false,
      clearUser: true,
      clearError: true,
    );
  }

  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<void> _upsertUserProfile(User user) async {
    try {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set(
        {
          'uid': user.uid,
          'email': user.email,
          'displayName': user.displayName,
          'photoUrl': user.photoURL,
          'appVersion': AppVersion.versionName,
          'lastSeenAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    } catch (_) {}
  }

  String _friendlyPlatformError(PlatformException e, {required bool isAr}) {
    final raw = '${e.code} ${e.message ?? ''}'.toLowerCase();
    if (raw.contains('10:') ||
        raw.contains('developer_error') ||
        raw.contains('sign_in_failed')) {
      return isAr
          ? 'خطأ إعداد Google (كود 10): تأكد من إضافة بصمة SHA-1 في Firebase وتحميل ملف google-services.json المحدث.'
          : 'Google Sign-In config error (code 10): Verify SHA-1 fingerprint & google-services.json in Firebase.';
    }
    if (raw.contains('network') || raw.contains('7:')) {
      return isAr
          ? 'لا يوجد اتصال بالإنترنت. تحقق من الشبكة وحاول مجدداً.'
          : 'No internet connection. Please check your network and retry.';
    }
    return isAr
        ? 'تعذّر تسجيل الدخول بـ Google (${e.code}).'
        : 'Google Sign-In error (${e.code}).';
  }

  String _friendlyFirebaseAuthError(
    FirebaseAuthException e, {
    required bool isAr,
  }) {
    switch (e.code) {
      case 'network-request-failed':
        return isAr
            ? 'لا يوجد اتصال بالإنترنت. تحقق من الشبكة وحاول مجدداً.'
            : 'Network error. Please check your connection.';
      case 'operation-not-allowed':
        return isAr
            ? 'يرجى تفعيل تسجيل الدخول بـ Google من لوحة Firebase (Authentication -> Sign-in method).'
            : 'Please enable Google Sign-In in Firebase Console -> Authentication.';
      case 'user-disabled':
        return isAr
            ? 'تم تعطيل هذا الحساب.'
            : 'This account has been disabled.';
      default:
        return isAr
            ? 'فشل تسجيل الدخول: ${e.message ?? e.code}'
            : 'Sign-in failed: ${e.message ?? e.code}';
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier();
});
