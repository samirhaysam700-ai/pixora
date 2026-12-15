### بالعربية
- **إصلاح نهائي لمشكلة الإطار حول الصور (التصاق كامل بدون فراغات في الزوايا!)**:
  - عالجت مشكلة تدوير الصورة الزائد داخل الإطار وظهور فراغات عند الزوايا: الآن يُرسم الإطار كطبقة علوية متطابقة 100% فوق أطراف الصورة (`foregroundDecoration`) بحيث تلتصق الصورة بالإطار من جميع الجوانب والزوايا بدقة تامة سواء كانت الزوايا حادة أو مدوّرة أو دائرية أو قوسية أو نجمية أو سداسية!
- **بطاقة طلب إذن عائمة للمساعد الذكي (`AI Copilot`) عند إغلاق أو تنزيل المحادثة**:
  - عندما يطلب المساعد الذكي موافقتك على أي إجراء حساس أثناء إغلاقك أو تنزيلك لنافذة المحادثة، تظهر لك بطاقة زجاجية عائمة مباشرة فوق التصميم لتضغط **«موافقة وتنفيذ»** أو **«رفض / تخطي»** أو **«المحادثة»** دون أن يتوقف التصميم أو يختفي الطلب.
- **زر مساعد `AI` شبه شفاف وأنيق فوق التصميم**:
  - تم جعل زر المساعد الذكي العائم في المحرر زجاجياً وشبه شفاف في الوضع العادي حتى لا يحجب التصميم خلفه، ويصبح أوضح تلقائياً أثناء العمل أو عند وجود طلب إذن.
- **تثبيت شات المساعد الذكي على آخر رسالة دائماً**:
  - عند الخروج والعودة لصفحة شات `AI` يفتح الشات فوراً عند آخر رسالة وآخر طلب في الأسفل بدلاً من الرجوع لبداية المحادثة.
- **تحديث جزئي ذكي فائق الصغر (`Smart Delta Patch ⚡`)**: ~1.3 ميجا فقط لمستخدمي `v2.45.x`!

### English
- **Fixed Image Frame Corner Gaps (100% Flush Photo Borders!)**:
  - Rendered image borders via exact foreground overlays (`foregroundDecoration` for rect/rounded/circle and contour-matched `_ImageMaskBorderPainter` for arch/star/hexagon) so photos sit 100% flush against the inner border edges at every corner radius and stroke width with zero gaps!
- **Floating AI Copilot Permission Banner When Minimized/Closed**:
  - Whenever AI Copilot requests destructive-action confirmation while the AI chat sheet is closed or minimized, a sleek frosted glass permission card automatically floats directly over the editor with **Approve**, **Skip**, and **Chat** actions so you never miss a prompt.
- **Semi-Transparent Frosted AI Copilot Button**:
  - Made the floating AI Copilot button subtly translucent (`68%` frosted glass) while idle so your design peeks cleanly behind it, automatically brightening when AI is running or waiting for approval.
- **AI Chat Always Opens at the Latest Message**:
  - Reopening the AI Copilot chat now anchors immediately to the bottom (latest request & response) instead of jumping back to the top of the conversation.
- Includes ~1.3 MB **Smart Delta Patch (`WDP1 ⚡`)** updates!
