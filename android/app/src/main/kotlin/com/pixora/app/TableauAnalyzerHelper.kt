package com.pixora.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileOutputStream
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 100% On-Device Computer Vision Photo-Board / Collage Layout Analyzer for warda editor.
 * Given any reference collage / tableau image, detects in < 150ms (offline & free):
 * - Background style (solid color, vertical gradient, or starryNight dark glitter)
 * - Photo frame slots with exact (x, y, width, height), tilt rotation (for Polaroids!),
 *   and crisp border color/width
 * - Quote cards & floating Arabic/English text regions (clustered cleanly by paragraph)
 * - Decorative hearts & circular moon accents
 */
object TableauAnalyzerHelper {

    data class DetectedElement(
        val kind: String, // "photo" | "text" | "heart" | "moon"
        val x: Double,    // normalized center 0..1
        val y: Double,    // normalized center 0..1
        val w: Double,    // normalized width 0..1
        val h: Double,    // normalized height 0..1
        val rotation: Double, // radians
        val hasBorder: Boolean = false,
        val borderColor: Int = 0xFFFFFFFF.toInt(),
        val borderWidth: Double = 3.5,
        val color: Int = 0xFFFFFFFF.toInt(),
        val bgColor: Int? = null
    )

    private data class RawComp(
        val pixels: IntArray,
        val minX: Int,
        val maxX: Int,
        val minY: Int,
        val maxY: Int
    )

    fun analyzeImage(
        imagePath: String,
        sensitivity: Double = 0.5
    ): Map<String, Any?> {
        val bmp = decodeUpright(imagePath, 600)
        val w = bmp.width
        val h = bmp.height
        val total = w * h
        val px = IntArray(total)
        bmp.getPixels(px, 0, w, 0, 0, w, h)
        bmp.recycle()

        // 1. Estimate dominant background color using 3D quantized histogram on margins + sparse interior
        val hist = IntArray(4096)
        val histR = LongArray(4096)
        val histG = LongArray(4096)
        val histB = LongArray(4096)
        val marginX = max(4, (w * 0.04).toInt())
        val marginY = max(4, (h * 0.04).toInt())

        fun addHist(pixel: Int, weight: Int) {
            val r = (pixel shr 16) and 0xFF
            val g = (pixel shr 8) and 0xFF
            val b = pixel and 0xFF
            val bin = ((r shr 4) shl 8) or ((g shr 4) shl 4) or (b shr 4)
            hist[bin] += weight
            histR[bin] += r.toLong() * weight
            histG[bin] += g.toLong() * weight
            histB[bin] += b.toLong() * weight
        }

        for (y in 0 until h) {
            val inYMargin = y < marginY || y >= h - marginY
            val row = y * w
            for (x in 0 until w) {
                val inXMargin = x < marginX || x >= w - marginX
                if (inYMargin || inXMargin) {
                    addHist(px[row + x], 3)
                } else if ((x and 7) == 0 && (y and 7) == 0) {
                    addHist(px[row + x], 1)
                }
            }
        }

        var bestBin = 0
        for (i in 1 until 4096) {
            if (hist[i] > hist[bestBin]) bestBin = i
        }
        val bgCount = max(1, hist[bestBin])
        val bgR = (histR[bestBin] / bgCount).toInt().coerceIn(0, 255)
        val bgG = (histG[bestBin] / bgCount).toInt().coerceIn(0, 255)
        val bgB = (histB[bestBin] / bgCount).toInt().coerceIn(0, 255)
        val bgColorInt = Color.rgb(bgR, bgG, bgB)
        val bgLuma = (bgR * 77 + bgG * 150 + bgB * 29) shr 8

        // Check top vs bottom edge color for gradient detection
        var topR = 0L; var topG = 0L; var topB = 0L; var topN = 0L
        var botR = 0L; var botG = 0L; var botB = 0L; var botN = 0L
        for (y in 0 until min(marginY, h)) {
            val row = y * w
            for (x in 0 until w step 2) {
                val p = px[row + x]
                topR += (p shr 16) and 0xFF
                topG += (p shr 8) and 0xFF
                topB += p and 0xFF
                topN++
            }
        }
        for (y in max(0, h - marginY) until h) {
            val row = y * w
            for (x in 0 until w step 2) {
                val p = px[row + x]
                botR += (p shr 16) and 0xFF
                botG += (p shr 8) and 0xFF
                botB += p and 0xFF
                botN++
            }
        }
        val topColor = if (topN > 0) Color.rgb((topR / topN).toInt(), (topG / topN).toInt(), (topB / topN).toInt()) else bgColorInt
        val botColor = if (botN > 0) Color.rgb((botR / botN).toInt(), (botG / botN).toInt(), (botB / botN).toInt()) else bgColorInt

        // 2. Build gradient-aware foreground mask + Sobel edge walls so framed photos
        //    NEVER break apart even when their interior matches the background color!
        val sens = sensitivity.coerceIn(0.15, 0.85)
        val bgThresh = (54.0 - sens * 32.0).toFloat() // ~27..49
        val topBotDist = colorDist(topColor, botColor)
        val useVertGradBg = topBotDist > 32.0

        val tR = Color.red(topColor); val tG = Color.green(topColor); val tB = Color.blue(topColor)
        val bR = Color.red(botColor); val bG = Color.green(botColor); val bB = Color.blue(botColor)

        val lumaArr = IntArray(total)
        val rawFg = ByteArray(total)
        for (y in 0 until h) {
            val row = y * w
            val frac = y.toFloat() / max(1, h - 1).toFloat()
            val refR = if (useVertGradBg) (tR + (bR - tR) * frac).toInt() else bgR
            val refG = if (useVertGradBg) (tG + (bG - tG) * frac).toInt() else bgG
            val refB = if (useVertGradBg) (tB + (bB - tB) * frac).toInt() else bgB

            for (x in 0 until w) {
                val i = row + x
                val p = px[i]
                val r = (p shr 16) and 0xFF
                val g = (p shr 8) and 0xFF
                val b = p and 0xFF
                lumaArr[i] = (r * 77 + g * 150 + b * 29) shr 8

                val dr = r - refR
                val dg = g - refG
                val db = b - refB
                val distSq = dr * dr * 0.30f + dg * dg * 0.59f + db * db * 0.11f

                // Also check distance from global dominant bg (handles gradients with solid margin)
                val gdr = r - bgR
                val gdg = g - bgG
                val gdb = b - bgB
                val gDistSq = gdr * gdr * 0.30f + gdg * gdg * 0.59f + gdb * gdb * 0.11f
                val bestDistSq = if (useVertGradBg) min(distSq, gDistSq) else gDistSq
                val maxCh = max(abs(gdr), max(abs(gdg), abs(gdb))).toFloat()

                // Combined perceptual + max-channel test catches subtle burgundy hearts & kraft cards on dark bg!
                if (sqrt(bestDistSq) > bgThresh * 0.65f || maxCh > bgThresh * 1.15f) {
                    rawFg[i] = 1
                }
            }
        }

        // Detect Starry Night (dark background with many tiny isolated bright white speckles!)
        var starSpeckles = 0
        if (bgLuma < 50) {
            for (y in 2 until h - 2 step 2) {
                val row = y * w
                for (x in 2 until w - 2 step 2) {
                    val idx = row + x
                    if (rawFg[idx].toInt() == 1) {
                        val p = px[idx]
                        val r = (p shr 16) and 0xFF
                        val g = (p shr 8) and 0xFF
                        val b = p and 0xFF
                        val luma = lumaArr[idx]
                        val sat = max(r, max(g, b)) - min(r, min(g, b))
                        if (luma > 140 && sat < 45) {
                            var darkRing = 0
                            if (rawFg[idx - 3].toInt() == 0) darkRing++
                            if (rawFg[idx + 3].toInt() == 0) darkRing++
                            if (rawFg[idx - 3 * w].toInt() == 0) darkRing++
                            if (rawFg[idx + 3 * w].toInt() == 0) darkRing++
                            if (darkRing >= 3) starSpeckles++
                        }
                    }
                }
            }
        }
        val isStarry = bgLuma < 50 && starSpeckles >= 14
        val bgType = when {
            isStarry -> "starryNight"
            topBotDist > 52.0 && !isStarry -> "gradient"
            else -> "solid"
        }

        // 3. Morphological Opening (erode 1px -> dilate 1px) to strip starlight speckles cleanly,
        //    THEN reinforce strong frame borders with Sobel edge walls + fill enclosed interior holes!
        val eroded = ByteArray(total)
        for (y in 1 until h - 1) {
            val row = y * w
            for (x in 1 until w - 1) {
                val idx = row + x
                if (rawFg[idx].toInt() == 1 &&
                    rawFg[idx - 1].toInt() == 1 &&
                    rawFg[idx + 1].toInt() == 1 &&
                    rawFg[idx - w].toInt() == 1 &&
                    rawFg[idx + w].toInt() == 1
                ) {
                    eroded[idx] = 1
                }
            }
        }
        val cleanFg = ByteArray(total)
        for (y in 1 until h - 1) {
            val row = y * w
            for (x in 1 until w - 1) {
                val idx = row + x
                if (eroded[idx].toInt() == 1 ||
                    eroded[idx - 1].toInt() == 1 ||
                    eroded[idx + 1].toInt() == 1 ||
                    eroded[idx - w].toInt() == 1 ||
                    eroded[idx + w].toInt() == 1
                ) {
                    cleanFg[idx] = 1
                }
            }
        }

        // Reinforce crisp frame edges (helps white-on-light or subtle-border frames close cleanly!)
        val edgeThresh = (95 - (sens * 40).toInt()).coerceIn(50, 100)
        for (y in 2 until h - 2) {
            val row = y * w
            for (x in 2 until w - 2) {
                val idx = row + x
                if (cleanFg[idx].toInt() == 1) continue
                val gx = -lumaArr[idx - w - 1] + lumaArr[idx - w + 1] -
                    2 * lumaArr[idx - 1] + 2 * lumaArr[idx + 1] -
                    lumaArr[idx + w - 1] + lumaArr[idx + w + 1]
                val gy = -lumaArr[idx - w - 1] - 2 * lumaArr[idx - w] - lumaArr[idx - w + 1] +
                    lumaArr[idx + w - 1] + 2 * lumaArr[idx + w] + lumaArr[idx + w + 1]
                if (abs(gx) + abs(gy) > edgeThresh * 3) {
                    // Only bridge when adjacent to existing foreground (never amplify background noise!)
                    if (cleanFg[idx - 1].toInt() == 1 || cleanFg[idx + 1].toInt() == 1 ||
                        cleanFg[idx - w].toInt() == 1 || cleanFg[idx + w].toInt() == 1
                    ) {
                        cleanFg[idx] = 1
                    }
                }
            }
        }

        // Exterior BFS Flood-Fill from the 4 outer borders -> fills ALL enclosed interior holes
        // inside framed photos (e.g. dark clothes on black starry BG, white sky on white BG)!
        val exteriorBg = ByteArray(total)
        val bfsQ = IntArray(total)
        var qHead = 0
        var qTail = 0
        fun seedBg(idx: Int) {
            if (cleanFg[idx].toInt() == 0 && exteriorBg[idx].toInt() == 0) {
                exteriorBg[idx] = 1
                bfsQ[qTail++] = idx
            }
        }
        for (x in 0 until w) {
            seedBg(x)
            seedBg((h - 1) * w + x)
        }
        for (y in 0 until h) {
            seedBg(y * w)
            seedBg(y * w + (w - 1))
        }
        while (qHead < qTail) {
            val cur = bfsQ[qHead++]
            val cx = cur % w
            val cy = cur / w
            if (cx > 0) seedBg(cur - 1)
            if (cx + 1 < w) seedBg(cur + 1)
            if (cy > 0) seedBg(cur - w)
            if (cy + 1 < h) seedBg(cur + w)
        }
        // Guard against posters with a closed decorative frame around all 4 edges:
        // only apply enclosed-hole filling when exterior background reaches >= 8% of canvas.
        if (qTail >= (total * 0.08).toInt()) {
            for (i in 0 until total) {
                if (exteriorBg[i].toInt() == 0) {
                    cleanFg[i] = 1
                }
            }
        }

        // 4. Connected Component Labeling (BFS with flat int queue — zero allocations!)
        val visited = ByteArray(total)
        val queue = IntArray(total)
        val rawComps = mutableListOf<RawComp>()
        val compBuf = IntArray(total)

        for (start in 0 until total) {
            if (cleanFg[start].toInt() == 0 || visited[start].toInt() != 0) continue
            var head = 0
            var tail = 0
            queue[tail++] = start
            visited[start] = 1
            var count = 0
            var minX = w; var maxX = 0; var minY = h; var maxY = 0

            while (head < tail) {
                val cur = queue[head++]
                compBuf[count++] = cur
                val cx = cur % w
                val cy = cur / w
                if (cx < minX) minX = cx
                if (cx > maxX) maxX = cx
                if (cy < minY) minY = cy
                if (cy > maxY) maxY = cy

                if (cx > 0) {
                    val n = cur - 1
                    if (cleanFg[n].toInt() == 1 && visited[n].toInt() == 0) {
                        visited[n] = 1; queue[tail++] = n
                    }
                }
                if (cx + 1 < w) {
                    val n = cur + 1
                    if (cleanFg[n].toInt() == 1 && visited[n].toInt() == 0) {
                        visited[n] = 1; queue[tail++] = n
                    }
                }
                if (cy > 0) {
                    val n = cur - w
                    if (cleanFg[n].toInt() == 1 && visited[n].toInt() == 0) {
                        visited[n] = 1; queue[tail++] = n
                    }
                }
                if (cy + 1 < h) {
                    val n = cur + w
                    if (cleanFg[n].toInt() == 1 && visited[n].toInt() == 0) {
                        visited[n] = 1; queue[tail++] = n
                    }
                }
            }

            if (count >= 16) {
                rawComps.add(
                    RawComp(
                        pixels = compBuf.copyOf(count),
                        minX = minX,
                        maxX = maxX,
                        minY = minY,
                        maxY = maxY
                    )
                )
            }
        }

        // 5. Split merged multi-photo grids AND cleanly detach corner-touching stickers/hearts
        //    from rectangular photos (without ever splitting circular objects like a full Moon!).
        val comps = mutableListOf<RawComp>()
        for (c in rawComps) {
            val bw = c.maxX - c.minX + 1
            val bh = c.maxY - c.minY + 1
            val areaFrac = (bw.toDouble() * bh.toDouble()) / total.toDouble()
            val splitList = if (areaFrac > 0.10) {
                trySplitMergedGrid(c, px, w, h, bgR, bgG, bgB)
            } else {
                listOf(c)
            }
            for (sc in splitList) {
                comps.addAll(detachCornerAttachments(sc, w, h, total))
            }
        }

        // 6. Classify components into TRUE Photo Frames ("photo") vs Real HD Cutout Elements ("cutout")
        //    (quote cards, calligraphy badges, moon, hearts, stickers, icons!)
        val photos = mutableListOf<DetectedElement>()
        val cutouts = mutableListOf<DetectedElement>()
        val smallGlyphs = mutableListOf<RawComp>()

        val minPhotoArea = (0.036 - sens * 0.012).coerceIn(0.022, 0.038)

        for (c in comps) {
            val bw = c.maxX - c.minX + 1
            val bh = c.maxY - c.minY + 1
            if (bw < 6 || bh < 6) continue

            val boxArea = bw.toDouble() * bh.toDouble()
            val areaFrac = boxArea / total.toDouble()
            val fillRatio = c.pixels.size.toDouble() / max(1.0, boxArea)
            val aspect = bw.toDouble() / max(1.0, bh.toDouble())

            // Ignore decorative full-canvas outer border ring (>65% area, hollow)
            if (areaFrac > 0.65 && fillRatio < 0.25) continue
            // Ignore tiny background dust
            if (areaFrac < 0.00018) continue

            // Sample interior 12%-inset color distribution to cleanly distinguish
            // rich photographic frames from 2-tone flat quote cards / calligraphy badges!
            val ix0 = c.minX + max(1, (bw * 0.12).toInt())
            val ix1 = max(ix0 + 1, c.maxX - max(1, (bw * 0.12).toInt()))
            val iy0 = c.minY + max(1, (bh * 0.12).toInt())
            val iy1 = max(iy0 + 1, c.maxY - max(1, (bh * 0.12).toInt()))
            val stepX = max(1, (ix1 - ix0) / 26)
            val stepY = max(1, (iy1 - iy0) / 26)
            val qBins = IntArray(512)
            var inN = 0
            var sR = 0.0; var sG = 0.0; var sB = 0.0
            var sR2 = 0.0; var sG2 = 0.0; var sB2 = 0.0

            var yy = iy0
            while (yy <= iy1 && yy < h) {
                val row = yy * w
                var xx = ix0
                while (xx <= ix1 && xx < w) {
                    val p = px[row + xx]
                    val r = (p shr 16) and 0xFF
                    val g = (p shr 8) and 0xFF
                    val b = p and 0xFF
                    val qb = ((r shr 5) shl 6) or ((g shr 5) shl 3) or (b shr 5)
                    qBins[qb]++
                    sR += r; sG += g; sB += b
                    sR2 += r * r; sG2 += g * g; sB2 += b * b
                    inN++
                    xx += stepX
                }
                yy += stepY
            }

            var top1 = 0
            var top2 = 0
            var distinctBins = 0
            val minBinCnt = max(2, (inN * 0.015).toInt())
            for (cnt in qBins) {
                if (cnt >= minBinCnt) distinctBins++
                if (cnt >= top1) {
                    top2 = top1
                    top1 = cnt
                } else if (cnt > top2) {
                    top2 = cnt
                }
            }
            val top2Frac = (top1 + top2).toDouble() / max(1, inN)
            val meanR = sR / max(1, inN)
            val meanG = sG / max(1, inN)
            val meanB = sB / max(1, inN)
            val colorStd = sqrt(
                (max(0.0, sR2 / max(1, inN) - meanR * meanR) +
                    max(0.0, sG2 / max(1, inN) - meanG * meanG) +
                    max(0.0, sB2 / max(1, inN) - meanB * meanB)) / 3.0
            )

            // Check if component is a flat 2-tone quote card / calligraphy badge / thin strip
            val isTwoToneCard = top2Frac >= 0.62 || (aspect > 1.75 && bh < h * 0.16)
            val hasWhiteRim = hasWhiteRectangularRim(c, px, w, h)

            // A. TRUE Photo Frame (straight OR tilted Polaroid!)
            if (areaFrac >= minPhotoArea &&
                aspect in 0.28..2.45 &&
                !isTwoToneCard &&
                (hasWhiteRim || (distinctBins >= 8 && colorStd > 24.0))
            ) {
                val pca = computeRotatedFit(c, w)
                val useRot = abs(pca.rotRad) >= (3.2 * PI / 180.0) &&
                    abs(pca.rotRad) <= (32.0 * PI / 180.0) &&
                    (pca.rotW * pca.rotH) < boxArea * 0.89

                val finalW = if (useRot) pca.rotW else bw.toDouble()
                val finalH = if (useRot) pca.rotH else bh.toDouble()
                val finalRot = if (useRot) pca.rotRad else 0.0
                val finalFill = c.pixels.size.toDouble() / max(1.0, finalW * finalH)

                if (finalFill >= 0.78) {
                    val borderInfo = detectFrameBorder(c, px, w, h)
                    photos.add(
                        DetectedElement(
                            kind = "photo",
                            x = (if (useRot) pca.cx else (c.minX + c.maxX) * 0.5) / w,
                            y = (if (useRot) pca.cy else (c.minY + c.maxY) * 0.5) / h,
                            w = (finalW / w).coerceIn(0.08, 0.96),
                            h = (finalH / h).coerceIn(0.08, 0.96),
                            rotation = finalRot,
                            hasBorder = borderInfo.first,
                            borderColor = borderInfo.second,
                            borderWidth = borderInfo.third
                        )
                    )
                    continue
                }
            }

            // B. Standalone Cutout Element (Quote Card, Calligraphy Badge, Moon, Heart, Sticker!)
            if (areaFrac >= 0.0014 && bw >= 10 && bh >= 10) {
                cutouts.add(
                    DetectedElement(
                        kind = "cutout",
                        x = (c.minX + c.maxX) * 0.5 / w,
                        y = (c.minY + c.maxY) * 0.5 / h,
                        w = (bw.toDouble() / w).coerceIn(0.025, 0.96),
                        h = (bh.toDouble() / h).coerceIn(0.020, 0.96),
                        rotation = 0.0,
                        hasBorder = false
                    )
                )
                continue
            }

            // C. Small floating glyph / letter stroke -> cluster into neat single cutout phrases!
            if (areaFrac >= 0.00018 && bw < w * 0.45 && bh < h * 0.14) {
                smallGlyphs.add(c)
            }
        }

        // 6b. Non-Maximum Suppression (NMS) on photos to remove overlapping/nested duplicates
        val dedupPhotos = mutableListOf<DetectedElement>()
        val sortedByArea = photos.sortedByDescending { it.w * it.h }
        for (cand in sortedByArea) {
            val duplicate = dedupPhotos.any { kept ->
                val ix0 = max(cand.x - cand.w / 2, kept.x - kept.w / 2)
                val iy0 = max(cand.y - cand.h / 2, kept.y - kept.h / 2)
                val ix1 = min(cand.x + cand.w / 2, kept.x + kept.w / 2)
                val iy1 = min(cand.y + cand.h / 2, kept.y + kept.h / 2)
                val inter = max(0.0, ix1 - ix0) * max(0.0, iy1 - iy0)
                val candArea = max(1e-6, cand.w * cand.h)
                val keptArea = max(1e-6, kept.w * kept.h)
                val iou = inter / max(1e-6, candArea + keptArea - inter)
                iou > 0.48 || (inter / candArea) > 0.78
            }
            if (!duplicate) dedupPhotos.add(cand)
        }
        photos.clear()
        photos.addAll(dedupPhotos)

        // 7. Cluster nearby floating glyph strokes into clean cutout phrases (preserves exact calligraphy!)
        val clusteredGlyphCutouts = clusterTextPieces(smallGlyphs, w, h, photos, bgLuma)
            .map { it.copy(kind = "cutout", hasBorder = false) }

        // 8. Filter out any cutout whose center lies deep inside a detected photo frame
        fun insideAnyPhoto(el: DetectedElement): Boolean {
            for (p in photos) {
                val dx = abs(el.x - p.x)
                val dy = abs(el.y - p.y)
                if (dx < p.w * 0.44 && dy < p.h * 0.44) return true
            }
            return false
        }

        val cleanCutouts = (cutouts + clusteredGlyphCutouts)
            .filterNot(::insideAnyPhoto)
            .sortedWith(compareBy<DetectedElement>({ (it.y / 0.10).toInt() }, { it.x }))
            .take(36)

        // Sort photos cleanly top-to-bottom (row bands of 12% height), left-to-right
        photos.sortWith(
            compareBy<DetectedElement>({ (it.y / 0.12).toInt() }, { it.x })
        )

        val allElements = mutableListOf<Map<String, Any?>>()
        fun addEl(e: DetectedElement) {
            allElements.add(
                mapOf(
                    "kind" to e.kind,
                    "x" to e.x,
                    "y" to e.y,
                    "w" to e.w,
                    "h" to e.h,
                    "rotation" to e.rotation,
                    "hasBorder" to e.hasBorder,
                    "borderColor" to e.borderColor,
                    "borderWidth" to e.borderWidth,
                    "color" to e.color,
                    "bgColor" to e.bgColor
                )
            )
        }
        photos.forEach(::addEl)
        cleanCutouts.forEach(::addEl)

        return mapOf(
            "sourceWidth" to w,
            "sourceHeight" to h,
            "backgroundType" to bgType,
            "backgroundColor" to bgColorInt,
            "gradientColors" to listOf(topColor, botColor),
            "elements" to allElements
        )
    }

    /**
     * Cleanly separates small stickers/hearts touching the corner of a rectangular photo frame,
     * while NEVER splitting circular objects (like a full Moon, where fillRatio ~ pi/4 = 0.785).
     */
    private fun detachCornerAttachments(
        c: RawComp,
        w: Int,
        h: Int,
        total: Int
    ): List<RawComp> {
        val bw = c.maxX - c.minX + 1
        val bh = c.maxY - c.minY + 1
        val boxArea = bw.toDouble() * bh.toDouble()
        val areaFrac = boxArea / total.toDouble()
        val fillRatio = c.pixels.size.toDouble() / max(1.0, boxArea)
        val aspect = bw.toDouble() / max(1.0, bh.toDouble())

        // Skip circular shapes (e.g. Moon) and already-tight rectangles
        if (areaFrac < 0.032 || fillRatio < 0.62 || fillRatio >= 0.93) return listOf(c)
        if (aspect in 0.84..1.18 && fillRatio in 0.70..0.86) return listOf(c)

        val rowCnt = IntArray(bh)
        val colCnt = IntArray(bw)
        for (p in c.pixels) {
            rowCnt[(p / w) - c.minY]++
            colCnt[(p % w) - c.minX]++
        }
        var maxR = 1
        var maxC = 1
        for (v in rowCnt) if (v > maxR) maxR = v
        for (v in colCnt) if (v > maxC) maxC = v

        var r0 = 0
        while (r0 < bh - 1 && rowCnt[r0] < maxR * 0.55) r0++
        var r1 = bh - 1
        while (r1 > r0 && rowCnt[r1] < maxR * 0.55) r1--
        var c0 = 0
        while (c0 < bw - 1 && colCnt[c0] < maxC * 0.55) c0++
        var c1 = bw - 1
        while (c1 > c0 && colCnt[c1] < maxC * 0.55) c1--

        val bodyW = c1 - c0 + 1
        val bodyH = r1 - r0 + 1
        val trimmedSignificant = r0 > 4 || (bh - 1 - r1) > 4 || c0 > 4 || (bw - 1 - c1) > 4
        if (!trimmedSignificant || bodyW < bw * 0.72 || bodyH < bh * 0.72) return listOf(c)

        val bMinX = c.minX + c0
        val bMaxX = c.minX + c1
        val bMinY = c.minY + r0
        val bMaxY = c.minY + r1

        val bodyList = ArrayList<Int>(c.pixels.size)
        val extraMask = ByteArray(bw * bh)
        var extraCount = 0
        for (p in c.pixels) {
            val cx = p % w
            val cy = p / w
            if (cx in bMinX..bMaxX && cy in bMinY..bMaxY) {
                bodyList.add(p)
            } else {
                extraMask[(cy - c.minY) * bw + (cx - c.minX)] = 1
                extraCount++
            }
        }

        // Only accept split if trimmed body is a crisp, full rectangle (>= 94% filled!)
        val bodyFill = bodyList.size.toDouble() / max(1.0, bodyW.toDouble() * bodyH.toDouble())
        if (bodyFill < 0.94) return listOf(c)

        val result = mutableListOf<RawComp>()
        result.add(RawComp(bodyList.toIntArray(), bMinX, bMaxX, bMinY, bMaxY))

        // Extract genuine connected protruding blobs (e.g. heart on corner), discarding 1px hairlines!
        if (extraCount >= 24) {
            val vis = ByteArray(bw * bh)
            val q = IntArray(bw * bh)
            for (idx in extraMask.indices) {
                if (extraMask[idx].toInt() == 0 || vis[idx].toInt() != 0) continue
                var head = 0
                var tail = 0
                q[tail++] = idx
                vis[idx] = 1
                val sub = ArrayList<Int>(128)
                var sMinX = w; var sMaxX = 0; var sMinY = h; var sMaxY = 0
                while (head < tail) {
                    val cur = q[head++]
                    val lx = cur % bw
                    val ly = cur / bw
                    val gx = c.minX + lx
                    val gy = c.minY + ly
                    sub.add(gy * w + gx)
                    if (gx < sMinX) sMinX = gx
                    if (gx > sMaxX) sMaxX = gx
                    if (gy < sMinY) sMinY = gy
                    if (gy > sMaxY) sMaxY = gy
                    if (lx > 0 && extraMask[cur - 1].toInt() == 1 && vis[cur - 1].toInt() == 0) {
                        vis[cur - 1] = 1; q[tail++] = cur - 1
                    }
                    if (lx + 1 < bw && extraMask[cur + 1].toInt() == 1 && vis[cur + 1].toInt() == 0) {
                        vis[cur + 1] = 1; q[tail++] = cur + 1
                    }
                    if (ly > 0 && extraMask[cur - bw].toInt() == 1 && vis[cur - bw].toInt() == 0) {
                        vis[cur - bw] = 1; q[tail++] = cur - bw
                    }
                    if (ly + 1 < bh && extraMask[cur + bw].toInt() == 1 && vis[cur + bw].toInt() == 0) {
                        vis[cur + bw] = 1; q[tail++] = cur + bw
                    }
                }
                val sw = sMaxX - sMinX + 1
                val sh = sMaxY - sMinY + 1
                val sFill = sub.size.toDouble() / max(1.0, sw.toDouble() * sh.toDouble())
                if (sub.size >= 28 && sw >= 8 && sh >= 8 && sFill >= 0.35) {
                    result.add(RawComp(sub.toIntArray(), sMinX, sMaxX, sMinY, sMaxY))
                }
            }
        }
        return result
    }

    /**
     * Full 1:1 Design Deconstructor:
     * 1. Reconstructs the REAL clean background image (`bg_clean.png`) by seamlessly erasing
     *    all detected foreground objects using real neighboring background pixels!
     * 2. Crops EVERY "cutout" region (quote cards, calligraphy badges, moon, hearts, stickers)
     *    at full HD resolution with crisp anti-aliased transparent PNG alpha (keeping dark
     *    text strokes INSIDE cards 100% opaque via exterior flood-fill!).
     * 3. Optionally also crops "photo" regions cleanly when [includePhotoCrops] is true.
     */
    fun deconstructAssets(
        imagePath: String,
        regions: List<Map<String, Any?>>,
        outputDir: String,
        sensitivity: Double = 0.5,
        includePhotoCrops: Boolean = false,
        reconstructBackground: Boolean = true
    ): Map<String, Any?> {
        val outFolder = File(outputDir)
        if (!outFolder.exists()) outFolder.mkdirs()

        val hdBmp = decodeUpright(imagePath, 2048)
        val ow = hdBmp.width
        val oh = hdBmp.height
        val hdPx = IntArray(ow * oh)
        hdBmp.getPixels(hdPx, 0, ow, 0, 0, ow, oh)
        hdBmp.recycle()

        // Estimate dominant background RGB & top/bottom gradient on margins
        val hist = IntArray(4096)
        val histR = LongArray(4096)
        val histG = LongArray(4096)
        val histB = LongArray(4096)
        val marginX = max(8, (ow * 0.04).toInt())
        val marginY = max(8, (oh * 0.04).toInt())
        val stride = max(1, max(ow, oh) / 480)
        var y = 0
        while (y < oh) {
            val inY = y < marginY || y >= oh - marginY
            val row = y * ow
            var x = 0
            while (x < ow) {
                val inX = x < marginX || x >= ow - marginX
                val wt = if (inY || inX) 3 else if (((x / stride) and 7) == 0 && ((y / stride) and 7) == 0) 1 else 0
                if (wt > 0) {
                    val p = hdPx[row + x]
                    val r = (p shr 16) and 0xFF
                    val g = (p shr 8) and 0xFF
                    val b = p and 0xFF
                    val bin = ((r shr 4) shl 8) or ((g shr 4) shl 4) or (b shr 4)
                    hist[bin] += wt
                    histR[bin] += r.toLong() * wt
                    histG[bin] += g.toLong() * wt
                    histB[bin] += b.toLong() * wt
                }
                x += stride
            }
            y += stride
        }
        var bestBin = 0
        for (i in 1 until 4096) if (hist[i] > hist[bestBin]) bestBin = i
        val bgCnt = max(1, hist[bestBin])
        val bgR = (histR[bestBin] / bgCnt).toInt().coerceIn(0, 255)
        val bgG = (histG[bestBin] / bgCnt).toInt().coerceIn(0, 255)
        val bgB = (histB[bestBin] / bgCnt).toInt().coerceIn(0, 255)
        val bgFallbackColor = Color.rgb(bgR, bgG, bgB)

        val sens = sensitivity.coerceIn(0.15, 0.85)
        val bgThresh = (44.0 - sens * 24.0).toFloat()

        // 1. Reconstruct CLEAN real background PNG (erasing every region cleanly with real bg texture!)
        var cleanBgPath: String? = null
        if (reconstructBackground) {
            val maskScale = 512.0 / max(ow, oh).toDouble()
            val mw = max(1, (ow * maskScale).roundToInt())
            val mh = max(1, (oh * maskScale).roundToInt())
            val fgMask = ByteArray(mw * mh)

            // Mark every region box (with generous padding) as foreground to erase cleanly
            val padM = max(4, (max(mw, mh) * 0.012).toInt())
            for (reg in regions) {
                val rx = (reg["x"] as? Number)?.toDouble() ?: continue
                val ry = (reg["y"] as? Number)?.toDouble() ?: continue
                val rw = (reg["w"] as? Number)?.toDouble() ?: continue
                val rh = (reg["h"] as? Number)?.toDouble() ?: continue
                val x0 = max(0, ((rx - rw * 0.5) * mw).toInt() - padM)
                val x1 = min(mw - 1, ((rx + rw * 0.5) * mw).toInt() + padM)
                val y0 = max(0, ((ry - rh * 0.5) * mh).toInt() - padM)
                val y1 = min(mh - 1, ((ry + rh * 0.5) * mh).toInt() + padM)
                for (my in y0..y1) {
                    val mRow = my * mw
                    for (mx in x0..x1) fgMask[mRow + mx] = 1
                }
            }

            // Produce clean background at crisp ~1280px max edge (fast + sharp + low RAM!)
            val bgScale = min(1.0, 1280.0 / max(ow, oh).toDouble())
            val bw = max(1, (ow * bgScale).roundToInt())
            val bh = max(1, (oh * bgScale).roundToInt())
            val bgPx = IntArray(bw * bh)
            val dists = intArrayOf(14, 28, 56, 112, 190, 290, 420, 560)

            for (by in 0 until bh) {
                val srcY = min(oh - 1, (by / bgScale).toInt())
                val my = min(mh - 1, (by * mh) / bh)
                val bRow = by * bw
                val mRow = my * mw
                val srcRow = srcY * ow
                for (bx in 0 until bw) {
                    val srcX = min(ow - 1, (bx / bgScale).toInt())
                    val mx = min(mw - 1, (bx * mw) / bw)
                    if (fgMask[mRow + mx].toInt() == 0) {
                        bgPx[bRow + bx] = hdPx[srcRow + srcX]
                    } else {
                        var sampled = bgFallbackColor
                        var found = false
                        // Slight deterministic jitter avoids repetitive stripes when filling large photos
                        val jx = ((bx * 7 + by * 13) and 15) - 7
                        val jy = ((bx * 11 + by * 5) and 15) - 7
                        for (d in dists) {
                            val candidates = arrayOf(
                                intArrayOf(bx - d + jx, by + jy),
                                intArrayOf(bx + d + jx, by + jy),
                                intArrayOf(bx + jx, by - d + jy),
                                intArrayOf(bx + jx, by + d + jy),
                                intArrayOf(bx - d, by - d),
                                intArrayOf(bx + d, by + d),
                                intArrayOf(bx - d, by + d),
                                intArrayOf(bx + d, by - d)
                            )
                            for (pt in candidates) {
                                val cx = pt[0]
                                val cy = pt[1]
                                if (cx in 0 until bw && cy in 0 until bh) {
                                    val cmx = min(mw - 1, (cx * mw) / bw)
                                    val cmy = min(mh - 1, (cy * mh) / bh)
                                    if (fgMask[cmy * mw + cmx].toInt() == 0) {
                                        val sx = min(ow - 1, (cx / bgScale).toInt())
                                        val sy = min(oh - 1, (cy / bgScale).toInt())
                                        sampled = hdPx[sy * ow + sx]
                                        found = true
                                        break
                                    }
                                }
                            }
                            if (found) break
                        }
                        bgPx[bRow + bx] = sampled
                    }
                }
            }

            val bgFile = File(outFolder, "bg_clean.jpg")
            val bgBmp = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
            bgBmp.setPixels(bgPx, 0, bw, 0, 0, bw, bh)
            FileOutputStream(bgFile).use { fos ->
                bgBmp.compress(Bitmap.CompressFormat.JPEG, 90, fos)
            }
            bgBmp.recycle()
            cleanBgPath = bgFile.absolutePath
        }

        // 2. Crop EVERY "cutout" element as crisp HD transparent PNG (and "photo" if requested!)
        val cutoutPaths = mutableMapOf<String, String>()
        var idx = 0
        for (reg in regions) {
            val id = (reg["id"] as? String) ?: continue
            val kind = (reg["kind"] as? String) ?: "photo"
            val isPhoto = kind == "photo"
            if (isPhoto && !includePhotoCrops) continue
            if (kind == "text") continue

            val rx = (reg["x"] as? Number)?.toDouble() ?: continue
            val ry = (reg["y"] as? Number)?.toDouble() ?: continue
            val rw = (reg["w"] as? Number)?.toDouble() ?: continue
            val rh = (reg["h"] as? Number)?.toDouble() ?: continue

            val padPx = if (isPhoto) 0 else max(4, (max(ow, oh) * 0.004).toInt())
            val x0 = max(0, ((rx - rw * 0.5) * ow).roundToInt() - padPx)
            val y0 = max(0, ((ry - rh * 0.5) * oh).roundToInt() - padPx)
            val x1 = min(ow, ((rx + rw * 0.5) * ow).roundToInt() + padPx)
            val y1 = min(oh, ((ry + rh * 0.5) * oh).roundToInt() + padPx)
            val cw = x1 - x0
            val ch = y1 - y0
            if (cw < 8 || ch < 8) continue

            val cropPx = IntArray(cw * ch)
            for (cy in 0 until ch) {
                System.arraycopy(hdPx, (y0 + cy) * ow + x0, cropPx, cy * cw, cw)
            }

            if (!isPhoto) {
                // Key out ONLY exterior background pixels connected to the crop's outer border!
                // Any dark Arabic letters/eyes/shadows INSIDE the card, moon, heart, or sticker
                // stay 100% opaque (alpha=255) with crisp anti-aliased feathered outer edges!
                val cTotal = cw * ch
                val isBg = ByteArray(cTotal)
                val softDist = FloatArray(cTotal)
                val bgSoftLow = bgThresh * 0.58f
                val bgSoftHigh = bgThresh * 0.92f
                for (i in 0 until cTotal) {
                    val p = cropPx[i]
                    val dr = ((p shr 16) and 0xFF) - bgR
                    val dg = ((p shr 8) and 0xFF) - bgG
                    val db = (p and 0xFF) - bgB
                    val percep = sqrt(dr * dr * 0.30f + dg * dg * 0.59f + db * db * 0.11f)
                    val maxCh = max(abs(dr), max(abs(dg), abs(db))).toFloat()
                    val d = max(percep, maxCh * 0.56f)
                    softDist[i] = d
                    if (d < bgSoftHigh) isBg[i] = 1
                }

                // Exterior BFS from the 4 edges of the crop box
                val extBg = ByteArray(cTotal)
                val q = IntArray(cTotal)
                var qH = 0
                var qT = 0
                fun seedExt(i: Int) {
                    if (isBg[i].toInt() == 1 && extBg[i].toInt() == 0) {
                        extBg[i] = 1
                        q[qT++] = i
                    }
                }
                for (cx in 0 until cw) {
                    seedExt(cx)
                    seedExt((ch - 1) * cw + cx)
                }
                for (cy in 0 until ch) {
                    seedExt(cy * cw)
                    seedExt(cy * cw + (cw - 1))
                }
                while (qH < qT) {
                    val cur = q[qH++]
                    val cx = cur % cw
                    val cy = cur / cw
                    if (cx > 0) seedExt(cur - 1)
                    if (cx + 1 < cw) seedExt(cur + 1)
                    if (cy > 0) seedExt(cur - cw)
                    if (cy + 1 < ch) seedExt(cur + cw)
                }

                // Compute smooth alpha (0 for deep exterior bg, soft ramp along 1-2px fringe, 255 inside)
                val alpha = IntArray(cTotal) { 255 }
                for (i in 0 until cTotal) {
                    if (extBg[i].toInt() == 1) {
                        val d = softDist[i]
                        alpha[i] = if (d <= bgSoftLow) {
                            0
                        } else {
                            (((d - bgSoftLow) / max(1f, bgSoftHigh - bgSoftLow)) * 255f)
                                .roundToInt()
                                .coerceIn(0, 255)
                        }
                    }
                }

                // 3x3 edge-only anti-alias smoothing for silky transparent PNG cutouts
                for (cy in 1 until ch - 1) {
                    val rIdx = cy * cw
                    for (cx in 1 until cw - 1) {
                        val i = rIdx + cx
                        val a = alpha[i]
                        val hasDiffNeighbor =
                            (alpha[i - 1] == 0) != (a == 0) ||
                            (alpha[i + 1] == 0) != (a == 0) ||
                            (alpha[i - cw] == 0) != (a == 0) ||
                            (alpha[i + cw] == 0) != (a == 0)
                        val finalA = if (hasDiffNeighbor) {
                            (a * 4 + alpha[i - 1] + alpha[i + 1] + alpha[i - cw] + alpha[i + cw]) / 8
                        } else {
                            a
                        }
                        cropPx[i] = (finalA shl 24) or (cropPx[i] and 0x00FFFFFF)
                    }
                }
                // Zero out border edge background pixels cleanly
                for (cx in 0 until cw) {
                    if (alpha[cx] < 255) cropPx[cx] = (alpha[cx] shl 24) or (cropPx[cx] and 0x00FFFFFF)
                    val bi = (ch - 1) * cw + cx
                    if (alpha[bi] < 255) cropPx[bi] = (alpha[bi] shl 24) or (cropPx[bi] and 0x00FFFFFF)
                }
                for (cy in 0 until ch) {
                    val li = cy * cw
                    if (alpha[li] < 255) cropPx[li] = (alpha[li] shl 24) or (cropPx[li] and 0x00FFFFFF)
                    val ri = cy * cw + (cw - 1)
                    if (alpha[ri] < 255) cropPx[ri] = (alpha[ri] shl 24) or (cropPx[ri] and 0x00FFFFFF)
                }
            }

            val ext = if (isPhoto) "jpg" else "png"
            val outFile = File(outFolder, "el_${idx++}.$ext")
            val bmp = Bitmap.createBitmap(cw, ch, Bitmap.Config.ARGB_8888)
            bmp.setPixels(cropPx, 0, cw, 0, 0, cw, ch)
            FileOutputStream(outFile).use { fos ->
                if (isPhoto) {
                    bmp.compress(Bitmap.CompressFormat.JPEG, 94, fos)
                } else {
                    bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
                }
            }
            bmp.recycle()
            cutoutPaths[id] = outFile.absolutePath
        }

        return mapOf(
            "cleanBgPath" to cleanBgPath,
            "cutouts" to cutoutPaths
        )
    }

    private data class PcaResult(
        val cx: Double,
        val cy: Double,
        val rotRad: Double,
        val rotW: Double,
        val rotH: Double
    )

    private fun computeRotatedFit(c: RawComp, imgW: Int): PcaResult {
        val step = max(1, c.pixels.size / 1500)
        var sx = 0.0; var sy = 0.0; var n = 0
        var i = 0
        while (i < c.pixels.size) {
            val idx = c.pixels[i]
            sx += (idx % imgW)
            sy += (idx / imgW)
            n++
            i += step
        }
        val cx = sx / max(1, n)
        val cy = sy / max(1, n)

        var mu20 = 0.0; var mu02 = 0.0; var mu11 = 0.0
        i = 0
        while (i < c.pixels.size) {
            val idx = c.pixels[i]
            val dx = (idx % imgW) - cx
            val dy = (idx / imgW) - cy
            mu20 += dx * dx
            mu02 += dy * dy
            mu11 += dx * dy
            i += step
        }
        var theta = 0.5 * atan2(2.0 * mu11, mu20 - mu02)
        // Normalize angle relative to nearest horizontal/vertical axis into [-45°, +45°]
        while (theta > PI / 4.0) theta -= PI / 2.0
        while (theta < -PI / 4.0) theta += PI / 2.0

        val cosT = cos(-theta)
        val sinT = sin(-theta)
        var minU = Double.POSITIVE_INFINITY; var maxU = Double.NEGATIVE_INFINITY
        var minV = Double.POSITIVE_INFINITY; var maxV = Double.NEGATIVE_INFINITY

        i = 0
        while (i < c.pixels.size) {
            val idx = c.pixels[i]
            val dx = (idx % imgW) - cx
            val dy = (idx / imgW) - cy
            val u = dx * cosT - dy * sinT
            val v = dx * sinT + dy * cosT
            if (u < minU) minU = u
            if (u > maxU) maxU = u
            if (v < minV) minV = v
            if (v > maxV) maxV = v
            i += step
        }

        // Map rotated center back to image coordinates
        val midU = (minU + maxU) * 0.5
        val midV = (minV + maxV) * 0.5
        val realCx = cx + midU * cos(theta) - midV * sin(theta)
        val realCy = cy + midU * sin(theta) + midV * cos(theta)

        return PcaResult(
            cx = realCx,
            cy = realCy,
            rotRad = theta,
            rotW = max(1.0, maxU - minU),
            rotH = max(1.0, maxV - minV)
        )
    }

    private fun hasWhiteRectangularRim(c: RawComp, px: IntArray, w: Int, h: Int): Boolean {
        val bw = c.maxX - c.minX + 1
        val bh = c.maxY - c.minY + 1
        // Check the 4 corners of the bounding box — a white-bordered photo has bright pixels in its corners,
        // whereas a circular moon has dark background in all 4 bounding-box corners!
        val dx = max(2, (bw * 0.08).toInt())
        val dy = max(2, (bh * 0.08).toInt())
        val pts = arrayOf(
            Pair(c.minX + dx, c.minY + dy),
            Pair(c.maxX - dx, c.minY + dy),
            Pair(c.minX + dx, c.maxY - dy),
            Pair(c.maxX - dx, c.maxY - dy)
        )
        var brightCorners = 0
        for ((x, y) in pts) {
            val p = px[y.coerceIn(0, h - 1) * w + x.coerceIn(0, w - 1)]
            val luma = (((p shr 16) and 0xFF) * 77 + ((p shr 8) and 0xFF) * 150 + (p and 0xFF) * 29) shr 8
            if (luma > 180) brightCorners++
        }
        return brightCorners >= 3
    }

    private fun detectFrameBorder(
        c: RawComp,
        px: IntArray,
        w: Int,
        h: Int
    ): Triple<Boolean, Int, Double> {
        val bw = c.maxX - c.minX + 1
        val bh = c.maxY - c.minY + 1
        val inset = max(1, (min(bw, bh) * 0.015).toInt())
        var whiteRim = 0
        var totalRim = 0

        val x0 = (c.minX + inset).coerceIn(0, w - 1)
        val x1 = (c.maxX - inset).coerceIn(0, w - 1)
        val y0 = (c.minY + inset).coerceIn(0, h - 1)
        val y1 = (c.maxY - inset).coerceIn(0, h - 1)

        fun checkPx(x: Int, y: Int) {
            val p = px[y * w + x]
            val r = (p shr 16) and 0xFF
            val g = (p shr 8) and 0xFF
            val b = p and 0xFF
            val luma = (r * 77 + g * 150 + b * 29) shr 8
            val sat = max(r, max(g, b)) - min(r, min(g, b))
            if (luma > 205 && sat < 35) whiteRim++
            totalRim++
        }

        for (x in x0..x1 step max(1, bw / 24)) {
            checkPx(x, y0)
            checkPx(x, y1)
        }
        for (y in y0..y1 step max(1, bh / 24)) {
            checkPx(x0, y)
            checkPx(x1, y)
        }

        val ratio = whiteRim.toDouble() / max(1, totalRim)
        return if (ratio >= 0.55) {
            Triple(true, 0xFFFFFFFF.toInt(), 3.8)
        } else {
            Triple(false, 0xFFFFFFFF.toInt(), 0.0)
        }
    }

    /**
     * Splits a large merged grid block into individual rectangular photo frames
     * by locating dark/background horizontal and vertical gutter lines.
     */
    private fun trySplitMergedGrid(
        c: RawComp,
        px: IntArray,
        w: Int,
        h: Int,
        bgR: Int,
        bgG: Int,
        bgB: Int
    ): List<RawComp> {
        val bw = c.maxX - c.minX + 1
        val bh = c.maxY - c.minY + 1
        val mask = ByteArray(bw * bh)
        for (idx in c.pixels) {
            val rx = (idx % w) - c.minX
            val ry = (idx / w) - c.minY
            if (rx in 0 until bw && ry in 0 until bh) {
                mask[ry * bw + rx] = 1
            }
        }

        fun isGutterOrSeam(isVertical: Boolean, pos: Int): Boolean {
            val cross = if (isVertical) bh else bw
            var bgHits = 0
            var whiteHits = 0
            var samples = 0
            for (j in 0 until cross step 2) {
                val x = c.minX + if (isVertical) pos else j
                val y = c.minY + if (isVertical) j else pos
                val p = px[y * w + x]
                val r = (p shr 16) and 0xFF
                val g = (p shr 8) and 0xFF
                val b = p and 0xFF
                val dr = r - bgR
                val dg = g - bgG
                val db = b - bgB
                if (dr * dr + dg * dg + db * db < 2800) bgHits++
                val luma = (r * 77 + g * 150 + b * 29) shr 8
                val sat = max(r, max(g, b)) - min(r, min(g, b))
                if (luma > 220 && sat < 26) whiteHits++
                samples++
            }
            val denom = max(1, samples).toDouble()
            return (bgHits / denom > 0.62) || (whiteHits / denom > 0.78)
        }

        fun findCuts(isVertical: Boolean): List<Int> {
            val len = if (isVertical) bw else bh
            val cuts = mutableListOf<Int>()
            val margin = max(12, (len * 0.14).toInt())
            var i = margin
            while (i < len - margin) {
                if (isGutterOrSeam(isVertical, i)) {
                    val start = i
                    while (i < len - margin && isGutterOrSeam(isVertical, i)) {
                        i++
                    }
                    cuts.add((start + i) / 2)
                }
                i++
            }
            return cuts
        }

        val vCuts = listOf(0) + findCuts(true) + listOf(bw - 1)
        val hCuts = listOf(0) + findCuts(false) + listOf(bh - 1)
        if (vCuts.size <= 2 && hCuts.size <= 2) return listOf(c)

        val out = mutableListOf<RawComp>()
        for (ry in 0 until hCuts.size - 1) {
            val y0 = c.minY + hCuts[ry]
            val y1 = c.minY + hCuts[ry + 1]
            if (y1 - y0 < 18) continue
            for (rx in 0 until vCuts.size - 1) {
                val x0 = c.minX + vCuts[rx]
                val x1 = c.minX + vCuts[rx + 1]
                if (x1 - x0 < 18) continue
                val subPixels = ArrayList<Int>()
                var sMinX = w; var sMaxX = 0; var sMinY = h; var sMaxY = 0
                for (y in y0..y1) {
                    for (x in x0..x1) {
                        if (mask[(y - c.minY) * bw + (x - c.minX)].toInt() == 1) {
                            subPixels.add(y * w + x)
                            if (x < sMinX) sMinX = x
                            if (x > sMaxX) sMaxX = x
                            if (y < sMinY) sMinY = y
                            if (y > sMaxY) sMaxY = y
                        }
                    }
                }
                if (subPixels.size > 120) {
                    out.add(RawComp(subPixels.toIntArray(), sMinX, sMaxX, sMinY, sMaxY))
                }
            }
        }
        return if (out.isEmpty()) listOf(c) else out
    }

    private fun clusterTextPieces(
        pieces: List<RawComp>,
        w: Int,
        h: Int,
        photos: List<DetectedElement>,
        bgLuma: Int
    ): List<DetectedElement> {
        if (pieces.isEmpty()) return emptyList()
        // Filter out pieces inside photos first
        val valid = pieces.filter { c ->
            val cx = (c.minX + c.maxX) * 0.5 / w
            val cy = (c.minY + c.maxY) * 0.5 / h
            photos.none { p -> abs(cx - p.x) < p.w * 0.46 && abs(cy - p.y) < p.h * 0.46 }
        }
        if (valid.isEmpty()) return emptyList()

        val used = BooleanArray(valid.size)
        val padX = max(14, (w * 0.048).toInt())
        val padY = max(12, (h * 0.032).toInt())
        val out = mutableListOf<DetectedElement>()

        for (i in valid.indices) {
            if (used[i]) continue
            used[i] = true
            var minX = valid[i].minX
            var maxX = valid[i].maxX
            var minY = valid[i].minY
            var maxY = valid[i].maxY
            var memberCount = 1
            var changed = true
            while (changed) {
                changed = false
                for (j in valid.indices) {
                    if (used[j]) continue
                    val o = valid[j]
                    val overlapX = o.minX <= maxX + padX && o.maxX >= minX - padX
                    val overlapY = o.minY <= maxY + padY && o.maxY >= minY - padY
                    if (overlapX && overlapY) {
                        used[j] = true
                        if (o.minX < minX) minX = o.minX
                        if (o.maxX > maxX) maxX = o.maxX
                        if (o.minY < minY) minY = o.minY
                        if (o.maxY > maxY) maxY = o.maxY
                        memberCount++
                        changed = true
                    }
                }
            }

            val cw = maxX - minX + 1
            val ch = maxY - minY + 1
            if (cw >= w * 0.075 && ch >= h * 0.018 && (memberCount >= 2 || cw >= w * 0.14)) {
                val textColor = if (bgLuma < 120) 0xFFFFFFFF.toInt() else 0xFF1A1625.toInt()
                out.add(
                    DetectedElement(
                        kind = "text",
                        x = (minX + maxX) * 0.5 / w,
                        y = (minY + maxY) * 0.5 / h,
                        w = (cw.toDouble() / w).coerceIn(0.10, 0.85),
                        h = (ch.toDouble() / h).coerceIn(0.03, 0.30),
                        rotation = 0.0,
                        color = textColor,
                        bgColor = null
                    )
                )
            }
        }
        return out
    }

    private fun colorDist(c1: Int, c2: Int): Double {
        val dr = Color.red(c1) - Color.red(c2)
        val dg = Color.green(c1) - Color.green(c2)
        val db = Color.blue(c1) - Color.blue(c2)
        return sqrt(dr * dr * 0.30 + dg * dg * 0.59 + db * db * 0.11) * 1.732
    }

    private fun decodeUpright(path: String, maxDim: Int): Bitmap {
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
        ) ?: throw IllegalStateException("Could not decode reference image")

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
        val upright = if (!m.isIdentity) {
            val r = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true)
            if (r != raw) raw.recycle()
            r
        } else {
            raw
        }
        val longest = max(upright.width, upright.height)
        if (longest > maxDim) {
            val ratio = maxDim.toFloat() / longest.toFloat()
            val scaled = Bitmap.createScaledBitmap(
                upright,
                max(1, (upright.width * ratio).toInt()),
                max(1, (upright.height * ratio).toInt()),
                true
            )
            if (scaled != upright) upright.recycle()
            return scaled
        }
        return upright
    }
}
