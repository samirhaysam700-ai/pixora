import 'package:flutter/material.dart';

/// Complete bilingual (Arabic RTL + English) string dictionary for warda editor.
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
  String get onboard1Title => isAr ? 'عدّل صورك بدقة' : 'Edit With Precision';
  String get onboard1Body => isAr
      ? 'فلاتر احترافية، تعديلات ضوئية دقيقة، وتحكم كامل بالصورة داخل أي إطار.'
      : 'Studio filters, precision tonal sliders, and Canva-style inner photo framing.';
  String get onboard2Title => isAr ? 'صمّم بأي مقاس' : 'Design Any Size';
  String get onboard2Body => isAr
      ? 'تحكم بأبعاد التصميم بالبكسل أو السنتيمتر، كولاج مباشر على السبورة، و95+ خط عربي وإنجليزي.'
      : 'Custom px or cm canvas sizing, live in-editor collage grids, and 95+ Arabic & Latin fonts.';
  String get onboard3Title => isAr ? 'صدّر وشارك فوراً' : 'Export & Share Instantly';
  String get onboard3Body => isAr
      ? 'احفظ بدقة تصل إلى 4x بصيغة PNG أو JPG أو PDF وشارك أعمالك بلمسة واحدة.'
      : 'Export up to 4x resolution in PNG, JPG, or PDF and share in a single tap.';

  // Navigation
  String get navHome => isAr ? 'الرئيسية' : 'Home';
  String get navTemplates => isAr ? 'القوالب' : 'Templates';
  String get navProjects => isAr ? 'المشاريع' : 'Projects';
  String get navProfile => isAr ? 'الإعدادات' : 'Settings';

  // Home
  String get greeting => isAr ? 'أهلاً بك في warda editor ✨' : 'Welcome to warda editor ✨';
  String get greetingSub => isAr ? 'ماذا ستصمم اليوم؟' : 'What will you design today?';
  String get createNew => isAr ? 'إنشاء تصميم جديد' : 'Create New Design';
  String get createNewSub => isAr ? 'اختر صورة أو مقاس مخصص أو كولاج مباشر' : 'Start from a photo, custom size, or live collage';
  String get editPhoto => isAr ? 'تعديل صورة' : 'Edit Photo';
  String get blankCanvas => isAr ? 'مقاس مخصص' : 'Custom Size';
  String get collage => isAr ? 'كولاج صور' : 'Collage';
  String get template => isAr ? 'قالب جاهز' : 'Template';
  String get categories => isAr ? 'مقاسات جاهزة' : 'Quick Sizes';
  String get trendingTemplates => isAr ? 'قوالب جاهزة' : 'Ready Templates';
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
  String get grid => isAr ? 'الشبكة' : 'Grid';
  String get saved => isAr ? 'تم الحفظ تلقائياً' : 'Autosaved';

  String get toolCanvasSize => isAr ? 'الأبعاد' : 'Size';
  String get toolCollage => isAr ? 'كولاج' : 'Collage';
  String get toolAddPhoto => isAr ? 'صورة' : 'Photo';
  String get toolInnerCrop => isAr ? 'قص داخلي' : 'Frame Crop';
  String get toolAlign => isAr ? 'محاذاة' : 'Align';
  String get toolAdjust => isAr ? 'تعديل' : 'Adjust';
  String get toolFilters => isAr ? 'فلاتر' : 'Filters';
  String get toolCrop => isAr ? 'تدوير' : 'Transform';
  String get toolText => isAr ? 'نص' : 'Text';
  String get toolStickers => isAr ? 'ملصقات' : 'Stickers';
  String get toolShapes => isAr ? 'أشكال' : 'Shapes';
  String get toolDraw => isAr ? 'رسم' : 'Draw';
  String get toolBackground => isAr ? 'خلفية' : 'Background';
  String get toolLayers => isAr ? 'طبقات' : 'Layers';
  String get toolEffects => isAr ? 'تأثيرات' : 'Effects';
  String get toolTemplates => isAr ? 'قوالب' : 'Templates';

  // Canvas Size & Units
  String get canvasSizeTitle => isAr ? 'أبعاد التصميم' : 'Design Dimensions';
  String get width => isAr ? 'العرض' : 'Width';
  String get height => isAr ? 'الارتفاع' : 'Height';
  String get swapDimensions => isAr ? 'قلب الاتجاه' : 'Swap';
  String get applySize => isAr ? 'تطبيق المقاس' : 'Apply Size';
  String get chooseSizeAndGrid => isAr ? 'اختر مقاس التصميم وشكل الكولاج' : 'Choose Design Size & Collage Grid';
  String get openStudio => isAr ? 'افتح سبورة التصميم' : 'Open Design Canvas';
  String get fillPhotos => isAr ? 'اختيار صور للكولاج' : 'Pick Collage Photos';

  // Inner Crop Mode (Canva-style)
  String get innerCropBanner => isAr
      ? 'وضع تعديل الصورة داخل الإطار — اسحب أو كبّر الصورة'
      : 'Inner Frame Crop — Drag or zoom photo inside frame';
  String get innerZoom => isAr ? 'تكبير داخلي' : 'Inner Zoom';
  String get frameShape => isAr ? 'شكل الإطار' : 'Frame Mask';
  String get doubleTapHint => isAr
      ? 'اضغط مرتين على أي صورة لضبطها من الداخل'
      : 'Double-tap any photo to adjust inside its frame';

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
  String get font => isAr ? 'الخطوط' : 'Fonts';
  String get style => isAr ? 'النمط' : 'Style';
  String get color => isAr ? 'اللون' : 'Color';
  String get gradient => isAr ? 'تدرج' : 'Gradient';
  String get stroke => isAr ? 'حدود' : 'Stroke';
  String get shadow => isAr ? 'ظل' : 'Shadow';
  String get glow => isAr ? 'تأثيرات' : 'Effects';
  String get curve => isAr ? 'انحناء' : 'Curve';
  String get extrude3d => isAr ? 'ثلاثي الأبعاد' : '3D Extrude';
  String get backgroundBox => isAr ? 'خلفية النص' : 'Text Box';
  String get presets => isAr ? 'أنماط' : 'Presets';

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
  String get solidColor => isAr ? 'لون ثابت' : 'Solid Color';
  String get bgImage => isAr ? 'صورة خلفية' : 'Photo BG';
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
  String get collageTitle => isAr ? 'كولاج الصور' : 'Photo Collage';
  String get spacing => isAr ? 'المسافة' : 'Spacing';
  String get cornerRadius => isAr ? 'الزوايا' : 'Radius';
  String get openInEditor => isAr ? 'افتح في السبورة' : 'Open Canvas';
  String get collageTip => isAr
      ? 'اضغط على أي خانة لإضافة صورة أو اضغط مرتين لضبطها من الداخل'
      : 'Tap a cell to add a photo or double-tap to pan/zoom inside';

  // Profile & Settings
  String get darkMode => isAr ? 'الوضع الداكن' : 'Dark Mode';
  String get language => isAr ? 'اللغة (العربية / English)' : 'Language (Arabic / English)';
  String get settings => isAr ? 'الإعدادات' : 'Settings';
  String get storageInfo => isAr ? 'حفظ تلقائي فوري آمن (300ms)' : 'Instant crash-safe atomic autosave (300ms)';
}
