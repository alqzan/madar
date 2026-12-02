## Handover — إقفال المتوقف، أيقونة المحبرة كتب، قراءات المال والمحبرة عند الإقلاع — 2026-11-30 — Claude

### Works now
- Tour: the diary step tells the iPhone flow as it really is: today's page, «المزيد» → «اقرأ», past days in «كل الذكريات».
- Diary on iPhone: with nothing written on this date in earlier years, «كل الذكريات» still shows. Before, there was no way to reach past days.
- Mihbara glyph: a shelf of books (two upright, one leaning), outline and filled forms, everywhere the inkwell was. The owner asked for it mid-request.
- Money room right after launch: it opens with its data. Its reads now wait only for a user write or a backup (`AppSession.roomReadBlocked`), not for notification bookkeeping. It reopens itself when a backup ends. The category seed no longer raises «مدار يحدّث مخزن البيانات».
- Mihbara shelf: it waits for the launch backup instead of showing a read error.
- Screen gallery: it waits 6 s per state (`GALLERY_SETTLE`, using the new `SMOKE_SETTLE` in verify-smoke). The full run captures 26 of 26 states.

### Verified
- UI: tour test 1/1; MoneyHomeUITests 13/13; MoneyAnalysisUITests 6/6; Mihbara read-retry and goal tests 2/2. Run earlier in this request: HabitsUITests 29/29, DiaryFront 4/4, DiaryToday 3/3, lobby search commands 1/1, MihbaraHomeUITests 63/64.
- Integration: MadarGlyphTests 2/2.
- Smoke: Money showcase opens with its data and no alert, checked in the simulator. Gallery: 26 of 26 states captured and reviewed by eye.

### Differences left
- Settings-search tests fail on a hittable check while a real tap works (blocker on board row 47): the plurals, lean-foundation and quiet-hours tests.
- `testEnglishWordCardSavesItsContextAndOnlyOffersSupportedTranslation`: after a relaunch, a long press selects eight words instead of the saved word (row 47).
- Launch notification bookkeeping holds a writer for over a minute on a fresh simulator store. Rooms no longer wait on it; why it takes so long is not yet looked at.

### Not verified
- Chart scrub bubbles on screen: they show only while the finger is down.
- Owner iPhone; dark-mode gallery.

### Next
- Fix the settings-search helper or rewrite the three tests.
- Check by hand whether a long press in the Mihbara reader selects a phrase after a relaunch.
- Find what keeps the notification writer open at launch.

### Model/effort
claude-opus-5-5, effort not exposed.

### Usage
5-hour 22% used, weekly 78% used, at the last check.
