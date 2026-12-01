<div dir="rtl">

# GodotSwfPlayer

<div align="center">

<img src="/docs/assets/icon_color.svg" width="144" alt="GodotSwfPlayer" />

**إضافة لمحرك Godot لاستيراد الخطوط الزمنية لملفات SWF وتشغيلها**

[简体中文](/docs/README_zh.md) | [English](/README.md) | [日本語](/docs/README_ja.md) | [Español](/docs/README_es.md) | العربية

[![GitHub Stars](https://img.shields.io/github/stars/Yanxiyimengya/godot-swf-player?style=flat&logo=github&label=Stars)](https://github.com/Yanxiyimengya/godot-swf-player/stargazers)
[![Bilibili](https://img.shields.io/badge/Bilibili-烟汐忆梦_YM-FF8800.svg?style=flat-square)](https://space.bilibili.com/481430814)

</div>

يستورد GodotSwfPlayer ملفات `.swf` على هيئة موارد من نوع `SwfFilm`. أضف عقدة `SwfSprite2D` إلى المشهد لتشغيل الحركة المستوردة، بما في ذلك مقاطع الأفلام المتداخلة. يحفظ المستورد الخطوط الزمنية في مورد `AnimationLibrary` في Godot، وتأخذ العقدة عينات من المسارات أثناء التشغيل.

## البدء السريع

1. انسخ [`addons/swf_player`](/addons/swf_player/) إلى مجلد `addons/` في مشروعك وفعّل **swf_player** من **المشروع ← إعدادات المشروع ← الإضافات**.
2. أضف عقدة `SwfSprite2D`. عيّن ملف SWF مستوردًا في الخاصية **SWF Film**، أو اسحب الملف من لوحة نظام الملفات إلى العقدة في شجرة المشهد.
3. فعّل **Playing** في لوحة الخصائص لمعاينة الحركة. فعّل **Interpolate Frames** لتنعيم الانتقالات، أو **Play Once** لإيقاف التشغيل عند الإطار الأخير.

## المثال

افتح هذا المستودع كمشروع في Godot، ثم افتح [`example.tscn`](/example.tscn) واضغط **F6** لتشغيل المشهد. يعرض الشريط السفلي الموارد المستوردة من [`swf/`](/swf/). اختر ملفًا لتشغيله من الإطار الأول. تتكيف المعاينة مع حجم النافذة وتتيح إيقاف التشغيل مؤقتًا وإعادته من البداية.

![معاينة تشغيل rocket_landing.swf في مشهد Godot التجريبي](/docs/assets/rocket_landing.gif)

## واجهة برمجة التشغيل

| المهمة | API |
| --- | --- |
| التحكم في التشغيل | `play()`, `pause()`, `stop()`, `restart()` |
| الانتقال إلى وقت أو إطار محدد | `seek(seconds)` أو `current_frame` (يبدأ من 1) |
| تشغيل رمز مُصدَّر | `set_symbol(symbol_name)` |
| استعراض الخطوط الزمنية والمسارات | `get_animation_library()`, `get_track_depths()`, `get_track(depth)` |
| قراءة نقطة ارتكاز كائن موضوع في المشهد | `get_track_object_position(depth, use_global_position)` |

يتحدد كل مسار بعمقه في قائمة العرض في SWF. مرّر `true` للحصول على الإحداثيات العامة في Godot. إذا لم يكن هناك كائن عند ذلك العمق في الإطار الحالي، تُرجع الدالة `null`. للمقاطع المتداخلة، مرّر أعماق المقاطع الحاوية عبر الوسيط الاختياري `parent_depth_path`. راجع [`SwfSprite2D.gd`](/addons/swf_player/swf_renderer/SwfSprite2D.gd) للاطّلاع على الواجهة الكاملة.

## دعم الصيغ

- **الملفات والخطوط الزمنية** — صيغ FWS وCWS وZWS ومقاطع الأفلام المتداخلة والاستيفاء الاختياري بين الإطارات.
- **الرسومات** — الصور النقطية والمسارات المتجهية ومنحنيات بيزيه والحدود والتدرجات والأشكال المتحوّلة والأقنعة حسب العمق والنص الثابت بمحارف مضمّنة.
- **الصوت** — صيغ PCM وADPCM وMP3 لأصوات الأحداث والصوت المتدفق.
- **أوضاع المزج** — Normal وLayer وMultiply وScreen وLighten وDarken وDifference وAdd وSubtract وInvert وAlpha وErase وOverlay وHardLight.
- **المرشحات** — الظل الساقط والتمويه والتوهج والحواف المشطوفة والتوهج المتدرج والالتفاف ومصفوفة الألوان والحواف المشطوفة المتدرجة.

> [!IMPORTANT]
> تستخدم صيغة ZWS ضغط LZMA. لا يحتوي Godot على وحدة مدمجة لفك ضغط LZMA، لذا تفك الإضافة الضغط باستخدام GDScript. قد يستغرق فك الضغط وقتًا أطول بكثير مقارنةً بصيغة CWS، فضع ذلك في الحسبان عند اختيار الصيغة.

## التبرعات

إذا كنت ترغب في دعم تطوير المشروع، تفضّل بزيارة [صفحة التبرعات](https://github.com/Yanxiyimengya/Donate).

</div>
