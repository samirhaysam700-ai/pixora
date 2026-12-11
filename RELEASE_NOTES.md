### بالعربية
- **إصلاح جذري لتعليق وثقل البرنامج أثناء التصميم (أداء سلس 60fps 🚀)**:
  - نقل ضغط ومعالجة وتشفير الصور الخاصة بالمزامنة السحابية والتعاون المشترك بالكامل إلى **خيوط خلفية منفصلة (Dart Isolates)** بعيداً عن واجهة التصميم حتى لا يتجمد أو يعلق التطبيق أبداً أثناء التحريك أو الكتابة أو التكبير.
  - إضافة **ذاكرة تخزين ذكية لبصمات الصور** وإلغاء تحميل ملفات الصور من Firebase عند كل حفظ تلقائي، بحيث لا يُعاد فحص أو ضغط أو رفع أي صورة لم تتغير أبداً (0 مللي ثانية، 0 بيانات زائدة).
  - فصل الحفظ السحابي عن لحظات التصميم النشط: إيقاف الحفظ تماماً أثناء سحب أو تكبير أو تدوير العناصر، وجعل الحفظ المحلي سريعاً وسلساً بعد توقف الحركة (`1.5 ثانية`)، وتهدئة المزامنة السحابية لـ Firebase (`15 ثانية` هدوء أثناء التصميم + رفع فوري بالخلفية عند الخروج أو إغلاق التطبيق)، مع تسريع المزامنة التعاونية المباشرة وتجاهل الارتدادات المكررة.
  - تقليل ترميز ملفات المشروع للثلث (ترميز واحد بدلاً من 3 مرات عند كل حفظ) ومنع إعادة بناء شاشة المحرر غير الضرورية.

### English
- **Major Design Performance & Smoothness Fix (Butter-Smooth 60fps 🚀)**:
  - Offloaded ALL Firebase Cloud Sync, Collaboration, and Account Library image decode/resize/encode/base64 work to **background Dart Isolates (`compute()`)** so the canvas never freezes or drops frames.
  - Added a **smart file stat & asset fingerprint cache** and eliminated full `assetsCol.get()` downloads on every save — unchanged photos now take **0 ms** and **0 bytes** of network traffic.
  - Decoupled heavy saving & Firebase sync from active gestures: zero saves while dragging/scaling/rotating/sliding, calm 1.5s local autosave, 15s background cloud backup while designing (plus instant non-blocking sync on editor exit/background), throttled collaborative sync with self-echo filtering before JSON hydration, and single-pass JSON serialization.
