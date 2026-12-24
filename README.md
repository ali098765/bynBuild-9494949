# فاحص روابط IPTV (Flutter + GitHub Actions)

تطبيق أندرويد بسيط باللغة العربية (RTL) لفحص روابط IPTV بصيغة Xtream / get.php من ملف نصي (`.txt` / `.m3u`) مع **الاحتفاظ بالروابط المكررة** كما هي إذا كانت شغالة.

## طريقة بناء ملف APK عبر GitHub Actions:
1. أنشئ مستودع (Repository) جديد على GitHub.
2. ارفع محتويات هذا المجلد كاملة إلى المستودع (بما في ذلك مجلد `.github/workflows/build.yml`).
3. ادخل إلى تبويب **Actions** في GitHub، وشغّل **Build Android APK** (أو يشتغل تلقائياً عند الرفع).
4. بعد انتهاء البناء، حمّل ملف `iptv-checker-apk` من قسم **Artifacts**.
