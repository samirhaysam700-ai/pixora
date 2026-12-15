### بالعربية
- **إصلاح جذري لنماذج GitHub Models (GPT-4o / GPT-4.1) وعدم تنفيذ الأدوات!**:
  - إضافة الترويسات الرسمية المطلوبة لبوابة **GitHub Models** (`Accept: application/vnd.github+json` + `X-GitHub-Api-Version: 2022-11-28`).
  - دعم قراءة الاستجابات بنوعيها (**SSE Streaming** وكذلك **JSON غير المتدفق** `choices[0].message.tool_calls`!) بحيث لا تُهمل استدعاءات الأدوات أبداً!
  - ضغط تلقائي ذكي لوصف الأدوات والكتالوج ومعاينة الصورة لـ GitHub Models حتى تبقى الرسائل دائماً تحت الحد المجاني (`8,000 توكن`) وتنفّذ التعديلات بسرعة ودقة!
  - منع ظهور رسالة «تم تنفيذ المطلوب بنجاح ✓» الوهمية عند عودة استجابة فارغة بدون تنفيذ أي أداة — الآن يظهر تشخيص واضح ومباشر للسبب.
- **تحديث جزئي ذكي فائق الصغر (`Smart Delta Patch ⚡`)**: ~0.6 ميجا فقط!

### English
- **Fixed GitHub Models (`models.github.ai/inference`) Tool Calling & Silent Empty Responses!**:
  - Added required GitHub Models headers (`Accept: application/vnd.github+json`, `X-GitHub-Api-Version: 2022-11-28`).
  - Added full non-SSE JSON fallback parsing (`choices[0].message.tool_calls` + resilient `tool_calls` index matching) so tool calls are never silently dropped.
  - Auto-compacted tool descriptions, catalogs, history, and preview size for GitHub Models' 8K free-tier token cap.
  - Eliminated false "Done!" replies when a provider returns an empty response with zero executed tools.
- Includes ~0.6 MB **Smart Delta Patch (`WDP1 ⚡`)** updates!
