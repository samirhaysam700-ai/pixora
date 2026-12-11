package com.pixora.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.pdf.PdfDocument
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.exifinterface.media.ExifInterface
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.cos.COSDictionary
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.multipdf.PDFMergerUtility
import com.tom_roush.pdfbox.multipdf.Splitter
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDResources
import com.tom_roush.pdfbox.pdmodel.graphics.form.PDFormXObject
import com.tom_roush.pdfbox.pdmodel.graphics.image.JPEGFactory
import com.tom_roush.pdfbox.pdmodel.graphics.image.PDImageXObject
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.Normalizer
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Native Android tools suite inspired by Adawat (github.com/samirhaysam700-ai/adawat):
 * - PDF Merge, Split, Organize (reorder/rotate/delete), Compress, Extract Arabic/English Text, PDF -> Images
 * - Universal Image Format Converter (PNG, JPG, WEBP, BMP, TIFF, ICO, PDF) with EXIF strip & resize
 * - Offline Document Converter (DOCX / TXT / MD / HTML -> PDF with native Android Arabic RTL shaping!)
 * - CamScanner-grade scan enhancement filters (Magic Color, Crisp Document, B&W Photocopy)
 */
object AdawatToolsHelper {
    private val executor = Executors.newSingleThreadExecutor()
    @Volatile
    private var pdfBoxInitialized = false

    private fun ensurePdfBox(context: Context) {
        if (!pdfBoxInitialized) {
            PDFBoxResourceLoader.init(context.applicationContext)
            pdfBoxInitialized = true
        }
    }

    private fun loadExifCorrectedBitmap(path: String, maxEdge: Int = 0): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sampleSize = 1
        if (maxEdge > 0 && bounds.outWidth > 0 && bounds.outHeight > 0) {
            val longest = max(bounds.outWidth, bounds.outHeight)
            while (longest / (sampleSize * 2) >= maxEdge) {
                sampleSize *= 2
            }
        }
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val raw = BitmapFactory.decodeFile(path, opts)
            ?: throw IllegalStateException("Could not decode image: $path")

        val orientation = try {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }

        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
        }

        var current = if (!matrix.isIdentity) {
            Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true).also {
                if (it !== raw) raw.recycle()
            }
        } else {
            raw
        }

        if (maxEdge > 0 && max(current.width, current.height) > maxEdge) {
            val scale = maxEdge.toFloat() / max(current.width, current.height).toFloat()
            val nw = max(1, (current.width * scale).roundToInt())
            val nh = max(1, (current.height * scale).roundToInt())
            val resized = Bitmap.createScaledBitmap(current, nw, nh, true)
            if (resized !== current) current.recycle()
            current = resized
        }
        return current
    }

    private fun flattenOnWhite(src: Bitmap): Bitmap {
        if (!src.hasAlpha()) return src
        val out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        c.drawColor(Color.WHITE)
        c.drawBitmap(src, 0f, 0f, null)
        return out
    }

    // ==================== 1. IMAGE FORMAT CONVERTER (Adawat Encoders) ====================

    fun convertImage(
        inputPath: String,
        outputPath: String,
        targetFormat: String,
        quality: Int,
        maxEdge: Int,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            var bmp: Bitmap? = null
            try {
                val srcFile = File(inputPath)
                if (!srcFile.exists()) {
                    onError("Input image not found")
                    return@execute
                }
                val beforeSize = srcFile.length()
                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                bmp = loadExifCorrectedBitmap(inputPath, maxEdge = maxEdge)
                val q = quality.coerceIn(25, 100)
                val fmt = targetFormat.lowercase()

                when (fmt) {
                    "jpg", "jpeg" -> {
                        val flat = flattenOnWhite(bmp)
                        FileOutputStream(outFile).use { fos ->
                            flat.compress(Bitmap.CompressFormat.JPEG, q, fos)
                        }
                        if (flat !== bmp) flat.recycle()
                    }
                    "png" -> {
                        FileOutputStream(outFile).use { fos ->
                            bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
                        }
                    }
                    "webp" -> {
                        val webpFmt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            if (q >= 100) Bitmap.CompressFormat.WEBP_LOSSLESS
                            else Bitmap.CompressFormat.WEBP_LOSSY
                        } else {
                            @Suppress("DEPRECATION")
                            Bitmap.CompressFormat.WEBP
                        }
                        FileOutputStream(outFile).use { fos ->
                            bmp.compress(webpFmt, q, fos)
                        }
                    }
                    "bmp" -> writeBmp(bmp, outFile)
                    "tiff", "tif" -> writeTiff(bmp, outFile)
                    "ico" -> writeIco(bmp, outFile)
                    "pdf" -> {
                        val doc = PdfDocument()
                        val flat = flattenOnWhite(bmp)
                        val pageInfo = PdfDocument.PageInfo.Builder(flat.width, flat.height, 1).create()
                        val page = doc.startPage(pageInfo)
                        page.canvas.drawColor(Color.WHITE)
                        page.canvas.drawBitmap(flat, 0f, 0f, null)
                        doc.finishPage(page)
                        FileOutputStream(outFile).use { fos -> doc.writeTo(fos) }
                        doc.close()
                        if (flat !== bmp) flat.recycle()
                    }
                    else -> {
                        onError("Unsupported target format: $targetFormat")
                        return@execute
                    }
                }

                onSuccess(
                    mapOf(
                        "outputPath" to outFile.absolutePath,
                        "beforeBytes" to beforeSize,
                        "afterBytes" to outFile.length(),
                        "width" to bmp.width,
                        "height" to bmp.height
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Image conversion failed")
            } finally {
                try { bmp?.recycle() } catch (_: Exception) {}
            }
        }
    }

    /** Adawat 32-bit uncompressed RGBA TIFF writer. */
    private fun writeTiff(bitmap: Bitmap, file: File) {
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w * h).also { bitmap.getPixels(it, 0, w, 0, 0, w, h) }
        val entries = 12
        val ifdOffset = 8
        val ifdSize = 2 + entries * 12 + 4
        val bitsOffset = ifdOffset + ifdSize
        val resolutionOffset = bitsOffset + 8
        val dataOffset = resolutionOffset + 16
        val dataSize = w * h * 4
        val buffer = ByteBuffer.allocate(dataOffset + dataSize).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put('I'.code.toByte()).put('I'.code.toByte()).putShort(42).putInt(ifdOffset)
        buffer.putShort(entries.toShort())
        fun entry(tag: Int, type: Int, count: Int, value: Int) {
            buffer.putShort(tag.toShort()).putShort(type.toShort()).putInt(count)
            if (type == 3 && count == 1) buffer.putShort(value.toShort()).putShort(0) else buffer.putInt(value)
        }
        entry(256, 4, 1, w)
        entry(257, 4, 1, h)
        entry(258, 3, 4, bitsOffset)
        entry(259, 3, 1, 1)
        entry(262, 3, 1, 2)
        entry(273, 4, 1, dataOffset)
        entry(277, 3, 1, 4)
        entry(278, 4, 1, h)
        entry(279, 4, 1, dataSize)
        entry(282, 5, 1, resolutionOffset)
        entry(283, 5, 1, resolutionOffset + 8)
        entry(338, 3, 1, 2)
        buffer.putInt(0)
        repeat(4) { buffer.putShort(8) }
        buffer.putInt(72).putInt(1).putInt(72).putInt(1)
        for (p in pixels) {
            buffer.put((p shr 16).toByte()).put((p shr 8).toByte()).put(p.toByte()).put((p ushr 24).toByte())
        }
        file.writeBytes(buffer.array())
    }

    /** Adawat 32-bit BMP (BITMAPV4HEADER) writer. */
    private fun writeBmp(bitmap: Bitmap, file: File) {
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w * h).also { bitmap.getPixels(it, 0, w, 0, 0, w, h) }
        val header = 14 + 108
        val size = header + w * h * 4
        val buffer = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put('B'.code.toByte()).put('M'.code.toByte()).putInt(size).putInt(0).putInt(header)
        buffer.putInt(108).putInt(w).putInt(h).putShort(1).putShort(32).putInt(3).putInt(w * h * 4)
        buffer.putInt(2835).putInt(2835).putInt(0).putInt(0)
        buffer.putInt(0x00FF0000).putInt(0x0000FF00).putInt(0x000000FF).putInt(0xFF000000.toInt())
        buffer.putInt(0x73524742)
        repeat(12) { buffer.putInt(0) }
        for (y in h - 1 downTo 0) {
            for (x in 0 until w) buffer.putInt(pixels[y * w + x])
        }
        file.writeBytes(buffer.array())
    }

    /** Adawat multi-size PNG ICO writer (256..16). */
    private fun writeIco(bitmap: Bitmap, file: File) {
        val side = min(256, max(bitmap.width, bitmap.height)).coerceAtLeast(16)
        val square = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val scale = side.toFloat() / max(bitmap.width, bitmap.height).toFloat()
        val dw = max(1, (bitmap.width * scale).roundToInt())
        val dh = max(1, (bitmap.height * scale).roundToInt())
        val scaledMain = Bitmap.createScaledBitmap(bitmap, dw, dh, true)
        Canvas(square).drawBitmap(scaledMain, (side - dw) / 2f, (side - dh) / 2f, null)
        if (scaledMain !== bitmap) scaledMain.recycle()

        val sizes = listOf(256, 128, 64, 48, 32, 16).filter { it <= side }.ifEmpty { listOf(side) }
        val images = sizes.map { s ->
            val resized = if (s == side) square else Bitmap.createScaledBitmap(square, s, s, true)
            val bytes = ByteArrayOutputStream().also {
                resized.compress(Bitmap.CompressFormat.PNG, 100, it)
            }.toByteArray()
            if (resized !== square) resized.recycle()
            bytes to s
        }
        square.recycle()

        file.outputStream().buffered().use { out ->
            val head = ByteBuffer.allocate(6 + images.size * 16).order(ByteOrder.LITTLE_ENDIAN)
            head.putShort(0).putShort(1).putShort(images.size.toShort())
            var offset = 6 + images.size * 16
            for ((bytes, s) in images) {
                head.put((s % 256).toByte()).put((s % 256).toByte()).put(0).put(0)
                head.putShort(1).putShort(32).putInt(bytes.size).putInt(offset)
                offset += bytes.size
            }
            out.write(head.array())
            images.forEach { out.write(it.first) }
        }
    }

    // ==================== 2. CAMSCANNER SCAN FILTER ENHANCER ====================

    fun applyScanFilter(
        inputPath: String,
        outputPath: String,
        mode: String, // original | magic | document | bw
        onSuccess: (String) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            var src: Bitmap? = null
            var out: Bitmap? = null
            try {
                src = loadExifCorrectedBitmap(inputPath, maxEdge = 2400)
                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                if (mode == "original") {
                    val flat = flattenOnWhite(src)
                    FileOutputStream(outFile).use { flat.compress(Bitmap.CompressFormat.JPEG, 94, it) }
                    if (flat !== src) flat.recycle()
                    onSuccess(outFile.absolutePath)
                    return@execute
                }

                val cm = ColorMatrix()
                when (mode) {
                    "magic" -> {
                        // CamScanner Magic Color: clean white paper + vivid crisp text/colors
                        val contrast = 1.32f
                        val brightness = 16f
                        val t = (-0.5f * contrast + 0.5f) * 255f + brightness
                        val contrastMat = ColorMatrix(
                            floatArrayOf(
                                contrast, 0f, 0f, 0f, t,
                                0f, contrast, 0f, 0f, t,
                                0f, 0f, contrast, 0f, t,
                                0f, 0f, 0f, 1f, 0f
                            )
                        )
                        val satMat = ColorMatrix().apply { setSaturation(1.22f) }
                        cm.postConcat(satMat)
                        cm.postConcat(contrastMat)
                    }
                    "document" -> {
                        // High-clarity document scan with gentle bright paper lift
                        val contrast = 1.48f
                        val brightness = 24f
                        val t = (-0.5f * contrast + 0.5f) * 255f + brightness
                        cm.set(
                            floatArrayOf(
                                contrast, 0f, 0f, 0f, t,
                                0f, contrast, 0f, 0f, t,
                                0f, 0f, contrast, 0f, t,
                                0f, 0f, 0f, 1f, 0f
                            )
                        )
                    }
                    "bw" -> {
                        // Crisp B&W photocopy look
                        val gray = ColorMatrix().apply { setSaturation(0f) }
                        val contrast = 1.75f
                        val brightness = 28f
                        val t = (-0.5f * contrast + 0.5f) * 255f + brightness
                        val cMat = ColorMatrix(
                            floatArrayOf(
                                contrast, 0f, 0f, 0f, t,
                                0f, contrast, 0f, 0f, t,
                                0f, 0f, contrast, 0f, t,
                                0f, 0f, 0f, 1f, 0f
                            )
                        )
                        cm.postConcat(gray)
                        cm.postConcat(cMat)
                    }
                }

                out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(out)
                canvas.drawColor(Color.WHITE)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                    colorFilter = ColorMatrixColorFilter(cm)
                }
                canvas.drawBitmap(src, 0f, 0f, paint)
                FileOutputStream(outFile).use { out.compress(Bitmap.CompressFormat.JPEG, 94, it) }
                onSuccess(outFile.absolutePath)
            } catch (e: Exception) {
                onError(e.message ?: "Scan filter failed")
            } finally {
                try { out?.recycle() } catch (_: Exception) {}
                try { src?.recycle() } catch (_: Exception) {}
            }
        }
    }

    // ==================== 3. PDFBOX PRO TOOLS (Merge / Split / Organize / Compress / Text) ====================

    fun mergePdfs(
        context: Context,
        inputPaths: List<String>,
        outputPath: String,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                val merger = PDFMergerUtility().apply { destinationFileName = outFile.absolutePath }
                var totalPages = 0
                for (p in inputPaths) {
                    val f = File(p)
                    if (!f.exists()) continue
                    PDDocument.load(f, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                        totalPages += doc.numberOfPages
                    }
                    merger.addSource(f)
                }
                merger.mergeDocuments(MemoryUsageSetting.setupTempFileOnly())
                onSuccess(
                    mapOf(
                        "outputPath" to outFile.absolutePath,
                        "pageCount" to totalPages,
                        "bytes" to outFile.length()
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Failed to merge PDFs")
            }
        }
    }

    fun organizePdf(
        context: Context,
        inputPath: String,
        outputPath: String,
        pageIndices: List<Int>,
        rotations: List<Int>,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val srcFile = File(inputPath)
                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                PDDocument.load(srcFile, MemoryUsageSetting.setupTempFileOnly()).use { source ->
                    PDDocument().use { result ->
                        for (i in pageIndices.indices) {
                            val idx = pageIndices[i]
                            if (idx < 0 || idx >= source.numberOfPages) continue
                            val turn = rotations.getOrElse(i) { 0 }
                            val original = source.getPage(idx)
                            val copy = PDPage(COSDictionary(original.cosObject))
                            copy.mediaBox = original.mediaBox
                            copy.cropBox = original.cropBox
                            copy.resources = original.resources
                            copy.cosObject.removeItem(COSName.PARENT)
                            copy.rotation = ((original.rotation + turn) % 360 + 360) % 360
                            result.addPage(copy)
                        }
                        result.save(outFile)
                    }
                }
                onSuccess(
                    mapOf(
                        "outputPath" to outFile.absolutePath,
                        "pageCount" to pageIndices.size,
                        "bytes" to outFile.length()
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Failed to organize PDF")
            }
        }
    }

    fun splitPdf(
        context: Context,
        inputPath: String,
        outputDir: String,
        onSuccess: (List<String>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val srcFile = File(inputPath)
                val dir = File(outputDir).also { it.mkdirs() }
                val outputs = ArrayList<String>()
                PDDocument.load(srcFile, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                    val splitDocs = Splitter().split(doc)
                    splitDocs.forEachIndexed { idx, single ->
                        val f = File(dir, "${srcFile.nameWithoutExtension}_page_${idx + 1}.pdf")
                        single.use { it.save(f) }
                        outputs.add(f.absolutePath)
                    }
                }
                onSuccess(outputs)
            } catch (e: Exception) {
                onError(e.message ?: "Failed to split PDF")
            }
        }
    }

    fun compressPdf(
        context: Context,
        inputPath: String,
        outputPath: String,
        level: String, // light | balanced | strong
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val srcFile = File(inputPath)
                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                val (maxPixels, quality) = when (level) {
                    "light" -> 2200 to 0.80f
                    "strong" -> 1250 to 0.50f
                    else -> 1700 to 0.66f
                }
                PDDocument.load(srcFile, MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                    val seen = HashSet<Any>()
                    for (page in doc.pages) {
                        page.resources?.let { recompressResources(doc, it, seen, maxPixels, quality) }
                    }
                    doc.save(outFile)
                }
                onSuccess(
                    mapOf(
                        "outputPath" to outFile.absolutePath,
                        "beforeBytes" to srcFile.length(),
                        "afterBytes" to outFile.length()
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Failed to compress PDF")
            }
        }
    }

    private fun recompressResources(
        doc: PDDocument,
        resources: PDResources,
        seen: MutableSet<Any>,
        maxPixels: Int,
        quality: Float
    ) {
        for (name in resources.xObjectNames) {
            val item = runCatching { resources.getXObject(name) }.getOrNull() ?: continue
            if (!seen.add(item.cosObject)) continue
            when (item) {
                is PDFormXObject -> item.resources?.let {
                    recompressResources(doc, it, seen, maxPixels, quality)
                }
                is PDImageXObject -> {
                    if (item.isStencil || item.width < 64 || item.height < 64) continue
                    if (item.cosObject.containsKey(COSName.SMASK) || item.cosObject.containsKey(COSName.MASK)) continue
                    val bmp = runCatching { item.image }.getOrNull() ?: continue
                    val scale = min(1f, maxPixels.toFloat() / max(bmp.width, bmp.height).toFloat())
                    val sized = if (scale < 1f) {
                        Bitmap.createScaledBitmap(
                            bmp,
                            max(1, (bmp.width * scale).roundToInt()),
                            max(1, (bmp.height * scale).roundToInt()),
                            true
                        )
                    } else bmp
                    val flat = flattenOnWhite(sized)
                    val smaller = runCatching { JPEGFactory.createFromImage(doc, flat, quality) }.getOrNull()
                    if (flat !== sized) flat.recycle()
                    if (sized !== bmp) sized.recycle()
                    bmp.recycle()
                    if (smaller != null && smaller.cosObject.length < item.cosObject.length) {
                        resources.put(name, smaller)
                    }
                }
            }
        }
    }

    private fun isArabicChar(c: Char): Boolean =
        c in '\u0600'..'\u06FF' || c in '\u0750'..'\u077F' ||
            c in '\uFB50'..'\uFDFF' || c in '\uFE70'..'\uFEFF'

    private fun extractSinglePageText(doc: PDDocument, pageIndexZeroBased: Int): String {
        val collected = ArrayList<TextPosition>()
        val stripper = object : PDFTextStripper() {
            override fun processTextPosition(text: TextPosition) {
                if (text.unicode.isNotBlank()) collected.add(text)
            }
        }.apply {
            startPage = pageIndexZeroBased + 1
            endPage = pageIndexZeroBased + 1
        }
        stripper.getText(doc)
        if (collected.isEmpty()) return ""

        val rows = ArrayList<ArrayList<TextPosition>>()
        for (g in collected.sortedBy { it.yDirAdj }) {
            val h = max(1f, g.heightDir)
            val row = rows.lastOrNull { abs(it[0].yDirAdj - g.yDirAdj) < h * 0.5f }
            if (row != null) row.add(g) else rows.add(arrayListOf(g))
        }

        val lines = rows.map { row ->
            val ordered = row.sortedBy { it.xDirAdj }
            val avg = ordered.map { it.widthDirAdj / max(1, it.unicode.length) }.average().toFloat()
            val words = ArrayList<ArrayList<TextPosition>>().apply { add(arrayListOf(ordered[0])) }
            for (i in 1 until ordered.size) {
                val gap = ordered[i].xDirAdj - (ordered[i - 1].xDirAdj + ordered[i - 1].widthDirAdj)
                if (gap > avg * 0.25f) words.add(arrayListOf(ordered[i])) else words.last().add(ordered[i])
            }
            val letters = row.sumOf { g -> g.unicode.count { it.isLetter() } }
            val arabic = row.sumOf { g -> g.unicode.count(::isArabicChar) }
            val rtl = arabic > letters / 2
            val inOrder = if (rtl) words.reversed() else words
            inOrder.joinToString(" ") { w ->
                val isArWord = w.any { g -> g.unicode.any(::isArabicChar) }
                (if (isArWord) w.reversed() else w).joinToString("") { it.unicode }
            }.let { Normalizer.normalize(it, Normalizer.Form.NFKC).trim() }
        }.filter { it.isNotEmpty() }

        return lines.joinToString("\n")
    }

    /** Extracts clean readable Arabic + English text from PDF (all pages combined). */
    fun extractPdfText(
        context: Context,
        inputPath: String,
        onSuccess: (String) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val pagesText = ArrayList<String>()
                PDDocument.load(File(inputPath), MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                    for (p in 0 until doc.numberOfPages) {
                        val txt = extractSinglePageText(doc, p)
                        if (txt.isNotEmpty()) pagesText.add(txt)
                    }
                }
                onSuccess(pagesText.joinToString("\n\n"))
            } catch (e: Exception) {
                onError(e.message ?: "Failed to extract text")
            }
        }
    }

    /**
     * Extracts clean Arabic + English text PAGE-BY-PAGE for selected 0-based page indices
     * (or all pages if [pageIndices] is null/empty), keeping every page separate!
     */
    fun extractPdfTextByPages(
        context: Context,
        inputPath: String,
        pageIndices: List<Int>?,
        onSuccess: (List<Map<String, Any>>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                ensurePdfBox(context)
                val out = ArrayList<Map<String, Any>>()
                PDDocument.load(File(inputPath), MemoryUsageSetting.setupTempFileOnly()).use { doc ->
                    val total = doc.numberOfPages
                    val targets: List<Int> = if (pageIndices.isNullOrEmpty()) {
                        (0 until total).toList()
                    } else {
                        pageIndices.filter { it in 0 until total }.distinct().sorted()
                    }
                    for (p in targets) {
                        val txt = extractSinglePageText(doc, p)
                        out.add(
                            hashMapOf(
                                "pageNumber" to (p + 1),
                                "text" to txt
                            )
                        )
                    }
                }
                onSuccess(out)
            } catch (e: Exception) {
                onError(e.message ?: "Failed to extract text")
            }
        }
    }

    /** Renders all (or selected) PDF pages to PNG/JPG/WebP images on disk. */
    fun pdfToImages(
        inputPath: String,
        outputDir: String,
        format: String,
        quality: Int,
        dpi: Int,
        onSuccess: (List<String>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            var pfd: ParcelFileDescriptor? = null
            var renderer: PdfRenderer? = null
            try {
                val src = File(inputPath)
                val dir = File(outputDir).also { it.mkdirs() }
                pfd = ParcelFileDescriptor.open(src, ParcelFileDescriptor.MODE_READ_ONLY)
                renderer = PdfRenderer(pfd)
                val outPaths = ArrayList<String>()
                val ext = when (format.lowercase()) {
                    "jpg", "jpeg" -> "jpg"
                    "webp" -> "webp"
                    else -> "png"
                }
                val q = quality.coerceIn(50, 100)
                val safeDpi = dpi.coerceIn(120, 300)

                for (i in 0 until renderer.pageCount) {
                    val page = renderer.openPage(i)
                    var bmp: Bitmap? = null
                    try {
                        var scale = safeDpi / 72f
                        scale = min(scale, 2800f / max(1, max(page.width, page.height)))
                        val w = max(1, (page.width * scale).roundToInt())
                        val h = max(1, (page.height * scale).roundToInt())
                        bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        bmp.eraseColor(Color.WHITE)
                        page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                        val outFile = File(dir, "${src.nameWithoutExtension}_p${i + 1}.$ext")
                        FileOutputStream(outFile).use { fos ->
                            when (ext) {
                                "jpg" -> bmp.compress(Bitmap.CompressFormat.JPEG, q, fos)
                                "webp" -> {
                                    val wf = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                        Bitmap.CompressFormat.WEBP_LOSSY
                                    } else {
                                        @Suppress("DEPRECATION")
                                        Bitmap.CompressFormat.WEBP
                                    }
                                    bmp.compress(wf, q, fos)
                                }
                                else -> bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
                            }
                        }
                        outPaths.add(outFile.absolutePath)
                    } finally {
                        try { bmp?.recycle() } catch (_: Exception) {}
                        page.close()
                    }
                }
                onSuccess(outPaths)
            } catch (e: Exception) {
                onError(e.message ?: "PDF to Images failed")
            } finally {
                try { renderer?.close() } catch (_: Exception) {}
                try { pfd?.close() } catch (_: Exception) {}
            }
        }
    }

    // ==================== 4. DOCUMENT (DOCX / TXT / MD / HTML) -> PDF ====================

    fun documentToPdf(
        inputPath: String,
        outputPath: String,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        executor.execute {
            try {
                val src = File(inputPath)
                if (!src.exists()) {
                    onError("File not found")
                    return@execute
                }
                val ext = src.extension.lowercase()
                val text = when (ext) {
                    "docx" -> extractTextFromDocx(src)
                    "html", "htm" -> stripHtmlTags(readTextSmart(src))
                    "md", "markdown" -> stripMarkdown(readTextSmart(src))
                    else -> readTextSmart(src)
                }
                if (text.isBlank()) {
                    onError("Document appears empty or unsupported")
                    return@execute
                }

                // Render cleanly onto crisp A4 pages with native Android RTL Arabic shaping!
                val pageW = 595
                val pageH = 842
                val margin = 46
                val contentW = pageW - margin * 2
                val contentH = pageH - margin * 2

                val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.parseColor("#18181B")
                    textSize = 13.5f
                }

                val isMostlyArabic = text.count(::isArabicChar) > text.count { it.isLetter() } / 3
                val align = if (isMostlyArabic) Layout.Alignment.ALIGN_OPPOSITE else Layout.Alignment.ALIGN_NORMAL

                val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, contentW)
                    .setAlignment(align)
                    .setLineSpacing(4f, 1.15f)
                    .setIncludePad(true)
                    .build()

                val pdf = PdfDocument()
                var pageNum = 1
                var startLine = 0
                val totalLines = layout.lineCount

                while (startLine < totalLines) {
                    val pageStartY = layout.getLineTop(startLine)
                    var endLine = startLine
                    while (endLine < totalLines &&
                        (layout.getLineBottom(endLine) - pageStartY) <= contentH
                    ) {
                        endLine++
                    }
                    if (endLine == startLine) endLine++

                    val pageInfo = PdfDocument.PageInfo.Builder(pageW, pageH, pageNum).create()
                    val page = pdf.startPage(pageInfo)
                    val canvas = page.canvas
                    canvas.drawColor(Color.WHITE)
                    canvas.save()
                    canvas.clipRect(margin, margin, pageW - margin, pageH - margin)
                    canvas.translate(margin.toFloat(), (margin - pageStartY).toFloat())
                    layout.draw(canvas)
                    canvas.restore()

                    // Subtle footer page number
                    val footPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        color = Color.GRAY
                        textSize = 9.5f
                        textAlign = Paint.Align.CENTER
                    }
                    canvas.drawText("$pageNum", pageW / 2f, (pageH - 20).toFloat(), footPaint)
                    pdf.finishPage(page)

                    startLine = endLine
                    pageNum++
                }

                val outFile = File(outputPath).also { it.parentFile?.mkdirs() }
                FileOutputStream(outFile).use { pdf.writeTo(it) }
                pdf.close()

                onSuccess(
                    mapOf(
                        "outputPath" to outFile.absolutePath,
                        "pageCount" to (pageNum - 1),
                        "bytes" to outFile.length()
                    )
                )
            } catch (e: Exception) {
                onError(e.message ?: "Document conversion failed")
            }
        }
    }

    private fun readTextSmart(file: File): String {
        val bytes = file.readBytes()
        if (bytes.size >= 2 &&
            ((bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) ||
                (bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()))
        ) {
            return String(bytes, Charsets.UTF_16).trimStart('\uFEFF')
        }
        return try {
            String(bytes, Charsets.UTF_8).trimStart('\uFEFF')
        } catch (_: Exception) {
            String(bytes, charset("windows-1256"))
        }
    }

    private fun extractTextFromDocx(file: File): String {
        val sb = StringBuilder()
        ZipInputStream(file.inputStream().buffered()).use { zis ->
            var entry = zis.nextEntry
            while (entry != null) {
                if (entry.name == "word/document.xml") {
                    val xml = zis.readBytes().toString(Charsets.UTF_8)
                    val paragraphs = xml.split(Regex("</w:p>"))
                    for (p in paragraphs) {
                        val matches = Regex("<w:t[^>]*>([^<]*)</w:t>").findAll(p)
                        val line = matches.joinToString("") { it.groupValues[1] }
                            .replace("&amp;", "&")
                            .replace("&lt;", "<")
                            .replace("&gt;", ">")
                            .replace("&quot;", "\"")
                            .replace("&apos;", "'")
                            .trim()
                        if (line.isNotEmpty()) {
                            sb.append(line).append("\n\n")
                        }
                    }
                    break
                }
                entry = zis.nextEntry
            }
        }
        return sb.toString().trim()
    }

    private fun stripHtmlTags(html: String): String {
        return html
            .replace(Regex("(?is)<(script|style)[^>]*>.*?</(script|style)>"), " ")
            .replace(Regex("(?i)<(br|p|div|h[1-6]|li|tr)[^>]*>"), "\n")
            .replace(Regex("<[^>]+>"), " ")
            .replace("&nbsp;", " ")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace(Regex("[ \t]+"), " ")
            .replace(Regex("\n{3,}"), "\n\n")
            .trim()
    }

    private fun stripMarkdown(md: String): String {
        return md
            .replace(Regex("^#{1,6}\\s+", RegexOption.MULTILINE), "")
            .replace(Regex("\\*\\*([^*]+)\\*\\*"), "$1")
            .replace(Regex("__([^_]+)__"), "$1")
            .replace(Regex("\\*([^*]+)\\*"), "$1")
            .replace(Regex("`([^`]+)`"), "$1")
            .replace(Regex("\\[([^\\]]+)\\]\\([^)]+\\)"), "$1")
            .trim()
    }
}
