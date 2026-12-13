import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_helper.dart';
import '../../editor/providers/editor_provider.dart';
import '../../editor/screens/cutout_studio_screen.dart';
import '../../editor/screens/editor_screen.dart';
import '../../editor/screens/perspective_crop_screen.dart';
import '../../editor/screens/photo_enhancer_studio_screen.dart';
import '../../editor/screens/tableau_clone_screen.dart';
import '../../pdf/screens/pdf_reader_screen.dart';
import '../../projects/services/project_share_service.dart';
import '../../templates/models/template_model.dart';
import 'file_converter_screen.dart';
import 'id_card_scanner_screen.dart';
import 'image_ocr_screen.dart';
import 'pdf_tools_screen.dart';
import 'qr_generator_screen.dart';

/// Unified Tools Studio Hub ("أدوات") for warda editor:
/// Brings together QR Code Studio, AI Photo Enhancer, AI Background Remover,
/// Perspective Flattener, Tableau Cloner, Doc/Card/4x6 Scanner, PDF Reader,
/// Pro PDF Tools, File/Image Converter, and .warda Project Import in one clean place!
class ToolsHubScreen extends ConsumerWidget {
  const ToolsHubScreen({super.key});

  Future<void> _pickPhotoAndEnhanceHd(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !context.mounted) return;
      final enhancedPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PhotoEnhancerStudioScreen(imagePath: picked.path),
        ),
      );
      if (enhancedPath == null || !context.mounted) return;
      final dim = await ImageHelper.readImageDimensions(enhancedPath);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: enhancedPath,
            fullResPath: enhancedPath,
            name: 'HD Enhanced',
            width: dim.width,
            height: dim.height,
          );
      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo: $e')),
        );
      }
    }
  }

  Future<void> _pickPhotoAndRemoveBg(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !context.mounted) return;
      final cutoutPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => CutoutStudioScreen(imagePath: picked.path),
        ),
      );
      if (cutoutPath == null || !context.mounted) return;
      final dim = await ImageHelper.readImageDimensions(cutoutPath);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: cutoutPath,
            fullResPath: cutoutPath,
            name: 'Cutout Edit',
            width: dim.width,
            height: dim.height,
          );
      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo: $e')),
        );
      }
    }
  }

  Future<void> _pickPhotoAndFlatten(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !context.mounted) return;
      final flattened = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => PerspectiveCropScreen(imagePath: picked.path),
        ),
      );
      if (flattened == null || !context.mounted) return;
      final dim = await ImageHelper.readImageDimensions(flattened);
      ref.read(editorProvider.notifier).startFromPhoto(
            previewPath: flattened,
            fullResPath: flattened,
            name: 'Flattened Photo',
            width: dim.width,
            height: dim.height,
          );
      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const EditorScreen()),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not flatten photo: $e')),
        );
      }
    }
  }

  Future<void> _pickTableauToClone(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null || !context.mounted) return;
      final isAr = AppStrings.of(context).isAr;
      final tpl = await Navigator.of(context).push<TemplateModel>(
        MaterialPageRoute(
          builder: (_) => TableauCloneScreen(imagePath: picked.path),
        ),
      );
      if (tpl == null || !context.mounted) return;
      ref.read(editorProvider.notifier).startFromTemplate(tpl, isAr: isAr);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EditorScreen()),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open image: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppStrings.of(context);
    final isAr = s.isAr;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : const Color(0xFFF7F5FC),
      body: CustomScrollView(
        slivers: [
          // Signature Royal-Violet Header
          SliverToBoxAdapter(
            child: Container(
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 16,
                20,
                22,
              ),
              decoration: BoxDecoration(
                gradient: isDark
                    ? const LinearGradient(
                        colors: [Color(0xFF22173A), Color(0xFF151222)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : AppColors.canvaHeaderGradient,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(28),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.handyman_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isAr ? 'أدوات warda الذكية' : 'warda Smart Tools',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isAr
                                  ? 'كل أدوات الذكاء الاصطناعي، الباركود QR، PDF والمسح في مكان واحد'
                                  : 'All AI photo tools, QR Studio, PDF & Scanner in one place',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Featured Banner: Pro QR Studio
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            sliver: SliverToBoxAdapter(
              child: GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const QrGeneratorScreen()),
                ),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF6D28D9), Color(0xFFEC4899)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primaryViolet.withValues(alpha: 0.28),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.qr_code_2_rounded,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    isAr
                                        ? 'إنشاء باركود QR احترافي'
                                        : 'Pro QR Code Studio',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    isAr ? 'جديد' : 'NEW',
                                    style: const TextStyle(
                                      color: Color(0xFF6D28D9),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isAr
                                  ? 'كل الأشكال والتدرجات + شعار فيسبوك/إنستغرام/واتساب أو شعارك الخاص بالمنتصف'
                                  : 'Custom shapes, gradients, frames + Social & custom center logos',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Featured Banner 2: AI Image Text Extractor (OCR)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            sliver: SliverToBoxAdapter(
              child: GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ImageOcrScreen()),
                ),
                child: Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0EA5E9), Color(0xFF7C3AED)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.26),
                        blurRadius: 16,
                        offset: const Offset(0, 7),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.text_fields_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    isAr
                                        ? 'استخراج النص من الصور (AI OCR)'
                                        : 'AI Image Text Extractor (OCR)',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    isAr ? 'بدون نت' : 'OFFLINE',
                                    style: const TextStyle(
                                      color: Color(0xFF0284C7),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isAr
                                  ? 'انسخ أي نص عربي أو إنجليزي من الصور واللقطات والكتب بضغطة واحدة وأضفه لتصميمك'
                                  : 'Read Arabic & English text from photos, screenshots & books offline in 1 tap',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Section 1: AI & Photo Tools
          _sectionHeader(
            isAr ? 'أدوات الصور والذكاء الاصطناعي AI' : 'AI & Photo Studio',
            isDark,
          ),
          _toolsGrid(
            isDark: isDark,
            items: [
              _ToolCardData(
                title: isAr ? 'تحسين جودة الصور HD' : 'HD Photo Upscale',
                subtitle: isAr ? 'رفع 4× AI وترميم الوجوه' : '4× AI & Face Restore',
                icon: Icons.hd_rounded,
                gradient: const [Color(0xFF0EA5E9), Color(0xFF6366F1)],
                onTap: () => _pickPhotoAndEnhanceHd(context, ref),
              ),
              _ToolCardData(
                title: isAr ? 'إزالة الخلفية AI' : 'AI Remove BG',
                subtitle: isAr ? 'عزل دقيق وتحديد ذكي' : 'RMBG Pro & Magic Cut',
                icon: Icons.auto_fix_high_rounded,
                gradient: const [Color(0xFFEC4899), Color(0xFF7C3AED)],
                onTap: () => _pickPhotoAndRemoveBg(context, ref),
              ),
              _ToolCardData(
                title: isAr ? 'تسطيح وتعديل الصور' : 'Perspective Flatten',
                subtitle: isAr ? 'كشف تلقائي بـ 8 نقاط' : 'Auto 8-Handle Flatten',
                icon: Icons.crop_free_rounded,
                gradient: const [Color(0xFF8B5CF6), Color(0xFF3B82F6)],
                onTap: () => _pickPhotoAndFlatten(context, ref),
              ),
              _ToolCardData(
                title: isAr ? 'محاكاة تابلوه من صورة' : 'Clone Tableau Layout',
                subtitle: isAr ? 'تحويل لقالب إطارات فارغ' : 'Extract Empty Frames',
                icon: Icons.dashboard_customize_rounded,
                gradient: const [Color(0xFFF59E0B), Color(0xFFEC4899)],
                onTap: () => _pickTableauToClone(context, ref),
              ),
            ],
          ),

          // Section 2: PDF, Scanner & File Tools
          _sectionHeader(
            isAr ? 'الماسح الضوئي وPDF والملفات' : 'Scanner, PDF & File Tools',
            isDark,
          ),
          _toolsGrid(
            isDark: isDark,
            items: [
              _ToolCardData(
                title: isAr ? 'ماسح وكروت 4×6' : 'Scan • ID • 4×6',
                subtitle: isAr ? 'مستندات A4 • بطاقات • 4×6' : 'Docs • Cards • 4×6',
                icon: Icons.document_scanner_rounded,
                gradient: const [Color(0xFF2563EB), Color(0xFF7C3AED)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const IdCardScannerScreen()),
                ),
              ),
              _ToolCardData(
                title: isAr ? 'قارئ PDF المدمج' : 'PDF Reader',
                subtitle: isAr ? 'قراءة ملء الشاشة وزوم' : 'Immersive Read & Zoom',
                icon: Icons.picture_as_pdf_rounded,
                gradient: const [Color(0xFFDC2626), Color(0xFFEC4899)],
                onTap: () => PdfReaderScreen.pickAndOpenPdf(context),
              ),
              _ToolCardData(
                title: isAr ? 'أدوات PDF الاحترافية' : 'Pro PDF Tools',
                subtitle: isAr ? 'دمج • ضغط • استخراج نص' : 'Merge • Split • Text',
                icon: Icons.picture_as_pdf_outlined,
                gradient: const [Color(0xFFE11D48), Color(0xFFF97316)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PdfToolsScreen()),
                ),
              ),
              _ToolCardData(
                title: isAr ? 'استخراج نص من PDF' : 'Extract PDF Text',
                subtitle: isAr ? 'تحديد صفحات • كل صفحة لوحدها' : 'Pick Pages • Separate',
                icon: Icons.text_snippet_rounded,
                gradient: const [Color(0xFF7C3AED), Color(0xFF0EA5E9)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PdfToolsScreen(initialTabIndex: 5),
                  ),
                ),
              ),
              _ToolCardData(
                title: isAr ? 'محوّل الصيغ والملفات' : 'File Converter',
                subtitle: 'IMG • DOCX • PDF • ZIP',
                icon: Icons.transform_rounded,
                gradient: const [Color(0xFF059669), Color(0xFF0D9488)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const FileConverterScreen()),
                ),
              ),
              _ToolCardData(
                title: isAr ? 'استيراد مشروع .warda' : 'Import .warda',
                subtitle: isAr ? 'فتح مشروع بالجودة الأصلية' : 'Open Shared Bundle',
                icon: Icons.folder_zip_outlined,
                gradient: const [Color(0xFF0D9488), Color(0xFF2563EB)],
                onTap: () => ProjectShareService.pickAndImportWardaFile(context, ref),
              ),
            ],
          ),

          const SliverToBoxAdapter(child: SizedBox(height: 92)),
        ],
      ),
    );
  }

  SliverPadding _sectionHeader(String title, bool isDark) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      sliver: SliverToBoxAdapter(
        child: Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w900,
            color: AppColors.textPrimary(isDark),
          ),
        ),
      ),
    );
  }

  SliverPadding _toolsGrid({
    required bool isDark,
    required List<_ToolCardData> items,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 11,
          crossAxisSpacing: 11,
          childAspectRatio: 1.48,
        ),
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final item = items[i];
            return GestureDetector(
              onTap: item.onTap,
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(isDark),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.borderSubtle(isDark)),
                  boxShadow: isDark
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: item.gradient,
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(item.icon, color: Colors.white, size: 20),
                    ),
                    const Spacer(),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMuted(isDark),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
          childCount: items.length,
        ),
      ),
    );
  }
}

class _ToolCardData {
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> gradient;
  final VoidCallback onTap;

  const _ToolCardData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.onTap,
  });
}
