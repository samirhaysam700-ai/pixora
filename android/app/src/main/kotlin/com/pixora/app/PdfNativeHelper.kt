package com.pixora.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Thread-safe native Android PdfRenderer wrapper.
 * Renders PDF pages at any requested width directly into cached PNG files on disk
 * (zero Binder IPC size limits and zero bloated third-party native C++ PDF binaries!).
 */
object PdfNativeHelper {
    private val executor = Executors.newSingleThreadExecutor()

    fun getPdfInfo(
        filePath: String,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            var pfd: ParcelFileDescriptor? = null
            var renderer: PdfRenderer? = null
            try {
                val file = File(filePath)
                if (!file.exists()) {
                    onError("PDF file not found")
                    return@execute
                }
                pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                renderer = PdfRenderer(pfd)
                val count = renderer.pageCount
                val pages = ArrayList<Map<String, Int>>(count)
                for (i in 0 until count) {
                    val page = renderer.openPage(i)
                    try {
                        pages.add(
                            mapOf(
                                "index" to i,
                                "width" to page.width,
                                "height" to page.height
                            )
                        )
                    } finally {
                        page.close()
                    }
                }
                onSuccess(
                    mapOf(
                        "pageCount" to count,
                        "pages" to pages,
                        "fileSize" to file.length()
                    )
                )
            } catch (e: SecurityException) {
                onError("PASSWORD_PROTECTED: ${e.message ?: "PDF is password protected"}")
            } catch (e: Exception) {
                onError(e.message ?: "Failed to open PDF")
            } finally {
                try { renderer?.close() } catch (_: Exception) {}
                try { pfd?.close() } catch (_: Exception) {}
            }
        }
    }

    fun renderPageToFile(
        context: Context,
        filePath: String,
        pageIndex: Int,
        targetWidth: Int,
        outFilePath: String?,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            var pfd: ParcelFileDescriptor? = null
            var renderer: PdfRenderer? = null
            var page: PdfRenderer.Page? = null
            var bitmap: Bitmap? = null
            try {
                val file = File(filePath)
                if (!file.exists()) {
                    onError("PDF file not found")
                    return@execute
                }
                val safeTargetW = targetWidth.coerceIn(180, 2800)

                val outFile = if (!outFilePath.isNullOrBlank()) {
                    File(outFilePath).also { it.parentFile?.mkdirs() }
                } else {
                    val cacheDir = File(context.cacheDir, "warda_pdf_pages")
                    if (!cacheDir.exists()) cacheDir.mkdirs()
                    val key = "${file.absolutePath.hashCode().toUInt()}_${file.lastModified()}_p${pageIndex}_w$safeTargetW"
                    File(cacheDir, "$key.png")
                }

                if (outFile.exists() && outFile.length() > 128 && outFilePath.isNullOrBlank()) {
                    pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                    renderer = PdfRenderer(pfd)
                    if (pageIndex in 0 until renderer.pageCount) {
                        page = renderer.openPage(pageIndex)
                        val ratio = page.height.toFloat() / page.width.coerceAtLeast(1).toFloat()
                        val h = (safeTargetW * ratio).toInt().coerceIn(120, 4200)
                        onSuccess(
                            mapOf(
                                "path" to outFile.absolutePath,
                                "width" to safeTargetW,
                                "height" to h
                            )
                        )
                        return@execute
                    }
                }

                pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                renderer = PdfRenderer(pfd)
                if (pageIndex < 0 || pageIndex >= renderer.pageCount) {
                    onError("Invalid page index $pageIndex")
                    return@execute
                }
                page = renderer.openPage(pageIndex)
                val pw = page.width.coerceAtLeast(1)
                val ph = page.height.coerceAtLeast(1)
                val scale = safeTargetW.toFloat() / pw.toFloat()
                val renderW = safeTargetW
                val renderH = (ph * scale).toInt().coerceIn(120, 4200)

                bitmap = Bitmap.createBitmap(renderW, renderH, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                canvas.drawColor(Color.WHITE)
                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)

                val tmp = File("${outFile.absolutePath}.tmp")
                FileOutputStream(tmp).use { fos ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, fos)
                    fos.flush()
                }
                if (outFile.exists()) outFile.delete()
                tmp.renameTo(outFile)

                onSuccess(
                    mapOf(
                        "path" to outFile.absolutePath,
                        "width" to renderW,
                        "height" to renderH
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Failed to render PDF page")
            } finally {
                try { bitmap?.recycle() } catch (_: Exception) {}
                try { page?.close() } catch (_: Exception) {}
                try { renderer?.close() } catch (_: Exception) {}
                try { pfd?.close() } catch (_: Exception) {}
            }
        }
    }
}
