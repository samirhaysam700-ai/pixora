### بالعربية
- **ترقية ضخمة لسرعة وخفة التطبيق على الأجهزة الضعيفة (`60 FPS Lite Performance ⚡`)**:
  - **إزالة التمويه الثقيل المستمر (`BackdropFilter`) والأنيميشن اللانهائي**: إيقاف إعادة رسم الـ GPU المستمرة `60 مرة/ثانية` على زر `AI` وفي كل كروت `GlassPanel` وشاشة الشات وشبكة الصفحات لتصبح حركة المحرر والتمرير خفيفة وسلسة جداً بدون تهنيج أو سخونة!
  - **تخفيض استهلاك الرام للصور بنسبة 80%–95% (`cacheWidth` + `imageCache 56MB`)**: فك ضغط صور المعرض واللوحة ومصغّرات المشاريع والصفحات والشات بأحجام ذكية بدون التضحية بالجودة الأصلية عند التصدير، مع تسريع تشغيل التطبيق عند البداية بتأجيل تحميل الخطوط وتنظيف الكاش للخلفية!
- **شاشة شات الذكاء الاصطناعي بكامل الشاشة ونظيفة تماماً (`Full-Screen Clean AI Chat`)**:
  - عند فتح **مساعد AI** يفتح الآن في شاشة كاملة مريحة ومرتّبة كأي تطبيق شات احترافي (مع إزالة شريط الاختصارات السفلي بالكامل!)، واستجابة سريعة للوحة المفاتيح وزر رجوع سلس للتصميم!
- **ترقية «مساعد وردة المجاني ⚡ (`Warda AI Free`)» بنموذج سحابي حقيقي (`GPT Cloud LLM`) مجاناً بدون مفتاح API!**:
  - يعتمد الآن على نموذج سحابي حقيقي (`gpt-6-luna-classic` عبر Pollinations مجاناً بدون مفتاح) يفهم أي طلب عربي/مصري/إنجليزي وينفّذ كل أدوات المحرر في خطوة واحدة بدون إهدار طلبات، مع محرك محلي فوري كاحتياطي عند عدم وجود إنترنت أو الضغط!
- **يشمل إصلاح نماذج GitHub Models الكامل (`v2.47.1`)** + تحديث جزئي ذكي فائق الصغر (`Smart Delta Patch ⚡`)!

### English
- **Major Low-End Device Performance Overhaul (`60 FPS Lite Performance ⚡`)**:
  - Eliminated continuous 60fps `AnimationController.repeat()` + `BackdropFilter` GPU blur passes from `AiCopilotFab`, `GlassPanel`, `AiCopilotSheet`, `AiFloatingConfirmationBanner`, and `PagesOverviewSheet`.
  - Added smart `cacheWidth` + `gaplessPlayback` across canvas photos, thumbnails, pages, and chat chips (slashing bitmap RAM by 80–95%), capped `imageCache` to 56 MB, and deferred startup font/cache work for instant launch!
- **Full-Screen AI Copilot Chat**:
  - Opens as a crisp full-screen chat page instead of a half-screen sheet for effortless reading, typing, and image selection.
- **Upgraded `Warda AI Free ⚡` with Real Zero-Key Cloud GPT LLM**:
  - Routes through real zero-key cloud `gpt-6-luna-classic` (JSON tool-calling in one batch + 0ms cached reply!) with instant offline fallback, plus includes all `v2.47.1` GitHub Models fixes!
