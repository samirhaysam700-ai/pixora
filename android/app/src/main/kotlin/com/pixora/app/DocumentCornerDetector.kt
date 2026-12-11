package com.pixora.app

import android.graphics.Bitmap
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * CamScanner-grade on-device 4-Corner Document, ID Card & Printed Photo Detector.
 *
 * Pure native Kotlin (no heavy OpenCV binary bloat, ~35–75ms on Android):
 * 1. Multi-channel Sobel color gradients (detects colored cards even on same-luminance desks)
 * 2. Strategy A: Border-Adaptive Flood-Fill Foreground Segmentation (2 sensitivities) — solid,
 *    hole-filled exterior silhouette immune to photos/text inside an ID card
 * 3. Strategy B: Otsu Bright & Dark Foreground Segmentation (catches white papers on dark desks
 *    AND dark photos/cards on white surfaces)
 * 4. Strategy C: Closed Strong-Edge Region Mask (catches white cards on light/marble tables via edges)
 * 5. Strategy D: Oriented 4-Line Hough Rectangle Detector (handles busy/cluttered desks & shadows)
 * 6. Exact Convex Hull -> 4-Corner Quad (both vertex-elimination & 4-longest-edge intersection for
 *    rounded-corner ID / credit / business cards)
 * 7. Sub-pixel Normal Edge-Snap Line Refinement + Unified Edge/Contrast/Geometry Scoring
 */
object DocumentCornerDetector {

    data class DetectionResult(
        val corners: List<Double>, // [tlX, tlY, trX, trY, brX, brY, blX, blY] normalized 0..1
        val detected: Boolean,
        val confidence: Double,
        val aspectRatio: Double
    )

    private data class Pt(val x: Double, val y: Double)

    private data class Quad(val tl: Pt, val tr: Pt, val br: Pt, val bl: Pt) {
        fun asList(): List<Pt> = listOf(tl, tr, br, bl)
    }

    private data class LineEq(val a: Double, val b: Double, val c: Double) // a*x + b*y = c, norm(a,b)=1

    private data class HoughLine(val theta: Double, val rho: Double, val votes: Double)

    private data class HullSeg(
        val p1: Pt,
        val p2: Pt,
        val len: Double,
        val angle: Double,
        val idx: Int
    )

    fun detect(bmp: Bitmap): DetectionResult {
        val w = bmp.width
        val h = bmp.height
        if (w < 32 || h < 32) {
            return fallbackResult(w, h)
        }

        val n = w * h
        val pixels = IntArray(n)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)

        // 1. Extract RGB channels & apply 2 passes of fast 3x3 box blur to suppress text/grain
        var rArr = IntArray(n)
        var gArr = IntArray(n)
        var bArr = IntArray(n)
        for (i in 0 until n) {
            val p = pixels[i]
            rArr[i] = (p shr 16) and 0xFF
            gArr[i] = (p shr 8) and 0xFF
            bArr[i] = p and 0xFF
        }
        rArr = boxBlur3x3(rArr, w, h)
        gArr = boxBlur3x3(gArr, w, h)
        bArr = boxBlur3x3(bArr, w, h)
        rArr = boxBlur3x3(rArr, w, h)
        gArr = boxBlur3x3(gArr, w, h)
        bArr = boxBlur3x3(bArr, w, h)

        val luma = IntArray(n)
        for (i in 0 until n) {
            luma[i] = (rArr[i] * 77 + gArr[i] * 150 + bArr[i] * 29) shr 8
        }

        // 2. Multi-channel Sobel color gradient (takes strongest channel at each pixel!)
        val gx = FloatArray(n)
        val gy = FloatArray(n)
        val gradMag = FloatArray(n)
        val gradHist = IntArray(256)
        var maxGrad = 1f

        for (y in 1 until h - 1) {
            val rowUp = (y - 1) * w
            val row = y * w
            val rowDn = (y + 1) * w
            for (x in 1 until w - 1) {
                val idx = row + x

                val rx = -rArr[rowUp + x - 1] + rArr[rowUp + x + 1] -
                        2 * rArr[row + x - 1] + 2 * rArr[row + x + 1] -
                        rArr[rowDn + x - 1] + rArr[rowDn + x + 1]
                val ry = -rArr[rowUp + x - 1] - 2 * rArr[rowUp + x] - rArr[rowUp + x + 1] +
                        rArr[rowDn + x - 1] + 2 * rArr[rowDn + x] + rArr[rowDn + x + 1]
                val rm = rx * rx + ry * ry

                val gxC = -gArr[rowUp + x - 1] + gArr[rowUp + x + 1] -
                        2 * gArr[row + x - 1] + 2 * gArr[row + x + 1] -
                        gArr[rowDn + x - 1] + gArr[rowDn + x + 1]
                val gyC = -gArr[rowUp + x - 1] - 2 * gArr[rowUp + x] - gArr[rowUp + x + 1] +
                        gArr[rowDn + x - 1] + 2 * gArr[rowDn + x] + gArr[rowDn + x + 1]
                val gm = gxC * gxC + gyC * gyC

                val bx = -bArr[rowUp + x - 1] + bArr[rowUp + x + 1] -
                        2 * bArr[row + x - 1] + 2 * bArr[row + x + 1] -
                        bArr[rowDn + x - 1] + bArr[rowDn + x + 1]
                val by = -bArr[rowUp + x - 1] - 2 * bArr[rowUp + x] - bArr[rowUp + x + 1] +
                        bArr[rowDn + x - 1] + 2 * bArr[rowDn + x] + bArr[rowDn + x + 1]
                val bm = bx * bx + by * by

                val bestX: Int
                val bestY: Int
                val bestSq: Int
                if (rm >= gm && rm >= bm) {
                    bestX = rx; bestY = ry; bestSq = rm
                } else if (gm >= bm) {
                    bestX = gxC; bestY = gyC; bestSq = gm
                } else {
                    bestX = bx; bestY = by; bestSq = bm
                }

                val mag = sqrt(bestSq.toDouble()).toFloat() * 0.25f // ~0..255
                gx[idx] = bestX * 0.25f
                gy[idx] = bestY * 0.25f
                gradMag[idx] = mag
                if (mag > maxGrad) maxGrad = mag
                val bin = mag.toInt().coerceIn(0, 255)
                gradHist[bin]++
            }
        }

        val edgeP85 = percentileFromHist(gradHist, 0.85f).coerceAtLeast(10f)
        val edgeP92 = percentileFromHist(gradHist, 0.92f).coerceAtLeast(16f)
        val strongEdgeThr = (edgeP85 * 0.85f).coerceIn(8f, 38f)

        val candidates = ArrayList<Quad>(32)

        // ---- STRATEGY A: Border-Adaptive Flood-Fill Foreground Masks ----
        addBorderFloodCandidates(rArr, gArr, bArr, gradMag, w, h, edgeP92, candidates)

        // ---- STRATEGY B: Otsu Bright & Dark Foreground Masks ----
        addOtsuCandidates(luma, w, h, candidates)

        // ---- STRATEGY C: Closed Strong-Edge Region Masks ----
        addClosedEdgeCandidates(gradMag, w, h, edgeP85, candidates)
        addClosedEdgeCandidates(gradMag, w, h, edgeP92, candidates)

        // ---- STRATEGY D: Oriented 4-Line Hough Rectangle Detector ----
        addHoughQuadCandidates(gx, gy, gradMag, w, h, edgeP85, candidates)

        // Refine & score all candidates
        var bestQuad: Quad? = null
        var bestScore = -1.0

        for (raw in candidates) {
            val ordered = orderQuad(raw) ?: continue
            val rawScore = scoreQuad(ordered, rArr, gArr, bArr, gx, gy, gradMag, w, h, strongEdgeThr)
            if (rawScore > bestScore) {
                bestScore = rawScore
                bestQuad = ordered
            }

            // Refine each edge against actual perpendicular Sobel edges (recovers sharp corners on rounded ID cards!)
            val refined = refineQuadToEdges(ordered, gx, gy, gradMag, w, h, strongEdgeThr * 0.7f)
            if (refined != null) {
                val refOrd = orderQuad(refined)
                if (refOrd != null) {
                    val refScore = scoreQuad(refOrd, rArr, gArr, bArr, gx, gy, gradMag, w, h, strongEdgeThr)
                    if (refScore > bestScore) {
                        bestScore = refScore
                        bestQuad = refOrd
                    }
                }
            }
        }

        // Minimum confidence gate: require genuine boundary contrast/edges
        if (bestQuad == null || bestScore < 0.28) {
            return fallbackResult(w, h)
        }

        val q = bestQuad
        val normCorners = listOf(
            (q.tl.x / w).coerceIn(0.0, 1.0), (q.tl.y / h).coerceIn(0.0, 1.0),
            (q.tr.x / w).coerceIn(0.0, 1.0), (q.tr.y / h).coerceIn(0.0, 1.0),
            (q.br.x / w).coerceIn(0.0, 1.0), (q.br.y / h).coerceIn(0.0, 1.0),
            (q.bl.x / w).coerceIn(0.0, 1.0), (q.bl.y / h).coerceIn(0.0, 1.0)
        )

        val estAspect = estimateRectAspectRatio(q)
        return DetectionResult(
            corners = normCorners,
            detected = true,
            confidence = bestScore.coerceIn(0.0, 1.0),
            aspectRatio = estAspect
        )
    }

    private fun fallbackResult(w: Int, h: Int): DetectionResult {
        val ratio = if (h > 0) w.toDouble() / h.toDouble() else 1.0
        return DetectionResult(
            corners = listOf(0.05, 0.05, 0.95, 0.05, 0.95, 0.95, 0.05, 0.95),
            detected = false,
            confidence = 0.0,
            aspectRatio = ratio
        )
    }

    // ==================== STRATEGY A: BORDER FLOOD-FILL ====================

    private fun addBorderFloodCandidates(
        r: IntArray, g: IntArray, b: IntArray, gradMag: FloatArray,
        w: Int, h: Int, edgeBarrier: Float, out: MutableList<Quad>
    ) {
        // Sample border strip colors (12 representative clusters around the 4 outer edges)
        val borderSamples = ArrayList<IntArray>(64)
        val stepX = max(1, w / 16)
        val stepY = max(1, h / 16)
        for (x in 0 until w step stepX) {
            for (y in listOf(1, 3, h - 2, h - 4)) {
                val idx = y.coerceIn(0, h - 1) * w + x
                borderSamples.add(intArrayOf(r[idx], g[idx], b[idx]))
            }
        }
        for (y in 0 until h step stepY) {
            for (x in listOf(1, 3, w - 2, w - 4)) {
                val idx = y * w + x.coerceIn(0, w - 1)
                borderSamples.add(intArrayOf(r[idx], g[idx], b[idx]))
            }
        }

        // Quantize border samples into up to 10 distinct background color prototypes (handles wood grain, shadows, gradients!)
        val prototypes = ArrayList<IntArray>(10)
        for (s in borderSamples) {
            var merged = false
            for (p in prototypes) {
                val d = colorDist(s[0], s[1], s[2], p[0], p[1], p[2])
                if (d < 24.0) {
                    p[0] = (p[0] * 3 + s[0]) / 4
                    p[1] = (p[1] * 3 + s[1]) / 4
                    p[2] = (p[2] * 3 + s[2]) / 4
                    merged = true
                    break
                }
            }
            if (!merged && prototypes.size < 10) {
                prototypes.add(s.clone())
            }
        }
        if (prototypes.isEmpty()) return

        // Compute minimum perceptual color distance of every pixel to the background prototypes
        val n = w * h
        val distArr = FloatArray(n)
        val hist = IntArray(256)
        for (i in 0 until n) {
            val pr = r[i]; val pg = g[i]; val pb = b[i]
            var minD = 9999.0
            for (p in prototypes) {
                val d = colorDist(pr, pg, pb, p[0], p[1], p[2])
                if (d < minD) minD = d
            }
            val df = minD.toFloat()
            distArr[i] = df
            hist[df.toInt().coerceIn(0, 255)]++
        }

        // Compute adaptive thresholds from distance histogram
        val otsuDist = otsuThresholdFromHist(hist).toFloat().coerceIn(18f, 85f)
        val thresholds = floatArrayOf(
            (otsuDist * 0.72f).coerceIn(14f, 65f),
            otsuDist.coerceIn(22f, 90f)
        )

        val queue = IntArray(n)
        for (thr in thresholds) {
            val isBg = BooleanArray(n)
            var head = 0
            var tail = 0

            // Seed from all 4 image edges where color matches background
            for (x in 0 until w) {
                val top = x
                if (distArr[top] <= thr * 1.25f) { isBg[top] = true; queue[tail++] = top }
                val bot = (h - 1) * w + x
                if (!isBg[bot] && distArr[bot] <= thr * 1.25f) { isBg[bot] = true; queue[tail++] = bot }
            }
            for (y in 1 until h - 1) {
                val left = y * w
                if (!isBg[left] && distArr[left] <= thr * 1.25f) { isBg[left] = true; queue[tail++] = left }
                val right = y * w + (w - 1)
                if (!isBg[right] && distArr[right] <= thr * 1.25f) { isBg[right] = true; queue[tail++] = right }
            }

            // BFS flood-fill through background-like, non-strong-edge pixels
            while (head < tail) {
                val cur = queue[head++]
                val cx = cur % w
                val cy = cur / w
                val cR = r[cur]; val cG = g[cur]; val cB = b[cur]

                // 4-connected neighbors
                if (cx > 0) {
                    val nb = cur - 1
                    if (!isBg[nb] && gradMag[nb] < edgeBarrier &&
                        (distArr[nb] <= thr || colorDist(cR, cG, cB, r[nb], g[nb], b[nb]) < 11.0 && distArr[nb] <= thr * 1.35f)
                    ) {
                        isBg[nb] = true; queue[tail++] = nb
                    }
                }
                if (cx + 1 < w) {
                    val nb = cur + 1
                    if (!isBg[nb] && gradMag[nb] < edgeBarrier &&
                        (distArr[nb] <= thr || colorDist(cR, cG, cB, r[nb], g[nb], b[nb]) < 11.0 && distArr[nb] <= thr * 1.35f)
                    ) {
                        isBg[nb] = true; queue[tail++] = nb
                    }
                }
                if (cy > 0) {
                    val nb = cur - w
                    if (!isBg[nb] && gradMag[nb] < edgeBarrier &&
                        (distArr[nb] <= thr || colorDist(cR, cG, cB, r[nb], g[nb], b[nb]) < 11.0 && distArr[nb] <= thr * 1.35f)
                    ) {
                        isBg[nb] = true; queue[tail++] = nb
                    }
                }
                if (cy + 1 < h) {
                    val nb = cur + w
                    if (!isBg[nb] && gradMag[nb] < edgeBarrier &&
                        (distArr[nb] <= thr || colorDist(cR, cG, cB, r[nb], g[nb], b[nb]) < 11.0 && distArr[nb] <= thr * 1.35f)
                    ) {
                        isBg[nb] = true; queue[tail++] = nb
                    }
                }
            }

            // Everything NOT background is a solid foreground card/photo silhouette!
            val fg = BooleanArray(n) { !isBg[it] }
            extractQuadsFromMask(fg, w, h, out)
        }
    }

    // ==================== STRATEGY B: OTSU BRIGHT & DARK ====================

    private fun addOtsuCandidates(luma: IntArray, w: Int, h: Int, out: MutableList<Quad>) {
        val hist = IntArray(256)
        for (v in luma) hist[v.coerceIn(0, 255)]++
        val t = otsuThresholdFromHist(hist)

        val n = w * h
        for (brightFg in listOf(true, false)) {
            for (delta in listOf(0, if (brightFg) 14 else -14)) {
                val thr = (t + delta).coerceIn(20, 235)
                val rawMask = BooleanArray(n) { i ->
                    if (brightFg) luma[i] >= thr else luma[i] <= thr
                }
                // Fill interior holes via exterior flood fill on !rawMask
                val filled = fillMaskHoles(rawMask, w, h)
                extractQuadsFromMask(filled, w, h, out)
            }
        }
    }

    // ==================== STRATEGY C: CLOSED STRONG EDGES ====================

    private fun addClosedEdgeCandidates(
        gradMag: FloatArray, w: Int, h: Int, edgeThr: Float, out: MutableList<Quad>
    ) {
        val n = w * h
        val edges = BooleanArray(n) { gradMag[it] >= edgeThr }
        // Dilate edges by radius 2 to close tiny gaps / rounded corners
        val dilated = dilateMask(edges, w, h, 2)
        // Flood-fill outside from border through non-edge pixels
        val outside = BooleanArray(n)
        val queue = IntArray(n)
        var head = 0
        var tail = 0
        for (x in 0 until w) {
            if (!dilated[x]) { outside[x] = true; queue[tail++] = x }
            val bot = (h - 1) * w + x
            if (!dilated[bot] && !outside[bot]) { outside[bot] = true; queue[tail++] = bot }
        }
        for (y in 1 until h - 1) {
            val left = y * w
            if (!dilated[left] && !outside[left]) { outside[left] = true; queue[tail++] = left }
            val right = y * w + (w - 1)
            if (!dilated[right] && !outside[right]) { outside[right] = true; queue[tail++] = right }
        }
        while (head < tail) {
            val cur = queue[head++]
            val cx = cur % w; val cy = cur / w
            if (cx > 0 && !outside[cur - 1] && !dilated[cur - 1]) { outside[cur - 1] = true; queue[tail++] = cur - 1 }
            if (cx + 1 < w && !outside[cur + 1] && !dilated[cur + 1]) { outside[cur + 1] = true; queue[tail++] = cur + 1 }
            if (cy > 0 && !outside[cur - w] && !dilated[cur - w]) { outside[cur - w] = true; queue[tail++] = cur - w }
            if (cy + 1 < h && !outside[cur + w] && !dilated[cur + w]) { outside[cur + w] = true; queue[tail++] = cur + w }
        }
        val enclosed = BooleanArray(n) { !outside[it] }
        val eroded = erodeMask(enclosed, w, h, 2)
        extractQuadsFromMask(eroded, w, h, out)
    }

    // ==================== STRATEGY D: ORIENTED HOUGH 4-LINE RECTANGLE ====================

    private fun addHoughQuadCandidates(
        gx: FloatArray, gy: FloatArray, gradMag: FloatArray,
        w: Int, h: Int, edgeThr: Float, out: MutableList<Quad>
    ) {
        val thetaBins = 90 // 0..178 deg step 2 deg
        val diag = hypot(w.toDouble(), h.toDouble()).toInt() + 4
        val rhoStep = 2.0
        val rhoBins = (diag * 2 / rhoStep).toInt() + 4
        val rhoOffset = rhoBins / 2

        val cosT = DoubleArray(thetaBins)
        val sinT = DoubleArray(thetaBins)
        for (t in 0 until thetaBins) {
            val rad = t * 2.0 * PI / 180.0
            cosT[t] = cos(rad)
            sinT[t] = sin(rad)
        }

        val acc = FloatArray(thetaBins * rhoBins)
        val margin = 2
        for (y in margin until h - margin) {
            val row = y * w
            for (x in margin until w - margin) {
                val idx = row + x
                val mag = gradMag[idx]
                if (mag < edgeThr) continue

                // Gradient points perpendicular to edge -> normal angle theta in [0, pi)
                var deg = atan2(gy[idx].toDouble(), gx[idx].toDouble()) * 180.0 / PI
                if (deg < 0) deg += 180.0
                if (deg >= 180.0) deg -= 180.0
                val tCenter = ((deg / 2.0).roundToInt()) % thetaBins

                // Vote in tCenter and immediate neighbors (±2 deg) for robustness
                for (dt in -1..1) {
                    val tb = (tCenter + dt + thetaBins) % thetaBins
                    val rho = x * cosT[tb] + y * sinT[tb]
                    val rb = (rho / rhoStep).roundToInt() + rhoOffset
                    if (rb in 0 until rhoBins) {
                        val wt = if (dt == 0) mag else mag * 0.55f
                        acc[tb * rhoBins + rb] += wt
                    }
                }
            }
        }

        // Extract top non-max-suppressed peaks
        val peaks = ArrayList<HoughLine>(32)
        val peakUsed = BooleanArray(thetaBins * rhoBins)
        val maxPeaks = 24
        for (k in 0 until maxPeaks) {
            var bestV = 0f
            var bestT = -1
            var bestR = -1
            for (tb in 0 until thetaBins) {
                val base = tb * rhoBins
                for (rb in 0 until rhoBins) {
                    val v = acc[base + rb]
                    if (v > bestV && !peakUsed[base + rb]) {
                        bestV = v
                        bestT = tb
                        bestR = rb
                    }
                }
            }
            if (bestT < 0 || bestV < edgeThr * 14f) break

            val thetaRad = bestT * 2.0 * PI / 180.0
            val rhoVal = (bestR - rhoOffset) * rhoStep
            peaks.add(HoughLine(thetaRad, rhoVal, bestV.toDouble()))

            // Suppress neighborhood (±10 deg in theta, ±14px in rho)
            val suppressR = max(5, (min(w, h) * 0.045 / rhoStep).toInt())
            for (dt in -5..5) {
                val tb = (bestT + dt + thetaBins) % thetaBins
                val flip = (bestT + dt < 0 || bestT + dt >= thetaBins)
                val centerR = if (flip) (2 * rhoOffset - bestR) else bestR
                val base = tb * rhoBins
                for (dr in -suppressR..suppressR) {
                    val rb = centerR + dr
                    if (rb in 0 until rhoBins) peakUsed[base + rb] = true
                }
            }
        }
        if (peaks.size < 4) return

        // Partition peaks into two roughly orthogonal line families around dominant line angle
        val seedTheta = peaks[0].theta
        val familyA = ArrayList<HoughLine>()
        val familyB = ArrayList<HoughLine>()
        for (p in peaks) {
            val dAngle = angularDiffPi(p.theta, seedTheta)
            if (dAngle < 28.0 * PI / 180.0) {
                if (familyA.size < 7) familyA.add(p)
            } else if (abs(dAngle - PI / 2.0) < 28.0 * PI / 180.0) {
                if (familyB.size < 7) familyB.add(p)
            }
        }
        if (familyA.size < 2 || familyB.size < 2) return

        val minSep = min(w, h) * 0.14
        val aLines = familyA.map { LineEq(cos(it.theta), sin(it.theta), it.rho) }
        val bLines = familyB.map { LineEq(cos(it.theta), sin(it.theta), it.rho) }

        for (i in 0 until aLines.size) {
            for (j in i + 1 until aLines.size) {
                if (abs(familyA[i].rho - familyA[j].rho) < minSep &&
                    angularDiffPi(familyA[i].theta, familyA[j].theta) < 0.25
                ) continue
                for (p in 0 until bLines.size) {
                    for (q in p + 1 until bLines.size) {
                        if (abs(familyB[p].rho - familyB[q].rho) < minSep &&
                            angularDiffPi(familyB[p].theta, familyB[q].theta) < 0.25
                        ) continue

                        val c1 = intersectLines(aLines[i], bLines[p]) ?: continue
                        val c2 = intersectLines(aLines[i], bLines[q]) ?: continue
                        val c3 = intersectLines(aLines[j], bLines[q]) ?: continue
                        val c4 = intersectLines(aLines[j], bLines[p]) ?: continue

                        val pts = listOf(c1, c2, c3, c4)
                        val pad = max(w, h) * 0.04
                        if (pts.any { it.x < -pad || it.x > w + pad || it.y < -pad || it.y > h + pad }) {
                            continue
                        }
                        val clamped = pts.map {
                            Pt(it.x.coerceIn(0.0, w.toDouble()), it.y.coerceIn(0.0, h.toDouble()))
                        }
                        val ord = orderQuad(Quad(clamped[0], clamped[1], clamped[2], clamped[3])) ?: continue
                        out.add(ord)
                    }
                }
            }
        }
    }

    // ==================== CONNECTED COMPONENTS -> CONVEX HULL -> 4-CORNER QUAD ====================

    private fun extractQuadsFromMask(
        mask: BooleanArray, w: Int, h: Int, out: MutableList<Quad>
    ) {
        val n = w * h
        val visited = BooleanArray(n)
        val queue = IntArray(n)
        val imgArea = n.toDouble()
        val minArea = (imgArea * 0.045).toInt()
        val maxArea = (imgArea * 0.95).toInt()

        val topComps = ArrayList<Pair<Int, List<Pt>>>(4)

        for (i in 0 until n) {
            if (!mask[i] || visited[i]) continue
            var head = 0
            var tail = 0
            visited[i] = true
            queue[tail++] = i

            var borderTouches = 0
            val boundary = ArrayList<Pt>(512)

            while (head < tail) {
                val cur = queue[head++]
                val cx = cur % w
                val cy = cur / w
                if (cx == 0 || cx == w - 1 || cy == 0 || cy == h - 1) borderTouches++

                var isEdge = (cx == 0 || cx == w - 1 || cy == 0 || cy == h - 1)
                if (cx > 0) {
                    val nb = cur - 1
                    if (mask[nb]) {
                        if (!visited[nb]) { visited[nb] = true; queue[tail++] = nb }
                    } else isEdge = true
                }
                if (cx + 1 < w) {
                    val nb = cur + 1
                    if (mask[nb]) {
                        if (!visited[nb]) { visited[nb] = true; queue[tail++] = nb }
                    } else isEdge = true
                }
                if (cy > 0) {
                    val nb = cur - w
                    if (mask[nb]) {
                        if (!visited[nb]) { visited[nb] = true; queue[tail++] = nb }
                    } else isEdge = true
                }
                if (cy + 1 < h) {
                    val nb = cur + w
                    if (mask[nb]) {
                        if (!visited[nb]) { visited[nb] = true; queue[tail++] = nb }
                    } else isEdge = true
                }
                if (isEdge) {
                    boundary.add(Pt(cx.toDouble(), cy.toDouble()))
                }
            }

            val area = tail
            if (area < minArea || area > maxArea) continue
            // Reject background wrap-around components touching >60% of the image perimeter
            val perim = 2 * (w + h)
            if (borderTouches > perim * 0.62) continue

            topComps.add(Pair(area, boundary))
        }

        topComps.sortByDescending { it.first }
        for (cIdx in 0 until min(2, topComps.size)) {
            val boundary = topComps[cIdx].second
            if (boundary.size < 16) continue
            val hull = convexHull(boundary)
            if (hull.size < 4) continue

            // Method 1: Iterative smallest-triangle vertex reduction to 4 corners
            reduceHullToQuad(hull)?.let { orderQuad(it)?.let { q -> out.add(q) } }

            // Method 2: Merge collinear hull edges -> intersect 4 longest edges (great for rounded ID cards!)
            fourLongestEdgesQuad(hull, w, h)?.let { orderQuad(it)?.let { q -> out.add(q) } }
        }
    }

    /** Andrew's Monotone Chain Convex Hull in CCW order. */
    private fun convexHull(points: List<Pt>): List<Pt> {
        val sorted = points.sortedWith(compareBy<Pt>({ it.x }, { it.y }))
        if (sorted.size <= 3) return sorted
        val lower = ArrayList<Pt>()
        for (p in sorted) {
            while (lower.size >= 2 && cross(lower[lower.size - 2], lower[lower.size - 1], p) <= 0.0) {
                lower.removeAt(lower.size - 1)
            }
            lower.add(p)
        }
        val upper = ArrayList<Pt>()
        for (i in sorted.size - 1 downTo 0) {
            val p = sorted[i]
            while (upper.size >= 2 && cross(upper[upper.size - 2], upper[upper.size - 1], p) <= 0.0) {
                upper.removeAt(upper.size - 1)
            }
            upper.add(p)
        }
        lower.removeAt(lower.size - 1)
        upper.removeAt(upper.size - 1)
        lower.addAll(upper)
        return lower
    }

    /** Reduces a convex polygon to 4 corners by iteratively dropping the vertex with minimum lost triangle area. */
    private fun reduceHullToQuad(hull: List<Pt>): Quad? {
        if (hull.size < 4) return null
        val poly = ArrayList(hull)
        while (poly.size > 4) {
            var minArea = Double.POSITIVE_INFINITY
            var minIdx = 0
            val m = poly.size
            for (i in 0 until m) {
                val prev = poly[(i - 1 + m) % m]
                val curr = poly[i]
                val next = poly[(i + 1) % m]
                val triArea = abs(cross(prev, curr, next)) * 0.5
                if (triArea < minArea) {
                    minArea = triArea
                    minIdx = i
                }
            }
            poly.removeAt(minIdx)
        }
        return Quad(poly[0], poly[1], poly[2], poly[3])
    }

    /**
     * Merges near-collinear hull segments, picks the 4 longest edges in cyclic order,
     * and intersects them to recover exact corners even on rounded-corner ID/business cards!
     */
    private fun fourLongestEdgesQuad(hull: List<Pt>, w: Int, h: Int): Quad? {
        val m = hull.size
        if (m < 4) return null

        val rawSegs = ArrayList<HullSeg>(m)
        for (i in 0 until m) {
            val a = hull[i]
            val b = hull[(i + 1) % m]
            val dx = b.x - a.x
            val dy = b.y - a.y
            val len = hypot(dx, dy)
            if (len < 1.5) continue
            rawSegs.add(HullSeg(a, b, len, atan2(dy, dx), i))
        }
        if (rawSegs.size < 4) return null

        // Merge consecutive near-collinear edges (< 12 degrees)
        val merged = ArrayList<HullSeg>()
        var cur = rawSegs[0]
        for (i in 1 until rawSegs.size) {
            val nxt = rawSegs[i]
            val dAng = abs(atan2(sin(nxt.angle - cur.angle), cos(nxt.angle - cur.angle)))
            if (dAng < 12.0 * PI / 180.0) {
                val newLen = hypot(nxt.p2.x - cur.p1.x, nxt.p2.y - cur.p1.y)
                cur = HullSeg(cur.p1, nxt.p2, newLen, atan2(nxt.p2.y - cur.p1.y, nxt.p2.x - cur.p1.x), cur.idx)
            } else {
                merged.add(cur)
                cur = nxt
            }
        }
        merged.add(cur)
        // Wrap-around merge: if last and first segments are collinear, merge them!
        if (merged.size > 4) {
            val first = merged.first()
            val last = merged.last()
            val dAng = abs(atan2(sin(first.angle - last.angle), cos(first.angle - last.angle)))
            if (dAng < 12.0 * PI / 180.0) {
                val newLen = hypot(first.p2.x - last.p1.x, first.p2.y - last.p1.y)
                merged[0] = HullSeg(
                    last.p1,
                    first.p2,
                    newLen,
                    atan2(first.p2.y - last.p1.y, first.p2.x - last.p1.x),
                    first.idx
                )
                merged.removeAt(merged.size - 1)
            }
        }
        if (merged.size < 4) return null

        // Pick top 4 longest edges with distinct directions, then restore cyclic order
        val top4 = merged.sortedByDescending { it.len }.take(4).sortedBy { it.idx }
        val lines = top4.map { lineFromTwoPts(it.p1, it.p2) ?: return null }

        val corners = ArrayList<Pt>(4)
        val pad = max(w, h) * 0.08
        for (i in 0 until 4) {
            val pt = intersectLines(lines[i], lines[(i + 1) % 4]) ?: return null
            if (pt.x < -pad || pt.x > w + pad || pt.y < -pad || pt.y > h + pad) return null
            corners.add(Pt(pt.x.coerceIn(0.0, w.toDouble()), pt.y.coerceIn(0.0, h.toDouble())))
        }
        return Quad(corners[0], corners[1], corners[2], corners[3])
    }

    // ==================== SUB-PIXEL EDGE-SNAP REFINEMENT ====================

    private fun refineQuadToEdges(
        quad: Quad, gx: FloatArray, gy: FloatArray, gradMag: FloatArray,
        w: Int, h: Int, minGrad: Float
    ): Quad? {
        val pts = quad.asList()
        val refinedLines = arrayOfNulls<LineEq>(4)

        for (e in 0 until 4) {
            val p1 = pts[e]
            val p2 = pts[(e + 1) % 4]
            val dx = p2.x - p1.x
            val dy = p2.y - p1.y
            val len = hypot(dx, dy)
            if (len < 16.0) return null

            // Unit normal perpendicular to edge
            val nx = -dy / len
            val ny = dx / len
            val searchR = (min(w, h) * 0.032).roundToInt().coerceIn(4, 10)

            val samples = ArrayList<Triple<Double, Double, Double>>(28) // x, y, weight
            val offsets = ArrayList<Double>(28)
            val nSteps = 26
            for (s in 0 until nSteps) {
                val t = 0.12 + 0.76 * (s.toDouble() / (nSteps - 1))
                val bx = p1.x + dx * t
                val by = p1.y + dy * t

                var bestScore = minGrad.toDouble()
                var bestD = 0
                var found = false
                for (d in -searchR..searchR) {
                    val sx = (bx + nx * d).roundToInt()
                    val sy = (by + ny * d).roundToInt()
                    if (sx !in 1 until w - 1 || sy !in 1 until h - 1) continue
                    val idx = sy * w + sx
                    // Directional gradient perpendicular to this edge!
                    val dirG = abs(gx[idx] * nx + gy[idx] * ny)
                    if (dirG > bestScore) {
                        bestScore = dirG
                        bestD = d
                        found = true
                    }
                }
                if (found) {
                    samples.add(Triple(bx + nx * bestD, by + ny * bestD, bestScore))
                    offsets.add(bestD.toDouble())
                }
            }

            if (samples.size < 8) {
                refinedLines[e] = lineFromTwoPts(p1, p2) ?: return null
                continue
            }

            // Reject outlier samples far from the median normal offset
            val sortedOff = offsets.sorted()
            val med = sortedOff[sortedOff.size / 2]
            val inliers = ArrayList<Triple<Double, Double, Double>>(samples.size)
            for (i in samples.indices) {
                if (abs(offsets[i] - med) <= 3.5) {
                    inliers.add(samples[i])
                }
            }
            if (inliers.size < 6) {
                refinedLines[e] = lineFromTwoPts(p1, p2) ?: return null
                continue
            }

            // Fit weighted least-squares line to inliers (2D PCA minor eigenvector)
            val fitted = fitWeightedLine(inliers) ?: lineFromTwoPts(p1, p2) ?: return null
            // Ensure fitted line didn't tilt wildly (> 14 deg) from original edge
            val origLine = lineFromTwoPts(p1, p2) ?: return null
            val dot = abs(fitted.a * origLine.a + fitted.b * origLine.b)
            refinedLines[e] = if (dot > 0.965) fitted else origLine
        }

        val lTop = refinedLines[0] ?: return null
        val lRight = refinedLines[1] ?: return null
        val lBot = refinedLines[2] ?: return null
        val lLeft = refinedLines[3] ?: return null

        val tl = intersectLines(lLeft, lTop) ?: return null
        val tr = intersectLines(lTop, lRight) ?: return null
        val br = intersectLines(lRight, lBot) ?: return null
        val bl = intersectLines(lBot, lLeft) ?: return null

        val pad = max(w, h) * 0.03
        for (c in listOf(tl, tr, br, bl)) {
            if (c.x < -pad || c.x > w + pad || c.y < -pad || c.y > h + pad) return null
        }

        return Quad(
            Pt(tl.x.coerceIn(0.0, w.toDouble()), tl.y.coerceIn(0.0, h.toDouble())),
            Pt(tr.x.coerceIn(0.0, w.toDouble()), tr.y.coerceIn(0.0, h.toDouble())),
            Pt(br.x.coerceIn(0.0, w.toDouble()), br.y.coerceIn(0.0, h.toDouble())),
            Pt(bl.x.coerceIn(0.0, w.toDouble()), bl.y.coerceIn(0.0, h.toDouble()))
        )
    }

    // ==================== UNIFIED CANDIDATE SCORING ====================

    private fun scoreQuad(
        q: Quad, r: IntArray, g: IntArray, b: IntArray,
        gx: FloatArray, gy: FloatArray, gradMag: FloatArray,
        w: Int, h: Int, strongEdgeThr: Float
    ): Double {
        val pts = q.asList()

        // 1. Strict convexity check (all cross products same sign)
        var sign = 0.0
        for (i in 0 until 4) {
            val c = cross(pts[i], pts[(i + 1) % 4], pts[(i + 2) % 4])
            if (abs(c) < 1e-3) return -1.0
            if (sign == 0.0) sign = c else if (sign * c < 0) return -1.0
        }

        // 2. Area check (4.5% .. 95% of image — allows both small ID cards & full A4 pages!)
        val area = quadArea(q)
        val areaFrac = area / (w.toDouble() * h.toDouble())
        if (areaFrac < 0.045 || areaFrac > 0.955) return -1.0

        // 3. Side lengths & perspective foreshortening ratio check
        val lens = DoubleArray(4)
        val minAllowedSide = min(w, h) * 0.11
        for (i in 0 until 4) {
            lens[i] = hypot(pts[(i + 1) % 4].x - pts[i].x, pts[(i + 1) % 4].y - pts[i].y)
            if (lens[i] < minAllowedSide) return -1.0
        }
        val ratioH = lens[0] / max(1.0, lens[2])
        val ratioV = lens[1] / max(1.0, lens[3])
        if (ratioH !in 0.45..2.22 || ratioV !in 0.45..2.22) return -1.0

        // 4. Interior angle check (48° .. 132°)
        var angleScore = 0.0
        for (i in 0 until 4) {
            val prev = pts[(i + 3) % 4]
            val curr = pts[i]
            val next = pts[(i + 1) % 4]
            val v1x = prev.x - curr.x; val v1y = prev.y - curr.y
            val v2x = next.x - curr.x; val v2y = next.y - curr.y
            val l1 = hypot(v1x, v1y); val l2 = hypot(v2x, v2y)
            if (l1 < 1e-3 || l2 < 1e-3) return -1.0
            val cosA = ((v1x * v2x + v1y * v2y) / (l1 * l2)).coerceIn(-1.0, 1.0)
            val deg = acos(cosA) * 180.0 / PI
            if (deg < 48.0 || deg > 132.0) return -1.0
            angleScore += (1.0 - abs(deg - 90.0) / 45.0).coerceIn(0.0, 1.0)
        }
        angleScore /= 4.0

        // Compute quad centroid for guaranteed inward/outward normal orientation
        val cx = (q.tl.x + q.tr.x + q.br.x + q.bl.x) * 0.25
        val cy = (q.tl.y + q.tr.y + q.br.y + q.bl.y) * 0.25

        // 5. Directional Edge Support & Inside-vs-Outside Color Contrast along all 4 sides!
        val sideSupports = DoubleArray(4)
        val sideEdgeStr = DoubleArray(4)
        val sideContrast = DoubleArray(4)
        var frameEdgeCount = 0

        for (e in 0 until 4) {
            val p1 = pts[e]
            val p2 = pts[(e + 1) % 4]
            val dx = p2.x - p1.x
            val dy = p2.y - p1.y
            val len = lens[e]
            var nx = -dy / len
            var ny = dx / len
            // Orient (nx, ny) pointing OUTWARD from quad centroid
            val midX = (p1.x + p2.x) * 0.5
            val midY = (p1.y + p2.y) * 0.5
            if (nx * (midX - cx) + ny * (midY - cy) < 0) {
                nx = -nx; ny = -ny
            }

            // Check if this entire side sits literally on the image outer border
            val onBorder = (p1.x < 3 && p2.x < 3) || (p1.x > w - 4 && p2.x > w - 4) ||
                    (p1.y < 3 && p2.y < 3) || (p1.y > h - 4 && p2.y > h - 4)
            if (onBorder) frameEdgeCount++

            val nSamples = 24
            var hits = 0
            var edgeSum = 0.0
            var contrastSum = 0.0
            var contrastValid = 0

            for (s in 0 until nSamples) {
                val t = 0.10 + 0.80 * (s.toDouble() / (nSamples - 1))
                val px = p1.x + dx * t
                val py = p1.y + dy * t

                var bestDirG = 0.0
                for (d in -2..2) {
                    val sx = (px + nx * d).roundToInt()
                    val sy = (py + ny * d).roundToInt()
                    if (sx in 1 until w - 1 && sy in 1 until h - 1) {
                        val idx = sy * w + sx
                        val dg = abs(gx[idx] * nx + gy[idx] * ny)
                        if (dg > bestDirG) bestDirG = dg
                    }
                }
                if (bestDirG >= strongEdgeThr) hits++
                edgeSum += (bestDirG / max(18.0, strongEdgeThr * 2.2)).coerceIn(0.0, 1.4)

                // Color contrast between 4px INSIDE and 6px OUTSIDE
                val ix = (px - nx * 4.5).roundToInt()
                val iy = (py - ny * 4.5).roundToInt()
                val ox = (px + nx * 6.5).roundToInt()
                val oy = (py + ny * 6.5).roundToInt()
                if (ix in 0 until w && iy in 0 until h && ox in 0 until w && oy in 0 until h) {
                    val ii = iy * w + ix
                    val oi = oy * w + ox
                    val cd = colorDist(r[ii], g[ii], b[ii], r[oi], g[oi], b[oi])
                    contrastSum += (cd / 55.0).coerceIn(0.0, 1.3)
                    contrastValid++
                }
            }

            sideSupports[e] = hits.toDouble() / nSamples
            sideEdgeStr[e] = edgeSum / nSamples
            sideContrast[e] = if (contrastValid > 0) contrastSum / contrastValid else 0.0
        }

        // Penalize trivial whole-image-border boxes
        if (frameEdgeCount >= 4) return -1.0

        val avgSupport = sideSupports.average()
        val minSupport = sideSupports.minOrNull() ?: 0.0
        val avgEdge = sideEdgeStr.average()
        val avgContrast = sideContrast.average()
        val minContrast = sideContrast.minOrNull() ?: 0.0

        // Require at least 3 sides with real edge/contrast support (allows 1 side to be slightly occluded by a hand/shadow)
        val goodSides = (0 until 4).count { sideSupports[it] >= 0.25 || sideContrast[it] >= 0.35 }
        if (goodSides < 3) return -1.0

        // Gently reward larger area so the FULL ID card always beats an inner passport photo box!
        val areaWeight = areaFrac.pow(0.28).coerceIn(0.45, 1.0)
        val borderPenalty = when (frameEdgeCount) {
            3 -> 0.72
            2 -> 0.88
            else -> 1.0
        }

        val rawScore = (
            avgSupport * 0.34 +
            minSupport * 0.14 +
            avgEdge.coerceAtMost(1.1) * 0.16 +
            avgContrast.coerceAtMost(1.1) * 0.18 +
            minContrast.coerceAtMost(1.0) * 0.08 +
            angleScore * 0.10
        ) * (0.68 + 0.32 * areaWeight) * borderPenalty

        return rawScore
    }

    // ==================== GEOMETRY & IMAGE HELPERS ====================

    private fun orderQuad(q: Quad): Quad? {
        val pts = q.asList()
        // Sum (x+y): smallest = TL, largest = BR; Diff (y-x): smallest = TR, largest = BL
        val cx = pts.sumOf { it.x } * 0.25
        val cy = pts.sumOf { it.y } * 0.25
        // Sort clockwise around centroid starting from top-left quadrant
        val sorted = pts.sortedBy { atan2(it.y - cy, it.x - cx) }
        // Find index with smallest (x + y) -> TL
        var tlIdx = 0
        var minSum = Double.POSITIVE_INFINITY
        for (i in 0 until 4) {
            val s = sorted[i].x + sorted[i].y
            if (s < minSum) {
                minSum = s
                tlIdx = i
            }
        }
        val tl = sorted[tlIdx]
        val tr = sorted[(tlIdx + 1) % 4]
        val br = sorted[(tlIdx + 2) % 4]
        val bl = sorted[(tlIdx + 3) % 4]
        // Verify TL->TR->BR->BL is clockwise in image coords (positive cross product)
        return if (cross(tl, tr, br) > 0) Quad(tl, tr, br, bl) else Quad(tl, bl, br, tr)
    }

    private fun estimateRectAspectRatio(q: Quad): Double {
        val topW = hypot(q.tr.x - q.tl.x, q.tr.y - q.tl.y)
        val botW = hypot(q.br.x - q.bl.x, q.br.y - q.bl.y)
        val leftH = hypot(q.bl.x - q.tl.x, q.bl.y - q.tl.y)
        val rightH = hypot(q.br.x - q.tr.x, q.br.y - q.tr.y)
        val w = max(topW, botW)
        val h = max(leftH, rightH)
        return if (h > 1e-3) (w / h).coerceIn(0.25, 4.0) else 1.0
    }

    private fun cross(o: Pt, a: Pt, b: Pt): Double =
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)

    private fun quadArea(q: Quad): Double =
        (abs(cross(q.tl, q.tr, q.br)) + abs(cross(q.tl, q.br, q.bl))) * 0.5

    private fun lineFromTwoPts(p1: Pt, p2: Pt): LineEq? {
        val dx = p2.x - p1.x
        val dy = p2.y - p1.y
        val len = hypot(dx, dy)
        if (len < 1e-6) return null
        val a = -dy / len
        val b = dx / len
        val c = a * p1.x + b * p1.y
        return LineEq(a, b, c)
    }

    private fun intersectLines(l1: LineEq, l2: LineEq): Pt? {
        val det = l1.a * l2.b - l2.a * l1.b
        if (abs(det) < 1e-4) return null
        val x = (l1.c * l2.b - l2.c * l1.b) / det
        val y = (l1.a * l2.c - l2.a * l1.c) / det
        if (!x.isFinite() || !y.isFinite()) return null
        return Pt(x, y)
    }

    private fun fitWeightedLine(pts: List<Triple<Double, Double, Double>>): LineEq? {
        var sw = 0.0; var mx = 0.0; var my = 0.0
        for ((x, y, w) in pts) { sw += w; mx += x * w; my += y * w }
        if (sw < 1e-6) return null
        mx /= sw; my /= sw
        var sxx = 0.0; var syy = 0.0; var sxy = 0.0
        for ((x, y, w) in pts) {
            val dx = x - mx; val dy = y - my
            sxx += w * dx * dx
            syy += w * dy * dy
            sxy += w * dx * dy
        }
        // Normal vector is eigenvector of smallest eigenvalue of 2x2 covariance matrix
        val theta = 0.5 * atan2(2.0 * sxy, sxx - syy)
        val a = -sin(theta)
        val b = cos(theta)
        val c = a * mx + b * my
        return LineEq(a, b, c)
    }

    private fun angularDiffPi(a: Double, b: Double): Double {
        var d = abs(a - b) % PI
        if (d > PI / 2.0) d = PI - d
        return d
    }

    private fun colorDist(r1: Int, g1: Int, b1: Int, r2: Int, g2: Int, b2: Int): Double {
        val dr = r1 - r2
        val dg = g1 - g2
        val db = b1 - b2
        return sqrt(dr * dr * 0.30 + dg * dg * 0.59 + db * db * 0.11) * 1.732
    }

    private fun boxBlur3x3(src: IntArray, w: Int, h: Int): IntArray {
        val out = IntArray(w * h)
        for (y in 0 until h) {
            val y0 = max(0, y - 1) * w
            val y1 = y * w
            val y2 = min(h - 1, y + 1) * w
            for (x in 0 until w) {
                val x0 = max(0, x - 1)
                val x2 = min(w - 1, x + 1)
                val sum = src[y0 + x0] + src[y0 + x] + src[y0 + x2] +
                        src[y1 + x0] + src[y1 + x] + src[y1 + x2] +
                        src[y2 + x0] + src[y2 + x] + src[y2 + x2]
                out[y1 + x] = sum / 9
            }
        }
        return out
    }

    private fun fillMaskHoles(mask: BooleanArray, w: Int, h: Int): BooleanArray {
        val n = w * h
        val outside = BooleanArray(n)
        val queue = IntArray(n)
        var head = 0
        var tail = 0
        for (x in 0 until w) {
            if (!mask[x]) { outside[x] = true; queue[tail++] = x }
            val bot = (h - 1) * w + x
            if (!mask[bot] && !outside[bot]) { outside[bot] = true; queue[tail++] = bot }
        }
        for (y in 1 until h - 1) {
            val left = y * w
            if (!mask[left] && !outside[left]) { outside[left] = true; queue[tail++] = left }
            val right = y * w + (w - 1)
            if (!mask[right] && !outside[right]) { outside[right] = true; queue[tail++] = right }
        }
        while (head < tail) {
            val cur = queue[head++]
            val cx = cur % w; val cy = cur / w
            if (cx > 0 && !outside[cur - 1] && !mask[cur - 1]) { outside[cur - 1] = true; queue[tail++] = cur - 1 }
            if (cx + 1 < w && !outside[cur + 1] && !mask[cur + 1]) { outside[cur + 1] = true; queue[tail++] = cur + 1 }
            if (cy > 0 && !outside[cur - w] && !mask[cur - w]) { outside[cur - w] = true; queue[tail++] = cur - w }
            if (cy + 1 < h && !outside[cur + w] && !mask[cur + w]) { outside[cur + w] = true; queue[tail++] = cur + w }
        }
        return BooleanArray(n) { !outside[it] }
    }

    private fun dilateMask(src: BooleanArray, w: Int, h: Int, r: Int): BooleanArray {
        val tmp = BooleanArray(w * h)
        for (y in 0 until h) {
            val row = y * w
            for (x in 0 until w) {
                var hit = false
                for (dx in -r..r) {
                    val nx = x + dx
                    if (nx in 0 until w && src[row + nx]) { hit = true; break }
                }
                tmp[row + x] = hit
            }
        }
        val out = BooleanArray(w * h)
        for (y in 0 until h) {
            val row = y * w
            for (x in 0 until w) {
                var hit = false
                for (dy in -r..r) {
                    val ny = y + dy
                    if (ny in 0 until h && tmp[ny * w + x]) { hit = true; break }
                }
                out[row + x] = hit
            }
        }
        return out
    }

    private fun erodeMask(src: BooleanArray, w: Int, h: Int, r: Int): BooleanArray {
        val tmp = BooleanArray(w * h)
        for (y in 0 until h) {
            val row = y * w
            for (x in 0 until w) {
                var all = true
                for (dx in -r..r) {
                    val nx = x + dx
                    if (nx !in 0 until w || !src[row + nx]) { all = false; break }
                }
                tmp[row + x] = all
            }
        }
        val out = BooleanArray(w * h)
        for (y in 0 until h) {
            val row = y * w
            for (x in 0 until w) {
                var all = true
                for (dy in -r..r) {
                    val ny = y + dy
                    if (ny !in 0 until h || !tmp[ny * w + x]) { all = false; break }
                }
                out[row + x] = all
            }
        }
        return out
    }

    private fun percentileFromHist(hist: IntArray, p: Float): Float {
        var total = 0L
        for (c in hist) total += c
        val target = (total * p).toLong()
        var acc = 0L
        for (i in hist.indices) {
            acc += hist[i]
            if (acc >= target) return i.toFloat()
        }
        return 20f
    }

    private fun otsuThresholdFromHist(hist: IntArray): Int {
        var total = 0L
        var sumAll = 0.0
        for (i in 0 until 256) {
            total += hist[i]
            sumAll += i.toDouble() * hist[i]
        }
        if (total == 0L) return 128

        var sumB = 0.0
        var wB = 0L
        var maxBetween = -1.0
        var bestT = 128

        for (t in 0 until 256) {
            wB += hist[t]
            if (wB == 0L) continue
            val wF = total - wB
            if (wF == 0L) break
            sumB += t.toDouble() * hist[t]
            val mB = sumB / wB
            val mF = (sumAll - sumB) / wF
            val between = wB.toDouble() * wF.toDouble() * (mB - mF) * (mB - mF)
            if (between > maxBetween) {
                maxBetween = between
                bestT = t
            }
        }
        return bestT
    }
}
