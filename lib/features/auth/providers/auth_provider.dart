import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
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
  GoogleSignIn? _googleSignIn;

  GoogleSignIn get _googleClient => _googleSignIn ??= GoogleSignIn(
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
        if (user != null) {
          unawaited(_upsertUserProfile(user));
        }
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

    if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
      state = state.copyWith(
        error: isAr
            ? 'على نسخة الكمبيوتر استخدم تسجيل الدخول بالبريد الإلكتروني وكلمة المرور لمزامنة نفس حسابك.'
            : 'On desktop, please sign in with Email & Password to sync the same account.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      // Allow picking a different Gmail account smoothly if previously cancelled.
      final googleAccount = await _googleClient.signIn();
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

  Future<bool> signUpWithEmail({
    required String name,
    required String email,
    required String password,
    required bool isAr,
  }) async {
    if (!FirebaseBootstrap.isReady) {
      state = state.copyWith(
        error: isAr
            ? 'لم يتم ربط ملف Firebase (google-services.json) بهذه النسخة بعد.'
            : 'Firebase is not configured in this build yet.',
      );
      return false;
    }

    final cleanEmail = email.trim();
    final cleanName = name.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      state = state.copyWith(
        error: isAr
            ? 'يرجى إدخال بريد إلكتروني صحيح.'
            : 'Please enter a valid email address.',
      );
      return false;
    }
    if (password.length < 6) {
      state = state.copyWith(
        error: isAr
            ? 'كلمة المرور يجب أن تكون 6 أحرف على الأقل.'
            : 'Password must be at least 6 characters.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      var user = cred.user;
      if (user != null) {
        if (cleanName.isNotEmpty) {
          await user.updateDisplayName(cleanName);
          await user.reload();
          user = FirebaseAuth.instance.currentUser ?? user;
        }
        unawaited(_upsertUserProfile(user));
      }
      state = state.copyWith(
        isLoading: false,
        user: user,
        clearUser: user == null,
        clearError: true,
      );
      return user != null;
    } on FirebaseAuthException catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: _friendlyFirebaseAuthError(e, isAr: isAr),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        error: isAr
            ? 'تعذّر إنشاء الحساب، تحقق من الاتصال بالإنترنت وحاول مجدداً.'
            : 'Could not create account. Check your connection and try again.',
      );
      return false;
    }
  }

  Future<bool> signInWithEmail({
    required String email,
    required String password,
    required bool isAr,
  }) async {
    if (!FirebaseBootstrap.isReady) {
      state = state.copyWith(
        error: isAr
            ? 'لم يتم ربط ملف Firebase (google-services.json) بهذه النسخة بعد.'
            : 'Firebase is not configured in this build yet.',
      );
      return false;
    }

    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      state = state.copyWith(
        error: isAr
            ? 'يرجى إدخال بريد إلكتروني صحيح.'
            : 'Please enter a valid email address.',
      );
      return false;
    }
    if (password.isEmpty) {
      state = state.copyWith(
        error: isAr ? 'يرجى إدخال كلمة المرور.' : 'Please enter your password.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      final user = cred.user;
      if (user != null) {
        unawaited(_upsertUserProfile(user));
      }
      state = state.copyWith(
        isLoading: false,
        user: user,
        clearUser: user == null,
        clearError: true,
      );
      return user != null;
    } on FirebaseAuthException catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: _friendlyFirebaseAuthError(e, isAr: isAr),
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        error: isAr
            ? 'تعذّر تسجيل الدخول، تحقق من البريد وكلمة المرور والإنترنت.'
            : 'Sign-in failed. Please check your credentials and connection.',
      );
      return false;
    }
  }

  Future<String?> sendPasswordResetEmail({
    required String email,
    required bool isAr,
  }) async {
    if (!FirebaseBootstrap.isReady) {
      return isAr
          ? 'Firebase غير مفعّل في هذه النسخة.'
          : 'Firebase is not configured in this build.';
    }
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return isAr
          ? 'اكتب بريدك الإلكتروني أولاً لإرسال رابط الاستعادة.'
          : 'Enter your email address first to send a reset link.';
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: cleanEmail);
      return null;
    } on FirebaseAuthException catch (e) {
      return _friendlyFirebaseAuthError(e, isAr: isAr);
    } catch (_) {
      return isAr
          ? 'تعذّر إرسال رابط استعادة كلمة المرور.'
          : 'Failed to send password reset email.';
    }
  }

  Future<void> signOut() async {
    if (!FirebaseBootstrap.isReady) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      if (!kIsWeb && !(Platform.isWindows || Platform.isLinux)) {
        await _googleClient.signOut();
      }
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
      final email = (user.email ?? '').trim();
      final name = (user.displayName != null && user.displayName!.trim().isNotEmpty)
          ? user.displayName!.trim()
          : (email.contains('@') ? email.split('@').first : 'Warda User');
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set(
        {
          'uid': user.uid,
          'email': email,
          'displayName': name,
          'photoUrl': user.photoURL,
          'appVersion': AppVersion.versionName,
          'lastSeenAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      // Also publish lightweight searchable public profile for real-time project invites!
      await FirebaseFirestore.instance
          .collection('user_profiles')
          .doc(user.uid)
          .set(
        {
          'uid': user.uid,
          'displayName': name,
          'displayNameLower': name.toLowerCase(),
          'email': email,
          'emailLower': email.toLowerCase(),
          'photoUrl': user.photoURL,
          'updatedAt': FieldValue.serverTimestamp(),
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
      case 'email-already-in-use':
        return isAr
            ? 'هذا البريد مسجل بالفعل — جرّب تسجيل الدخول بدلاً من إنشاء حساب جديد.'
            : 'This email is already registered. Try signing in instead.';
      case 'invalid-email':
        return isAr
            ? 'صيغة البريد الإلكتروني غير صحيحة.'
            : 'Invalid email address format.';
      case 'weak-password':
        return isAr
            ? 'كلمة المرور ضعيفة، استخدم 6 أحرف أو أرقام على الأقل.'
            : 'Password is too weak. Use at least 6 characters.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return isAr
            ? 'البريد الإلكتروني أو كلمة المرور غير صحيحة.'
            : 'Incorrect email or password.';
      case 'too-many-requests':
        return isAr
            ? 'محاولات كثيرة مؤقتاً، انتظر دقيقة وحاول مجدداً.'
            : 'Too many attempts. Please wait a moment and try again.';
      case 'network-request-failed':
        return isAr
            ? 'لا يوجد اتصال بالإنترنت. تحقق من الشبكة وحاول مجدداً.'
            : 'Network error. Please check your connection.';
      case 'operation-not-allowed':
        return isAr
            ? 'يرجى تفعيل طريقة الدخول هذه من لوحة Firebase (Authentication -> Sign-in method).'
            : 'Please enable this sign-in method in Firebase Console -> Authentication.';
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
