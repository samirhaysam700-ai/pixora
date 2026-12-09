package com.pixora.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.interfaces.ExifInterface
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import java.io.File
import java.io.FileOutputStream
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
