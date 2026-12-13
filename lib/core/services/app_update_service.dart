import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_version.dart';

class AppUpdateInfo {
  final String versionName;
  final String tagName;
  final String title;
  final String releaseNotes;
  final String downloadUrl;
  final String releasePageUrl;
  final int apkSizeBytes;
  final String? publishedAt;

  const AppUpdateInfo({
    required this.versionName,
    required this.tagName,
    required this.title,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releasePageUrl,
    required this.apkSizeBytes,
    this.publishedAt,
  });

  String get formattedSize {
    if (apkSizeBytes <= 0) return '';
    final mb = apkSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class AppUpdateState {
  final bool checking;
  final AppUpdateInfo? availableUpdate;
  final bool isDownloading;
  final double downloadProgress;
  final int downloadedBytes;
  final int totalBytes;
  final String? downloadedApkPath;
  final bool needsInstallPermission;
  final String? errorMessage;
  final bool upToDateChecked;
  final String? dismissedBannerVersion;
  final String? autoDialogShownForVersion;

  const AppUpdateState({
    this.checking = false,
    this.availableUpdate,
    this.isDownloading = false,
    this.downloadProgress = 0.0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.downloadedApkPath,
    this.needsInstallPermission = false,
    this.errorMessage,
    this.upToDateChecked = false,
    this.dismissedBannerVersion,
    this.autoDialogShownForVersion,
  });

  bool get hasUpdate => availableUpdate != null;

  bool get shouldShowBanner =>
      availableUpdate != null &&
      dismissedBannerVersion != availableUpdate!.versionName;

  AppUpdateState copyWith({
    bool? checking,
    AppUpdateInfo? availableUpdate,
    bool clearUpdate = false,
    bool? isDownloading,
    double? downloadProgress,
    int? downloadedBytes,
    int? totalBytes,
    String? downloadedApkPath,
    bool clearDownloadedApk = false,
    bool? needsInstallPermission,
    String? errorMessage,
    bool clearError = false,
    bool? upToDateChecked,
    String? dismissedBannerVersion,
    String? autoDialogShownForVersion,
  }) {
    return AppUpdateState(
      checking: checking ?? this.checking,
      availableUpdate:
          clearUpdate ? null : (availableUpdate ?? this.availableUpdate),
      isDownloading: isDownloading ?? this.isDownloading,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedApkPath: clearDownloadedApk
          ? null
          : (downloadedApkPath ?? this.downloadedApkPath),
      needsInstallPermission:
          needsInstallPermission ?? this.needsInstallPermission,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      upToDateChecked: upToDateChecked ?? this.upToDateChecked,
      dismissedBannerVersion:
          dismissedBannerVersion ?? this.dismissedBannerVersion,
      autoDialogShownForVersion:
          autoDialogShownForVersion ?? this.autoDialogShownForVersion,
    );
  }
}

class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  static const MethodChannel _channel = MethodChannel('com.pixora.app/updater');
  HttpClient? _activeHttpClient;
  Timer? _bgPollTimer;
  int? _autoInstalledDownloadId;

  AppUpdateNotifier() : super(const AppUpdateState());

  @override
  void dispose() {
    _bgPollTimer?.cancel();
    super.dispose();
  }

  /// Compares semantic versions like "2.8.0" vs "2.7.0".
  static bool isVersionNewer(String remoteRaw, String localRaw) {
    List<int> parse(String raw) {
      final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
      return clean
          .split('.')
          .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
    }

    final r = parse(remoteRaw);
    final l = parse(localRaw);
    final maxLen = r.length > l.length ? r.length : l.length;
    for (int i = 0; i < maxLen; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv > lv) return true;
      if (rv < lv) return false;
    }
    return false;
  }

  /// Checks GitHub Releases API for a newer signed APK release.
  /// Silent on network errors unless [manual] is true.
  Future<AppUpdateInfo?> checkForUpdates({bool manual = false}) async {
    if (state.checking) return state.availableUpdate;
    state = state.copyWith(
      checking: true,
      clearError: true,
      upToDateChecked: manual ? false : state.upToDateChecked,
    );

    try {
      final response = await http.get(
        Uri.parse(AppVersion.latestReleaseApi),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'WardaEditor-Android-Updater',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 404) {
        // No releases published yet
        state = state.copyWith(
          checking: false,
          clearUpdate: true,
          upToDateChecked: true,
        );
        return null;
      }

      if (response.statusCode != 200) {
        state = state.copyWith(
          checking: false,
          errorMessage: manual ? 'GitHub HTTP ${response.statusCode}' : null,
        );
        return null;
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final tagName = (data['tag_name'] as String? ?? '').trim();
      final cleanVersion = tagName.replaceFirst(RegExp(r'^[vV]'), '');
      final htmlUrl =
          (data['html_url'] as String? ?? AppVersion.releasesPageUrl).trim();
      final title = (data['name'] as String? ?? 'warda editor $tagName').trim();
      final body = (data['body'] as String? ?? '').trim();
      final publishedAt = data['published_at'] as String?;

      // Find the matching release asset for the current OS (.exe/.zip on Windows, .apk on Android)
      String downloadUrl = htmlUrl;
      int apkSize = 0;
      final assets = (data['assets'] as List<dynamic>? ?? const []);
      final isWindows = !kIsWeb && Platform.isWindows;
      for (final rawAsset in assets) {
        if (rawAsset is Map<String, dynamic>) {
          final name = (rawAsset['name'] as String? ?? '').toLowerCase();
          final url = rawAsset['browser_download_url'] as String?;
          if (url == null || url.isEmpty) continue;
          if (isWindows) {
            if (name.endsWith('.exe')) {
              downloadUrl = url;
              apkSize = (rawAsset['size'] as num?)?.toInt() ?? 0;
              break;
            }
            if (name.contains('windows') && name.endsWith('.zip') && downloadUrl == htmlUrl) {
              downloadUrl = url;
              apkSize = (rawAsset['size'] as num?)?.toInt() ?? 0;
            }
          } else if (name.endsWith('.apk')) {
            downloadUrl = url;
            apkSize = (rawAsset['size'] as num?)?.toInt() ?? 0;
            break;
          }
        }
      }

      if (cleanVersion.isNotEmpty &&
          isVersionNewer(cleanVersion, AppVersion.versionName)) {
        final info = AppUpdateInfo(
          versionName: cleanVersion,
          tagName: tagName,
          title: title,
          releaseNotes: body,
          downloadUrl: downloadUrl,
          releasePageUrl: htmlUrl,
          apkSizeBytes: apkSize,
          publishedAt: publishedAt,
        );
        state = state.copyWith(
          checking: false,
          availableUpdate: info,
          upToDateChecked: false,
          dismissedBannerVersion: manual ? '' : state.dismissedBannerVersion,
        );
        return info;
      }

      state = state.copyWith(
        checking: false,
        clearUpdate: true,
        upToDateChecked: true,
      );
      return null;
    } catch (e) {
      state = state.copyWith(
        checking: false,
        errorMessage: manual ? e.toString() : null,
      );
      return null;
    }
  }

  /// Syncs with Android's native background DownloadManager (called on launch & app resume).
  /// If a download is still running in the background, restores live progress;
  /// if it finished while the user was outside the app, opens the installer automatically!
  Future<void> syncBackgroundDownload({bool autoInstallWhenReady = true}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getBackgroundDownloadStatus');
      if (raw is! Map) return;
      final status = (raw['status'] ?? 'none').toString();
      final version = (raw['version'] ?? '').toString();
      final filePath = (raw['filePath'] ?? '').toString();
      final dlId = (raw['downloadId'] as num?)?.toInt();
      final downloaded = (raw['downloadedBytes'] as num?)?.toInt() ?? 0;
      final totalRaw = (raw['totalBytes'] as num?)?.toInt() ?? 0;
      final total = totalRaw > 0
          ? totalRaw
          : (state.availableUpdate?.apkSizeBytes ?? 0);

      // Ignore stale downloads from an already-installed or older version
      if (version.isNotEmpty && !isVersionNewer(version, AppVersion.versionName)) {
        _stopBgPolling();
        await _channel.invokeMethod<bool>('clearCompletedDownloadRecord');
        return;
      }

      if (status == 'running' || status == 'paused') {
        final progress =
            total > 0 ? (downloaded / total).clamp(0.0, 1.0).toDouble() : 0.0;
        state = state.copyWith(
          isDownloading: true,
          downloadedBytes: downloaded,
          totalBytes: total,
          downloadProgress: progress,
          clearError: true,
        );
        _startBgPolling();
      } else if (status == 'successful' && filePath.isNotEmpty) {
        _stopBgPolling();
        final f = File(filePath);
        if (await f.exists() && await f.length() > 1024 * 1024) {
          state = state.copyWith(
            isDownloading: false,
            downloadProgress: 1.0,
            downloadedBytes: await f.length(),
            totalBytes: await f.length(),
            downloadedApkPath: filePath,
            clearError: true,
          );
          if (autoInstallWhenReady &&
              dlId != null &&
              _autoInstalledDownloadId != dlId) {
            _autoInstalledDownloadId = dlId;
            await _triggerNativeInstall(filePath);
          }
        } else {
          state = state.copyWith(isDownloading: false);
        }
      } else if (status == 'failed') {
        _stopBgPolling();
        if (state.isDownloading) {
          state = state.copyWith(
            isDownloading: false,
            errorMessage: 'Download failed — please retry',
          );
        }
      } else {
        _stopBgPolling();
        if (state.isDownloading && _activeHttpClient == null) {
          state = state.copyWith(isDownloading: false);
        }
      }
    } catch (_) {}
  }

  void _startBgPolling() {
    if (_bgPollTimer != null && _bgPollTimer!.isActive) return;
    _bgPollTimer = Timer.periodic(
      const Duration(milliseconds: 650),
      (_) => syncBackgroundDownload(autoInstallWhenReady: true),
    );
  }

  void _stopBgPolling() {
    _bgPollTimer?.cancel();
    _bgPollTimer = null;
  }

  void markAutoDialogShown(String versionName) {
    state = state.copyWith(autoDialogShownForVersion: versionName);
  }

  void dismissBanner() {
    final v = state.availableUpdate?.versionName;
    if (v != null) {
      state = state.copyWith(dismissedBannerVersion: v);
    }
  }

  /// Opens the direct download link in the OS browser.
  Future<bool> openDirectDownloadInBrowser() async {
    final url = state.availableUpdate?.downloadUrl ?? AppVersion.releasesPageUrl;
    if (!kIsWeb && !Platform.isAndroid) {
      try {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        return true;
      } catch (e) {
        state = state.copyWith(errorMessage: '$e');
        return false;
      }
    }
    try {
      await _channel.invokeMethod<bool>('openUrl', {'url': url});
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: '$e');
      return false;
    }
  }

  /// Streams the signed APK directly from GitHub inside the app with live % progress,
  /// then immediately opens Android's native package installer!
  Future<void> downloadAndInstallUpdate() async {
    final update = state.availableUpdate;
    if (update == null || state.isDownloading) return;

    // If we already downloaded this exact APK and user just granted install permission, install right away!
    if (state.downloadedApkPath != null &&
        File(state.downloadedApkPath!).existsSync()) {
      await _triggerNativeInstall(state.downloadedApkPath!);
      return;
    }

    final isWindows = !kIsWeb && Platform.isWindows;
    final dlLower = update.downloadUrl.toLowerCase();
    final canDirectStream = isWindows
        ? dlLower.endsWith('.exe')
        : dlLower.endsWith('.apk');

    // If release has no direct installer asset, fall back to opening release page
    if (!canDirectStream) {
      await openDirectDownloadInBrowser();
      return;
    }

    state = state.copyWith(
      isDownloading: true,
      downloadProgress: 0.0,
      downloadedBytes: 0,
      totalBytes: update.apkSizeBytes,
      needsInstallPermission: false,
      clearError: true,
    );

    // 1. On Android, prefer native DownloadManager so the user can freely leave/close
    //    the app while the update keeps downloading in the background with a system notification!
    if (!isWindows) {
      try {
        final bgRes = await _channel.invokeMethod<dynamic>(
          'startBackgroundDownload',
          {
            'url': update.downloadUrl,
            'version': update.versionName,
            'title': 'warda editor v${update.versionName}',
            'description': 'جاري تنزيل التحديث في الخلفية...',
          },
        );
        if (bgRes is Map && (bgRes['downloadId'] as num? ?? -1) > 0) {
          _autoInstalledDownloadId = null;
          _startBgPolling();
          return;
        }
      } catch (_) {
        // Fall through to in-app streaming fallback if DownloadManager is unavailable.
      }
    }

    IOSink? sink;
    File? tmpFile;
    try {
      final tempDir = await getTemporaryDirectory();
      final updatesDir = Directory('${tempDir.path}/updates');
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }
      final ext = isWindows ? 'exe' : 'apk';
      final prefix = isWindows ? 'warda-editor-setup-v' : 'warda-editor-v';
      final apkPath = '${updatesDir.path}/$prefix${update.versionName}.$ext';
      final apkFile = File(apkPath);
      tmpFile = File('$apkPath.tmp');
      if (await tmpFile.exists()) await tmpFile.delete();
      if (await apkFile.exists()) await apkFile.delete();

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30)
        ..idleTimeout = const Duration(seconds: 60);
      _activeHttpClient = client;

      // Follow GitHub Release -> objects.githubusercontent.com redirects cleanly!
      Uri currentUri = Uri.parse(update.downloadUrl);
      HttpClientResponse? finalResp;
      for (int hop = 0; hop < 8; hop++) {
        final req = await client.getUrl(currentUri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-Android-Updater');
        req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream, */*');
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.isRedirect) {
          final loc = resp.headers.value(HttpHeaders.locationHeader);
          await resp.drain<void>();
          if (loc != null && loc.isNotEmpty) {
            currentUri = currentUri.resolve(loc);
            continue;
          }
        }
        finalResp = resp;
        break;
      }

      if (finalResp == null || finalResp.statusCode != 200) {
        throw Exception('HTTP ${finalResp?.statusCode ?? 0}');
      }

      final total = finalResp.contentLength > 0
          ? finalResp.contentLength
          : update.apkSizeBytes;
      sink = tmpFile.openWrite();
      int received = 0;
      DateTime lastEmit = DateTime.now();

      await for (final chunk in finalResp) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 90 ||
            (total > 0 && received >= total)) {
          lastEmit = now;
          final progress =
              total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : 0.0;
          state = state.copyWith(
            downloadedBytes: received,
            totalBytes: total,
            downloadProgress: progress,
          );
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;
      client.close(force: true);
      _activeHttpClient = null;

      // Integrity check: verify full file size & archive/executable header (PE MZ or APK PK)
      final fileLen = await tmpFile.length();
      if (fileLen < 1024 * 1024 ||
          (total > 0 && fileLen < (total * 0.98).round())) {
        throw Exception('Incomplete download ($fileLen bytes)');
      }
      final raf = await tmpFile.open(mode: FileMode.read);
      final header = await raf.read(4);
      await raf.close();
      final validHeader = isWindows
          ? (header.length >= 2 && header[0] == 0x4D && header[1] == 0x5A)
          : (header.length >= 4 &&
              header[0] == 0x50 &&
              header[1] == 0x4B &&
              header[2] == 0x03 &&
              header[3] == 0x04);
      if (!validHeader) {
        throw Exception(isWindows ? 'Invalid EXE header' : 'Invalid APK header');
      }

      await tmpFile.rename(apkPath);
      tmpFile = null;

      state = state.copyWith(
        isDownloading: false,
        downloadProgress: 1.0,
        downloadedApkPath: apkPath,
      );

      await _triggerNativeInstall(apkPath);
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (tmpFile != null && await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
      _activeHttpClient?.close(force: true);
      _activeHttpClient = null;
      state = state.copyWith(
        isDownloading: false,
        clearDownloadedApk: true,
        errorMessage: '$e',
      );
    }
  }

  void cancelDownload() {
    _stopBgPolling();
    _channel.invokeMethod<bool>('cancelBackgroundDownload').catchError((_) => false);
    _activeHttpClient?.close(force: true);
    _activeHttpClient = null;
    state = state.copyWith(
      isDownloading: false,
      downloadProgress: 0.0,
      clearDownloadedApk: true,
    );
  }

  Future<void> _triggerNativeInstall(String apkPath) async {
    if (!kIsWeb && Platform.isWindows) {
      try {
        await Process.start(
          apkPath,
          const [],
          mode: ProcessStartMode.detached,
        );
        state = state.copyWith(needsInstallPermission: false);
      } catch (e) {
        state = state.copyWith(errorMessage: '$e');
      }
      return;
    }
    try {
      final res = await _channel.invokeMethod<String>(
        'installApk',
        {'filePath': apkPath},
      );
      if (res == 'needs_permission') {
        state = state.copyWith(needsInstallPermission: true);
      } else if (res == 'corrupt_apk') {
        state = state.copyWith(
          clearDownloadedApk: true,
          errorMessage: 'APK archive incomplete — please retry or use Browser',
        );
      } else {
        state = state.copyWith(needsInstallPermission: false);
      }
    } catch (e) {
      state = state.copyWith(errorMessage: '$e');
    }
  }
}

final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>(
  (ref) => AppUpdateNotifier(),
);
