package com.pixora.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.nio.FloatBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * On-Device Offline Bilingual (Arabic + English) AI OCR Engine using PaddleOCR PP-OCRv5 ONNX:
 * - Detection:   PP-OCRv5_mobile_det (~4.8 MB) — DBNet text line detector
 * - Recognition: arabic_PP-OCRv5_mobile_rec (~8.0 MB) — 749 classes covering Arabic, English, digits & symbols
 *
 * Runs 100% locally via onnxruntime-android with BiDi visual-to-logical Arabic reordering
 * and reading-order line/column sorting!
 */
object ImageOcrHelper {

    private val lock = Any()

    @Volatile
    private var detSession: OrtSession? = null
    @Volatile
    private var detModelPathCached: String? = null

    @Volatile
    private var recSession: OrtSession? = null
    @Volatile
    private var recModelPathCached: String? = null

    @Volatile
    private var cachedDict: Array<String>? = null

    private data class DetBox(
        val x: Float,      // normalized 0..1 left
        val y: Float,      // normalized 0..1 top
        val w: Float,      // normalized 0..1 width
        val h: Float,      // normalized 0..1 height
        val pxLeft: Float,
        val pxTop: Float,
        val pxRight: Float,
        val pxBottom: Float,
        val angleDeg: Float,
        val score: Float
    )

    private data class RecLine(
        val box: DetBox,
        val text: String,
        val confidence: Float
    )

    private fun getOrCreateSession(modelPath: String, isDet: Boolean): OrtSession {
        synchronized(lock) {
            if (isDet && detSession != null && detModelPathCached == modelPath) {
                return detSession!!
            }
            if (!isDet && recSession != null && recModelPathCached == modelPath) {
                return recSession!!
            }
            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 6)
                setIntraOpNumThreads(cores)
                setInterOpNumThreads(1)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelPath, opts)
            if (isDet) {
                try { detSession?.close() } catch (_: Exception) {}
                detSession = session
                detModelPathCached = modelPath
            } else {
                try { recSession?.close() } catch (_: Exception) {}
                recSession = session
                recModelPathCached = modelPath
            }
            return session
        }
    }

    private fun getDict(context: Context): Array<String> {
        cachedDict?.let { return it }
        synchronized(lock) {
            cachedDict?.let { return it }
            val list = ArrayList<String>(752)
            // Index 0 is CTC blank token
            list.add("")
            context.assets.open("ocr/arabic_ppocrv5_dict.txt").bufferedReader(Charsets.UTF_8).use { br ->
                br.forEachLine { line ->
                    list.add(line)
                }
            }
            // Trailing space class appended by CTCLabelDecode(use_space_char=True)
            list.add(" ")
            val arr = list.toTypedArray()
            cachedDict = arr
            return arr
        }
    }

    private fun decodeUprightBitmap(path: String, maxLongEdge: Int): Bitmap {
        val optsBounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, optsBounds)
        val rawW = max(1, optsBounds.outWidth)
        val rawH = max(1, optsBounds.outHeight)
        var sample = 1
        while (max(rawW / sample, rawH / sample) > maxLongEdge * 2) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val rawBmp = BitmapFactory.decodeFile(path, opts)
            ?: throw IllegalStateException("Cannot decode image file")

        var rotDeg = 0f
        var flipX = false
        try {
            val exif = ExifInterface(path)
            when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> rotDeg = 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> rotDeg = 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> rotDeg = 270f
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> flipX = true
            }
        } catch (_: Exception) {}

        val oriented = if (rotDeg != 0f || flipX) {
            val m = Matrix()
            if (flipX) m.postScale(-1f, 1f)
            if (rotDeg != 0f) m.postRotate(rotDeg)
            val b = Bitmap.createBitmap(rawBmp, 0, 0, rawBmp.width, rawBmp.height, m, true)
            if (b != rawBmp) rawBmp.recycle()
            b
        } else {
            rawBmp
        }

        val longEdge = max(oriented.width, oriented.height)
        if (longEdge <= maxLongEdge) return oriented
        val scale = maxLongEdge.toFloat() / longEdge.toFloat()
        val nw = max(1, (oriented.width * scale).roundToInt())
        val nh = max(1, (oriented.height * scale).roundToInt())
        val scaled = Bitmap.createScaledBitmap(oriented, nw, nh, true)
        if (scaled != oriented) oriented.recycle()
        return scaled
    }

    /**
     * Runs DBNet text detection (PP-OCRv5_mobile_det) and returns normalized bounding boxes
     * expanded smoothly for unclipped diacritics and descenders.
     */
    private fun detectTextBoxes(bitmap: Bitmap, detModelPath: String): List<DetBox> {
        val srcW = bitmap.width
        val srcH = bitmap.height

                val maxSide = 1280f
        val scale = if (max(srcW, srcH) > maxSide) {
            maxSide / max(srcW, srcH).toFloat()
        } else if (max(srcW, srcH) < 480f) {
            min(2.0f, 640f / max(srcW, srcH).toFloat())
        } else {
            1.0f
        }

        val scaledW = max(32, (srcW * scale).roundToInt())
        val scaledH = max(32, (srcH * scale).roundToInt())
        val detW = ((scaledW + 31) / 32) * 32
        val detH = ((scaledH + 31) / 32) * 32

        val scaledBmp = if (scaledW == srcW && scaledH == srcH) {
            bitmap
        } else {
            Bitmap.createScaledBitmap(bitmap, scaledW, scaledH, true)
        }

        val pixels = IntArray(scaledW * scaledH)
        scaledBmp.getPixels(pixels, 0, scaledW, 0, 0, scaledW, scaledH)
        if (scaledBmp != bitmap) scaledBmp.recycle()

        val stride = detW * detH
        val inputData = FloatArray(3 * stride)
        val stride2 = stride * 2

        // Det pipeline uses DecodeImage(BGR) + ImageNet mean/std normalization
        val inv255 = 1f / 255f
        val meanB = 0.485f; val stdB = 0.229f
        val meanG = 0.456f; val stdG = 0.224f
        val meanR = 0.406f; val stdR = 0.225f

        for (y in 0 until scaledH) {
            val srcRow = y * scaledW
            val dstRow = y * detW
            for (x in 0 until scaledW) {
                val p = pixels[srcRow + x]
                val r = ((p shr 16) and 0xFF) * inv255
                val g = ((p shr 8) and 0xFF) * inv255
                val b = (p and 0xFF) * inv255
                val dstIdx = dstRow + x
                inputData[dstIdx] = (b - meanB) / stdB
                inputData[dstIdx + stride] = (g - meanG) / stdG
                inputData[dstIdx + stride2] = (r - meanR) / stdR
            }
        }

        val session = getOrCreateSession(detModelPath, isDet = true)
        val env = OrtEnvironment.getEnvironment()
        val inputName = session.inputNames.iterator().next()
        val outputName = session.outputNames.iterator().next()
        val shape = longArrayOf(1L, 3L, detH.toLong(), detW.toLong())

        val probMap = FloatArray(stride)
        OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape).use { inTensor ->
            session.run(mapOf(inputName to inTensor), setOf(outputName)).use { results ->
                val outTensor = results.get(0) as OnnxTensor
                val buf = outTensor.floatBuffer
                buf.rewind()
                buf.get(probMap, 0, min(stride, buf.remaining()))
            }
        }

        // Binarize valid region and extract connected components (DBPostProcess)
        val thresh = 0.28f
        val bin = ByteArray(stride)
        for (y in 0 until scaledH) {
            val row = y * detW
            for (x in 0 until scaledW) {
                val idx = row + x
                if (probMap[idx] > thresh) bin[idx] = 1
            }
        }

        val visited = ByteArray(stride)
        val queue = IntArray(stride)
        val rawBoxes = ArrayList<DetBox>()
        val scaleXToSrc = srcW.toFloat() / scaledW.toFloat()
        val scaleYToSrc = srcH.toFloat() / scaledH.toFloat()

        for (sy in 0 until scaledH) {
            val sRow = sy * detW
            for (sx in 0 until scaledW) {
                val start = sRow + sx
                if (bin[start].toInt() == 0 || visited[start].toInt() != 0) continue

                var head = 0
                var tail = 0
                queue[tail++] = start
                visited[start] = 1

                var minX = sx; var maxX = sx
                var minY = sy; var maxY = sy
                var sumScore = 0.0
                var sumX = 0.0; var sumY = 0.0
                var sumXX = 0.0; var sumYY = 0.0; var sumXY = 0.0

                while (head < tail) {
                    val cur = queue[head++]
                    val cx = cur % detW
                    val cy = cur / detW
                    sumScore += probMap[cur].toDouble()
                    sumX += cx; sumY += cy
                    sumXX += cx.toDouble() * cx
                    sumYY += cy.toDouble() * cy
                    sumXY += cx.toDouble() * cy
                    if (cx < minX) minX = cx
                    if (cx > maxX) maxX = cx
                    if (cy < minY) minY = cy
                    if (cy > maxY) maxY = cy

                    // 8-connectivity merges slightly broken Arabic dot stems cleanly into one word/line
                    for (dy in -1..1) {
                        val ny = cy + dy
                        if (ny < 0 || ny >= scaledH) continue
                        val nRow = ny * detW
                        for (dx in -1..1) {
                            if (dx == 0 && dy == 0) continue
                            val nx = cx + dx
                            if (nx < 0 || nx >= scaledW) continue
                            val nIdx = nRow + nx
                            if (bin[nIdx].toInt() == 1 && visited[nIdx].toInt() == 0) {
                                visited[nIdx] = 1
                                queue[tail++] = nIdx
                            }
                        }
                    }
                }

                val count = tail
                val bw = maxX - minX + 1
                val bh = maxY - minY + 1
                if (count < 10 || min(bw, bh) < 3) continue
                val meanScore = (sumScore / count).toFloat()
                if (meanScore < 0.42f) continue

                // Orientation estimate from central moments when elongated
                var angleDeg = 0f
                if (bw > bh * 2.2f && count > 30) {
                    val mx = sumX / count
                    val my = sumY / count
                    val mu20 = sumXX / count - mx * mx
                    val mu02 = sumYY / count - my * my
                    val mu11 = sumXY / count - mx * my
                    val rad = 0.5 * atan2(2.0 * mu11, mu20 - mu02)
                    val deg = (rad * 180.0 / PI).toFloat()
                    if (abs(deg) in 2.5f..28f) angleDeg = deg
                }

                // DBPostProcess unclip expansion (generous vertically for Arabic dots & harakat)
                val shortSide = min(bw, bh).toFloat()
                val padX = max(3.5f, shortSide * 0.28f)
                val padY = max(4.0f, shortSide * 0.38f)

                val l = ((minX - padX) * scaleXToSrc).coerceIn(0f, srcW.toFloat() - 2f)
                val t = ((minY - padY) * scaleYToSrc).coerceIn(0f, srcH.toFloat() - 2f)
                val r = ((maxX + 1 + padX) * scaleXToSrc).coerceIn(l + 2f, srcW.toFloat())
                val b = ((maxY + 1 + padY) * scaleYToSrc).coerceIn(t + 2f, srcH.toFloat())

                rawBoxes.add(
                    DetBox(
                        x = l / srcW.toFloat(),
                        y = t / srcH.toFloat(),
                        w = (r - l) / srcW.toFloat(),
                        h = (b - t) / srcH.toFloat(),
                        pxLeft = l,
                        pxTop = t,
                        pxRight = r,
                        pxBottom = b,
                        angleDeg = angleDeg,
                        score = meanScore
                    )
                )
            }
        }

        return mergeOverlappingDetBoxes(rawBoxes, srcW.toFloat(), srcH.toFloat())
    }

    /** Deduplicates / merges nested or heavily overlapping boxes from DBNet connected components. */
    private fun mergeOverlappingDetBoxes(boxes: List<DetBox>, srcW: Float, srcH: Float): List<DetBox> {
        if (boxes.size <= 1) return boxes
        val sorted = boxes.sortedByDescending { (it.pxRight - it.pxLeft) * (it.pxBottom - it.pxTop) }.toMutableList()
        val kept = ArrayList<DetBox>(sorted.size)
        for (cand in sorted) {
            var mergedIdx = -1
            for (i in kept.indices) {
                val k = kept[i]
                val ix0 = max(cand.pxLeft, k.pxLeft)
                val iy0 = max(cand.pxTop, k.pxTop)
                val ix1 = min(cand.pxRight, k.pxRight)
                val iy1 = min(cand.pxBottom, k.pxBottom)
                if (ix1 <= ix0 || iy1 <= iy0) continue
                val inter = (ix1 - ix0) * (iy1 - iy0)
                val candArea = max(1f, (cand.pxRight - cand.pxLeft) * (cand.pxBottom - cand.pxTop))
                val kArea = max(1f, (k.pxRight - k.pxLeft) * (k.pxBottom - k.pxTop))
                val overlapVert = (iy1 - iy0) / max(1f, min(cand.pxBottom - cand.pxTop, k.pxBottom - k.pxTop))
                if (inter / candArea > 0.65f || (overlapVert > 0.72f && inter / min(candArea, kArea) > 0.40f)) {
                    mergedIdx = i
                    break
                }
            }
            if (mergedIdx >= 0) {
                val k = kept[mergedIdx]
                val l = min(k.pxLeft, cand.pxLeft)
                val t = min(k.pxTop, cand.pxTop)
                val r = max(k.pxRight, cand.pxRight)
                val b = max(k.pxBottom, cand.pxBottom)
                kept[mergedIdx] = k.copy(
                    x = l / srcW,
                    y = t / srcH,
                    w = (r - l) / srcW,
                    h = (b - t) / srcH,
                    pxLeft = l, pxTop = t, pxRight = r, pxBottom = b,
                    score = max(k.score, cand.score)
                )
            } else {
                kept.add(cand)
            }
        }
        return kept
    }

    /** Crops a text box cleanly (straightening mild slant if present) and runs arabic_PP-OCRv5_mobile_rec. */
    private fun recognizeBox(
        bitmap: Bitmap,
        box: DetBox,
        recSession: OrtSession,
        dict: Array<String>,
        applyBidi: Boolean
    ): Pair<String, Float> {
        if (bitmap.width < 2 || bitmap.height < 2) return "" to 0f
        val x0 = box.pxLeft.toInt().coerceIn(0, max(0, bitmap.width - 2))
        val y0 = box.pxTop.toInt().coerceIn(0, max(0, bitmap.height - 2))
        val cw = (box.pxRight - box.pxLeft).roundToInt().coerceIn(2, bitmap.width - x0)
        val ch = (box.pxBottom - box.pxTop).roundToInt().coerceIn(2, bitmap.height - y0)

        var crop = Bitmap.createBitmap(bitmap, x0, y0, cw, ch)
        if (abs(box.angleDeg) >= 2.5f && cw > ch * 1.8f) {
            val m = Matrix().apply { postRotate(-box.angleDeg) }
            val rotated = Bitmap.createBitmap(crop, 0, 0, crop.width, crop.height, m, true)
            if (rotated != crop) {
                if (crop != bitmap) crop.recycle()
                crop = rotated
            }
        } else if (crop.height >= crop.width * 3.2f && crop.height > 120) {
            // True vertical banner strip rotated 90° like PaddleOCR
            val m = Matrix().apply { postRotate(-90f) }
            val rotated = Bitmap.createBitmap(crop, 0, 0, crop.width, crop.height, m, true)
            if (rotated != crop) {
                if (crop != bitmap) crop.recycle()
                crop = rotated
            }
        }

        val targetH = 48
        val ratio = crop.width.toFloat() / max(1, crop.height).toFloat()
        val resizedW = ceil(targetH * ratio).toInt().coerceIn(16, 2400)
        val tensorW = max(320, resizedW)

        val resized = Bitmap.createScaledBitmap(crop, resizedW, targetH, true)
        if (resized != crop && crop != bitmap) crop.recycle()

        val pixels = IntArray(resizedW * targetH)
        resized.getPixels(pixels, 0, resizedW, 0, 0, resizedW, targetH)
        if (resized != bitmap) resized.recycle()

        val stride = targetH * tensorW
        val inputData = FloatArray(3 * stride)
        val stride2 = stride * 2

        // PaddleX OCRReisizeNormImg: BGR order + (x / 255 - 0.5) / 0.5, right padded with 0f
        val inv127 = 1f / 127.5f
        for (y in 0 until targetH) {
            val srcRow = y * resizedW
            val dstRow = y * tensorW
            for (x in 0 until resizedW) {
                val p = pixels[srcRow + x]
                val r = (p shr 16) and 0xFF
                val g = (p shr 8) and 0xFF
                val b = p and 0xFF
                val dstIdx = dstRow + x
                inputData[dstIdx] = b * inv127 - 1f
                inputData[dstIdx + stride] = g * inv127 - 1f
                inputData[dstIdx + stride2] = r * inv127 - 1f
            }
        }

        val env = OrtEnvironment.getEnvironment()
        val inputName = recSession.inputNames.iterator().next()
        val outputName = recSession.outputNames.iterator().next()
        val shape = longArrayOf(1L, 3L, targetH.toLong(), tensorW.toLong())

        var rawOut = ""
        var meanConf = 0f

        OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape).use { inTensor ->
            recSession.run(mapOf(inputName to inTensor), setOf(outputName)).use { results ->
                val outTensor = results.get(0) as OnnxTensor
                val infoShape = outTensor.info.shape
                val seqLen = if (infoShape.size >= 2) infoShape[1].toInt() else 1
                val numClasses = if (infoShape.size >= 3) infoShape[2].toInt() else dict.size
                val buf = outTensor.floatBuffer
                buf.rewind()
                val arr = FloatArray(seqLen * numClasses)
                buf.get(arr, 0, min(arr.size, buf.remaining()))

                val sb = StringBuilder()
                var prevId = -1
                var confSum = 0.0
                var confCount = 0

                for (t in 0 until seqLen) {
                    val base = t * numClasses
                    var bestId = 0
                    var bestVal = Float.NEGATIVE_INFINITY
                    var rowSum = 0f
                    for (c in 0 until numClasses) {
                        val v = arr[base + c]
                        rowSum += v
                        if (v > bestVal) {
                            bestVal = v
                            bestId = c
                        }
                    }

                    // Skip CTC blank (0) and repeated timesteps
                    if (bestId != 0 && bestId != prevId && bestId < dict.size) {
                        val token = dict[bestId]
                        if (token.isNotEmpty()) {
                            sb.append(token)
                            // Convert logit to prob if output isn't already softmaxed
                            val prob = if (abs(rowSum - 1f) < 0.08f && bestVal in 0f..1f) {
                                bestVal
                            } else {
                                var expSum = 0.0
                                for (c in 0 until numClasses) {
                                    expSum += exp((arr[base + c] - bestVal).toDouble())
                                }
                                (1.0 / max(1e-9, expSum)).toFloat()
                            }
                            confSum += prob
                            confCount++
                        }
                    }
                    prevId = bestId
                }

                rawOut = sb.toString().trim()
                meanConf = if (confCount > 0) (confSum / confCount).toFloat() else 0f
            }
        }

        val finalText = if (applyBidi && containsArabic(rawOut)) {
            bidiVisualToLogical(rawOut)
        } else {
            rawOut
        }
        return finalText to meanConf
    }

    private fun containsArabic(s: String): Boolean {
        for (ch in s) {
            val code = ch.code
            if (code in 0x0600..0x06FF || code in 0x0750..0x077F ||
                code in 0x08A0..0x08FF || code in 0xFB50..0xFDFF || code in 0xFE70..0xFEFF
            ) {
                return true
            }
        }
        return false
    }

    private fun isArabicCombiningMark(code: Int): Boolean {
        return code in 0x0610..0x061A ||
            code in 0x064B..0x065F ||
            code == 0x0670 ||
            code in 0x06D6..0x06ED
    }

    private fun isLtrChar(c: Char): Boolean {
        val code = c.code
        return (c in 'a'..'z') ||
            (c in 'A'..'Z') ||
            (c in '0'..'9') ||
            (code in 0x0660..0x0669) || // Eastern Arabic digits ٠..٩
            (code in 0x06F0..0x06F9)    // Persian/Urdu digits ۰..۹
    }

    private fun isLtrJoiner(c: Char): Boolean {
        return c == ' ' || c == '.' || c == '-' || c == '_' || c == '/' ||
            c == ':' || c == ',' || c == '٫' || c == '٬' || c == '\''
    }

    /**
     * Converts visual left-to-right CTC prediction from arabic_PP-OCRv5 back into proper
     * logical RTL reading order while preserving continuous LTR English/number runs
     * (including multi-word English phrases) and keeping Arabic diacritics attached.
     */
    private fun bidiVisualToLogical(visual: String): String {
        if (visual.isEmpty()) return visual
        val chunks = ArrayList<String>(visual.length)
        var i = 0
        val n = visual.length
        while (i < n) {
            val ch = visual[i]
            if (isLtrChar(ch)) {
                val sb = StringBuilder()
                while (i < n) {
                    val cur = visual[i]
                    if (isLtrChar(cur)) {
                        sb.append(cur)
                        i++
                    } else if (isLtrJoiner(cur)) {
                        // Keep spaces/punctuation inside a continuous LTR phrase if another LTR char follows
                        var j = i + 1
                        while (j < n && isLtrJoiner(visual[j])) j++
                        if (j < n && isLtrChar(visual[j])) {
                            while (i < j) {
                                sb.append(visual[i])
                                i++
                            }
                        } else {
                            break
                        }
                    } else {
                        break
                    }
                }
                chunks.add(sb.toString())
            } else {
                val sb = StringBuilder()
                val mirrored = when (ch) {
                    '(' -> ')'
                    ')' -> '('
                    '[' -> ']'
                    ']' -> '['
                    '{' -> '}'
                    '}' -> '{'
                    '<' -> '>'
                    '>' -> '<'
                    else -> ch
                }
                sb.append(mirrored)
                i++
                // Keep combining Arabic marks (harakat/shadda/tanween) attached AFTER their base letter
                while (i < n && isArabicCombiningMark(visual[i].code)) {
                    sb.append(visual[i])
                    i++
                }
                chunks.add(sb.toString())
            }
        }
        return chunks.asReversed().joinToString("").trim()
    }

    /** Groups detected lines by vertical band and orders RTL lines right-to-left & LTR left-to-right. */
    private fun assembleReadingOrder(lines: List<RecLine>): Pair<String, List<RecLine>> {
        if (lines.isEmpty()) return "" to emptyList()
        val ySorted = lines.sortedBy { it.box.y + it.box.h * 0.5f }
        val rows = ArrayList<MutableList<RecLine>>()

        for (item in ySorted) {
            val cy = item.box.y + item.box.h * 0.5f
            var placed = false
            for (row in rows) {
                val ref = row[0]
                val refTop = ref.box.y
                val refBot = ref.box.y + ref.box.h
                val itemTop = item.box.y
                val itemBot = item.box.y + item.box.h
                val overlap = min(refBot, itemBot) - max(refTop, itemTop)
                val minH = max(0.004f, min(ref.box.h, item.box.h))
                val refCy = ref.box.y + ref.box.h * 0.5f
                if (overlap > minH * 0.42f || abs(cy - refCy) < minH * 0.45f) {
                    row.add(item)
                    placed = true
                    break
                }
            }
            if (!placed) rows.add(mutableListOf(item))
        }

        val sb = StringBuilder()
        val ordered = ArrayList<RecLine>(lines.size)
        for ((rIdx, row) in rows.withIndex()) {
            val rowIsArabic = row.any { containsArabic(it.text) }
            val sortedRow = if (rowIsArabic) {
                row.sortedByDescending { it.box.x + it.box.w }
            } else {
                row.sortedBy { it.box.x }
            }
            if (rIdx > 0) sb.append('\n')
            for ((cIdx, item) in sortedRow.withIndex()) {
                if (cIdx > 0) sb.append(' ')
                sb.append(item.text)
                ordered.add(item)
            }
        }
        return sb.toString().trim() to ordered
    }

    /** Full single-image OCR returning `{text, boxCount, imageWidth, imageHeight, boxes: [...]}`. */
    fun recognizeImageText(
        context: Context,
        imagePath: String,
        detModelPath: String,
        recModelPath: String,
        applyBidi: Boolean = true,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        Thread {
            var bmp: Bitmap? = null
            try {
                if (!File(detModelPath).exists() || !File(recModelPath).exists()) {
                    onError("OCR AI models not downloaded yet")
                    return@Thread
                }
                bmp = decodeUprightBitmap(imagePath, 1600)
                val dict = getDict(context)
                val detBoxes = detectTextBoxes(bmp, detModelPath)
                val recSess = getOrCreateSession(recModelPath, isDet = false)

                val recLines = ArrayList<RecLine>(detBoxes.size)
                for (box in detBoxes) {
                    val (txt, conf) = recognizeBox(bmp, box, recSess, dict, applyBidi)
                    if (txt.isNotEmpty() && conf >= 0.20f) {
                        recLines.add(RecLine(box, txt, conf))
                    }
                }

                // Fallback: if DBNet found zero boxes on an extreme single-line banner crop, run rec on full image
                if (recLines.isEmpty() && bmp.width > bmp.height * 1.4f) {
                    val fullBox = DetBox(
                        x = 0f, y = 0f, w = 1f, h = 1f,
                        pxLeft = 0f, pxTop = 0f,
                        pxRight = bmp.width.toFloat(), pxBottom = bmp.height.toFloat(),
                        angleDeg = 0f, score = 1f
                    )
                    val (txt, conf) = recognizeBox(bmp, fullBox, recSess, dict, applyBidi)
                    if (txt.isNotEmpty() && conf >= 0.25f) {
                        recLines.add(RecLine(fullBox, txt, conf))
                    }
                }

                val (fullText, orderedLines) = assembleReadingOrder(recLines)
                val boxMaps = orderedLines.map { line ->
                    hashMapOf<String, Any>(
                        "x" to line.box.x.toDouble(),
                        "y" to line.box.y.toDouble(),
                        "w" to line.box.w.toDouble(),
                        "h" to line.box.h.toDouble(),
                        "text" to line.text,
                        "confidence" to line.confidence.toDouble()
                    )
                }

                onSuccess(
                    hashMapOf(
                        "text" to fullText,
                        "boxCount" to orderedLines.size,
                        "imageWidth" to bmp.width,
                        "imageHeight" to bmp.height,
                        "boxes" to boxMaps
                    )
                )
            } catch (e: Throwable) {
                onError(e.message ?: "OCR failed")
            } finally {
                try { bmp?.recycle() } catch (_: Exception) {}
            }
        }.start()
    }

    /** Renders scanned PDF pages and runs PP-OCRv5 per page cleanly on-device! */
    fun recognizePdfPages(
        context: Context,
        pdfPath: String,
        detModelPath: String,
        recModelPath: String,
        pageIndices: List<Int>?,
        applyBidi: Boolean = true,
        onSuccess: (List<Map<String, Any>>) -> Unit,
        onError: (String) -> Unit
    ) {
        Thread {
            var pfd: ParcelFileDescriptor? = null
            var renderer: PdfRenderer? = null
            try {
                if (!File(detModelPath).exists() || !File(recModelPath).exists()) {
                    onError("OCR AI models not downloaded yet")
                    return@Thread
                }
                pfd = ParcelFileDescriptor.open(File(pdfPath), ParcelFileDescriptor.MODE_READ_ONLY)
                renderer = PdfRenderer(pfd)
                val total = renderer.pageCount
                val targets = if (pageIndices.isNullOrEmpty()) {
                    (0 until total).toList()
                } else {
                    pageIndices.filter { it in 0 until total }.distinct().sorted()
                }

                val dict = getDict(context)
                val recSess = getOrCreateSession(recModelPath, isDet = false)
                val results = ArrayList<Map<String, Any>>(targets.size)

                for (pIdx in targets) {
                    val page = renderer.openPage(pIdx)
                    val targetLong = 1600f
                    val scale = targetLong / max(1, max(page.width, page.height)).toFloat()
                    val rw = max(1, (page.width * scale).roundToInt())
                    val rh = max(1, (page.height * scale).roundToInt())
                    val bmp = Bitmap.createBitmap(rw, rh, Bitmap.Config.ARGB_8888)
                    val c = Canvas(bmp)
                    c.drawColor(android.graphics.Color.WHITE)
                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    page.close()

                    val detBoxes = detectTextBoxes(bmp, detModelPath)
                    val recLines = ArrayList<RecLine>(detBoxes.size)
                    for (box in detBoxes) {
                        val (txt, conf) = recognizeBox(bmp, box, recSess, dict, applyBidi)
                        if (txt.isNotEmpty() && conf >= 0.20f) {
                            recLines.add(RecLine(box, txt, conf))
                        }
                    }
                    bmp.recycle()

                    val (fullText, ordered) = assembleReadingOrder(recLines)
                    results.add(
                        hashMapOf(
                            "pageNumber" to (pIdx + 1),
                            "text" to fullText,
                            "boxCount" to ordered.size
                        )
                    )
                }

                onSuccess(results)
            } catch (e: Throwable) {
                onError(e.message ?: "PDF OCR failed")
            } finally {
                try { renderer?.close() } catch (_: Exception) {}
                try { pfd?.close() } catch (_: Exception) {}
            }
        }.start()
    }
}
