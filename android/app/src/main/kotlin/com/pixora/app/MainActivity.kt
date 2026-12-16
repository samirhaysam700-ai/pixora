package com.pixora.app

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.RecognizerIntent
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.pixora.app/updater"
        private const val BG_REMOVER_CHANNEL = "com.pixora.app/bg_remover"
        private const val PDF_CHANNEL = "com.pixora.app/pdf"
        private const val FILES_CHANNEL = "com.pixora.app/files"
        private const val ADAWAT_CHANNEL = "com.pixora.app/adawat"
        private const val VOICE_CHANNEL = "com.pixora.app/voice"
        private const val REQ_VOICE_INPUT = 49101
        private const val REQ_RECORD_AUDIO = 49102
        private const val UPDATER_PREFS = "warda_updater_prefs"
        private const val KEY_DL_ID = "bg_dl_id"
        private const val KEY_DL_VERSION = "bg_dl_version"
        private const val KEY_DL_PATH = "bg_dl_path"
    }

    private var filesChannel: MethodChannel? = null
    private var pendingIncomingFile: Map<String, Any>? = null
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingAudioPermResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, notifyLive = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, notifyLive = true)
    }

    private fun handleIncomingIntent(intent: Intent?, notifyLive: Boolean) {
        if (intent == null) return

        // 1. Direct deep-link handoff from QuickShareActivity floating overlay!
        val quickAction = intent.getStringExtra(QuickShareActivity.EXTRA_WARDA_ACTION)
        val quickPaths = intent.getStringArrayListExtra(QuickShareActivity.EXTRA_WARDA_PATHS)
        if (!quickAction.isNullOrBlank() && !quickPaths.isNullOrEmpty()) {
            val firstPath = quickPaths[0]
            val payload: Map<String, Any> = mapOf(
                "action" to quickAction,
                "paths" to quickPaths.toList(),
                "path" to firstPath,
                "name" to File(firstPath).name,
                "kind" to when (quickAction) {
                    "open_pdf" -> "pdf"
                    "open_warda" -> "warda"
                    else -> "image"
                }
            )
            dispatchIncomingPayload(payload, notifyLive)
            return
        }

        // 2. Direct Android ACTION_VIEW / ACTION_SEND intents
        val action = intent.action
        val uri: Uri? = when (action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            }
            else -> null
        }
        if (uri == null) return

        val mime = intent.type ?: contentResolver.getType(uri) ?: ""
        val copied = copyIncomingUriToCache(uri, mime) ?: return
        dispatchIncomingPayload(copied, notifyLive)
    }

    private fun dispatchIncomingPayload(payload: Map<String, Any>, notifyLive: Boolean) {
        if (notifyLive && filesChannel != null) {
            runOnUiThread {
                try {
                    filesChannel?.invokeMethod("onFileOpened", payload)
                } catch (_: Exception) {
                    pendingIncomingFile = payload
                }
            }
        } else {
            pendingIncomingFile = payload
        }
    }

    private fun copyIncomingUriToCache(uri: Uri, mime: String): Map<String, String>? {
        return try {
            var displayName: String? = null
            if (uri.scheme == "content") {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) displayName = c.getString(idx)
                    }
                }
            }
            if (displayName.isNullOrBlank()) {
                displayName = uri.lastPathSegment?.substringAfterLast('/')
            }
            val safeRawName = (displayName ?: "incoming_file")
                .replace(Regex("[/\\\\:*?\"<>|]"), "_")
                .trim()
            val lowerName = safeRawName.lowercase()
            val lowerMime = mime.lowercase()

            val finalName = when {
                lowerName.endsWith(".pdf") || lowerName.endsWith(".warda") -> safeRawName
                lowerMime.contains("pdf") -> "$safeRawName.pdf"
                else -> safeRawName
            }

            val dir = File(cacheDir, "warda_incoming")
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, "${System.currentTimeMillis()}_$finalName")

            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output, 64 * 1024)
                    output.flush()
                }
            } ?: return null

            if (!outFile.exists() || outFile.length() == 0L) return null

            // Sniff magic header so even MIME-less files from WhatsApp open properly!
            val header = ByteArray(5)
            val readLen = FileInputStream(outFile).use { it.read(header) }
            val isPdf = (readLen >= 4 && header[0] == '%'.code.toByte() &&
                header[1] == 'P'.code.toByte() && header[2] == 'D'.code.toByte() &&
                header[3] == 'F'.code.toByte()) ||
                finalName.lowercase().endsWith(".pdf") ||
                lowerMime.contains("pdf")
            val isZip = readLen >= 2 && header[0] == 'P'.code.toByte() && header[1] == 'K'.code.toByte()
            val kind = when {
                isPdf -> "pdf"
                finalName.lowercase().endsWith(".warda") || isZip -> "warda"
                else -> "unknown"
            }

            mapOf(
                "path" to outFile.absolutePath,
                "name" to finalName,
                "mime" to mime,
                "kind" to kind
            )
        } catch (_: Exception) {
            null
        }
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

                "getInstalledApkInfo" -> {
                    Thread {
                        try {
                            val srcPath = applicationInfo.sourceDir
                            val srcFile = File(srcPath)
                            if (!srcFile.exists()) {
                                runOnUiThread { result.success(null) }
                                return@Thread
                            }
                            val sha = DeltaPatcher.sha256OfFile(srcFile)
                            val payload = mapOf(
                                "path" to srcPath,
                                "size" to srcFile.length(),
                                "sha256" to sha
                            )
                            runOnUiThread { result.success(payload) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("APK_INFO_ERR", e.message, null) }
                        }
                    }.start()
                }

                "applyDeltaPatch" -> {
                    val patchPath = call.argument<String>("patchPath")
                    val outputApkPath = call.argument<String>("outputApkPath")
                    val expectedSha256 = call.argument<String>("expectedSha256")
                    if (patchPath.isNullOrBlank() || outputApkPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "patchPath and outputApkPath required", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val oldApk = File(applicationInfo.sourceDir)
                            val res = DeltaPatcher.applyPatch(
                                oldFile = oldApk,
                                patchFile = File(patchPath),
                                outFile = File(outputApkPath),
                                expectedSha256 = expectedSha256
                            )
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "ok" to res.ok,
                                        "sha256" to res.sha256,
                                        "error" to res.error
                                    )
                                )
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "ok" to false,
                                        "sha256" to "",
                                        "error" to (e.message ?: "Delta patch exception")
                                    )
                                )
                            }
                        }
                    }.start()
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

                "deconstructTableauAssets" -> {
                    val imagePath = call.argument<String>("imagePath")
                    val outputDir = call.argument<String>("outputDir")
                    val sensitivity = call.argument<Double>("sensitivity") ?: 0.5
                    val includePhotoCrops = call.argument<Boolean>("includePhotoCrops") ?: false
                    val reconstructBackground = call.argument<Boolean>("reconstructBackground") ?: true
                    @Suppress("UNCHECKED_CAST")
                    val rawRegions = (call.argument<List<Any>>("regions") ?: emptyList())
                        .mapNotNull { it as? Map<String, Any?> }
                    if (imagePath.isNullOrBlank() || outputDir.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing imagePath or outputDir", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val out = TableauAnalyzerHelper.deconstructAssets(
                                imagePath = imagePath,
                                regions = rawRegions,
                                outputDir = outputDir,
                                sensitivity = sensitivity,
                                includePhotoCrops = includePhotoCrops,
                                reconstructBackground = reconstructBackground
                            )
                            runOnUiThread { result.success(out) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "DECONSTRUCT_FAILED",
                                    e.message ?: "Asset deconstruction failed",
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
                            val detailed = FaceAndPrintRestoreHelper.detectPaperCornersDetailed(imagePath)
                            runOnUiThread { result.success(detailed) }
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

        // ---- BUILT-IN NATIVE PDF RENDERER CHANNEL ----
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PDF_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getPdfInfo" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "PDF path is empty", null)
                        return@setMethodCallHandler
                    }
                    PdfNativeHelper.getPdfInfo(
                        filePath = path,
                        onSuccess = { info -> runOnUiThread { result.success(info) } },
                        onError = { msg -> runOnUiThread { result.error("PDF_INFO_ERROR", msg, null) } }
                    )
                }

                "renderPage" -> {
                    val path = call.argument<String>("path")
                    val pageIndex = call.argument<Int>("pageIndex") ?: 0
                    val targetWidth = call.argument<Int>("targetWidth") ?: 1200
                    val outPath = call.argument<String>("outPath")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "PDF path is empty", null)
                        return@setMethodCallHandler
                    }
                    PdfNativeHelper.renderPageToFile(
                        context = applicationContext,
                        filePath = path,
                        pageIndex = pageIndex,
                        targetWidth = targetWidth,
                        outFilePath = outPath,
                        onSuccess = { info -> runOnUiThread { result.success(info) } },
                        onError = { msg -> runOnUiThread { result.error("PDF_RENDER_ERROR", msg, null) } }
                    )
                }

                else -> result.notImplemented()
            }
        }

        // ---- INCOMING FILES (.pdf / .warda) & INSTALLED APK SHARE CHANNEL ----
        val fChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FILES_CHANNEL
        )
        filesChannel = fChannel
        fChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFile" -> {
                    val payload = pendingIncomingFile
                    pendingIncomingFile = null
                    result.success(payload)
                }

                "prepareShareableApk" -> {
                    val versionLabel = (call.argument<String>("version") ?: "latest")
                        .replace(Regex("[^a-zA-Z0-9._-]"), "_")
                    Thread {
                        try {
                            val srcApk = File(applicationInfo.sourceDir)
                            if (!srcApk.exists()) {
                                runOnUiThread {
                                    result.error("APK_NOT_FOUND", "Installed APK not accessible", null)
                                }
                                return@Thread
                            }
                            val shareDir = File(cacheDir, "warda_share_apk")
                            if (!shareDir.exists()) shareDir.mkdirs()
                            shareDir.listFiles()?.forEach { it.delete() }
                            val destApk = File(shareDir, "warda-editor-v$versionLabel.apk")
                            FileInputStream(srcApk).use { input ->
                                FileOutputStream(destApk).use { output ->
                                    input.copyTo(output, 128 * 1024)
                                    output.flush()
                                }
                            }
                            runOnUiThread { result.success(destApk.absolutePath) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("APK_COPY_FAILED", e.message ?: "Failed", null)
                            }
                        }
                    }.start()
                }

                else -> result.notImplemented()
            }
        }

        // ---- ADAWAT PRO TOOLS CHANNEL (PDFBox + Image/Doc Converters + CamScanner Filters) ----
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ADAWAT_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "convertImage" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val targetFormat = call.argument<String>("targetFormat") ?: "jpg"
                    val quality = call.argument<Int>("quality") ?: 90
                    val maxEdge = call.argument<Int>("maxEdge") ?: 0
                    AdawatToolsHelper.convertImage(
                        inputPath = inputPath,
                        outputPath = outputPath,
                        targetFormat = targetFormat,
                        quality = quality,
                        maxEdge = maxEdge,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("CONVERT_ERR", msg, null) } }
                    )
                }

                "applyScanFilter" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val mode = call.argument<String>("mode") ?: "magic"
                    AdawatToolsHelper.applyScanFilter(
                        inputPath = inputPath,
                        outputPath = outputPath,
                        mode = mode,
                        onSuccess = { path -> runOnUiThread { result.success(path) } },
                        onError = { msg -> runOnUiThread { result.error("SCAN_ERR", msg, null) } }
                    )
                }

                "mergePdfs" -> {
                    val inputs = call.argument<List<String>>("inputPaths") ?: emptyList()
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    AdawatToolsHelper.mergePdfs(
                        context = applicationContext,
                        inputPaths = inputs,
                        outputPath = outputPath,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("MERGE_ERR", msg, null) } }
                    )
                }

                "organizePdf" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val pageIndices = call.argument<List<Int>>("pageIndices") ?: emptyList()
                    val rotations = call.argument<List<Int>>("rotations") ?: emptyList()
                    AdawatToolsHelper.organizePdf(
                        context = applicationContext,
                        inputPath = inputPath,
                        outputPath = outputPath,
                        pageIndices = pageIndices,
                        rotations = rotations,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("ORGANIZE_ERR", msg, null) } }
                    )
                }

                "splitPdf" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputDir = call.argument<String>("outputDir") ?: ""
                    AdawatToolsHelper.splitPdf(
                        context = applicationContext,
                        inputPath = inputPath,
                        outputDir = outputDir,
                        onSuccess = { list -> runOnUiThread { result.success(list) } },
                        onError = { msg -> runOnUiThread { result.error("SPLIT_ERR", msg, null) } }
                    )
                }

                "compressPdf" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    val level = call.argument<String>("level") ?: "balanced"
                    AdawatToolsHelper.compressPdf(
                        context = applicationContext,
                        inputPath = inputPath,
                        outputPath = outputPath,
                        level = level,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("COMPRESS_ERR", msg, null) } }
                    )
                }

                "extractPdfText" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    AdawatToolsHelper.extractPdfText(
                        context = applicationContext,
                        inputPath = inputPath,
                        onSuccess = { txt -> runOnUiThread { result.success(txt) } },
                        onError = { msg -> runOnUiThread { result.error("TEXT_ERR", msg, null) } }
                    )
                }

                "extractPdfTextByPages" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val rawPages = call.argument<List<Any>>("pageIndices")
                    val pageIndices = rawPages?.mapNotNull { (it as? Number)?.toInt() }
                    AdawatToolsHelper.extractPdfTextByPages(
                        context = applicationContext,
                        inputPath = inputPath,
                        pageIndices = pageIndices,
                        onSuccess = { pages -> runOnUiThread { result.success(pages) } },
                        onError = { msg -> runOnUiThread { result.error("TEXT_ERR", msg, null) } }
                    )
                }

                "pdfToImages" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputDir = call.argument<String>("outputDir") ?: ""
                    val format = call.argument<String>("format") ?: "png"
                    val quality = call.argument<Int>("quality") ?: 92
                    val dpi = call.argument<Int>("dpi") ?: 220
                    AdawatToolsHelper.pdfToImages(
                        inputPath = inputPath,
                        outputDir = outputDir,
                        format = format,
                        quality = quality,
                        dpi = dpi,
                        onSuccess = { list -> runOnUiThread { result.success(list) } },
                        onError = { msg -> runOnUiThread { result.error("PDF2IMG_ERR", msg, null) } }
                    )
                }

                "documentToPdf" -> {
                    val inputPath = call.argument<String>("inputPath") ?: ""
                    val outputPath = call.argument<String>("outputPath") ?: ""
                    AdawatToolsHelper.documentToPdf(
                        inputPath = inputPath,
                        outputPath = outputPath,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("DOC2PDF_ERR", msg, null) } }
                    )
                }

                "recognizeImageText" -> {
                    val imagePath = call.argument<String>("imagePath") ?: ""
                    val detModelPath = call.argument<String>("detModelPath") ?: ""
                    val recModelPath = call.argument<String>("recModelPath") ?: ""
                    val applyBidi = call.argument<Boolean>("applyBidi") ?: true
                    ImageOcrHelper.recognizeImageText(
                        context = applicationContext,
                        imagePath = imagePath,
                        detModelPath = detModelPath,
                        recModelPath = recModelPath,
                        applyBidi = applyBidi,
                        onSuccess = { res -> runOnUiThread { result.success(res) } },
                        onError = { msg -> runOnUiThread { result.error("OCR_ERR", msg, null) } }
                    )
                }

                "recognizePdfPages" -> {
                    val pdfPath = call.argument<String>("pdfPath") ?: ""
                    val detModelPath = call.argument<String>("detModelPath") ?: ""
                    val recModelPath = call.argument<String>("recModelPath") ?: ""
                    val rawPages = call.argument<List<Any>>("pageIndices")
                    val pageIndices = rawPages?.mapNotNull { (it as? Number)?.toInt() }
                    val applyBidi = call.argument<Boolean>("applyBidi") ?: true
                    ImageOcrHelper.recognizePdfPages(
                        context = applicationContext,
                        pdfPath = pdfPath,
                        detModelPath = detModelPath,
                        recModelPath = recModelPath,
                        pageIndices = pageIndices,
                        applyBidi = applyBidi,
                        onSuccess = { pages -> runOnUiThread { result.success(pages) } },
                        onError = { msg -> runOnUiThread { result.error("OCR_PDF_ERR", msg, null) } }
                    )
                }

                else -> result.notImplemented()
            }
        }

        // Native Android Voice Input (RecognizerIntent + explicit RECORD_AUDIO permission)
        // Bypasses MIUI/HyperOS/Android 13-15 background SpeechRecognizer silent hangs!
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VOICE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureAudioPermission" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        result.success(true)
                    } else {
                        pendingAudioPermResult?.success(false)
                        pendingAudioPermResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_RECORD_AUDIO
                        )
                    }
                }

                "startSystemVoiceInput" -> {
                    val locale = (call.argument<String>("locale") ?: "ar-EG")
                        .replace('_', '-')
                    val prompt = call.argument<String>("prompt") ?: "تحدث الآن..."
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(
                            RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                            RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                        )
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
                        putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
                        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                    }
                    if (intent.resolveActivity(packageManager) == null) {
                        result.error(
                            "NO_VOICE_ACTIVITY",
                            "No system speech recognizer activity available",
                            null
                        )
                    } else {
                        try {
                            pendingVoiceResult?.success("")
                            pendingVoiceResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_VOICE_INPUT)
                        } catch (e: ActivityNotFoundException) {
                            pendingVoiceResult = null
                            result.error("NO_VOICE_ACTIVITY", e.message, null)
                        } catch (e: Exception) {
                            pendingVoiceResult = null
                            result.error("VOICE_LAUNCH_ERR", e.message, null)
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VOICE_INPUT) {
            val cb = pendingVoiceResult
            pendingVoiceResult = null
            if (cb != null) {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                    cb.success(matches?.firstOrNull()?.trim() ?: "")
                } else {
                    cb.success("")
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val cb = pendingAudioPermResult
            pendingAudioPermResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            cb?.success(granted)
        }
    }
}
