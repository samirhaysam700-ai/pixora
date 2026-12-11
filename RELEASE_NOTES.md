### بالعربية
- **محرك كشف تلقائي احترافي لحدود ومقاسات الكروت والصور والمستندات (مثل CamScanner)**:
  - إعادة بناء كاملة لمحرك الكشف التلقائي (`DocumentCornerDetector`) ليقرأ حواف أي بطاقة أو كارت شخصي أو صورة مطبوعة أو ورقة A4 على أي خلفية (خشب، قماش، مكتب داكن أو فاتح، أو بوجود ظلال) عبر 4 خوارزميات متكاملة: فصل الخلفية المتكيّف، عزل الفاتح والداكن Otsu، الحواف المغلقة، واكتشاف الخطوط المستقيمة Hough مع التقاط دقيق للزوايا الدائرية للكروت
  - تصحيح تلقائي للأبعاد والنسب الحقيقية عند التسطيح (Perspective Aspect Recovery) حتى لو كانت الصورة مائلة بزاوية حادة
  - إضافة **4 أشرطة تحكم على منتصف الأضلاع** بجانب الزوايا الأربعة (8 نقاط تحكم مثل CamScanner) مع عرض حالة الكشف التلقائي ونسبة المقاس المكتشفة لحظيًا

### English
- **Pro CamScanner-Grade Auto-Detection for Cards, Documents & Printed Photos**:
  - Brand-new native multi-strategy `DocumentCornerDetector` (color Sobel gradients + border-adaptive flood segmentation + Otsu bright/dark + closed-edge regions + oriented 4-line Hough quad detector + sub-pixel edge-line snapping for rounded ID/business card corners)
  - Closed-form perspective aspect-ratio recovery during Homography flattening so tilted cards and documents restore to their true real-world proportions
  - Upgraded `PerspectiveCropScreen` with **8 CamScanner handles** (4 corners with 2.8× precision loupe + 4 edge midpoint slide bars) and live auto-detect & aspect proportion indicator
