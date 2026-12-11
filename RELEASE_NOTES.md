### بالعربية
- **إصلاح خطأ الصلاحيات عند إرسال دعوة مشاركة المشروع (`permission-denied`)**:
  - معالجة فحص وجود المشروع المشترك لأول مرة وإنشاء مستند المشروع الأساسي قبل رفع أصول الصور لضمان توافق تام مع قواعد أمان Firebase Firestore عند دعوة أي مستخدم للتعديل المشترك.
- **حفظ التصاميم والملفات بالاسم الأصلي تماماً بدون أرقام زائدة**:
  - عند تصدير أو مشاركة التصميم بصيغة **PDF أو PNG أو JPG أو `.warda`**، يُحفظ الملف الآن **بنفس الاسم الذي كتبته تماماً** (بدون إضافة أي أرقام أو طوابع زمنية بجانب الاسم).
- **رفع وتحسين جودة التصميم بالكامل من شريط التصميم السفلي (AI HD ✨)**:
  - إضافة زر **«تحسين الجودة»** مباشرة في القائمة السفلية لصفحة التصميم لالتقاط التصميم كاملاً بدقة عالية وفتحه داخل استوديو تحسين الجودة بالذكاء الاصطناعي (`Real-ESRGAN 4×`، `RealPLKSR 2×`، ترميم الوجوه، وتحسين فوري بدون نت + شريط مدى التحسين `0%–100%`).
  - إمكانية حفظ التصميم المحسّن في المعرض مباشرة أو تطبيقه داخل المشروع إما **كصفحة محسّنة جديدة** (تحفظ كل طبقاتك الأصلية) أو **على الصفحة الحالية** (قابل للتراجع).
- **خصوصية البحث في مشاركة المشاريع**:
  - إخفاء قائمة كل الحسابات المسجلة عند فتح نافذة مشاركة/التعاون على المشروع — لا يظهر الآن سوى المستخدمين المطابقين لما تبحث عنه بالاسم أو البريد الإلكتروني (بدءاً من حرفين).
- **تنظيف الشريط العلوي لصفحة التصميم**:
  - إزالة زر «أدوات سريعة ⚡» من الشريط العلوي داخل صفحة التصميم لتوفير مساحة أوضح وأنضف أثناء العمل.

### English
- **Fixed `cloud_firestore/permission-denied` When Inviting Collaborators**:
  - Fixed initial shared-project existence probe and created the parent `shared_projects/{id}` document with `memberUids` BEFORE uploading asset sub-documents so Firestore security rules authorize invites and asset uploads cleanly.
- **Exact Clean Filenames on Export (No Random/Timestamp Numbers)**:
  - Exporting or sharing designs as **PDF, PNG, JPG, or `.warda`** now saves using **the exact name you wrote** — no timestamp numbers appended.
- **Whole-Design AI HD Quality Enhancer in Editor Bottom Bar**:
  - Added **HD Upscale** directly to the Editor bottom bar to render the entire current design cleanly and open it in the AI Quality Enhancer Studio.
- **Privacy-First User Search & Cleaner Editor Header**:
  - Only accounts matching your search query (2+ characters) appear in Share & Collaborate, and removed the Quick Tools (⚡) button from inside the Editor header.
