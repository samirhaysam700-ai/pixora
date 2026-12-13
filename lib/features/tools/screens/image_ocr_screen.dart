import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../services/adawat_tools_service.dart';
import '../services/image_ocr_service.dart';

/// Pro Image Text Extractor (AI OCR) Screen for warda editor:
/// - Extracts Arabic + English + Digits from any photo, screenshot, book page, or card
/// - Uses on-device PaddleOCR PP-OCRv5 Mobile ONNX (~12.8 MB 1-time download -> 100% offline!)
/// - Highlights detected boxes on the image (tap any box to copy that exact line!)
/// - Supports Copy All, Save/Share TXT, Flatten Skewed Page, and 1-tap Insert into Design!
class ImageOcrScreen extends ConsumerStatefulWidget {
  final String? initialImagePath;
  final bool returnForEditorInsert;

  const ImageOcrScreen({
    super.key,
    this.initialImagePath,
    this.returnForEditorInsert = false,
  });

  @override
  ConsumerState<ImageOcrScreen> createState() => _ImageOcrScreenState();
}

class _ImageOcrScreenState extends ConsumerState<ImageOcrScreen> {
  final TextEditingController _textCtrl = TextEditingController();

  String? _imagePath;
  bool _modelsReady = false;
  bool _downloading = false;
  double _dlProgress = 0.0;
  int _dlReceived = 0;
  int _dlTotal = 0;

  bool _extracting = false;
  bool _applyBidi = true;
  bool _showBoxes = true;
  int? _selectedBoxIndex;

  OcrImageResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _imagePath = widget.initialImagePath;
    _initStateAsync();
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _initStateAsync() async {
    final ready = await ImageOcrService.isModelsReady();
    if (!mounted) return;
    setState(() => _modelsReady = ready);
    if (_imagePath != null) {
      await _runOcrOnCurrentImage();
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppColors.danger : null,
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source);
      if (picked == null || !mounted) return;
      setState(() {
        _imagePath = picked.path;
        _result = null;
        _selectedBoxIndex = null;
        _textCtrl.clear();
        _error = null;
      });
      await _runOcrOnCurrentImage();
    } catch (e) {
      _snack('$e', error: true);
    }
  }

  Future<void> _flattenBeforeOcr() async {
    final path = _imagePath;
    if (path == null) return;
    final flat = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PerspectiveCropScreen(imagePath: path),
      ),
    );
    if (flat == null || !mounted) return;
    setState(() {
      _imagePath = flat;
      _result = null;
      _selectedBoxIndex = null;
    });
    await _runOcrOnCurrentImage();
  }

  Future<void> _runOcrOnCurrentImage() async {
    final path = _imagePath;
    if (path == null) return;

    setState(() {
      _error = null;
      _selectedBoxIndex = null;
    });

    try {
      if (!await ImageOcrService.isModelsReady()) {
        if (!mounted) return;
        setState(() {
          _downloading = true;
          _dlProgress = 0.0;
          _dlReceived = 0;
          _dlTotal = 12825465;
        });
      }

      final paths = await ImageOcrService.ensureModelsReady(
        onProgress: (p, r, t) {
          if (!mounted) return;
          setState(() {
            _dlProgress = p;
            _dlReceived = r;
            _dlTotal = t;
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _downloading = false;
        _modelsReady = true;
        _extracting = true;
      });

      final ocr = await ImageOcrService.recognizeImageText(
        imagePath: path,
        detModelPath: paths.detPath,
        recModelPath: paths.recPath,
        applyBidi: _applyBidi,
      );
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _result = ocr;
        _textCtrl.text = ocr.text;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _extracting = false;
        _error = '$e';
      });
    }
  }

  Future<void> _copyAll() async {
    final isAr = AppStrings.of(context).isAr;
    final txt = _textCtrl.text.trim();
    if (txt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: txt));
    _snack(isAr ? 'تم نسخ النص المستخرج بالكامل ✓' : 'Copied extracted text ✓');
  }

  Future<void> _shareTxt() async {
    final isAr = AppStrings.of(context).isAr;
    final txt = _textCtrl.text.trim();
    if (txt.isEmpty) return;
    try {
      final dir = await AdawatToolsService.getOutputDirectory();
      final out = File(
        '${dir.path}/ocr_text_${DateTime.now().millisecondsSinceEpoch}.txt',
      );
      await out.writeAsString(txt, flush: true);
      await Share.shareXFiles(
        [XFile(out.path)],
        text: txt,
      );
    } catch (e) {
      _snack(isAr ? 'تعذر الحفظ والمشاركة: $e' : '$e', error: true);
    }
  }

  void _sendToDesign() {
    final txt = _textCtrl.text.trim();
    if (txt.isEmpty) return;
    if (widget.returnForEditorInsert) {
      Navigator.of(context).pop<String>(txt);
      return;
    }
    final isAr = AppStrings.of(context).isAr;
    ref.read(editorProvider.notifier).startBlank(
          name: isAr ? 'نص مستخرج' : 'Extracted Text',
          width: 1080,
          height: 1350,
        );
    ref.read(editorProvider.notifier).addTextLayer(text: txt);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const EditorScreen()),
    );
  }

  bool _looksArabic(String s) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(s);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isAr = s.isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final txt = _textCtrl.text.trim();
    final isRtlText = _looksArabic(txt);

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          // Header
          Container(
            decoration: BoxDecoration(
              gradient: isDark ? null : AppColors.canvaHeaderGradient,
              color: isDark ? AppColors.darkSurface : null,
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 10, 8),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white),
                      onPressed: () {
                        ImageOcrService.cancelDownload();
                        Navigator.of(context).pop();
                      },
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isAr
                                ? 'استخراج النص من الصور (AI OCR)'
                                : 'AI Image Text Extractor (OCR)',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            _modelsReady
                                ? (isAr
                                    ? 'محرك عربي وإنجليزي جاهز • يعمل بدون نت 100%'
                                    : 'Arabic & English AI ready • 100% offline')
                                : (isAr
                                    ? 'يقرأ النصوص العربية والإنجليزية بدقة عالية'
                                    : 'Reads Arabic & English offline with PP-OCRv5'),
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_imagePath != null && !_downloading && !_extracting) ...[
                      IconButton(
                        tooltip: isAr ? 'تسطيح المستند أولاً' : 'Flatten Skewed Page',
                        onPressed: _flattenBeforeOcr,
                        icon: const Icon(Icons.crop_free_rounded,
                            color: Colors.white, size: 21),
                      ),
                      if (_result != null && _result!.boxes.isNotEmpty)
                        IconButton(
                          tooltip: isAr ? 'إظهار/إخفاء مربعات النص' : 'Toggle Boxes',
                          onPressed: () =>
                              setState(() => _showBoxes = !_showBoxes),
                          icon: Icon(
                            _showBoxes
                                ? Icons.layers_rounded
                                : Icons.layers_outlined,
                            color: Colors.white,
                            size: 21,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          // Body
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Image source picker row
                  Row(
                    children: [
                      Expanded(
                        child: _sourceBtn(
                          icon: Icons.photo_library_rounded,
                          label: isAr ? 'اختيار صورة' : 'Pick Image',
                          gradient: const [
                            Color(0xFF7C3AED),
                            Color(0xFFEC4899),
                          ],
                          onTap: _downloading || _extracting
                              ? null
                              : () => _pickImage(ImageSource.gallery),
                        ),
                      ),
                      if (kIsWeb || Platform.isAndroid || Platform.isIOS) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: _sourceBtn(
                            icon: Icons.camera_alt_rounded,
                            label: isAr ? 'تصوير بالكاميرا' : 'Take Photo',
                            gradient: const [
                              Color(0xFF0EA5E9),
                              Color(0xFF6366F1),
                            ],
                            onTap: _downloading || _extracting
                                ? null
                                : () => _pickImage(ImageSource.camera),
                          ),
                        ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 12),

                  // Model download banner (only first time, ~12.8 MB)
                  if (_downloading)
                    _buildCard(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.4),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  isAr
                                      ? 'جاري تجهيز محرك القراءة الذكي (مرة واحدة فقط - 12.8 MB)...'
                                      : 'Downloading AI OCR Engine (one-time ~12.8 MB)...',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary(isDark),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  ImageOcrService.cancelDownload();
                                  setState(() => _downloading = false);
                                },
                                child: Text(isAr ? 'إلغاء' : 'Cancel'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: _dlProgress.clamp(0.0, 1.0),
                              minHeight: 7,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${(_dlProgress * 100).round()}%  •  ${(_dlReceived / (1024 * 1024)).toStringAsFixed(1)} / ${(_dlTotal / (1024 * 1024)).toStringAsFixed(1)} MB',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textMuted(isDark),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Processing banner
                  if (_extracting)
                    _buildCard(
                      isDark: isDark,
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isAr
                                  ? 'جاري اكتشاف وقراءة النصوص العربية والإنجليزية...'
                                  : 'Detecting & reading Arabic/English text lines...',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary(isDark),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  if (_error != null)
                    _buildCard(
                      isDark: isDark,
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              color: AppColors.danger),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.danger,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _runOcrOnCurrentImage,
                            child: Text(isAr ? 'إعادة المحاولة' : 'Retry'),
                          ),
                        ],
                      ),
                    ),

                  // Empty state
                  if (_imagePath == null && !_downloading)
                    _buildCard(
                      isDark: isDark,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Column(
                          children: [
                            Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                gradient: AppColors.primaryGradient,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Icon(
                                Icons.document_scanner_rounded,
                                color: Colors.white,
                                size: 34,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              isAr
                                  ? 'اختر أي صورة لاستخراج النص منها فوراً'
                                  : 'Pick any image to extract text immediately',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: AppColors.textPrimary(isDark),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isAr
                                  ? 'يدعم العربية والإنجليزية والأرقام والصور المطبوعة والوثائق واللقطات — ويشتغل بدون نت!'
                                  : 'Supports Arabic, English & numbers from screenshots, books & documents offline!',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textMuted(isDark),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Interactive Image Preview with clickable OCR boxes
                  if (_imagePath != null) ...[
                    _buildInteractiveImagePreview(isAr, isDark),
                    const SizedBox(height: 10),
                    if (_result == null && !_downloading && !_extracting)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: FilledButton.icon(
                          onPressed: _runOcrOnCurrentImage,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryViolet,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.document_scanner_rounded, size: 19),
                          label: Text(
                            isAr ? 'استخراج النص من الصورة الآن' : 'Extract Text Now',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                  ],

                  // Options & Summary bar
                  if (_result != null) ...[
                    _buildCard(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.success.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  isAr
                                      ? '${_result!.boxCount} سطر/عبارة مكتشفة'
                                      : '${_result!.boxCount} detected regions',
                                  style: const TextStyle(
                                    color: AppColors.success,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              InkWell(
                                borderRadius: BorderRadius.circular(99),
                                onTap: () {
                                  setState(() => _applyBidi = !_applyBidi);
                                  _runOcrOnCurrentImage();
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: _applyBidi
                                        ? AppColors.primaryViolet
                                            .withValues(alpha: 0.14)
                                        : AppColors.chipFill(isDark),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(
                                      color: _applyBidi
                                          ? AppColors.primaryViolet
                                          : AppColors.borderSubtle(isDark),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.format_textdirection_r_to_l_rounded,
                                        size: 14,
                                        color: _applyBidi
                                            ? AppColors.primaryViolet
                                            : AppColors.textMuted(isDark),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        isAr ? 'ترتيب عربي RTL' : 'Arabic RTL',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: _applyBidi
                                              ? AppColors.primaryViolet
                                              : AppColors.textMuted(isDark),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_result!.boxes.isEmpty || _result!.text.trim().isEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: AppColors.primaryViolet.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.tips_and_updates_outlined,
                                      size: 18, color: AppColors.primaryViolet),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isAr
                                          ? 'إذا كانت الصورة مائلة أو بعيدة، اضغط زر التسطيح (أعلى الشاشة) لتحديد الورقة أولاً ثم استخراج النص.'
                                          : 'If the page is skewed or distant, tap the Flatten button at the top first for sharper OCR.',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: AppColors.textPrimary(isDark),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else ...[
                            Text(
                              isAr
                                  ? 'اضغط على أي مربع في الصورة لنسخ سطره لوحده، أو عدّل النص الكامل هنا:'
                                  : 'Tap any highlighted box on the image to copy that line, or edit full text below:',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.textMuted(isDark),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          TextField(
                            controller: _textCtrl,
                            onChanged: (_) => setState(() {}),
                            maxLines: null,
                            minLines: 5,
                            textDirection: isRtlText
                                ? TextDirection.rtl
                                : TextDirection.ltr,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.55,
                              color: AppColors.textPrimary(isDark),
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: InputDecoration(
                              hintText: isAr
                                  ? 'لم يتم العثور على نص واضح في الصورة...'
                                  : 'No clear text detected in this image...',
                              filled: true,
                              fillColor: AppColors.chipFill(isDark),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: AppColors.borderSubtle(isDark),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: AppColors.borderSubtle(isDark),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: txt.isEmpty ? null : _copyAll,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.primaryViolet,
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  icon: const Icon(Icons.copy_all_rounded, size: 18),
                                  label: Text(
                                    isAr ? 'نسخ الكل' : 'Copy All',
                                    style: const TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: txt.isEmpty ? null : _shareTxt,
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  icon: const Icon(Icons.share_rounded, size: 18),
                                  label: Text(
                                    isAr ? 'حفظ TXT' : 'Share TXT',
                                    style: const TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: txt.isEmpty ? null : _sendToDesign,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF00BFA6),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              icon: const Icon(Icons.brush_rounded, size: 18),
                              label: Text(
                                widget.returnForEditorInsert
                                    ? (isAr
                                        ? 'إضافة النص للتصميم الحالي ✨'
                                        : 'Insert Text into Design ✨')
                                    : (isAr
                                        ? 'فتح النص في المحرر للتصميم ✨'
                                        : 'Open Text in Editor ✨'),
                                style: const TextStyle(fontWeight: FontWeight.w900),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInteractiveImagePreview(bool isAr, bool isDark) {
    final res = _result;
    final imgW = (res != null && res.imageWidth > 0) ? res.imageWidth : 1000;
    final imgH = (res != null && res.imageHeight > 0) ? res.imageHeight : 1000;
    final aspect = res != null && res.imageWidth > 0
        ? (imgW / math.max(1, imgH)).clamp(0.2, 4.0)
        : null;

    Widget img = Image.file(
      File(_imagePath!),
      fit: BoxFit.contain,
    );

    if (res != null && _showBoxes && res.boxes.isNotEmpty && aspect != null) {
      img = AspectRatio(
        aspectRatio: aspect,
        child: LayoutBuilder(
          builder: (_, box) {
            return Stack(
              fit: StackFit.expand,
              children: [
                Image.file(File(_imagePath!), fit: BoxFit.fill),
                for (int i = 0; i < res.boxes.length; i++)
                  Positioned(
                    left: res.boxes[i].x * box.maxWidth,
                    top: res.boxes[i].y * box.maxHeight,
                    width: math.max(6.0, res.boxes[i].w * box.maxWidth),
                    height: math.max(6.0, res.boxes[i].h * box.maxHeight),
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _selectedBoxIndex = i);
                        final line = res.boxes[i].text.trim();
                        if (line.isNotEmpty) {
                          Clipboard.setData(ClipboardData(text: line));
                          _snack(
                            isAr ? 'تم نسخ السطر: $line' : 'Copied: $line',
                          );
                        }
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          color: (_selectedBoxIndex == i
                                  ? Colors.amberAccent
                                  : const Color(0xFF00D2B8))
                              .withValues(alpha: _selectedBoxIndex == i ? 0.32 : 0.16),
                          border: Border.all(
                            color: _selectedBoxIndex == i
                                ? Colors.amberAccent
                                : const Color(0xFF00D2B8),
                            width: _selectedBoxIndex == i ? 2.2 : 1.4,
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxHeight: 330),
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle(isDark)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: InteractiveViewer(
          minScale: 1.0,
          maxScale: 4.5,
          child: Center(child: img),
        ),
      ),
    );
  }

  Widget _sourceBtn({
    required IconData icon,
    required String label,
    required List<Color> gradient,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.55 : 1.0,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: gradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: gradient.first.withValues(alpha: 0.28),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard({required bool isDark, required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle(isDark)),
      ),
      child: child,
    );
  }
}
