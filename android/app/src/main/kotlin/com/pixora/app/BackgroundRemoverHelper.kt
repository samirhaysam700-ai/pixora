package com.pixora.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import java.io.File
import java.io.FileOutputStream
import java.nio.FloatBuffer
import kotlin.math.max
import kotlin.math.min

/**
 * On-device AI Background Removal Engine for warda editor:
 * - Primary: Google ML Kit Subject Segmentation (segments ANY subject: people, products, pets, objects)
 * - Fallback & Portrait Mode: Bundled Offline Google ML Kit Selfie Segmentation (works 100% offline!)
 * - Returns an upright normalized source PNG + crisp anti-aliased grayscale alpha mask PNG!
 */
object BackgroundRemoverHelper {

    data class SegmentOutcome(
        val width: Int,
        val height: Int,
        val maskBytes: ByteArray,
        val engineUsed: String
    )

    private const val ISNET_RES = 1024
    private val onnxLock = Any()
    @Volatile
    private var cachedOrtSession: OrtSession? = null
    @Volatile
    private var cachedModelPath: String? = null

    private fun getOrCreateIsnetSession(modelPath: String): OrtSession {
        synchronized(onnxLock) {
            val existing = cachedOrtSession
            if (existing != null && cachedModelPath == modelPath) {
                return existing
            }
            try {
                existing?.close()
            } catch (_: Exception) {}
            cachedOrtSession = null
            cachedModelPath = null

            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 6)
                setIntraOpNumThreads(cores)
                setInterOpNumThreads(1)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelPath, opts)
            cachedOrtSession = session
            cachedModelPath = modelPath
            return session
        }
    }

    /**
     * Studio-Grade 1024x1024 ONNX Background Removal running natively on ARM64 Android!
     * Supports BOTH:
     * - `rmbg14` (BRIA RMBG-1.4 quantized 44 MB — sharpest hair, products & complex scenes):
     *     Input:  (pixel / 255.0) - 0.5, Output: min-max normalized [0, 1] alpha matte
     * - `isnet`  (imgly ISNet-quint8 44 MB — crisp general subject cutout):
     *     Input:  (pixel - 128.0) / 256.0, Output: [0, 1] alpha matte
     * Resamples smoothly back to photo dimensions preserving fine hair/fur/product edges!
     */
    fun segmentWithOnnxIsnet(
        imagePath: String,
        modelPath: String,
        maxDim: Int,
        engineTag: String = "isnet",
        onSuccess: (SegmentOutcome) -> Unit,
        onError: (String) -> Unit
    ) {
        Thread {
            var bitmap: Bitmap? = null
            try {
                val modelFile = File(modelPath)
                if (!modelFile.exists() || modelFile.length() < 10 * 1024 * 1024) {
                    onError("ONNX model file missing or incomplete")
                    return@Thread
                }

                val isRmbg = engineTag == "rmbg14"
                bitmap = decodeUprightBitmap(imagePath, maxDim)
                val srcW = bitmap.width
                val srcH = bitmap.height

                val resized = Bitmap.createScaledBitmap(bitmap, ISNET_RES, ISNET_RES, true)
                val stride = ISNET_RES * ISNET_RES
                val pixels = IntArray(stride)
                resized.getPixels(pixels, 0, ISNET_RES, 0, 0, ISNET_RES, ISNET_RES)
                if (resized != bitmap) resized.recycle()

                // Exact model-specific BCHW normalization (blending any existing transparent pixels
                // over neutral gray instead of black so re-running AI on an already-cutout PNG works cleanly!)
                val inputData = FloatArray(3 * stride)
                val stride2 = stride * 2
                if (isRmbg) {
                    val inv255 = 1f / 255f
                    for (i in 0 until stride) {
                        val px = pixels[i]
                        val a = (px ushr 24) and 0xFF
                        val af = a * inv255
                        val invA = 1f - af
                        val r = ((px shr 16) and 0xFF) * af + 128f * invA
                        val g = ((px shr 8) and 0xFF) * af + 128f * invA
                        val b = (px and 0xFF) * af + 128f * invA
                        inputData[i] = r * inv255 - 0.5f
                        inputData[i + stride] = g * inv255 - 0.5f
                        inputData[i + stride2] = b * inv255 - 0.5f
                    }
                } else {
                    val inv255 = 1f / 255f
                    val invStd = 1f / 256f
                    for (i in 0 until stride) {
                        val px = pixels[i]
                        val a = (px ushr 24) and 0xFF
                        val af = a * inv255
                        val invA = 1f - af
                        val r = ((px shr 16) and 0xFF) * af + 128f * invA
                        val g = ((px shr 8) and 0xFF) * af + 128f * invA
                        val b = (px and 0xFF) * af + 128f * invA
                        inputData[i] = (r - 128f) * invStd
                        inputData[i + stride] = (g - 128f) * invStd
                        inputData[i + stride2] = (b - 128f) * invStd
                    }
                }

                val session = getOrCreateIsnetSession(modelPath)
                val env = OrtEnvironment.getEnvironment()
                val inputName = session.inputNames.iterator().next()
                val outputName = session.outputNames.iterator().next()
                val shape = longArrayOf(1L, 3L, ISNET_RES.toLong(), ISNET_RES.toLong())

                val outFloats = FloatArray(stride)
                OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape).use { inputTensor ->
                    session.run(mapOf(inputName to inputTensor), setOf(outputName)).use { results ->
                        val outTensor = results.get(0) as OnnxTensor
                        val buf = outTensor.floatBuffer
                        buf.rewind()
                        buf.get(outFloats, 0, min(stride, buf.remaining()))
                    }
                }

                // Official BRIA RMBG-1.4 min-max matte normalization (handles logits or narrow ranges cleanly)
                if (isRmbg) {
                    var minV = Float.POSITIVE_INFINITY
                    var maxV = Float.NEGATIVE_INFINITY
                    for (i in 0 until stride) {
                        val v = outFloats[i]
                        if (v < minV) minV = v
                        if (v > maxV) maxV = v
                    }
                    val span = maxV - minV
                    if (span > 1e-5f) {
                        val invSpan = 1f / span
                        for (i in 0 until stride) {
                            outFloats[i] = ((outFloats[i] - minV) * invSpan).coerceIn(0f, 1f)
                        }
                    }
                }

                // Smooth bilinear resample from 1024x1024 -> (srcW, srcH) preserving true hair/edge alpha!
                val outMask = ByteArray(srcW * srcH)
                val scaleX = ISNET_RES.toFloat() / max(1, srcW).toFloat()
                val scaleY = ISNET_RES.toFloat() / max(1, srcH).toFloat()

                for (y in 0 until srcH) {
                    val fy = ((y + 0.5f) * scaleY - 0.5f).coerceIn(0f, (ISNET_RES - 1).toFloat())
                    val y0 = fy.toInt()
                    val y1 = min(ISNET_RES - 1, y0 + 1)
                    val dy = fy - y0
                    val row0 = y0 * ISNET_RES
                    val row1 = y1 * ISNET_RES
                    val outRow = y * srcW

                    for (x in 0 until srcW) {
                        val fx = ((x + 0.5f) * scaleX - 0.5f).coerceIn(0f, (ISNET_RES - 1).toFloat())
                        val x0 = fx.toInt()
                        val x1 = min(ISNET_RES - 1, x0 + 1)
                        val dx = fx - x0

                        val c00 = outFloats[row0 + x0]
                        val c10 = outFloats[row0 + x1]
                        val c01 = outFloats[row1 + x0]
                        val c11 = outFloats[row1 + x1]

                        val top = c00 + (c10 - c00) * dx
                        val bot = c01 + (c11 - c01) * dx
                        val v = (top + (bot - top) * dy).coerceIn(0f, 1f)
                        var a = (v * 255f + 0.5f).toInt().coerceIn(0, 255)
                        // Gentle noise-floor cleanup while preserving soft anti-aliased hair & glass edges
                        if (a < 8) a = 0 else if (a > 248) a = 255
                        outMask[outRow + x] = a.toByte()
                    }
                }

                bitmap.recycle()
                bitmap = null
                onSuccess(
                    SegmentOutcome(
                        width = srcW,
                        height = srcH,
                        maskBytes = outMask,
                        engineUsed = engineTag
                    )
                )
            } catch (e: Exception) {
                try {
                    bitmap?.recycle()
                } catch (_: Exception) {}
                onError(e.message ?: "ONNX segmentation failed")
            }
        }.start()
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
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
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
        }

        val rotated = if (!matrix.isIdentity) {
            val r = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
            if (r != raw) raw.recycle()
            r
        } else {
            raw
        }

        val longest = max(rotated.width, rotated.height)
        if (longest > maxDim) {
            val ratio = maxDim.toFloat() / longest.toFloat()
            val nw = max(1, (rotated.width * ratio).toInt())
            val nh = max(1, (rotated.height * ratio).toInt())
            val scaled = Bitmap.createScaledBitmap(rotated, nw, nh, true)
            if (scaled != rotated) rotated.recycle()
            return scaled
        }
        return rotated
    }

    private fun smoothstep(edge0: Float, edge1: Float, x: Float): Float {
        val t = ((x - edge0) / (edge1 - edge0)).coerceIn(0f, 1f)
        return t * t * (3f - 2f * t)
    }

    /**
     * Runs on-device ML segmentation and returns:
     *   - width, height
     *   - maskBytes (width * height bytes, 0 = background, 255 = foreground)
     *   - engineUsed ("subject" or "person")
     */
    fun segmentImage(
        context: Context,
        imagePath: String,
        mode: String,
        maxDim: Int,
        onSuccess: (SegmentOutcome) -> Unit,
        onError: (String) -> Unit
    ) {
        val bitmap = try {
            decodeUprightBitmap(imagePath, maxDim)
        } catch (e: Exception) {
            onError(e.message ?: "Failed to decode image")
            return
        }

        if (mode == "person") {
            runSelfieSegmentation(bitmap, onSuccess, onError)
        } else {
            runSubjectSegmentationWithFallback(bitmap, onSuccess, onError)
        }
    }

    private fun runSubjectSegmentationWithFallback(
        bitmap: Bitmap,
        onSuccess: (SegmentOutcome) -> Unit,
        onError: (String) -> Unit
    ) {
        try {
            val options = SubjectSegmenterOptions.Builder()
                .enableForegroundConfidenceMask()
                .build()
            val segmenter = SubjectSegmentation.getClient(options)
            val inputImage = InputImage.fromBitmap(bitmap, 0)

            segmenter.process(inputImage)
                .addOnSuccessListener { result ->
                    val conf = result.foregroundConfidenceMask
                    val w = bitmap.width
                    val h = bitmap.height
                    if (conf == null) {
                        // Fallback cleanly to bundled offline selfie segmentation
                        runSelfieSegmentation(bitmap, onSuccess, onError)
                        return@addOnSuccessListener
                    }
                    conf.rewind()
                    val mask = ByteArray(w * h)
                    var fgCount = 0
                    for (i in 0 until (w * h)) {
                        val c = if (conf.hasRemaining()) conf.get() else 0f
                        val alpha = (smoothstep(0.24f, 0.76f, c) * 255f).toInt().coerceIn(0, 255)
                        mask[i] = alpha.toByte()
                        if (alpha > 128) fgCount++
                    }
                    bitmap.recycle()
                    // If subject mask is practically empty, still return it cleanly
                    onSuccess(
                        SegmentOutcome(
                            width = w,
                            height = h,
                            maskBytes = mask,
                            engineUsed = if (fgCount > 0) "subject" else "subject_empty"
                        )
                    )
                }
                .addOnFailureListener {
                    // Play Services subject model not downloaded or offline -> seamless offline fallback!
                    runSelfieSegmentation(bitmap, onSuccess, onError)
                }
        } catch (_: Exception) {
            runSelfieSegmentation(bitmap, onSuccess, onError)
        }
    }

    private fun runSelfieSegmentation(
        bitmap: Bitmap,
        onSuccess: (SegmentOutcome) -> Unit,
        onError: (String) -> Unit
    ) {
        try {
            val options = SelfieSegmenterOptions.Builder()
                .setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE)
                .build()
            val segmenter = Segmentation.getClient(options)
            val inputImage = InputImage.fromBitmap(bitmap, 0)

            segmenter.process(inputImage)
                .addOnSuccessListener { segMask ->
                    val mw = segMask.width
                    val mh = segMask.height
                    val buf = segMask.buffer
                    buf.rewind()
                    val rawConf = FloatArray(mw * mh)
                    for (i in 0 until (mw * mh)) {
                        rawConf[i] = buf.float
                    }

                    val w = bitmap.width
                    val h = bitmap.height
                    val outMask = ByteArray(w * h)

                    // Bilinear upsampling from ML mask resolution to crisp photo resolution
                    val scaleX = mw.toFloat() / max(1, w).toFloat()
                    val scaleY = mh.toFloat() / max(1, h).toFloat()
                    for (y in 0 until h) {
                        val fy = ((y + 0.5f) * scaleY - 0.5f).coerceIn(0f, (mh - 1).toFloat())
                        val y0 = fy.toInt()
                        val y1 = min(mh - 1, y0 + 1)
                        val dy = fy - y0
                        val row0 = y0 * mw
                        val row1 = y1 * mw
                        val outRow = y * w

                        for (x in 0 until w) {
                            val fx = ((x + 0.5f) * scaleX - 0.5f).coerceIn(0f, (mw - 1).toFloat())
                            val x0 = fx.toInt()
                            val x1 = min(mw - 1, x0 + 1)
                            val dx = fx - x0

                            val c00 = rawConf[row0 + x0]
                            val c10 = rawConf[row0 + x1]
                            val c01 = rawConf[row1 + x0]
                            val c11 = rawConf[row1 + x1]

                            val top = c00 + (c10 - c00) * dx
                            val bot = c01 + (c11 - c01) * dx
                            val c = top + (bot - top) * dy

                            val alpha = (smoothstep(0.28f, 0.78f, c) * 255f)
                                .toInt()
                                .coerceIn(0, 255)
                            outMask[outRow + x] = alpha.toByte()
                        }
                    }

                    bitmap.recycle()
                    onSuccess(
                        SegmentOutcome(
                            width = w,
                            height = h,
                            maskBytes = outMask,
                            engineUsed = "person"
                        )
                    )
                }
                .addOnFailureListener { e ->
                    bitmap.recycle()
                    onError(e.message ?: "Segmentation failed")
                }
        } catch (e: Exception) {
            bitmap.recycle()
            onError(e.message ?: "Segmentation error")
        }
    }

    /**
     * Writes an upright normalized RGBA PNG copy so Flutter & native masks share exact pixel geometry.
     */
    fun normalizeImageToPng(imagePath: String, maxDim: Int, outPath: String): Pair<Int, Int> {
        val bmp = decodeUprightBitmap(imagePath, maxDim)
        val w = bmp.width
        val h = bmp.height
        val outFile = File(outPath)
        outFile.parentFile?.mkdirs()
        FileOutputStream(outFile).use { fos ->
            bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
        }
        bmp.recycle()
        return Pair(w, h)
    }
}
