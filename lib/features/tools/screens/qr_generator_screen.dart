import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/editor_screen.dart';

enum _QrContentType {
  url,
  whatsapp,
  facebook,
  instagram,
  tiktok,
  youtube,
  telegram,
  wifi,
  text,
  contact,
  phoneEmail,
}

enum QrModuleShape { square, rounded, dots, diamond, classy, bars }

enum QrEyeShape { square, rounded, circle, leaf }

enum QrFrameStyle { none, card, bannerBottom, gradientBorder, badgeTop }

enum QrLogoBadgeShape { circle, roundedSquare, none }

enum QrBrandLogo {
  none,
  facebook,
  instagram,
  whatsapp,
  tiktok,
  youtube,
  telegram,
  snapchat,
  x,
  linkedin,
  wifi,
  phone,
  email,
  location,
  store,
  star,
}

class _QrStyleConfig {
  final String data;
  final QrModuleShape moduleShape;
  final QrEyeShape eyeShape;
  final QrFrameStyle frameStyle;
  final String frameLabel;
  final Color fgColor;
  final bool useGradient;
  final List<Color> gradientColors;
  final Color? customEyeColor;
  final Color bgColor;
  final bool transparentBg;
  final QrBrandLogo brandLogo;
  final ui.Image? customLogoImage;
  final double logoSizeFraction;
  final QrLogoBadgeShape logoBadgeShape;

  const _QrStyleConfig({
    required this.data,
    required this.moduleShape,
    required this.eyeShape,
    required this.frameStyle,
    required this.frameLabel,
    required this.fgColor,
    required this.useGradient,
    required this.gradientColors,
    required this.customEyeColor,
    required this.bgColor,
    required this.transparentBg,
    required this.brandLogo,
    required this.customLogoImage,
    required this.logoSizeFraction,
    required this.logoBadgeShape,
  });

  bool get hasCenterLogo =>
      customLogoImage != null || brandLogo != QrBrandLogo.none;
}

/// Pro QR Code Studio for warda editor:
/// - 11 smart content templates (URL, WhatsApp, Facebook, Instagram, TikTok, YouTube,
///   Telegram, Wi-Fi, Text, vCard Contact, Phone/Email)
/// - 6 Data Module shapes + 4 Corner Eye shapes + 5 Frame styles with custom caption
/// - Solid colors, 10 curated Gradients, independent Eye Color, Transparent PNG support
/// - 16 crisp built-in Social/Brand vector logos + Custom Gallery Logo in center!
/// - Exports razor-sharp 2048x2048 PNG to Gallery, Share, or straight into warda Editor!
class QrGeneratorScreen extends ConsumerStatefulWidget {
  final bool returnForEditorInsert;

  const QrGeneratorScreen({
    super.key,
    this.returnForEditorInsert = false,
  });

  @override
  ConsumerState<QrGeneratorScreen> createState() => _QrGeneratorScreenState();
}

class _QrGeneratorScreenState extends ConsumerState<QrGeneratorScreen> {
  int _editorTab = 0; // 0: Content, 1: Shapes, 2: Colors, 3: Logo
  _QrContentType _contentType = _QrContentType.url;

  // Content controllers
  final TextEditingController _primaryCtrl =
      TextEditingController(text: 'https://warda.app');
  final TextEditingController _secondaryCtrl = TextEditingController();
  final TextEditingController _thirdCtrl = TextEditingController();
  final TextEditingController _fourthCtrl = TextEditingController();
  final TextEditingController _fileNameCtrl = TextEditingController();
  final TextEditingController _frameLabelCtrl =
      TextEditingController(text: 'امسح الكود');
  String _wifiSecurity = 'WPA'; // WPA | WEP | nopass
  bool _phoneEmailIsEmail = false;

  // Visual style state
  QrModuleShape _moduleShape = QrModuleShape.rounded;
  QrEyeShape _eyeShape = QrEyeShape.rounded;
  QrFrameStyle _frameStyle = QrFrameStyle.card;
  Color _fgColor = const Color(0xFF1A1033);
  bool _useGradient = true;
  List<Color> _gradientColors = const [Color(0xFF6D28D9), Color(0xFFEC4899)];
  Color? _customEyeColor;
  Color _bgColor = Colors.white;
  bool _transparentBg = false;

  // Center logo state
  QrBrandLogo _brandLogo = QrBrandLogo.none;
  String? _customLogoPath;
  ui.Image? _customLogoImage;
  double _logoSizeFraction = 0.22;
  QrLogoBadgeShape _logoBadgeShape = QrLogoBadgeShape.circle;

  bool _busy = false;

  static const List<Color> _solidSwatches = [
    Color(0xFF111827),
    Color(0xFF6D28D9),
    Color(0xFF1877F2),
    Color(0xFFE1306C),
    Color(0xFF25D366),
    Color(0xFFFF0000),
    Color(0xFF0088CC),
    Color(0xFF0EA5E9),
    Color(0xFFD97706),
    Color(0xFF059669),
    Color(0xFF7C2D12),
    Color(0xFF0F172A),
  ];

  static const List<({String nameAr, String nameEn, List<Color> colors})>
      _gradientPresets = [
    (nameAr: 'وردة', nameEn: 'Warda', colors: [Color(0xFF6D28D9), Color(0xFFEC4899)]),
    (nameAr: 'إنستغرام', nameEn: 'Insta', colors: [Color(0xFFF58529), Color(0xFFDD2A7B), Color(0xFF8134AF)]),
    (nameAr: 'فيسبوك', nameEn: 'Blue', colors: [Color(0xFF1877F2), Color(0xFF0EA5E9)]),
    (nameAr: 'واتساب', nameEn: 'Green', colors: [Color(0xFF128C7E), Color(0xFF25D366)]),
    (nameAr: 'تيك توك', nameEn: 'TikTok', colors: [Color(0xFF00C2CB), Color(0xFFFF0050)]),
    (nameAr: 'يوتيوب', nameEn: 'Red', colors: [Color(0xFFDC2626), Color(0xFFF97316)]),
    (nameAr: 'ذهبي', nameEn: 'Gold', colors: [Color(0xFFB45309), Color(0xFFF59E0B)]),
    (nameAr: 'محيط', nameEn: 'Ocean', colors: [Color(0xFF1E3A8A), Color(0xFF06B6D4)]),
    (nameAr: 'فخامة', nameEn: 'Luxury', colors: [Color(0xFF1F2937), Color(0xFF6D28D9)]),
    (nameAr: 'زمرد', nameEn: 'Emerald', colors: [Color(0xFF065F46), Color(0xFF10B981)]),
  ];

  static const List<Color> _bgSwatches = [
    Colors.white,
    Color(0xFFF8F5FF),
    Color(0xFFFFFBEB),
    Color(0xFFF0FDF4),
    Color(0xFFEFF6FF),
    Color(0xFF111827),
  ];

  @override
  void dispose() {
    _primaryCtrl.dispose();
    _secondaryCtrl.dispose();
    _thirdCtrl.dispose();
    _fourthCtrl.dispose();
    _fileNameCtrl.dispose();
    _frameLabelCtrl.dispose();
    _customLogoImage?.dispose();
    super.dispose();
  }

  String _buildQrPayload() {
    final p1 = _primaryCtrl.text.trim();
    final p2 = _secondaryCtrl.text.trim();
    final p3 = _thirdCtrl.text.trim();
    final p4 = _fourthCtrl.text.trim();

    switch (_contentType) {
      case _QrContentType.url:
        if (p1.isEmpty) return 'https://warda.app';
        if (!p1.startsWith('http://') && !p1.startsWith('https://')) {
          return 'https://$p1';
        }
        return p1;
      case _QrContentType.text:
        return p1.isEmpty ? 'warda editor' : p1;
      case _QrContentType.whatsapp:
        final digits = p1.replaceAll(RegExp(r'[^0-9+]'), '').replaceAll('+', '');
        final numStr = digits.isEmpty ? '201000000000' : digits;
        if (p2.isEmpty) return 'https://wa.me/$numStr';
        return 'https://wa.me/$numStr?text=${Uri.encodeComponent(p2)}';
      case _QrContentType.facebook:
        if (p1.isEmpty) return 'https://facebook.com';
        if (p1.startsWith('http')) return p1;
        return 'https://facebook.com/${p1.replaceFirst('@', '')}';
      case _QrContentType.instagram:
        if (p1.isEmpty) return 'https://instagram.com';
        if (p1.startsWith('http')) return p1;
        return 'https://instagram.com/${p1.replaceFirst('@', '')}';
      case _QrContentType.tiktok:
        if (p1.isEmpty) return 'https://tiktok.com';
        if (p1.startsWith('http')) return p1;
        final handle = p1.startsWith('@') ? p1 : '@$p1';
        return 'https://tiktok.com/$handle';
      case _QrContentType.youtube:
        if (p1.isEmpty) return 'https://youtube.com';
        if (p1.startsWith('http')) return p1;
        return 'https://youtube.com/@${p1.replaceFirst('@', '')}';
      case _QrContentType.telegram:
        if (p1.isEmpty) return 'https://t.me';
        if (p1.startsWith('http')) return p1;
        return 'https://t.me/${p1.replaceFirst('@', '')}';
      case _QrContentType.wifi:
        final ssid = _escapeWifi(p1.isEmpty ? 'MyWiFi' : p1);
        final pass = _escapeWifi(p2);
        return 'WIFI:T:$_wifiSecurity;S:$ssid;P:$pass;;';
      case _QrContentType.phoneEmail:
        if (_phoneEmailIsEmail) {
          final mail = p1.isEmpty ? 'hello@example.com' : p1;
          return p2.isEmpty
              ? 'mailto:$mail'
              : 'mailto:$mail?subject=${Uri.encodeComponent(p2)}';
        }
        final phone = p1.isEmpty ? '+201000000000' : p1;
        return 'tel:$phone';
      case _QrContentType.contact:
        final name = p1.isEmpty ? 'Warda User' : p1;
        final buf = StringBuffer()
          ..writeln('BEGIN:VCARD')
          ..writeln('VERSION:3.0')
          ..writeln('FN:$name');
        if (p2.isNotEmpty) buf.writeln('TEL:$p2');
        if (p3.isNotEmpty) buf.writeln('EMAIL:$p3');
        if (p4.isNotEmpty) buf.writeln('ORG:$p4');
        buf.write('END:VCARD');
        return buf.toString();
    }
  }

  String _escapeWifi(String v) =>
      v.replaceAll(r'\', r'\\').replaceAll(';', r'\;').replaceAll(',', r'\,').replaceAll(':', r'\:');

  void _selectContentType(_QrContentType type) {
    setState(() {
      _contentType = type;
      _primaryCtrl.clear();
      _secondaryCtrl.clear();
      _thirdCtrl.clear();
      _fourthCtrl.clear();

      // Smart automatic brand logo + colors when choosing social/service types!
      if (_customLogoImage == null) {
        switch (type) {
          case _QrContentType.facebook:
            _brandLogo = QrBrandLogo.facebook;
            _useGradient = true;
            _gradientColors = const [Color(0xFF1877F2), Color(0xFF0A58CA)];
            _frameLabelCtrl.text = 'تابعنا على فيسبوك';
          case _QrContentType.instagram:
            _brandLogo = QrBrandLogo.instagram;
            _useGradient = true;
            _gradientColors = const [Color(0xFFF58529), Color(0xFFDD2A7B), Color(0xFF8134AF)];
            _frameLabelCtrl.text = 'تابعنا على إنستغرام';
          case _QrContentType.whatsapp:
            _brandLogo = QrBrandLogo.whatsapp;
            _useGradient = true;
            _gradientColors = const [Color(0xFF128C7E), Color(0xFF25D366)];
            _frameLabelCtrl.text = 'تواصل عبر واتساب';
          case _QrContentType.tiktok:
            _brandLogo = QrBrandLogo.tiktok;
            _useGradient = true;
            _gradientColors = const [Color(0xFF111827), Color(0xFFFF0050)];
            _frameLabelCtrl.text = 'تابعنا على تيك توك';
          case _QrContentType.youtube:
            _brandLogo = QrBrandLogo.youtube;
            _useGradient = true;
            _gradientColors = const [Color(0xFFCC0000), Color(0xFFFF3B30)];
            _frameLabelCtrl.text = 'اشترك في قناتنا';
          case _QrContentType.telegram:
            _brandLogo = QrBrandLogo.telegram;
            _useGradient = true;
            _gradientColors = const [Color(0xFF0088CC), Color(0xFF38BDF8)];
            _frameLabelCtrl.text = 'انضم عبر تليجرام';
          case _QrContentType.wifi:
            _brandLogo = QrBrandLogo.wifi;
            _useGradient = true;
            _gradientColors = const [Color(0xFF4F46E5), Color(0xFF0EA5E9)];
            _frameLabelCtrl.text = 'امسح للاتصال بـ Wi-Fi';
          case _QrContentType.phoneEmail:
            _brandLogo =
                _phoneEmailIsEmail ? QrBrandLogo.email : QrBrandLogo.phone;
            _frameLabelCtrl.text = 'امسح للتواصل';
          case _QrContentType.contact:
            _brandLogo = QrBrandLogo.phone;
            _frameLabelCtrl.text = 'احفظ جهة الاتصال';
          case _QrContentType.url:
            _brandLogo = QrBrandLogo.none;
            _frameLabelCtrl.text = 'امسح الكود';
          case _QrContentType.text:
            _brandLogo = QrBrandLogo.none;
            _frameLabelCtrl.text = 'امسح الكود';
        }
      }
    });
  }

  Future<void> _pickCustomLogo() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 640,
        maxHeight: 640,
      );
      if (picked == null || !mounted) return;
      final bytes = await File(picked.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final imgObj = frame.image;
      if (!mounted) {
        imgObj.dispose();
        return;
      }
      setState(() {
        _customLogoImage?.dispose();
        _customLogoImage = imgObj;
        _customLogoPath = picked.path;
        _brandLogo = QrBrandLogo.none;
      });
    } catch (e) {
      _snack('Could not load logo: $e', error: true);
    }
  }

  _QrStyleConfig _currentConfig() => _QrStyleConfig(
        data: _buildQrPayload(),
        moduleShape: _moduleShape,
        eyeShape: _eyeShape,
        frameStyle: _frameStyle,
        frameLabel: _frameLabelCtrl.text.trim(),
        fgColor: _fgColor,
        useGradient: _useGradient,
        gradientColors: _gradientColors,
        customEyeColor: _customEyeColor,
        bgColor: _bgColor,
        transparentBg: _transparentBg,
        brandLogo: _brandLogo,
        customLogoImage: _customLogoImage,
        logoSizeFraction: _logoSizeFraction,
        logoBadgeShape: _logoBadgeShape,
      );

  /// Renders the QR card offscreen at crisp 2048px print-ready PNG resolution!
  Future<Uint8List?> _renderHighResPng({int sizePx = 1800}) async {
    final cfg = _currentConfig();
    final hasBanner = cfg.frameStyle == QrFrameStyle.bannerBottom ||
        cfg.frameStyle == QrFrameStyle.badgeTop;
    final int outW = sizePx;
    final int outH = hasBanner ? (sizePx * 1.16).round() : sizePx;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );
    final painter = _ProQrPainter(config: cfg);
    painter.paint(canvas, Size(outW.toDouble(), outH.toDouble()));
    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(outW, outH);
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    uiImage.dispose();
    picture.dispose();
    return byteData?.buffer.asUint8List();
  }

  String _resolvedExportBaseName() {
    final typed = _fileNameCtrl.text
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (typed.isNotEmpty) return typed;
    return 'QR ${_contentType.name}';
  }

  Future<void> _saveToGallery() async {
    final isAr = AppStrings.of(context).isAr;
    setState(() => _busy = true);
    try {
      final png = await _renderHighResPng(sizePx: 1800);
      if (png == null) throw Exception('QR render failed');
      final tmp = await getTemporaryDirectory();
      final name = _resolvedExportBaseName();
      final file = File('${tmp.path}/$name.png');
      await file.writeAsBytes(png, flush: true);

      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) await Gal.requestAccess(toAlbum: true);
      await Gal.putImage(file.path, album: 'warda editor');
      _snack(
        isAr
            ? 'تم حفظ باركود QR بدقة عالية في المعرض ✓'
            : 'Saved HD QR Code to Gallery ✓',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareQr() async {
    final isAr = AppStrings.of(context).isAr;
    setState(() => _busy = true);
    try {
      final png = await _renderHighResPng(sizePx: 1800);
      if (png == null) throw Exception('QR render failed');
      final tmp = await getTemporaryDirectory();
      final name = _resolvedExportBaseName();
      final file = File('${tmp.path}/$name.png');
      await file.writeAsBytes(png, flush: true);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png', name: '$name.png')],
        subject: name,
        text: isAr ? 'باركود QR من warda editor' : 'QR Code from warda editor',
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openInEditor() async {
    setState(() => _busy = true);
    try {
      final png = await _renderHighResPng(sizePx: 1600);
      if (png == null) throw Exception('QR render failed');
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/warda_qr_assets');
      if (!await dir.exists()) await dir.create(recursive: true);
      final name = _resolvedExportBaseName();
      final file = File(
        '${dir.path}/qr_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(png, flush: true);
      if (!mounted) return;

      if (widget.returnForEditorInsert) {
        Navigator.of(context).pop<String>(file.path);
        return;
      }

      final hasBanner = _frameStyle == QrFrameStyle.bannerBottom ||
          _frameStyle == QrFrameStyle.badgeTop;
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: file.path,
            fullResPath: file.path,
            name: name,
            width: 1600,
            height: hasBanner ? 1856 : 1600,
          );
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      _snack('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.of(context).isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cfg = _currentConfig();
    final hasBanner = cfg.frameStyle == QrFrameStyle.bannerBottom ||
        cfg.frameStyle == QrFrameStyle.badgeTop;

    final tabs = [
      (icon: Icons.edit_note_rounded, label: isAr ? 'المحتوى' : 'Content'),
      (icon: Icons.category_rounded, label: isAr ? 'الأشكال' : 'Shapes'),
      (icon: Icons.palette_rounded, label: isAr ? 'الألوان' : 'Colors'),
      (icon: Icons.verified_rounded, label: isAr ? 'الشعار' : 'Logo'),
    ];

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF7F5FC),
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
        elevation: 0,
        title: Text(
          isAr ? 'استوديو إنشاء باركود QR' : 'Pro QR Code Studio',
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5),
        ),
        actions: [
          IconButton(
            tooltip: isAr ? 'مشاركة QR' : 'Share QR',
            onPressed: _busy ? null : _shareQr,
            icon: const Icon(Icons.share_rounded, size: 21),
          ),
        ],
      ),
      body: Column(
        children: [
          // 1. LIVE HIGH-RES QR PREVIEW STAGE
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(
              gradient: isDark
                  ? const LinearGradient(
                      colors: [Color(0xFF1A162B), Color(0xFF120F1F)],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    )
                  : const LinearGradient(
                      colors: [Color(0xFFEDE7FB), Color(0xFFF7F5FC)],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: hasBanner ? 205 : 220,
                    height: hasBanner ? 238 : 220,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: _transparentBg
                          ? null
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.14),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                    ),
                    child: CustomPaint(
                      painter: _ProQrPainter(
                        config: cfg,
                        showTransparencyGrid: _transparentBg,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    isAr
                        ? 'تصحيح أخطاء عالي (Level H 30%) • قابل للمسح بأي كاميرا ✓'
                        : 'High Error Correction (Level H 30%) • Scannable ✓',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryViolet,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 2. EDITOR TABS (Content | Shapes | Colors | Logo)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            color: isDark ? AppColors.darkSurface : Colors.white,
            child: Row(
              children: List.generate(tabs.length, (i) {
                final active = _editorTab == i;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _editorTab = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        gradient: active ? AppColors.primaryGradient : null,
                        color: active
                            ? null
                            : (isDark
                                ? AppColors.darkElevated
                                : const Color(0xFFF3F0FA)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            tabs[i].icon,
                            size: 16,
                            color: active
                                ? Colors.white
                                : AppColors.textMuted(isDark),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              tabs[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: active
                                    ? Colors.white
                                    : AppColors.textPrimary(isDark),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),

          // 3. TAB CONTENT
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
              children: [
                if (_editorTab == 0) _buildContentTab(isAr, isDark),
                if (_editorTab == 1) _buildShapesTab(isAr, isDark),
                if (_editorTab == 2) _buildColorsTab(isAr, isDark),
                if (_editorTab == 3) _buildLogoTab(isAr, isDark),
              ],
            ),
          ),

          // 4. BOTTOM EXPORT BAR
          Container(
            padding: EdgeInsets.fromLTRB(
              14,
              10,
              14,
              10 + MediaQuery.paddingOf(context).bottom,
            ),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : Colors.white,
              border: Border(
                top: BorderSide(color: AppColors.borderSubtle(isDark)),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _saveToGallery,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryViolet,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.download_rounded,
                            size: 18, color: Colors.white),
                    label: Text(
                      isAr ? 'حفظ HD بالمعرض' : 'Save HD',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _openInEditor,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primaryViolet,
                      side: BorderSide(
                        color: AppColors.primaryViolet.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: Icon(
                      widget.returnForEditorInsert
                          ? Icons.add_circle_outline_rounded
                          : Icons.brush_rounded,
                      size: 17,
                    ),
                    label: Text(
                      widget.returnForEditorInsert
                          ? (isAr ? 'إضافة للتصميم' : 'Add to Design')
                          : (isAr ? 'فتح في المحرر' : 'Open in Editor'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionCard(bool isDark, Widget child) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardSurface(isDark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle(isDark)),
      ),
      child: child,
    );
  }

  // -------------------- TAB 1: CONTENT --------------------

  Widget _buildContentTab(bool isAr, bool isDark) {
    final types = [
      (_QrContentType.url, isAr ? 'رابط' : 'Link', Icons.link_rounded),
      (_QrContentType.whatsapp, isAr ? 'واتساب' : 'WhatsApp', Icons.chat_rounded),
      (_QrContentType.facebook, isAr ? 'فيسبوك' : 'Facebook', Icons.facebook_rounded),
      (_QrContentType.instagram, isAr ? 'إنستغرام' : 'Instagram', Icons.camera_alt_rounded),
      (_QrContentType.tiktok, isAr ? 'تيك توك' : 'TikTok', Icons.music_note_rounded),
      (_QrContentType.youtube, isAr ? 'يوتيوب' : 'YouTube', Icons.play_circle_filled_rounded),
      (_QrContentType.telegram, isAr ? 'تليجرام' : 'Telegram', Icons.send_rounded),
      (_QrContentType.wifi, isAr ? 'واي فاي' : 'Wi-Fi', Icons.wifi_rounded),
      (_QrContentType.text, isAr ? 'نص' : 'Text', Icons.notes_rounded),
      (_QrContentType.phoneEmail, isAr ? 'اتصال / بريد' : 'Call / Mail', Icons.call_rounded),
      (_QrContentType.contact, isAr ? 'جهة اتصال' : 'vCard', Icons.contact_page_rounded),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          isDark,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'نوع الباركود' : 'QR Code Type',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in types)
                    ChoiceChip(
                      avatar: Icon(
                        t.$3,
                        size: 15,
                        color: _contentType == t.$1
                            ? Colors.white
                            : AppColors.primaryViolet,
                      ),
                      label: Text(
                        t.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 11.5,
                          color: _contentType == t.$1 ? Colors.white : null,
                        ),
                      ),
                      selected: _contentType == t.$1,
                      selectedColor: AppColors.primaryViolet,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _selectContentType(t.$1),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              ..._buildDynamicContentFields(isAr, isDark),
              const SizedBox(height: 10),
              TextField(
                controller: _fileNameCtrl,
                decoration: InputDecoration(
                  labelText: isAr
                      ? 'اسم الملف عند الحفظ (اختياري)'
                      : 'Export File Name (optional)',
                  hintText: isAr ? 'مثال: QR صفحتنا' : 'e.g. My Page QR',
                  prefixIcon: const Icon(Icons.label_outline_rounded, size: 19),
                  filled: true,
                  fillColor: AppColors.chipFill(isDark),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildDynamicContentFields(bool isAr, bool isDark) {
    Widget field(
      TextEditingController ctrl,
      String label,
      String hint, {
      int maxLines = 1,
      TextInputType? keyboard,
      bool pasteBtn = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: ctrl,
          maxLines: maxLines,
          keyboardType: keyboard,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            filled: true,
            fillColor: AppColors.chipFill(isDark),
            suffixIcon: pasteBtn
                ? IconButton(
                    tooltip: isAr ? 'لصق' : 'Paste',
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      if (data?.text != null) {
                        ctrl.text = data!.text!;
                        setState(() {});
                      }
                    },
                  )
                : null,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      );
    }

    switch (_contentType) {
      case _QrContentType.url:
        return [
          field(
            _primaryCtrl,
            isAr ? 'الرابط (URL)' : 'Website URL',
            'https://example.com',
            keyboard: TextInputType.url,
            pasteBtn: true,
          ),
        ];
      case _QrContentType.text:
        return [
          field(
            _primaryCtrl,
            isAr ? 'النص أو الرسالة' : 'Text / Message',
            isAr ? 'اكتب أي نص عربي أو إنجليزي...' : 'Enter any text...',
            maxLines: 3,
            pasteBtn: true,
          ),
        ];
      case _QrContentType.whatsapp:
        return [
          field(
            _primaryCtrl,
            isAr ? 'رقم الواتساب بكود الدولة' : 'WhatsApp Number (with country code)',
            '201012345678',
            keyboard: TextInputType.phone,
          ),
          field(
            _secondaryCtrl,
            isAr ? 'رسالة تلقائية (اختياري)' : 'Pre-filled message (optional)',
            isAr ? 'مرحباً، أريد الاستفسار عن...' : 'Hello!',
          ),
        ];
      case _QrContentType.facebook:
        return [
          field(
            _primaryCtrl,
            isAr ? 'اسم الصفحة أو رابط فيسبوك' : 'Facebook Page Username or URL',
            'https://facebook.com/yourpage',
            keyboard: TextInputType.url,
            pasteBtn: true,
          ),
        ];
      case _QrContentType.instagram:
        return [
          field(
            _primaryCtrl,
            isAr ? 'حساب إنستغرام (@username أو الرابط)' : 'Instagram @username or URL',
            '@youraccount',
            pasteBtn: true,
          ),
        ];
      case _QrContentType.tiktok:
        return [
          field(
            _primaryCtrl,
            isAr ? 'حساب تيك توك (@username أو الرابط)' : 'TikTok @username or URL',
            '@youraccount',
            pasteBtn: true,
          ),
        ];
      case _QrContentType.youtube:
        return [
          field(
            _primaryCtrl,
            isAr ? 'رابط القناة أو الفيديو' : 'YouTube Channel or Video URL',
            'https://youtube.com/@channel',
            keyboard: TextInputType.url,
            pasteBtn: true,
          ),
        ];
      case _QrContentType.telegram:
        return [
          field(
            _primaryCtrl,
            isAr ? 'معرّف تليجرام (@username أو الرابط)' : 'Telegram @username or URL',
            '@username',
            pasteBtn: true,
          ),
        ];
      case _QrContentType.wifi:
        return [
          field(
            _primaryCtrl,
            isAr ? 'اسم شبكة الواي فاي (SSID)' : 'Wi-Fi Network Name (SSID)',
            'MyHomeWiFi',
          ),
          field(
            _secondaryCtrl,
            isAr ? 'كلمة مرور الواي فاي' : 'Wi-Fi Password',
            '********',
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              children: [
                for (final sec in [
                  ('WPA', 'WPA / WPA2'),
                  ('WEP', 'WEP'),
                  ('nopass', isAr ? 'بدون كلمة سر' : 'Open'),
                ])
                  ChoiceChip(
                    label: Text(sec.$2,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _wifiSecurity == sec.$1 ? Colors.white : null)),
                    selected: _wifiSecurity == sec.$1,
                    selectedColor: AppColors.primaryViolet,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _wifiSecurity = sec.$1),
                  ),
              ],
            ),
          ),
        ];
      case _QrContentType.phoneEmail:
        return [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: Center(
                      child: Text(isAr ? 'رقم هاتف' : 'Phone',
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: !_phoneEmailIsEmail ? Colors.white : null)),
                    ),
                    selected: !_phoneEmailIsEmail,
                    selectedColor: AppColors.primaryViolet,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _phoneEmailIsEmail = false;
                      if (_customLogoImage == null) _brandLogo = QrBrandLogo.phone;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: Center(
                      child: Text(isAr ? 'بريد إلكتروني' : 'Email',
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: _phoneEmailIsEmail ? Colors.white : null)),
                    ),
                    selected: _phoneEmailIsEmail,
                    selectedColor: AppColors.primaryViolet,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _phoneEmailIsEmail = true;
                      if (_customLogoImage == null) _brandLogo = QrBrandLogo.email;
                    }),
                  ),
                ),
              ],
            ),
          ),
          field(
            _primaryCtrl,
            _phoneEmailIsEmail
                ? (isAr ? 'البريد الإلكتروني' : 'Email Address')
                : (isAr ? 'رقم الهاتف' : 'Phone Number'),
            _phoneEmailIsEmail ? 'name@example.com' : '+201012345678',
            keyboard: _phoneEmailIsEmail
                ? TextInputType.emailAddress
                : TextInputType.phone,
          ),
          if (_phoneEmailIsEmail)
            field(
              _secondaryCtrl,
              isAr ? 'عنوان الرسالة (اختياري)' : 'Subject (optional)',
              isAr ? 'تواصل جديد' : 'Hello',
            ),
        ];
      case _QrContentType.contact:
        return [
          field(_primaryCtrl, isAr ? 'الاسم الكامل' : 'Full Name',
              isAr ? 'أحمد محمد' : 'John Doe'),
          field(_secondaryCtrl, isAr ? 'رقم الهاتف' : 'Phone', '+201012345678',
              keyboard: TextInputType.phone),
          field(_thirdCtrl, isAr ? 'البريد الإلكتروني' : 'Email', 'name@mail.com',
              keyboard: TextInputType.emailAddress),
          field(_fourthCtrl, isAr ? 'الشركة / المسمى' : 'Company / Role',
              isAr ? 'استوديو التصميم' : 'Design Studio'),
        ];
    }
  }

  // -------------------- TAB 2: SHAPES & FRAMES --------------------

  Widget _buildShapesTab(bool isAr, bool isDark) {
    final moduleShapes = [
      (QrModuleShape.square, isAr ? 'مربع' : 'Square', Icons.crop_square_rounded),
      (QrModuleShape.rounded, isAr ? 'ناعم' : 'Rounded', Icons.rounded_corner_rounded),
      (QrModuleShape.dots, isAr ? 'نقاط' : 'Dots', Icons.circle_outlined),
      (QrModuleShape.diamond, isAr ? 'معين' : 'Diamond', Icons.diamond_outlined),
      (QrModuleShape.classy, isAr ? 'كلاسيك' : 'Classy', Icons.auto_awesome_rounded),
      (QrModuleShape.bars, isAr ? 'أشرطة' : 'Bars', Icons.view_week_rounded),
    ];

    final eyeShapes = [
      (QrEyeShape.square, isAr ? 'مربع' : 'Square'),
      (QrEyeShape.rounded, isAr ? 'ناعم' : 'Rounded'),
      (QrEyeShape.circle, isAr ? 'دائري' : 'Circle'),
      (QrEyeShape.leaf, isAr ? 'ورقة' : 'Leaf'),
    ];

    final frames = [
      (QrFrameStyle.none, isAr ? 'بدون' : 'None'),
      (QrFrameStyle.card, isAr ? 'بطاقة' : 'Card'),
      (QrFrameStyle.bannerBottom, isAr ? 'شريط سفلي' : 'Bottom Banner'),
      (QrFrameStyle.badgeTop, isAr ? 'عنوان علوي' : 'Top Badge'),
      (QrFrameStyle.gradientBorder, isAr ? 'إطار ملون' : 'Color Border'),
    ];

    return Column(
      children: [
        _sectionCard(
          isDark,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isAr ? 'شكل نقاط الباركود' : 'Data Pattern Style',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in moduleShapes)
                    ChoiceChip(
                      avatar: Icon(
                        m.$3,
                        size: 16,
                        color: _moduleShape == m.$1
                            ? Colors.white
                            : AppColors.primaryViolet,
                      ),
                      label: Text(
                        m.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: _moduleShape == m.$1 ? Colors.white : null,
                        ),
                      ),
                      selected: _moduleShape == m.$1,
                      selectedColor: AppColors.primaryViolet,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _moduleShape = m.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                isAr ? 'شكل زوايا الباركود (العيون)' : 'Corner Eye Style',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in eyeShapes)
                    ChoiceChip(
                      label: Text(
                        e.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: _eyeShape == e.$1 ? Colors.white : null,
                        ),
                      ),
                      selected: _eyeShape == e.$1,
                      selectedColor: AppColors.primaryViolet,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _eyeShape = e.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                isAr ? 'إطار وعنوان الباركود' : 'QR Frame & Caption',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in frames)
                    ChoiceChip(
                      label: Text(
                        f.$2,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: _frameStyle == f.$1 ? Colors.white : null,
                        ),
                      ),
                      selected: _frameStyle == f.$1,
                      selectedColor: AppColors.primaryViolet,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _frameStyle = f.$1),
                    ),
                ],
              ),
              if (_frameStyle == QrFrameStyle.bannerBottom ||
                  _frameStyle == QrFrameStyle.badgeTop) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _frameLabelCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: isAr ? 'النص داخل الإطار' : 'Frame Caption',
                    hintText: isAr ? 'امسح الكود' : 'SCAN ME',
                    filled: true,
                    fillColor: AppColors.chipFill(isDark),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(13),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // -------------------- TAB 3: COLORS & GRADIENTS --------------------

  Widget _buildColorsTab(bool isAr, bool isDark) {
    return _sectionCard(
      isDark,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                isAr ? 'لون متدرج للباركود' : 'Gradient QR Color',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const Spacer(),
              Switch(
                value: _useGradient,
                activeTrackColor: AppColors.primaryViolet,
                onChanged: (v) => setState(() => _useGradient = v),
              ),
            ],
          ),
          if (_useGradient) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in _gradientPresets)
                  GestureDetector(
                    onTap: () => setState(() => _gradientColors = g.colors),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: g.colors),
                        borderRadius: BorderRadius.circular(99),
                        border: _gradientColors == g.colors
                            ? Border.all(
                                color: isDark ? Colors.white : Colors.black,
                                width: 2.2,
                              )
                            : null,
                      ),
                      child: Text(
                        isAr ? g.nameAr : g.nameEn,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in _solidSwatches)
                  _colorDot(
                    c,
                    selected: _fgColor == c,
                    onTap: () => setState(() => _fgColor = c),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(
            isAr ? 'لون زوايا الباركود (العيون)' : 'Corner Eyes Color',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: Text(
                  isAr ? 'نفس اللون' : 'Match',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                    color: _customEyeColor == null ? Colors.white : null,
                  ),
                ),
                selected: _customEyeColor == null,
                selectedColor: AppColors.primaryViolet,
                showCheckmark: false,
                onSelected: (_) => setState(() => _customEyeColor = null),
              ),
              for (final c in _solidSwatches.take(8))
                _colorDot(
                  c,
                  selected: _customEyeColor == c,
                  onTap: () => setState(() => _customEyeColor = c),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                isAr ? 'خلفية شفافة (PNG مفرّغ)' : 'Transparent Background',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const Spacer(),
              Switch(
                value: _transparentBg,
                activeTrackColor: AppColors.primaryViolet,
                onChanged: (v) => setState(() => _transparentBg = v),
              ),
            ],
          ),
          if (!_transparentBg) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in _bgSwatches)
                  _colorDot(
                    c,
                    selected: _bgColor == c,
                    onTap: () => setState(() => _bgColor = c),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _colorDot(
    Color color, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? AppColors.primaryViolet : Colors.grey.shade400,
            width: selected ? 3.0 : 1.0,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check_rounded,
                size: 16,
                color: color.computeLuminance() > 0.6 ? Colors.black : Colors.white,
              )
            : null,
      ),
    );
  }

  // -------------------- TAB 4: CENTER LOGO (SOCIAL + CUSTOM GALLERY) --------------------

  Widget _buildLogoTab(bool isAr, bool isDark) {
    final logos = [
      (QrBrandLogo.none, isAr ? 'بدون' : 'None'),
      (QrBrandLogo.facebook, isAr ? 'فيسبوك' : 'Facebook'),
      (QrBrandLogo.instagram, isAr ? 'إنستغرام' : 'Instagram'),
      (QrBrandLogo.whatsapp, isAr ? 'واتساب' : 'WhatsApp'),
      (QrBrandLogo.tiktok, isAr ? 'تيك توك' : 'TikTok'),
      (QrBrandLogo.youtube, isAr ? 'يوتيوب' : 'YouTube'),
      (QrBrandLogo.telegram, isAr ? 'تليجرام' : 'Telegram'),
      (QrBrandLogo.snapchat, isAr ? 'سناب' : 'Snapchat'),
      (QrBrandLogo.x, isAr ? 'إكس X' : 'X'),
      (QrBrandLogo.linkedin, isAr ? 'لينكدإن' : 'LinkedIn'),
      (QrBrandLogo.wifi, isAr ? 'واي فاي' : 'Wi-Fi'),
      (QrBrandLogo.phone, isAr ? 'اتصال' : 'Phone'),
      (QrBrandLogo.email, isAr ? 'بريد' : 'Email'),
      (QrBrandLogo.location, isAr ? 'موقع' : 'Location'),
      (QrBrandLogo.store, isAr ? 'متجر' : 'Store'),
      (QrBrandLogo.star, isAr ? 'نجمة' : 'Star'),
    ];

    return _sectionCard(
      isDark,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Custom logo upload from phone Gallery
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _pickCustomLogo,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryViolet,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                  icon: const Icon(Icons.add_photo_alternate_rounded,
                      size: 19, color: Colors.white),
                  label: Text(
                    _customLogoPath == null
                        ? (isAr ? 'اختر شعارك الخاص من المعرض' : 'Pick Custom Logo from Gallery')
                        : (isAr ? 'تغيير الشعار المخصّص' : 'Change Custom Logo'),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: Colors.white),
                  ),
                ),
              ),
              if (_customLogoImage != null) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: isAr ? 'إزالة الشعار المخصص' : 'Remove custom logo',
                  onPressed: () {
                    setState(() {
                      _customLogoImage?.dispose();
                      _customLogoImage = null;
                      _customLogoPath = null;
                    });
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Text(
            isAr ? 'شعارات السوشيال ميديا والأيقونات الجاهزة' : 'Social Media & Built-in Center Logos',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.92,
            ),
            itemCount: logos.length,
            itemBuilder: (_, idx) {
              final item = logos[idx];
              final selected = _customLogoImage == null && _brandLogo == item.$1;
              return GestureDetector(
                onTap: () {
                  setState(() {
                    _customLogoImage?.dispose();
                    _customLogoImage = null;
                    _customLogoPath = null;
                    _brandLogo = item.$1;
                  });
                },
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: selected
                        ? AppColors.primaryViolet.withValues(alpha: 0.14)
                        : AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected
                          ? AppColors.primaryViolet
                          : AppColors.borderSubtle(isDark),
                      width: selected ? 2.0 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: item.$1 == QrBrandLogo.none
                            ? Icon(
                                Icons.block_rounded,
                                size: 22,
                                color: AppColors.textMuted(isDark),
                              )
                            : CustomPaint(
                                painter: _BrandLogoPreviewPainter(item.$1),
                              ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: selected
                              ? AppColors.primaryViolet
                              : AppColors.textPrimary(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (_brandLogo != QrBrandLogo.none || _customLogoImage != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  isAr ? 'حجم الشعار بالمنتصف' : 'Center Logo Size',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
                const Spacer(),
                Text(
                  '${(_logoSizeFraction * 100).round()}%',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: AppColors.primaryViolet,
                  ),
                ),
              ],
            ),
            Slider(
              value: _logoSizeFraction,
              min: 0.16,
              max: 0.28,
              activeColor: AppColors.primaryViolet,
              onChanged: (v) => setState(() => _logoSizeFraction = v),
            ),
            const SizedBox(height: 4),
            Text(
              isAr ? 'شكل خلفية الشعار' : 'Logo Badge Shape',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final b in [
                  (QrLogoBadgeShape.circle, isAr ? 'دائري' : 'Circle'),
                  (QrLogoBadgeShape.roundedSquare, isAr ? 'مربع ناعم' : 'Rounded'),
                  (QrLogoBadgeShape.none, isAr ? 'بدون خلفية' : 'No Badge'),
                ])
                  ChoiceChip(
                    label: Text(
                      b.$2,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 11.5,
                        color: _logoBadgeShape == b.$1 ? Colors.white : null,
                      ),
                    ),
                    selected: _logoBadgeShape == b.$1,
                    selectedColor: AppColors.primaryViolet,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _logoBadgeShape = b.$1),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// =============================================================================
// HIGH-RESOLUTION CUSTOM VECTOR QR PAINTER (Preview + 2048px Export)
// =============================================================================

class _ProQrPainter extends CustomPainter {
  final _QrStyleConfig config;
  final bool showTransparencyGrid;

  const _ProQrPainter({
    required this.config,
    this.showTransparencyGrid = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;

    // Preview-only subtle checkerboard when Transparent PNG is active
    if (showTransparencyGrid && config.transparentBg) {
      final rrect = RRect.fromRectAndRadius(
        fullRect,
        Radius.circular(size.width * 0.08),
      );
      canvas.save();
      canvas.clipRRect(rrect);
      final cell = math.max(8.0, size.width / 18);
      final p1 = Paint()..color = const Color(0xFFE5E7EB);
      final p2 = Paint()..color = const Color(0xFFFFFFFF);
      for (double y = 0; y < size.height; y += cell) {
        for (double x = 0; x < size.width; x += cell) {
          final even = ((x ~/ cell) + (y ~/ cell)).isEven;
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), even ? p1 : p2);
        }
      }
      canvas.restore();
    }

    final accentColor =
        config.useGradient ? config.gradientColors.first : config.fgColor;
    final radius = size.width * 0.085;

    // 1. Frame / Background Card
    if (!config.transparentBg) {
      final bgPaint = Paint()..color = config.bgColor;
      if (config.frameStyle == QrFrameStyle.none) {
        canvas.drawRect(fullRect, bgPaint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(fullRect, Radius.circular(radius)),
          bgPaint,
        );
      }
    }

    if (config.frameStyle == QrFrameStyle.gradientBorder) {
      final strokeW = size.width * 0.032;
      final borderPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..shader = LinearGradient(
          colors: config.useGradient
              ? config.gradientColors
              : [config.fgColor, config.fgColor],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(fullRect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          fullRect.deflate(strokeW / 2),
          Radius.circular(radius),
        ),
        borderPaint,
      );
    }

    // Determine QR square drawing area depending on frame style
    final double bannerH =
        (config.frameStyle == QrFrameStyle.bannerBottom ||
                config.frameStyle == QrFrameStyle.badgeTop)
            ? size.height - size.width
            : 0.0;
    final double qrPad = size.width *
        (config.frameStyle == QrFrameStyle.gradientBorder ? 0.10 : 0.075);
    final double qrTop = config.frameStyle == QrFrameStyle.badgeTop
        ? bannerH + qrPad * 0.55
        : qrPad;
    final double qrSide = size.width - qrPad * 2;
    final qrRect = Rect.fromLTWH(qrPad, qrTop, qrSide, qrSide);

    // 2. Encode QR Matrix (Level H = 30% error correction!)
    final qrCode = QrCode.fromData(
      data: config.data.isEmpty ? 'warda editor' : config.data,
      errorCorrectLevel: QrErrorCorrectLevel.H,
    );
    final qrImage = QrImage(qrCode);
    final int count = qrImage.moduleCount;
    final double cell = qrSide / count;

    // Paint for data modules (solid OR gradient across the whole QR!)
    final Paint dataPaint = Paint()..isAntiAlias = true;
    if (config.useGradient && config.gradientColors.length >= 2) {
      dataPaint.shader = LinearGradient(
        colors: config.gradientColors,
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(qrRect);
    } else {
      dataPaint.color = config.fgColor;
    }

    // Paint for finder corner eyes
    final Paint eyePaint = Paint()..isAntiAlias = true;
    if (config.customEyeColor != null) {
      eyePaint.color = config.customEyeColor!;
    } else if (config.useGradient && config.gradientColors.length >= 2) {
      eyePaint.shader = dataPaint.shader;
    } else {
      eyePaint.color = config.fgColor;
    }

    // Safe center quiet-zone cutout when a center logo is active
    final double logoSide =
        config.hasCenterLogo ? qrSide * config.logoSizeFraction : 0.0;
    final Rect logoClearRect = config.hasCenterLogo
        ? Rect.fromCenter(
            center: qrRect.center,
            width: logoSide * 1.18,
            height: logoSide * 1.18,
          )
        : Rect.zero;

    bool isFinderModule(int r, int c) {
      final inTopLeft = r < 7 && c < 7;
      final inTopRight = r < 7 && c >= count - 7;
      final inBottomLeft = r >= count - 7 && c < 7;
      return inTopLeft || inTopRight || inBottomLeft;
    }

    // 3. Draw Data Modules in chosen shape
    for (int r = 0; r < count; r++) {
      for (int c = 0; c < count; c++) {
        if (isFinderModule(r, c)) continue;
        if (!qrImage.isDark(r, c)) continue;

        final modRect = Rect.fromLTWH(
          qrRect.left + c * cell,
          qrRect.top + r * cell,
          cell,
          cell,
        );

        // Clear modules behind the center logo so the logo sits cleanly
        if (config.hasCenterLogo && logoClearRect.overlaps(modRect)) {
          continue;
        }

        _drawDataModule(canvas, modRect, r, c, qrImage, dataPaint);
      }
    }

    // 4. Draw the 3 Corner Finder Eyes in chosen eye style
    _drawFinderEye(
      canvas,
      Offset(qrRect.left, qrRect.top),
      cell,
      eyePaint,
    );
    _drawFinderEye(
      canvas,
      Offset(qrRect.left + (count - 7) * cell, qrRect.top),
      cell,
      eyePaint,
    );
    _drawFinderEye(
      canvas,
      Offset(qrRect.left, qrRect.top + (count - 7) * cell),
      cell,
      eyePaint,
    );

    // 5. Draw Center Logo (Built-in Social Vector OR Custom Gallery Image)
    if (config.hasCenterLogo) {
      final badgeRect = Rect.fromCenter(
        center: qrRect.center,
        width: logoSide * 1.12,
        height: logoSide * 1.12,
      );
      if (config.logoBadgeShape != QrLogoBadgeShape.none) {
        final badgeBg = Paint()
          ..color = config.transparentBg ? Colors.white : config.bgColor
          ..isAntiAlias = true;
        if (config.logoBadgeShape == QrLogoBadgeShape.circle) {
          canvas.drawCircle(badgeRect.center, badgeRect.width / 2, badgeBg);
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              badgeRect,
              Radius.circular(badgeRect.width * 0.24),
            ),
            badgeBg,
          );
        }
      }

      final logoRect = Rect.fromCenter(
        center: qrRect.center,
        width: logoSide * 0.92,
        height: logoSide * 0.92,
      );

      if (config.customLogoImage != null) {
        final imgObj = config.customLogoImage!;
        canvas.save();
        if (config.logoBadgeShape == QrLogoBadgeShape.circle) {
          canvas.clipPath(Path()..addOval(logoRect));
        } else {
          canvas.clipRRect(
            RRect.fromRectAndRadius(
              logoRect,
              Radius.circular(logoRect.width * 0.2),
            ),
          );
        }
        paintImage(
          canvas: canvas,
          rect: logoRect,
          image: imgObj,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.high,
        );
        canvas.restore();
      } else if (config.brandLogo != QrBrandLogo.none) {
        _paintBrandLogo(canvas, logoRect, config.brandLogo);
      }
    }

    // 6. Optional Caption Banner (Bottom Banner or Top Badge)
    if ((config.frameStyle == QrFrameStyle.bannerBottom ||
            config.frameStyle == QrFrameStyle.badgeTop) &&
        config.frameLabel.isNotEmpty) {
      final double pillH = bannerH * 0.68;
      final double pillW = size.width * 0.78;
      final double pillTop = config.frameStyle == QrFrameStyle.badgeTop
          ? (bannerH - pillH) * 0.55
          : size.width + (bannerH - pillH) * 0.35;
      final pillRect = Rect.fromLTWH(
        (size.width - pillW) / 2,
        pillTop,
        pillW,
        pillH,
      );

      final pillPaint = Paint()..isAntiAlias = true;
      if (config.useGradient && config.gradientColors.length >= 2) {
        pillPaint.shader = LinearGradient(
          colors: config.gradientColors,
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ).createShader(pillRect);
      } else {
        pillPaint.color = accentColor;
      }

      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, Radius.circular(pillH / 2)),
        pillPaint,
      );

      final isRtl = RegExp(r'[\u0600-\u06FF]').hasMatch(config.frameLabel);
      final tp = TextPainter(
        text: TextSpan(
          text: config.frameLabel,
          style: TextStyle(
            color: Colors.white,
            fontSize: pillH * 0.48,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: pillW * 0.88);
      tp.paint(
        canvas,
        Offset(
          pillRect.center.dx - tp.width / 2,
          pillRect.center.dy - tp.height / 2,
        ),
      );
    }
  }

  void _drawDataModule(
    Canvas canvas,
    Rect rect,
    int r,
    int c,
    QrImage qrImage,
    Paint paint,
  ) {
    switch (config.moduleShape) {
      case QrModuleShape.square:
        canvas.drawRect(rect.inflate(0.25), paint);
      case QrModuleShape.rounded:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.deflate(rect.width * 0.08),
            Radius.circular(rect.width * 0.34),
          ),
          paint,
        );
      case QrModuleShape.dots:
        canvas.drawCircle(rect.center, rect.width * 0.43, paint);
      case QrModuleShape.diamond:
        final cx = rect.center.dx;
        final cy = rect.center.dy;
        final rx = rect.width * 0.48;
        final ry = rect.height * 0.48;
        final path = Path()
          ..moveTo(cx, cy - ry)
          ..lineTo(cx + rx, cy)
          ..lineTo(cx, cy + ry)
          ..lineTo(cx - rx, cy)
          ..close();
        canvas.drawPath(path, paint);
      case QrModuleShape.classy:
        final rad = Radius.circular(rect.width * 0.44);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect.deflate(rect.width * 0.05),
            topLeft: rad,
            bottomRight: rad,
          ),
          paint,
        );
      case QrModuleShape.bars:
        final up = r > 0 && qrImage.isDark(r - 1, c);
        final down = r + 1 < qrImage.moduleCount && qrImage.isDark(r + 1, c);
        final barRect = Rect.fromLTRB(
          rect.left + rect.width * 0.1,
          up ? rect.top - 0.3 : rect.top + rect.height * 0.06,
          rect.right - rect.width * 0.1,
          down ? rect.bottom + 0.3 : rect.bottom - rect.height * 0.06,
        );
        final rad = Radius.circular(rect.width * 0.4);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            barRect,
            topLeft: up ? Radius.zero : rad,
            topRight: up ? Radius.zero : rad,
            bottomLeft: down ? Radius.zero : rad,
            bottomRight: down ? Radius.zero : rad,
          ),
          paint,
        );
    }
  }

  void _drawFinderEye(Canvas canvas, Offset origin, double cell, Paint paint) {
    final outer = Rect.fromLTWH(origin.dx, origin.dy, cell * 7, cell * 7);
    final innerDot = Rect.fromLTWH(
      origin.dx + cell * 2,
      origin.dy + cell * 2,
      cell * 3,
      cell * 3,
    );
    final strokePaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = cell
      ..color = paint.color
      ..shader = paint.shader;
    final strokeRect = outer.deflate(cell * 0.5);

    switch (config.eyeShape) {
      case QrEyeShape.square:
        canvas.drawRect(strokeRect, strokePaint);
        canvas.drawRect(innerDot, paint);
      case QrEyeShape.rounded:
        canvas.drawRRect(
          RRect.fromRectAndRadius(strokeRect, Radius.circular(cell * 1.4)),
          strokePaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(innerDot, Radius.circular(cell * 0.75)),
          paint,
        );
      case QrEyeShape.circle:
        canvas.drawOval(strokeRect, strokePaint);
        canvas.drawOval(innerDot, paint);
      case QrEyeShape.leaf:
        final bigR = Radius.circular(cell * 2.1);
        final smallR = Radius.circular(cell * 0.5);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            strokeRect,
            topLeft: bigR,
            topRight: smallR,
            bottomLeft: smallR,
            bottomRight: bigR,
          ),
          strokePaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            innerDot,
            topLeft: Radius.circular(cell * 1.1),
            topRight: Radius.circular(cell * 0.25),
            bottomLeft: Radius.circular(cell * 0.25),
            bottomRight: Radius.circular(cell * 1.1),
          ),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _ProQrPainter oldDelegate) => true;
}

class _BrandLogoPreviewPainter extends CustomPainter {
  final QrBrandLogo logo;
  const _BrandLogoPreviewPainter(this.logo);

  @override
  void paint(Canvas canvas, Size size) {
    _paintBrandLogo(canvas, Offset.zero & size, logo);
  }

  @override
  bool shouldRepaint(covariant _BrandLogoPreviewPainter oldDelegate) =>
      oldDelegate.logo != logo;
}

/// Crisp custom vector renderer for 15 authentic Social & Utility center logos
/// (100% offline, infinite resolution — razor sharp in preview AND 2048px PNG!).
void _paintBrandLogo(Canvas canvas, Rect rect, QrBrandLogo logo) {
  final c = rect.center;
  final r = math.min(rect.width, rect.height) / 2;

  void drawCircleBg(Color color) {
    canvas.drawCircle(c, r, Paint()..color = color..isAntiAlias = true);
  }

  void drawGradientBg(List<Color> colors) {
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..isAntiAlias = true
        ..shader = LinearGradient(
          colors: colors,
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
        ).createShader(rect),
    );
  }

  void drawCenterGlyph(String glyph, Color color, double scale,
      {FontWeight weight = FontWeight.w900}) {
    final tp = TextPainter(
      text: TextSpan(
        text: glyph,
        style: TextStyle(
          color: color,
          fontSize: r * scale,
          fontWeight: weight,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - tp.height / 2));
  }

  void drawMaterialIcon(IconData icon, Color color, double scale) {
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: color,
          fontSize: r * scale,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - tp.height / 2));
  }

  switch (logo) {
    case QrBrandLogo.none:
      return;
    case QrBrandLogo.facebook:
      drawCircleBg(const Color(0xFF1877F2));
      drawCenterGlyph('f', Colors.white, 1.48);
    case QrBrandLogo.instagram:
      drawGradientBg(const [
        Color(0xFFFEDA75),
        Color(0xFFFA7E1E),
        Color(0xFFD62976),
        Color(0xFF962FBF),
        Color(0xFF4F5BD5),
      ]);
      final stroke = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.14
        ..isAntiAlias = true;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: r * 1.04, height: r * 1.04),
          Radius.circular(r * 0.30),
        ),
        stroke,
      );
      canvas.drawCircle(c, r * 0.25, stroke);
      canvas.drawCircle(
        Offset(c.dx + r * 0.30, c.dy - r * 0.30),
        r * 0.08,
        Paint()..color = Colors.white..isAntiAlias = true,
      );
    case QrBrandLogo.whatsapp:
      drawCircleBg(const Color(0xFF25D366));
      drawMaterialIcon(Icons.call_rounded, Colors.white, 1.15);
    case QrBrandLogo.tiktok:
      drawCircleBg(const Color(0xFF111827));
      drawMaterialIcon(Icons.music_note_rounded, const Color(0xFF25F4EE), 1.18);
      canvas.save();
      canvas.translate(r * 0.07, r * 0.05);
      drawMaterialIcon(Icons.music_note_rounded, const Color(0xFFFE2C55), 1.18);
      canvas.restore();
      canvas.save();
      canvas.translate(r * 0.03, r * 0.02);
      drawMaterialIcon(Icons.music_note_rounded, Colors.white, 1.16);
      canvas.restore();
    case QrBrandLogo.youtube:
      drawCircleBg(const Color(0xFFFF0000));
      final play = Path()
        ..moveTo(c.dx - r * 0.28, c.dy - r * 0.38)
        ..lineTo(c.dx + r * 0.44, c.dy)
        ..lineTo(c.dx - r * 0.28, c.dy + r * 0.38)
        ..close();
      canvas.drawPath(play, Paint()..color = Colors.white..isAntiAlias = true);
    case QrBrandLogo.telegram:
      drawCircleBg(const Color(0xFF0088CC));
      drawMaterialIcon(Icons.send_rounded, Colors.white, 1.08);
    case QrBrandLogo.snapchat:
      drawCircleBg(const Color(0xFFFFFC00));
      drawMaterialIcon(Icons.notifications_active_rounded, Colors.black, 1.12);
    case QrBrandLogo.x:
      drawCircleBg(const Color(0xFF0F172A));
      drawCenterGlyph('𝕏', Colors.white, 1.25);
    case QrBrandLogo.linkedin:
      drawCircleBg(const Color(0xFF0A66C2));
      drawCenterGlyph('in', Colors.white, 1.12);
    case QrBrandLogo.wifi:
      drawCircleBg(const Color(0xFF2563EB));
      drawMaterialIcon(Icons.wifi_rounded, Colors.white, 1.15);
    case QrBrandLogo.phone:
      drawCircleBg(const Color(0xFF10B981));
      drawMaterialIcon(Icons.call_rounded, Colors.white, 1.12);
    case QrBrandLogo.email:
      drawCircleBg(const Color(0xFFEA4335));
      drawMaterialIcon(Icons.mail_rounded, Colors.white, 1.10);
    case QrBrandLogo.location:
      drawCircleBg(const Color(0xFFEF4444));
      drawMaterialIcon(Icons.location_on_rounded, Colors.white, 1.18);
    case QrBrandLogo.store:
      drawCircleBg(const Color(0xFF7C3AED));
      drawMaterialIcon(Icons.storefront_rounded, Colors.white, 1.12);
    case QrBrandLogo.star:
      drawGradientBg(const [Color(0xFF7C3AED), Color(0xFFEC4899)]);
      drawMaterialIcon(Icons.star_rounded, Colors.white, 1.22);
  }
}
