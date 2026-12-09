package com.pixora.app

import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.pixora.app/updater"
        private const val BG_REMOVER_CHANNEL = "com.pixora.app/bg_remover"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_URL", "URL is empty", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_URL_FAILED", e.message, null)
                    }
                }

                "installApk" -> {
                    val path = call.argument<String>("filePath")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "APK path is empty", null)
                        return@setMethodCallHandler
                    }
                    val apkFile = File(path)
                    if (!apkFile.exists() || apkFile.length() < 1024 * 1024) {
                        result.success("corrupt_apk")
                        return@setMethodCallHandler
                    }

                    // Validate APK archive before passing to PackageInstaller (prevents MIUI error 33!)
                    val pkgInfo = try {
                        @Suppress("DEPRECATION")
                        packageManager.getPackageArchiveInfo(apkFile.absolutePath, 0)
                    } catch (_: Exception) {
                        null
                    }
                    if (pkgInfo == null) {
                        apkFile.delete()
                        result.success("corrupt_apk")
                        return@setMethodCallHandler
                    }

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        try {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success("needs_permission")
                        } catch (e: Exception) {
                            result.error("PERM_FAILED", e.message, null)
                        }
                        return@setMethodCallHandler
                    }

                    // Stream APK via Android's official PackageInstaller.Session API
                    // (100% compatible with Xiaomi MIUI/HyperOS, Samsung, and Android 14/15 — zero FileProvider URI bugs!)
                    Thread {
                        var session: PackageInstaller.Session? = null
                        try {
                            val installer = packageManager.packageInstaller
                            val params = PackageInstaller.SessionParams(
                                PackageInstaller.SessionParams.MODE_FULL_INSTALL
                            )
                            params.setSize(apkFile.length())
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                params.setRequireUserAction(
                                    PackageInstaller.SessionParams.USER_ACTION_REQUIRED
                                )
                            }
                            val sessionId = installer.createSession(params)
                            val activeSession = installer.openSession(sessionId)
                            session = activeSession

                            FileInputStream(apkFile).use { input ->
                                activeSession.openWrite("warda_update.apk", 0, apkFile.length()).use { output ->
                                    input.copyTo(output, 65536)
                                    activeSession.fsync(output)
                                }
                            }

                            val callbackIntent = Intent(this, UpdateInstallReceiver::class.java)
                            val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                            } else {
                                PendingIntent.FLAG_UPDATE_CURRENT
                            }
                            val pendingIntent = PendingIntent.getBroadcast(
                                this,
                                sessionId,
                                callbackIntent,
                                piFlags
                            )
                            activeSession.commit(pendingIntent.intentSender)
                            activeSession.close()
                            session = null
                            runOnUiThread { result.success("opened") }
                        } catch (e: Exception) {
                            try {
                                session?.abandon()
                            } catch (_: Exception) {}
                            runOnUiThread {
                                result.error("INSTALL_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BG_REMOVER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "segmentBackground" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val mode = call.argument<String>("mode") ?: "subject"
                    val maxDim = call.argument<Int>("maxDim") ?: 1280
                    if (imagePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Image path is empty", null)
                        return@setMethodCallHandler
                    }
                    BackgroundRemoverHelper.segmentImage(
                        context = this,
                        imagePath = imagePath,
                        mode = mode,
                        maxDim = maxDim,
                        onSuccess = { outcome ->
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "width" to outcome.width,
                                        "height" to outcome.height,
                                        "mask" to outcome.maskBytes,
                                        "engine" to outcome.engineUsed
                                    )
                                )
                            }
                        },
                        onError = { msg ->
                            runOnUiThread {
                                result.error("SEGMENT_FAILED", msg, null)
                            }
                        }
                    )
                }

                "normalizeImage" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val outPath = call.argument<String>("outPath")
                    val maxDim = call.argument<Int>("maxDim") ?: 1280
                    if (imagePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing path arguments", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val (w, h) = BackgroundRemoverHelper.normalizeImageToPng(
                                imagePath = imagePath,
                                maxDim = maxDim,
                                outPath = outPath
                            )
                            runOnUiThread {
                                result.success(mapOf("width" to w, "height" to h))
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("NORMALIZE_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }

                else -> result.notImplemented()
            }
        }
    }
}
