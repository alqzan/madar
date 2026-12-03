# Archived handover (moved 3 Dec 2026)

## Handover — «صلح كل شي»: اختبارات الإعدادات، كلمة المحبرة، فقاعة الدورة، البناء ٨٧ — 2026-11-30 — Claude

### Works now
- Mihbara reader: when the word card or a footnote opens, the header and footer give way to an empty space of the same measured height. Before, removing them resized the page under a fresh long press, and the selection stretched from one word to a phrase. Taps on a fresh selection no longer toggle the focus chrome.
- Money cycle chart: the bubble says «يوم قادم» for a day not yet reached, instead of a zero spent. A thin line marks the scrubbed day, drawn in physical coordinates so it sits under the bubble in RTL.
- Settings-search UI tests: they scroll until the row is really on screen (above the tab bar) and tap it by coordinate. A hidden room's UIKit view kept `isHittable` false although a real tap worked.
- The notification writer that looked stuck at launch did not reproduce. Timed logs showed drain, notification access and user writes all back to zero within about 2 s. Logs removed.

### Verified
- UI: FoundationUITests 18/19 (1 skipped, existing); MihbaraHomeUITests 62/64 in the full run, then after the reader fix the two failures plus the word-reopen test 3/3; MoneyHomeUITests 13/13.
- Integration: MadarChartScrubTests 8/8.
- Simulator: the cycle bubble was recorded while scrubbing («صرفت ١١٠» on a past day, «يوم قادم» on a future one, both calendars, the line under the bubble). Money showcase smoke.

### Differences left
- None known from row 47.

### Not verified
- Owner iPhone; the Shortcuts bank automation on a real device with real bank messages.

### Next
- The owner's notes on build 87, and the Shortcuts setup result from «تحقق من الوصول».

### Model/effort
claude-opus-5-5, effort not exposed.

### Usage
5-hour 22% used, weekly 82% used, before archiving.

