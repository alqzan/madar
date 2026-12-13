# Archived handovers — December 2026

## Handover — توحيد بيئة اختبار مدار ومرسى — 2026-12-06 — Codex

**Works now.** إعدادات البناء المحلي وسكربتا التشغيل والرابط العميق يشيران إلى آيفون وآيباد مرسى على iOS 27.2. اختبارات المشروعين تُشغّل بالتتابع عند استخدام المحاكيات المشتركة. الحد الأدنى للتثبيت ما زال iOS 27.0.

**Verified.** Xcode 27.2 بنى مدار بنجاح. شغّل `verify-smoke.sh` الترحيب بمخزن تجريبي معزول على الآيفون والآيباد (٢ من ٢). محاولة الآيباد الأولى انتهت عند شاشة البدء أثناء بطء إقلاع المحاكي، ونجحت بعد اكتمال إقلاعه. الأدلة في `Madar/Artifacts/verify/smoke-20261206-234035.png` و`smoke-20261206-234700.png`. مرّت فحوص صياغة السكربتات و`git diff --check` ومطابقة ملفَي البروتوكول.

**Differences left.** أُزيلت حزمة iOS 27.0 وأربع ساعات غير مقترنة لم تحتوِ على بيانات تطبيق. بقيت حاويات آيفون وآيباد مدار القديمين ومحاكي مرسى الاحتياطي، وكذلك ساعة Ultra المقترنة وبيئة watchOS 27.2. تشغيل محاكيَي مدار القديمين يتطلب إعادة تثبيت iOS 27.0. المساحة المتاحة المقاسة زادت نحو ٩ جيجابايت أثناء إزالة حزمة iOS 27.0.

**Not verified.** لم تُشغّل حزمة UI الكاملة أو رابط الإعدادات البارد على البيئة المشتركة. لم تتغير ملفات التطبيق في هذا الطلب.

**Next.** استخدم الزوج المعتمد في التحقق المعتاد. حسم حذف الأجهزة التي تحمل مخازن يحتاج قرارًا مستقلًا بشأن بياناتها.

**Model/effort.** غير معروض. **Usage.** المتبقي ٦٥٪ من حد الخمس ساعات و٨٣٪ من الأسبوعي وقت التحقق.

## Handover — مزامنة الوسائط (طبقة iCloud Drive) وتسليم لكوديكس — 2026-12-06 — Claude

**Works now.** `MediaCloudTier` (`Packages/MadarData/.../MediaCloudTier.swift`): مجلد `MediaFiles/<aa>/<sha256>` في حاوية iCloud Drive بنفس تخطيط المخزن المحلي. كل ملف يتبنّاه الجهاز يُرفع إليه (طابور واحد)، والملف المفقود محليًا الموجود هناك يُنزَّل عند فتحه (`Media.fileURL` يطلب التنزيل ثم يرسل `MediaFileStore.didReceiveFile`، و`AppSyncService` يحدّث الواجهة بعد ١٫٥ ث)، و`Media.isWaitingForCloud` لعرض «يُنزَّل من iCloud» بدل «مفقود» (الواجهة لم تُربَط به بعد). لا جهاز يحذف من المجلد المشترك أبدًا. النسخة الاحتياطية v3 تكتب صفًا ملفّيًا موجودًا في iCloud فقط كما هو بلا كائن (بدل كتابته «مفقودًا»)، والتحقق يقبل صفًا بلا كائن، والتصدير المفتوح ينزّل الملف قبل الاستسلام. `AppMediaCloud` يشغّل الطبقة عند التشغيل وعند تفعيل المزامنة ويوقفها عند إيقافها. صلاحيات `CloudDocuments` والحاوية أُضيفت لـ`MadarMac-CloudKit.entitlements`. أُصلح كسر قديم في بناء الماك (`ImageRenderer.uiImage` في `QuranHomeSessionFlow` ← `cgImage`).

**Verified.** `swift test --filter "MediaCloudTierTests|MediaFileBackupTests"` في MadarData: ٢٢ اختبارًا نجحت (٦ جديدة: الرفع عند التبنّي، مرحلة اللحاق، جلب جهاز آخر، رفض ملف لا يطابق تجزئته، الكنس لا يمس المشترك، نسخة احتياطية لصف سحابي فقط واسترجاعه). بناء iOS Simulator عام نجح (قبل إصلاح `cgImage`)، وبناء macOS عام نجح بعده، كلاهما `CODE_SIGNING_ALLOWED=NO`.

**تحديث لاحق في اليوم نفسه (Claude).** سُجّل الماك في بوابة المطورين بمنصة macOS (كان مسجّلًا خطأً كـ«iPod» لأن النموذج بقي على المنصة الافتراضية؛ الجهاز الثاني في القائمة ما زال بالنوع الخطأ ولا يمكن تعديله أو حذفه، يمكن تعطيله فقط). بعدها نجحت أرشفة الماك بصلاحيات CloudKit وCloudDocuments وiCloud (`Artifacts/OWNER-TestFlight-Mac-94/MadarMac.xcarchive`)، ورفضها التصدير أولًا بسبب أيقونة ناقصة؛ أُضيفت مقاسات `mac` إلى `AppIcon.appiconset` (من الأيقونة نفسها، مربعة بلا تدوير ماك) و`ASSETCATALOG_COMPILER_APPICON_NAME` لهدف الماك. **رُفع Mac 0.1.0 (94) إلى TestFlight الداخلي في ٦ ديسمبر ٢٣:٤٤ بتوقيت الرياض** (`upload.log`: «Upload succeeded»؛ المعالجة لم تُنتظر ولم يتأكد توفره في TestFlight). **بقي:** (أ) بناء الآيفون الذي يحمل CloudKit (`make cloud-device` أو أرشفة بـ`MADAR_CLOUDKIT_CONTAINER` و`App/Madar-CloudKit.entitlements`) لأن بناء الآيفون ٩٣ بلا CloudKit، وحتى يُرفع لا تعمل المزامنة من جهة الآيفون؛ (ب) نشر مخطط CloudKit للإنتاج (بتأكيد المالك) لأن TestFlight يتصل بالإنتاج؛ (ج) لم تُجرَّب مزامنة فعلية بين جهازين، ولا يُزعم أنها تعمل؛ (د) فقرة التسجيل التالية قديمة الآن. **السبب الحقيقي وُجد لاحقًا: مساحة iCloud ممتلئة.** تشغيل المخطط عبر `open -n --env … --stdout` (لا الملف التنفيذي مباشرة) أظهر خطأ CloudKit صريحًا `Quota Exceeded (25/2035)` على كل سجل، و`brctl quota` يقول «0 bytes of quota remaining in personal account». أي أن حساب iCloud ليس فيه مساحة: لا تعمل المزامنة ولا نسخ iCloud Drive الاحتياطية ولا طبقة الوسائط (٩٢ جيجا مضغوطة تحتاج عشرات الجيجات). على المالك تفريغ مساحة أو رفع الخطة قبل أي خطوة أخرى، ثم يعاد تشغيل المخطط (`open -W -n --env MADAR_CLOUDKIT_SCHEMA_INIT=1 --stdout <file> DerivedData/Build/Products/Debug/Madar.app` بعد بناء الماك بصلاحيات CloudKit). الفقرة التالية (المهلة) كانت أول عَرَض لهذا السبب.
**مخطط التطوير لم يُنشأ:** بُني الماك (تصحيح التوقيع بعد تسجيل الجهاز) وشُغّل بـ`MADAR_CLOUDKIT_SCHEMA_INIT=1` مرتين فكان الجواب نفسه `MADAR_SCHEMA_FAILED … Failed to initialize CloudKit schema because the requests timed out (a 30s wait failed)`، والماك فيه iCloud Drive يعمل. فُحص في المتصفح (بدخول المالك): حاوية `iCloud.com.alqzan.madar2` موجودة في Identifiers وفي CloudKit Console (Development)، ولم أتحقق من خلو أنواع السجلات. المحاولتان المسموحتان استُنفدتا؛ الخطوة التالية: تجربة التشغيل من Xcode (زر Run مع المتغير) أو من الآيفون (`MadarApp.swift` فيه المسار نفسه)، وقراءة `Logs` في CloudKit Console، وفحص أن حساب iCloud في إعدادات الماك يسمح لـ«مدار» بـiCloud (System Settings ← Apple Account ← iCloud ← Apps Using iCloud)، ثم نشر المخطط للإنتاج بتأكيد المالك.

**Differences left / blockers (فُحصت حيًا، حالة الصباح).** (١) `make cloud-mac` يفشل: «Your team has no devices… No profiles for com.alqzan.madar2 … Mac App Development». التسجيل التلقائي من سطر الأوامر مرفوض («Device MacBook Air isn't registered»). أرشفة الماك بتوقيع iCloud مرفوضة بلا ملف: مع `CODE_SIGN_IDENTITY=-` («requires a provisioning profile») ومع `Apple Distribution` («conflicting provisioning settings»). المحاولتان المسموحتان استُنفدتا. **الحل: يسجّل المالك هذا الماك** (UDID أعلاه) في بوابة المطورين ← Devices، ثم يعاد `make cloud-mac` ثم الأرشفة والرفع بملف `Artifacts/OWNER-TestFlight-Mac-94/ExportOptions.plist`. (٢) لم تُرفع نسخة ماك ولا آيفون؛ رقم البناء ٩٤ محجوز في `project.yml` ولم يُستعمل. (٣) سكربت `verify-and-upload.sh` للآيفون يرفض `CloudKit`/`aps-environment` في التوقيع: يلزم نسخة منه للماك (والآيفون عند تفعيل المزامنة). (٤) لا مزامنة صفوف حقيقية بعد: مخطط CloudKit غير منشور للإنتاج (يؤكّده المالك قبل النقر)، ومرآة الصفوف لم تعمل على iCloud حقيقي.

**Not verified.** سلوك `ubiquitousItemDownloadingStatus` والتنزيل عند الطلب على iCloud Drive حقيقي (الاختبارات تستعمل مجلدًا عاديًا)؛ مراجعة مركّزة لمسارات الحذف (مطلوبة بالبروتوكول ولم تُجرَ؛ التصميم لا يحذف من المشترك)؛ ربط واجهة الصور بـ`isWaitingForCloud`؛ ضغط الصور والفيديو لاستيراد الـ٩٢ جيجا لم يُجرَّب على الملف.

**أضيف ٧ ديسمبر:** ضغط المقاطع صار ٧٢٠ (انظر صف القرارات ٢٠٢٦-١٢-٠٧) والتعديل غير مرفوع: الماك ٩٤ على TestFlight ما زال بقاعدة ١٠٨٠، فيلزم بناء ٩٥ (ماك، وآيفون عند تفعيل المزامنة) قبل استيراد Day One؛ وقياس حجم وجودة ٧٢٠ على فيديو حقيقي لم يُجرَ.

**Next (Codex).** ١) بعد تسجيل الماك: `make cloud-mac CLOUDKIT_OWNER_AUTHORIZED=YES TEAM=V8YZL4R65K`، ثم أرشفة الماك بالصلاحيات نفسها ورفع بناء ٩٤ (نسخة من `verify-and-upload.sh` تسمح بـCloudKit). ٢) مراجعة مركّزة (Opus) لمسارات الحذف في `MediaFileStore.sweep` والنسخ الاحتياطي. ٣) ربط عرض «يُنزَّل من iCloud» في معرض صور المذكرات وصفحة اليوم. ٤) تجربة مخزنين تجريبيين على بيئة التطوير مع أحداث رفع واستقبال حقيقية في السجل. ٥) نشر المخطط للإنتاج بتأكيد المالك، ثم الآيفون أولًا ثم استيراد الـ٩٢ جيجا على الماك (لا يستورد المالك قبل ذلك).

**Model/effort.** claude-sonnet-5-5، المجهود غير معروض. **Usage.** الأسبوعي ٩٤٪ عند الفحص الأخير (٦ ديسمبر)، ويتجدد ٨ ديسمبر ٠٣:٠٠ UTC.

## Handover — «تعذّر فتح مدار» (خمس مخالفات في ترحيل V20، إصلاح عاجل) — 2026-12-05 — Claude

### Works now

- **السبب:** أول فتح لمخزن V20 يرحّل V19 ويتحقق من **كل** صف (حتى المحذوف) مقابل القاموس، ويتوقف عند أول مخالف. وجدنا ثلاثة قيم كتبها التطبيق نفسه ولا يسردها القاموس: `ImportLink.source="goodreads"` و`ImportBatch.status="applied"` (استيراد Goodreads، بناء ٩٢) ثم **`PrayerLog.source="system"`** (دالة حذف سجلات الصلاة `scrubContent` تختم به كل سجل صلاة محذوف، فكل سجلات صلاتك المحذوفة تحمله). ظهر الثالث في بناء ٩٢ بنص «`invalidValue("source")`» من زر النسخ. المخزن لم يتغيّر في أي محاولة لأن المؤشر لا ينتقل إلا بعد النجاح: بياناتك سليمة.
- **الإصلاح (بناء ٩٣):** القاموس (نسختاه المتطابقتان) يقبل `goodreads`، و`applied` قديمة للدفعة، و`system` و`shortcut` و`spotlight` لمصدر سجل الصلاة (الأخيران يختمهما معالج السجل من `CommandSource`). استيراد Goodreads يكتب `done`.
- **مخالفتان أخريان وجدهما تدقيق Opus (بقراءة الكود وأكدتُهما بتجربة):** خلل في المدقّق نفسه: كل مصفوفة `HabitPolicy.weekdays`/`restWeekdays` (حتى الفارغة) كانت تُرفض لأن قائمة الكلمات تُطبَّق على الحقل كله، فكل عادة أسبوعية تمنع الفتح والنسخ الاحتياطي؛ والقيمة `abstain` («عادة تركتها») لـ `HabitPolicy.measure` غير مسرودة. المدقّق صار يفحص عناصر المصفوفة، والقاموس يسرد `abstain`.
- **تشخيص كامل:** ترحيل V20 يجمع **كل** المخالفات ويذكرها مجمّعة (`PrayerLog.source=system ×٣٢٠; …`: النموذج والحقل والكلمة المخالفة، بلا نصوص حرة) في الخطأ الذي ينسخه زر «انسخ تفاصيل الخطأ»، فلو بقيت مخالفة أخرى نعرفها كلها بجولة واحدة.
- لا تحذف التطبيق ولا تعيد تثبيته.

### Verified

- `PrayerSourceMigrationTests` (٤) و`GoodreadsRowsMigrationTests` (٢): مخازن V19 فيها صفوف Goodreads وقبور صلاة مصدرها system/shortcut/spotlight تُفتح عبر `ManagedDataStore`؛ **تفشل بدون إصلاح القاموس بالخطأ نفسه** (`3 rows: PrayerLog.source=system ×1; …`) وتمر معه؛ اختبار يشغّل الكاتب الحقيقي `removeAllPrayerRecords` ثم يتحقق من الناتج بالقاموس. MadarData ١٨٦/١٨٦ (اختبارات `HabitPolicyValidationTests` الثلاثة تفشل دون الإصلاح بـ `HabitPolicy.weekdays=? ×2; measure=abstain ×1`)، MadarCommands ٣٦٠/٣٦٠، بناء التطبيق، ودخان `verify-smoke.sh`.
- فحص ثابت يترجم أنواع `enum` النصية في الكود ويقارنها بقيم القاموس (لا كتابات حرفية فقط): لا مخالفة أخرى مخزّنة غير المذكورة.

### Differences left / Not verified

- لم أفتح مخزن جوالك الحقيقي (لا وصول لحاوية TestFlight). إن بقيت الشاشة فانسخ «تفاصيل الخطأ»: ستسرد كل المخالفات.
- التحقق يبقى صارمًا (أي قيمة خارج القاموس تمنع الفتح)، وتصدير النسخة الاحتياطية يتحقق من الصفوف نفسها. لم أخفّفه؛ تخفيفه (فتح التطبيق مع إبقاء الصف) قرار للمالك ويحتاج مراجعة مركّزة.

### Next

- بعد وصول بناء ٩٣: افتح التطبيق وأخبرني.

### Model/effort

- claude-sonnet-5-5، المستوى غير مكشوف. Usage: not exposed.

## Handover — iCloud sync: schema deployed to Production — 2026-12-10 — Claude

**Works now.** The iCloud quota is freed (38 GB). The Development schema is created (`MADAR_SCHEMA_OK`). A debug two-store trial (`MADAR_CLOUDKIT_SYNC_TRIAL=1`, `MadarCloudSyncTrial`) wrote a sample record in one store; a fresh empty store pulled it from CloudKit in 33 s and the deletion in 16 s, with real import/export events. **Owner confirmed (10 Dec) and the schema was deployed to Production** (CloudKit Console, 61 record types, only Create/Modify, no deletes; Production lists all 61). Builds 95 (iPhone + Mac, uploaded 7 Dec) already carry CloudKit/iCloud entitlements; no new upload was needed.
**Not verified.** Real sync between the iPhone and the Mac on Production (push delivery, media tier, large media). The iPhone must switch «مزامنة iCloud» on first (takes a safety backup), then the Mac; only then the 92 GB Day One import.
**Later the same day (10 Dec).** Cloud badge (`SyncCloudBadge`): a cloud picture in the lobby button row and the Mac toolbar (hidden while sync is off): synced / syncing / problem with the reason and last time; `MADAR_SYNC_BADGE_PREVIEW=synced|syncing|problem` previews it in debug. Build 96 (iPhone + Mac) archived and uploaded (`Artifacts/OWNER-TestFlight-96`, «Upload succeeded» ×2; processing not awaited). **Speed finding:** in the live two-store trial (`MADAR_CLOUDKIT_SYNC_TRIAL_LIVE=1`) CloudKit exported the write in ~1 s but the second store imported it only after ~55 s, and both stores imported at the same instant: the delay is CloudKit's import trigger (push), not app code (app-side handling is < 2 s). The in-process trial is not a faithful proxy for two real devices; the true latency needs the iPhone + Mac pair on build 96. No in-app lever to force an import was found (no public API); the next step if it is slow on real devices is to measure there and consider rebinding the mirror on foreground. Production telemetry on 10 Dec showed only 2 requests (6 Dec): no device had synced to Production yet.
**Compression (10 Dec, owner: modest photos, high video compression).** Day One import defaults: photos 1280 px / JPEG 0.60 (kept when ≤ 1280 px and ≤ 200 kB), videos 540p H.264 at 1.5 Mbit/s; new imports only. Owner's Day One ZIP is on an external drive: the import reads the ZIP in place through a security-scoped URL (no copy to the Mac); the drive must stay plugged in while importing/resuming. Build 97 (iPhone + Mac). Owner confirmed sync between iPhone and Mac works and data arrives immediately.
**Next.** Owner enables sync on the iPhone, then the Mac; check records appear in CloudKit Console → Production → Records, and read the in-app sync status.
