# SH!VA — دليل التشغيل والتجربة

كل ما تحتاجه موجود في هذا المجلد. اتبع الخطوات بالترتيب.

## المتطلبات

- **Node.js 22**: نزّله من https://nodejs.org وثبّته، ثم تأكد بالأمر `node -v`.
- **حساب مجاني على https://supabase.com**

---

## 1. تثبيت الحزم

افتح الطرفية (Terminal أو PowerShell) داخل هذا المجلد `shiva` ثم نفّذ:

```bash
npm install
```

## 2. إنشاء مشروع Supabase

1. ادخل supabase.com واضغط **New project**.
2. اختر اسمًا وكلمة مرور لقاعدة البيانات واحفظها، واختر منطقة قريبة (Frankfurt مثلًا).
3. بعد إنشاء المشروع افتح **Project Settings ← API Keys** وانسخ:
   - **Project URL**
   - **Publishable key** (يبدأ بـ `sb_publishable_`)
   - **Secret key** (يبدأ بـ `sb_secret_`). هذا المفتاح سري: لا ترسله لأحد ولا ترفعه على GitHub.

## 3. ملف الإعدادات

انسخ الملف `.env.example` إلى ملف جديد اسمه `.env.local` في نفس المجلد، واملأه:

```env
NEXT_PUBLIC_SUPABASE_URL=https://xxxx.supabase.co
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
SUPABASE_SECRET_KEY=sb_secret_...
NEXT_PUBLIC_SITE_URL=http://localhost:3000
OWNER_EMAIL=your-email@example.com
```

> ملاحظة: إذا لم يظهر لك ملف `.env.example` فهو ملف مخفي. في Windows فعّل «إظهار العناصر المخفية»، وفي Mac اضغط `Cmd + Shift + .`

## 4. إنشاء قاعدة البيانات (خطوة واحدة)

1. في لوحة Supabase افتح **SQL Editor ← New query**.
2. افتح الملف `supabase/setup_all.sql` وانسخ **كل** محتواه والصقه.
3. اضغط **Run** مرة واحدة فقط، على مشروع جديد.

هذا ينشئ كل الجداول والصلاحيات واللغات الثلاث والصفحة الرئيسية.

## 5. إنشاء حساب المالك (أنت)

1. في لوحة Supabase افتح **Authentication ← Users ← Add user ← Create new user**.
2. اكتب نفس البريد الموجود في `OWNER_EMAIL` وكلمة مرور قوية، وفعّل **Auto Confirm User**.
3. في الطرفية نفّذ:

```bash
npm run bootstrap:owner
```

يجب أن تظهر رسالة `Owner role granted to ...`. هذا الأمر يعمل مرة واحدة فقط، ويرفض أي محاولة بعدها حمايةً للموقع.

## 6. تشغيل الموقع

```bash
npm run dev
```

ثم افتح في المتصفح:

| الرابط | الصفحة |
|---|---|
| http://localhost:3000 | يحوّلك تلقائيًا للغة الافتراضية |
| http://localhost:3000/ar | الموقع بالعربية |
| http://localhost:3000/en | بالإنجليزية |
| http://localhost:3000/ru | بالروسية |
| http://localhost:3000/admin | لوحة التحكم Admin OS، وتدخلها ببيانات الخطوة 5 |

لإيقاف الموقع اضغط `Ctrl + C` في الطرفية.

---

## ماذا تجرب

- **تبديل اللغة** من أعلى الصفحة، ولاحظ أن العربية تنعكس كاملة من اليمين لليسار.
- **الطرفية** في الصفحة الرئيسية: اكتب `help` ثم `whoami` ثم `tools`.
- **لوحة التحكم**: الأرقام والإشعارات وحالة التكاملات.
- **التعديل من قاعدة البيانات**: محررات لوحة التحكم قادمة في المرحلة 2، وحاليًا جرّب من **Table Editor** في Supabase:
  - جدول `site_settings` ← الصف `branding` ← غيّر `siteName` ثم حدّث الصفحة.
  - جدول `site_settings` ← الصف `theme` ← غيّر لون `primary`، مثلًا إلى `#FF3366`.
  - جدول `locales` ← اجعل `enabled = false` للروسية فتختفي من قائمة اللغات.

في وضع `npm run dev` تظهر التغييرات فورًا بعد تحديث الصفحة.

## حل المشاكل

| المشكلة | الحل |
|---|---|
| تظهر رسالة «الإعداد مطلوب» | راجع قيم `.env.local`، ثم أوقف `npm run dev` وأعد تشغيله |
| `bootstrap:owner` يقول إن المستخدم غير موجود | أنشئ المستخدم في الخطوة 5 أولًا بنفس البريد تمامًا |
| «This account does not have Admin OS access» | أمر `bootstrap:owner` لم ينجح، أعد تشغيله |
| خطأ `already exists` في SQL Editor | الملف شُغّل من قبل؛ استخدم مشروع Supabase جديدًا أو تجاهل الخطأ إن كان التشغيل الأول نجح |
| `node` غير معروف | أعد فتح الطرفية بعد تثبيت Node.js |

> أمر `npm run test:db` يحتاج PostgreSQL مثبتًا محليًا، وهو ليس ضروريًا للتجربة.

## ملفات مهمة

- `README.md`: نظرة تقنية على المشروع
- `docs/MILESTONES.md`: ما تم إنجازه وما هو قادم
- `docs/SECURITY.md`: نموذج الأمان والثغرات المعروفة المخطط لها
