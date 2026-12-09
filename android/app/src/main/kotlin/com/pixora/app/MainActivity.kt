package com.pixora.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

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
                    if (!apkFile.exists()) {
                        result.error("FILE_NOT_FOUND", "APK file not found", null)
                        return@setMethodCallHandler
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success("needs_permission")
                            return@setMethodCallHandler
                        }

                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.warda_updater_provider",
                            apkFile
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(
                                contentUri,
                                "application/vnd.android.package-archive"
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success("opened")
                    } catch (e: Exception) {
                        result.error("INSTALL_FAILED", e.message, null)
                    }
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
