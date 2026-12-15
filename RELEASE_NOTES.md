### بالعربية
- **تخفيض ضخم في حجم التطبيق (حذف ~150 ميجا من الملفات غير المستخدمة!)**:
  - تصفية مكتبات المعالجات الأصلية لـ `arm64-v8a` فقط وحذف جداول التشفير الزائدة، مما خفّض حجم ملف التثبيت الكامل من **227 ميجا إلى ~70–85 ميجا فقط** (أسرع 3× في التحميل والتثبيت!).
- **نظام التحديثات الجزئية الذكية (`Smart Delta Patch ⚡`)**:
  - بدءاً من هذا الإصدار، أي تحديث قادم من داخل التطبيق سيقوم بتنزيل **التعديلات الجديدة فقط** (~3 إلى 10 ميجا بدل تنزيل التطبيق بالكامل — **توفير حتى 95% من الإنترنت!**) ثم يدمجها محلياً على جهازك مع النسخة المثبّتة ويتحقق منها ببصمة `SHA-256` قبل التثبيت الفوري!
  - يتم بناء ملفات التحديث الجزئي تلقائياً من آخر إصدارين على GitHub Releases، مع رجوع تلقائي سلس لتحميل النسخة المخففة في حال تخطي عدة إصدارات.

### English
- **Massive APK Size Reduction (~150 MB Slimmer!)**:
  - Scoped native libraries to `arm64-v8a` and stripped unused BouncyCastle PQC resource tables, shrinking the full release APK from **227 MB down to ~70–85 MB**!
- **True Incremental Delta Patch Updates (`WDP1 Smart Delta ⚡`)**:
  - Future in-app updates now download **ONLY the binary delta patch** (~3–10 MB instead of the full APK — saving up to **95% mobile data!**), reconstruct the exact signed APK locally with zero heap pressure (`MappedByteBuffer` + SHA-256 verification), and launch the native Android installer immediately!
