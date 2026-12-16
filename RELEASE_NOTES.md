### بالعربية
- **ترقية محاكاة التصميم بالذكاء الاصطناعي 1:1 (حتى بدون إرسال أي صور!) (`AI Copilot Reference Clone Pro ✨`)**:
  - لما تبعت للذكاء الاصطناعي صورة تصميم مرجعي فقط (بدون أي صور من عندك) وتقوله صمم زيها، دلوقتي بيستخدم محرك التحليل البصري لحساب الإحداثيات الدقيقة لكل إطار صورة وعنصر، ويبني **إطارات صور فارغة تفاعلية** (`add_empty_photo_frame` / `emptyFrame: true`) في نفس الأماكن والمقاسات والزوايا والحدود بالظبط جاهزة لإضافة صورك!
  - لكل عبارة أو ملصق أو قمر أو قلب أو علامة في التصميم المرجعي، الذكاء الاصطناعي بيبحث في **بيكس ارت وبينترست** لحد ما يلاقي العنصر المطابق ويحطه بدقة في مكانه بدون تداخل، ولو ملقاش الجملة كملصق بيكتبها هو بنفسه بالخط العربي المطابق وخلفية البطاقة المناسبة (`backgroundColor`) وبعرض مضبوط 100%!
- **ثورة في «تفكيك ومحاكاة التصميم 1:1» (للصور وملفات PDF معاً ✨✂️)**:
  - استخراج الخلفية الأصلية النظيفة، وقص كل عبارة ومخطوطة وقمر وقلب وملصق كطبقة PNG شفافة حقيقية بدقة HD، مع وضعين جاهزين («قالب صور فارغ» أو «تفكيك كامل وقص الصور للتعديل») ودعم كامل لملفات **PDF**!

### English
- **AI Copilot 1:1 Reference Design Cloning Without User Photos (`v2.52.1 ✨`)**:
  - `analyze_reference_image` now returns exact Computer-Vision measured `detectedPhotoFrames` and `detectedDecorAndQuoteZones` coordinates.
  - `build_pro_design` (`emptyFrame: true`) & new `add_empty_photo_frame` tool automatically create interactive empty photo frame slots when cloning a reference design with zero user photos attached.
  - Upgraded `add_text`, `build_pro_design.texts` (`backgroundColor`, `widthPct`, `hasGlow`), and `search_picsart` (`backgroundsOnly`) so the AI actively hunts stickers/moons/hearts/phrases across Picsart & Pinterest and falls back cleanly to exact verbatim styled Arabic/English typography with zero overlaps!
- **Includes v2.52.0 1:1 HD Smart Design Deconstructor for Images & PDFs**.
