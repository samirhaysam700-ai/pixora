import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:url_launcher/url_launcher.dart';

class OpenRouterOAuthResult {
  final bool ok;
  final String? apiKey;
  final String message;

  const OpenRouterOAuthResult({
    required this.ok,
    this.apiKey,
    required this.message,
  });
}

/// Official OpenRouter OAuth 2.0 PKCE browser sign-in flow:
/// 1. Starts a local loopback HTTP server on `127.0.0.1:<ephemeralPort>/callback`
/// 2. Opens OpenRouter's official authorization screen in the user's browser
/// 3. Receives `?code=...` on redirect and exchanges it at `POST /api/v1/auth/keys`
///    for a user-owned API key (`sk-or-v1-...`) — zero manual copy/paste!
class OpenRouterOAuthService {
  OpenRouterOAuthService._();

  static HttpServer? _activeServer;
  static Completer<String?>? _activeCompleter;

  static void cancelPendingSignIn() {
    try {
      _activeServer?.close(force: true);
    } catch (_) {}
    _activeServer = null;
    if (_activeCompleter != null && !_activeCompleter!.isCompleted) {
      _activeCompleter!.complete(null);
    }
    _activeCompleter = null;
  }

  static String _generateVerifier() {
    final rng = Random.secure();
    final bytes = List<int>.generate(48, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static String _computeS256Challenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static Future<OpenRouterOAuthResult> signInWithBrowser({
    required bool isAr,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    cancelPendingSignIn();

    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _activeServer = server;
      final port = server.port;
      final callbackUrl = 'http://127.0.0.1:$port/callback';

      final verifier = _generateVerifier();
      final challenge = _computeS256Challenge(verifier);

      final authUri = Uri.https('openrouter.ai', '/auth', {
        'callback_url': callbackUrl,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      });

      final codeCompleter = Completer<String?>();
      _activeCompleter = codeCompleter;

      server.listen((HttpRequest req) async {
        try {
          if (req.uri.path == '/callback') {
            final code = req.uri.queryParameters['code'];
            final err = req.uri.queryParameters['error'];

            final ok = code != null && code.trim().isNotEmpty;
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.html;
            req.response.write(_buildCallbackHtml(ok: ok, isAr: isAr, error: err));
            await req.response.close();

            if (!codeCompleter.isCompleted) {
              codeCompleter.complete(ok ? code.trim() : null);
            }
          } else {
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }
        } catch (_) {}
      });

      final launched = await launchUrl(
        authUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        cancelPendingSignIn();
        return OpenRouterOAuthResult(
          ok: false,
          message: isAr
              ? 'تعذّر فتح المتصفح لتسجيل الدخول.'
              : 'Could not open browser for OpenRouter sign-in.',
        );
      }

      final code = await codeCompleter.future.timeout(
        timeout,
        onTimeout: () => null,
      );

      if (code == null || code.isEmpty) {
        return OpenRouterOAuthResult(
          ok: false,
          message: isAr
              ? 'تم إلغاء تسجيل الدخول أو انتهت المهلة.'
              : 'Sign-in was cancelled or timed out.',
        );
      }

      // Exchange PKCE authorization code for the user's OpenRouter API key
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 25),
          validateStatus: (_) => true,
        ),
      );

      final resp = await dio.post<dynamic>(
        'https://openrouter.ai/api/v1/auth/keys',
        data: jsonEncode({
          'code': code,
          'code_verifier': verifier,
          'code_challenge_method': 'S256',
        }),
        options: Options(
          headers: const {'Content-Type': 'application/json'},
          responseType: ResponseType.json,
        ),
      );

      if (resp.statusCode == 200 || resp.statusCode == 201) {
        final body = resp.data is Map
            ? resp.data as Map
            : (resp.data is String ? jsonDecode(resp.data as String) as Map : null);
        final key = body?['key'] as String?;
        if (key != null && key.trim().isNotEmpty) {
          return OpenRouterOAuthResult(
            ok: true,
            apiKey: key.trim(),
            message: isAr
                ? 'تم ربط حساب OpenRouter بنجاح وتفعيل النماذج المجانية ✓'
                : 'Connected to OpenRouter with free models ready ✓',
          );
        }
      }

      return OpenRouterOAuthResult(
        ok: false,
        message: isAr
            ? 'تعذّر استلام مفتاح OpenRouter (HTTP ${resp.statusCode}).'
            : 'OpenRouter key exchange failed (HTTP ${resp.statusCode}).',
      );
    } catch (e) {
      return OpenRouterOAuthResult(
        ok: false,
        message: '$e',
      );
    } finally {
      try {
        await server?.close(force: true);
      } catch (_) {}
      _activeServer = null;
      _activeCompleter = null;
    }
  }

  static String _buildCallbackHtml({
    required bool ok,
    required bool isAr,
    String? error,
  }) {
    final title = ok
        ? (isAr ? 'تم الربط بنجاح ✓' : 'Connected to warda editor ✓')
        : (isAr ? 'تعذّر تسجيل الدخول' : 'Sign-in could not complete');
    final body = ok
        ? (isAr
            ? 'تم ربط حساب OpenRouter بأمان. يمكنك الآن العودة إلى تطبيق warda editor واستخدام المساعد الذكي والنماذج المجانية مباشرة!'
            : 'Your OpenRouter account is securely linked. You can return to warda editor and start using AI Copilot with free models!')
        : (error ?? (isAr ? 'حاول مرة أخرى من التطبيق.' : 'Please retry from the app.'));

    return '''
<!DOCTYPE html>
<html dir="${isAr ? 'rtl' : 'ltr'}" lang="${isAr ? 'ar' : 'en'}">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>warda editor</title>
<style>
  body { margin:0; font-family: system-ui, -apple-system, sans-serif;
         background: linear-gradient(135deg, #160c2b, #3b1768);
         color: #fff; min-height: 100vh; display:flex; align-items:center; justify-content:center; padding:24px; }
  .card { max-width: 420px; width:100%; background: rgba(255,255,255,0.1);
          backdrop-filter: blur(18px); border: 1px solid rgba(255,255,255,0.22);
          border-radius: 24px; padding: 28px; text-align:center; }
  h1 { font-size: 22px; margin: 0 0 12px; }
  p { font-size: 14px; line-height: 1.6; opacity: 0.9; margin: 0; }
</style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$body</p>
  </div>
</body>
</html>
''';
  }
}
