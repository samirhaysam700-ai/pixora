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
  final String? deltaPatchUrl;
  final int deltaPatchSizeBytes;
  final String? targetApkSha256;

  const AppUpdateInfo({
    required this.versionName,
    required this.tagName,
    required this.title,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releasePageUrl,
    required this.apkSizeBytes,
    this.publishedAt,
    this.deltaPatchUrl,
    this.deltaPatchSizeBytes = 0,
    this.targetApkSha256,
  });

  bool get hasDeltaPatch =>
      deltaPatchUrl != null &&
      deltaPatchUrl!.isNotEmpty &&
      deltaPatchSizeBytes > 0 &&
      (apkSizeBytes <= 0 || deltaPatchSizeBytes < apkSizeBytes);

  int get savedPercent {
    if (!hasDeltaPatch || apkSizeBytes <= 0) return 0;
    return (((apkSizeBytes - deltaPatchSizeBytes) / apkSizeBytes) * 100)
        .round()
        .clamp(1, 99);
  }

  String get formattedSize {
    if (apkSizeBytes <= 0) return '';
    final mb = apkSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  String get formattedDeltaSize {
    if (deltaPatchSizeBytes <= 0) return '';
    final mb = deltaPatchSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  String get effectiveFormattedSize =>
      hasDeltaPatch ? formattedDeltaSize : formattedSize;
}

class AppUpdateState {
  final bool checking;
  final AppUpdateInfo? availableUpdate;
  final bool isDownloading;
  final bool isApplyingPatch;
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
    this.isApplyingPatch = false,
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
    bool? isApplyingPatch,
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
      isApplyingPatch: isApplyingPatch ?? this.isApplyingPatch,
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

      // Find the matching release asset for the current OS (.exe/.zip on Windows, .apk + delta manifest on Android)
      String downloadUrl = htmlUrl;
      int apkSize = 0;
      String? deltaManifestUrl;
      final assetUrlByName = <String, ({String url, int size})>{};
      final assets = (data['assets'] as List<dynamic>? ?? const []);
      final isWindows = !kIsWeb && Platform.isWindows;
      for (final rawAsset in assets) {
        if (rawAsset is Map<String, dynamic>) {
          final rawName = (rawAsset['name'] as String? ?? '').trim();
          final name = rawName.toLowerCase();
          final url = rawAsset['browser_download_url'] as String?;
          final sz = (rawAsset['size'] as num?)?.toInt() ?? 0;
          if (url == null || url.isEmpty) continue;
          assetUrlByName[name] = (url: url, size: sz);
          if (name == 'warda-delta-manifest.json') {
            deltaManifestUrl = url;
          }
          if (isWindows) {
            if (name.endsWith('.exe')) {
              downloadUrl = url;
              apkSize = sz;
            } else if (name.contains('windows') &&
                name.endsWith('.zip') &&
                downloadUrl == htmlUrl) {
              downloadUrl = url;
              apkSize = sz;
            }
          } else if (name.endsWith('.apk') && downloadUrl == htmlUrl) {
            downloadUrl = url;
            apkSize = sz;
          }
        }
      }

      if (cleanVersion.isNotEmpty &&
          isVersionNewer(cleanVersion, AppVersion.versionName)) {
        // Check if a tiny Smart Delta Patch (WDP1) matches our exact installed APK SHA-256!
        String? deltaPatchUrl;
        int deltaPatchSize = 0;
        String? targetApkSha256;
        if (!isWindows &&
            !kIsWeb &&
            Platform.isAndroid &&
            deltaManifestUrl != null) {
          try {
            final results = await Future.wait<dynamic>([
              http.get(
                Uri.parse(deltaManifestUrl),
                headers: const {'User-Agent': 'WardaEditor-Android-Updater'},
              ).timeout(const Duration(seconds: 8)),
              _channel.invokeMethod<dynamic>('getInstalledApkInfo'),
            ]);
            final manifestResp = results[0] as http.Response;
            final installedInfo = results[1];
            if (manifestResp.statusCode == 200 && installedInfo is Map) {
              final installedSha =
                  (installedInfo['sha256'] ?? '').toString().trim().toLowerCase();
              final manifest =
                  jsonDecode(manifestResp.body) as Map<String, dynamic>;
              final targetSha =
                  (manifest['targetSha256'] ?? '').toString().trim().toLowerCase();
              final patches = manifest['patches'] as List<dynamic>? ?? const [];
              for (final p in patches) {
                if (p is! Map<String, dynamic>) continue;
                final fromSha =
                    (p['fromSha256'] ?? '').toString().trim().toLowerCase();
                final patchFile =
                    (p['patchFile'] ?? '').toString().trim().toLowerCase();
                if (installedSha.isNotEmpty &&
                    fromSha == installedSha &&
                    assetUrlByName.containsKey(patchFile)) {
                  final asset = assetUrlByName[patchFile]!;
                  deltaPatchUrl = asset.url;
                  deltaPatchSize = asset.size > 0
                      ? asset.size
                      : ((p['patchSize'] as num?)?.toInt() ?? 0);
                  targetApkSha256 = targetSha.isNotEmpty ? targetSha : null;
                  break;
                }
              }
            }
          } catch (_) {
            // Silently fall back to full APK if manifest check fails
          }
        }

        final info = AppUpdateInfo(
          versionName: cleanVersion,
          tagName: tagName,
          title: title,
          releaseNotes: body,
          downloadUrl: downloadUrl,
          releasePageUrl: htmlUrl,
          apkSizeBytes: apkSize,
          publishedAt: publishedAt,
          deltaPatchUrl: deltaPatchUrl,
          deltaPatchSizeBytes: deltaPatchSize,
          targetApkSha256: targetApkSha256,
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

  /// Streams either a tiny Smart Delta Patch (WDP1) or the full signed APK from GitHub
  /// with live % progress, then immediately opens Android's native package installer!
  Future<void> downloadAndInstallUpdate() async {
    final update = state.availableUpdate;
    if (update == null || state.isDownloading || state.isApplyingPatch) return;

    // If we already downloaded/patched this exact APK and user just granted install permission, install right away!
    if (state.downloadedApkPath != null &&
        File(state.downloadedApkPath!).existsSync()) {
      await _triggerNativeInstall(state.downloadedApkPath!);
      return;
    }

    final isWindows = !kIsWeb && Platform.isWindows;

    // 0. SMART DELTA PATCH FAST PATH (Android): downloads ONLY the tiny ~3-8 MB binary diff!
    if (!isWindows && update.hasDeltaPatch) {
      final patched = await _tryDeltaPatchInstall(update);
      if (patched) return;
      // If delta download or patch verification failed, seamlessly fall back to full slim APK below!
    }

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
      isApplyingPatch: false,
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

  /// Downloads a tiny WDP1 binary delta patch, reconstructs the exact signed target APK
  /// locally from the installed APK (verified via SHA-256), and opens the Android installer.
  /// Returns `true` if handled (succeeded or cancelled by user), `false` to trigger full-APK fallback.
  Future<bool> _tryDeltaPatchInstall(AppUpdateInfo update) async {
    final patchUrl = update.deltaPatchUrl;
    if (patchUrl == null || patchUrl.isEmpty) return false;

    state = state.copyWith(
      isDownloading: true,
      isApplyingPatch: false,
      downloadProgress: 0.0,
      downloadedBytes: 0,
      totalBytes: update.deltaPatchSizeBytes,
      needsInstallPermission: false,
      clearError: true,
    );

    IOSink? sink;
    File? patchFile;
    try {
      final tempDir = await getTemporaryDirectory();
      final updatesDir = Directory('${tempDir.path}/updates');
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }
      final patchPath = '${updatesDir.path}/delta-v${update.versionName}.wdp1';
      final outApkPath = '${updatesDir.path}/warda-editor-v${update.versionName}.apk';
      patchFile = File(patchPath);
      if (await patchFile.exists()) await patchFile.delete();

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 25)
        ..idleTimeout = const Duration(seconds: 45);
      _activeHttpClient = client;

      Uri currentUri = Uri.parse(patchUrl);
      HttpClientResponse? finalResp;
      for (int hop = 0; hop < 8; hop++) {
        final req = await client.getUrl(currentUri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'WardaEditor-Android-Updater');
        req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream, */*');
        final resp = await req.close().timeout(const Duration(seconds: 25));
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
        return false;
      }

      final total = finalResp.contentLength > 0
          ? finalResp.contentLength
          : update.deltaPatchSizeBytes;
      sink = patchFile.openWrite();
      int received = 0;
      DateTime lastEmit = DateTime.now();

      await for (final chunk in finalResp) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 80 ||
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

      // Verify WDP1 4-byte magic header
      final raf = await patchFile.open(mode: FileMode.read);
      final hdr = await raf.read(4);
      await raf.close();
      if (hdr.length < 4 ||
          hdr[0] != 0x57 ||
          hdr[1] != 0x44 ||
          hdr[2] != 0x50 ||
          hdr[3] != 0x31) {
        await patchFile.delete();
        return false;
      }

      // Apply zero-heap native delta patch against the installed APK!
      state = state.copyWith(
        isDownloading: false,
        isApplyingPatch: true,
        downloadProgress: 1.0,
      );

      final patchRes = await _channel.invokeMethod<dynamic>(
        'applyDeltaPatch',
        {
          'patchPath': patchPath,
          'outputApkPath': outApkPath,
          'expectedSha256': update.targetApkSha256 ?? '',
        },
      );

      try {
        if (await patchFile.exists()) await patchFile.delete();
      } catch (_) {}

      final ok = patchRes is Map && patchRes['ok'] == true;
      if (!ok || !File(outApkPath).existsSync()) {
        state = state.copyWith(isApplyingPatch: false);
        return false;
      }

      state = state.copyWith(
        isDownloading: false,
        isApplyingPatch: false,
        downloadProgress: 1.0,
        downloadedApkPath: outApkPath,
      );
      await _triggerNativeInstall(outApkPath);
      return true;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (patchFile != null && await patchFile.exists()) {
          await patchFile.delete();
        }
      } catch (_) {}
      _activeHttpClient?.close(force: true);
      _activeHttpClient = null;
      // If user explicitly cancelled, don't fall back to full APK!
      if (!state.isDownloading && !state.isApplyingPatch) {
        return true;
      }
      state = state.copyWith(isDownloading: false, isApplyingPatch: false);
      return false;
    }
  }

  void cancelDownload() {
    _stopBgPolling();
    _channel.invokeMethod<bool>('cancelBackgroundDownload').catchError((_) => false);
    _activeHttpClient?.close(force: true);
    _activeHttpClient = null;
    state = state.copyWith(
      isDownloading: false,
      isApplyingPatch: false,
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
