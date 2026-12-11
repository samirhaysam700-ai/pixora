package com.pixora.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import androidx.exifinterface.media.ExifInterface
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.Face
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import java.io.File
import java.io.FileOutputStream
import java.nio.FloatBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Printed-Photo Restoration + 4-Corner Perspective Deskew + On-Device GPEN-BFR-256 AI Face Restoration:
 * 1. Auto-detects 4 corners of a photographed printed picture on a table & flattens it via true Homography
 * 2. Restores dull/yellowish/glared printed photos to bright, clean studio whites & vivid colors
 * 3. Uses Google ML Kit Face Detection (5-point landmarks) + GPEN-BFR-256 ONNX to restore razor-sharp
 *    eyes, eyelashes, eyebrows, smiles, hair & studio skin texture — 100% on-device & offline!
 */
object FaceAndPrintRestoreHelper {

    private val gpenLock = Any()
    @Volatile
    private var cachedGpenSession: OrtSession? = null
    @Volatile
    private var cachedGpenPath: String? = null

    private const val GPEN_SIZE = 256

    // Exact canonical arcface_128 5-point template scaled to 256x256 (matching FaceFusion gpen_bfr_256!)
    private val ARCFACE_256_PTS = arrayOf(
        Pair(84.89f, 109.90f),  // Left Eye (image left)
        Pair(171.11f, 109.90f), // Right Eye (image right)
        Pair(128.00f, 152.95f), // Nose Base
        Pair(93.94f, 198.41f),  // Mouth Left
        Pair(162.06f, 198.41f)  // Mouth Right
    )

    private fun getOrCreateGpenSession(modelPath: String): OrtSession {
        synchronized(gpenLock) {
            val existing = cachedGpenSession
            if (existing != null && cachedGpenPath == modelPath) return existing
            try {
                existing?.close()
            } catch (_: Exception) {}
            cachedGpenSession = null
            cachedGpenPath = null

            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 6)
                setIntraOpNumThreads(cores)
                setInterOpNumThreads(1)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelPath, opts)
            cachedGpenSession = session
            cachedGpenPath = modelPath
            return session
        }
    }

    /**
     * Auto-detects the 4 normalized corners [tlX, tlY, trX, trY, brX, brY, blX, blY]
     * of ANY photographed card, ID, business card, document, or printed photo using
     * [DocumentCornerDetector] (multi-channel Sobel + border flood + Otsu + closed edges + Hough + line snap).
     */
    fun detectPaperCornersDetailed(imagePath: String): Map<String, Any> {
        val bmp = decodeUprightBitmap(imagePath, 380)
        return try {
            val res = DocumentCornerDetector.detect(bmp)
            mapOf(
                "corners" to res.corners,
                "detected" to res.detected,
                "confidence" to res.confidence,
                "aspectRatio" to res.aspectRatio
            )
        } finally {
            bmp.recycle()
        }
    }

    fun detectPaperCorners(imagePath: String): List<Double> {
        val bmp = decodeUprightBitmap(imagePath, 380)
        return try {
            DocumentCornerDetector.detect(bmp).corners
        } finally {
            bmp.recycle()
        }
    }

    /**
     * Applies true Homography Perspective Straightening (4-corner warp) to flatten a
     * photographed printed picture into a crisp rectangular digital image!
     */
    fun applyPerspectiveCrop(
        imagePath: String,
        outPath: String,
        cornersNorm: List<Double>
    ): Map<String, Any> {
        if (cornersNorm.size < 8) throw IllegalArgumentException("Need 8 corner coordinates")
        val src = decodeUprightBitmap(imagePath, 2400)
        val sw = src.width.toFloat()
        val sh = src.height.toFloat()

        val x0 = (cornersNorm[0] * sw).toFloat()
        val y0 = (cornersNorm[1] * sh).toFloat()
        val x1 = (cornersNorm[2] * sw).toFloat()
        val y1 = (cornersNorm[3] * sh).toFloat()
        val x2 = (cornersNorm[4] * sw).toFloat()
        val y2 = (cornersNorm[5] * sh).toFloat()
        val x3 = (cornersNorm[6] * sw).toFloat()
        val y3 = (cornersNorm[7] * sh).toFloat()

        val topW = hypot((x1 - x0).toDouble(), (y1 - y0).toDouble())
        val botW = hypot((x2 - x3).toDouble(), (y2 - y3).toDouble())
        val leftH = hypot((x3 - x0).toDouble(), (y3 - y0).toDouble())
        val rightH = hypot((x2 - x1).toDouble(), (y2 - y1).toDouble())

        var rawW = max(topW, botW).coerceAtLeast(100.0)
        var rawH = max(leftH, rightH).coerceAtLeast(100.0)

        // Perspective-corrected true rectangle aspect ratio (Zhang & He closed-form recovery)
        val recoveredAr = recoverTruePerspectiveAspectRatio(
            sw.toDouble(), sh.toDouble(),
            x0.toDouble(), y0.toDouble(),
            x1.toDouble(), y1.toDouble(),
            x3.toDouble(), y3.toDouble(),
            x2.toDouble(), y2.toDouble()
        )
        val rawAr = rawW / rawH
        if (recoveredAr != null && recoveredAr in (rawAr * 0.68)..(rawAr * 1.48)) {
            if (recoveredAr >= rawAr) {
                rawW = rawH * recoveredAr
            } else {
                rawH = rawW / recoveredAr
            }
        }

        var outW = rawW.roundToInt().coerceIn(200, 2400)
        var outH = rawH.roundToInt().coerceIn(200, 2400)
        // Maintain natural high resolution
        val longest = max(outW, outH)
        if (longest > 2200) {
            val sc = 2200.0 / longest
            outW = max(120, (outW * sc).roundToInt())
            outH = max(120, (outH * sc).roundToInt())
        }

        val srcPts = floatArrayOf(x0, y0, x1, y1, x2, y2, x3, y3)
        val dstPts = floatArrayOf(0f, 0f, outW.toFloat(), 0f, outW.toFloat(), outH.toFloat(), 0f, outH.toFloat())
        val matrix = Matrix()
        matrix.setPolyToPoly(srcPts, 0, dstPts, 0, 4)

        val dstBmp = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(dstBmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(src, matrix, paint)
        src.recycle()

        val outFile = File(outPath)
        outFile.parentFile?.mkdirs()
        FileOutputStream(outFile).use { fos ->
            dstBmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
        }
        dstBmp.recycle()

        return mapOf(
            "outPath" to outPath,
            "width" to outW,
            "height" to outH
        )
    }

    /**
     * Closed-form perspective aspect-ratio recovery (Zhang & He, Microsoft Research)
     * given image size (sw, sh) and corners (m1=TL, m2=TR, m3=BL, m4=BR).
     */
    private fun recoverTruePerspectiveAspectRatio(
        sw: Double, sh: Double,
        x1: Double, y1: Double,
        x2: Double, y2: Double,
        x3: Double, y3: Double,
        x4: Double, y4: Double
    ): Double? {
        val u0 = sw * 0.5
        val v0 = sh * 0.5
        val m1x = x1 - u0; val m1y = y1 - v0
        val m2x = x2 - u0; val m2y = y2 - v0
        val m3x = x3 - u0; val m3y = y3 - v0
        val m4x = x4 - u0; val m4y = y4 - v0

        fun det3(
            a1: Double, b1: Double, c1: Double,
            a2: Double, b2: Double, c2: Double,
            a3: Double, b3: Double, c3: Double
        ): Double =
            a1 * (b2 * c3 - b3 * c2) - b1 * (a2 * c3 - a3 * c2) + c1 * (a2 * b3 - a3 * b2)

        val den = det3(m2x, m3x, m4x, m2y, m3y, m4y, 1.0, 1.0, 1.0)
        if (abs(den) < 1e-3) return null
        val k2 = det3(m1x, m3x, m4x, m1y, m3y, m4y, 1.0, 1.0, 1.0) / den
        val k3 = det3(m1x, m2x, m4x, m1y, m2y, m4y, 1.0, 1.0, 1.0) / -den
        if (!k2.isFinite() || !k3.isFinite()) return null
        // Only apply when real perspective foreshortening exists
        if (abs(k2 - 1.0) < 0.025 && abs(k3 - 1.0) < 0.025) return null

        val fDen = (k2 - 1.0) * (k3 - 1.0)
        if (abs(fDen) < 1e-5) return null
        val fSq = -((k2 * m2x - m1x) * (k3 * m3x - m1x) + (k2 * m2y - m1y) * (k3 * m3y - m1y)) / fDen
        val minFSq = (min(sw, sh) * 0.35) * (min(sw, sh) * 0.35)
        val maxFSq = (max(sw, sh) * 4.5) * (max(sw, sh) * 4.5)
        if (!fSq.isFinite() || fSq < minFSq || fSq > maxFSq) return null

        val wSq = (k2 * m2x - m1x) * (k2 * m2x - m1x) + (k2 * m2y - m1y) * (k2 * m2y - m1y) + (k2 - 1.0) * (k2 - 1.0) * fSq
        val hSq = (k3 * m3x - m1x) * (k3 * m3x - m1x) + (k3 * m3y - m1y) * (k3 * m3y - m1y) + (k3 - 1.0) * (k3 - 1.0) * fSq
        if (wSq <= 1e-3 || hSq <= 1e-3) return null
        val ar = sqrt(wSq / hSq)
        return if (ar.isFinite() && ar in 0.25..4.0) ar else null
    }

    /**
     * Full Studio Printed-Photo & AI Face Restoration Pipeline:
     * 1. Optional Real-ESRGAN 4x Super-Resolution (if [esrganModelPath] provided)
     * 2. Studio Print Color, Glare & White-Balance Restoration (turns dull paper prints into bright studio shots!)
     * 3. ML Kit 5-Point Face Detection + GPEN-BFR-256 ONNX Face Restoration (if [gpenModelPath] provided!)
     */
    fun restorePrintedAndFaces(
        imagePath: String,
        outPath: String,
        gpenModelPath: String?,
        esrganModelPath: String?,
        restorePrintColors: Boolean,
        onProgress: (Double, String) -> Unit,
        onSuccess: (Map<String, Any>) -> Unit,
        onError: (String) -> Unit
    ) {
        ImageEnhancerHelper.cancelRequested = false
        Thread {
            var workBmp: Bitmap? = null
            var tempUpscaleFile: File? = null
            try {
                val origSize = readUprightSize(imagePath)
                var workingSource = imagePath

                // Stage 1: Optional Real-ESRGAN 4x Super-Resolution for overall clothes/background/text sharpness!
                if (!esrganModelPath.isNullOrBlank() && File(esrganModelPath).exists()) {
                    onProgress(0.08, "upscaling")
                    val tmp = File.createTempFile("warda_esr_", ".png")
                    tempUpscaleFile = tmp
                    val latch = CountDownLatch(1)
                    var upErr: String? = null
                    ImageEnhancerHelper.upscaleWithOnnx(
                        imagePath = imagePath,
                        modelPath = esrganModelPath,
                        outPath = tmp.absolutePath,
                        engine = "realesrgan_x4",
                        clarity = 0.12,
                        denoise = 0.0,
                        autoTone = 0.0,
                        vibrance = 0.0,
                        onProgress = { p, _, _ ->
                            onProgress(0.08 + p * 0.48, "upscaling")
                        },
                        onSuccess = { latch.countDown() },
                        onError = { err -> upErr = err; latch.countDown() }
                    )
                    latch.await(180, TimeUnit.SECONDS)
                    if (ImageEnhancerHelper.cancelRequested) {
                        onError("Cancelled")
                        return@Thread
                    }
                    if (upErr == null && tmp.exists() && tmp.length() > 1024) {
                        workingSource = tmp.absolutePath
                    }
                }

                // Decode working bitmap (up to 2200px)
                val decoded = decodeUprightBitmap(workingSource, 2200)
                val work = if (decoded.isMutable) decoded else {
                    val c = decoded.copy(Bitmap.Config.ARGB_8888, true)
                        ?: throw IllegalStateException("Bitmap copy failed")
                    decoded.recycle()
                    c
                }
                workBmp = work
                val w = work.width
                val h = work.height

                // Stage 2: Studio Print Color, Glare-Flattening & Crisp White-Balance Restoration!
                if (restorePrintColors) {
                    onProgress(0.62, "print_restore")
                    val pixels = IntArray(w * h)
                    work.getPixels(pixels, 0, w, 0, 0, w, h)
                    restorePrintedPhotoColorsInPlace(pixels, w, h)
                    work.setPixels(pixels, 0, w, 0, 0, w, h)
                }

                // Stage 3: Google ML Kit Face Detection + GPEN-BFR-256 AI Face Restoration!
                var facesRestored = 0
                if (!gpenModelPath.isNullOrBlank() &&
                    File(gpenModelPath).exists() &&
                    File(gpenModelPath).length() > 50 * 1024 * 1024
                ) {
                    onProgress(0.74, "detecting_faces")
                    val faces = detectFacesBlocking(work)
                    if (faces.isNotEmpty() && !ImageEnhancerHelper.cancelRequested) {
                        val session = getOrCreateGpenSession(gpenModelPath)
                        val totalF = faces.size
                        for (idx in faces.indices) {
                            if (ImageEnhancerHelper.cancelRequested) {
                                onError("Cancelled")
                                return@Thread
                            }
                            onProgress(0.78 + (idx.toDouble() / max(1, totalF)) * 0.18, "restoring_faces")
                            val ok = restoreSingleFaceWithGpen(work, faces[idx], session)
                            if (ok) facesRestored++
                        }
                    }
                }

                onProgress(0.97, "saving")
                val outFile = File(outPath)
                outFile.parentFile?.mkdirs()
                FileOutputStream(outFile).use { fos ->
                    work.compress(Bitmap.CompressFormat.PNG, 100, fos)
                }
                work.recycle()
                workBmp = null
                try { tempUpscaleFile?.delete() } catch (_: Exception) {}

                onProgress(1.0, "done")
                onSuccess(
                    mapOf(
                        "outPath" to outPath,
                        "srcWidth" to origSize.first,
                        "srcHeight" to origSize.second,
                        "outWidth" to w,
                        "outHeight" to h,
                        "facesRestored" to facesRestored,
                        "engine" to if (facesRestored > 0) "print_gpen_ai" else "print_studio"
                    )
                )
            } catch (e: Exception) {
                try { workBmp?.recycle() } catch (_: Exception) {}
                try { tempUpscaleFile?.delete() } catch (_: Exception) {}
                onError(e.message ?: "Photo restoration failed")
            }
        }.start()
    }

    /**
     * Studio Print Restoration Pass (specifically tuned for photographed printed paper photos!):
     * 1. Gentle paper-grain / moiré bilateral denoise
     * 2. Per-channel White-Point & Black-Point studio calibration (removes yellow/gray paper tint!)
     * 3. Shadow-lift & studio midtone brightness + rich vibrant color revival
     * 4. Crisp unsharp-mask detail pop
     */
    private fun restorePrintedPhotoColorsInPlace(pixels: IntArray, w: Int, h: Int) {
        val total = w * h
        if (total < 64) return

        // 1. Light edge-preserving denoise to remove paper sheen / printing halftone grain
        val copy = pixels.clone()
        for (y in 1 until h - 1) {
            val row = y * w
            for (x in 1 until w - 1) {
                val idx = row + x
                val c = copy[idx]
                val ca = (c ushr 24) and 0xFF
                if (ca < 20) continue
                val cr = (c shr 16) and 0xFF
                val cg = (c shr 8) and 0xFF
                val cb = c and 0xFF
                var sr = cr * 4; var sg = cg * 4; var sb = cb * 4; var sw = 4
                for (dy in -1..1) {
                    val nrw = (y + dy) * w
                    for (dx in -1..1) {
                        if (dx == 0 && dy == 0) continue
                        val np = copy[nrw + x + dx]
                        val nr = (np shr 16) and 0xFF
                        val ng = (np shr 8) and 0xFF
                        val nb = np and 0xFF
                        val diff = abs(nr - cr) + abs(ng - cg) + abs(nb - cb)
                        if (diff < 72) {
                            val wt = if (diff < 28) 2 else 1
                            sr += nr * wt; sg += ng * wt; sb += nb * wt; sw += wt
                        }
                    }
                }
                val r = (cr + (sr / sw - cr) * 0.42f).roundToInt().coerceIn(0, 255)
                val g = (cg + (sg / sw - cg) * 0.42f).roundToInt().coerceIn(0, 255)
                val b = (cb + (sb / sw - cb) * 0.42f).roundToInt().coerceIn(0, 255)
                pixels[idx] = (ca shl 24) or (r shl 16) or (g shl 8) or b
            }
        }

        // 2. Per-channel percentile auto white-balance + crisp black/white stretch (fixes dull paper photos!)
        val histR = IntArray(256); val histG = IntArray(256); val histB = IntArray(256)
        val step = max(1, total / 75000)
        var nSample = 0
        var i = 0
        while (i < total) {
            val p = pixels[i]
            if (((p ushr 24) and 0xFF) > 30) {
                histR[(p shr 16) and 0xFF]++
                histG[(p shr 8) and 0xFF]++
                histB[p and 0xFF]++
                nSample++
            }
            i += step
        }

        fun pct(hist: IntArray, frac: Double): Int {
            val target = (nSample * frac).toInt()
            var acc = 0
            for (v in 0..255) {
                acc += hist[v]
                if (acc >= target) return v
            }
            return 255
        }

        if (nSample > 64) {
            // Blended per-channel + global limits so color cast clears without breaking colorful scenes
            val rLo = pct(histR, 0.015).coerceIn(0, 62)
            val gLo = pct(histG, 0.015).coerceIn(0, 62)
            val bLo = pct(histB, 0.015).coerceIn(0, 62)
            val avgLo = (rLo + gLo + bLo) / 3
            val effRLo = ((rLo * 0.65f + avgLo * 0.35f)).roundToInt()
            val effGLo = ((gLo * 0.65f + avgLo * 0.35f)).roundToInt()
            val effBLo = ((bLo * 0.65f + avgLo * 0.35f)).roundToInt()

            val rHi = pct(histR, 0.985).coerceIn(175, 255)
            val gHi = pct(histG, 0.985).coerceIn(175, 255)
            val bHi = pct(histB, 0.985).coerceIn(175, 255)
            val avgHi = (rHi + gHi + bHi) / 3
            val effRHi = ((rHi * 0.72f + avgHi * 0.28f)).roundToInt()
            val effGHi = ((gHi * 0.72f + avgHi * 0.28f)).roundToInt()
            val effBHi = ((bHi * 0.72f + avgHi * 0.28f)).roundToInt()

            fun buildLut(lo: Int, hi: Int): IntArray {
                val lut = IntArray(256)
                val span = max(80, hi - lo).toFloat()
                for (v in 0..255) {
                    val norm = ((v - lo) / span).coerceIn(0f, 1f)
                    // Gentle shadow-lift + crisp studio S-curve (matches bright studio portrait look!)
                    val lifted = Math.pow(norm.toDouble(), 0.90).toFloat()
                    val sCurve = lifted * lifted * (3f - 2f * lifted)
                    val out = (lifted * 0.70f + sCurve * 0.30f) * 255f
                    lut[v] = (v * 0.14f + out * 0.86f).roundToInt().coerceIn(0, 255)
                }
                return lut
            }

            val lutR = buildLut(effRLo, effRHi)
            val lutG = buildLut(effGLo, effGHi)
            val lutB = buildLut(effBLo, effBHi)

            for (idx in 0 until total) {
                val p = pixels[idx]
                val a = (p ushr 24) and 0xFF
                if (a == 0) continue
                var r = lutR[(p shr 16) and 0xFF]
                var g = lutG[(p shr 8) and 0xFF]
                var b = lutB[p and 0xFF]

                // Studio skin-safe vibrance revival (rich blues/yellows/pinks without orange skin!)
                val mx = max(r, max(g, b))
                val mn = min(r, min(g, b))
                val sat = if (mx > 0) (mx - mn).toFloat() / mx.toFloat() else 0f
                val avg = (r + g + b) / 3f
                val isSkin = r > g && g > b && (r - b) in 18..95 && r > 110
                val boost = (if (isSkin) 0.14f else 0.36f) * (1f - sat * 0.75f)
                val f = 1f + boost
                r = (avg + (r - avg) * f).roundToInt().coerceIn(0, 255)
                g = (avg + (g - avg) * f).roundToInt().coerceIn(0, 255)
                b = (avg + (b - avg) * f).roundToInt().coerceIn(0, 255)

                pixels[idx] = (a shl 24) or (r shl 16) or (g shl 8) or b
            }
        }

        // 3. Crisp Unsharp Mask clarity pop (radius 2px, halo-clamped)
        val blurred = boxBlurRgb(pixels, w, h, 2)
        for (idx in 0 until total) {
            val p = pixels[idx]
            val a = (p ushr 24) and 0xFF
            if (a == 0) continue
            val bp = blurred[idx]
            val r = (p shr 16) and 0xFF
            val g = (p shr 8) and 0xFF
            val b = p and 0xFF
            val dr = ((r - ((bp shr 16) and 0xFF)) * 0.58f).roundToInt().coerceIn(-34, 34)
            val dg = ((g - ((bp shr 8) and 0xFF)) * 0.58f).roundToInt().coerceIn(-34, 34)
            val db = ((b - (bp and 0xFF)) * 0.58f).roundToInt().coerceIn(-34, 34)
            pixels[idx] = (a shl 24) or
                ((r + dr).coerceIn(0, 255) shl 16) or
                ((g + dg).coerceIn(0, 255) shl 8) or
                (b + db).coerceIn(0, 255)
        }
    }

    private fun detectFacesBlocking(bitmap: Bitmap): List<Face> {
        val options = FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
            .setMinFaceSize(0.06f)
            .build()
        val detector = FaceDetection.getClient(options)
        val latch = CountDownLatch(1)
        var detected: List<Face> = emptyList()
        detector.process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { list ->
                detected = list
                latch.countDown()
            }
            .addOnFailureListener {
                latch.countDown()
            }
        latch.await(15, TimeUnit.SECONDS)
        try { detector.close() } catch (_: Exception) {}
        return detected
    }

    /**
     * Aligns a detected face to GPEN-BFR-256's canonical 256x256 ArcFace frame,
     * runs ONNX neural face restoration, and smoothly feather-blends the crisp restored
     * face back onto [canvasBmp] with zero boundary seam!
     */
    private fun restoreSingleFaceWithGpen(
        canvasBmp: Bitmap,
        face: Face,
        session: OrtSession
    ): Boolean {
        val box = face.boundingBox
        if (box.width() < 24 || box.height() < 24) return false

        val leftEye = face.getLandmark(FaceLandmark.LEFT_EYE)?.position
        val rightEye = face.getLandmark(FaceLandmark.RIGHT_EYE)?.position
        val nose = face.getLandmark(FaceLandmark.NOSE_BASE)?.position
        val mouthL = face.getLandmark(FaceLandmark.MOUTH_LEFT)?.position
        val mouthR = face.getLandmark(FaceLandmark.MOUTH_RIGHT)?.position

        // Compute 2D similarity matrix: canvas -> 256x256 canonical ArcFace space
        val srcPts = mutableListOf<Pair<Float, Float>>()
        val dstPts = mutableListOf<Pair<Float, Float>>()

        // Note: ML Kit LEFT_EYE is subject's left eye (appears on image RIGHT when facing camera!).
        // Sort detected eyes by X so image-left eye always maps to ARCFACE_256_PTS[0]!
        if (leftEye != null && rightEye != null) {
            val imgLeftEye = if (leftEye.x <= rightEye.x) leftEye else rightEye
            val imgRightEye = if (leftEye.x <= rightEye.x) rightEye else leftEye
            srcPts.add(Pair(imgLeftEye.x, imgLeftEye.y)); dstPts.add(ARCFACE_256_PTS[0])
            srcPts.add(Pair(imgRightEye.x, imgRightEye.y)); dstPts.add(ARCFACE_256_PTS[1])
        }
        if (nose != null) {
            srcPts.add(Pair(nose.x, nose.y)); dstPts.add(ARCFACE_256_PTS[2])
        }
        if (mouthL != null && mouthR != null) {
            val imgLeftM = if (mouthL.x <= mouthR.x) mouthL else mouthR
            val imgRightM = if (mouthL.x <= mouthR.x) mouthR else mouthL
            srcPts.add(Pair(imgLeftM.x, imgLeftM.y)); dstPts.add(ARCFACE_256_PTS[3])
            srcPts.add(Pair(imgRightM.x, imgRightM.y)); dstPts.add(ARCFACE_256_PTS[4])
        }

        val fwdMatrix = if (srcPts.size >= 3) {
            estimateSimilarityMatrix(srcPts, dstPts)
        } else {
            // Fallback box alignment centered on bounding box
            val cx = box.exactCenterX()
            val cy = box.exactCenterY()
            val side = max(box.width(), box.height()) * 1.65f
            val sc = GPEN_SIZE / max(1f, side)
            Matrix().apply {
                postTranslate(-cx, -cy)
                postScale(sc, sc)
                postTranslate(GPEN_SIZE / 2f, GPEN_SIZE / 2f)
            }
        } ?: return false

        val invMatrix = Matrix()
        if (!fwdMatrix.invert(invMatrix)) return false

        // 1. Warp face from canvas -> 256x256 aligned crop
        val faceCrop = Bitmap.createBitmap(GPEN_SIZE, GPEN_SIZE, Bitmap.Config.ARGB_8888)
        Canvas(faceCrop).drawBitmap(
            canvasBmp,
            fwdMatrix,
            Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        )

        val stride = GPEN_SIZE * GPEN_SIZE
        val stride2 = stride * 2
        val cropPx = IntArray(stride)
        faceCrop.getPixels(cropPx, 0, GPEN_SIZE, 0, 0, GPEN_SIZE, GPEN_SIZE)
        faceCrop.recycle()

        // 2. Exact GPEN-BFR-256 normalization: RGB in [-1.0, +1.0] BCHW Float32
        val inputData = FloatArray(3 * stride)
        val scaleToNeg1Pos1 = 2f / 255f
        for (i in 0 until stride) {
            val p = cropPx[i]
            inputData[i] = ((p shr 16) and 0xFF) * scaleToNeg1Pos1 - 1f
            inputData[i + stride] = ((p shr 8) and 0xFF) * scaleToNeg1Pos1 - 1f
            inputData[i + stride2] = (p and 0xFF) * scaleToNeg1Pos1 - 1f
        }

        val env = OrtEnvironment.getEnvironment()
        val inputName = session.inputNames.iterator().next()
        val outputName = session.outputNames.iterator().next()
        val shape = longArrayOf(1L, 3L, GPEN_SIZE.toLong(), GPEN_SIZE.toLong())
        val outFloats = FloatArray(3 * stride)

        OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape).use { inTensor ->
            session.run(mapOf(inputName to inTensor), setOf(outputName)).use { results ->
                val outTensor = results.get(0) as OnnxTensor
                val fb = outTensor.floatBuffer
                fb.rewind()
                fb.get(outFloats, 0, min(outFloats.size, fb.remaining()))
            }
        }

        // 3. Denormalize [-1..+1] -> [0..255] AND attach smooth elliptical feathered alpha mask!
        //    Feathered oval mask guarantees ZERO rectangular edge seam on forehead/hijab/cheeks!
        val restoredPx = IntArray(stride)
        val half = GPEN_SIZE * 0.5f
        for (y in 0 until GPEN_SIZE) {
            val dy = (y - half * 1.02f) / (half * 0.86f)
            val row = y * GPEN_SIZE
            for (x in 0 until GPEN_SIZE) {
                val dx = (x - half) / (half * 0.80f)
                val dist = sqrt(dx * dx + dy * dy)
                val maskF = when {
                    dist <= 0.68f -> 1f
                    dist >= 1.0f -> 0f
                    else -> {
                        val t = (1f - dist) / 0.32f
                        t * t * (3f - 2f * t)
                    }
                }
                val idx = row + x
                val r = (((outFloats[idx].coerceIn(-1f, 1f) + 1f) * 127.5f) + 0.5f).toInt().coerceIn(0, 255)
                val g = (((outFloats[idx + stride].coerceIn(-1f, 1f) + 1f) * 127.5f) + 0.5f).toInt().coerceIn(0, 255)
                val b = (((outFloats[idx + stride2].coerceIn(-1f, 1f) + 1f) * 127.5f) + 0.5f).toInt().coerceIn(0, 255)
                val a = (maskF * 238f).roundToInt().coerceIn(0, 255) // 93% max face blend keeps 100% natural identity!
                restoredPx[idx] = (a shl 24) or (r shl 16) or (g shl 8) or b
            }
        }

        val restoredFaceBmp = Bitmap.createBitmap(GPEN_SIZE, GPEN_SIZE, Bitmap.Config.ARGB_8888)
        restoredFaceBmp.setPixels(restoredPx, 0, GPEN_SIZE, 0, 0, GPEN_SIZE, GPEN_SIZE)

        // 4. Inverse-warp restored HD face smoothly back onto canvasBmp
        Canvas(canvasBmp).drawBitmap(
            restoredFaceBmp,
            invMatrix,
            Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        )
        restoredFaceBmp.recycle()
        return true
    }

    /**
     * Closed-form 2D Similarity Transform (scale + rotation + translation) via least-squares
     * mapping source facial landmarks -> canonical 256x256 ArcFace coordinates.
     */
    private fun estimateSimilarityMatrix(
        src: List<Pair<Float, Float>>,
        dst: List<Pair<Float, Float>>
    ): Matrix? {
        val n = src.size
        if (n < 2) return null
        var smx = 0.0; var smy = 0.0; var dmx = 0.0; var dmy = 0.0
        for (i in 0 until n) {
            smx += src[i].first; smy += src[i].second
            dmx += dst[i].first; dmy += dst[i].second
        }
        smx /= n; smy /= n; dmx /= n; dmy /= n

        var numA = 0.0; var numB = 0.0; var den = 0.0
        for (i in 0 until n) {
            val sx = src[i].first - smx
            val sy = src[i].second - smy
            val dx = dst[i].first - dmx
            val dy = dst[i].second - dmy
            numA += sx * dx + sy * dy
            numB += sx * dy - sy * dx
            den += sx * sx + sy * sy
        }
        if (den < 1e-6) return null
        val a = (numA / den).toFloat()
        val b = (numB / den).toFloat()
        val tx = (dmx - (a * smx - b * smy)).toFloat()
        val ty = (dmy - (b * smx + a * smy)).toFloat()

        // Sanity check scale/rotation
        val scale = hypot(a.toDouble(), b.toDouble())
        val angle = abs(atan2(b.toDouble(), a.toDouble()))
        if (scale < 0.05 || scale > 20.0 || angle > Math.PI * 0.6) return null

        val m = Matrix()
        m.setValues(
            floatArrayOf(
                a, -b, tx,
                b, a, ty,
                0f, 0f, 1f
            )
        )
        return m
    }

    private fun boxBlurRgb(pixels: IntArray, w: Int, h: Int, radius: Int): IntArray {
        val temp = IntArray(w * h)
        val out = IntArray(w * h)
        val win = radius * 2 + 1
        for (y in 0 until h) {
            val row = y * w
            var sr = 0; var sg = 0; var sb = 0
            for (k in -radius..radius) {
                val p = pixels[row + k.coerceIn(0, w - 1)]
                sr += (p shr 16) and 0xFF; sg += (p shr 8) and 0xFF; sb += p and 0xFF
            }
            for (x in 0 until w) {
                temp[row + x] = ((sr / win) shl 16) or ((sg / win) shl 8) or (sb / win)
                val rem = pixels[row + (x - radius).coerceIn(0, w - 1)]
                val add = pixels[row + (x + radius + 1).coerceIn(0, w - 1)]
                sr += ((add shr 16) and 0xFF) - ((rem shr 16) and 0xFF)
                sg += ((add shr 8) and 0xFF) - ((rem shr 8) and 0xFF)
                sb += (add and 0xFF) - (rem and 0xFF)
            }
        }
        for (x in 0 until w) {
            var sr = 0; var sg = 0; var sb = 0
            for (k in -radius..radius) {
                val p = temp[k.coerceIn(0, h - 1) * w + x]
                sr += (p shr 16) and 0xFF; sg += (p shr 8) and 0xFF; sb += p and 0xFF
            }
            for (y in 0 until h) {
                out[y * w + x] = ((sr / win) shl 16) or ((sg / win) shl 8) or (sb / win)
                val rem = temp[(y - radius).coerceIn(0, h - 1) * w + x]
                val add = temp[(y + radius + 1).coerceIn(0, h - 1) * w + x]
                sr += ((add shr 16) and 0xFF) - ((rem shr 16) and 0xFF)
                sg += ((add shr 8) and 0xFF) - ((rem shr 8) and 0xFF)
                sb += (add and 0xFF) - (rem and 0xFF)
            }
        }
        return out
    }

    private fun readUprightSize(path: String): Pair<Int, Int> {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val orientation = try {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        return if (orientation == ExifInterface.ORIENTATION_ROTATE_90 ||
            orientation == ExifInterface.ORIENTATION_ROTATE_270
        ) {
            Pair(bounds.outHeight, bounds.outWidth)
        } else {
            Pair(bounds.outWidth, bounds.outHeight)
        }
    }

    private fun decodeUprightBitmap(path: String, maxDim: Int): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= maxDim ||
            bounds.outHeight / (sample * 2) >= maxDim
        ) {
            sample *= 2
        }
        val raw = BitmapFactory.decodeFile(
            path,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
        ) ?: throw IllegalStateException("Could not decode image: $path")

        val orientation = try {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.postScale(1f, -1f)
        }
        val rotated = if (!m.isIdentity) {
            val r = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true)
            if (r != raw) raw.recycle()
            r
        } else {
            raw
        }
        val longest = max(rotated.width, rotated.height)
        if (longest > maxDim) {
            val ratio = maxDim.toFloat() / longest.toFloat()
            val scaled = Bitmap.createScaledBitmap(
                rotated,
                max(1, (rotated.width * ratio).toInt()),
                max(1, (rotated.height * ratio).toInt()),
                true
            )
            if (scaled != rotated) rotated.recycle()
            return scaled
        }
        return rotated
    }
}
