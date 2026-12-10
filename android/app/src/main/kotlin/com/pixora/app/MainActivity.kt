package com.pixora.app

import android.app.DownloadManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Environment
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
        private const val UPDATER_PREFS = "warda_updater_prefs"
        private const val KEY_DL_ID = "bg_dl_id"
        private const val KEY_DL_VERSION = "bg_dl_version"
        private const val KEY_DL_PATH = "bg_dl_path"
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

                "startBackgroundDownload" -> {
                    val url = call.argument<String>("url")
                    val version = call.argument<String>("version") ?: "latest"
                    val title = call.argument<String>("title") ?: "warda editor v$version"
                    val description = call.argument<String>("description") ?: "Downloading update..."
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_URL", "URL is empty", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        val prefs = getSharedPreferences(UPDATER_PREFS, Context.MODE_PRIVATE)
                        val oldId = prefs.getLong(KEY_DL_ID, -1L)
                        if (oldId > 0L) {
                            try {
                                dm.remove(oldId)
                            } catch (_: Exception) {}
                        }

                        val safeVer = version.replace(Regex("[^a-zA-Z0-9._-]"), "_")
                        val fileName = "warda-editor-v$safeVer.apk"
                        val dlDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                        if (dlDir != null && !dlDir.exists()) {
                            dlDir.mkdirs()
                        }
                        val targetFile = File(dlDir, fileName)
                        if (targetFile.exists()) {
                            targetFile.delete()
                        }

                        val request = DownloadManager.Request(Uri.parse(url)).apply {
                            setTitle(title)
                            setDescription(description)
                            setNotificationVisibility(
                                DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
                            )
                            setMimeType("application/vnd.android.package-archive")
                            setAllowedOverMetered(true)
                            setAllowedOverRoaming(true)
                            setDestinationInExternalFilesDir(
                                this@MainActivity,
                                Environment.DIRECTORY_DOWNLOADS,
                                fileName
                            )
                        }

                        val downloadId = dm.enqueue(request)
                        prefs.edit()
                            .putLong(KEY_DL_ID, downloadId)
                            .putString(KEY_DL_VERSION, version)
                            .putString(KEY_DL_PATH, targetFile.absolutePath)
                            .apply()

                        result.success(
                            mapOf(
                                "downloadId" to downloadId,
                                "filePath" to targetFile.absolutePath
                            )
                        )
                    } catch (e: Exception) {
                        result.error("BG_DOWNLOAD_FAILED", e.message, null)
                    }
                }

                "getBackgroundDownloadStatus" -> {
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        val prefs = getSharedPreferences(UPDATER_PREFS, Context.MODE_PRIVATE)
                        val downloadId = prefs.getLong(KEY_DL_ID, -1L)
                        val version = prefs.getString(KEY_DL_VERSION, "") ?: ""
                        val filePath = prefs.getString(KEY_DL_PATH, "") ?: ""
                        if (downloadId <= 0L) {
                            result.success(mapOf("status" to "none"))
                            return@setMethodCallHandler
                        }

                        val query = DownloadManager.Query().setFilterById(downloadId)
                        val cursor = dm.query(query)
                        if (cursor == null || !cursor.moveToFirst()) {
                            cursor?.close()
                            val f = File(filePath)
                            if (filePath.isNotEmpty() && f.exists() && f.length() > 1024 * 1024) {
                                result.success(
                                    mapOf(
                                        "status" to "successful",
                                        "downloadedBytes" to f.length(),
                                        "totalBytes" to f.length(),
                                        "filePath" to filePath,
                                        "version" to version,
                                        "downloadId" to downloadId
                                    )
                                )
                            } else {
                                result.success(mapOf("status" to "none"))
                            }
                            return@setMethodCallHandler
                        }

                        val statusInt = cursor.getInt(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)
                        )
                        val downloaded = cursor.getLong(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                        )
                        val total = cursor.getLong(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                        )
                        val reason = cursor.getInt(
                            cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)
                        )
                        cursor.close()

                        val statusStr = when (statusInt) {
                            DownloadManager.STATUS_PENDING,
                            DownloadManager.STATUS_RUNNING -> "running"
                            DownloadManager.STATUS_PAUSED -> "paused"
                            DownloadManager.STATUS_SUCCESSFUL -> "successful"
                            DownloadManager.STATUS_FAILED -> "failed"
                            else -> "none"
                        }

                        result.success(
                            mapOf(
                                "status" to statusStr,
                                "downloadedBytes" to downloaded,
                                "totalBytes" to total,
                                "reason" to reason,
                                "filePath" to filePath,
                                "version" to version,
                                "downloadId" to downloadId
                            )
                        )
                    } catch (e: Exception) {
                        result.success(mapOf("status" to "none"))
                    }
                }

                "cancelBackgroundDownload" -> {
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        val prefs = getSharedPreferences(UPDATER_PREFS, Context.MODE_PRIVATE)
                        val downloadId = prefs.getLong(KEY_DL_ID, -1L)
                        val filePath = prefs.getString(KEY_DL_PATH, "") ?: ""
                        if (downloadId > 0L) {
                            try {
                                dm.remove(downloadId)
                            } catch (_: Exception) {}
                        }
                        if (filePath.isNotEmpty()) {
                            try {
                                val f = File(filePath)
                                if (f.exists()) f.delete()
                            } catch (_: Exception) {}
                        }
                        prefs.edit().clear().apply()
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "clearCompletedDownloadRecord" -> {
                    try {
                        val prefs = getSharedPreferences(UPDATER_PREFS, Context.MODE_PRIVATE)
                        prefs.edit().clear().apply()
                    } catch (_: Exception) {}
                    result.success(true)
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

        val bgChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BG_REMOVER_CHANNEL
        )
        bgChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "segmentBackground" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val mode = call.argument<String>("mode") ?: "subject"
                    val modelPath = call.argument<String>("modelPath")
                    val maxDim = call.argument<Int>("maxDim") ?: 1280
                    if (imagePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Image path is empty", null)
                        return@setMethodCallHandler
                    }
                    val onSuccess: (BackgroundRemoverHelper.SegmentOutcome) -> Unit = { outcome ->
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
                    }
                    val onError: (String) -> Unit = { msg ->
                        runOnUiThread {
                            result.error("SEGMENT_FAILED", msg, null)
                        }
                    }

                    if ((mode == "isnet" || mode == "rmbg14") && !modelPath.isNullOrBlank()) {
                        BackgroundRemoverHelper.segmentWithOnnxIsnet(
                            imagePath = imagePath,
                            modelPath = modelPath,
                            maxDim = maxDim,
                            engineTag = mode,
                            onSuccess = onSuccess,
                            onError = onError
                        )
                    } else {
                        BackgroundRemoverHelper.segmentImage(
                            context = this,
                            imagePath = imagePath,
                            mode = mode,
                            maxDim = maxDim,
                            onSuccess = onSuccess,
                            onError = onError
                        )
                    }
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

                "analyzeTableauLayout" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val sensitivity = call.argument<Double>("sensitivity") ?: 0.5
                    if (imagePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Image path is empty", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val analysis = TableauAnalyzerHelper.analyzeImage(
                                imagePath = imagePath,
                                sensitivity = sensitivity
                            )
                            runOnUiThread { result.success(analysis) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "ANALYZE_FAILED",
                                    e.message ?: "Layout analysis failed",
                                    null
                                )
                            }
                        }
                    }.start()
                }

                "upscaleImageOnnx" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val modelPath = call.argument<String>("modelPath")
                    val outPath = call.argument<String>("outPath")
                    val engine = call.argument<String>("engine") ?: "realesrgan_x4"
                    val clarity = call.argument<Double>("clarity") ?: 0.20
                    val denoise = call.argument<Double>("denoise") ?: 0.0
                    val autoTone = call.argument<Double>("autoTone") ?: 0.20
                    val vibrance = call.argument<Double>("vibrance") ?: 0.15
                    if (imagePath.isNullOrBlank() || modelPath.isNullOrBlank() || outPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing required arguments", null)
                        return@setMethodCallHandler
                    }
                    ImageEnhancerHelper.upscaleWithOnnx(
                        imagePath = imagePath,
                        modelPath = modelPath,
                        outPath = outPath,
                        engine = engine,
                        clarity = clarity,
                        denoise = denoise,
                        autoTone = autoTone,
                        vibrance = vibrance,
                        onProgress = { progress, done, total ->
                            runOnUiThread {
                                try {
                                    bgChannel.invokeMethod(
                                        "onEnhanceProgress",
                                        mapOf(
                                            "progress" to progress,
                                            "done" to done,
                                            "total" to total
                                        )
                                    )
                                } catch (_: Exception) {}
                            }
                        },
                        onSuccess = { outcome ->
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "outPath" to outcome.outPath,
                                        "srcWidth" to outcome.srcWidth,
                                        "srcHeight" to outcome.srcHeight,
                                        "outWidth" to outcome.outWidth,
                                        "outHeight" to outcome.outHeight,
                                        "engine" to outcome.engine
                                    )
                                )
                            }
                        },
                        onError = { msg ->
                            runOnUiThread { result.error("UPSCALE_FAILED", msg, null) }
                        }
                    )
                }

                "enhanceImageStudio" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val outPath = call.argument<String>("outPath")
                    val upscale2x = call.argument<Boolean>("upscale2x") ?: false
                    val clarity = call.argument<Double>("clarity") ?: 0.45
                    val denoise = call.argument<Double>("denoise") ?: 0.25
                    val autoTone = call.argument<Double>("autoTone") ?: 0.40
                    val vibrance = call.argument<Double>("vibrance") ?: 0.25
                    if (imagePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing path arguments", null)
                        return@setMethodCallHandler
                    }
                    ImageEnhancerHelper.enhanceStudioInstant(
                        imagePath = imagePath,
                        outPath = outPath,
                        upscale2x = upscale2x,
                        clarity = clarity,
                        denoise = denoise,
                        autoTone = autoTone,
                        vibrance = vibrance,
                        onSuccess = { outcome ->
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "outPath" to outcome.outPath,
                                        "srcWidth" to outcome.srcWidth,
                                        "srcHeight" to outcome.srcHeight,
                                        "outWidth" to outcome.outWidth,
                                        "outHeight" to outcome.outHeight,
                                        "engine" to outcome.engine
                                    )
                                )
                            }
                        },
                        onError = { msg ->
                            runOnUiThread { result.error("ENHANCE_FAILED", msg, null) }
                        }
                    )
                }

                "detectPaperCorners" -> {
                    val imagePath = call.argument<String>("imagePath")
                    if (imagePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Image path is empty", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val corners = FaceAndPrintRestoreHelper.detectPaperCorners(imagePath)
                            runOnUiThread { result.success(corners) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("CORNERS_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }

                "applyPerspectiveCrop" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val outPath = call.argument<String>("outPath")
                    val rawCorners = call.argument<List<*>>("corners")
                    val corners = rawCorners?.mapNotNull { (it as? Number)?.toDouble() }
                    if (imagePath.isNullOrBlank() || outPath.isNullOrBlank() || corners == null || corners.size < 8) {
                        result.error("INVALID_ARGS", "Missing perspective arguments", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val res = FaceAndPrintRestoreHelper.applyPerspectiveCrop(
                                imagePath = imagePath,
                                outPath = outPath,
                                cornersNorm = corners
                            )
                            runOnUiThread { result.success(res) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("PERSPECTIVE_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }

                "restorePrintedAndFaces" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val outPath = call.argument<String>("outPath")
                    val gpenModelPath = call.argument<String>("gpenModelPath")
                    val esrganModelPath = call.argument<String>("esrganModelPath")
                    val restorePrintColors = call.argument<Boolean>("restorePrintColors") ?: true
                    if (imagePath.isNullOrBlank() || outPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing path arguments", null)
                        return@setMethodCallHandler
                    }
                    FaceAndPrintRestoreHelper.restorePrintedAndFaces(
                        imagePath = imagePath,
                        outPath = outPath,
                        gpenModelPath = gpenModelPath,
                        esrganModelPath = esrganModelPath,
                        restorePrintColors = restorePrintColors,
                        onProgress = { progress, stage ->
                            runOnUiThread {
                                try {
                                    bgChannel.invokeMethod(
                                        "onEnhanceProgress",
                                        mapOf(
                                            "progress" to progress,
                                            "done" to (progress * 100).toInt(),
                                            "total" to 100,
                                            "stage" to stage
                                        )
                                    )
                                } catch (_: Exception) {}
                            }
                        },
                        onSuccess = { res ->
                            runOnUiThread { result.success(res) }
                        },
                        onError = { msg ->
                            runOnUiThread { result.error("RESTORE_FAILED", msg, null) }
                        }
                    )
                }

                "blendEnhancedImage" -> {
                    val originalPath = call.argument<String>("originalPath")
                    val enhancedPath = call.argument<String>("enhancedPath")
                    val outPath = call.argument<String>("outPath")
                    val strength = call.argument<Double>("strength") ?: 1.0
                    if (originalPath.isNullOrBlank() || enhancedPath.isNullOrBlank() || outPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing path arguments", null)
                        return@setMethodCallHandler
                    }
                    ImageEnhancerHelper.blendWithOriginal(
                        originalPath = originalPath,
                        enhancedPath = enhancedPath,
                        outPath = outPath,
                        strength = strength,
                        onSuccess = { path -> runOnUiThread { result.success(path) } },
                        onError = { msg -> runOnUiThread { result.error("BLEND_FAILED", msg, null) } }
                    )
                }

                "cancelEnhance" -> {
                    ImageEnhancerHelper.cancelActive()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }
}
