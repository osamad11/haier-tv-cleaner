# Haier TV Cleaner — تنظيف وتسريع شاشات هاير

سكربت واحد للماك يسرّع شاشات **هاير (Google TV / Android TV)**: يركّب واجهة [tvOS Launcher](https://github.com/techgenius1/tvOS-Launcher)، ويعطّل ويحذف تطبيقات هاير والإعلانات الثقيلة، ويسرّع الشاشة. وتقدر ترجّع كل شيء بأمر واحد.

> ⚠️ مجرّب على **Haier Android TV FF Pro (Android 14)** فقط. شغّل `status` أول، واستخدمه على مسؤوليتك.

## وش يسوي
- يركّب **tvOS Launcher** ويخليها الواجهة الأساسية.
- يعطّل خدمات جوجل الثقيلة: الواجهة الأصلية، الاقتراحات، Ambient، Feedback، Play Games.
- يحذف تطبيقات هاير والإعلانات: الواجهة الأصلية، Game Bar، Housekeeper، Smart Home، Magic Board، Evo، Anoki ACR، القنوات الإعلانية، وضع العرض.
- يقلل الحركات، ويمسح الكاش، ويحسّن التطبيقات.
- **ما يلمس** ملفات الصورة والمداخل والقنوات والكاست والبحث الصوتي (MediaTek / CVTE / Google core).

## المتطلبات
1. في الشاشة: الإعدادات ← النظام ← حول ← اضغط **Build** سبع مرات، ثم فعّل **تصحيح الأخطاء (USB/Network debugging)** من خيارات المطوّر.
2. ماك على نفس شبكة الواي فاي حق الشاشة.

## الاستخدام
حمّل `haier-tv.command` واضغط عليه مرتين (إذا ما فتح: زر يمين ← فتح). وافق على رسالة **السماح بالتصحيح** على الشاشة.

```bash
bash haier-tv.command                 # تشغيل كامل
bash haier-tv.command status          # فحص الحالة بدون تغيير
bash haier-tv.command restore         # إرجاع الشاشة مثل ما كانت
bash haier-tv.command 192.168.1.50    # تحديد عنوان الشاشة يدوياً
```

السكربت يحمّل أداة ADB من جوجل تلقائياً، ويحفظ سجل كل تشغيل وكل تغيير في مجلد `haier-tv` جنبه، وتقدر تشغّله أكثر من مرة بأمان.

---

## English
A single macOS script that speeds up **Haier Google TV / Android TV** sets: installs [tvOS Launcher](https://github.com/techgenius1/tvOS-Launcher) as the home screen, disables/removes Haier bloat and ad/tracking apps (per-user, reversible), reduces animations, trims caches and optimizes apps. Tested only on **Haier Android TV FF Pro (Android 14)** — run `status` first; use at your own risk.

**Requirements:** enable Developer options → USB/Network debugging on the TV; Mac on the same Wi-Fi.
**Usage:** double-click `haier-tv.command`, accept the debugging prompt on the TV. Modes: `status`, `restore`, or pass the TV IP. Every change is logged in `haier-tv/state.txt`, and `restore` reverts it.

## License
MIT. tvOS Launcher is a separate project by its own authors and is downloaded from its official releases, not bundled here.
