# Archived handovers — November 2026

## Handover — تطوير مدار ضمن الحد الأسبوعي — 2026-11-26 — Codex

### Works now

- يعود شرح المصحف إلى عنوان الآية عند التنقّل. يبقى صندوق الأسبوع متاحًا عند تعذّر فتح الكتابة ويتيح المحاولة مجددًا.
- تُقرأ دفعة تصدير المذكرات في الخلفية. تُحسب ملاحظة الرسائل المختومة مع اللقطة وتُزال النسخة المؤقتة عندما يتبدّل المخزن أثناء التجهيز.
- يتوقف عدّ وقت PDF عند ظهور البحث أو التحويل. يعكس بحث «خصّص» ظهور بطاقتي السنة والأيام القادمة في البهو.
- يشمل البناء ٧٦ جولة الاستخدام الفعلي السابقة التي انتظرت إعادة التحقق من النسخ والعادات.

### Verified

- بناء iOS للاختبار. ١٦٥ اختبار حزم، و٢٤ اختبار تكامل مميزًا، و١١ مسار واجهة مميزًا. شملت الحالات النسخ المشفّر والمطابقة ومفتاح المخزن، استعادة العادة وإعادة فتح قصتها، تصدير المذكرات ومعاينتها وإلغاء ناتج قديم، تفسير المصحف، إعدادات البهو، وقارئَي PDF النصي والمصوّر.
- تشغيل فعلي على iPhone 15 Pro Max وiPad Pro 13 بمخازن اصطناعية وiOS 27.0. مرّ فحص RU1 و`git diff --check`. حزم النتائج والسجلات في `Madar/Artifacts/owner-20261126-weekly/`.
- أُرشف البناء ٧٦، وفُحص توقيعه ومكوّناته، وقبلته Apple للمعالجة على TestFlight الداخلي.

### Differences left

- اختبار الحزمة يثبت عدم احتساب وقت القارئ المغطّى. تحقق الواجهة غطّى ورقة البحث والعودة للصفحة وحفظ موضعها. قياس الثواني في مسار التحويل الفعلي على الجهاز يبقى مفتوحًا.

### Not verified

- انتهاء معالجة Apple وتثبيت البناء على جهاز المالك. اختبار استقبال الرسائل المصرفية تحت القفل وبعد إعادة تشغيل الآيفون، والأداء على سجل فعلي كبير.

### Next

- تجربة البناء ٧٦ على جهاز المالك، بما فيها أتمتة الرسائل وفتح ملفات PDF. تُستأنف مراجعة الغرف من البند ٣٣.

### Model/effort

- Codex وثلاثة مساعدين. النموذج والجهد التفصيليان غير متاحين.

### Usage

- البداية ٩٨٪ لخمس ساعات و١٣٪ للأسبوع. عند الأرشفة ٣٩٪ و٤٪. بعد الرفع ٢٩٪ و٢٪ على الترتيب.

## Handover — RV-01 مراجعة وإصلاحات — 2026-11-07 — Codex
- **Works now:** حفظ موضع القراءة يسبق إنهاء الكتاب؛ إلغاء معاينة PDF يوقف عملها؛ سلسلة عادة الورد من القرآن؛ حساب نسب المال ٠–١٠٠٪ يتحمل مبالغ كبيرة ضمن Int.
- **Verified:** `swift test` على MadarCore وMadarMoney وMadarData وMadarCommands وMadarPrayer وMadarQuran نجحت قبل الإصلاحات؛ بعدها HabitWird 1/1، PDFBookImport 8/8، BasisAndClose وCycleEngine 27/27. `xcodebuild test` على Madar 15 Pro Max، iOS 27.0: `testPDFLastPageAsksFinishedAndMovesTheBook` 1/1، النتيجة `codex-review-mihbara-r3-20261107.xcresult`.
- **Differences left:** لا تغييرات تصميم متعمدة ولا مقارنة مرئية جديدة.
- **Not verified:** iPhone المالك وTestFlight بالتغييرات الجديدة؛ إلغاء PDF أثناء النسخ نفسه لم يُختبر زمنيًا؛ لم يُفحص كل المشروع أو كل حدود المبالغ.
- **Next:** تحقق من حساب تنبيه حد الفئة عند المبالغ القصوى، ومن دلالة الحفظ الجزئي عبر وجهين في AppQuranService.swift؛ استكمل المراجعة والاختبارات على الجهاز.
- **Model/effort:** Codex؛ النموذج والجهد غير مكشوفين؛ مساعدون للبحث ومراجعة المال.
- **Usage:** غير مكشوف.

## Handover — PERF-02 بداية التطبيق وTestFlight — 2026-11-07 — Codex
- **Works now:** نشر الودجات يشارك قراءة العادات خلال النشر الواحد ويحتفظ بفشل القراءة؛ رقم البناء 11.
- **Verified:** `xcodebuild test` أربع حالات الودجات والخصوصية 4/4، `codex-startup-focused-20261107.xcresult`، على Madar 15 Pro Max/iOS 27.0؛ `git diff --check`.
- **Differences left:** لا تغيير مرئي مقصود.
- **Not verified:** تعليق البداية على iPhone المالك، أو أن التعديل وحده أزاله؛ الاتصال بالجهاز تجاوز المهلة. اختبار البهو القديم فشل متوقعًا تبويبًا باسم «البهو»؛ المجموعة الواسعة أُوقفت عند حالة طويلة.
- **Next:** أرشفة ورفع 0.1.0 (11) ثم تجربة المالك للبداية؛ إن استمر التعليق فقِس فتح المخزن ولقطات الودجات ومهام البهو على الجهاز.
- **Model/effort:** Codex؛ النموذج والجهد غير مكشوفين؛ مساعدون للبحث.
- **Usage:** ٨٥٪ من نافذة الخمس ساعات عند آخر فحص.


## Handover — تبسيط وآيباد وترتيب القواعد — 2026-11-09 — Claude
- **Works now:** جولة التبسيط (٨–٩ نوفمبر): نصوص الإعدادات تصف الخيار المختار، البهو يسمّي الأشياء الحقيقية، المال (الفائض الأحمر، الاحتياطي ١٢ عمودًا شهريًا، حدود الصرف «من X»، علامتا «٬/٫»). الآيباد له تخطيطه (شريط جانبي، البهو ٨ أعمدة، الغرف عمودان في الأفقي، المصحف وجهان، صفحات كاملة). كل زر ممتلئ يُضغط على كامل مساحته (218 زرًا). آخر رفع 0.1.0 (21) من `dcaf8563`. بعده: تسريع قراءة الصلاة وتراجع العادات (غير مرفوع).
- **Verified:** `MadarPrayer` 38/38؛ `MadarCommands` (Habit|Replay) 42/43؛ `ButtonEdgeTapUITests` يفشل على الكود القديم وينجح الآن؛ اختبارات التبسيط في صفوف 8–14 من اللوحة. القواعد: `cmp CLAUDE.md AGENTS.md` و`git diff --check`.
- **Differences left:** تصاميم المال والبهو والآيباد built — لم يرها المالك.
- **Not verified:** معالجة Apple للبناءات 16–21 وتثبيتها على iPhone المالك؛ آيباد حقيقي؛ قارئ المحبرة في الأفقي. فشل واجهة قائم: `PrayerFirstDayUITests/testPolarDayLetsMeRecordAPrayerManually` عند `reveal(streaks)` (بطاقة السلاسل ظاهرة لكن `isHittable` خاطئة والنقر لا يفتحها، ٤ محاولات بلا التزام).
- **Dead code (صف 16–17):** حُذف ١٩٢٢ سطرًا غير مستعمل والتطبيق يُبنى؛ الاختبارات الأربع الفاشلة كانت قديمة وصُحّحت (لا تغيير في المنتج)، وكل حزم الاختبار ناجحة: Core 184، Data 115، Commands 272، Prayer 38، Money 208.
- **Next:** حالة واجهة صلاة/عادات واحدة لتغيير التسريع؛ فشل السلاسل القطبي؛ ثم تدفقات الاستعمال (عدد النقرات في التسجيل والحقول الزائدة). البناء التالي لـTestFlight يضم التسريع وحذف الكود الميت.
- **Model/effort:** Claude Opus 5.5؛ الجهد غير مكشوف؛ مستشار واحد، بلا مساعدين.
- **Usage:** ٩ نوفمبر: الخمس ساعات ١٤٪ مستخدمة؛ الأسبوعي ٩٥٪ مستخدم (يبقى ٥٪، التوقف عند ٢٪).

## Handover — متابعة كلود وصحة القراءة الكسولة — 2026-11-09 — Codex
- **Works now:** فشل قراءة جداول الصلاة لا يُعرض كسجل فارغ ولا يُحفظ في الذاكرة؛ الخطأ يصل إلى المستدعي، وإعادة المحاولة تنجح. حساب المكان والمواقيت وحده يبقى بلا قراءة سجل. لا تغيير مخطط أو قواعد أو بيانات مالك. صُحّحت بيانات ومسارات اختبارات الترحيب القطبي والسنة والعادات؛ توحيد عقد «صافي رصيدك» وفحص العقود مع قرارات ٦–٩ نوفمبر. حذف العوائق القديمة من الطابور اعتمادًا على أدلة كلود الأحدث. رُفع 0.1.0 (22) داخليًا من `9044e1fc` مع زيادة رقم البناء مرة واحدة؛ يضم تسريع كلود وحذف الكود الميت وإصلاح القراءة وتحسين الألوان.
- **Verified:** حزمة الصلاة 42/42، أوامر Prayer|Replay 26/26؛ اختبارات حقن فشل القراءة تفشل على السلوك السابق ثم تنجح بعد الإصلاح. `OWNER-continue-flows-20261109-r4.xcresult`: واجهة السنة والعادات 2/2؛ التكامل فيه 1 نجاح/1 فشل لتوقع «الفجر» القديم. `OWNER-prayer-final-20261109-r5.xcresult`: 4/4 (قراءة الخلفية، فجر غدًا، روابط الإشعارات، تسجيل قطبي وتعديل الأمس). البناء الأصلي للاختبارات نجح على Xcode 27.2 ومحاكي iPhone المحدد/iOS 27.0. العقود 87/87، نسخ القواعد متطابقة، `git diff --check` سليم. مراجعتان مركزتان للقراءة فقط (المستودع وتحسين الألوان): لا ملاحظات قابلة للإجراء. دفعة الألوان `OWNER-colour-clarity-20261109-r1.xcresult` 2/2، وفحص المصادر الساكن صار STATIC PASS: 464 مصدرًا، 4 كتالوجات، 38 زوجًا محسوبًا؛ لا تخفيف للفاحص. إعادة التكامل بعزل صريح للمضيف `TEST_RUNNER_MADAR_UI_STORE_ID=OWNER-integration-host-20261109` نجحت 3/3 في `OWNER-isolated-integration-final-20261109.xcresult`؛ تأكد إنشاء مجلد UITestStores المسمّى. Release archive والتوقيع والتصدير والرفع نجحت في `OWNER-TestFlight-22/`؛ التطبيق والودجت 22/iOS 27/هاتف وآيباد، ولا صلاحيات iCloud؛ Apple أكدت بدء المعالجة.
- **Differences left:** تحسينان مرئيان مقصودان، built — awaiting owner: شاشة الفتح فاتحة/داكنة بألوان البهو، وتقدّم صورة الكتاب فوق سطح مكتب معتم معتمد التباين. الدليل `OWNER-colour-clarity-20261109-r1-shots/OWNER-launch-{light,dark}-L.png` و`FB36-book-card-L.png`؛ فُحصت الصور. لا canonical أصلي لهاتين الحالتين ولا ادعاء مطابقة. صور اختبارات المنطق السابقة اختيارية بـ`MADAR_SHOT_DIR`.
- **Not verified:** فشل الألوان التسعة في `OWNER-shipping-source-gate-20261109.log` تاريخي وصُحّح في صف 19؛ `OWNER-shipping-source-gate-final-20261109.log` ينجح ساكنًا، لكنه ما زال يطلب تتبّعًا يدويًا لـ6051 سطرًا، فلا ادعاء باكتمال المراجعة العامة أو قبول M0. r1–r3 تحوي إخفاقات قديمة محفوظة. r2 توقف اختبار العادات قبل التدفق بسبب امتداد الودجت داخل مسار محاكي `System/Dead`؛ المكدس ExtensionFoundation بلا إطار مصدر مدار، ونجح التدفق بعد تشغيل المحاكي مجددًا. لا تحقق من جهاز المالك أو أدائه، آيباد حقيقي، أو اكتمال معالجة Apple للبناء 22. محاولة المتصفح للقراءة توقفت عندما عاد المالك لاستخدامه؛ البحث المحدد في البريد المتصل لم يجد إشعار Apple مطابقًا، فلا ادعاء باكتمال المعالجة.
- **Next:** بعد اكتمال المعالجة: قبول المالك على iPhone/iPad للبناء 22. المتابعة من طلب التبسيط الحالي بتدفق محدد ذي تحسّن ملموس؛ لا تكرار لمراجعة عامة أو اختبارات نجحت بلا سبب جديد. التتبّع اليدوي للمصادر وقياس الأداء على الجهاز ما زالا منفصلين، وFX العام ينتظر قرار قاعدة/بيانات. لا حاجة لإعادة رفع الكود نفسه؛ النشر العام منفصل.
- **Model/effort:** Codex؛ النموذج والجهد غير مكشوفين؛ مساعدان للقراءة فقط بإعدادات موروثة غير مكشوفة. كل التعديلات والبناء والمحاكي والالتزام من الوكيل الرئيسي.
- **Usage:** المتبقي عند إقفال الدفعة: الخمس ساعات 32%، الأسبوعي 24%. حد هذه الجلسة 20% متبقية؛ لم تُستخدم أرصدة إعادة ضبط.

## Handover — المذكرات: المراجعة النقدية كاملة والأفكار المختارة (الدفعات A–C) — 2026-11-12 — Claude (Sonnet ينفّذ، Opus يراجع)

- **Works now:** الملاحظات الـ٢٤ من المراجعة النقدية مصلحة (الدفعة A). الرئيسية تعرض اليوم أولًا مع شريط السنين، وفيها مكان كتابة واحد يكبر بنص منسّق حقيقي (عريض ومائل وعنوان، ويُخزَّن Markdown)، والرجوع بالسحب يعمل (الدفعة B). اليوم مقسوم بالصلوات مع أوقاتها، وفي التقويم صور مصغّرة، وفيه وضع القراءة «اقرأ»، و«محاسبة اليوم» عند الطلب فقط، وبنك أسئلة عربي بلا ترجمة، وتفريغ حي من ملف المسجّل نفسه (الدفعة C، ومعها إصلاح المخزن المؤقت f5ea64b3). التاريخ لم يعد يتكرر تحت عنوان الرئيسية. لا وسوم ولا قفل ولا قلم ولا Siri، بقرار المالك.
- **Verified** (Madar 15 Pro Max، iOS 27.0): تشغيل المذكرات الكامل، ١٧ صنف واجهة و١٣ صنف تكامل: ١٠٦ نجح، ٤ متخطاة، ٠ فشل (`Madar/Artifacts/CLAUDE-diary-final.xcresult`). بعد تعديل الرئيسية: DiaryHomeTodayUITests وDateLabelsUITests وDiaryCustomizeUITests ١٠/١٠ (`Madar/Artifacts/CLAUDE-diary-home-date.log`). MadarCore: DiaryPrayerPeriodsTests ٦، DiaryQuestionBankTests ٤، DiaryRichTextTests ٩/٩، DiaryVoiceRecoveryTests ٢/٢. فحص بصري على عيّنة `periods`: بطاقة اليوم وعناوين فترات الصلاة مع أوقاتها.
- **Differences left:** الكتاب السنوي والتصدير يقرآن على الخيط الرئيسي (اختيار مقصود). `notes.homeShape` باقٍ في المخطط ويُتجاهَل.
- **Not verified:** الكتابة بالكيبورد العربي، والميكروفون الحقيقي والتفريغ الحي على جهاز، وتخطيطات الآيباد للدفعات الجديدة، ومسار اختيار الأسئلة بالنموذج المحلي، ووضع القراءة بأحجام AX، ورابط «محاسبة اليوم» بعد العشاء في وقته الحقيقي، وقبول المالك على جهازه.
- **Delivery:** نسخة 0.1.0 (41): الأرشيف نجح (ARCHIVE SUCCEEDED، CFBundleVersion 41)، والرفع إلى TestFlight الداخلي نجح («Upload succeeded» الساعة 13:55:37)، والسجلات في `Madar/Artifacts/OWNER-TestFlight-41/`. لم ننتظر معالجة Apple بقرار المالك، ولم يُقبل بعد على جهاز المالك. قاعدة جديدة في البروتوكول: نسخة واحدة في آخر كل طلب، ثم دفع `main` إلى GitHub.
- **Next:** يجرّب المالك المذكرات على الآيفون ويعطي ملاحظاته. لقطات الآيباد لصفحة اليوم والرئيسية. تذكير المالك بتغيير «المشاريع» بعد FB-27.
- **Model/effort:** التنفيذ Sonnet 5.5 بجهد medium، والمراجعة والتحقق النهائي Opus 5.5 والجهد غير معروض.
- **Usage** (قبل الأرشفة): حد الخمس ساعات ٦٠٪ مستخدم (يبقى ٤٠٪)، والأسبوعي ٦٤٪ مستخدم (يبقى ٣٦٪).

## Handover — العادات بدل الصلاة — 2026-11-17 — Claude

### Works now
- «العادات» is the first tab on iPhone and Mac, in place of the prayer tab; `madar://salah` and `madar://prayer` open habits. Prayer screens, widgets, controls, Live Activity, Siri shortcuts, the watch prayer card, the night-review prayer line, legacy prayer import and prayer-only settings have no entry point. The prayer-time engine stays («المواقيت» in Settings) for prayer-anchored habit times. `PrayerNotificationCoordinator.prayerLoggingRemoved = true` switches off prayer requests and ends any countdown activity.
- Every launch tombstones all live `PrayerLog` and `QadaItem` rows with a deletion barrier (`PrayerHistoryMaintenance.removeAllPrayerRecords`), on the owner's explicit order «امسح كل شي خلاص معاد ابيه».
- `HabitJamaahConversion` turns a Jama'a-linked habit into the user's own daily habit «صليت كل الصلوات بجماعة» (push, Isha +60…+240 min, new rule from today; older rules kept). The habits room offers it as a ready preset; the editor no longer offers the Jama'a source.
- Quran wird: with «بعد الفجر», a second request `quran.<day>.again` comes after Isha while the wird is still not done.
- Streak capsule «ب» (`HabitFlame`): room colour and a lit flame when done, grey when waiting, red tint, unlit flame and hourglass when missed once. One final alert `habits.<day>.final.<id>` 90 min after Isha on the second day. Room-coloured tags and orbit beads (`habitRoomColour`). `HabitType` sets the habits room in Thmanyah Serif Text and Serif Display Black.
- Ideas: 1 (per-habit notification category with the goal, half the goal and «كمية ثانية» text input), 5 (Friday lobby note), 6 (30/100/365 milestone line), 19 (one-at-a-time note in the new-habit editor), 20 (ending a habit shows its summary first).

### Verified
- iOS Simulator build and test build succeeded (iOS 27.0, `Madar 15 Pro Max`).
- `swift test`: PrayerHistoryMaintenanceTests 2/2; HabitJamaahConversionTests and HabitWirdTests 2/2.
- MadarTests (integration) full run: 296 executed, 15 assertion failures in 6 tests, all from prayer removal. After the fixes the affected suites ran 41 tests, 0 failures, 4 skipped on purpose (`XCTSkip`: AppInboxLifecycle ×2 and CaptureIntent ×2 assert prayer facts and need rewriting on a habit command). Quran/notifications 19/19.
- Build 0.1.0 (53): ARCHIVE SUCCEEDED, EXPORT SUCCEEDED, «Upload succeeded» at 17:31 Riyadh, 17 Nov (`Madar/Artifacts/OWNER-TestFlight-53/upload.log`). Apple processing not awaited. The first export failed («method» had no options) because the Codex watch app was archived as a second top-level app; `MadarWatchApp` now has `SKIP_INSTALL: YES`, so it ships only inside Madar.app.

### Differences left
- No screenshots captured of the new habits look (capsule, tags, fonts). The period cards keep their old layout with the new fonts.
- Prayer views, intents and widget structs are still compiled but unreachable. `PrayerFirstDayUITests`, `PrayerCountdownUITests` and the other prayer UI tests were not run and will fail; remove or rewrite them.

### Not verified
- UI tests were not run (HabitsUITests was updated for the new end-habit confirmation). Owner-device acceptance and notification delivery on a real device are not verified.

### Next
- Remaining approved ideas: 2 (weekly behaviour suggestion, applied only on approval), 4 (one notification for habits done back to back), 8 (a goal that grows gradually), 9 (a reminder that learns the usual logging time), 10 (a habit you quit, counted as days since), 12 (an earned rest day every 30 days), 14 (Health sleep and workouts), 16 (Ramadan mode), 17 (Monday/Thursday fasting asked the night before: weekly weekdays [2,5] with a Fajr-anchored window starting about −480 min). 8, 12 and 16 touch the habit rule or engine, so they need engine tests from the spec.
- Rewrite the 4 skipped tests on a habit command, and delete or rewrite the prayer UI tests.

### Follow-up the same day (build 54) — Sonnet built, Claude reviewed
- Built by Sonnet on the owner's order, reviewed and re-verified by Claude:
  - Period cards redesigned (ring, title, «x من y»).
  - 17: a «صيام الإثنين والخميس» preset, asked the night before. Claude made the night-before ask a plain question with no log button (`habits.<day>.eve.<id>`), so it can no longer log Sunday.
  - 4: reminders within 15 minutes arrive as one notification.
  - 9: a push habit with no window is reminded at the median of its last 14 logged times (needs 3 logs).
  - 2: a Saturday lobby suggestion for a daily habit met fewer than 3 of 7 days. It opens the habit and changes nothing.
  - 14: sleep and workout units from Health (HealthKit queries compile only, not verified on a device).
  - 12: one earned rest day per 30 met days.
  - 16: Ramadan presets (qiyam after Isha, wird before Suhoor), shown in Ramadan only.
  - Prayer UI tests deleted.
  - HabitsUITests repaired. Claude made `testAtRiskFixedHabitsStayHiddenBeforeTheirDates` match only `habit-row-` rows; it had matched the orbit beads.
- Not built:
  - 10 (a habit you quit). Needs a new `HabitMeasure.abstain` and many surfaces; no schema change.
  - 8 as a user feature. The engine already handles dated rule versions; `habit.save` must write future-dated steps.
  - 16 for existing habits shifting their times. Needs a per-policy Ramadan window field.
- Verified by Claude:
  - MadarCore 251/251 and MadarCommands 325/325.
  - App integration slice 28 executed, then RoomNotificationsIntegrationTests 18/18 after the eve fix.
  - MadarUITests/HabitsUITests 25/25 (`Artifacts/review-1794929621.xcresult`).
  - Screenshots `Madar/Artifacts/verify/habits-showcase.png` and `habits-atRisk.png`.
- Untracked `.codex/` and `.agents/skills/verify/` appeared from an outside copy of the verify setup (not from this session) and were left uncommitted.

### Second follow-up (build 55): «كملها كلها»
- Built by Sonnet and reviewed by Claude. No schema change.
- Idea 10, a habit you quit (`HabitMeasure.abstain`):
  - The streak is clean days since the last slip. Only an explicit «زلّة» with confirmation logs.
  - Excluded from reminders, the lobby, widgets, intents and the orbit.
- Idea 8, a goal that grows («يكبر تدريجيًا»): `HabitSchedule.plan` writes future-dated policy steps in the same `habit.save`.
- Ramadan times for any windowed habit: policies dated 1 Ramadan and 1 Shawwal, from the Hijri calendar.
- Review fix by Claude: a later save had tombstoned all future steps, even on a rename. Now an edit that leaves the rule unchanged re-sends the planned steps; only a change to the goal or time replaces them, and the editor copy says so.
- Data safety: future steps are tombstoned with `deletedAt` and `deletionBarrierAt`, restored rows get `restoredAt`, and undo goes through the inverse change list.
- Verified by Claude:
  - MadarCore 258/258 and MadarCommands 330/330.
  - App integration 53/53 and HabitsUITests 26/26 (`Artifacts/review3-1794932729.xcresult`).
  - `verify-smoke.sh` passed on its first real run.
  - The editor's Ramadan controls were checked on the simulator.
  - Not visually checked: the quit-habit hero and the next-step line.

### Third follow-up (build 56): «Yes, match it» — the room now follows the approved canvas
- The owner asked if the room matched the approved design (`Habits.dc.html`, artifact 4Gvv3Bz9ckqtkonPq6q7bZ). It did not, and Claude said so. This build fixes it. Sonnet built it and Claude reviewed it.
- Room order, top to bottom:
  - the period cards
  - the daily habits
  - the longer-period habits
  - archived habits
  - the selected habit's story card (`habit-story`; selecting a habit scrolls to it)
  - the orbit, in room colours
  - the analysis cards from the new pure `HabitRoomInsights` (MadarCore, 13 tests): trend, weekday pattern, best and worst month
  - «عادة صغيرة جديدة»
  - the room tags
  - the hadith footer
- Removed: the extra «سجّل الماء» card and the segmented switch. Neither is in the canvas.
- A new `history` fixture backs the analysis cards in tests. `HabitRepository` now records `loggedAt`.
- Lobby UI tests brought up to date with removed features (no XCTSkip):
  - Deleted `testLobbyLeadsWithNextPrayerBeforeAdhanAndIsQuietInsideTheWindow` and `testNextFajrAfterIsha`. They tested the lobby's next-prayer block and suggestion, which ended with the prayer room on 17 Nov. Sanctity itself stays covered by the engine tests.
  - The arrange, greeting and tab-bar tests now use the habits block and the remaining room tabs.
  - The diary test now saves with «تمّ». There has been no cancel for new words since 14 Nov (T10).
- Not visually checked: the quit-habit hero, dark mode, Hijri-first, iPad.
- Build 0.1.0 (56): archive succeeded, upload succeeded on 17 Nov 2026 (`Madar/Artifacts/OWNER-TestFlight-56/upload.log`). Apple processing was not awaited.

### Model/effort
- claude-opus-5-5, effort not exposed. Helper: Sonnet (owner's order) for all three follow-ups.

### Usage
- Five-hour window 63% used at commit time (37% left); weekly 10% used.


## Handover — حركات وإيموشنز من منشور مكتبات الواجهات — 2026-11-22 — Claude

### Works now

- Owner sent an X post (15 web UI repos and a video) with «مليان ايموشنز وتحريكات… خذ منها», then approved all three mockups («تم اعتمدها كلها»). Native SwiftUI, each motion runs once on an event; Reduce Motion gives the end state. Queue row 32 lists all ten pieces.
- Habit ring (`HabitRingGlyph`, `HabitMiniRing`): fills smoothly; on completion one light circles the ring, a small bloom and a success tap (`App/MadarMotion.swift`).
- Lobby: tiles press and spring back, enter one after another on the first lobby view of a launch, habit counts roll, the lead «الآن» card gets one pass of light when a new step leads and the steps slide into order. Habits room month bars grow from the right.
- Undo: one pill everywhere (`AppSession.undoToast()`): sized to its words, a hairline drains over its seconds, the removal before it peeks behind dimmed. In the Quran session log and the Mihbara notebook the deleted item stays in place struck through with «تراجع», then folds away.
- «ابحث في مدار» (`App/MadarSearchView.swift`): magnifier beside «رتّب» (pull-down stays the refresh). Finds habits, surahs, books, diary lines and money movements (names only, no amounts), opens each in its room. Read-only.
- Lobby money tile: figures roll, the period line draws from the right, today's spend bar grows in. Home-screen widgets unchanged (`MoneyWidgetContent.animated` defaults to false).

### Verified

- iPhone build and Mac build passed. RU1 separator check passed. `git diff --check` clean.
- UI, ad-hoc signed, Madar 15 Pro Max iOS 27.0, synthetic stores: `CLAUDE-motion-20261122-r2.xcresult` BahwLobbyUITests 13/13 + HabitsUITests 26/26; `-r4.xcresult` BahwLobbyUITests 14/14 (new `testLobbySearchFindsAHabitAndOpensIt`), QuranHistoryUITests 3/3 (in-row undo), BahwCustomize 7/8, DiaryCustomize 1/2, QuranPlan 3/4, MoneyExpense 6/7, Mihbara undo slice 4/8 run (3 skipped, 1 failed).
- The 5 failures fail identically without this change (`CLAUDE-motion-baseline-20261122.xcresult`, 5/5 failed on the stashed baseline): their asserts predate FB-32 (undo only after a removal) and the 22 Nov reset-undo decision.
- Real app (`verify-smoke.sh`, lobbySix): logged three habits from the lobby; frame strip `Madar/Artifacts/verify/motion-sweep-frames.png` (from `motion-sweep.mov`) shows press, fill, travelling light, bloom. Search sheet opened from the lobby.
- r1 (all 39 failed) was my unsigned test build: the App Group was missing, so the app opened on «تعذّر فتح مدار». Checklist row 19 committed separately.
- Owner «كل شي اصلحه»: the five stale UI tests now assert today's rules, and a new test covers the Mihbara in-row undo. `CLAUDE-undo-tests-20261122-r1.xcresult` 5/6 passed: DiaryCustomize reset-undo, Mihbara reader reset-undo, new `testDeletedNoteOffersUndoInItsOwnRow`, MoneyExpense (no undo after a save, same figure reopens), QuranPlan (Hijri secondary, no undo for a settings change). `-r3.xcresult` BahwCustomize `testHabitReminderDefaultUndoAndNewHabit` 1/1 passed: linked source is now «ورد الحفظ» (prayer source left on 17 Nov) and a saved habit opens through «التفاصيل».

### Differences left

- All built — awaiting owner. No canonical images for these motion states.

### Not verified

- Arabic typing in search on the simulator (the UI test types it). iPad, owner device, Apple processing.

### Next

- Owner tries build 0.1.0 (63) (logs `Madar/Artifacts/OWNER-TestFlight-63/`); 62 carried the motion, 63 adds only the test repairs.

### Model/effort

- Claude, claude-opus-5-5, effort not exposed. No helpers.

### Usage

- Start: five-hour 2% used, weekly 39% used. Mid-run: five-hour 17%, weekly 41%.


## Handover — «اكمل… طور كل مايحتاج» — 2026-11-22/23 — Claude

### Works now

- Queue row 33. Owner: «اكمل متاكد فيه اشياء باقي بالامكان تطويرها», then «أكمل شغل الين مايبقى من اليوزج الا ٥٪» (protocol updated, DECISIONS row).
- Travel is back (`App/BahwTravel.swift`): since 17 Nov nothing could start a trip, so home-only habits, travel prayer times, diary travel lines and the money trip budget were dead. A pill under the lobby greeting opens «هل أنت مسافر؟» (local method suggested) or the open trip (stops, «أنهِ الرحلة»). Ending a trip far from home counts as «مقيم هنا» for that place.
- Habits room offers split into «من غرف مدار» (counted) and «عادات جاهزة» (asked). Quran plan forecast: one footnote, preview note only while previewing. Mihbara empty «أبي أقرأها» shelf has «أضف كتابًا». Quran «سجلّك» empty state no longer repeats its summary.
- 23 Nov (row 33 items 8–15): «فاتك وِرد» names the portion; accounts page and money log lose repeated lines; settings pages of one section no longer repeat their title («اختياراتك»); year page strip no longer repeats the hero, «رأس السنة ١٤٤٨هـ»; money grammar and dot fixes; reader «بقي نحو …».
- Stale UI tests repaired: FoundationUITests (2 of 3), MoneyGoalUITests, MoneyObligationsUITests, MoneyReconcileUITests (settings home no longer has `money-open`; FB-32 removed save undo; calendar opens on the default first due month). Checklist row 20 (wait for a real ready state before a tap).

### Verified

- iPhone and MadarMac builds succeeded. UI ad-hoc signed, Madar 15 Pro Max iOS 27.0, synthetic stores: `CLAUDE-travel-20261122-r7.xcresult` 6/6 (two new travel tests ×3); `-r4` BahwLobbyUITests 15/16 (the failure was the new resident test, which found the pill-stays bug, fixed in r7); `CLAUDE-polish-20261122-r1` HabitsUITests 26/26 + QuranPlanUITests 4/4; `-r2` Mihbara want-shelf 2/2 + QuranHistoryUITests 3/3. Travel flow also driven by hand (question, start, trip sheet, resident).
- Earlier in this session: five stale undo tests repaired + Mihbara in-row undo test, build 63 uploaded.
- 23 Nov: MoneyLog 4/4, QuranYear 3/3 (new missed-day test), MoneyAccounts 14/14, CustomizeSearch + BahwCustomize 9/9, Foundation 2 of 3 repaired pass, BahwYear 4/4, MoneyGoal 3/3, MoneyObligations 7/7, MoneyReconcile 4/4; verify-smoke passed.

### Differences left

- Travel pill and sheets have no canonical; built — awaiting owner (`OWNER-22nov-travel-question-L`, `OWNER-22nov-trip-sheet-L` in the r7 bundle).

### Not verified

- Real location on a device (the simulator uses `MADAR_UI_TRAVEL_FIX`); multi-stop trip («وصلت إلى …؟») not driven; iPad layout of the pill not captured; owner device; Apple processing.
- A tap made while a sheet is still closing is dropped by iOS (seen for every lobby sheet); not changed.

### Next

- **Open defect:** on a pushed settings page (backup), a focused field near the bottom is covered by the floating tab bar, which rides up with the keyboard strip (`TabShell.phoneBody` overlay on `rooms`). Two keyboard-notification attempts did not change it on the simulator and were reverted; `FoundationUITests.test_M0S2_SecurePasswordTypingTransport` still fails there. Measure the rooms' frame with the keyboard up, or host the bar outside the keyboard-avoiding container.
- Other UI test classes may still use stale settings paths (`money-open` without the search, «الإشعارات» as a settings button); run a class before relying on it.
- Not applied: dead «jamaah» branches in the habits editor (converted at launch); year page empty states without a button (filter «المواسم»).
- Then: build 64 (bump `CURRENT_PROJECT_VERSION`, archive, upload, push).

### Model/effort

- Claude, claude-opus-5-5, effort not exposed. Read-only Sonnet helpers inspected habits, Quran/Mihbara, diary and money.

### Usage

- Start: 5-hour 36% used, weekly 43%. After the travel and polish batches: 5-hour 59%, weekly 46%. After the window reset (23 Nov, 01:40): 5-hour 16%, weekly 51%.


## Handover — حركات في كل زاوية، إشعارات أذكى، مراجعة أخيرة — 2026-11-23 — Claude

### Works now

- Rows 34–36. The owner rejected the six room redesigns («ولا وحده اعتمدها… بس تحسن الموجود»), then approved every UI-Moments motion («في كل مكان وكل زاوية»). Built inside the current designs; Reduce Motion stops each one and shows its end state. Details in row 35 and DECISIONS (23 Nov).
- New shared pieces in `App/MadarPlainButtonStyle.swift`:
  - `MadarInkToggleStyle`, set at the root, so every switch fills with the room's ink. A hidden label gives only the track. `.accessibilityRepresentation { Toggle }` lets UI tests still see a switch. Tests must tap the element itself when it has no inner switch (MoneySettingsUITests now does).
  - `madarSwipeConfirm`, used for the Mihbara trash purge and the year-page day delete. UI tests use `app.slideToConfirm()` (helper at the bottom of BahwYearUITests.swift).
- Notifications (row 36):
  - A line written, edited or deleted re-plans the evening line reminder at once. A new day re-plans while the app is open.
  - The wird reminder names the portion (or the faces due), worded from the plan's own snapshot.
  - Diary reminders keep fixed offsets behind the Quran reminder, so they no longer pile into one minute.
  - Bill timing is in words. Retired salah leftovers are removed.
- Final review: the owner asked for Fable, but Fable needs paid usage credits and extra usage is off, so the review ran on Opus. All its High and Medium findings and most Low ones were fixed (listed in row 35).

### Verified

- MadarCore package: 264/264 (`swift test`), including the new diary offset golden test.
- iPhone UI and integration (ad-hoc signed, Madar 15 Pro Max iOS 27.0, synthetic stores):
  - `r35` 44/44 and `r36` 56/56.
  - `r37` 36 passed, 28 skipped (old FB-33 Quran home skips).
  - `r38` 130/137: SecurePassword known failure; MoneySettings flexible switch, fixed later; 5 skipped.
  - `r39` 112/131: the new wird test's diacritics, test fixed; 18 skipped (FB-34 Mihbara, Photos fixture).
  - `r40` 79/83: the review's `.toggleStyle(.switch)` gave a zero-frame switch, reverted; the wird text cache leaked between sessions, now keyed per session.
  - `r41` 41/41: Quran outside and room notification integration, MoneySettings flexible, RoomWidgets opt-in, BahwYear, BahwCustomize, DiaryCustomize.
- `verify-smoke.sh` passed (showcase habits). The ink switch was driven on and off by hand (`Artifacts/verify/OWNER-23nov-ink-switch-on.png` / `-off.png`).

### Differences left

- The motions have no canonical; built — awaiting owner. Card and bill names stay off the lock screen on purpose (M5-V12 test, RU2). Quiet hours stay off by default (schema).

### Not verified

- iPad layout of the new sheet and switch, owner device, Apple processing.
- The paper plane, card fan, tide and seal were checked by building and by the screens' UI tests, not frame by frame.
- `FoundationUITests.test_M0S2_SecurePasswordTypingTransport` still fails (open defect below).

### Next

- Open defect from the previous handover: on a pushed settings page, the floating tab bar covers a focused field near the bottom (SecurePassword test).
- Obsolete skipped tests (FB-33 Quran home, FB-34 Mihbara desk) should be deleted with a reason, not kept as skips.

### Model/effort

- Claude, claude-opus-5-5, effort not exposed. Read-only helpers: a Sonnet notification map and an Opus final review (Fable unavailable: needs usage credits).

### Usage

- After the motion and notification batches: 5-hour 61%, weekly 75%. Delivery: build 64 archived and uploaded to internal TestFlight (`Artifacts/OWNER-TestFlight-64`, «Upload succeeded»); Apple processing not awaited.


## Handover — استكمال بناء ٦٥ — 2026-11-23 — Codex

### Works now

- في البهو، وضع السفر اليدوي يبدأ رحلة ويضيف محطة وينهيها من ورقة السفر. الاختيار من دليل المدن المحلي، واسم البلد يميّز المحطات متطابقة الاسم في السؤال والمسار وفق AU-89.
- عدّاد السنة يطابق التصفية، وحفظ يوم من «المواسم» يُظهره في «أيامي». في السنة والمحبرة يُحسم السحب عند الإفلات على العتبة، وسحب قصير يترك الإلغاء متاحًا.
- تبديل مصدر العادة يعيد وحدة الهدف المرتبطة به. تسجيل العادة من الإشعار يحرّر قفل دورة الإشعارات قبل معالجة صندوق الوارد، وتكرار الإجراء يحتفظ بتسجيل واحد.
- ملخصات البهو وتوقعاته ونسخ تذكيرات القرآن والمال تُحسب لكل جلسة. بطاقة المذكرات تراعي صلاحية القراءة حتى مع وجود نتيجة مخبأة.
- في «النسخ والاستعادة»، حقل كلمة المرور يستخدم ملحق لوحة المفاتيح بلا تداخل من شريط الغرف. اختبار النقل حرفًا حرفًا يستخدم لوحة المحاكي العربية. علامة المصحف تقرأ تقليل الحركة من بيئة SwiftUI المشتركة.
- فحص التشغيل ينتظر ظهور واجهة الترحيب أو الواجهة الرئيسية على مخزن اصطناعي جديد ويبلّغ بانتهاء المهلة.

### Verified

- حزمتا حذف اليوم والكتاب ٩/٩، تذكيرات الغرف ١١/١١، وميزانية الإشعارات ١٠/١٠.
- أدلة المحاكاة والبناء في `Madar/Artifacts/codex-20261123/`. على الآيفون نجحت شرائح الواجهة ٧/٧ في `iphone.xcresult`، و٦/٦ في `iphone-final.xcresult` للسفر والإشعارات، و٤/٤ في `iphone-r2.xcresult` للنسخ الاحتياطي والمصحف. فشل اختبارا قراءة في جولتين مبكرتين، ثم اجتازت اختبارات التكامل النهائية ٤٠/٤٠ في `integration-r3.xcresult` بما فيها تنفيذ إجراء العادة الذي وصل قبل ربط الجلسة، وتكرار الإجراء، وعزل القراءات.
- على الآيباد نجحت السنة وتدوير صفحة المذكرات ٢/٢ في `ipad.xcresult`، والسفر اليدوي ومفتاح المال وبقاء مسودة المصروف أثناء التنقل ٣/٣ في `ipad-final.xcresult`. تُظهر لقطة `ipad-diary-shot/` التاريخين ومحتوى اليوم وحقل الكتابة بوضوح. نجح السفر مرة أخرى في `ipad-window.xcresult` وحفظت لقطات النافذة الكاملة في `ipad-window-shots/`.
- نجح بناء الآيفون للاختبار وبناء الماك `mac-final.log`. رفض فحص التشغيل نسخة بلا إشارة جاهزية بعد ٣ ثوانٍ. في القياس النهائي ظهر الترحيب على الآيفون والبهو على الجهازين خلال ثانيتين في كل تشغيل.

### Differences left

- ورقة السفر اليدوي حالة جديدة داخل التصميم الحالي. دليلها ٥٧ مدينة محلية. اللقطات في `manual-travel-iphone/` و`ipad-window-shots/` بجوار حزم النتائج. حالة تركيز كلمة المرور لها لقطات في اختبارات النسخ والاستعادة.

### Not verified

- تسليم الإشعار الفعلي من iOS إلى جهاز المالك، والموقع الحقيقي، وقبول المالك على جهازه. نتائج التشغيل بيانات اصطناعية.

### Next

- رُفع بناء `0.1.0 (66)` إلى TestFlight الداخلي الساعة ٢٣:٢٤ بتوقيت الرياض. مصدر الكود `32b4d526`. نجحت الأرشفة والتوقيع والتحقق من الإصدارات الثلاثة. استلمت Apple الحزمة للمعالجة. حالة ظهور البناء واختباره على جهاز المالك تنتظر التحقق.

### Model/effort

- Codex ومساعدون بمهام محددة. تسمية النموذج ودرجة الاستدلال التفصيلية غير متاحتين.

### Usage

- المتبقي في البداية ٩٨٪ لخمس ساعات و٥٥٪ للأسبوع. قبل الأرشفة ١٩٪ لخمس ساعات و٤٢٪ للأسبوع. بعد تأكيد الرفع ٨٪ لخمس ساعات و٤١٪ للأسبوع.

## Handover — جولة الواجهات وسهولة الاستخدام بعد بناء ٦٦ — 2026-11-24 — Codex

### Works now

- يحفظ شريط الغرف حاويات التنقل عند تبديل عرض نافذة الآيباد. القائمة تمرّر أسماء الغرف إذا ضاق الارتفاع، وزر إظهارها مستقل عن أزرار البهو. اختُبرت مسودة المصروف عند الذهاب إلى ثلاث غرف والعودة إليها.
- البهو يفتح تنبيه الفرز في واجهته، والعادات تميّز التعذّر عن القائمة الفارغة. المصحف يتقلب بوجه واحد على الآيفون وبوجهين على الآيباد الأفقي، وتتوقف أدوات التقليب عند آخر عرض مختلف.
- يوم المذكرات من الأرشيف يفتح بورقة أوسع على الآيباد، وصورة اليوم تظهر في وضع القراءة. نتيجة البحث النصي في المحبرة تغلق المكتبة ثم تفتح موضعها في القارئ.
- «يوم الراتب» يفتح صفحته ويرجع للبحث حتى أثناء رحلة قائمة. صفحة الخصوصية تعرض فهرسة عناوين الكتب. لوحة المصروف تتابع الفاصلة العربية من الحقل، وتجاوز الدورة يأخذ لون التنبيه. الترحيب يكمل بعد حفظ المدينة المختارة تلقائيًا.

### Verified

- Xcode 27.2 بنى تطبيق iOS للاختبار وتطبيق الماك. على محاكيَي iOS 27.0، `iphone-settings-r1.xcresult` و`iphone-rooms.xcresult` اجتاز كلّ منهما ٩/٩، و`integration.xcresult` اجتاز ٢٠/٢٠. حزم ترتيب البهو والإعدادات والحساب واللقطات ومواعيد العادات ٣٢/٣٢.
- `ipad-ui.xcresult` اجتاز ٣ من ٥ حالات، منها فتح يوم الأرشيف وتقليب المصحف. ظهر تداخل زر استعادة القائمة وتعثّر فتح المصروف في تلك الجولة. بعد تخصيص صف مستقل للقائمة وانتظار جاهزية المال، اجتاز `ipad-ui-r2.xcresult` الحالات الثلاث ٣/٣، ومنها فتح «خصّص» وحفظ المسودة عبر تبديل الغرف.
- نتائج الأوامر وحزم الاختبار في `Madar/Artifacts/codex-20261124-ux/`. اجتاز `git diff --check` وفحص فواصل الأرقام، وتطابق بروتوكولا Codex وClaude.
- `iphone-regressions.xcresult` اجتاز ٤/٤ واجهة (النسخ الاحتياطي والثيم الفاتح والداكن وأول فتح للقرآن وودجة المحبرة)، و١٤/١٤ تكامل للودجات. فحوص تشغيل التطبيق بمخازن اصطناعية أظهرت الترحيب والبهو على الآيفون خلال ٣ ثوانٍ، والبهو على الآيباد خلال ثانيتين.
- `ipad-size-transition-r2.xcresult` اجتاز ١/١ بعد تصحيح توقّع الاختبار لأن محرر المصروف يخفي شريط العرض الضيق أصلًا. جرّب تبديل فئة عرض SwiftUI للآيباد من الواسع إلى الضيق ثم الرجوع بينما بقي مبلغ المسودة. `iphone-writing-reading.xcresult` اجتاز ٢/٢ للكتابة من زر لوحة المفاتيح وعرض أن للكتاب صفحةً واحدةً باقية. فُتح مفتاح فهرسة الكتب كذلك من رابط مباشر في التطبيق المشغّل.
- اكتمل تحقق مسارات السفر والودجات قبل التوزيع. `iphone-routing-regression.xcresult` اجتاز ٣/٣ للسفر اليدوي، والمحطات التي تتطابق أسماؤها في بلدين، وفتح العادات من معاينات الودجات والتحكم. `iphone-gestures-regression.xcresult` اجتاز ٢/٢ لتسجيل العادة بالنقر المتكرر، وللتقليب والتكبير وتفسير الآية في المصحف. المجموع ٣٤ حالة واجهة مختلفة ناجحة عبر الجولات.

### Differences left

- القائمة المطوية ووضع صفحة الأرشيف **built — awaiting owner**. اللقطتان `pad-folded-sidebar-lobby-portrait.png` و`pad-diary-archive-day-page.png` في مجلد التحقق، وكذلك `ipad-habits-read-retry.png` لحالة التعذّر. المقارنة مع مرجعي البهو ويوم المذكرات في `Madar/Artifacts/compare/W1-Bahw.html` و`today.html`.

### Not verified

- قبول المالك على أجهزته، جلب الموقع الفعلي من Apple، وعبور الفجر والواجهة مفتوحة دون مقاطعة. جرى اختبار اختيار المدينة يدويًا وحسابات المواعيد ببيانات اصطناعية. تحريك نافذة الآيباد من نظام التشغيل لم يُجرّب مباشرةً لأن تثبيت Xcode الحالي يشغّل المحاكي عبر سطر الأوامر.

### Next

- رُفع بناء `0.1.0 (67)` إلى TestFlight الداخلي الساعة ١٠:٤٢ بتوقيت الرياض. نجحت الأرشفة والتوقيع والتصدير، وأكدت Apple استلام البناء وبدء معالجته في `Madar/Artifacts/OWNER-TestFlight-67/upload.log`. قبول المالك بعد توفر البناء هو التحقق المتبقي على أجهزته.

### Model/effort

- Codex وثلاثة مساعدين بتنفيذ محدود. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٩٩٪ متبقٍ لخمس ساعات و٤٠٪ للأسبوع. قبل الأرشفة ٣١٪ لخمس ساعات و٢٩٪ للأسبوع. بعد الرفع ١٨٪ لخمس ساعات و٢٧٪ للأسبوع.

## Handover — ترتيب المستودع والتحقق بعد بناء ٦٧ — 2026-11-24 — Codex

- **Works now** — دليل تحقق مشترك لـCodex وClaude، وخطاف Git يُضبط في الـcheckout المطلوب. ملفات الإعداد الفعلية متتبعة في Git، والنسخ المحلية القديمة وسجل الخطاف محفوظة في `tmp/verification-cleanup.n8jchk/` المستثنى من Git. تشترك اختبارات الشحن في تعريف أهداف الودجت والماك والساعة.
- **Verified** — اجتاز ٢٣ اختبارًا في `Madar/scripts/tests`، منها تمرير checkout بمسار يحوي مسافة ورفض ترويسة تحقق فارغة. طابقت التهيئة ٢١ مورد خط وترخيص. اشتغل أمر خطاف Codex من جذر المستودع ومن `Madar/`، واجتاز فحص صياغة الشِل و`git diff --check` وتطابق البروتوكولين.
- **Differences left** — التغيير خاص بأدوات المستودع واختباراتها. آخر بناء TestFlight هو ٦٧.
- **Not verified** — تحميل إعداد الخطاف في جلسة Codex جديدة، وقبول بناء ٦٧ على أجهزة المالك.
- **Next** — استخدام التهيئة المشتركة في الجلسة التالية.
- **Model/effort** — Codex، تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.
- **Usage** — البداية ١٥٪ متبقٍ لخمس ساعات و٢٧٪ للأسبوع. قبل الالتزام ١٠٪ و٢٦٪.


## Handover — الجولة الثانية للمال والمذكرات — 2026-11-24 — Codex

### Works now

- المال يقرأ المتبقي من الكشف الجاري في البطاقات والالتزامات، ويدرج ردّ البطاقة الزائد ضمن تخفيف الدين أو الرصيد الدائن. تمويل الهدف يحسب النقل اليدوي، وحدود الصرف تتفق في الرئيسية والتصنيفات والتحليل على أحدث حد. تُجمع التخصيصات قبل عرض الأرقام، وتظهر القراءة المحفوظة قبل إعادة قراءة الرسائل القديمة.
- تسجيل المصروف يستخدم زرًا ثابتًا بعد لوحة الأرقام ويحافظ على التصنيف ومصدر الدفع عند تعديل التفاصيل. السجل يعرض البحث عبر الشهور ويتيح إعادة المحاولة. المطابقة تقرأ فاصل الآلاف وتوقف التثبيت عند إدخال مبلغ غير صالح. اختيار حساب من الجدول يرجع إلى موضع تعديله، وزر التثبيت يظهر دون تداخل مع شريط الغرف.
- المذكرات تتحقق من اليوم الجاري والتفويض عند اكتمال قراءة متأخرة. البحث يلغي القراءة المتجاوزة ويحدّث النتائج دون إحياء الفلاتر المحذوفة. صندوق الأسبوع يطلب نطاقه فقط. «اقرأ» يحتفظ بصفحته عند تحميل الأيام المجاورة. ملف كتاب السنة يُجهّز بالخلفية، وتُفك صور معاينته كمصغّرات، ويعرض الغلاف التقويمين بترتيب المذكرات.
- عزل التحقق: تشغيل أولي لحزمة المال شغّل اختبارات قديمة تفتح النسخة الاحتياطية المحلية ورسائل البنك تلقائيًا. أعادت توليد ملخصات محلية متجاهلة من Git، وبقيت مدخلاتها الأصلية دون تعديل. أصبحت مسارات الحزمة والواجهة التي تقرأ هذه الملفات مشروطة بتفعيل مستقل قبل أي وصول إليها. أعيد التحقق الافتراضي مع إيقاف التفعيل.

### Verified

- Xcode 27.2 بنى تطبيق iOS والاختبارات وهدف الماك. نجحت ٤٦ حالة تكامل مختلفة عبر الجولات، ومنها ١٥/١٥ في `integration-final.xcresult`. نجحت ٤٤ حالة واجهة مختلفة على iOS 27.0 عبر الجولات، ومنها ١٦/١٦ في `diary-ui-r1.xcresult` و٥/٥ في `iphone-final.xcresult` و٢/٢ في `ipad-final.xcresult`. تخطّى المحاكي حالتي رسائل البنك الخاصة قبل قراءة الملفات. الأدلة في `Madar/Artifacts/owner-20261124-money-diary/`.
- أعاد اختبار المصروف ٣/٣ بعد إصلاح معرّفات العناصر المثبّتة أسفل الصفحة. نجح اختبار المطابقة بعد تمرير سطر الحساب فوق زر التثبيت قبل نقره. فحص الآيباد أبقى مسودة المصروف عند تبديل الغرف وتحقق من عمود المذكرات بجانب صفحة اليوم.
- شُغّل التطبيق على مخزنين اصطناعيين مستقلين. ظهرت الواجهة خلال ٣ ثوانٍ للمال وثانيتين للمذكرات، ثم فتح المصروف ويوم سابق من رابطين مباشرين. اللقطتان `phone-expense-route.png` و`phone-diary-route.png`.
- الحزم: `MadarMoney` نجح ٣٠٩ اختبارات Swift Testing و٤ XCTest، وتخطى ٤ اختبارات خاصة. `MadarCommands` ٩٩ للمال و٢٨ لشريحة المذكرات، و`MadarCore` ٤٧ في الشريحة المركزة. فحص فواصل الأرقام و`git diff --check` اجتازا.

### Differences left

- المصروف والمطابقة **built — awaiting owner** داخل تصاميم المال الحالية. المقارنات `Madar/Artifacts/compare/Z-R19-add.html` و`Z-R19-rec.html`. غلاف كتاب السنة يقدّم التقويم المختار في المذكرات. المقارنة في `Madar/Artifacts/compare/yearbook.html`.

### Not verified

- تجربة الجهاز الفعلي، التسجيل الحقيقي أثناء مكالمة، وأداء المعاينة على مكتبة كبيرة. قراءة معاينة كتاب السنة ما زالت على الخيط الرئيسي بنطاق السنة، ويُرسم ملف PDF في الخلفية. يظهر تحذير SwiftUI السابق عند تركيز لوحة مفاتيح المذكرات، ونجحت حالة الكتابة. يظهر التحذير نفسه في `Madar/Artifacts/codex-20261124-ux/iphone-writing-reading.xcresult` من قبل الجولة.

### Next

- رُفع بناء `0.1.0 (68)` إلى TestFlight الداخلي الساعة ١٦:٢٠ بتوقيت الرياض. نجحت الأرشفة والتوقيع والتصدير، واستلمت Apple الحزمة للمعالجة. قبول المالك على جهازه بعد ظهور البناء هو التحقق المتبقي.

### Model/effort

- Codex وثلاثة مساعدين بمهام محددة. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٩٩٪ متبقٍ لخمس ساعات و٢٥٪ للأسبوع. قبل الأرشفة ١٠٪ و١١٪. خلال رفع البناء ٥٪ و١١٪، واقتصر العمل بعدها على إثبات الرفع وحفظ التسليم ودفع الالتزام.


## Handover — متابعة الغرف والقراءة والإعدادات — 2026-11-24 — Codex

### Works now

- يحفظ المصحف العلامة على الوجه الذي كان ظاهرًا عند فتح نافذة التسمية، ويعرض خطأ الحفظ أو الحذف داخل القارئ.
- تقتصر سطور المذكرات في العادات على الأيام المعنية وتخضع للتفويض. تبقى معاينة كتاب السنة مستجيبة أثناء قراءة الصفحات، وتلحق سطور المال على مسار القراءة الحالي.
- اختيار المدينة يدويًا يلغي المحاولة التلقائية. البحث داخل كتب المحبرة يفسح المجال للعبارة التالية عند الإلغاء. يفتح «متقدم» إعدادات التقويم والمواقيت.

### Verified

- iOS 27.0: ٣٤ اختبار تكامل و١٤ حالة واجهة مختلفة ناجحة، منها ١٢ على الآيفون و٢ على الآيباد. اختبرنا البهو والمال أيضًا. `iphone-reading.xcresult` نجح ٤/٥ بعد اختلاف تمثيل نص نافذة العلامة في شجرة الواجهة، ونجح اختبار الحفظ والتقليب والعودة ١/١ في `iphone-bookmark-r2.xcresult`. الأدلة في `Madar/Artifacts/owner-20261124-continuation/`.
- حزمة حفظ القرآن ٢١/٢١، وبناء الاختبارات وبناء الماك ناجحان. ظهرت الواجهة خلال ثانيتين في ثلاث تشغيلات اصطناعية مستقلة للمصحف والعادات والترحيب. نجح فحص فواصل الأرقام و`git diff --check`.

### Differences left

- صفحة «ضبط التقويم والمواقيت» وحالة تسمية العلامة **built — awaiting owner**. اللقطتان `settings-advanced-calendar-phone` و`mushaf-bookmark-face-128` داخل حزم الواجهة. مقارنة «كتاب السنة» في `Madar/Artifacts/compare/yearbook-s1.html`.

### Not verified

- قبول المالك على الجهاز الفعلي، والموقع التلقائي على الجهاز، وزمن معاينة مكتبة مذكرات كبيرة فعلية.

### Next

- رُفع بناء ٠٫١٫٠ (٦٩) إلى TestFlight الداخلي الساعة ٢٣:٥٤ بتوقيت الرياض. نجحت الأرشفة والتوقيع والتصدير وتسلمت Apple الحزمة للمعالجة. تجربة المالك على جهازه بعد ظهور البناء هي التحقق التالي.

### Model/effort

- Codex وثلاثة مساعدين بمهام محددة. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٩٩٪ لخمس ساعات و١٠٪ للأسبوع. بعد التحقق ٦٧٪ لخمس ساعات و٥٪ للأسبوع. بعد الرفع ٦٣٪ لخمس ساعات و٥٪ للأسبوع.


## Handover — نتائج الإعدادات وعلامات المصحف على الآيباد — 2026-11-25 — Codex

### Works now

- نتائج الإعدادات المركزية تفتح «خطّتك» عند خيار القرآن و«خصّص المذكرات» عند الخيار ومجموعته. يعود المستخدم إلى عبارته عند الرجوع. خرج شكل المذكرات المتقاعد من الفهرس.
- في المصحف بالعرض على الآيباد، تعرض قائمة العلامات رقم كل وجه ظاهر وتسمّي العلامة على الوجه المختار.

### Verified

- iOS 27.0: ٧ اختبارات تكامل في الدفعة النهائية. نجحت ١١ عملية تشغيل لاختبارات الواجهة عبر الآيفون والآيباد، منها ٧ في الحزمتين النهائيتين. شمل التحقق البحث والرجوع وإعدادات المذكرات والمصحف الأحادي والمزدوج. ظهرت الواجهة في تشغيلتين اصطناعيتين خلال ثانيتين لكل منهما. الأدلة في `Madar/Artifacts/owner-20261125-search/`.
- نجح بناء الاختبارات وبناء الماك وفحص فواصل الأرقام و`git diff --check`.

### Differences left

- خيارا الوجهين حالة جديدة لقائمة العلامات، **built — awaiting owner**. لقطة `mushaf-two-face-bookmarks-pad` ضمن `ipad-final.xcresult`. مرجع القارئ `08-R18-Mushaf.jpg`.

### Not verified

- قبول المالك على أجهزة فعلية.

### Next

- استلمت Apple بناء ٧٠ للمعالجة الساعة ٠٠:٣٣ بتوقيت الرياض. التحقق التالي تجربة المالك على جهازه. في إعدادات المذكرات، حجم الذكرى وإظهار ما كتبه مدار والإملاء أولًا لها صفوف تخزّن القيم، ولم نجد لها قراءة تشغيلية في ملفات Swift. يلزم التحقق من سلوكها وفق قرارات المذكرات قبل تعديلها.

### Model/effort

- Codex ومساعد للمراجعة. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٦٢٪ لخمس ساعات و٤٪ للأسبوع. وصل الأسبوعي إلى ٣٪، ثم تجدّد أثناء اختبار الدفعة. طلب المالك تسليم الدفعة الحالية. بعد الرفع بقي ٨٠٪ لخمس ساعات و٩٧٪ للأسبوع.


## Handover — استقبال المستخدم وفحص مسارات مدار — 2026-11-25 — Codex

### Works now

- يبدأ المستخدم بترحيب مختصر ثم يختار مدينته يدويًا أو بالموقع التقريبي. يعرض الدليل الاختياري خطوات البهو والأقسام والإعدادات. يمكن فتح الدليل مجددًا من الإعدادات أو البحث فيها. يفتح القسم المختار من الدليل عند استخدامه بعد الإعداد.
- بطاقة البهو الفارغ تعرض اختيار الودجات. يبقى أول دخول للمذكرات في صفحة اليوم، ويفتح المصحف قبل إعداد الخطة. تحفظ إضافة أول حساب مسودة المصروف وتختار الحساب الجديد عندما يناسب الدفع.
- يحافظ «اقرأ» على الصفحة عند تعذّر تحميل الأيام، وتعرض النسخ والاستعادة إعادة فحص النسخة بعد إلغاء الاستعادة أو انتهاء المعاينة. تعيد المحبرة قراءة الرف عند الرجوع إليها أو بداية يوم مدار. تحافظ إشعارات العادات على يوم النافذة، وتُحسب سجلات التذكير السابقة في ميزانية الجهاز.

### Verified

- نجح بناء الاختبارات وبناء الماك وفحص فواصل الأرقام و`git diff --check`. iOS/iPadOS 27.0: اجتاز ٤٩ اختبار تكامل و١٧ تشغيلًا لاختبارات واجهة تمثل ١٥ حالة مختلفة. ضمت الرحلات اختيار المدينة وإعادة التشغيل، والدليل على الجهازين، وترتيب البهو والسنة، وأول عادة وقراءة المصحف، والمصروف الأول، وتصفح المذكرات، وإعادة محاولة المحبرة، وإلغاء إجراء النسخ. فشل أول اختبار لتعريف القرآن في مساعد الاختبار عند إغلاق الترحيب، وانتظر المساعد إغلاقه في الجولة النهائية التي نجحت ٢/٢.
- فتح التطبيق في مخزنين اصطناعيين مستقلين. ظهر الترحيب بالوضع الداكن على الآيفون خلال ٨ ثوانٍ، وظهر البهو على الآيباد خلال ٣ ثوانٍ في تسجيل التشغيل.
- النتائج في `Madar/Artifacts/owner-20261125-first-use/`: حزم `integration.xcresult` و`welcome-phone.xcresult` و`money-diary.xcresult` و`rooms.xcresult` و`welcome-pad.xcresult` و`final-phone.xcresult`.

### Differences left

- الترحيب والدليل وحالة إعادة محاولة «اقرأ» **built — awaiting owner**. لقطات الآيفون والآيباد في مجلد الجولة. اختير عمودان للدليل في العرض الواسع. مقارنتا `R18-Home.html` و`Z-R19-add.html` توثّقان إجراء المصحف قبل الخطة وإضافة الحساب من المصروف.

### Not verified

- التجربة على الأجهزة الفعلية، ودخول الإشعارات والودجات من النظام، والتسجيل الصوتي أثناء المقاطعة، والأداء مع مكتبة أو سجل كبير. كل اختبارات هذه الجولة استخدمت مخازن اصطناعية.

### Next

- تسلّمت Apple بناء TestFlight الداخلي `0.1.0 (71)` الساعة ١١:٤٥ بتوقيت الرياض وبدأت معالجته. اجتاز الأرشيف تدقيق التوقيع، وتحمل أجزاؤه بناء ٧١ وهدف 27.0. الأدلة في `Madar/Artifacts/OWNER-TestFlight-71/`. تظل التجربة على أجهزة المالك مفتوحة.
- فحص تجربة البحث عند غياب ملف كتاب، وتجديد قائمة سنوات المذكرات، وربط خيارات الذكرى والإملاء وفق قراراتها.

### Model/effort

- Codex وثلاثة مساعدين بمهام محددة. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٩٩٪ متبقٍ لخمس ساعات و٩١٪ للأسبوع. قبل الأرشفة ٣٣٪ و٨١٪.

## Handover — ترحيب شخصي وجولة فوق الواجهة — 2026-11-25 — Codex

### Works now

- يبدأ الترحيب بسؤال «وش تحب نناديك؟». الاسم اختياري ويظهر في تحية البهو. يظل محفوظًا في تفضيلات الجهاز، ويُعدَّل أو يُحذف من «الخصوصية والبحث». يشرح الترحيب إمكانية البدء دون حساب، وتوضح صفحة المدينة استخدام Apple عند اختيار الموقع التلقائي.
- بعد حفظ المدينة تظهر الجولة فوق الشاشات الفعلية في ٢٠ خطوة. إطار التظليل يتبع موضع الزر، والبطاقة تأخذ لون الغرفة. تنتقل الجولة إلى الأقسام وتمرّر بعض الصفحات تلقائيًا إلى الزر المشروح. إذا كان العنصر يعتمد على بيانات لم تُضَف بعد، يبقى الشرح متاحًا.
- تستأنف الجولة الأولى عند خطوتها بعد إعادة فتح التطبيق، ويمكن الرجوع أو التخطي أو الإعادة من الإعدادات. يظل تعريف الغرفة المعتاد متاحًا عند تجاوز الجولة.

### Verified

- نجح بناء iOS للاختبارات وبناء الماك. iOS/iPadOS 27.0: ٦ تشغيلات واجهة ناجحة، و٤ اختبارات تكامل للمدينة. قيس موضع التظليل مقابل زر البحث الفعلي على الجهازين، واستُكملت الخطوات العشرون من الإعدادات. تحقق الآيفون من حفظ الاسم وحذفه، وحفظ المدينة واستئناف الجولة والتخطي، وفتح تعريف القرآن المعتاد. ظهرت واجهة أول تشغيل في مخزنين اصطناعيين خلال ٧ ثوانٍ على الآيفون و٤ ثوانٍ على الآيباد الداكن.
- النتائج `phone-r2.xcresult` و`pad-r2.xcresult` و`phone-final.xcresult` في `Madar/Artifacts/owner-20261125-live-tour/`. الجولة الأولى كشفت انعكاس موضع إطار التظليل في RTL، وتوقفت محاولتها الأولى على الآيباد خلال إدخال النص. أثبتت الجولة النهائية موضع الإطار ونجاح مساري البداية والإعادة، واختُبر إدخال الاسم على الآيفون. فحص فواصل الأرقام و`git diff --check` نجحا.

### Differences left

- الترحيب ولوحات الشرح **built — awaiting owner**. حالة التظليل جديدة. مرجع البهو `02-W1-Bahw.jpg`، واللقطات `madar-welcome-name-phone.png` و`madar-tour-lobby-search-phone.png` و`madar-tour-quran-pad.png` في مجلد الجولة. استُخدمت ألوان الغرف الحالية.

### Not verified

- قبول المالك على الأجهزة الفعلية.

### Next

- تسلّمت Apple بناء TestFlight الداخلي ٠٫١٫٠ (٧٢) الساعة ١٦:٣٩:٥٩ بتوقيت الرياض وبدأت معالجته. اجتاز الأرشيف فحص التوقيع وتحمِل أجزاؤه بناء ٧٢ وهدف 27.0. سجل التسليم في `Madar/Artifacts/OWNER-TestFlight-72/`.

### Model/effort

- Codex ومساعدان محدودا النطاق للأزرار واختبارات الواجهة. تسمية النموذج التفصيلية ودرجة الاستدلال غير متاحتين.

### Usage

- البداية ٢٢٪ متبقٍ لخمس ساعات و٧٩٪ للأسبوع. تجددت نافذة الخمس ساعات أثناء الجولة. قبل الأرشفة ٨٢٪ و٧٣٪.

## Handover — تحسين البحث والمذكرات وصحة مدار — 2026-11-25 — Codex

### Works now

- بحث «مكتبتي» يعرض النتائج السليمة مع أسماء الملفات التي تعذّر البحث فيها ويتيح إعادة المحاولة. بحث البهو يزيل النتائج القديمة عند تغيير العبارة، ويقرأ الكتب والحركات في الخلفية، ويفتح رابط النتيجة بعد إغلاق نافذة البحث.
- في المذكرات يعمل حجم بطاقة الذكرى وإظهار السطر التلقائي فيها، ويقدّم «الإملاء أولًا» أداة التسجيل. يتجدد فهرس سنوات الكتاب مع الأرشيف واليوم. يعود الاختيار إلى أحدث سنة متاحة عند اختفاء السنة المختارة.
- تبيّن «صحة مدار» المعلومات التي تعذّر التحقق منها مع الإعادة. تعرّف مصدر إيقاف الإشعارات وتقيس ملفات المخزن النشط في الخلفية. يستمر مراقب يوم مدار عند تجاوز إحدى القراءات ويعيد التحقق عند العودة إلى الغرفة.

### Verified

- ١١ اختبار تكامل و١٤ تشغيلًا ناجحًا لاختبارات الواجهة على iOS/iPadOS 27.0. شمل ذلك البحث الجزئي في المحبرة، وخيارات المذكرات، ومعاينة الكتاب، والصحة، وفتح العادة من البحث. فشل رابط العادة في الدورة الأولى لأنه استخدم المسار القديم، ونجح بالمسار المعتمد في `lobby-final.xcresult`.
- نجح بناء الاختبارات وبناء الماك وفحص فواصل الأرقام و`git diff --check`. ظهر التطبيق على مخزنين اصطناعيين خلال ٤ ثوانٍ على الآيفون و٨ ثوانٍ على الآيباد. أدلة الحزم `integration.xcresult` و`day-integration.xcresult` و`lobby-final.xcresult` و`diary-preferences.xcresult` و`diary-year.xcresult` و`mihbara.xcresult` و`diary-pad.xcresult` و`room-final.xcresult` في `Madar/Artifacts/owner-20261125-app-polish/`.

### Differences left

- بطاقات الذكرى وأداة الإملاء وحالتا البحث والصحة **built — awaiting owner**. مقارنتا `N1-Nafidha.html` و`editor.html` في مجلد الجولة. الكتب والبيانات في الاختبارات اصطناعية.

### Not verified

- تجربة المالك والأداء مع سجله الحقيقي، والإشعارات والودجات والتسجيل أثناء مقاطعة النظام على جهاز فعلي.

### Next

- استلمت Apple بناء TestFlight الداخلي ٠٫١٫٠ (٧٣) الساعة ٢١:٢٩ بتوقيت الرياض وبدأت معالجته. اجتاز التوقيع، وتحمل أجزاؤه بناء ٧٣ وهدف 27.0. المحاولة الأولى توقفت خلال التجميع، وسجلها `archive-interrupted.log`. نجح الرفع بعد استئناف الأرشفة من المصدر نفسه. الأدلة في `Madar/Artifacts/OWNER-TestFlight-73/`.

### Model/effort

- Codex وثلاثة مساعدين بمهام محددة. تفاصيل النموذج والجهد غير متاحة.

### Usage

- البداية ٧٣٪ متبقٍ لخمس ساعات و٧١٪ للأسبوع. قبل الأرشفة ٩٪ و٦١٪. تجددت نافذة الخمس ساعات أثناء الانقطاع، واستؤنف تسليم الدفعة بعد التحقق من غياب رفع سابق.

## Handover — استكمال الجولة وثبات مسارات مدار — 2026-11-25 — Codex

### Works now

- تعرض الجولة قائمة الآيباد أثناء شرح التنقّل وتعيد عرضها المحفوظ بعد الخطوة. يدلّ شرح المذكرات على «اقرأ» و«كل الذكريات» والتقويم.
- يستبقي بحث البهو النتائج المقروءة ويذكر الأقسام التي تعذّر البحث فيها. تفتح المحبرة موضع نتيجة البحث نفسه عند إعادة المحاولة، ويحتفظ المصحف بوجهه الظاهر حتى يتم تحميل الوجه المطلوب. تتيح الإعدادات إعادة قراءة إجراءات الودجة والاختصارات.
- تعديل اسم العادة يحفظ الهدف، وإغلاق محرر المال يطلب قرارًا حول التعديلات، ومسح مسودة المذكرات يثبت عند المغادرة. يبدأ الموعد لمرة واحدة من تكراره القادم وتبقى السنة التي اختارها المستخدم محفوظة عند التبديل داخل المحرر.

### Verified

- ٤٣ اختبار تكامل ناجحًا عبر `first-integration` و`final-integration` و`recheck-inbox`. صُححت عينة العزل لتستخدم سبب الرفض الفعلي `invalidCommand`، ثم نجح اختبار التعافي.
- ١٩ تشغيلًا ناجحًا لاختبارات الواجهة على المحاكيين iOS وiPadOS 27.0. نتائج `first-bahw-habits` و`final-money-quran` و`final-diary-mihbara-settings` و`final-tour-phone` و`final-ipad` و`recheck-settings-year` و`recheck-habit`. صُحح مضيف قائمة الإجراءات الفارغة بعدما رصد الاختبار الأول غياب زر الاستعادة، واجتاز الاختبار الإعادة.
- نجح بناء iOS للاختبار وبناء الماك وفحص فواصل الأرقام و`git diff --check`. ظهر الترحيب على الآيفون خلال ثانيتين، وظهر التطبيق على الآيباد خلال أربع ثوانٍ. أدلة الاختبار في `Madar/Artifacts/owner-20261125-flow-reliability/`.

### Differences left

- حالات تعذّر القراءة واستعادة المحاولة الجديدة وتظليل قائمة الآيباد **built — awaiting owner**. شواهدها `lobby-search-partial-results` و`mushaf-page-turn-failure` و`rejected-actions-read-retry` و`madar-tour-folded-sidebar`. مقارنتا `R18-Mushaf.html` و`W4-Takhsis.html` في مجلد الجولة.

### Not verified

- تجربة المالك على جهاز فعلي، والإشعارات والودجات ومقاطعة التسجيل والأداء مع سجل فعلي كبير. استُخدمت مخازن اصطناعية معزولة في التحقق.

### Next

- استلمت Apple بناء TestFlight الداخلي ٠٫١٫٠ (٧٤) 22:48:58 بتوقيت الرياض للمعالجة. المصدر `99981880`. التوقيع الصارم ناجح وأجزاء الأرشيف تحمل البناء ٧٤ والحد الأدنى 27.0. أدلة الشحن في `Madar/Artifacts/OWNER-TestFlight-74/`.

### Model/effort

- Codex وثلاثة مساعدين بمهام محددة. تفاصيل النموذج والجهد غير متاحة.

### Usage

- البداية ٨٠٪ متبقٍ لخمس ساعات و٥٧٪ للأسبوع. قبل الأرشفة ١٠٪ و٤٦٪. عند التسليم ٤٪ لخمس ساعات و٤٥٪ للأسبوع.

## Handover — جولة الاستخدام الفعلي — 2026-11-26 — Codex

### Works now

- دليل ربط حقول أتمتة رسائل البنك. تمر إشعارات الفواتير من الاختصار إلى المستحقات مع اسم الجهة. تُستبعد صيغ إضافية لرموز التحقق وتُرفض فواصل المصروف غير الصالحة. شمل التحليل المحلي ٣٧٧٠ رسالة من ٨٧ مرسلًا.
- تُكتب المسودة الموسّعة عند مغادرة المذكرات. يسجّل زر العادة للفترة المعروضة. ينتظر فتح PDF الأصلي اكتمال حفظ الموضع والجلسة من الكتاب المنساب.
- فهرسة معاينة النسخ والاستعادة، وحساب مجاميع الالتزامات دون تجاوز سعة الأعداد مع إبقاء الدفعات الفردية.

### Verified

- بناء iOS للاختبار، ٢٥٢ اختبار حزم، الحالات الخاصة بالرسائل ١٦/١٦، ٤٠ اختبار تكامل، ١٩ مسار واجهة مميزًا على الآيفون والآيباد، تشغيل معزول على المحاكيين، وجود إجراءات الاختصارات وحقولها في الحزمة، وفحص RU1 والفروقات. أدلة المحاكي في `Madar/Artifacts/owner-20261126-final/`.
- بقيت ثلاثة اختبارات واجهة حمراء في `recheck.xcresult`: التمرير إلى حقل كلمة المرور في اختباري النسخ، وإتاحة الضغط على صف العادة بعد إعادة الفتح. ظهر صف العادة وحالته «تمّت». أُزيلت محاولتا تعديل الاختبارات اللتان لم تحلا التعثر. مرّ اختبار إعادة محاولة PDF بعد مطابقة علامات اتجاه رقم الصفحة.

### Differences left

- دليل رسائل البنك يوضح الحقول في تصميم الصفحة الحالي. حالة التعافي في المحبرة تنتظر تجربة المالك.

### Not verified

- واجهة النسخ ومسار استعادة العادة كاملًا، والاستقبال على الآيفون تحت القفل وبعد إعادة التشغيل، وتجربة المالك. أُجّل بناء ٧٦ لأن شرط تحقق الجولة لم يكتمل. آخر رفع هو ٧٥.

### Next

- افحص ما يعترض لمس صفحة النسخ وصف العادة بعد العودة، وأعد حالتي النسخ وحالة العادة على الآيفون المعتمد، ثم نفّذ رفعًا داخليًا واحدًا. دليل الأتمتة الخاص موجود محليًا خارج Git.

### Model/effort

- Codex وثلاثة مساعدين، النموذج والجهد التفصيليان غير متاحين.

### Usage

- البداية ٩٨٪ متبقٍ لخمس ساعات و٢٨٪ للأسبوع. قبل إقفال الجولة ٧٪ و١٤٪ على الترتيب.

## Handover — مراجعة تعديلات كوديكس والاستيراد من مدار القديم — 2026-11-27 — Claude

### Works now

- مراجعة كاملة لتعديلات كوديكس الثلاث عشرة (٢٣–٢٦ نوفمبر) بثلاثة مساعدين للقراءة فقط. أُصلح: المطابقة مع البنك صارت تقبل رصيدًا سالبًا (كانت تقفل على «لم أفهم المبلغ»)، والرحلة اليدوية لم تعد تبدأ من مدينة البيت.
- حُذفت مفاتيح الصلاة الثلاثة الملغاة (`salah.askHeart`، `salah.beforeReminder`، `salah.beforeAdhanMin`) بقرار المالك، كما في تقاعد ١٤ نوفمبر.
- مذكرات مدار القديم (My-dream) تنتقل من ملف النسخة نفسه عبر استيراد المذكرات (معاينة وتراجع). الملف المشفّر بكلمة مرور تظهر له رسالة خاصة. والمعاينة تذكر ما لا يُنقل: الكتب والقراءة وسجلات الصلاة القديمة. My-dream لا يحتاج أي تعديل؛ يكفي التصدير وكلمة المرور مطفأة.
- نافذة الخروج من جلسة الحفظ تقول ما يكلّفه التأجيل بالأيام. وإجابة إشعار العادة بفاصل الآلاف («١٬٠٠٠») صارت تُقبل.

### Verified

- `MadarCore` ٢٦٦/٢٦٦، `MadarData` ١٤٥/١٤٥، `ReplayTests` ١١/١١، `DailyPlanningTests` ١٨/١٨.
- اختبارات التكامل ٣١/٣١ (`LegacyMoveFileTests`، الإشعارات، المال). واجهات: `LegacyMoveUITests` ٣ (وتخطٍّ واحد لتجربة بيانات المالك)، `QuranCoachUITests` ٢/٢، `DiaryDayOneImportUITests` ١/١، `MoneyReconcileUITests` ٥/٥، `CustomizeSearchUITests` ٩/٩.
- تشغيل فعلي على iPhone 15 Pro Max: المطابقة، «متقدم» في الإعدادات، والبهو. حزم النتائج في `Madar/Artifacts/claude-20261127/`.
- انحدار واسع موقّع (`r17.xcresult`): العادات وجذر المذكرات والمال والقرآن والمحبرة، ١٢٦ اختبارًا نُفّذت، فشل ٥ كلها بسبب `isHittable` تحت شريط أدوات iOS 27 (بند ٢٦). أُصلحت بفحص مشترك `ScreenReach.isOnScreen` ونقر في المركز مع إبقاء التحقق من النتيجة، وأعيد تشغيلها ٥/٥ (`r18.xcresult`).

### Differences left

- لا تُنقل كتب My-dream ولا جلسات قراءته؛ المعاينة تقول ذلك.
- تحويل نسخة كبيرة جدًا مليئة بالوسائط يتم في الذاكرة.

### Not verified

- تجربة نسخة My-dream الحقيقية للمالك في التطبيق. البناء ٧٧ أُرشف ورُفع لـ TestFlight الداخلي ولم تُنتظر معالجة Apple.

### Next

- تمّ من فحص الأداء (`4ca6ed52`): لا إعادة رسم عند reload بقيم إعدادات مطابقة، واقتراحات البهو لا تُقرأ وهو خلف غرفة أخرى، والبلاطات لا تراقب إلا ما تستعمله. باقٍ منه (منخفض الأثر): `TimelineView` يلفّ البهو كله (يتوقف حين لا يكون في الواجهة، ونبضه دقيقة)، وحساب `roomHabitsLeft` في جسم غرفة العادات، وحلقة صحة العادات تعمل خلف الغرف. تحقّق من معالجة البناء ٧٧ في الطلب القادم.
- قاعدة الاختبار: ابنِ اختبارات الواجهة موقّعة توقيعًا محليًا (`CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES`، بند ٢٧ في checklist)؛ البناء غير الموقّع يُسقط امتداد الودجات فتفشل كل الاختبارات عند التشغيل.

### Model/effort

- Claude Opus 5.5 (الجهد غير متاح)، ومساعدون Sonnet للمراجعة والتنفيذ المحدود؛ كل فرق راجعه الوكيل الرئيسي وأعاد تشغيل الفحوص.

### Usage

- البداية: ٢٪ من الخمس ساعات و٢١٪ من الأسبوع. قبل الأرشفة: ٥٤٪ و٢٨٪.

## Handover — التحديث لا يفتح، اللمسات، الخفة — 2026-11-28 — Claude

### Works now

- **التحديث يفتح مباشرة.** سجلا انهيار البناء ٧٧ من جوال المالك (٢٧ و٢٨ نوفمبر، `Madar/Artifacts/claude-20261128/crashes/`) يقولان 0x8BADF00D: بلاطة العادات في البهو تنتظر على الخيط الرئيسي قفل `QuranResources.catalog()`، والقفل ممسوك لتجزئة ١١٦ م.ب من ملفات القرآن في أول تشغيل لكل بناء جديد. الكتالوج يُفتح الآن بلا تجزئة، والتحقق مرة لكل بناء في مهمة خلفية بلا قفل تنتظره شاشة (`verifyOncePerBuild`). وفهرس الاقتباسات في المحبرة كان يجزّئ كل الملفات عند أول استعمال في كل تشغيل؛ صار يستعمل الكتالوج نفسه. بند checklist ٢٨.
- كل حفظ يُحَسّ مرة من مكان واحد (`AppSession.feel` + `TabShell`): الحذف حازم، وما اكتمل (مصروف، دخل، دورة، جلسة قرآن) نجاح، وباقي الحفظ ناعم؛ إتمام العادة لحلقتها فقط.
- العادات تقرأ الصحة كل دقيقة فقط وهي أمامك، وفورًا حين تعود إليها.
- تكرار أقل: «٣ من ٨ أكواب» بلا «بقي ٥ أكواب» تحته، «لا عادات تنتظرك»، «لم تبدأ بعد»، «+ ٥ آيات» في ختام اليوم، «مذكرات» بدل «يوميات»، ومحرر فيه مسافات فقط يُغلق بلا سؤال.
- إصلاحات من فحص الأخطاء: نسخة مدار القديم التي فيها مذكرات فقط لم تعد تُرفض («ليست نسخة من مدار القديم»)؛ تصدير المذكرات يعيد القراءة مرة بهدوء إذا حُفظ شيء أثناءه بدل رسالة فشل؛ قراءة الأرقام لا تنهار مع «⑩».
- فكرة للمالك: تشغيل إجراء رسائل البنك والجوال مقفل (قسم Ideas).
- **الدفعة الثانية (البناء ٧٩، بعد استشارة Opus):** تقليب صفحة الكتاب لا يُحَسّ ولا يمسح آخر تراجع (`book.setLocator`)؛ اللمسة تُعزف من `AppSession` نفسه بمولّدات UIKit؛ قراءة العادات لنشر اللقطات واقتراح الإشعارات في مهمة خلفية؛ صانع الودجات يقرأ مدخلاته مرة لكل نشر؛ لقطة القرآن مرة لكل قراءة عادات. لمسات: حلقات العادات تخطو بلمسة ناعمة وتكتمل بلون العادة (العادات الآلية من الصحة صامتة)، لوحة أرقام المصروف تنقر وتهتز عند رفض الرقم (بلا حركة مع تقليل الحركة)، شارة الدرجة في مدرب الحفظ تنزلق، وترتيب البهو يُحسّ عند الرفع والإفلات. لم يُنفّذ: ذاكرة مؤقتة للبهو (خطر قِدم البيانات).

### Verified

- `swift test QuranResourceVerificationTests` ٣/٣ (منها اختبار يمسك التحقق ويثبت أن الكتالوج يفتح).
- تكامل ٥٤/٥٤ (`int1.xcresult`): CustomizationCopy، RoomWidgetSnapshot، RoomNotificationsIntegration، LegacyMoveFile، DiaryExportIntegration.
- واجهات (`ui1.xcresult`): ٥٩ نُفّذت، تخطٍّ واحد مقصود، فشلان في العادات. `testBahwRootRoute…` نجح عند الإعادة (isHittable، بند ٢٦). `testAutomaticTheme…LobbyAndHabitSheets` يفشل على HEAD قبل تعديلاتي أيضًا (`ui5-head.xcresult`): لا تظهر «habit-story-details» بعد لمس صف «الماء» القريب من الأعلى. محاولة تمرير في مساعد الاختبار لم تُصلحه وأفشلت `testSinceLastTimeAndPastDay`، فأُرجعت. فشل سابق مسجّل، يحتاج تشخيصًا مستقلًا.
- الدفعة الثانية: حزمة `HabitWirdTests|HabitPersistenceTests|QuranResourceVerificationTests` ٢٥/٢٥؛ تكامل ٧٣/٧٣ (`b2-int3.xcresult`: MihbaraHome منها اختبار تقليب الصفحة، CustomizationCopy، HabitSuggestion، RoomNotifications، RoomWidgetSnapshot، WidgetMakerSnapshot)؛ واجهات (`b2-ui2.xcresult`) ١١٤ نُفّذت: العادات ٢٩ بفشل `testAutomaticTheme…` السابق وحده، مدرب القرآن والبهو والمحبرة ناجحة؛ MoneyExpense فشل ٤ قبل الوصول للوحة الأرقام، أعيد منفردًا (`b2-money.xcresult`): ٩ نُفّذت بثلاثة فشول ثابتة (`testCalculatorAcceptsArabicDecimal…` لا يصل لحقل المبلغ الدقيق، و`testTripCurrencyDuplicateHint…` الاثنان لا يصلان لزر «مصروف الرحلة»)، وهي نفسها على HEAD قبل الدفعة (`money-head.xcresult`): فشل سابق في تمرير الاختبار داخل صفحة الرحلة، لا من لوحة الأرقام. بناء MadarMac نجح.
- إعادة كل `HabitsUITests` بعد التعديلات (`ui6.xcresult`): ٢٩ نُفّذت؛ فشل `testAutomaticTheme…` السابق وفشل `testSinceLastTimeAndPastDay` بسبب محاولة التمرير التي أُرجعت (نجح في `ui1`).

### Differences left

- فشول واجهات سابقة تحتاج تشخيصًا مستقلًا: `testAutomaticTheme…HabitSheets` وثلاثة في MoneyExpenseUITests (تمرير صفحة الرحلة وحقل المبلغ الدقيق).
- `TimelineView` ما زال يلف البهو كله (يتوقف خارج الواجهة، نبضه دقيقة)؛ منخفض الأثر.
- باقي ملاحظات الصياغة (درجات الخطة في القرآن، تأكيد الزلّة والإنهاء، «ودجة») لم تُنفّذ: بعضها قرارات سابقة للمالك.

### Not verified

- البناء ٧٨ على جوال المالك: أول فتح بعد التحديث هو الاختبار الحقيقي. الإحساس باللمسات لا يظهر على المحاكي.

### Next

- بعد تحديث المالك إلى ٧٨: اقرأ سجلات `Madar-*.ips` الجديدة من جواله (بند ٢٨). تحقق من معالجة ٧٧ و٧٨.

### Model/effort

- Claude Opus 5.5 (الجهد غير متاح). مساعدون Sonnet: خريطة اللمسات، فحص الأخطاء، فحص الصياغة (قراءة فقط)، وتنفيذ محدود في ملفات المذكرات؛ راجعت كل فرق وأعدت الفحوص.

### Usage

- البداية: ٢٪ من الخمس ساعات و٢٩٪ من الأسبوع. قبل الأرشفة: ٣٠٪ و٣٢٪. البناء ٧٨ رُفع ١٣:٤٠، ولم تُنتظر معالجة Apple. قبل البناء ٧٩: ٩٢٪ و٤٠٪؛ رُفع ١٦:١٤ ولم تُنتظر المعالجة. الجلسة التالية بعد تجدد ١٦:٥٠ (بند ٤٠).

## Handover — بعد التجدد: اختبارات ثابتة ولمسات أكثر — 2026-11-28 — Claude

### Works now

- **بند ٤١ (أجوبة المالك، البناء ٨١):**
  - **السرعة:** قلب الصفحة في المحبرة لا يعيد قراءة الإعدادات ولا يرفع مراجعات الصلاة والكتب والعادات؛ الموضع يُحفظ بهدوء والغرف تتحدث مرة عند إغلاق القارئ (`settleReadingPosition`).
  - **ليلتك في سطر** تحت تحية البهو بعد العشاء حتى الفجر، محسوبة في مهمة خلفية (`readNightFacts`)، ولا تظهر إن لم يجرِ شيء.
  - **بطاقة الختمة** في لحظة الختمة، بالتاريخين والتقويمين والأيام وجلسات الحفظ، وزر «شارك البطاقة».
  - **صوت الورق:** مفتاح `core.paperSound` (مطفأ، في «المظهر»)، صوت مولّد بلا ملفات عند قلب الصفحة في المصحف والمحبرة (PDF وEPUB).
  - **رسائل البنك والجوال مقفل:** الإجراء `.alwaysAllowed`، ودليل الاختصار حُدّث.
  - **صفحة الرحلة:** «سجّل مصروفًا» الزر الكبير، وهامش سفلي أوسع ليصعد آخر صف فوق حافة الشاشة.
- **زر + في العادات** يرتد مرة حين تُضاف عادة (بند ١١ من Opus)، ولا يتحرك مع تقليل الحركة.
- **لمسات في أربع شاشات** (مساعد Sonnet، راجعت الفرق):
  - تدريب القرآن: التبويب، وكشف الجواب، وامتلاء التقدم.
  - القيام: اختيار الركعات، وخطوة كل ركعة، ونجاح مرة عند الإتمام.
  - هدف المال: انزلاق الخطة المختارة، والتاريخ المتوقع يتدحرج.
  - الرسائل: نجاح عند فتح الرسالة، وارتداد لشرط الفتح.
- **دفعة لمسات ثانية** (مساعد Sonnet، راجعت الفرق): أرقام المظاريف تتدحرج ومعاينتها تنقر؛ ختم «خارج الميزانية» يظهر بتكبير؛ مستويات خطة القرآن تنقر وتاريخها يتدحرج؛ قوة الحفظ تنقر للجزء ومتوسطها يتدحرج. وتحية البهو تتبدل بانسياب.
- **دفعة ثالثة:** لمسات في التصنيفات (الرف، خطوات الحد، رقم يتدحرج)، وأسبوع القرآن ورحلته. ومن فحص قراءة (مساعد Sonnet) أُصلح: تكرار رسالة فشل تحديث الخطط في كل زيارة للمال، ومسح أرشيف المذكرات عند عطل عابر، واتجاه فرق رصيد الرسالة عن الدفتر، وخطأ التحويل القديم، وحد تاريخ التحويل، و«تمّ» الموهمة في ورقة خطوة القرآن صارت «إغلاق»، وزر «زِد حفظك» صار يتبع حالة الخطة لا نصها. وصورة المذكرات التي تتعذر قراءتها صارت خانة هادئة بتاريخها وتفتح يومها بدل فراغ. لم يُنفّذ: قراءة الحسابات خارج الخيط الرئيسي (تحتاج قارئًا خلفيًا مثل بيت المال في `AppMoneyService`)، وتكرار «مجهول» (إخفاؤه يترك زرًا خفيًا، فبقي).
- **أُصلحت الاختبارات السابقة الفشل في العادات والمصروف** (بند checklist ٢٩). السبب اثنان:
  - شريط الأدوات في iOS 27 يغطي الشاشة فيبقى `isHittable` كاذبًا، فكانت الحلقات تمرر الصف حتى يختفي من الأعلى.
  - `swipeUp` كان يبدأ على شريط الأيام الأفقي في صفحة الرحلة فلا تتحرك الصفحة.
  - الإصلاح: `isOnScreen` و`tapCentre`، والسحب من تحت الشريط مع ثبات في آخره.
- **أفكار للمالك** (قسم Ideas): ليلتك في سطر، بطاقة الختمة، صوت الورق، القيام على شاشة القفل.
- **ذاكرة البهو المؤقتة** (بند ٢ من Opus) مؤجلة بقرار مسجّل: لا قياس يثبت الحاجة، وخطر عرض أرقام قديمة.

### Verified

- واجهات `c-fix2.xcresult`: كل `HabitsUITests` ٢٩/٢٩ (أول مرة كاملة، منها `testAutomaticTheme…HabitSheets`)، وQuranDrill وDiaryLetters ناجحة.
- MoneyExpenseUITests (`c-fix3.xcresult`): ٨/٩، وكان ٦/٩ على HEAD (`money-head.xcresult`). الباقي `testTripCurrencyDuplicateHintMatchesStoredCurrency` ينجح أخوه بالمسار نفسه، فالباقي توقيت لمس بعد السحب.
- الدفعة الثالثة: QuranWeek وQuranJourney ٣/٣ (`c-b3b`)؛ DiaryHub ٤ (تخطٍّ مقصود)، MoneyHome ١٣/١٣، QuranHome ٧/٧ (`c-b3c`، ثم QuranHome ٧/٧ بعد تعديل «زِد حفظك» في `c-b3d`). MoneyAccounts ١٤ بفشلين وMoneyCategories ٨ بفشلين: ثلاثة منها تفشل على البناء القديم أيضًا (`acc-cat-head.xcresult`)، والرابع (`testWrappedAccountNames…`) أُصلح بنمط بند ٢٩ ونجح (`c-b3d`). أول تشغيل (`c-b3`) فشل كله لأن خمس محاكيات كانت تعمل معًا (مشروع مرسى)؛ أعيد بعد هدوء الحمل. DiaryHub ٤ (تخطٍّ مقصود) بعد خانة الصورة (`c-b4`)، وverify-smoke نجح (ظهر التطبيق في ٣ ث).
- MoneyGoalUITests (٢ من ٣ تفشل على HEAD) وMoneyTravelUITests (٢ من ٨ تفشل على HEAD، `goaltravel-head.xcresult`): محاولتا إصلاح بالنمط نفسه لم تنجحا (`c-fix3`)، فأُرجع الملفان كما كانا وسُجّل العائق.

### Differences left

- `TimelineView` ما زال يلف البهو كله (منخفض الأثر).
- فشول واجهات سابقة باقية: هدف المال ٢، الرحلة ٢، وواحد في المصروف. تحتاج مساعد وصول خاصًا بصفحة الرحلة (شريط الأيام في منتصف الشاشة) وسجل الشجرة عند الفشل.
- تبديل «سجّل مصروفًا» إلى الزر الكبير في صفحة الرحلة جُرّب ثم أُرجع: جعل `testTwoCountryReport…` يفشل لأن رابط التقرير صار في آخر الصفحة، حيث لا يصل الاختبار. يعود بعد إصلاح الوصول في اختبارات الرحلة.

### Not verified

- سجلات الانهيار من جوال المالك: الجوال غير متصل بالماك في هذه الجلسة (`devicectl`: unavailable)، فلم يُفحص فتح ٧٨/٧٩ على الجهاز.
- اللمسات لا تُحس على المحاكي.

### Next

- حين يتصل الجوال: اقرأ `Madar-*.ips` الجديدة (بند ٢٨)، وتأكد أن فتح ما بعد التحديث نظيف.

### Model/effort

- Claude Opus 5.5 (الجهد غير متاح)، واستشارة المستشار الأقوى مرة قبل العمل. مساعد Sonnet نفّذ اللمسات في أربعة ملفات بلا بناء؛ راجعت فرقه وأصلحت مسافة.

### Usage

- البداية بعد التجدد: ٠٪ من الخمس ساعات و٤١٪ من الأسبوع. قبل الأرشفة: ٢٨٪ و٤٤٪. البناء ٨٠ رُفع ١٩:٤٣ ولم تُنتظر المعالجة. بند ٤١: البناء ٨١ رُفع ٢٩ نوفمبر ١٠:٠١ (المصدر `3bdee398`) ولم تُنتظر المعالجة؛ بعد الرفع ١٥٪ من الخمس ساعات و٤٩٪ من الأسبوع.
- **امتلأ القرص أثناء أرشفة ٨١:** بإذن المالك حذفت ملفاتي المؤقتة فقط (`Madar/DerivedDataHead`، `Madar/Artifacts/claude-20261128`، وأرشيفي ٧٩ و٨٠ المرفوعين)؛ صار المتاح ٨٫٨ غ.ب. لذلك حُذفت حزم نتائج اختبارات هذا الطلب؛ الأعداد في رسالة الـcommit `3bdee398`.
- **اختباران تعثرا تحت حمل مرسى ونجحا وحدهما:** `MoneyTravelUITests/testTripRateFundingAndRepriceStayOpenWhileSaving` (١/١) و`MihbaraHomeUITests/testMihbaraPaperIndexRootRouteWaitsForUnsavedChapterUntilDiscard` (مهلة ٥ دقائق، ثم ١/١ في ٣٥ ث). الفشل القديم المعروف `MoneyExpenseUITests/testTripCurrencyDuplicateHintMatchesStoredCurrency` باقٍ.

## Handover — صحيفة مالك، واجهة المذكرات، النقل، النسخ بزرين — 2026-11-29 — Claude

### Works now

- **المال (b9720a6f):** حُذفت «صحيفة مالك» و`mal.sinceLastVisit` (في removedKeys)، فالمال يفتح مباشرة. رسائل البنك والاختصارات غير المفروزة تظهر نافذةً فوق أي غرفة عند كل فتح ما دام فيها شيء (`MadarRootView.presentPendingMessages`)، وتُغلق وحدها بعد آخرها. ورقة «شيء ينتظرك» في البهو صارت للمطابقة فقط.
- **المذكرات (8e969c04):** واجهة «أ: الكتابة أولًا» (`DiaryFront.swift`): التاريخ بالتقويمين، زر «اكتب/أكمل مذكرة اليوم» بآخر سطر، «سطر سريع»، «في مثل هذا اليوم» من السنوات فقط (مع «صورة هذا اليوم لم تُنقل» للمستورد)، سؤال اليوم، وتقويم الشهر. «يشبه يومًا كتبته» سطر هادئ تحت الكتابة من محرك `DiarySimilarDays` (TF-IDF، الأشخاص والأماكن بوزن مضاعف)، على الجهاز. الكتابة الموسعة: الصورة والتسجيل ظاهران، والباقي في «المزيد».
- **النقل (5da408ce):** بطاقة «انقل بياناتك من ماي دريم» أعلى «خصّص»، وصفحة النقل تسمّي ماي دريم.
- **النسخ الاحتياطي (cca925f6):** صفحة بزرين «انسخ الآن» و«استعد نسخة» (دمج). مفتاح عشوائي يُنشأ وحده في `SyncedBackupKeyStore` (نسخة متزامنة لكل مفتاح بحساب `key-<salt>` + نسخة على الجهاز `localkey-`، ومؤشر وعدّاد على الجهاز). كل ملف بمفتاح HKDF خاص (`BackupHeader.fileSalt`). النسخ تُنسخ إلى `iCloud.com.alqzan.madar2/Documents/Backups` عبر `BackupFolderDelivery` ويظهر المجلد «مدار» في تطبيق الملفات. الاستحقاقات صارت تحمل CloudDocuments؛ CloudKit يبقى مطفأ (`MadarCloudKitContainer` فارغ).
- **البناء ٨٢** في TestFlight الداخلي (انظر Verified).

### Verified

- المال: g1 ١٥/١٥ (BahwLobby ٢، MoneyHome ١١، MoneySettings ٤)، وMadarData ١٤٥.
- المذكرات: MadarCore ٢٧٦ (DiarySimilarDays ١٠)، وواجهات d1+d2 (الخمسة التي فشلت أُصلحت ونجحت)، وBahwCustomize ١١/١١.
- النقل: LegacyMoveUITests ٤ (واحد متخطى من قبل: نسخة المالك الحقيقية).
- النسخ: MadarData ١٤٧ (BackupFileKeyTests ٢)، والتكامل ١٩ (SimpleBackupTests ٤)، وواجهة الزرين، وصف «صحة مدار». مراجعة مركزة (مساعد Opus) وجدت خطرين عاليين أُصلحا في نفس الحفظ.
- الأرشيف والرفع: سجلات `Madar/Artifacts/OWNER-TestFlight-82/`.

### Differences left

- حُذفت اختبارات واجهة النسخ القديمة (كلمة المرور، المجلد، المعاينة، التصدير غير المشفر) لأن الواجهة نفسها حُذفت؛ دوال الخدمة القديمة باقية بلا واجهة.
- قائمة الاستعادة تعرض نسختين بنفس الدقيقة إن نُسخ يدويًا بعد النسخة التلقائية الأولى مباشرة.

### Not verified

- رفع iCloud Drive الفعلي وسلسلة مفاتيح iCloud على آيفون المالك (المحاكي بلا حساب iCloud، فالصفحة تقول «على هذا الجهاز»). يحتاج تجربة: نسخة على الآيفون ثم «استعد نسخة» من جهاز آخر.
- النقل الفعلي لملف ماي دريم الحقيقي على جهاز المالك.

### Next

- تجربة المالك على الآيفون: النافذة عند الفتح، واجهة المذكرات، «انقل من ماي دريم»، و«انسخ الآن» ثم ظهور «مدار» في تطبيق الملفات.

### Model/effort

- claude-opus-5-5، effort not exposed؛ المراجعة المركزة بمساعد Opus.

### Usage

- بداية الجلسة بعد التجدد: الخمس ساعات ٠٪، الأسبوعي ٦٣٪. انظر آخر قراءة في الرد الأخير.

## Handover — بحث الاقتباسات، التلميع، قراءات وقت النسخ — 2026-11-29 — Claude

### Works now

- «في اقتباساتك» في بحث المحبرة: المقاطع المظللة والحواشي في كل الكتب، تتجاهل التشكيل، الأحدث أولًا، والمطابق ملوّن؛ تراث والخاص والمحذوف خارجها؛ اللمس يفتح المقطع (`MihbaraQuoteSearch.swift`).
- «ورد اليوم بلمسة» و«أثر التأجيل بالأيام» كانا موجودين، تأكدت منهما ولم يُعادا.
- نافذة الرسائل: تظهر عند الفتح وعند الرجوع الحقيقي من الخلفية فقط، ولا تعلق «ظاهرة» إذا حجبتها ورقة أخرى.
- النسخ: «إلغاء» أثناء الاستعادة، وتتوقف إذا أُغلقت الصفحة، والتأكيد بالتقويمين، و«انسخ الآن» يقول صراحة إن تعذّر النسخ إلى iCloud.
- المذكرات: أسهم الشهر صحيحة، وسطر «يشبه يومًا» بارتفاع ٤٤ وبترتيب تقويم المذكرات، ويزول إذا حُذفت كلماته.
- النسخة الأسبوعية عند الفتح كانت تُظهر خطأ قراءة في المذكرات والقرآن («انتظر انتهاء العملية الحالية» و«تعذّرت قراءة صفحة القرآن»). الآن تنتظر الغرفة ثم تقرأ من جديد، وبطاقتا القرآن والمذكرات في البهو تبقيان على آخر قيمة.

### Verified

- MadarTests ٣٩/٣٩ (النسخ ١٦، الاقتباسات ٢، بيت المحبرة ٢١). MadarCore ٢٧٦/٢٧٦.
- UI على البناء الأخير: البهو ٢٠/٢٠، القرآن ٧/٧، المذكرات ٦/٦.
- UI على بناء سابق في نفس الطلب: المحبرة ٦٤/٦٤، المال ١٣/١٣، صفحة النسخ ١/١.
- أُضيف صف checklist رقم ٣٣.

### Differences left

- التصدير يحبس قراءات الغرف طوال مدته، والغرف الآن تتعافى وحدها. تحرير الكتابة مبكرًا تغيير في محرك النسخ يحتاج مراجعة مركزة، ولم يُعمل.

### Not verified

- لم أجرّبه على جهاز المالك، ولم يُرفع نسخ حقيقي إلى iCloud.
- لم أنتظر معالجة Apple للبناء ٨٣.

### Next

- ينتظر ملاحظات المالك على البناء ٨٣.

### Model/effort

- Claude Opus 5.5 (الجهد غير متاح)؛ مساعد للقراءة فقط في البحث عن الأخطاء.

### Usage

- قبل الأرشفة: ٤٧٪ من الخمس ساعات و٦٩٪ من الأسبوع.

## Handover — أفكار المنشور: أوامر البحث، الرسوم باللمس، معرض الصور، معرض الحالات — 2026-11-30 — Claude

### Works now

- «ابحث في مدار» يقترح «افعل»: مبلغ يفتح ورقة المصروف معبأة، «سطر …» يكتب سطر اليوم بعد إغلاق الورقة (عبر الـhandoff)، «اكتب» و«ورد»، و«سجّل» بجانب العادة الموجودة، وثلاثة أمثلة قبل الكتابة. الغرف المخفية لا تقترح شيئًا (`MadarSearchCommands.swift`).
- الرسوم تتبع الإصبع أفقيًا مع نقرة اختيار: أعمدة التحليل وأسبوع المحبرة (تمدّ اللمس)، منحنى الدورة، اتجاه العادات وسنتها، رحلة القرآن وخريطة سنته (فقاعة بالتاريخين والقيمة تختفي عند الرفع). السحب العمودي يمرّر الصفحة (`MadarChartScrub.swift`).
- صور اليوم (٢ فأكثر) معرض يُسحب في صفحة اليوم؛ اللمس يفتح العارض الموجود؛ الملحّن يختار حتى عشر صور (`DiaryPhotoPager.swift`). بطاقة «في مثل هذا اليوم» بصورة واحدة لأنها داخل صف أفقي.
- `scripts/screen-gallery.sh` (‎--only، ‎--dark، ‎--list) يلتقط ٢٦ حالة بساعة ثابتة إلى `Artifacts/gallery/<stamp>/`، و`screen-gallery-index.py` يكتب صفحة RTL. لا مدخل في التطبيق.
- نُفّذت الرسوم والصور والسكربت بمساعدين في ملفات منفصلة، وراجعتها وتحققت منها هنا.

### Verified

- MadarTests: الأوامر ٣/٣، السحب ٨/٨، معرض الصور ١/١.
- UI: بحث البهو ٢/٢، واجهة المذكرات ٤/٤، اليوم ٣/٣، المحرر ٨ (٦ نجحت و٢ متخطّاة ببوابتها القديمة)، التحليل ٥/٥ + سحب الأعمدة ١/١ (يؤكد اتجاه RTL)، المال ١٣/١٣، العادات ٢٩/٢٩، رحلة القرآن ١/١، سنته ٣/٣، هدف القراءة ١/١.

### Differences left

- لم أنظر بعيني إلى فقاعات السحب في كل رسم. شكلها واختبار المال يغطي الاتجاه فقط؛ فقاعة سنة العادات قد تعلو الشهر الذي فوقها.
- `screen-gallery.sh` لم يُشغّل كاملًا على المحاكي بعد.

### Not verified

- لم أجرّبه على جهاز المالك، ولم أنتظر معالجة Apple للبناء ٨٤.

### Next

- تشغيل `bash Madar/scripts/screen-gallery.sh` مرة كاملة ومراجعة الصفحة، وملاحظات المالك على البناء ٨٤.

### Model/effort

- Claude Opus 5.5 (الجهد غير متاح)؛ ثلاثة مستكشفين Sonnet للقراءة، ومنفّذان Opus (الرسوم والصور) ومنفّذ Sonnet (السكربت).

### Usage

- قبل الأرشفة: ٢٣٪ من الخمس ساعات و٧٣٪ من الأسبوع.

## Handover — أيقونات مدار المرسومة (منشور draw-icons) — 2026-11-30 — Claude

### Works now
- Row 46: 11 glyphs drawn on the room-icon grid (32 pt, 2.1 stroke) in `App/Resources/RoomSymbols.xcassets`: `MadarMihbara`/`MadarMihbaraSelected` (inkwell and reed pen), `MadarMoney`/`MadarMoneySelected` (stacked dinars), `MadarTasbih`, `MadarRahl`, `MadarFasting`, `MadarQiyam`, `MadarAyah`, `MadarHizb`, `MadarJuz`.
- The money and Mihbara tabs, lobby blocks, room intro, lobby suggestions, settings, widget-maker rows, the Mihbara lock-screen widget and the money widget label use them; settings room rows use each room's own glyph (`SettingsHome.rowLabel` now draws through `MadarGlyph`).
- `HabitNameGlyph`: أذكار/تسبيح/استغفار → beads; حفظ/مراجعة/تلاوة/قرآن/ورد → mushaf on a rahl; صيام → crescent and star; قيام/وتر/تهجد → crescent in an arch; قراءة كتاب/مذاكرة stay `book`. The habit ring draws a `Madar*` name glyph as an image (`HabitsRoomAnalysis`).
- Quran index unit buttons use the ayah rosette, hizb star and mushaf-with-ribbon; search commands use the money and Quran glyphs.
- Before/after file sent to the owner: `Madar/Artifacts/icons-20261130/icons-before-after.html` (real SF Symbol renders next to the new glyphs, plus the lobby after the change).

### Verified
- Simulator build; `MadarTests/MadarGlyphTests` 2/2 (new) and `MadarSearchCommandsTests` 3/3.
- UI: `QuranIndexUITests` 2/2, `BahwCustomizeUITests` 11/11, `BahwLobbyUITests` 21 (one failure, `testMoneySuggestionOpensBankMessages`, passed when re-run alone and at baseline).
- Smoke on the habits showcase fixture: tab bar, lobby money block and habits room drawn correctly.

### Differences left
- `FoundationUITests`: `test_M1T04_QuietHoursSettings`, `testTourCanRestartFromSettingsAndContinueThroughRooms`, `test_M0S2_RU3_CustomizationPlurals` and `test_M0T17_LeanFoundationCityNumeralsResetUndoAndRelaunch` fail on the baseline build without this change too (settings-search rows not hittable at line 719; the tour does not find `diary-all-memories`). They predate this request. Fix them next.
- Control Center's Mihbara control keeps `books.vertical` (controls need a symbol image, not an SVG image set).

### Not verified
- The settings page and Quran index were not looked at by eye (taps during transitions did not open settings).
- An Arabic habit name could not be typed on the simulator; the name glyphs are covered by the test only.
- `MihbaraHomeUITests` and `HabitsUITests` were not re-run (their only change is a glyph).
- Owner device; Apple processing not awaited.

### Next
- Fix the four pre-existing `FoundationUITests` failures.
- Act on the owner's feedback on the icons.

### Model/effort
claude-opus-5-5, effort not exposed.

### Usage
5-hour 3%, weekly 76% before the archive.
