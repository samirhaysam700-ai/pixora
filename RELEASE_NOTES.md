### بالعربية
- **محرك محاكاة التصاميم 1:1 الاحترافي بالذكاء الاصطناعي (`Exact 1:1 Reference Cloning 🎨✨`)**:
  - **تحليل دقيق للتصميم المرجعي (`analyze_reference_image`)**: يستخرج تلقائياً نفس مقاس ونسبة التصميم، وألوان الخلفية الحقيقية بالدرجة الدقيقة (`HEX`)، ويكتشف فوراً إن كانت الخلفية سادة أم تدرجاً أم منقوشة/مزخرفة!
  - **استنساخ نفس خلفية التصميم بالظبط**: يدعم سماء النجوم والخلفية السادة والمتدرجة، وإذا كانت الخلفية منقوشة أو ورقية أو رخامية أو مزخرفة يبحث تلقائياً في **بنترست** ويطبّقها كخلفية، أو **يولّد خلفية مطابقة تماماً بالذكاء الاصطناعي** (عبر Gemini Image Gen أو Pollinations)!
  - **نفس العبارات المكتوبة + نفس الخط المستخدم بالظبط (`search_fonts` + تحميل تلقائي للخطوط!)**: ينقل المساعد كل العبارات العربية والإنجليزية المكتوبة في التصميم المرجعي حرفياً، ويطابق نوع الخط (رقعة `Aref Ruqaa`، كوفي `Reem Kufi`، نسخ/ثلث `Amiri`، فارسي/ديواني `Gulzar`، خطوط إنجليزية مخطوطة `Great Vibes / Playfair`... أو بالبحث داخل مكتبة **+1900 خط Google Fonts**) ويحمّل الخط ويطبّقه فوراً تلقائياً!
  - **نظام البحث والتصميم الذاتي بـ 4 مستويات لأي عنصر غير موجود**: أي ملصق أو شريط لاصق أو وردة أو مخطوطة أو زخرفة في التصميم المرجعي يبحث عنها المساعد تلقائياً في **بيكس ارت** ← ثم **بنترست/بيكساباي مع تفريغ الخلفية تلقائياً** ← أو **يصمّمها بنفسه كملصق فيكتور شفاف 1024px** ← أو **يولّدها بالذكاء الاصطناعي مفرّغة الخلفية** ويضعها في مكانها الدقيق، مع مراجعة بصرية متقابلة حتى 3 جولات!
- **كاشف تداخل العناصر الذكي + تحسين ذكاء «ظبط التصميم» وفلترة نماذج Gemini**:
  - يكشف النظام الآن تلقائياً أي عنصرين متداخلين فوق بعض (`layoutDiagnostics`) ويُبلغ المساعد بأسماء وأرقام العناصر المتصادمة ليفصلها ويوسط العبارات بدقة قبل الرد بدلاً من ترك القلوب فوق الكلام!
  - فصل ذكي بين 3 أوضاع: **تعديل جراحي محدد** (لا يمس باقي التصميم)، **تنسيق وتظبيط التصميم الحالي** («ظبط التصميم» مع الحفاظ على كل صورك وعباراتك)، و**محاكاة 1:1 من الصفر**.
  - فلترة نماذج توليد الصور (`-image` مثل `gemini-3.1-flash-image`) من قائمة نماذج الشات حتى يختار البرنامج تلقائياً أقوى نماذج الفهم والأدوات (`Gemini Pro / Flash`)!
- **تحديث جزئي ذكي فائق الصغر (`Smart Delta Patch ⚡`)**: ~1 ميجا فقط!

### English
- **Exact 1:1 Reference Design Cloning Engine (`AI Copilot v2.46.0 🎨✨`)**:
  - **Precision Reference Inspector (`analyze_reference_image`)**: Automatically extracts exact dimensions, matching canvas aspect ratio, sampled hex background colors, dominant palette, and gradient vs. texture/pattern detection.
  - **Exact Background Cloning**: Supports solid, gradient, starry night, Pinterest texture backgrounds (`asBackground: true`), and bespoke AI-generated backgrounds (with native Gemini image generation + Pollinations fallback).
  - **Verbatim Phrases + Exact Font Matching & Auto-Download (`search_fonts`)**: Transcribes every Arabic/English phrase verbatim, matches the exact calligraphy/script/serif/modern typeface from the 1,900+ Google Fonts catalog, and automatically downloads & loads the true `.ttf` font live!
  - **4-Tier Missing Element Pipeline + 3-Pass Reference Self-Check**: Automatically hunts or synthesizes every sticker, washi tape, floral, calligraphy, or ornament via Picsart -> Pinterest/Pixabay (with auto background cutout) -> 1024px offline vector sticker synthesis -> AI sticker generation (with auto cutout), followed by side-by-side visual verification.
- **Automatic 2D Collision Diagnostics + 3-Mode Spatial Intelligence + Smarter Gemini Model Picker**:
  - Auto-detects overlapping layers (`layoutDiagnostics`) on every turn so AI Copilot actually separates colliding corner hearts/banners and centers titles instead of leaving overlaps behind.
  - Clean 3-mode intent routing (Targeted Edit vs. Polish/Fix Layout vs. Exact 1:1 Reference Cloning) and filters out image-gen-only models (`-image`) from the chat agent model picker.
