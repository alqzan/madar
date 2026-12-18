#if DEBUG
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import AVFoundation
import SwiftData
import CryptoKit
import MadarCore
import MadarData
import MadarDesign

extension AppSession {
    func prepareDiaryHomeFixture(group: URL) throws {
        let env = ProcessInfo.processInfo.environment
        guard let variant = env["MADAR_UI_DIARY_FIXTURE"], ["home", "photoMemories", "empty", "echoes", "margin", "welcome", "restored", "today", "editor", "editBackground", "timelineGroups", "entryRoute", "return", "travel", "travelMonthBoundary", "travelClock", "letters", "lettersRoutes",  "periods", "audioOnlyYear", "photos", "lookback", "readingMedia"].contains(variant), let id = env["MADAR_UI_STORE_ID"],
              group.lastPathComponent == id, group.deletingLastPathComponent().lastPathComponent == "UITestStores" else { return }
        selectedTab = "notes"
        let context = ModelContext(container)
        guard !(try context.fetch(FetchDescriptor<DeviceSetting>())).contains(where: { $0.key == "sys.diaryFixture" }) else { return }
        let settings = try SettingsStore(context: context)
        let dayStart = env["MADAR_UI_DIARY_DAY_BOUNDARY_HARNESS"] == "1" ? "fajr" : "midnight"
        _ = try settings.stage(["core.dayStart": .string(dayStart)])
        for key in ["sys.onboardingCompleted", "sys.diaryFixture"] { let row = DeviceSetting(); row.key = key; row.valueJSON = Data("true".utf8); context.insert(row) }
        if variant != "welcome" && variant != "restored" { let marker = DeviceSetting(); marker.key = "sys.diaryWelcomeSeen"; marker.valueJSON = Data("true".utf8); context.insert(marker) }
        if variant == "restored" {
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh)
            let day = try GregorianDay(year: today.year - 1, month: today.month, day: today.day)
            let missing = Media(); missing.kind = "photo"; missing.contentType = "image/jpeg"; missing.state = "missing"; context.insert(missing)
            let photo = Entry(); photo.dayKey = day.description; photo.source = "dayOne"; photo.dayPolicy = "legacy@0"
            photo.text = ""; photo.eventAt = day.date(in: .riyadh); photo.attachmentMediaIDs = [missing.id]; context.insert(photo)
            let text = Entry(); text.dayKey = day.description; text.source = "dayOne"; text.dayPolicy = "legacy@0"
            text.text = "ذكرى مستوردة بقيت بتاريخها"; text.eventAt = photo.eventAt.addingTimeInterval(60); context.insert(text)
            let page = DayPage(); page.dayKey = day.description; page.origin = "dayOne"; context.insert(page)
            try context.save(); return
        }
        if variant == "editBackground" {
            let now = prayerUITestClock(.now), today = GregorianDay.containing(now, in: .riyadh)
            let line = Entry(); line.dayKey = today.description; line.text = "**نص منسق**"; line.textFormat = "markdown"
            line.eventAt = today.date(in: .riyadh).addingTimeInterval(8 * 3600); line.tzID = "Asia/Riyadh"; line.dayPolicy = "midnight@1"
            context.insert(line)
            let draft = SessionDraft(); draft.kind = "diary.text"; draft.dayKey = today.description; draft.startedAt = now; draft.updatedAt = now
            draft.provisionalJSON = try JSONEncoder().encode("مسودة مستقلة")
            draft.portionJSON = try JSONEncoder().encode(["day": "today", "writingDayKey": today.description])
            context.insert(draft)
            try context.save(); return
        }
        if variant == "echoes" || variant == "margin" { _ = try settings.stage(["notes.homeShape": .string(variant)]) }
        if variant == "letters" || variant == "lettersRoutes" {
            // N04: one letter due since yesterday, and one sealed today.
            let now=prayerUITestClock(.now),today=GregorianDay.containing(now,in:.riyadh)
            let due=Letter();due.id=UUID(uuidString:"33333333-3333-4333-8333-333333333331")!;due.text="أرجو أن تكون أخفّ مما كنت يوم كتبتها.";due.triggerKind="date";due.triggerValue=today.adding(days:-1).description;due.openAt=today.adding(days:-1).date(in:.riyadh);due.createdAt=now.addingTimeInterval(-40*86400);context.insert(due)
            let sealed=Letter();sealed.id=UUID(uuidString:"33333333-3333-4333-8333-333333333332")!;sealed.text="لا تُقرأ قبل وقتها";sealed.triggerKind="date";sealed.triggerValue=today.adding(days:60).description;sealed.createdAt=now.addingTimeInterval(-3600);context.insert(sealed)
            if variant == "lettersRoutes" {
                let orphan=Letter();orphan.id=UUID(uuidString:"33333333-3333-4333-8333-333333333333")!;orphan.text="رسالة فقدت مشروعها";orphan.triggerKind="projectFinished";orphan.triggerTargetID=UUID(uuidString:"55555555-5555-4555-8555-555555555551")!;orphan.createdAt=now.addingTimeInterval(-1800);context.insert(orphan)
            }
            let row=Entry();row.dayKey=today.description;row.text="دهنّا غرفة البيت الصغيرة.";row.eventAt=now.addingTimeInterval(-2*3600);row.tzID="Asia/Riyadh";row.dayPolicy="midnight@1";context.insert(row)
            try context.save();return
        }
        if variant == "entryRoute" {
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh)
            let row = Entry(); row.id = UUID(uuidString: "44444444-4444-4444-8444-444444440001")!
            row.dayKey = today.description; row.text = "سطر اختبار رابط اليوميات"; row.eventAt = today.date(in: .riyadh).addingTimeInterval(12 * 3600)
            row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.source = "native"
            context.insert(row)
            let second = Entry(); second.id = UUID(uuidString: "44444444-4444-4444-8444-444444440002")!
            second.dayKey = today.description; second.text = "السطر الثاني في اليوم نفسه"; second.eventAt = today.date(in: .riyadh).addingTimeInterval(13 * 3600)
            second.tzID = "Asia/Riyadh"; second.dayPolicy = "midnight@1"; second.source = "native"
            context.insert(second); try context.save(); return
        }
        if variant == "travel" {
            // A shared Trip as Prayer's explicit arrival would store it: Istanbul since yesterday; no homeKm, so distance is derived.
            let now=prayerUITestClock(.now),istanbul=TimeZone(identifier:"Europe/Istanbul")!,trip=Trip()
            trip.city="إسطنبول";trip.country="TR";trip.lat=41.0082;trip.lon=28.9784;trip.tzID="Europe/Istanbul";trip.mode="manual";trip.start=now.addingTimeInterval(-26*3600);context.insert(trip)
            // A past trip already returned from: five nights in Cairo, so the calendar frames them and the return day folds the envelope.
            let cairo=Trip();cairo.city="القاهرة";cairo.country="EG";cairo.lat=30.0444;cairo.lon=31.2357;cairo.tzID="Africa/Cairo";cairo.mode="manual"
            cairo.start=now.addingTimeInterval(-20*86400);cairo.end=now.addingTimeInterval(-15*86400);context.insert(cairo)
            let today=GregorianDay.containing(now,in:istanbul),base=today.date(in:istanbul)
            let prayer=PrayerLog();prayer.dayKey=today.description;prayer.prayer="fajr";prayer.status="jamaah";prayer.eventAt=base.addingTimeInterval(5*3600+52*60);prayer.tzID="Europe/Istanbul";context.insert(prayer)
            for (minutes,text) in [(370,"أول فجر في إسطنبول. الأذان من ثلاثة مساجد في وقت واحد."),(840,"الجو بارد، والشاي في كل زاوية. تعبنا من المشي وجلسنا عند البحر.")] {
                let row=Entry();row.dayKey=today.description;row.text=text;row.eventAt=base.addingTimeInterval(Double(minutes)*60);row.tzID="Europe/Istanbul";row.dayPolicy="midnight@1";context.insert(row)
            }
            let media=Media();media.kind="photo";media.contentType="image/jpeg";media.data=Self.diaryFixturePhoto(variant:2);media.sizeBytes=media.data?.count ?? 0;context.insert(media)
            let photo=Entry();photo.dayKey=today.description;photo.text="البحر من جسر غلطة.";photo.attachmentMediaIDs=[media.id];photo.eventAt=base.addingTimeInterval(870*60);photo.tzID="Europe/Istanbul";photo.dayPolicy="midnight@1";context.insert(photo)
            try context.save();return
        }
        if variant == "travelMonthBoundary" {
            let istanbul = TimeZone(identifier: "Europe/Istanbul")!
            let arrival = try GregorianDay("2026-09-30")
            let departure = try GregorianDay("2026-10-02")
            let trip = Trip(); trip.id = StableIdentity.uuid(for: "bahw-month-boundary-trip")
            trip.city = "إسطنبول"; trip.country = "TR"; trip.lat = 41.0082; trip.lon = 28.9784
            trip.tzID = istanbul.identifier; trip.mode = "manual"
            trip.start = arrival.date(in: istanbul).addingTimeInterval(12 * 3600)
            trip.end = departure.date(in: .riyadh).addingTimeInterval(12 * 3600)
            context.insert(trip); try context.save(); return
        }
        if variant == "travelClock" {
            let now = prayerUITestClock(.now), london = TimeZone(identifier: "Europe/London")!
            let trip = Trip(); trip.city = "لندن"; trip.country = "GB"; trip.lat = 51.5074; trip.lon = -0.1278
            trip.tzID = london.identifier; trip.mode = "manual"; trip.start = now.addingTimeInterval(-24 * 60 * 60)
            context.insert(trip)
            let day = GregorianDay.containing(now, in: london)
            let row = Entry(); row.dayKey = day.description; row.text = "سطر وقت الرحلة"; row.eventAt = now
            row.tzID = london.identifier; row.dayPolicy = "midnight@1"; context.insert(row)
            try context.save(); return
        }
        if variant == "photos" {
            // Today with three photos and one the import did not carry, for the photo gallery (owner, 30 Nov 2026).
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh), base = today.date(in: .riyadh)
            for (index, caption) in ["بداية المشي على الكورنيش.", "قارب قرب الشاطئ.", "الغروب في نهاية المشي."].enumerated() {
                let row = Entry(); row.dayKey = today.description; row.text = caption
                row.eventAt = base.addingTimeInterval(Double(9 + index) * 3600)
                row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.source = "native"
                let n = index + 1
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"
                media.data = n == 1 && env["MADAR_UI_DIARY_UNREADABLE_PHOTO"] == "1" ? Data([0, 1, 2]) : Self.diaryFixturePhoto(variant: n)
                media.sizeBytes = media.data?.count ?? 0
                context.insert(media); row.attachmentMediaIDs.append(media.id)
                if index == 0 {
                    let missing = Media(); missing.kind = "photo"; missing.contentType = "image/jpeg"; missing.state = "missing"
                    context.insert(missing); row.attachmentMediaIDs.append(missing.id)
                }
                context.insert(row)
            }
            try context.save(); return
        }
        if variant == "return" {
            let day=GregorianDay.containing(prayerUITestClock(.now),in:.riyadh).adding(days:-5),row=Entry();row.dayKey=day.description;row.text="آخر سطر محفوظ قبل الانقطاع";row.tzID="Asia/Riyadh";row.eventAt=day.date(in:.riyadh).addingTimeInterval(12*3600);context.insert(row);try context.save();return
        }
        if variant == "periods" {
            // Lines across the day (midnight day start): before Fajr to after Isha, a prayer log for the review, and yesterday's photo page for the calendar.
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh), base = today.date(in: .riyadh)
            for (minutes, text) in [(180, "استيقظت قبل الفجر."), (330, "جلست بعد الفجر قليلًا."), (480, "قهوة الضحى."), (780, "غداء مع العائلة."), (960, "مشوار بعد العصر."), (1080, "جلسة بعد المغرب."), (1260, "ختمت اليوم بهدوء.")] {
                let row = Entry(); row.dayKey = today.description; row.text = text; row.eventAt = base.addingTimeInterval(Double(minutes) * 60)
                row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.source = "native"; context.insert(row)
            }
            let prayer = PrayerLog(); prayer.dayKey = today.description; prayer.prayer = "fajr"; prayer.status = "jamaah"; prayer.eventAt = base.addingTimeInterval(4.6 * 3600); context.insert(prayer)
            let yesterday = today.adding(days: -1), photoPage = DayPage(); photoPage.dayKey = yesterday.description
            let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: 1); media.sizeBytes = media.data?.count ?? 0
            context.insert(media); photoPage.photoMediaID = media.id; context.insert(photoPage)
            for (age, text) in [(1, "يوم أمس فيه صورة."), (3, "يوم قبل ثلاثة أيام.")] {
                let day = today.adding(days: -age), row = Entry(); row.dayKey = day.description; row.text = text
                row.eventAt = day.date(in: .riyadh).addingTimeInterval(10 * 3600); row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.source = "native"; context.insert(row)
            }
            try context.save(); return
        }
        if variant == "timelineGroups" {
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh), base = today.date(in: .riyadh)
            let galleryEntry = Entry(); galleryEntry.dayKey = today.description; galleryEntry.text = ""
            galleryEntry.eventAt = base.addingTimeInterval(480 * 60); galleryEntry.tzID = "Asia/Riyadh"
            galleryEntry.dayPolicy = "midnight@1"; galleryEntry.source = "native"
            for photoVariant in 1...2 {
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"
                media.data = Self.diaryFixturePhoto(variant: photoVariant); media.sizeBytes = media.data?.count ?? 0
                context.insert(media); galleryEntry.attachmentMediaIDs.append(media.id)
            }
            context.insert(galleryEntry)
            for (minutes, text) in [(480, "فكرة بدأت بها."), (485, "أضفت تفصيلًا بعدها."), (494, "ثم تذكرت هذه النقطة."),
                                    (495, "بدأت فقرة بعد خمس عشرة دقيقة."), (500, "وأتبعتها بسطر آخر.")] {
                let row = Entry(); row.dayKey = today.description; row.text = text
                row.eventAt = base.addingTimeInterval(Double(minutes) * 60); row.tzID = "Asia/Riyadh"
                row.dayPolicy = "midnight@1"; row.source = "native"; context.insert(row)
            }
            try context.save(); return
        }
        if variant == "readingMedia" {
            // Review plan 02 §٤: a day of only a recording between two written days, and a paragraph with two recordings beside it.
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh)
            func entry(_ day: GregorianDay, _ text: String, hour: Int, audios: Int = 0, owns: Bool = false) {
                let row = Entry(); row.dayKey = day.description; row.text = text; row.eventAt = day.date(in: .riyadh).addingTimeInterval(Double(hour) * 3600)
                row.dayPolicy = "midnight@1"; row.tzID = "Asia/Riyadh"; row.source = "native"
                for _ in 0..<audios {
                    let media = Media(); media.kind = "audio"; media.contentType = "audio/mp4"; media.data = Data([0]); media.sizeBytes = 1; media.durationS = 4
                    context.insert(media)
                    if owns { row.mediaID = media.id } else { row.attachmentMediaIDs.append(media.id) }
                }
                context.insert(row)
            }
            entry(today.adding(days: -2), "قبل يومين كتبت سطرًا واحدًا.", hour: 18)
            entry(today.adding(days: -1), "", hour: 12, audios: 1, owns: true)
            entry(today, "فقرة معها تسجيلان.", hour: 9, audios: 2)
            try context.save(); return
        }
        if variant == "photoMemories" {
            // Owner, 18 Dec 2026: «في مثل هذا اليوم» must keep a year that has photos and no words. 15 Oct 2025: an entry with two
            // photos and no text; 15 Oct 2024: only a page cover photo.
            let year = try GregorianDay(year: 2025, month: 10, day: 15)
            let entry = Entry(); entry.dayKey = year.description; entry.eventAt = year.date(in: .riyadh).addingTimeInterval(11 * 3600)
            entry.dayPolicy = "midnight@1"; entry.tzID = "Asia/Riyadh"; entry.source = "dayOne"
            for n in 1...2 {
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: n)
                media.sizeBytes = media.data?.count ?? 0; context.insert(media); entry.attachmentMediaIDs.append(media.id)
            }
            context.insert(entry)
            let older = try GregorianDay(year: 2024, month: 10, day: 15)
            let cover = Media(); cover.kind = "photo"; cover.contentType = "image/jpeg"; cover.data = Self.diaryFixturePhoto(variant: 3)
            cover.sizeBytes = cover.data?.count ?? 0; context.insert(cover)
            let page = DayPage(); page.dayKey = older.description; page.photoMediaID = cover.id; context.insert(page)
            try context.save(); return
        }
        if variant == "audioOnlyYear" {
            let day = try GregorianDay(year: 2025, month: 6, day: 15)
            let media = Media(); media.kind = "audio"; media.contentType = "audio/mp4"; media.data = Data([0]); media.sizeBytes = 1
            context.insert(media)
            let entry = Entry(); entry.dayKey = day.description; entry.eventAt = day.date(in: .riyadh).addingTimeInterval(12 * 3600)
            entry.dayPolicy = "midnight@1"; entry.tzID = "Asia/Riyadh"; entry.mediaID = media.id; context.insert(entry)
            try context.save(); return
        }
        if variant == "lookback" {
            // The home's look back (owner, 4 Dec 2026): two lines today; yesterday and the two days before written (one a photo day);
            // then written days with gaps across two weeks; the same date one and two years ago, each with a photo.
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh)
            func line(_ day: GregorianDay, _ text: String, hour: Int, photo: Int? = nil) {
                let row = Entry(); row.dayKey = day.description; row.text = text
                row.eventAt = day.date(in: .riyadh).addingTimeInterval(Double(hour) * 3600)
                row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.source = "native"
                if let photo {
                    let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: photo)
                    media.sizeBytes = media.data?.count ?? 0; context.insert(media); row.attachmentMediaIDs = [media.id]
                }
                context.insert(row)
            }
            line(today, "بدأت الصباح بقهوة على الشرفة.", hour: 8)
            line(today, "اجتماع طويل ثم مشيت قليلًا بعد العصر.", hour: 16)
            let past = [1: "دوام طويل. وصلت البيت قبل العشاء بدقائق.", 3: "اتصلت على خالي، وطال الحديث.", 5: "صمت. الإفطار عند أخي.",
                        6: "بداية أسبوع هادئة.", 9: "يوم عادي.", 11: "زرنا جدتي بعد العصر.", 12: "رتبت المكتبة وأخرجت كتبًا قديمة.",
                        8: "مشيت بعد المغرب، والجو صار يحتمل. مررت على المكتبة واشتريت كتابًا صغيرًا عن الخط العربي، وجلست أقرأ أول فصل في المقهى."]
            for (age, text) in past { line(today.adding(days: -age), text, hour: 19) }
            line(today.adding(days: -2), "البحر قبل الغروب.", hour: 17, photo: 2)
            for age in 1...2 {
                let day = try GregorianDay(year: today.year - age, month: today.month, day: today.day)
                let page = DayPage(); page.dayKey = day.description; page.origin = "native"
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: age)
                media.sizeBytes = media.data?.count ?? 0; context.insert(media); page.photoMediaID = media.id; context.insert(page)
                line(day, age == 1 ? "عشاء عند أهلي، وأمي سوّت المرقوق. ضحكنا على صور العيد القديمة." : "مشينا بعد المغرب، والجو صار يحتمل.", hour: 20)
            }
            try context.save(); return
        }
        if variant != "empty" && variant != "welcome" {
            let today = GregorianDay.containing(prayerUITestClock(.now), in: .riyadh)
            func append(_ day: GregorianDay, _ text: String, hour: Int, imported: Bool = false) {
                let row = Entry(); row.dayKey = day.description; row.text = text; row.eventAt = day.date(in: .riyadh).addingTimeInterval(Double(hour) * 3600)
                row.tzID = "Asia/Riyadh"; row.dayPolicy = "midnight@1"; row.place = "الرياض"; row.source = imported ? "dayOne" : "native"; context.insert(row)
            }
            for age in 1...3 {
                let day = try GregorianDay(year: today.year - age, month: today.month, day: today.day)
                let page = DayPage(); page.dayKey = day.description; page.origin = variant == "margin" ? "native" : "dayOne"
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: age)
                media.sizeBytes = media.data?.count ?? 0; context.insert(media); page.photoMediaID = media.id; context.insert(page)
                append(day, age == 1 ? "عشاء عند أهلي، وأمي سوّت المرقوق. ضحكنا على صور العيد القديمة." : age == 2 ? "مشينا بعد المغرب، والجو صار يحتمل." : "اتصلت على خالي، وطال الحديث.", hour: 20, imported: variant != "margin")
                if age == 1 {
                    let prayer = PrayerLog(); prayer.dayKey = day.description; prayer.prayer = "fajr"; prayer.status = "jamaah"; prayer.eventAt = day.date(in: .riyadh).addingTimeInterval(5*3600); context.insert(prayer)
                    let review = HifzSession(); review.dayKey = day.description; review.kind = "review"; review.fromAyah = 1; review.toAyah = 7; review.pages = [1]; review.endedAt = day.date(in: .riyadh).addingTimeInterval(16*3600); context.insert(review)
                }
            }
            for n in 1...5 {
                let day = today.adding(days: -n), page = DayPage(); page.dayKey = day.description; context.insert(page)
                append(day, ["دوام طويل. وصلت البيت قبل العشاء بدقائق.", "مشيت بعد المغرب، والجو صار يحتمل.", "اتصلت على خالي، وطال الحديث.", "صمت. الإفطار عند أخي.", "بداية أسبوع هادئة."][n-1], hour: 18)
            }
            if variant == "echoes" {
                for (n, offset) in [7, 30, 92, 183].enumerated() {
                    let day = today.adding(days: -offset), page = DayPage(); page.dayKey = day.description
                    let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: n+1); media.sizeBytes = media.data?.count ?? 0
                    context.insert(media); page.photoMediaID = media.id; context.insert(page)
                    append(day, ["جلست بعد الفجر حتى الشروق.", "قهوة وحديث طويل مع أخي.", "قرأت ثم مشيت قليلًا.", "يوم هادئ جمعنا في البيت."][n], hour: 18)
                }
            }
            append(today, "ما زال في اليوم متّسع.", hour: 12)
            if variant == "editor" {
                func attach(id: String, kind: String, type: String, data: Data, text: String, hour: Int, tags: [String] = []) {
                    let media = Media(); media.id = UUID(uuidString: id)!; media.kind = kind; media.contentType = type; media.data = data; media.sizeBytes = data.count; if kind == "audio" { media.durationS = 1 }; context.insert(media)
                    let row = Entry(); row.dayKey = today.description; row.eventAt = today.date(in: .riyadh).addingTimeInterval(Double(hour)*3600); row.text = text; row.tags = tags.isEmpty ? nil : tags
                    if kind == "audio" { row.mediaID = media.id } else { row.attachmentMediaIDs = [media.id] }; context.insert(row)
                }
                attach(id: "33333333-3333-4333-8333-333333330001", kind: "photo", type: "image/jpeg", data: Self.diaryFixturePhoto(variant: 1)!, text: "صورة احتفظت بها اليوم.", hour: 8, tags: ["سفر", "عائلة"])
                attach(id: "33333333-3333-4333-8333-333333330002", kind: "audio", type: "audio/mp4", data: try Self.diaryFixtureAudio(), text: "نص تسجيل محفوظ.", hour: 9)
                let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500)).pdfData { canvas in canvas.beginPage(); ("مرفق تجريبي محفوظ" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)]) }
                attach(id: "33333333-3333-4333-8333-333333330003", kind: "document", type: "application/pdf", data: pdf, text: "ورقة.pdf", hour: 10)
            }

            if variant == "today" {
                let page = DayPage(); page.dayKey = today.description
                let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Self.diaryFixturePhoto(variant: 1); media.sizeBytes = media.data?.count ?? 0
                context.insert(media); page.photoMediaID = media.id; context.insert(page)
                let prayer = PrayerLog(); prayer.dayKey = today.description; prayer.prayer = "fajr"; prayer.status = "jamaah"; prayer.eventAt = today.date(in: .riyadh).addingTimeInterval(5*3600); context.insert(prayer)
                for (n, text) in ["الهواء أول مرة فيه برودة خفيفة.", "قهوة على الشرفة قبل ما أفتح الجوال.", "اجتماع طويل، ثم رجعت للمكتب.", "مشيت قليلًا بعد الظهر.", "كتبت فكرة أريد أن أتذكرها.", "اتصلت بأمي واطمأننت عليها.", "قرأت قليلًا قبل الغداء.", "وصلت إلى آخر ما كتبت اليوم."].enumerated() { append(today, text, hour: 6+n) }
            }

        }
        try context.save()
    }
    private static func diaryFixtureAudio() throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!; buffer.frameLength = 44_100
        buffer.floatChannelData![0].initialize(repeating: 0, count: 44_100)
        do { let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]); try file.write(from: buffer) }
        return try Data(contentsOf: url)
    }
    private static func diaryFixturePhoto(variant: Int) -> Data? {
        #if os(macOS)
        return nil
        #else
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 800))
        return renderer.jpegData(withCompressionQuality: 0.8) { surface in
            let c = surface.cgContext, notes = RoomTheme(room: "notes"), colors = [
                UIColor(MadarToken.colors["rooms.mihbara.dark.desk"] ?? notes.ink).cgColor,
                UIColor(MadarToken.colors["rooms.mihbara.dark.wood"] ?? notes.accent).cgColor,
                UIColor(MadarToken.colors["rooms.notes.lockCover.leather"] ?? notes.accent).cgColor
            ]
            c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0,0.4,1])!, start: .zero, end: .init(x: 550, y: 800), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            for (x,y,r) in [(140.0,240.0,24.0),(500,160,32),(330,300,46),(600,360,28),(250,110,18)] {
                let highlight = UIColor(MadarToken.colors["rooms.notes.lockCover.text"] ?? notes.background).withAlphaComponent(0.8)
                let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [highlight.cgColor, UIColor.clear.cgColor] as CFArray, locations: [0.7,1])!
                c.drawRadialGradient(glow, startCenter: .init(x: x, y: y), startRadius: 0, endCenter: .init(x: x, y: y), endRadius: r + Double(variant)*3, options: [])
            }
        }
        #endif
    }
}
private extension TimeZone { static let riyadh = TimeZone(identifier: "Asia/Riyadh")! }

/// Owner trial, 22 Oct 2026: the old Madar backup's diary, converted to a Day One ZIP, goes through the shipped Day One
/// importer into this UI-test store only (MADAR_UI_STORE_ID). It writes a counts-only report, never entry text.
extension AppSession {
    func prepareLegacyTrial() throws {
        guard ProcessInfo.processInfo.environment["MADAR_UI_LEGACY_DIARY_ZIP"] != nil,
              ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] != nil else { return }
        let c = ModelContext(container)
        guard !(try c.fetch(FetchDescriptor<DeviceSetting>())).contains(where: { $0.key == "sys.legacyTrial" }) else { return }
        for key in ["sys.legacyTrial", "sys.onboardingCompleted"] { let marker = DeviceSetting(); marker.key = key; marker.valueJSON = Data("true".utf8); c.insert(marker) }
        try c.save()
    }
    func runLegacyDiaryTrialIfRequested() async {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["MADAR_UI_LEGACY_DIARY_ZIP"], env["MADAR_UI_STORE_ID"] != nil else { return }
        let report = URL(fileURLWithPath: env["MADAR_UI_LEGACY_REPORT"] ?? path + ".report.json")
        guard !FileManager.default.fileExists(atPath: report.path) else { return }
        let service = AppDiaryImportService(app: self)
        var out: [String: Any] = [:]
        do {
            let start = Date()
            let draft = try await service.open(URL(fileURLWithPath: path))
            let preview = try service.preview(draft, choice: .automatic)
            out["plan"] = ["entries": draft.plan.entries.count, "skipped": Dictionary(grouping: draft.plan.skipped, by: \.reason.rawValue).mapValues(\.count)]
            out["preview"] = ["add": preview.add, "same": preview.same, "update": preview.update, "keepBoth": preview.keepBoth, "days": preview.days.count,
                              "mediaFound": preview.mediaFound, "mediaMissing": preview.mediaMissing, "projects": preview.projects.count]
            let previewSeconds = Date().timeIntervalSince(start)
            let receipt = try await service.commit(draft, choice: .automatic) { _, _ in }
            out["receipt"] = ["status": receipt.status, "added": receipt.summary.added, "updated": receipt.summary.updated, "days": receipt.summary.days, "missingMedia": receipt.summary.missing.count]
            out["seconds"] = ["preview": previewSeconds, "total": Date().timeIntervalSince(start)]
            service.discard(draft)
            let entries = try ModelContext(container).fetch(FetchDescriptor<Entry>())
            out["store"] = ["entries": entries.count, "legacyPolicy": entries.filter { $0.dayPolicy == "legacy@0" }.count,
                            "days": Set(entries.map(\.dayKey)).count]
            let exportStart = Date()
            let exported = try AppDiaryService(app: self).exportPages(.init())
            out["export"] = ["days": exported.count, "lines": exported.reduce(0) { $0 + $1.lines.count },
                             "media": exported.reduce(0) { $0 + $1.media.count }, "seconds": Date().timeIntervalSince(exportStart)]
        } catch { out["error"] = String(describing: error) }
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: report) }
    }
}

extension AppSession {
    func sealUITestFixtureMediaHashes() throws {
        guard ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] != nil else { return }
        let context = ModelContext(container)
        var changed = false
        for media in try context.fetch(FetchDescriptor<Media>()) {
            guard let data = media.data else { continue }
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if media.sha256 != hash || media.sizeBytes != data.count { media.sha256 = hash; media.sizeBytes = data.count; changed = true }
        }
        if changed { try context.save() }
    }
}
#endif
