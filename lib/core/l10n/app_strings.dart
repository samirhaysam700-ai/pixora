import 'package:flutter/material.dart';

/// Complete bilingual (Arabic RTL + English) string dictionary for Pixora.
class AppStrings {
  final bool isAr;
  const AppStrings(this.isAr);

  static AppStrings of(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    return AppStrings(code == 'ar');
  }

  String get appName => 'warda editor';
  String get tagline => isAr ? 'استوديو التصميم وتعديل الصور' : 'Photo & Graphic Design Studio';

  // Onboarding
  String get skip => isAr ? 'تخطي' : 'Skip';
  String get next => isAr ? 'التالي' : 'Next';
  String get getStarted => isAr ? 'ابدأ الإبداع' : 'Start Creating';
  String get onboard1Title => isAr ? 'عدّل صورك باحترافية' : 'Edit Like a Pro';
  String get onboard1Body => isAr
      ? 'فلاتر سينمائية، تعديلات ضوئية دقيقة، وشيدر فائق السرعة 60 إطاراً في الثانية.'
      : 'Cinematic filters, precision tonal sliders, and 60fps GPU shader effects.';
  String get onboard2Title => isAr ? 'صمّم بلا حدود' : 'Design Without Limits';
  String get onboard2Body => isAr
      ? 'طبقات ذكية، خطوط عربية ولاتينية، أشكال متجهة، وقوالب جاهزة لكل منصة.'
      : 'Smart layers, Arabic & Latin typography, vector shapes, and ready templates.';
  String get onboard3Title => isAr ? 'صدّر وشارك فوراً' : 'Export & Share Instantly';
  String get onboard3Body => isAr
      ? 'احفظ بدقة تصل إلى 4x بصيغة PNG أو JPG أو PDF وشارك أعمالك بلمسة واحدة.'
      : 'Export up to 4x resolution in PNG, JPG, or PDF and share in a single tap.';

  // Navigation
  String get navHome => isAr ? 'الرئيسية' : 'Home';
  String get navTemplates => isAr ? 'القوالب' : 'Templates';
  String get navProjects => isAr ? 'المشاريع' : 'Projects';
  String get navProfile => isAr ? 'حسابي' : 'Profile';

  // Home
  String get greeting => isAr ? 'أهلاً بك يا مبدع ✨' : 'Welcome back, Creator ✨';
  String get greetingSub => isAr ? 'ماذا ستصمم اليوم؟' : 'What will you create today?';
  String get pro => 'PRO';
  String get createNew => isAr ? 'إنشاء جديد' : 'Create New';
  String get createNewSub => isAr ? 'ابدأ من صورة أو لوحة فارغة أو قالب' : 'Start from a photo, canvas, or template';
  String get editPhoto => isAr ? 'تعديل صورة' : 'Edit Photo';
  String get blankCanvas => isAr ? 'لوحة فارغة' : 'Blank Canvas';
  String get collage => isAr ? 'كولاج' : 'Collage';
  String get template => isAr ? 'قالب' : 'Template';
  String get categories => isAr ? 'مقاسات سريعة' : 'Quick Formats';
  String get trendingTemplates => isAr ? 'قوالب رائجة' : 'Trending Templates';
  String get recentProjects => isAr ? 'مشاريعك الأخيرة' : 'Recent Projects';
  String get seeAll => isAr ? 'عرض الكل' : 'See all';
  String get noProjects => isAr ? 'لا توجد مشاريع بعد — ابدأ تصميمك الأول!' : 'No projects yet — start your first design!';
  String get rename => isAr ? 'إعادة تسمية' : 'Rename';
  String get duplicate => isAr ? 'نسخ' : 'Duplicate';
  String get delete => isAr ? 'حذف' : 'Delete';
  String get cancel => isAr ? 'إلغاء' : 'Cancel';
  String get save => isAr ? 'حفظ' : 'Save';
  String get apply => isAr ? 'تطبيق' : 'Apply';
  String get reset => isAr ? 'إعادة ضبط' : 'Reset';
  String get done => isAr ? 'تم' : 'Done';
  String get search => isAr ? 'ابحث...' : 'Search...';
  String get all => isAr ? 'الكل' : 'All';

  // Editor top bar & tools
  String get export => isAr ? 'تصدير' : 'Export';
  String get compare => isAr ? 'مقارنة' : 'Compare';
  String get compareHint => isAr ? 'اضغط مطولاً لمشاهدة الأصل' : 'Hold to view original';
  String get grid => isAr ? 'الشبكة' : 'Grid';
  String get saved => isAr ? 'تم الحفظ تلقائياً' : 'Autosaved';

  String get toolAdjust => isAr ? 'تعديل' : 'Adjust';
  String get toolFilters => isAr ? 'فلاتر' : 'Filters';
  String get toolCrop => isAr ? 'قص' : 'Crop';
  String get toolText => isAr ? 'نص' : 'Text';
  String get toolStickers => isAr ? 'ملصقات' : 'Stickers';
  String get toolShapes => isAr ? 'عناصر' : 'Elements';
  String get toolDraw => isAr ? 'رسم' : 'Draw';
  String get toolBackground => isAr ? 'خلفية' : 'Background';
  String get toolLayers => isAr ? 'طبقات' : 'Layers';
  String get toolEffects => isAr ? 'تأثيرات' : 'Effects';
  String get toolAI => isAr ? 'ذكاء اصطناعي' : 'AI Tools';
  String get toolTemplates => isAr ? 'قوالب' : 'Templates';

  // Adjustments
  String get brightness => isAr ? 'السطوع' : 'Brightness';
  String get contrast => isAr ? 'التباين' : 'Contrast';
  String get saturation => isAr ? 'التشبع' : 'Saturation';
  String get vibrance => isAr ? 'الحيوية' : 'Vibrance';
  String get exposure => isAr ? 'التعريض' : 'Exposure';
  String get highlights => isAr ? 'الإضاءات' : 'Highlights';
  String get shadows => isAr ? 'الظلال' : 'Shadows';
  String get warmth => isAr ? 'الدفء' : 'Warmth';
  String get tint => isAr ? 'الصبغة' : 'Tint';
  String get sharpness => isAr ? 'الحدة' : 'Sharpness';
  String get clarity => isAr ? 'الوضوح' : 'Clarity';
  String get vignette => isAr ? 'التظليل المحيطي' : 'Vignette';
  String get grain => isAr ? 'تحبب الفيلم' : 'Grain';
  String get fade => isAr ? 'البهتان' : 'Fade';
  String get blur => isAr ? 'الضبابية' : 'Blur';

  // Filters
  String get intensity => isAr ? 'الشدة' : 'Intensity';
  String get saveCustomFilter => isAr ? 'حفظ كفلتر مخصص' : 'Save Custom Filter';
  String get customFilters => isAr ? 'فلاتري' : 'My Filters';

  // Text
  String get addText => isAr ? 'إضافة نص' : 'Add Text';
  String get editText => isAr ? 'تعديل النص' : 'Edit Text';
  String get font => isAr ? 'الخط' : 'Font';
  String get style => isAr ? 'النمط' : 'Style';
  String get color => isAr ? 'اللون' : 'Color';
  String get gradient => isAr ? 'تدرج' : 'Gradient';
  String get stroke => isAr ? 'حدود' : 'Stroke';
  String get shadow => isAr ? 'ظل' : 'Shadow';
  String get glow => isAr ? 'توهج' : 'Glow';
  String get curve => isAr ? 'انحناء' : 'Curve';
  String get extrude3d => isAr ? 'ثلاثي الأبعاد' : '3D Extrude';
  String get backgroundBox => isAr ? 'خلفية النص' : 'Text Box';
  String get presets => isAr ? 'أنماط جاهزة' : 'Presets';

  // Draw
  String get brushPen => isAr ? 'قلم' : 'Pen';
  String get brushMarker => isAr ? 'ماركر' : 'Marker';
  String get brushHighlighter => isAr ? 'تحديد' : 'Highlighter';
  String get brushSpray => isAr ? 'بخاخ' : 'Spray';
  String get brushNeon => isAr ? 'نيون' : 'Neon';
  String get brushEraser => isAr ? 'ممحاة' : 'Eraser';
  String get size => isAr ? 'الحجم' : 'Size';
  String get opacity => isAr ? 'الشفافية' : 'Opacity';
  String get smoothing => isAr ? 'التنعيم' : 'Smoothing';

  // Background
  String get removeBg => isAr ? 'إزالة الخلفية' : 'Remove Background';
  String get solidColor => isAr ? 'لون ثابت' : 'Solid Color';
  String get bgImage => isAr ? 'صورة' : 'Image';
  String get transparent => isAr ? 'شفاف' : 'Transparent';

  // Layers
  String get noLayers => isAr ? 'لا توجد طبقات بعد' : 'No layers yet';
  String get mergeVisible => isAr ? 'دمج المرئية' : 'Merge Visible';
  String get groupSelected => isAr ? 'تجميع' : 'Group';
  String get blendMode => isAr ? 'وضع الدمج' : 'Blend Mode';

  // Effects
  String get fxGaussian => isAr ? 'ضبابية ناعمة' : 'Gaussian Blur';
  String get fxMotion => isAr ? 'ضبابية حركة' : 'Motion Blur';
  String get fxRadial => isAr ? 'ضبابية دائرية' : 'Radial Blur';
  String get fxGlitch => isAr ? 'جليتش' : 'Glitch';
  String get fxDuotone => isAr ? 'لونان' : 'Duotone';
  String get fxHalftone => isAr ? 'نقاط طباعة' : 'Halftone';
  String get fxDoubleExp => isAr ? 'تعريض مزدوج' : 'Double Exposure';
  String get fxLightLeak => isAr ? 'تسرب ضوئي' : 'Light Leak';
  String get fxDust => isAr ? 'غبار كلاسيكي' : 'Dust';
  String get fxBokeh => isAr ? 'بوكيه' : 'Bokeh';
  String get fxRain => isAr ? 'مطر' : 'Rain';
  String get fxMirror => isAr ? 'مرآة' : 'Mirror';

  // AI
  String get aiAutoEnhance => isAr ? 'تحسين تلقائي' : 'Auto Enhance';
  String get aiRemoveObject => isAr ? 'إزالة عنصر' : 'Remove Object';
  String get aiBgRemove => isAr ? 'عزل الخلفية' : 'BG Remover';
  String get aiUpscale => isAr ? 'رفع الدقة 4K' : 'AI Upscale';
  String get aiColorize => isAr ? 'تلوين أبيض وأسود' : 'Colorize B&W';
  String get aiGenerate => isAr ? 'توليد صورة بالذكاء' : 'AI Image Gen';
  String get aiMagicEraser => isAr ? 'الممحاة السحرية' : 'Magic Eraser';
  String get aiApiNote => isAr
      ? 'يعمل بالمعالجة المحلية الفورية مع جاهزية كاملة لربط API خارجي.'
      : 'Runs instant on-device preview with plug-and-play external AI API hooks.';

  // Export
  String get exportTitle => isAr ? 'تصدير التصميم' : 'Export Design';
  String get format => isAr ? 'الصيغة' : 'Format';
  String get quality => isAr ? 'الجودة' : 'Quality';
  String get resolution => isAr ? 'الدقة' : 'Resolution';
  String get estimatedSize => isAr ? 'الحجم التقريبي' : 'Estimated Size';
  String get saveToGallery => isAr ? 'حفظ في المعرض' : 'Save to Gallery';
  String get shareDesign => isAr ? 'مشاركة' : 'Share';
  String get exportSuccess => isAr ? 'تم حفظ التصميم بنجاح!' : 'Design saved successfully!';

  // Collage
  String get collageTitle => isAr ? 'صانع الكولاج' : 'Collage Maker';
  String get spacing => isAr ? 'المسافة' : 'Spacing';
  String get cornerRadius => isAr ? 'استدارة الزوايا' : 'Corner Radius';
  String get openInEditor => isAr ? 'فتح في المحرر' : 'Open in Editor';
  String get collageTip => isAr
      ? 'اضغط على أي خانة لإضافة صورة أو اسحبها للتبديل'
      : 'Tap any cell to pick a photo or drag to swap cells';

  // Profile & Settings
  String get darkMode => isAr ? 'الوضع الداكن' : 'Dark Mode';
  String get language => isAr ? 'اللغة (العربية / English)' : 'Language (Arabic / English)';
  String get upgradePro => isAr ? 'الترقية إلى warda editor PRO' : 'Upgrade to warda editor PRO';
  String get proBenefits => isAr
      ? 'افتح جميع أدوات الذكاء الاصطناعي، التصدير بدقة 4x، وجميع القوالب الحصرية.'
      : 'Unlock all AI tools, 4x Ultra-HD export, and every premium template.';
  String get settings => isAr ? 'الإعدادات' : 'Settings';
  String get storageInfo => isAr ? 'حفظ تلقائي كل 10 ثوانٍ في Hive' : 'Autosave every 10s in Hive';
}
