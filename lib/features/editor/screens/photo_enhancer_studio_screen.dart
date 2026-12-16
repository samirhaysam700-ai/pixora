import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
import '../services/image_enhancer_service.dart';
import 'perspective_crop_screen.dart';

/// Full-Screen Remini-Style AI Super-Resolution & Image Quality Enhancer Studio:
/// - Real-ESRGAN General x4v3 ONNX (4.65 MB -> 4x 4K AI Super-Resolution, 100% offline after 1-time download)
/// - darktable RealPLKSR x2 ONNX (28.2 MB -> Natural studio photography 2x AI Super-Resolution)
/// - Instant Offline Studio Enhancer (Denoise + Auto-Tone + Multi-Scale Clarity + Skin-Safe Vibrance + 2x HD)
/// - Interactive Before / After Split-Curtain Comparison Slider + Pinch-Zoom!
class PhotoEnhancerStudioScreen extends StatefulWidget {
  final String imagePath;
  final bool standaloneMode;

  const PhotoEnhancerStudioScreen({
    super.key,
    required this.imagePath,
    this.standaloneMode = false,
  });

  @override
  State<PhotoEnhancerStudioScreen> createState() =>
      _PhotoEnhancerStudioScreenState();
}

class _PhotoEnhancerStudioScreenState extends State<PhotoEnhancerStudioScreen> {
  final TransformationController _zoomCtrl = TransformationController();

  late String _workingInputPath;
  double _aspectRatio = 1.0;
  int _srcW = 0;
  int _srcH = 0;

  ImageEnhanceResult? _result;
  String? _aiBasePath; // Keeps the raw AI-upscaled image so fine-tune sliders re-polish instantly!
  String? _activeEngineTag;

  bool _esrganReady = false;
  bool _plksrReady = false;
  bool _gpenReady = false;

  bool _busy = false;
  int _activeRunId = 0;
  String? _busyMessage;
  String? _busySubtext;
  double? _busyProgress;

  // Before / After split curtain position (0.0 .. 1.0)
  double _splitPos = 0.5;
  bool _draggingSplit = false;

  // Picsart-style live Enhance Strength / Intensity slider (0..100%)
  double _enhanceStrength = 1.0;

  // Studio finish fine-tuning sliders
  double _clarity = 0.35;
  double _denoise = 0.20;
  double _autoTone = 0.30;
  double _vibrance = 0.20;
  bool _showSliders = false;

  @override
  void initState() {
    super.initState();
    _workingInputPath = widget.imagePath;
    _loadSourceMeta();
    ImageEnhancerService.isModelReady(UpscaleAiModel.realesrganX4).then((r) {
      if (mounted) setState(() => _esrganReady = r);
    });
    ImageEnhancerService.isModelReady(UpscaleAiModel.realplksrX2).then((r) {
      if (mounted) setState(() => _plksrReady = r);
    });
    ImageEnhancerService.isModelReady(UpscaleAiModel.gpenFace256).then((r) {
      if (mounted) setState(() => _gpenReady = r);
    });
  }

  @override
  void dispose() {
    _activeRunId++;
    ImageEnhancerService.cancelAll();
    _zoomCtrl.dispose();
    super.dispose();
  }

  void _cancelActiveOperation(AppStrings s) {
    _activeRunId++;
    ImageEnhancerService.cancelAll();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _busyMessage = null;
      _busySubtext = null;
      _busyProgress = null;
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1400),
        content: Text(s.isAr ? 'تم إلغاء العملية ✓' : 'Cancelled ✓'),
      ),
    );
  }

  Future<void> _loadSourceMeta() async {
    try {
      final dim = await ImageHelper.readImageDimensions(_workingInputPath);
      if (!mounted) return;
      setState(() {
        _srcW = dim.width;
        _srcH = dim.height;
        _aspectRatio = dim.aspectRatio.clamp(0.35, 2.5);
      });
    } catch (_) {}
  }

  Future<void> _openPerspectiveStraighten() async {
    if (_busy) return;
    final flattened = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PerspectiveCropScreen(imagePath: _workingInputPath),
      ),
    );
    if (flattened == null || !mounted) return;
    setState(() {
      _workingInputPath = flattened;
      _result = null;
      _aiBasePath = null;
      _activeEngineTag = null;
      _enhanceStrength = 1.0;
    });
    await _loadSourceMeta();
  }

  Future<void> _runPrintAndFaceRestore({
    required bool withFaceAndUpscaleAi,
    required AppStrings s,
  }) async {
    if (_busy) return;
    final runId = ++_activeRunId;
    setState(() {
      _busy = true;
      _busyProgress = null;
      _busySubtext = null;
      _busyMessage = withFaceAndUpscaleAi
          ? (s.isAr
              ? 'جاري تجهيز محرك ترميم الوجوه والصور المطبوعة AI...'
              : 'Preparing Print & AI Face Restoration...')
          : (s.isAr
              ? 'جاري ترميم ألوان وإضاءة الصورة المطبوعة...'
              : 'Restoring printed photo lighting & colors...');
    });

    try {
      String? esrganPath;
      String? gpenPath;

      if (withFaceAndUpscaleAi) {
        // 1. Ensure Real-ESRGAN 4x (4.6 MB) is ready
        if (!await ImageEnhancerService.isModelReady(
            UpscaleAiModel.realesrganX4)) {
          if (!mounted || runId != _activeRunId) return;
          setState(() {
            _busyMessage = s.isAr
                ? 'تحميل محرك رفع الدقة 4× (1/2 • مرة واحدة)...'
                : 'Downloading 4× Super-Res (1/2 • one-time)...';
            _busyProgress = 0.0;
            _busySubtext = '4.6 MB';
          });
          esrganPath = await ImageEnhancerService.ensureModelDownloaded(
            UpscaleAiModel.realesrganX4,
            onProgress: (p, rec, tot) {
              if (!mounted || runId != _activeRunId) return;
              final rMb = (rec / (1024 * 1024)).toStringAsFixed(1);
              final tMb = (tot / (1024 * 1024)).toStringAsFixed(1);
              setState(() {
                _busyProgress = p;
                _busySubtext = '${(p * 100).round()}% • $rMb / $tMb MB';
              });
            },
          );
          if (!mounted || runId != _activeRunId) return;
          setState(() => _esrganReady = true);
        } else {
          esrganPath = await ImageEnhancerService.ensureModelDownloaded(
            UpscaleAiModel.realesrganX4,
          );
        }
        if (!mounted || runId != _activeRunId) return;

        // 2. Ensure GPEN-BFR-256 Face Restoration AI (72.3 MB) is ready
        if (!await ImageEnhancerService.isModelReady(
            UpscaleAiModel.gpenFace256)) {
          if (!mounted || runId != _activeRunId) return;
          setState(() {
            _busyMessage = s.isAr
                ? 'تحميل محرك ترميم الوجوه والملامح GPEN AI (2/2 • مرة واحدة)...'
                : 'Downloading GPEN Face AI (2/2 • one-time)...';
            _busyProgress = 0.0;
            _busySubtext = s.isAr
                ? '72 ميجا • يُحفظ للأبد ويعمل بعدها بدون نت'
                : '72 MB • Saved forever for 100% offline use';
          });
          gpenPath = await ImageEnhancerService.ensureModelDownloaded(
            UpscaleAiModel.gpenFace256,
            onProgress: (p, rec, tot) {
              if (!mounted || runId != _activeRunId) return;
              final rMb = (rec / (1024 * 1024)).toStringAsFixed(1);
              final tMb = (tot / (1024 * 1024)).toStringAsFixed(1);
              setState(() {
                _busyProgress = p;
                _busySubtext = '${(p * 100).round()}% • $rMb / $tMb MB';
              });
            },
          );
          if (!mounted || runId != _activeRunId) return;
          setState(() => _gpenReady = true);
        } else {
          gpenPath = await ImageEnhancerService.ensureModelDownloaded(
            UpscaleAiModel.gpenFace256,
          );
        }
      }

      if (!mounted || runId != _activeRunId) return;
      final res = await ImageEnhancerService.runPrintAndFaceRestoration(
        imagePath: _workingInputPath,
        gpenModelPath: gpenPath,
        esrganModelPath: esrganPath,
        restorePrintColors: true,
        onStageProgress: (p, stage) {
          if (!mounted || runId != _activeRunId) return;
          final msg = switch (stage) {
            'upscaling' => s.isAr
                ? '1/3 جاري رفع دقة الصورة 4× بالذكاء الاصطناعي...'
                : '1/3 Upscaling photo 4× with AI...',
            'print_restore' => s.isAr
                ? '2/3 جاري إزالة وهج الورق وترميم ألوان الاستوديو...'
                : '2/3 Restoring studio whites & vivid colors...',
            'detecting_faces' || 'restoring_faces' => s.isAr
                ? '3/3 جاري ترميم العيون والرموش وتفاصيل الوجه AI...'
                : '3/3 Restoring crisp eyes, lashes & face details...',
            _ => s.isAr ? 'جاري حفظ النتيجة عالية الدقة...' : 'Finalizing HD photo...',
          };
          setState(() {
            _busyProgress = p;
            _busyMessage = msg;
            _busySubtext = '${(p * 100).round()}%';
          });
        },
      );

      if (!mounted || runId != _activeRunId) return;
      setState(() {
        _result = res;
        _aiBasePath = res.outPath;
        _activeEngineTag = withFaceAndUpscaleAi ? 'print_gpen_ai' : 'print_studio';
        _srcW = res.srcWidth > 0 ? res.srcWidth : _srcW;
        _srcH = res.srcHeight > 0 ? res.srcHeight : _srcH;
        _splitPos = 0.5;
      });
      if (withFaceAndUpscaleAi && res.facesRestored > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
            content: Text(
              s.isAr
                  ? 'تم ترميم ${res.facesRestored} وجه بدقة استوديو + رفع جودة الصورة ✨'
                  : 'Restored ${res.facesRestored} face(s) + studio print quality ✨',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted || runId != _activeRunId) return;
      if (!e.toString().contains('Cancelled')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              s.isAr
                  ? 'تعذر التحميل (تأكد من النت أول مرة) — يمكنك استخدام «ترميم ألوان مطبوعة» بدون نت'
                  : 'Download/run failed — try offline Print Color Restore',
            ),
          ),
        );
      }
    } finally {
      if (mounted && runId == _activeRunId) {
        setState(() {
          _busy = false;
          _busyMessage = null;
          _busySubtext = null;
          _busyProgress = null;
        });
      }
    }
  }

  Future<void> _runAiUpscale(UpscaleAiModel model, AppStrings s) async {
    if (_busy) return;
    final runId = ++_activeRunId;
    final isX4 = model == UpscaleAiModel.realesrganX4;

    setState(() {
      _busy = true;
      _busyProgress = null;
      _busySubtext = null;
      _busyMessage = isX4
          ? (s.isAr
              ? 'جاري رفع الدقة 4× بالذكاء الاصطناعي...'
              : 'Running 4× AI Super-Resolution...')
          : (s.isAr
              ? 'جاري التحسين الاستوديوي 2× (RealPLKSR)...'
              : 'Running Studio 2× AI Upscaler...');
    });

    try {
      final ready = await ImageEnhancerService.isModelReady(model);
      if (!mounted || runId != _activeRunId) return;
      String modelPath;
      if (!ready) {
        setState(() {
          _busyMessage = isX4
              ? (s.isAr
                  ? 'جاري تحميل محرك Real-ESRGAN 4× (مرة واحدة)...'
                  : 'Downloading Real-ESRGAN 4× model (one-time)...')
              : (s.isAr
                  ? 'جاري تحميل محرك RealPLKSR 2× (مرة واحدة)...'
                  : 'Downloading RealPLKSR 2× model (one-time)...');
          _busyProgress = 0.0;
          _busySubtext = isX4
              ? (s.isAr
                  ? '4.6 ميجا فقط • يعمل بعدها بدون نت للأبد'
                  : 'Only 4.6 MB • 100% offline forever after')
              : (s.isAr
                  ? '28 ميجا • يُحفظ على هاتفك ويعمل بدون نت'
                  : '28 MB • Saved permanently for offline use');
        });
        modelPath = await ImageEnhancerService.ensureModelDownloaded(
          model,
          onProgress: (p, rec, tot) {
            if (!mounted || runId != _activeRunId) return;
            final rMb = (rec / (1024 * 1024)).toStringAsFixed(1);
            final tMb = (tot / (1024 * 1024)).toStringAsFixed(1);
            setState(() {
              _busyProgress = p;
              _busySubtext = '${(p * 100).round()}% • $rMb / $tMb MB';
            });
          },
        );
        if (!mounted || runId != _activeRunId) return;
        setState(() {
          if (isX4) {
            _esrganReady = true;
          } else {
            _plksrReady = true;
          }
        });
      } else {
        modelPath = await ImageEnhancerService.ensureModelDownloaded(model);
      }

      if (!mounted || runId != _activeRunId) return;
      setState(() {
        _busyMessage = isX4
            ? (s.isAr
                ? 'جاري معالجة الصورة ورفع الجودة 4×...'
                : 'Upscaling image 4× with AI...')
            : (s.isAr
                ? 'جاري تحسين التفاصيل بدقة 2×...'
                : 'Enhancing photo 2× with RealPLKSR...');
        _busyProgress = 0.02;
        _busySubtext = s.isAr ? 'جاري التجهيز...' : 'Preparing tiles...';
      });

      final res = await ImageEnhancerService.runAiUpscale(
        imagePath: _workingInputPath,
        model: model,
        modelPath: modelPath,
        clarity: _clarity * 0.5,
        denoise: 0.0, // AI model itself already denoises cleanly!
        autoTone: _autoTone * 0.6,
        vibrance: _vibrance * 0.7,
        onProgress: (p, done, total) {
          if (!mounted || runId != _activeRunId) return;
          setState(() {
            _busyProgress = p;
            _busySubtext = s.isAr
                ? '${(p * 100).round()}% • جزء $done من $total'
                : '${(p * 100).round()}% • Tile $done / $total';
          });
        },
      );

      if (!mounted || runId != _activeRunId) return;
      // Clear Flutter image cache for path if reused
      setState(() {
        _result = res;
        _aiBasePath = res.outPath;
        _activeEngineTag = res.engine;
        _srcW = res.srcWidth > 0 ? res.srcWidth : _srcW;
        _srcH = res.srcHeight > 0 ? res.srcHeight : _srcH;
        _splitPos = 0.5;
      });
    } catch (e) {
      if (!mounted || runId != _activeRunId) return;
      final msg = e.toString();
      if (!msg.contains('Cancelled')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              s.isAr
                  ? 'تعذر التحميل أو المعالجة (تأكد من الاتصال أول مرة) — يمكنك استخدام «تحسين فوري 2×» بدون نت'
                  : 'AI download/run failed — try Instant 2× HD offline',
            ),
          ),
        );
      }
    } finally {
      if (mounted && runId == _activeRunId) {
        setState(() {
          _busy = false;
          _busyMessage = null;
          _busySubtext = null;
          _busyProgress = null;
        });
      }
    }
  }

  Future<void> _runInstantEnhance({
    required bool upscale2x,
    required AppStrings s,
    bool reuseAiBase = false,
  }) async {
    if (_busy) return;
    final runId = ++_activeRunId;
    setState(() {
      _busy = true;
      _busyProgress = null;
      _busySubtext = null;
      _busyMessage = upscale2x
          ? (s.isAr ? 'جاري تحسين ورفع الدقة 2×...' : 'Enhancing & upscaling 2×...')
          : (s.isAr ? 'جاري تحسين الإضاءة والحدة...' : 'Enhancing clarity & lighting...');
    });

    try {
      final inputPath =
          (reuseAiBase && _aiBasePath != null && File(_aiBasePath!).existsSync())
              ? _aiBasePath!
              : _workingInputPath;
      final res = await ImageEnhancerService.runInstantStudioEnhance(
        imagePath: inputPath,
        upscale2x: upscale2x && !reuseAiBase,
        clarity: _clarity,
        denoise: _denoise,
        autoTone: _autoTone,
        vibrance: _vibrance,
      );
      if (!mounted || runId != _activeRunId) return;
      setState(() {
        _result = res;
        if (!reuseAiBase) {
          _aiBasePath = null;
          _activeEngineTag = res.engine;
        }
        if (res.srcWidth > 0 && !reuseAiBase) {
          _srcW = res.srcWidth;
          _srcH = res.srcHeight;
        }
      });
    } catch (e) {
      if (mounted && runId == _activeRunId && !e.toString().contains('Cancelled')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Enhance failed: $e')),
        );
      }
    } finally {
      if (mounted && runId == _activeRunId) {
        setState(() {
          _busy = false;
          _busyMessage = null;
          _busySubtext = null;
          _busyProgress = null;
        });
      }
    }
  }

  Future<void> _saveToGallery(AppStrings s) async {
    final res = _result;
    if (res == null || _busy) return;
    try {
      final exportPath = await ImageEnhancerService.prepareBlendedForGallery(
        originalPath: _workingInputPath,
        enhancedPath: res.outPath,
        strength: _enhanceStrength,
      );
      await Gal.putImage(exportPath, album: 'warda editor');
      if (!mounted) return;
      final pct = (_enhanceStrength * 100).round();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            s.isAr
                ? 'تم حفظ الصورة المحسّنة (${res.outWidth}×${res.outHeight} • $pct%) في المعرض ✓'
                : 'Saved enhanced HD photo (${res.outWidth}×${res.outHeight} • $pct%) ✓',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save to gallery: $e')),
        );
      }
    }
  }

  Future<void> _applyAndReturn(AppStrings s) async {
    final res = _result;
    final hasPerspectiveOnly =
        res == null && _workingInputPath != widget.imagePath;
    if ((res == null && !hasPerspectiveOnly) || _busy) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = true;
      _busyMessage = s.isAr ? 'جاري حفظ الصورة عالية الدقة...' : 'Saving HD image...';
    });
    try {
      final permanentPath = res != null
          ? await ImageEnhancerService.persistEnhancedImage(
              res.outPath,
              originalPath: _workingInputPath,
              strength: _enhanceStrength,
            )
          : await ImageEnhancerService.persistEnhancedImage(_workingInputPath);
      if (mounted) {
        Navigator.of(context).pop<String>(permanentPath);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasResult = _result != null && File(_result!.outPath).existsSync();

    String resBadge = '';
    if (_srcW > 0 && _srcH > 0) {
      if (hasResult) {
        resBadge =
            '${_srcW}×$_srcH  ➔  ${_result!.outWidth}×${_result!.outHeight}';
      } else {
        resBadge = '${_srcW}×$_srcH px';
      }
    }

    return Scaffold(
      backgroundColor: AppColors.workspaceBg(isDark),
      body: Column(
        children: [
          // ---- TOP HEADER ----
          Container(
            decoration: BoxDecoration(
              gradient: isDark ? null : AppColors.canvaHeaderGradient,
              color: isDark ? AppColors.darkSurface : null,
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 10, 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () {
                        ImageEnhancerService.cancelAll();
                        Navigator.of(context).pop();
                      },
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.isAr ? 'تحسين جودة الصورة HD' : 'AI HD Enhancer',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (resBadge.isNotEmpty)
                            Text(
                              resBadge,
                              style: TextStyle(
                                color: hasResult
                                    ? const Color(0xFF7CFFE8)
                                    : Colors.white.withValues(alpha: 0.8),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: s.isAr ? 'تصحيح زاوية الصورة المطبوعة' : 'Straighten Printed Photo',
                      icon: const Icon(
                        Icons.crop_free_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                      onPressed: _busy ? null : _openPerspectiveStraighten,
                    ),
                    if (hasResult)
                      IconButton(
                        tooltip: s.isAr ? 'حفظ في المعرض' : 'Save to Gallery',
                        icon: const Icon(
                          Icons.download_rounded,
                          color: Colors.white,
                          size: 21,
                        ),
                        onPressed: _busy ? null : () => _saveToGallery(s),
                      ),
                    if (!widget.standaloneMode)
                      GestureDetector(
                        onTap: (_busy ||
                                (!hasResult &&
                                    _workingInputPath == widget.imagePath))
                            ? null
                            : () => _applyAndReturn(s),
                        child: Opacity(
                          opacity: (hasResult ||
                                  _workingInputPath != widget.imagePath)
                              ? 1.0
                              : 0.45,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: AppColors.primaryViolet,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  s.isAr ? 'تطبيق' : 'Apply',
                                  style: const TextStyle(
                                    color: AppColors.primaryViolet,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // ---- INTERACTIVE BEFORE / AFTER COMPARISON STAGE ----
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: InteractiveViewer(
                    transformationController: _zoomCtrl,
                    minScale: 1.0,
                    maxScale: 6.0,
                    panEnabled: !_draggingSplit,
                    scaleEnabled: !_draggingSplit,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: AspectRatio(
                          aspectRatio: _aspectRatio,
                          child: Container(
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.borderSubtle(isDark),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.22),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: LayoutBuilder(
                              builder: (_, constraints) {
                                final w = constraints.maxWidth;
                                final splitX =
                                    (_splitPos * w).clamp(0.0, w);

                                if (!hasResult) {
                                  return Image.file(
                                    File(_workingInputPath),
                                    key: ValueKey(_workingInputPath),
                                    fit: BoxFit.fill,
                                  );
                                }

                                return Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    // Original base underneath the "After" side for 60fps real-time 0..100% strength blending!
                                    Image.file(
                                      File(_workingInputPath),
                                      fit: BoxFit.fill,
                                      gaplessPlayback: true,
                                    ),
                                    // Enhanced HD Result blended live at _enhanceStrength (0..100%)
                                    Opacity(
                                      opacity: _enhanceStrength.clamp(0.0, 1.0),
                                      child: Image.file(
                                        File(_result!.outPath),
                                        key: ValueKey(_result!.outPath),
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                    // Original Before (Clipped to left of split curtain)
                                    ClipRect(
                                      clipper: _SplitClipper(_splitPos),
                                      child: Image.file(
                                        File(_workingInputPath),
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                    // Crisp Before / After corner pills
                                    Positioned(
                                      top: 10,
                                      left: 10,
                                      child: _tagPill(
                                        s.isAr ? 'قبل' : 'BEFORE',
                                        Colors.black.withValues(alpha: 0.65),
                                      ),
                                    ),
                                    Positioned(
                                      top: 10,
                                      right: 10,
                                      child: _tagPill(
                                        s.isAr
                                            ? 'بعد HD • ${(_enhanceStrength * 100).round()}%'
                                            : 'AFTER • ${(_enhanceStrength * 100).round()}%',
                                        AppColors.primaryViolet
                                            .withValues(alpha: 0.90),
                                      ),
                                    ),
                                    // Vertical white divider line
                                    Positioned(
                                      left: splitX - 1.2,
                                      top: 0,
                                      bottom: 0,
                                      width: 2.4,
                                      child: IgnorePointer(
                                        child: Container(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    // Draggable Split Curtain Handle (generous 48px touch zone)
                                    Positioned(
                                      left: (splitX - 24).clamp(0.0, math.max(0.0, w - 48)),
                                      top: 0,
                                      bottom: 0,
                                      width: 48,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onHorizontalDragStart: (_) {
                                          setState(() => _draggingSplit = true);
                                        },
                                        onHorizontalDragUpdate: (d) {
                                          setState(() {
                                            _splitPos = (_splitPos +
                                                    d.delta.dx / math.max(1.0, w))
                                                .clamp(0.04, 0.96);
                                          });
                                        },
                                        onHorizontalDragEnd: (_) => setState(
                                            () => _draggingSplit = false),
                                        onHorizontalDragCancel: () => setState(
                                            () => _draggingSplit = false),
                                        child: Center(
                                          child: Container(
                                            width: 36,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              shape: BoxShape.circle,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.32),
                                                  blurRadius: 10,
                                                ),
                                              ],
                                            ),
                                            child: const Icon(
                                              Icons.compare_arrows_rounded,
                                              size: 20,
                                              color: AppColors.primaryViolet,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // Busy progress modal
                if (_busy)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.55),
                      child: Center(
                        child: Container(
                          width: 280,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: AppColors.cardSurface(isDark),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppColors.primaryViolet
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_busyProgress != null)
                                SizedBox(
                                  width: 52,
                                  height: 52,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      CircularProgressIndicator(
                                        value: _busyProgress!.clamp(0.0, 1.0),
                                        strokeWidth: 4.5,
                                        color: AppColors.primaryViolet,
                                        backgroundColor: AppColors.primaryViolet
                                            .withValues(alpha: 0.16),
                                      ),
                                      Text(
                                        '${(_busyProgress! * 100).round()}%',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.textPrimary(isDark),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                const CircularProgressIndicator(),
                              const SizedBox(height: 14),
                              Text(
                                _busyMessage ?? '',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary(isDark),
                                ),
                              ),
                              if (_busySubtext != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _busySubtext!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textMuted(isDark),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => _cancelActiveOperation(s),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.danger,
                                  side: BorderSide(
                                    color: AppColors.danger.withValues(alpha: 0.55),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 10,
                                  ),
                                ),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                label: Text(
                                  s.isAr ? 'إلغاء' : 'Cancel',
                                  style: const TextStyle(
                                    color: AppColors.danger,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // ---- BOTTOM CONTROLS PANEL ----
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(isDark),
              border: Border(
                top: BorderSide(color: AppColors.borderSubtle(isDark)),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Picsart-style Live Enhance Strength Slider (0 .. 100%)
                  if (hasResult) ...[
                    Row(
                      children: [
                        Icon(
                          Icons.auto_fix_high_rounded,
                          size: 16,
                          color: AppColors.primaryViolet,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          s.isAr ? 'مدى التحسين' : 'Intensity',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary(isDark),
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: AppColors.primaryViolet,
                              thumbColor: AppColors.primaryViolet,
                              inactiveTrackColor: AppColors.primaryViolet
                                  .withValues(alpha: 0.18),
                              trackHeight: 4,
                            ),
                            child: Slider(
                              value: (_enhanceStrength * 100).roundToDouble(),
                              min: 0,
                              max: 100,
                              divisions: 100,
                              onChanged: (v) {
                                setState(() => _enhanceStrength = v / 100.0);
                              },
                            ),
                          ),
                        ),
                        Container(
                          width: 44,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.primaryViolet
                                .withValues(alpha: isDark ? 0.28 : 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${(_enhanceStrength * 100).round()}%',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              color: AppColors.primaryViolet,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],

                  // Flagship Studio Restoration + AI Upscale Engines
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        // 0. Flagship Studio Print + AI Face Restoration (Real-ESRGAN 4x + Print Color Revive + GPEN Face AI!)
                        GestureDetector(
                          onTap: _busy
                              ? null
                              : () => _runPrintAndFaceRestore(
                                    withFaceAndUpscaleAi: true,
                                    s: s,
                                  ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              gradient: AppColors.primaryGradient,
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.primaryViolet
                                      .withValues(alpha: 0.35),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.face_retouching_natural_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  (_gpenReady && _esrganReady)
                                      ? (s.isAr
                                          ? 'ترميم وجوه ومطبوع AI ✓'
                                          : 'Face & Print AI ✓')
                                      : (s.isAr
                                          ? 'ترميم وجوه ومطبوع AI ✨'
                                          : 'Face & Print AI ✨'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),

                        // 0b. 4-Corner Perspective Straighten for Printed Photos
                        _engineChip(
                          icon: Icons.crop_free_rounded,
                          label: s.isAr ? 'تسطيح الزاوية' : 'Straighten',
                          active: _workingInputPath != widget.imagePath,
                          isDark: isDark,
                          onTap: _openPerspectiveStraighten,
                        ),
                        const SizedBox(width: 8),

                        // 0c. Instant Print Color & Glare Restore (100% Offline, zero download!)
                        _engineChip(
                          icon: Icons.photo_filter_rounded,
                          label: s.isAr ? 'ترميم ألوان مطبوعة' : 'Print Colors',
                          active: _activeEngineTag == 'print_studio',
                          isDark: isDark,
                          onTap: () => _runPrintAndFaceRestore(
                            withFaceAndUpscaleAi: false,
                            s: s,
                          ),
                        ),
                        const SizedBox(width: 8),

                        // 1. Real-ESRGAN 4x AI Super-Resolution
                        _engineChip(
                          icon: Icons.auto_awesome_rounded,
                          label: _esrganReady
                              ? (s.isAr ? 'رفع الدقة 4× ✓' : 'AI 4× ✓')
                              : (s.isAr ? 'رفع الدقة 4× (4.6M)' : 'AI 4×'),
                          active: _activeEngineTag == 'realesrgan_x4',
                          isDark: isDark,
                          onTap: () =>
                              _runAiUpscale(UpscaleAiModel.realesrganX4, s),
                        ),
                        const SizedBox(width: 8),

                        // 2. darktable RealPLKSR 2x Natural Photography AI
                        _engineChip(
                          icon: Icons.hd_rounded,
                          label: _plksrReady
                              ? (s.isAr ? 'استوديو AI 2× ✓' : 'Studio AI 2× ✓')
                              : (s.isAr ? 'استوديو AI 2×' : 'Studio AI 2×'),
                          active: _activeEngineTag == 'realplksr_x2',
                          isDark: isDark,
                          onTap: () =>
                              _runAiUpscale(UpscaleAiModel.realplksrX2, s),
                        ),
                        const SizedBox(width: 8),

                        // 3. Instant 2x HD Offline (Zero download!)
                        _engineChip(
                          icon: Icons.bolt_rounded,
                          label: s.isAr ? 'فوري 2× (بدون نت)' : 'Instant 2×',
                          active: _activeEngineTag == 'studio_2x',
                          isDark: isDark,
                          onTap: () =>
                              _runInstantEnhance(upscale2x: true, s: s),
                        ),
                        const SizedBox(width: 8),

                        // 4. Instant Lighting / Clarity / Denoise only
                        _engineChip(
                          icon: Icons.wb_sunny_outlined,
                          label: s.isAr ? 'إضاءة وحدّة' : 'Tone & Sharp',
                          active: _activeEngineTag == 'studio_enhance',
                          isDark: isDark,
                          onTap: () =>
                              _runInstantEnhance(upscale2x: false, s: s),
                        ),
                        const SizedBox(width: 8),

                        // 5. Fine-Tuning Sliders Toggle
                        _engineChip(
                          icon: Icons.tune_rounded,
                          label: s.isAr ? 'ضبط دقيق' : 'Fine Tune',
                          active: _showSliders,
                          isDark: isDark,
                          onTap: () =>
                              setState(() => _showSliders = !_showSliders),
                        ),
                      ],
                    ),
                  ),

                  // Optional Fine-Tune Sliders
                  if (_showSliders) ...[
                    const SizedBox(height: 10),
                    _sliderRow(
                      s.isAr ? 'الوضوح والحدة' : 'Clarity',
                      _clarity,
                      isDark,
                      (v) => setState(() => _clarity = v),
                    ),
                    _sliderRow(
                      s.isAr ? 'تقليل التشويش' : 'Denoise',
                      _denoise,
                      isDark,
                      (v) => setState(() => _denoise = v),
                    ),
                    _sliderRow(
                      s.isAr ? 'إضاءة وتباين' : 'Auto-Tone',
                      _autoTone,
                      isDark,
                      (v) => setState(() => _autoTone = v),
                    ),
                    _sliderRow(
                      s.isAr ? 'حيوية الألوان' : 'Vibrance',
                      _vibrance,
                      isDark,
                      (v) => setState(() => _vibrance = v),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryViolet,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _busy
                            ? null
                            : () => _runInstantEnhance(
                                  upscale2x: _activeEngineTag == 'studio_2x',
                                  s: s,
                                  reuseAiBase: _aiBasePath != null,
                                ),
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                        label: Text(
                          s.isAr ? 'تطبيق الضبط على الصورة' : 'Apply Fine-Tune',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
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

  Widget _tagPill(String text, Color bg) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  Widget _engineChip({
    required IconData icon,
    required String label,
    required bool active,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primaryViolet.withValues(alpha: isDark ? 0.30 : 0.14)
              : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active
                ? AppColors.primaryViolet
                : AppColors.borderSubtle(isDark),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active
                  ? AppColors.primaryViolet
                  : AppColors.textPrimary(isDark),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: active
                    ? AppColors.primaryViolet
                    : AppColors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    bool isDark,
    ValueChanged<double> onChanged,
  ) {
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Text(
              '$label (${(value * 100).round()}%)',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted(isDark),
              ),
            ),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(0.0, 1.0),
              min: 0.0,
              max: 1.0,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _SplitClipper extends CustomClipper<Rect> {
  final double fraction;
  const _SplitClipper(this.fraction);

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(covariant _SplitClipper oldClipper) =>
      oldClipper.fraction != fraction;
}
