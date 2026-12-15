### بالعربية
- **ترقية ذكاء وفهم المساعد الذكي (`AI Copilot`) — تعديل دقيق بدون مسح أو تخريب التصميم!**:
  - **وضع التعديل الجراحي الدقيق (`Surgical Edit Mode`)**: عندما تطلب تعديلاً بسيطاً أو محدداً على تصميم قائم (تغيير لون نص، تحريك/تكبير عنصر، إضافة إطار لصورة، تغيير الخلفية...) ينفّذ المساعد **طلبك بالضبط فقط** ويحافظ 100% على باقي صورك ونصوصك وتصميمك بدون لمسها أو مسحها!
  - **حماية التصميم من المسح أو إعادة البناء العشوائي**: تم جعل `build_pro_design` لا يمسح الطبقات الموجودة افتراضياً (`clearExisting: false`) ويطلب **إذنك الصريح** قبل أي إعادة بناء لتصميم فيه عناصر بالفعل.
  - **مراجعة بصرية ذكية حسب نوع الطلب**: التعديلات البسيطة لم تعد تدفع المساعد لمسح التصميم أو إعادة ترتيبه، وتعمل بشكل أسرع وأدق.
  - **رؤية أدق للعنصر المحدد وإطارات الصور**: المساعد يرى الآن بوضوح العنصر المحدد حالياً وإطار وظل وحواف كل صورة، مع تنظيف أي رموز داخلية زائدة (`sylthought`) من ردود نماذج Gemini.
- **يشمل كل مميزات `v2.45.4`**: التصاق الصور بإطاراتها بدون فراغات في الزوايا، بطاقة طلب الإذن العائمة عند تنزيل شات الـ AI، زر `AI` الزجاجي شبه الشفاف، وتثبيت الشات على آخر رسالة دائماً.
- **تحديث جزئي ذكي فائق الصغر (`Smart Delta Patch ⚡`)**: ~1.5 ميجا فقط!

### English
- **Smarter, Surgical-First AI Copilot — No More Unwanted Wipes or Redesigns!**:
  - **Strict Surgical Edit Mode**: When your canvas already has layers and you ask for a targeted change (recoloring text, moving/resizing a layer, adding a border, changing background, etc.), AI Copilot now edits **ONLY** what you asked for while keeping 100% of all other layers untouched.
  - **Context-Aware Protection on `build_pro_design`**: Changed `clearExisting` default to `false` and gated full rebuilds on populated canvases behind explicit user confirmation.
  - **Scoped Visual Self-Check**: Targeted edits run a strict non-destructive verification instead of triggering full-canvas redesigns.
  - **Richer Layer Awareness + Clean Replies**: Exposed `isSelected`, image border/radius/shadow details to the model, and stripped leaked `sylthought`/`<thought>` preview tokens.
- Includes all `v2.45.4` fixes & ~1.5 MB **Smart Delta Patch (`WDP1 ⚡`)** updates!
