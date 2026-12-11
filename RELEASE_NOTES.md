### بالعربية
- **إصلاح جذري لتعليق وثقل البرنامج أثناء التصميم — بالإنترنت وبدونه (أداء فائق السلاسة 🚀)**:
  - **تسريع محرك الرسم والتصميم (حتى بدون إنترنت 100%)**:
    - إزالة مرشّحات الألوان (`ColorFiltered`) غير الضرورية عن الصور ولوحة العمل عند عدم وجود فلتر/تعديل نشط، مما ألغى عشرات عمليات الرسم الخلفية الثقيلة على كارت الشاشة (GPU) في كل إطار.
    - عزل الخلفية وكل عنصر وطبقة رسم داخل `RepaintBoundary` مستقل بحيث لا يُعاد رسم أي صورة أو خلفية أو نص ثابت عند تحريك أو تكبير عنصر آخر.
    - إضافة ذاكرة تخزين لقياس النصوص العربية (`TextPainter`) وفحص وجود الملفات لمنع إعادة قياس كل النصوص أو قراءة القرص في كل لحظة تحريك.
    - منع إعادة بناء الشريط العلوي والسفلي وأدوات المحرر أثناء سحب أو تكبير أو تدوير العناصر أو عمل زوم للوحة العمل.
  - **تسريع الحفظ والمزامنة السحابية مع Firebase**:
    - نقل ضغط ومعالجة وتشفير الصور للمزامنة السحابية والتعاون المشترك بالكامل إلى **خيوط خلفية منفصلة (Dart Isolates)** بعيداً عن واجهة التصميم.
    - إضافة ذاكرة ذكية لبصمات الصور وإلغاء تحميل الصور من Firebase عند كل حفظ تلقائي، وفصل الحفظ السحابي عن لحظات التصميم النشط (صفر حفظ أثناء السحب/التكبير، وحفظ سحابي هادئ في الخلفية + رفع فوري عند الخروج).

### English
- **Major Design Performance & 60–120fps Rendering Overhaul (Online & Offline 🚀)**:
  - **Offline Canvas & GPU Engine Optimization**:
    - Eliminated redundant identity `ColorFiltered` GPU off-screen `saveLayer` passes on every photo layer and artboard when no filter/adjustment is active, and skipped `Opacity` wrappers at 100% opacity.
    - Isolated background, drawing layer, and every individual canvas layer inside dedicated `RepaintBoundary` layers so moving/scaling one element never repaints other layers or complex backgrounds.
    - Added fast caches for Arabic/Latin `TextPainter` box measurements and file existence checks, switched canvas photos to `FilterQuality.medium` + `gaplessPlayback`, and isolated `EditorScreen` chrome via targeted Riverpod selectors so header/dock/sheets never rebuild during gestures or pinch-zoom.
  - **Firebase Cloud Sync & Autosave Decoupling**:
    - Offloaded all Cloud Sync, Collaboration, and Account Library image processing to background Dart Isolates (`compute()`), eliminated `assetsCol.get()` full downloads, cached unchanged asset fingerprints (0 ms / 0 bytes), paused saves during active gestures, and decoupled Firebase backup from live editing.
