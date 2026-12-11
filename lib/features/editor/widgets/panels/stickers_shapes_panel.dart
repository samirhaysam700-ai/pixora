import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/l10n/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../models/editor_layer.dart';
import '../../providers/custom_assets_provider.dart';
import '../../providers/editor_provider.dart';
import '../layer_renderer.dart';

/// Rich Canva-Style Elements, Icons, Stickers & Persistent Importable Library:
/// - Tab 0: Shapes & Ready Styled Elements (rect, circle, star, ribbon, pill, cards, frames...)
/// - Tab 1: Icons (48+ clean social, contact, business, celebration & design symbols)
/// - Tab 2: Stickers (54+ floral, sparkle, promo, social & aesthetic stickers)
/// - Tab 3: My Library (PERMANENT imported PNGs/icons/stickers + Saved Custom Styled Texts!)
class StickersShapesPanel extends ConsumerStatefulWidget {
  final bool initialShapesMode;
  const StickersShapesPanel({super.key, this.initialShapesMode = false});

  @override
  ConsumerState<StickersShapesPanel> createState() =>
      _StickersShapesPanelState();
}

class _StickersShapesPanelState extends ConsumerState<StickersShapesPanel> {
  late int _tab; // 0: Shapes, 1: Icons, 2: Stickers, 3: My Library
  String _query = '';
  bool _importing = false;

  static const _iconsCatalog = [
    ('★', 'star نجمة تقييم'),
    ('✦', 'sparkle لمعان نجمة'),
    ('✧', 'sparkle star نجمة'),
    ('♥', 'heart قلب حب'),
    ('♡', 'heart outline قلب'),
    ('❀', 'flower وردة زهرة'),
    ('✿', 'flower وردة'),
    ('❁', 'floral وردة زخرفة'),
    ('☎', 'phone هاتف اتصال تواصل'),
    ('✉', 'mail email بريد ايميل'),
    ('➤', 'arrow سهم ارسال'),
    ('➜', 'arrow right سهم'),
    ('⬅', 'arrow left سهم'),
    ('⬆', 'arrow up سهم'),
    ('⬇', 'arrow down سهم'),
    ('✓', 'check صح علامة'),
    ('✕', 'close خطأ اغلاق'),
    ('♛', 'crown تاج ملكي'),
    ('❖', 'diamond ماسة زخرفة'),
    ('◆', 'diamond معين'),
    ('●', 'dot circle دائرة نقطة'),
    ('◎', 'target دائرة'),
    ('▲', 'triangle مثلث'),
    ('■', 'square مربع'),
    ('☀', 'sun شمس'),
    ('☾', 'moon هلال قمر'),
    ('⚡', 'flash برق سريع'),
    ('♫', 'music موسيقى'),
    ('✂', 'scissors مقص قص'),
    ('✎', 'pencil قلم كتابة'),
    ('★', 'badge شارة'),
    ('❝', 'quote اقتباس تنصيص'),
    ('❞', 'quote اقتباس'),
    ('©', 'copyright حقوق'),
    ('®', 'brand علامة'),
    ('™', 'trademark تجارية'),
    ('♾', 'infinity لانهائي'),
    ('☘', 'leaf ورقة طبيعة'),
    ('❄', 'snow ثلج شتاء'),
    ('✈', 'plane سفر طائرة'),
    ('☕', 'coffee قهوة'),
    ('⚙', 'settings اعدادات ترس'),
    ('⚑', 'flag علم'),
    ('⚓', 'anchor بحر'),
    ('⚖', 'scale ميزان عدالة'),
    ('⚜', 'royal زخرفة ملكي'),
    ('❂', 'ornament زخرفة'),
    ('✺', 'burst شمسية عرض'),
  ];

  static const _stickers = [
    ('✨', 'spark star glow لمعان نجمة'),
    ('🌸', 'flower pastel وردة زهرة'),
    ('🌺', 'flower وردة'),
    ('🌷', 'tulip وردة'),
    ('🌹', 'rose وردة حمراء'),
    ('🌻', 'sunflower عباد شمس'),
    ('💐', 'bouquet باقة ورد'),
    ('🌿', 'leaf ورق شجر طبيعة'),
    ('🦋', 'butterfly فراشة'),
    ('🔥', 'fire hot trend نار عرض'),
    ('💎', 'diamond gem الماس فاخر'),
    ('👑', 'crown king royal تاج ملك'),
    ('❤️', 'heart love red قلب حب'),
    ('💜', 'purple heart قلب بنفسجي'),
    ('💖', 'sparkling heart قلب'),
    ('🚀', 'rocket launch tech صاروخ انطلاق'),
    ('🎨', 'art design palette تصميم فن'),
    ('📸', 'camera photo studio كاميرا تصوير'),
    ('⚡', 'flash neon bolt برق سريع'),
    ('🌙', 'moon crescent night هلال رمضان'),
    ('☀️', 'sun summer light شمس صيف'),
    ('🎉', 'party confetti حفلة مبروك'),
    ('🎈', 'balloon بالون عيد ميلاد'),
    ('🎁', 'gift هدية عرض'),
    ('🎂', 'cake كيك عيد ميلاد'),
    ('🏆', 'trophy award win كأس فوز'),
    ('🥇', 'medal جائزة اول'),
    ('🎵', 'music note beat موسيقى'),
    ('☕', 'coffee cafe قهوة كافيه'),
    ('🍰', 'dessert حلويات'),
    ('🍔', 'food burger مطعم اكل'),
    ('🍕', 'pizza بيتزا'),
    ('✈️', 'travel plane سفر سياحة'),
    ('💪', 'fitness gym رياضة جيم'),
    ('🎮', 'gaming esports العاب'),
    ('🎙️', 'podcast mic بودكاست'),
    ('💫', 'magic swirl سحر لمعان'),
    ('🏷️', 'sale tag price خصم سعر عرض'),
    ('🛍️', 'shopping bag تسوق متجر'),
    ('💰', 'money sale فلوس عرض'),
    ('📍', 'pin location social موقع عنوان'),
    ('📞', 'phone call اتصال رقم هاتف'),
    ('💬', 'chat bubble social واتساب رسالة'),
    ('📧', 'email بريد'),
    ('🌐', 'web website موقع انترنت'),
    ('👍', 'like thumb social اعجاب'),
    ('🔔', 'bell subscribe youtube جرس اشعار'),
    ('▶️', 'play video youtube فيديو تشغيل'),
    ('⭐', 'star rating review نجمة تقييم'),
    ('💯', '100 perfect ممتاز'),
    ('✅', 'check verified موثق صح'),
    ('🆕', 'new جديد'),
    ('🆓', 'free مجاني'),
    ('🎓', 'graduation تخرج دراسة'),
  ];

  @override
  void initState() {
    super.initState();
    _tab = widget.initialShapesMode ? 0 : 2;
  }

  @override
  void didUpdateWidget(covariant StickersShapesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialShapesMode != widget.initialShapesMode) {
      _tab = widget.initialShapesMode ? 0 : 2;
    }
  }

  Future<void> _importElements() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final picker = ImagePicker();
      final picked = await picker.pickMultiImage();
      if (picked.isNotEmpty) {
        await ref
            .read(customAssetsProvider.notifier)
            .importImages(picked.map((e) => e.path).toList());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _saveTextAction(AppStrings s) async {
    final selected = ref.read(editorProvider).selectedLayer;
    if (selected != null && selected.type == LayerType.text) {
      await ref.read(customAssetsProvider.notifier).saveTextFromLayer(selected);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.isAr ? 'تم حفظ النص وتنسيقه في مكتبتك!' : 'Text saved to My Library!',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    // Otherwise open quick dialog to type & save a reusable text/signature/watermark
    final ctrl = TextEditingController();
    final typed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isAr ? 'حفظ نص في مكتبتك' : 'Save Reusable Text'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.isAr
                ? 'مثال: اسم البراند، رقم الهاتف، توقيعك…'
                : 'e.g. Brand name, phone, signature…',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (typed != null && typed.trim().isNotEmpty) {
      await ref.read(customAssetsProvider.notifier).saveQuickText(
            text: typed.trim(),
            fontFamily: s.isAr ? 'Cairo' : 'Inter',
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final notifier = ref.read(editorProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 4 Clean Canva-Style Category Tabs
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _modeBtn(s.isAr ? 'أشكال' : 'Shapes', _tab == 0, isDark,
                  () => setState(() => _tab = 0)),
              const SizedBox(width: 6),
              _modeBtn(s.isAr ? 'أيقونات' : 'Icons', _tab == 1, isDark,
                  () => setState(() => _tab = 1)),
              const SizedBox(width: 6),
              _modeBtn(s.isAr ? 'ملصقات' : 'Stickers', _tab == 2, isDark,
                  () => setState(() => _tab = 2)),
              const SizedBox(width: 6),
              _modeBtn(
                s.isAr ? 'مكتبتي ★' : 'My Library ★',
                _tab == 3,
                isDark,
                () => setState(() => _tab = 3),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Search bar for Icons & Stickers
        if (_tab == 1 || _tab == 2) ...[
          SizedBox(
            height: 34,
            child: TextField(
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              style: TextStyle(fontSize: 12, color: AppColors.textPrimary(isDark)),
              decoration: InputDecoration(
                hintText: s.isAr ? 'ابحث (وردة، قلب، عرض، اتصال…)' : s.search,
                hintStyle: TextStyle(fontSize: 12, color: AppColors.textMuted(isDark)),
                prefixIcon: Icon(Icons.search_rounded,
                    size: 16, color: AppColors.primaryViolet),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                filled: true,
                fillColor: AppColors.chipFill(isDark),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(99),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],

        if (_tab == 0)
          _buildShapesTab(notifier, s, isDark)
        else if (_tab == 1)
          _buildIconsTab(notifier, isDark)
        else if (_tab == 2)
          _buildStickersTab(notifier, isDark)
        else
          _buildMyLibraryTab(notifier, s, isDark),
      ],
    );
  }

  Widget _buildShapesTab(EditorNotifier notifier, AppStrings s, bool isDark) {
    // Styled Canva-like quick design shapes + all base vector shapes
    final styledPresets = [
      (
        s.isAr ? 'شريط عنوان' : 'Banner',
        Icons.view_agenda_outlined,
        EditorLayer(
          id: 'p1',
          name: 'Banner',
          type: LayerType.shape,
          shapeKind: ShapeKind.rect,
          width: 240,
          height: 58,
          color: 0xFF7C3AED,
          gradientColors: const [0xFF6D28D9, 0xFFA855F7],
          cornerRadius: 29,
          hasShadow: true,
        ),
      ),
      (
        s.isAr ? 'بطاقة ناعمة' : 'Soft Card',
        Icons.crop_landscape_rounded,
        EditorLayer(
          id: 'p2',
          name: 'Soft Card',
          type: LayerType.shape,
          shapeKind: ShapeKind.rect,
          width: 220,
          height: 150,
          color: 0xFFF3E8FF,
          strokeColor: 0xFF7C3AED,
          strokeWidth: 2.5,
          cornerRadius: 22,
          hasShadow: true,
        ),
      ),
      (
        s.isAr ? 'إطار مفرّغ' : 'Outline Box',
        Icons.check_box_outline_blank_rounded,
        EditorLayer(
          id: 'p3',
          name: 'Outline Frame',
          type: LayerType.shape,
          shapeKind: ShapeKind.frame,
          width: 190,
          height: 190,
          color: 0xFF7C3AED,
          cornerRadius: 18,
        ),
      ),
      (
        s.isAr ? 'دائرة متدرجة' : 'Orb',
        Icons.circle_rounded,
        EditorLayer(
          id: 'p4',
          name: 'Gradient Circle',
          type: LayerType.shape,
          shapeKind: ShapeKind.circle,
          width: 150,
          height: 150,
          color: 0xFF9333EA,
          gradientColors: const [0xFFC026D3, 0xFF7C3AED],
          hasShadow: true,
        ),
      ),
      (
        s.isAr ? 'نجمة ذهبية' : 'Gold Star',
        Icons.star_rounded,
        EditorLayer(
          id: 'p5',
          name: 'Gold Star',
          type: LayerType.shape,
          shapeKind: ShapeKind.star,
          width: 130,
          height: 130,
          color: 0xFFF59E0B,
          gradientColors: const [0xFFFBBF24, 0xFFF97316],
        ),
      ),
      (
        s.isAr ? 'شارة عرض' : 'Promo Badge',
        Icons.verified_rounded,
        EditorLayer(
          id: 'p6',
          name: 'Badge',
          type: LayerType.shape,
          shapeKind: ShapeKind.badge,
          width: 135,
          height: 135,
          color: 0xFFE11D48,
          gradientColors: const [0xFFE11D48, 0xFF9333EA],
          hasShadow: true,
        ),
      ),
      (
        s.isAr ? 'فاصل أنيق' : 'Divider',
        Icons.horizontal_rule_rounded,
        EditorLayer(
          id: 'p7',
          name: 'Divider',
          type: LayerType.shape,
          shapeKind: ShapeKind.line,
          width: 240,
          height: 10,
          color: 0xFF7C3AED,
          cornerRadius: 8,
        ),
      ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Basic vector shapes
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ShapeKind.values.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (_, idx) {
              final kind = ShapeKind.values[idx];
              return GestureDetector(
                onTap: () {
                  notifier.addShapeLayer(kind);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.chipFill(isDark),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderSubtle(isDark)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_shapeIcon(kind), size: 17, color: AppColors.primaryViolet),
                      const SizedBox(width: 5),
                      Text(
                        _shapeLabel(kind, s.isAr),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary(isDark),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        // Ready-styled Canva design elements
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: styledPresets.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (_, idx) {
              final item = styledPresets[idx];
              return GestureDetector(
                onTap: () {
                  notifier.addLayerDirect(item.$3, actionName: 'Add ${item.$1}');
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.primaryViolet.withValues(alpha: isDark ? 0.18 : 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.primaryViolet.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(item.$2, size: 16, color: AppColors.primaryViolet),
                      const SizedBox(width: 5),
                      Text(
                        item.$1,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryViolet,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildIconsTab(EditorNotifier notifier, bool isDark) {
    final items = _iconsCatalog
        .where((i) => _query.isEmpty || i.$2.toLowerCase().contains(_query))
        .toList();
    return SizedBox(
      height: 100,
      child: GridView.builder(
        scrollDirection: Axis.horizontal,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: items.length,
        itemBuilder: (_, idx) {
          final item = items[idx];
          return GestureDetector(
            onTap: () {
              notifier.addLayerDirect(
                EditorLayer(
                  id: 'icon',
                  name: 'Icon ${item.$1}',
                  type: LayerType.text,
                  text: item.$1,
                  fontFamily: 'Inter',
                  fontSize: 58,
                  fontWeight: 400,
                  color: 0xFF7C3AED,
                ),
                actionName: 'Add Icon',
              );
            },
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderSubtle(isDark)),
              ),
              alignment: Alignment.center,
              child: Text(
                item.$1,
                style: TextStyle(
                  fontSize: 22,
                  color: AppColors.primaryViolet,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStickersTab(EditorNotifier notifier, bool isDark) {
    final items = _stickers
        .where((i) => _query.isEmpty || i.$2.toLowerCase().contains(_query))
        .toList();
    return SizedBox(
      height: 100,
      child: GridView.builder(
        scrollDirection: Axis.horizontal,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: items.length,
        itemBuilder: (_, idx) {
          final item = items[idx];
          return GestureDetector(
            onTap: () {
              notifier.addStickerLayer(item.$1);
            },
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.chipFill(isDark),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(item.$1, style: const TextStyle(fontSize: 23)),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMyLibraryTab(
    EditorNotifier notifier,
    AppStrings s,
    bool isDark,
  ) {
    final assets = ref.watch(customAssetsProvider);
    final assetsNotifier = ref.read(customAssetsProvider.notifier);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Import Buttons Row (Elements/Icons/Stickers + Save Reusable Text!)
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: _importing ? null : _importElements,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    gradient: AppColors.primaryGradient,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_importing)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      else
                        const Icon(Icons.add_photo_alternate_outlined,
                            size: 16, color: Colors.white),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          s.isAr ? 'استيراد عنصر / أيقونة' : 'Import Element / PNG',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _saveTextAction(s),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryViolet.withValues(alpha: isDark ? 0.22 : 0.11),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.primaryViolet.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.bookmark_add_outlined,
                        size: 15, color: AppColors.primaryViolet),
                    const SizedBox(width: 4),
                    Text(
                      s.isAr ? '+ حفظ نص' : '+ Save Text',
                      style: const TextStyle(
                        color: AppColors.primaryViolet,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),

        if (assets.elements.isEmpty && assets.texts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              s.isAr
                  ? 'استورد أي صور أو أيقونات PNG أو ملصقات أو نصوص — ستبقى محفوظة هنا دائماً لكل تصاميمك!'
                  : 'Import PNG icons, stickers, elements or save styled texts — kept forever in your library!',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted(isDark)),
            ),
          )
        else
          SizedBox(
            height: 76,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                // Saved Imported Elements / Icons / Stickers
                ...assets.elements.map((el) {
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        GestureDetector(
                          onTap: () async {
                            final ready =
                                await assetsNotifier.ensureElementReady(el);
                            if (ready == null) return;
                            notifier.addImageLayer(
                              ready.filePath,
                              fullResPath: ready.filePath,
                              pixelW: ready.pixelW,
                              pixelH: ready.pixelH,
                              aspectRatio: ready.aspectRatio,
                            );
                          },
                          child: Container(
                            width: 70,
                            height: 70,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: AppColors.chipFill(isDark),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                  color: AppColors.borderSubtle(isDark)),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: File(el.displayImagePath).existsSync()
                                      ? Image.file(
                                          File(el.displayImagePath),
                                          fit: BoxFit.contain,
                                          cacheWidth: 160,
                                        )
                                      : const Center(
                                          child: Icon(
                                            Icons.cloud_download_outlined,
                                            size: 24,
                                            color: AppColors.primaryViolet,
                                          ),
                                        ),
                                ),
                                if (el.isCloudPending)
                                  Positioned(
                                    bottom: 1,
                                    left: 1,
                                    child: Container(
                                      padding: const EdgeInsets.all(2.5),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.black.withValues(alpha: 0.6),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.cloud_download_outlined,
                                        size: 11,
                                        color: Color(0xFF38BDF8),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          top: -4,
                          right: -4,
                          child: GestureDetector(
                            onTap: () => assetsNotifier.removeElement(el.id),
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: const BoxDecoration(
                                color: AppColors.danger,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close_rounded,
                                  size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),

                // Saved Reusable Styled Texts
                ...assets.texts.map((t) {
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        GestureDetector(
                          onTap: () {
                            notifier.addLayerDirect(
                              t.templateLayer,
                              actionName: 'Insert Saved Text',
                            );
                          },
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 78, maxWidth: 130),
                            height: 70,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppColors.chipFill(isDark),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.primaryViolet.withValues(alpha: 0.3),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              t.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: resolvePixoraFont(
                                t.templateLayer.fontFamily,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: t.templateLayer.color == 0xFFFFFFFF && !isDark
                                    ? AppColors.primaryViolet
                                    : Color(t.templateLayer.color),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: -4,
                          right: -4,
                          child: GestureDetector(
                            onTap: () => assetsNotifier.removeText(t.id),
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: const BoxDecoration(
                                color: AppColors.danger,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close_rounded,
                                  size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
      ],
    );
  }

  String _shapeLabel(ShapeKind kind, bool isAr) {
    if (!isAr) return kind.name;
    switch (kind) {
      case ShapeKind.rect:
        return 'مستطيل';
      case ShapeKind.circle:
        return 'دائرة';
      case ShapeKind.star:
        return 'نجمة';
      case ShapeKind.arrow:
        return 'سهم';
      case ShapeKind.polygon:
        return 'سداسي';
      case ShapeKind.line:
        return 'خط';
      case ShapeKind.frame:
        return 'إطار';
      case ShapeKind.badge:
        return 'شارة';
    }
  }

  IconData _shapeIcon(ShapeKind kind) {
    switch (kind) {
      case ShapeKind.rect:
        return Icons.crop_square_rounded;
      case ShapeKind.circle:
        return Icons.circle_outlined;
      case ShapeKind.star:
        return Icons.star_outline_rounded;
      case ShapeKind.arrow:
        return Icons.arrow_forward_rounded;
      case ShapeKind.polygon:
        return Icons.hexagon_outlined;
      case ShapeKind.line:
        return Icons.horizontal_rule_rounded;
      case ShapeKind.frame:
        return Icons.filter_frames_rounded;
      case ShapeKind.badge:
        return Icons.verified_outlined;
    }
  }

  Widget _modeBtn(String label, bool active, bool isDark, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          gradient: active ? AppColors.primaryGradient : null,
          color: active ? null : AppColors.chipFill(isDark),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : AppColors.textPrimary(isDark),
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
