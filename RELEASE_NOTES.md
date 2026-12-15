### بالعربية
- **تحديث وتصحيح كامل لنماذج Google AI Studio (`Gemini 3.5`) والنماذج المجانية الحية**:
  - **إصلاح خطأ `thought_signature` في Google AI Studio (`gemini-3.5-flash-lite`)**: حفظ وإرجاع توقيع التفكير (`thoughtSignature`) تلقائياً في استدعاءات الأدوات المتعددة، وإخفاء نصوص التفكير الداخلية، وتصحيح مخطط الأدوات بدون معاملات — لتعمل تعديلات الذكاء الاصطناعي متعددة الخطوات بسلاسة 100%!
  - **تحديث النماذج الافتراضية المجانية للنماذج الشغّالة فعلياً**:
    - **Google AI Studio**: الافتراضي الآن **`gemini-3.5-flash-lite`** مع **جلب حيّ لكل نماذج Gemini المتاحة على حسابك** عند الضغط على «تصفح»!
    - **OpenRouter المجاني (دخول بضغطة واحدة)**: تحديث القائمة إلى أحدث النماذج المجانية الفعّالة بالرؤية والأدوات (**`google/gemma-4-31b-it:free`**، **`google/gemma-4-26b-a4b-it:free`**، **`nvidia/nemotron-3.5-super-vl:free`**، **`z-ai/glm-5.3:free`**) مع التبديل التلقائي عند الضغط.
    - **GitHub Models (OpenAI مجاني)**: تشغيل `openai/gpt-4o-mini` و`openai/gpt-4.1-mini` و`openai/gpt-4o` مجاناً.
- **متاح للأندرويد (`.apk`) والكمبيوتر ويندوز (`.exe` ونسخة محمولة ZIP)**!

### English
- **Full Google AI Studio (`Gemini 3.5`) & Live Free Models Hotfix**:
  - **Fixed Gemini 3.5 multi-step tool calling (`thoughtSignature`)**: preserves and replays `thoughtSignature` on `functionCall` parts, filters internal `thought: true` chunks, and omits empty `parameters` objects on zero-arg declarations so multi-step edits run cleanly end-to-end.
  - **Updated default & live free models**:
    - **Google AI Studio**: defaults to **`gemini-3.5-flash-lite`** and dynamically fetches all live `generateContent` models from `/v1beta/models` in the model browser!
    - **OpenRouter 1-Click Free**: updated curated & auto-fallback chain to live Dec 2026 vision+tools models (`google/gemma-4-31b-it:free`, `google/gemma-4-26b-a4b-it:free`, `nvidia/nemotron-3.5-super-vl:free`, `z-ai/glm-5.3:free`).
    - **GitHub Models (Free OpenAI)**: `openai/gpt-4o-mini`, `openai/gpt-4.1-mini`, `openai/gpt-4o`.
- **Built for both Android (`.apk`) and Windows Desktop (`.exe` installer & portable `.zip`)**.
