package com.pixora.app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.pdf.PdfDocument
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.OpenableColumns
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Signature warda editor Floating Quick-Tools Share Overlay:
 * Floats cleanly OVER WhatsApp, Gallery, Files, Telegram, or Chrome when sharing/editing
 * images, PDFs, documents (DOCX/TXT/MD/HTML), or ZIP archives — offering instant offline
 * compression, format conversion, PDF tools, ZIP pack/extract, AND 1-tap deep-link launch
 * straight into warda editor's Design Studio, 4x6 Photo Maker, Scanner, AI Cutout, or HD Enhancer!
 */
class QuickShareActivity : Activity() {

    companion object {
        const val EXTRA_WARDA_ACTION = "warda_quick_action"
        const val EXTRA_WARDA_PATHS = "warda_quick_paths"
    }

    private data class StagedFile(
        val file: File,
        val displayName: String,
        val kind: String // image | pdf | doc | zip | warda | other
    )

    private val stagedFiles = ArrayList<StagedFile>()
    private var selectedImgFormat = "jpg"
    private var selectedQuality = 88
    private var isDark = false

    private lateinit var bodyContainer: LinearLayout
    private lateinit var headerSubtitle: TextView
    private lateinit var statusBox: LinearLayout
    private lateinit var statusProgress: ProgressBar
    private lateinit var statusLabel: TextView
    private lateinit var resultBox: LinearLayout

    // Palette matching warda editor's signature Royal Violet identity
    private val colViolet = Color.parseColor("#7C3AED")
    private val colVioletDark = Color.parseColor("#5B21B6")
    private val colOrchid = Color.parseColor("#A855F7")
    private val colGreen = Color.parseColor("#10B981")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        isDark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES

        buildFloatingUi()
        stageIncomingIntent(intent)
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics)
            .roundToInt()

    private fun bgCard(): Int = if (isDark) Color.parseColor("#1E1B2B") else Color.WHITE
    private fun bgChip(): Int = if (isDark) Color.parseColor("#2A253D") else Color.parseColor("#F3EEFF")
    private fun bgSubtle(): Int = if (isDark) Color.parseColor("#252136") else Color.parseColor("#F8F6FE")
    private fun txtMain(): Int = if (isDark) Color.parseColor("#F6F4FB") else Color.parseColor("#1A1625")
    private fun txtMuted(): Int = if (isDark) Color.parseColor("#A49EB8") else Color.parseColor("#6B657E")
    private fun colBorder(): Int = if (isDark) Color.parseColor("#383152") else Color.parseColor("#E6DDF7")

    private fun buildFloatingUi() {
        val root = FrameLayout(this).apply {
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            setBackgroundColor(Color.TRANSPARENT)
            setOnClickListener { finish() }
        }

        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            val lp = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
            lp.setMargins(dp(10), dp(48), dp(10), dp(12))
            layoutParams = lp
            background = GradientDrawable().apply {
                setColor(bgCard())
                cornerRadius = dp(26).toFloat()
                setStroke(dp(1), colBorder())
            }
            elevation = dp(18).toFloat()
            isClickable = true
            isFocusable = true
        }

        // Top drag pill
        val pill = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(42), dp(4)).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                topMargin = dp(10)
                bottomMargin = dp(8)
            }
            background = GradientDrawable().apply {
                setColor(if (isDark) Color.parseColor("#4B4468") else Color.parseColor("#D8CEF0"))
                cornerRadius = dp(99).toFloat()
            }
        }
        sheet.addView(pill)

        // Signature Royal Violet Header Banner
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(12))
            val lp = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            lp.setMargins(dp(12), 0, dp(12), dp(10))
            layoutParams = lp
            background = GradientDrawable(
                GradientDrawable.Orientation.RIGHT_LEFT,
                intArrayOf(colVioletDark, colViolet, colOrchid)
            ).apply {
                cornerRadius = dp(18).toFloat()
            }
        }

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val titleTv = TextView(this).apply {
            text = "warda editor  •  أدوات سريعة ✨"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15.5f)
            setTypeface(null, Typeface.BOLD)
        }
        headerSubtitle = TextView(this).apply {
            text = "جاري تجهيز الملفات..."
            setTextColor(Color.parseColor("#EDE9FE"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        titleCol.addView(titleTv)
        titleCol.addView(headerSubtitle)

        val closeBtn = TextView(this).apply {
            text = "✕"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#33FFFFFF"))
                shape = GradientDrawable.OVAL
            }
            setOnClickListener { finish() }
        }
        header.addView(titleCol)
        header.addView(closeBtn)
        sheet.addView(header)

        // Scrollable action area (bounded max height so sheet floats nicely)
        val maxH = (resources.displayMetrics.heightPixels * 0.72f).roundToInt()
        val scroll = ScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            isVerticalScrollBarEnabled = false
        }

        val inner = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), 0, dp(14), dp(16))
        }

        // Progress box (hidden by default)
        statusBox = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), dp(12), dp(14), dp(12))
            visibility = View.GONE
            background = GradientDrawable().apply {
                setColor(bgChip())
                cornerRadius = dp(14).toFloat()
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(10) }
        }
        statusProgress = ProgressBar(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(22), dp(22)).apply {
                marginEnd = dp(10)
            }
        }
        statusLabel = TextView(this).apply {
            setTextColor(txtMain())
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(null, Typeface.BOLD)
        }
        statusBox.addView(statusProgress)
        statusBox.addView(statusLabel)
        inner.addView(statusBox)

        // Live result box (hidden until an action finishes)
        resultBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(dp(14), dp(12), dp(14), dp(12))
            background = GradientDrawable().apply {
                setColor(if (isDark) Color.parseColor("#1B332A") else Color.parseColor("#ECFDF5"))
                cornerRadius = dp(16).toFloat()
                setStroke(dp(1), colGreen)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(12) }
        }
        inner.addView(resultBox)

        bodyContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }
        inner.addView(bodyContainer)

        scroll.addView(inner)
        sheet.addView(scroll)

        // Limit total height gracefully
        sheet.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
            if (v.height > maxH) {
                val lp = v.layoutParams
                lp.height = maxH
                v.layoutParams = lp
            }
        }

        root.addView(sheet)
        setContentView(root)
    }

    private fun stageIncomingIntent(intent: Intent?) {
        if (intent == null) {
            finish()
            return
        }
        setBusy(true, "جاري استلام الملفات...")
        Thread {
            val uris = extractUris(intent)
            val staged = ArrayList<StagedFile>()
            for (u in uris) {
                copyUriToStage(u, intent.type)?.let { staged.add(it) }
            }
            runOnUiThread {
                setBusy(false, "")
                if (staged.isEmpty()) {
                    Toast.makeText(this, "تعذّر قراءة الملف المشترك", Toast.LENGTH_SHORT).show()
                    finish()
                    return@runOnUiThread
                }
                // Direct handoff for portable .warda project files
                if (staged.size == 1 && staged[0].kind == "warda") {
                    launchMainApp("open_warda", listOf(staged[0].file.absolutePath))
                    return@runOnUiThread
                }
                stagedFiles.clear()
                stagedFiles.addAll(staged)
                renderActionsForStaged()
            }
        }.start()
    }

    private fun extractUris(intent: Intent): List<Uri> {
        val out = ArrayList<Uri>()
        when (intent.action) {
            Intent.ACTION_VIEW, Intent.ACTION_EDIT -> {
                intent.data?.let { out.add(it) }
            }
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                val u: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (u != null) out.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                @Suppress("DEPRECATION")
                val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) out.addAll(list)
            }
        }
        if (out.isEmpty() && intent.clipData != null) {
            val cd = intent.clipData!!
            for (i in 0 until cd.itemCount) {
                cd.getItemAt(i).uri?.let { out.add(it) }
            }
        }
        return out.distinct()
    }

    private fun copyUriToStage(uri: Uri, intentMime: String?): StagedFile? {
        return try {
            var name: String? = null
            if (uri.scheme == "content") {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) name = c.getString(idx)
                    }
                }
            }
            if (name.isNullOrBlank()) {
                name = uri.lastPathSegment?.substringAfterLast('/')
            }
            val safe = (name ?: "shared_file").replace(Regex("[/\\\\:*?\"<>|]"), "_").trim()
            val mime = (contentResolver.getType(uri) ?: intentMime ?: "").lowercase()
            val lower = safe.lowercase()

            val finalName = when {
                lower.contains(".") -> safe
                mime.contains("pdf") -> "$safe.pdf"
                mime.contains("png") -> "$safe.png"
                mime.contains("webp") -> "$safe.webp"
                mime.contains("jpeg") || mime.contains("jpg") -> "$safe.jpg"
                mime.contains("zip") -> "$safe.zip"
                mime.contains("wordprocessingml") -> "$safe.docx"
                mime.contains("text/plain") -> "$safe.txt"
                else -> safe
            }

            val dir = File(cacheDir, "warda_quick/in")
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, "${System.currentTimeMillis()}_$finalName")
            contentResolver.openInputStream(uri)?.use { inp ->
                FileOutputStream(outFile).use { out -> inp.copyTo(out, 64 * 1024) }
            } ?: return null
            if (!outFile.exists() || outFile.length() == 0L) return null

            // Magic header sniffing
            val hdr = ByteArray(12)
            val nRead = FileInputStream(outFile).use { it.read(hdr) }
            val ext = finalName.substringAfterLast('.', "").lowercase()
            val isPdf = (nRead >= 4 && hdr[0] == '%'.code.toByte() && hdr[1] == 'P'.code.toByte() &&
                hdr[2] == 'D'.code.toByte() && hdr[3] == 'F'.code.toByte()) || ext == "pdf" || mime.contains("pdf")
            val isWarda = ext == "warda"
            val isImg = mime.startsWith("image/") ||
                ext in setOf("jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif", "tif", "tiff", "ico")
            val isDoc = ext in setOf("docx", "txt", "md", "html", "htm") ||
                mime.contains("wordprocessingml") || mime.startsWith("text/")
            val isZip = ext == "zip" || mime.contains("zip")

            val kind = when {
                isWarda -> "warda"
                isPdf -> "pdf"
                isImg -> "image"
                isDoc -> "doc"
                isZip -> "zip"
                else -> "other"
            }
            StagedFile(outFile, finalName, kind)
        } catch (_: Exception) {
            null
        }
    }

    private fun renderActionsForStaged() {
        bodyContainer.removeAllViews()
        val totalBytes = stagedFiles.sumOf { it.file.length() }
        val images = stagedFiles.filter { it.kind == "image" }
        val pdfs = stagedFiles.filter { it.kind == "pdf" }
        val docs = stagedFiles.filter { it.kind == "doc" }
        val zips = stagedFiles.filter { it.kind == "zip" }

        headerSubtitle.text = when {
            images.size == stagedFiles.size ->
                if (images.size == 1) "${images[0].displayName}  •  ${formatBytes(totalBytes)}"
                else "${images.size} صور  •  ${formatBytes(totalBytes)}"
            pdfs.size == stagedFiles.size ->
                if (pdfs.size == 1) "${pdfs[0].displayName}  •  ${formatBytes(totalBytes)}"
                else "${pdfs.size} ملفات PDF  •  ${formatBytes(totalBytes)}"
            else -> "${stagedFiles.size} ملفات  •  ${formatBytes(totalBytes)}"
        }

        // Preview strip for images
        if (images.isNotEmpty()) {
            val previewScroll = HorizontalScrollView(this).apply {
                isHorizontalScrollBarEnabled = false
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = dp(12) }
            }
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            for (sf in images.take(10)) {
                val iv = ImageView(this).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    layoutParams = LinearLayout.LayoutParams(dp(64), dp(64)).apply {
                        marginEnd = dp(8)
                    }
                    background = GradientDrawable().apply {
                        setColor(bgChip())
                        cornerRadius = dp(12).toFloat()
                    }
                    clipToOutline = true
                    outlineProvider = object : android.view.ViewOutlineProvider() {
                        override fun getOutline(view: View, outline: android.graphics.Outline) {
                            outline.setRoundRect(0, 0, view.width, view.height, dp(12).toFloat())
                        }
                    }
                }
                decodeThumb(sf.file.absolutePath, dp(96))?.let { iv.setImageBitmap(it) }
                row.addView(iv)
            }
            previewScroll.addView(row)
            bodyContainer.addView(previewScroll)
        }

        // ---------- SECTION 1: OPEN IN WARDA STUDIO ----------
        if (images.isNotEmpty()) {
            bodyContainer.addView(sectionTitle("فتح في استوديو warda"))
            val studioRow1 = buttonRow()
            studioRow1.addView(primaryButton("🎨 فتح في المشروع") {
                launchMainApp("open_editor", images.map { it.file.absolutePath })
            })
            studioRow1.addView(spacerW(8))
            studioRow1.addView(softButton("🪪 صور 4×6") {
                launchMainApp("open_4x6", listOf(images[0].file.absolutePath))
            })
            bodyContainer.addView(studioRow1)

            val studioRow2 = buttonRow()
            studioRow2.addView(softButton("📄 مسح وتسطيح") {
                launchMainApp("open_scanner", listOf(images[0].file.absolutePath))
            })
            studioRow2.addView(spacerW(6))
            studioRow2.addView(softButton("✂️ تفريغ AI") {
                launchMainApp("open_cutout", listOf(images[0].file.absolutePath))
            })
            studioRow2.addView(spacerW(6))
            studioRow2.addView(softButton("✨ تحسين HD") {
                launchMainApp("open_enhancer", listOf(images[0].file.absolutePath))
            })
            bodyContainer.addView(studioRow2)

            val studioRow3 = buttonRow()
            studioRow3.addView(softButton("📝 استخراج النص من الصورة (AI OCR)") {
                launchMainApp("open_ocr", listOf(images[0].file.absolutePath))
            })
            bodyContainer.addView(studioRow3)

            // ---------- SECTION 2: INSTANT IMAGE FORMAT CONVERSION & COMPRESSION ----------
            bodyContainer.addView(sectionTitle("تعديل وضغط وتحويل فوري"))

            // Format chips row
            val fmtScroll = HorizontalScrollView(this).apply {
                isHorizontalScrollBarEnabled = false
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = dp(8) }
            }
            val fmtRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            val fmtChipViews = ArrayList<Pair<String, TextView>>()
            for (fmt in listOf("jpg", "png", "webp", "bmp", "tiff", "ico", "pdf")) {
                val tv = TextView(this).apply {
                    text = fmt.uppercase()
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                    setTypeface(null, Typeface.BOLD)
                    setPadding(dp(14), dp(8), dp(14), dp(8))
                    layoutParams = LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT
                    ).apply { marginEnd = dp(6) }
                }
                fmtChipViews.add(Pair(fmt, tv))
                fmtRow.addView(tv)
            }
            fun refreshFmtChips() {
                for ((fmt, tv) in fmtChipViews) {
                    val active = fmt == selectedImgFormat
                    tv.setTextColor(if (active) Color.WHITE else txtMain())
                    tv.background = GradientDrawable().apply {
                        setColor(if (active) colViolet else bgChip())
                        cornerRadius = dp(99).toFloat()
                    }
                }
            }
            for ((fmt, tv) in fmtChipViews) {
                tv.setOnClickListener {
                    selectedImgFormat = fmt
                    refreshFmtChips()
                }
            }
            refreshFmtChips()
            fmtScroll.addView(fmtRow)
            bodyContainer.addView(fmtScroll)

            // Quality row
            val qRow = buttonRow()
            val qChips = ArrayList<Pair<Int, TextView>>()
            for ((qVal, qTxt) in listOf(92 to "جودة عالية 92%", 75 to "متوازن 75%", 55 to "مضغوط 55%")) {
                val tv = TextView(this).apply {
                    text = qTxt
                    gravity = Gravity.CENTER
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
                    setTypeface(null, Typeface.BOLD)
                    setPadding(dp(8), dp(8), dp(8), dp(8))
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                        marginEnd = dp(6)
                    }
                }
                qChips.add(Pair(qVal, tv))
                qRow.addView(tv)
            }
            fun refreshQChips() {
                for ((qv, tv) in qChips) {
                    val active = qv == selectedQuality
                    tv.setTextColor(if (active) Color.WHITE else txtMain())
                    tv.background = GradientDrawable().apply {
                        setColor(if (active) colVioletDark else bgSubtle())
                        cornerRadius = dp(12).toFloat()
                        setStroke(dp(1), if (active) colViolet else colBorder())
                    }
                }
            }
            for ((qv, tv) in qChips) {
                tv.setOnClickListener {
                    selectedQuality = qv
                    refreshQChips()
                }
            }
            refreshQChips()
            bodyContainer.addView(qRow)

            // Instant Convert / Compress / Images->PDF actions
            val actRow1 = buttonRow()
            actRow1.addView(primaryButton("⚡ تحويل الصيغة الآن") {
                runBatchImageConvert(images, selectedImgFormat, selectedQuality, maxEdge = 0)
            })
            actRow1.addView(spacerW(8))
            actRow1.addView(softButton("🗜️ ضغط سريع") {
                runBatchImageConvert(images, "jpg", 62, maxEdge = 1600)
            })
            bodyContainer.addView(actRow1)

            val actRow2 = buttonRow()
            actRow2.addView(softButton("📑 تجميع في ملف PDF") {
                runImagesToSinglePdf(images)
            })
            actRow2.addView(spacerW(8))
            actRow2.addView(softButton("📦 ضغط في ZIP") {
                runCreateZip(stagedFiles)
            })
            bodyContainer.addView(actRow2)
        }

        // ---------- PDF QUICK TOOLS ----------
        if (pdfs.isNotEmpty()) {
            bodyContainer.addView(sectionTitle("أدوات PDF الفورية"))
            val pRow0 = buttonRow()
            pRow0.addView(primaryButton("📖 فتح في قارئ warda PDF") {
                launchMainApp("open_pdf", listOf(pdfs[0].file.absolutePath))
            })
            if (pdfs.size >= 2) {
                pRow0.addView(spacerW(8))
                pRow0.addView(softButton("🔗 دمج ${pdfs.size} ملفات PDF") {
                    runMergePdfs(pdfs)
                })
            }
            bodyContainer.addView(pRow0)

            val pRow1 = buttonRow()
            pRow1.addView(softButton("🗜️ ضغط متوازن") { runCompressPdf(pdfs[0], "balanced") })
            pRow1.addView(spacerW(6))
            pRow1.addView(softButton("🔥 ضغط قوي") { runCompressPdf(pdfs[0], "strong") })
            pRow1.addView(spacerW(6))
            pRow1.addView(softButton("✨ ضغط خفيف") { runCompressPdf(pdfs[0], "light") })
            bodyContainer.addView(pRow1)

            val pRow2 = buttonRow()
            pRow2.addView(softButton("🖼️ تحويل لصور PNG") { runPdfToImages(pdfs[0], "png") })
            pRow2.addView(spacerW(8))
            pRow2.addView(softButton("🖼️ تحويل لصور JPG") { runPdfToImages(pdfs[0], "jpg") })
            bodyContainer.addView(pRow2)

            val pRow3 = buttonRow()
            pRow3.addView(softButton("✂️ تقسيم الصفحات") { runSplitPdf(pdfs[0]) })
            pRow3.addView(spacerW(6))
            pRow3.addView(softButton("📝 استخراج النص") { runExtractPdfText(pdfs[0]) })
            pRow3.addView(spacerW(6))
            pRow3.addView(softButton("📦 ملف ZIP") { runCreateZip(stagedFiles) })
            bodyContainer.addView(pRow3)
        }

        // ---------- DOCUMENT -> PDF ----------
        if (docs.isNotEmpty()) {
            bodyContainer.addView(sectionTitle("تحويل المستندات"))
            val dRow = buttonRow()
            dRow.addView(primaryButton("📄 تحويل المستند إلى PDF") {
                runDocToPdf(docs[0])
            })
            dRow.addView(spacerW(8))
            dRow.addView(softButton("📦 ضغط في ZIP") {
                runCreateZip(stagedFiles)
            })
            bodyContainer.addView(dRow)
        }

        // ---------- ZIP EXTRACT ----------
        if (zips.isNotEmpty()) {
            bodyContainer.addView(sectionTitle("أرشيف ZIP"))
            val zRow = buttonRow()
            zRow.addView(primaryButton("📂 فك ضغط ZIP الآن") {
                runExtractZip(zips[0])
            })
            bodyContainer.addView(zRow)
        }

        // Fallback ZIP pack for any other file types
        if (images.isEmpty() && pdfs.isEmpty() && docs.isEmpty() && zips.isEmpty()) {
            bodyContainer.addView(sectionTitle("إجراء سريع"))
            val oRow = buttonRow()
            oRow.addView(primaryButton("📦 ضغط الملفات في ZIP") {
                runCreateZip(stagedFiles)
            })
            bodyContainer.addView(oRow)
        }
    }

    // ==================== QUICK OPERATIONS ====================

    private fun outputDir(sub: String = ""): File {
        return try {
            val dl = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val target = if (sub.isEmpty()) File(dl, "warda_editor") else File(dl, "warda_editor/$sub")
            if (!target.exists()) target.mkdirs()
            val probe = File(target, ".p_${System.currentTimeMillis()}")
            probe.writeText("ok")
            probe.delete()
            target
        } catch (_: Exception) {
            val fb = if (sub.isEmpty()) File(cacheDir, "warda_quick/out") else File(cacheDir, "warda_quick/out/$sub")
            if (!fb.exists()) fb.mkdirs()
            fb
        }
    }

    private fun runBatchImageConvert(
        items: List<StagedFile>,
        targetFmt: String,
        quality: Int,
        maxEdge: Int
    ) {
        setBusy(true, "جاري التحويل إلى ${targetFmt.uppercase()}...")
        Thread {
            try {
                val dir = outputDir("converted")
                val stamp = System.currentTimeMillis()
                val ext = if (targetFmt == "tiff") "tif" else targetFmt
                val outputs = ArrayList<File>()
                var totalBefore = 0L
                var totalAfter = 0L

                for ((i, sf) in items.withIndex()) {
                    val base = sf.displayName.substringBeforeLast('.')
                    val outPath = File(dir, "${base}_${stamp}_$i.$ext").absolutePath
                    val latch = CountDownLatch(1)
                    var resMap: Map<String, Any>? = null
                    var errMsg: String? = null
                    AdawatToolsHelper.convertImage(
                        inputPath = sf.file.absolutePath,
                        outputPath = outPath,
                        targetFormat = targetFmt,
                        quality = quality,
                        maxEdge = maxEdge,
                        onSuccess = { m -> resMap = m; latch.countDown() },
                        onError = { err -> errMsg = err; latch.countDown() }
                    )
                    latch.await()
                    if (errMsg != null) throw IllegalStateException(errMsg)
                    totalBefore += (resMap?.get("beforeBytes") as? Number)?.toLong() ?: sf.file.length()
                    totalAfter += (resMap?.get("afterBytes") as? Number)?.toLong() ?: File(outPath).length()
                    val f = File(outPath)
                    outputs.add(f)
                    if (targetFmt in setOf("jpg", "png", "webp")) {
                        MediaScannerConnection.scanFile(this, arrayOf(f.absolutePath), null, null)
                    }
                }

                val savedPct = if (totalBefore > 0 && totalAfter < totalBefore) {
                    (((totalBefore - totalAfter) * 100.0) / totalBefore).roundToInt()
                } else 0
                val summary = buildString {
                    append("تم تحويل ${outputs.size} صورة إلى ${targetFmt.uppercase()} ✓\n")
                    append("${formatBytes(totalBefore)}  ←  ${formatBytes(totalAfter)}")
                    if (savedPct > 0) append("  (توفير $savedPct%)")
                }
                val openAction = if (targetFmt == "pdf") "open_pdf" else if (targetFmt in setOf("jpg", "png", "webp")) "open_editor" else null
                runOnUiThread {
                    setBusy(false, "")
                    showResult(summary, outputs, openAction)
                }
            } catch (e: Exception) {
                showError(e.message ?: "فشل التحويل")
            }
        }.start()
    }

    private fun runImagesToSinglePdf(items: List<StagedFile>) {
        setBusy(true, "جاري إنشاء ملف PDF من ${items.size} صور...")
        Thread {
            try {
                val doc = PdfDocument()
                val pageW = 595
                val pageH = 842
                val margin = 20f
                for ((idx, sf) in items.withIndex()) {
                    val bmp = BitmapFactory.decodeFile(sf.file.absolutePath) ?: continue
                    val pageInfo = PdfDocument.PageInfo.Builder(pageW, pageH, idx + 1).create()
                    val page = doc.startPage(pageInfo)
                    val c = page.canvas
                    c.drawColor(Color.WHITE)
                    val availW = pageW - margin * 2
                    val availH = pageH - margin * 2
                    val sc = min(availW / max(1, bmp.width), availH / max(1, bmp.height))
                    val dw = bmp.width * sc
                    val dh = bmp.height * sc
                    val left = (pageW - dw) * 0.5f
                    val top = (pageH - dh) * 0.5f
                    c.drawBitmap(
                        bmp,
                        null,
                        android.graphics.RectF(left, top, left + dw, top + dh),
                        android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG)
                    )
                    doc.finishPage(page)
                    bmp.recycle()
                }
                val outFile = File(outputDir(), "warda_photos_${System.currentTimeMillis()}.pdf")
                FileOutputStream(outFile).use { doc.writeTo(it) }
                doc.close()
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم إنشاء PDF (${items.size} صفحة • ${formatBytes(outFile.length())}) ✓",
                        listOf(outFile),
                        "open_pdf"
                    )
                }
            } catch (e: Exception) {
                showError(e.message ?: "فشل إنشاء PDF")
            }
        }.start()
    }

    private fun runCompressPdf(pdf: StagedFile, level: String) {
        setBusy(true, "جاري ضغط ملف PDF...")
        val base = pdf.displayName.substringBeforeLast('.')
        val outFile = File(outputDir(), "${base}_compressed_${System.currentTimeMillis()}.pdf")
        AdawatToolsHelper.compressPdf(
            context = applicationContext,
            inputPath = pdf.file.absolutePath,
            outputPath = outFile.absolutePath,
            level = level,
            onSuccess = { res ->
                val before = (res["beforeBytes"] as? Number)?.toLong() ?: pdf.file.length()
                val after = (res["afterBytes"] as? Number)?.toLong() ?: outFile.length()
                val pct = if (before > 0 && after < before) (((before - after) * 100.0) / before).roundToInt() else 0
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم ضغط PDF بنجاح ✓\n${formatBytes(before)} ← ${formatBytes(after)}" +
                            if (pct > 0) " (توفير $pct%)" else "",
                        listOf(outFile),
                        "open_pdf"
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runMergePdfs(pdfs: List<StagedFile>) {
        setBusy(true, "جاري دمج ${pdfs.size} ملفات PDF...")
        val outFile = File(outputDir(), "warda_merged_${System.currentTimeMillis()}.pdf")
        AdawatToolsHelper.mergePdfs(
            context = applicationContext,
            inputPaths = pdfs.map { it.file.absolutePath },
            outputPath = outFile.absolutePath,
            onSuccess = { res ->
                val pages = (res["pageCount"] as? Number)?.toInt() ?: 0
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم دمج ${pdfs.size} ملفات ($pages صفحة • ${formatBytes(outFile.length())}) ✓",
                        listOf(outFile),
                        "open_pdf"
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runPdfToImages(pdf: StagedFile, fmt: String) {
        setBusy(true, "جاري تحويل صفحات PDF إلى ${fmt.uppercase()}...")
        val base = pdf.displayName.substringBeforeLast('.')
        val outDir = outputDir("pdf_imgs_${base}_${System.currentTimeMillis()}")
        AdawatToolsHelper.pdfToImages(
            inputPath = pdf.file.absolutePath,
            outputDir = outDir.absolutePath,
            format = fmt,
            quality = 92,
            dpi = 200,
            onSuccess = { paths ->
                val files = paths.map { File(it) }
                MediaScannerConnection.scanFile(this, paths.toTypedArray(), null, null)
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم استخراج ${files.size} صورة (${fmt.uppercase()}) وحفظها في Downloads/warda_editor ✓",
                        files,
                        "open_editor"
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runSplitPdf(pdf: StagedFile) {
        setBusy(true, "جاري تقسيم صفحات PDF...")
        val base = pdf.displayName.substringBeforeLast('.')
        val outDir = outputDir("split_${base}_${System.currentTimeMillis()}")
        AdawatToolsHelper.splitPdf(
            context = applicationContext,
            inputPath = pdf.file.absolutePath,
            outputDir = outDir.absolutePath,
            onSuccess = { paths ->
                val files = paths.map { File(it) }
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم تقسيم الملف إلى ${files.size} ملف PDF منفصل ✓",
                        files,
                        "open_pdf"
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runExtractPdfText(pdf: StagedFile) {
        setBusy(true, "جاري استخراج النص من PDF...")
        AdawatToolsHelper.extractPdfText(
            context = applicationContext,
            inputPath = pdf.file.absolutePath,
            onSuccess = { txt ->
                runOnUiThread {
                    setBusy(false, "")
                    if (txt.isBlank()) {
                        Toast.makeText(this, "الملف لا يحتوي على نص رقمي مدمج (صور ممسوحة)", Toast.LENGTH_LONG).show()
                        return@runOnUiThread
                    }
                    val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(ClipData.newPlainText("PDF Text", txt))
                    val outTxt = File(outputDir(), "${pdf.displayName.substringBeforeLast('.')}_text.txt")
                    outTxt.writeText(txt)
                    showResult(
                        "تم استخراج ونسخ ${txt.length} حرف إلى الحافظة وحفظه كملف TXT ✓",
                        listOf(outTxt),
                        null
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runDocToPdf(doc: StagedFile) {
        setBusy(true, "جاري تحويل المستند إلى PDF...")
        val base = doc.displayName.substringBeforeLast('.')
        val outFile = File(outputDir(), "${base}_${System.currentTimeMillis()}.pdf")
        AdawatToolsHelper.documentToPdf(
            inputPath = doc.file.absolutePath,
            outputPath = outFile.absolutePath,
            onSuccess = { res ->
                val pages = (res["pageCount"] as? Number)?.toInt() ?: 1
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم تحويل المستند إلى PDF ($pages صفحة • ${formatBytes(outFile.length())}) ✓",
                        listOf(outFile),
                        "open_pdf"
                    )
                }
            },
            onError = { err -> showError(err) }
        )
    }

    private fun runCreateZip(items: List<StagedFile>) {
        setBusy(true, "جاري إنشاء ملف ZIP...")
        Thread {
            try {
                val outFile = File(outputDir(), "warda_archive_${System.currentTimeMillis()}.zip")
                val usedNames = HashMap<String, Int>()
                ZipOutputStream(BufferedOutputStream(FileOutputStream(outFile))).use { zos ->
                    for (sf in items) {
                        var name = sf.displayName
                        val c = usedNames[name] ?: 0
                        usedNames[name] = c + 1
                        if (c > 0) {
                            val dot = name.lastIndexOf('.')
                            name = if (dot > 0) "${name.substring(0, dot)}_$c${name.substring(dot)}" else "${name}_$c"
                        }
                        zos.putNextEntry(ZipEntry(name))
                        FileInputStream(sf.file).use { it.copyTo(zos, 64 * 1024) }
                        zos.closeEntry()
                    }
                }
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم ضغط ${items.size} ملفات في أرشيف ZIP (${formatBytes(outFile.length())}) ✓",
                        listOf(outFile),
                        null
                    )
                }
            } catch (e: Exception) {
                showError(e.message ?: "فشل إنشاء ZIP")
            }
        }.start()
    }

    private fun runExtractZip(zip: StagedFile) {
        setBusy(true, "جاري فك ضغط ZIP...")
        Thread {
            try {
                val base = zip.displayName.substringBeforeLast('.')
                val outDir = outputDir("unzipped_${base}_${System.currentTimeMillis()}")
                val outFiles = ArrayList<File>()
                ZipInputStream(FileInputStream(zip.file)).use { zis ->
                    var entry = zis.nextEntry
                    while (entry != null) {
                        if (!entry.isDirectory) {
                            val safePath = entry.name.replace('\\', '/')
                                .split('/').filter { it.isNotEmpty() && it != "." && it != ".." }
                                .joinToString("/")
                            if (safePath.isNotEmpty()) {
                                val f = File(outDir, safePath)
                                f.parentFile?.mkdirs()
                                FileOutputStream(f).use { zis.copyTo(it, 64 * 1024) }
                                outFiles.add(f)
                            }
                        }
                        zis.closeEntry()
                        entry = zis.nextEntry
                    }
                }
                runOnUiThread {
                    setBusy(false, "")
                    showResult(
                        "تم استخراج ${outFiles.size} ملف في Downloads/warda_editor ✓",
                        outFiles.take(12),
                        null
                    )
                }
            } catch (e: Exception) {
                showError(e.message ?: "فشل فك ضغط ZIP")
            }
        }.start()
    }

    // ==================== RESULT, SHARE & HANDOFF ====================

    private fun showResult(message: String, files: List<File>, openAction: String?) {
        resultBox.removeAllViews()
        resultBox.visibility = View.VISIBLE

        val msgTv = TextView(this).apply {
            text = message
            setTextColor(if (isDark) Color.parseColor("#D1FAE5") else Color.parseColor("#065F46"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTypeface(null, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(10) }
        }
        resultBox.addView(msgTv)

        val row = buttonRow()
        if (files.isNotEmpty()) {
            row.addView(primaryButton("📤 مشاركة النتيجة") {
                shareOutputFiles(files)
            })
        }
        if (openAction != null && files.isNotEmpty()) {
            row.addView(spacerW(8))
            row.addView(softButton("✨ فتح في warda") {
                launchMainApp(openAction, files.map { it.absolutePath })
            })
        }
        resultBox.addView(row)
    }

    private fun shareOutputFiles(files: List<File>) {
        try {
            val auth = "$packageName.warda_updater_provider"
            val uris = ArrayList<Uri>()
            for (f in files) {
                val shareable = ensureProviderReachable(f)
                uris.add(FileProvider.getUriForFile(this, auth, shareable))
            }
            val shareIntent = if (uris.size == 1) {
                Intent(Intent.ACTION_SEND).apply {
                    type = "*/*"
                    putExtra(Intent.EXTRA_STREAM, uris[0])
                }
            } else {
                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                    type = "*/*"
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                }
            }
            shareIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(Intent.createChooser(shareIntent, "مشاركة عبر"))
        } catch (e: Exception) {
            Toast.makeText(this, "تعذّرت المشاركة: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun ensureProviderReachable(f: File): File {
        val quickDir = File(cacheDir, "warda_quick/share")
        if (!quickDir.exists()) quickDir.mkdirs()
        if (f.absolutePath.startsWith(cacheDir.absolutePath)) return f
        val copy = File(quickDir, f.name)
        f.copyTo(copy, overwrite = true)
        return copy
    }

    private fun launchMainApp(action: String, paths: List<String>) {
        val i = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(EXTRA_WARDA_ACTION, action)
            putStringArrayListExtra(EXTRA_WARDA_PATHS, ArrayList(paths))
        }
        startActivity(i)
        finish()
    }

    private fun setBusy(busy: Boolean, label: String) {
        statusBox.visibility = if (busy) View.VISIBLE else View.GONE
        statusLabel.text = label
        bodyContainer.alpha = if (busy) 0.4f else 1f
        bodyContainer.isEnabled = !busy
    }

    private fun showError(msg: String) {
        runOnUiThread {
            setBusy(false, "")
            Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
        }
    }

    // ==================== UI BUILDERS ====================

    private fun sectionTitle(text: String): TextView = TextView(this).apply {
        this.text = text
        setTextColor(txtMuted())
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
        setTypeface(null, Typeface.BOLD)
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(4)
            bottomMargin = dp(6)
        }
    }

    private fun buttonRow(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(8) }
    }

    private fun spacerW(wDp: Int): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(dp(wDp), 1)
    }

    private fun primaryButton(label: String, onClick: () -> Unit): TextView = TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        setTextColor(Color.WHITE)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
        setTypeface(null, Typeface.BOLD)
        setPadding(dp(10), dp(11), dp(10), dp(11))
        layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        background = GradientDrawable(
            GradientDrawable.Orientation.RIGHT_LEFT,
            intArrayOf(colVioletDark, colViolet)
        ).apply { cornerRadius = dp(14).toFloat() }
        setOnClickListener { if (statusBox.visibility != View.VISIBLE) onClick() }
    }

    private fun softButton(label: String, onClick: () -> Unit): TextView = TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        setTextColor(txtMain())
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
        setTypeface(null, Typeface.BOLD)
        setPadding(dp(8), dp(10), dp(8), dp(10))
        layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        background = GradientDrawable().apply {
            setColor(bgChip())
            cornerRadius = dp(14).toFloat()
            setStroke(dp(1), colBorder())
        }
        setOnClickListener { if (statusBox.visibility != View.VISIBLE) onClick() }
    }

    private fun decodeThumb(path: String, req: Int): Bitmap? {
        return try {
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, opts)
            var s = 1
            while (opts.outWidth / (s * 2) >= req && opts.outHeight / (s * 2) >= req) s *= 2
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = s })
        } catch (_: Exception) {
            null
        }
    }

    private fun formatBytes(b: Long): String = when {
        b < 1024 -> "$b B"
        b < 1024 * 1024 -> "${(b / 1024)} KB"
        else -> String.format("%.2f MB", b / (1024.0 * 1024.0))
    }
}
