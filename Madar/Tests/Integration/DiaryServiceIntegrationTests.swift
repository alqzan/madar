import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import UIKit
@testable import Madar

@MainActor final class DiaryServiceIntegrationTests: XCTestCase {
    func testLibraryPhotoKeepsOnlyASmallDecodableCopy() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 1080), format: format).jpegData(withCompressionQuality: 0.9) { canvas in
            UIColor.systemBlue.setFill(); canvas.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        }
        let copy = try XCTUnwrap(DiaryPhotoLibrary.smallCopy(of: source))
        let thumbnail = try XCTUnwrap(UIImage(data: copy)?.cgImage)
        XCTAssertEqual(thumbnail.width, 640); XCTAssertEqual(thumbnail.height, 360)
        XCTAssertLessThan(copy.count, source.count)
        XCTAssertEqual(UIImage(data: source)?.cgImage?.width, 1920, "The original stays intact")
        XCTAssertNil(DiaryPhotoLibrary.smallCopy(of: Data("not an image".utf8)))
    }

    func testGateAppendMarginAndClosedSourceSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryService-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        let now = Date(), today = GregorianDay.containing(now, in: app.activePlace.timeZone)
        let service = AppDiaryService(app: app, clock: { now })
        XCTAssertThrowsError(try service.home(), "A room service must not read behind the lock")
        app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])
        try await app.executeDiaryCommand("diary.appendLine", payload: ["text": .string("كتبت اليوم"), "day": .string("today")])
        XCTAssertEqual(try service.home().todayPage.lines.filter { $0.kind == "normal" }.map(\.text), ["كتبت اليوم"])
        let context = ModelContext(container), previous = today.adding(days: -1)
        let page = DayPage(); page.dayKey = previous.description; context.insert(page)
        let prayer = PrayerLog(); prayer.dayKey = previous.description; prayer.prayer = "fajr"; prayer.status = "jamaah"; context.insert(prayer)
        try context.save()
        try await app.executeDiaryCommand("diary.freezeDay", payload: ["dayKey": .string(previous.description)])
        prayer.status = "alone"; try context.save()
        let frozen = try service.day(previous)
        XCTAssertFalse(frozen.lines.contains { $0.text == "صلّيت الفجر جماعة" }, "Frozen prayer lines stay stored but are no longer shown (prayer recording retired)")
        XCTAssertFalse(frozen.lines.contains { $0.text == "صلّيت الفجر وحدي" })
        let unrelated = MarginNote(); unrelated.targetDayKey = "2024-01-01"; unrelated.writtenDayKey = "2024-01-02"; unrelated.text = "هامش بعيد"; context.insert(unrelated)
        let deleted = MarginNote(); deleted.targetDayKey = previous.description; deleted.writtenDayKey = today.description; deleted.text = "هامش محذوف"; deleted.deletedAt = now; context.insert(deleted)
        try context.save()
        try await app.executeDiaryCommand("diary.addMargin", payload: ["text": .string("هامش واحد"), "targetDayKey": .string(previous.description)])
        let marginPage = try service.day(previous)
        XCTAssertTrue(marginPage.lines.contains { $0.kind == "margin" && $0.text == "هامش واحد" })
        XCTAssertFalse(marginPage.lines.contains { $0.text.contains("هامش بعيد") || $0.text.contains("هامش محذوف") })
        XCTAssertEqual(marginPage.marginDays.count, 1)
        XCTAssertTrue(try service.home().todayPage.lines.contains { $0.kind == "margin" && $0.text.contains("هامش واحد") })
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<MarginNote>()), 3)
        app.redactProtectedData()
        XCTAssertThrowsError(try service.home())
    }

    func testHomeOffMainMatchesTheCurrentDiarySnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryHomeOffMain-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let now = ISO8601DateFormatter().date(from: "2026-10-15T12:00:00+03:00")!
        let today = GregorianDay.containing(now, in: app.activePlace.timeZone), context = ModelContext(container)
        let yesterday = today.adding(days: -1)
        var yesterdayEntry: Entry?
        for (day, text, offset) in [(today, "سطر اليوم", 0.0), (today.adding(days: -1), "سطر أمس", -86_400.0)] {
            let entry = Entry(); entry.dayKey = day.description; entry.text = text; entry.ink = "normal"
            entry.eventAt = now.addingTimeInterval(offset); context.insert(entry)
            if day == yesterday { yesterdayEntry = entry }
        }
        let prayer = PrayerLog(); prayer.dayKey = today.description; prayer.prayer = "fajr"; prayer.status = "jamaah"; prayer.eventAt = now; context.insert(prayer)
        let media = Media(); media.kind = "photo"; media.contentType = "image/jpeg"; media.data = Data([0xFF, 0xD8, 0xFF]); media.sourceID = "photos:synthetic"
        context.insert(media); yesterdayEntry?.attachmentMediaIDs = [media.id]
        let page = DayPage(); page.dayKey = yesterday.description; page.photoMediaID = media.id; context.insert(page)
        let margin = MarginNote(); margin.targetDayKey = yesterday.description; margin.writtenDayKey = today.description
        margin.text = "ردّ اليوم"; margin.writtenAt = now; context.insert(margin)
        let frozen = DeviceSetting(); frozen.key = "sys.diaryAutoLines." + today.adding(days: -1).description
        frozen.valueJSON = try JSONEncoder().encode([DiaryAutoLine(id: "frozen.line", at: now.addingTimeInterval(-86_400), text: "سطر محفوظ", kind: "habits")])
        frozen.createdAt = now; frozen.updatedAt = now; context.insert(frozen)
        try context.save()
        let service = AppDiaryService(app: app, clock: { now })
        let offMainToday = try await service.currentDayOffMain()
        XCTAssertEqual(offMainToday, try service.currentDay())
        let synchronous = try service.home(), background = try await service.homeOffMain()
        XCTAssertEqual(background.today, synchronous.today)
        XCTAssertEqual(background.selection.days, synchronous.selection.days)
        XCTAssertEqual(background.echoes, synchronous.echoes)
        XCTAssertEqual(background.days.map(\.id), synchronous.days.map(\.id))
        XCTAssertEqual(background.days.map { $0.lines.map(\.text) }, synchronous.days.map { $0.lines.map(\.text) })
        let syncDay = try service.day(yesterday), backgroundDay = try await service.dayOffMain(yesterday)
        XCTAssertEqual(backgroundDay.lines.map(\.id), syncDay.lines.map(\.id))
        XCTAssertEqual(backgroundDay.lines.map(\.text), syncDay.lines.map(\.text), "Frozen days keep their stored automatic lines")
        XCTAssertEqual(backgroundDay.lines.map(\.tzID), syncDay.lines.map(\.tzID))
        XCTAssertEqual(backgroundDay.photo, syncDay.photo)
        XCTAssertEqual(backgroundDay.photoID, syncDay.photoID)
        XCTAssertEqual(backgroundDay.media.map(\.id), syncDay.media.map(\.id))
        XCTAssertEqual(backgroundDay.media.map(\.data), syncDay.media.map(\.data))
        XCTAssertEqual(backgroundDay.media.map(\.assetID), syncDay.media.map(\.assetID))
        XCTAssertEqual(backgroundDay.marginDays, syncDay.marginDays)
        XCTAssertEqual(backgroundDay.originals, syncDay.originals)
        XCTAssertEqual(backgroundDay.editable, syncDay.editable)
        XCTAssertEqual(backgroundDay.deletable, syncDay.deletable)
        let yesterdayPage = try XCTUnwrap(background.days.first(where: { $0.id == yesterday.description }))
        XCTAssertTrue(yesterdayPage.lines.contains(where: { $0.text == "سطر محفوظ" }))
        XCTAssertEqual(yesterdayPage.photo, media.data)
        XCTAssertEqual(yesterdayPage.photoID, media.id)
        XCTAssertEqual(yesterdayPage.media.first?.assetID, "synthetic")
        XCTAssertTrue(background.todayPage.lines.contains(where: { $0.text.contains("ردّ اليوم") }))
        XCTAssertEqual(background.todayPage.lines.map(\.text), synchronous.todayPage.lines.map(\.text))
    }
    func testPreparingClosedDaysWritesEachMissingFrozenKeyOnlyOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryClosedDays-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let now = ISO8601DateFormatter().date(from: "2026-10-15T12:00:00+03:00")!
        let today = GregorianDay.containing(now, in: app.activePlace.timeZone)
        let earlier = today.adding(days: -1), service = AppDiaryService(app: app, clock: { now })
        let first = try await service.prepareClosedDays([earlier, today])
        let second = try await service.prepareClosedDays([earlier, today])
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let keys = try ModelContext(container).fetch(FetchDescriptor<DeviceSetting>())
            .filter { $0.key == "sys.diaryAutoLines." + earlier.description && $0.deletedAt == nil && $0.mergedInto == nil }
        XCTAssertEqual(keys.count, 1)
    }
    func testPreparingClosedDaysUsesTheLivePrayerDayBoundary() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryClosedDayBoundary-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        var now = ISO8601DateFormatter().date(from: "2026-10-15T12:00:00+03:00")!
        let service = AppDiaryService(app: app, clock: { now })
        let previousDay = try service.currentDay()

        now = now.addingTimeInterval(24 * 60 * 60)
        let changed = try await service.prepareClosedDays([previousDay])
        XCTAssertTrue(changed)

        let key = "sys.diaryAutoLines." + previousDay.description
        let frozen = try ModelContext(container).fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate {
            $0.key == key && $0.deletedAt == nil && $0.mergedInto == nil
        }))
        XCTAssertEqual(frozen.count, 1, "The old snapshot's current day is closed after the prayer-day boundary advances.")
    }
    func testWelcomePersistsLocallyWithoutDiaryFacts() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryWelcome-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppDiaryService(app: app)
        XCTAssertFalse(try service.hasWelcomed())
        try await app.executeDiaryCommand("diary.completeWelcome", payload: [:])
        try await app.executeDiaryCommand("diary.completeWelcome", payload: [:])
        XCTAssertTrue(try AppDiaryService(app: app).hasWelcomed())
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Entry>()), 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<DeviceSetting>()).filter { $0.key == "sys.diaryWelcomeSeen" }.count, 1)
    }

    func testRestoredDiarySkipsWelcomeWithoutWritingOrReadingBehindTheLock() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryRestoredWelcome-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root), service = AppDiaryService(app: app)
        XCTAssertThrowsError(try service.hasWelcomed())
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let removed = Entry(); removed.deletedAt = .now; context.insert(removed)
        let merged = Entry(); merged.mergedInto = removed.id; context.insert(merged)
        try context.save()
        XCTAssertFalse(try service.hasWelcomed(), "Tombstones and merged rows are not a restored diary")
        let restored = Entry(); restored.dayKey = "2024-03-11"; restored.dayPolicy = "legacy@0"; restored.source = "dayOne"; restored.text = "نص مستورد"; context.insert(restored)
        try context.save()
        let settings = app.values
        XCTAssertTrue(try service.hasWelcomed())
        XCTAssertEqual(app.values, settings)
        XCTAssertEqual(try context.fetch(FetchDescriptor<DeviceSetting>()).filter { $0.key == "sys.diaryWelcomeSeen" }.count, 0)
        XCTAssertEqual(restored.dayKey, "2024-03-11")
        XCTAssertEqual(restored.dayPolicy, "legacy@0")
        app.redactProtectedData()
        XCTAssertThrowsError(try service.hasWelcomed())
    }

    // The home's «هذا الشهر» figures (4 Dec 2026). Expected values are worked out by hand from the day list below, not from the code.
    func testHomeRunCountsWrittenDaysInARowAndAnOpenTodayDoesNotBreakIt() throws {
        let today = try GregorianDay(year: 2026, month: 10, day: 15)
        func days(_ offsets: [Int]) -> Set<GregorianDay> { Set(offsets.map { today.adding(days: -$0) }) }
        let floor = today.adding(days: -30)
        // Written today, yesterday and the two days before, then a gap: a run of four.
        XCTAssertEqual(AppDiaryService.writtenRun(days([0, 1, 2, 3, 5, 6]), today: today, floor: floor).days, 4)
        // Today still open: the run that ended yesterday stands (three days: 1, 2, 3).
        XCTAssertEqual(AppDiaryService.writtenRun(days([1, 2, 3, 5]), today: today, floor: floor).days, 3)
        // Nothing yesterday and nothing today: no run.
        XCTAssertEqual(AppDiaryService.writtenRun(days([2, 3]), today: today, floor: floor).days, 0)
        // Only today.
        XCTAssertEqual(AppDiaryService.writtenRun(days([0]), today: today, floor: floor).days, 1)
        // A run that reaches the oldest day read says so, so the caller reads further back.
        let long = AppDiaryService.writtenRun(days(Array(0...30)), today: today, floor: floor)
        XCTAssertEqual(long.days, 31); XCTAssertTrue(long.reachedFloor)
        XCTAssertFalse(AppDiaryService.writtenRun(days([0, 1, 2]), today: today, floor: floor).reachedFloor)
    }

    func testHomeCountsDaysWrittenThisMonthUpToTodayAndWordsAreTheOwnersTokens() throws {
        let today = try GregorianDay(year: 2026, month: 10, day: 15)
        let month = (1...31).map { try! GregorianDay(year: 2026, month: 10, day: $0) }
        // Days 1, 3, 15 and 20 hold writing; the 20th is still to come, so only three count.
        let written = Set([1, 3, 15, 20].map { try! GregorianDay(year: 2026, month: 10, day: $0) })
        XCTAssertEqual(AppDiaryService.writtenDays(in: month, through: today, written: written), 3)
        // A word is a run between spaces holding a letter or a digit.
        XCTAssertEqual(AppDiaryService.wordCount("سوّت أمي المرقوق"), 3)
        XCTAssertEqual(AppDiaryService.wordCount("وصلت ١٦:٤٠ — ثم نمت"), 4)
        XCTAssertEqual(AppDiaryService.wordCount("  \n —  "), 0)
        XCTAssertEqual(AppDiaryService.wordCount(""), 0)
    }

}
