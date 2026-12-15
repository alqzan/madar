import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarCommands
@testable import Madar

@MainActor final class DiaryArchiveIntegrationTests: XCTestCase {
    func testCalendarDatesLeapMonthAndSightingOffset() throws {
        let zone = TimeZone(identifier: "Asia/Riyadh")!
        let gregorian = DiaryCalendarGrid(first: .gregorian, zone: zone, offset: 2, weekStart: 7)
        let days = gregorian.days(year: 2024, month: 2)
        XCTAssertEqual(days.count, 29); XCTAssertEqual(days.last?.description, "2024-02-29"); XCTAssertEqual(gregorian.leading(days), 5)
        let hijri = DiaryCalendarGrid(first: .hijri, zone: zone, offset: 0, weekStart: 7)
        let shifted = DiaryCalendarGrid(first: .hijri, zone: zone, offset: 2, weekStart: 1)
        XCTAssertEqual(hijri.days(year: 1445, month: 9).first?.description, "2024-03-11")
        XCTAssertEqual(shifted.days(year: 1445, month: 9).first?.description, "2024-03-09")
        XCTAssertEqual(shifted.parts(try GregorianDay("2024-03-09")).day, 1)
    }
    func testArchiveGateWrittenMarginAndSealedLetterExclusion() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryArchive-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data")), app = try AppSession(container: container, groupDirectory: root)
        let service = AppDiaryService(app: app); XCTAssertThrowsError(try service.archive()); app.authorizeProtectedData()
        let context = ModelContext(container), entry = Entry(), note = MarginNote(), letter = Letter()
        entry.dayKey = "2024-02-29"; entry.text = "يوم محفوظ"; context.insert(entry)
        note.targetDayKey = entry.dayKey; note.writtenDayKey = "2026-10-15"; note.text = "هامش اليوم"; context.insert(note)
        letter.text = "سر مغلق"; letter.state = "sealed"; context.insert(letter); try context.save()
        let archive = try service.archive()
        XCTAssertEqual(archive.days.map(\.day.description), ["2026-10-15","2024-02-29"])
        XCTAssertEqual(archive.days.map(\.excerpt), ["هامش اليوم","يوم محفوظ"])
        XCTAssertEqual(archive.days.map(\.writings), [1,1]); XCTAssertFalse(archive.days.contains { $0.excerpt.contains("سر") })
    }

    func testWeekReadsOnlyItsDaysAndKeepsPhotoAndWrittenMargin() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryWeek-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let photoDay = try GregorianDay("2026-11-22")

        let older = Entry()
        older.dayKey = "2026-11-20"
        older.text = "خارج الأسبوع"
        context.insert(older)
        let photo = Media()
        photo.id = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
        photo.kind = "photo"
        context.insert(photo)
        let duplicate = Media()
        duplicate.id = photo.id
        duplicate.kind = "photo"
        context.insert(duplicate)
        let firstEntryPhoto = Media()
        firstEntryPhoto.id = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        firstEntryPhoto.kind = "photo"
        context.insert(firstEntryPhoto)
        let secondEntryPhoto = Media()
        secondEntryPhoto.id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        secondEntryPhoto.kind = "photo"
        context.insert(secondEntryPhoto)

        let page = DayPage()
        page.dayKey = photoDay.description
        page.photoMediaID = photo.id
        context.insert(page)
        let photoEntry = Entry()
        photoEntry.dayKey = page.dayKey
        photoEntry.eventAt = photoDay.date(in: TimeZone(identifier: "Asia/Riyadh")!).addingTimeInterval(9 * 3600)
        photoEntry.attachmentMediaIDs = [firstEntryPhoto.id, secondEntryPhoto.id]
        context.insert(photoEntry)
        let margin = MarginNote()
        margin.targetDayKey = older.dayKey
        margin.writtenDayKey = "2026-11-23"
        margin.text = "هامش هذا الأسبوع"
        context.insert(margin)
        let later = Entry()
        later.dayKey = "2026-11-25"
        later.text = "بعد نهاية النطاق"
        context.insert(later)
        try context.save()

        let service = AppDiaryService(app: app)
        let ending = try GregorianDay("2026-11-24")
        let week = try await service.weekDaysOffMain(ending: ending)
        XCTAssertEqual(week.map(\.day.description), ["2026-11-22", "2026-11-23"])
        XCTAssertEqual(week.first?.photoIDs, [photo.id, firstEntryPhoto.id, secondEntryPhoto.id],
                       "The chosen cover leads; the remaining photos retain event and attachment order, with duplicate IDs removed.")
        XCTAssertEqual(week.last?.excerpt, margin.text)
        XCTAssertEqual(try service.weekDays(ending: ending).map(\.id), week.map(\.id))
        let archive = try await service.archiveOffMain()
        XCTAssertEqual(archive.days.first { $0.day.description == page.dayKey }?.photoIDs,
                       [photo.id, firstEntryPhoto.id, secondEntryPhoto.id])
    }

    func testFullAndMonthArchivePerformanceAtTenThousandEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryArchive10K-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let firstDay = try GregorianDay("2018-01-01")
        let zone = TimeZone(identifier: "Asia/Riyadh")!
        var dayResolver = try DiaryDayResolver(context: context)
        for day in [firstDay, try GregorianDay("2020-05-15"), try GregorianDay("2026-12-15")] {
            let instant = day.date(in: zone).addingTimeInterval(12 * 60 * 60)
            XCTAssertEqual(try dayResolver.today(at: instant), try DiaryLineRenderer.today(context: context, now: instant))
        }
        let entryCount = 10_000
        for index in 0..<entryCount {
            let day = firstDay.adding(days: index % 1_825)
            let entry = Entry()
            entry.dayKey = day.description
            entry.eventAt = day.date(in: zone).addingTimeInterval(Double(index % 60) * 60)
            entry.text = "ملاحظة اصطناعية \(index)"
            context.insert(entry)
        }
        try context.save()

        let service = AppDiaryService(app: app)
        let fullInlineStarted = ProcessInfo.processInfo.systemUptime
        let fullInline = try service.archive()
        let fullInlineMilliseconds = (ProcessInfo.processInfo.systemUptime - fullInlineStarted) * 1_000
        let fullStarted = ProcessInfo.processInfo.systemUptime
        let full = try await service.archiveOffMain()
        let fullMilliseconds = (ProcessInfo.processInfo.systemUptime - fullStarted) * 1_000

        XCTAssertEqual(full.days.map(\.day), fullInline.days.map(\.day))
        XCTAssertEqual(full.days.map(\.excerpt), fullInline.days.map(\.excerpt))
        XCTAssertEqual(full.days.map(\.writings), fullInline.days.map(\.writings))

        let monthStart = try GregorianDay("2020-05-01")
        let monthEnd = try GregorianDay("2020-05-31")
        let monthInlineStarted = ProcessInfo.processInfo.systemUptime
        let monthInline = try service.archiveDays(in: monthStart...monthEnd)
        let monthInlineMilliseconds = (ProcessInfo.processInfo.systemUptime - monthInlineStarted) * 1_000
        let monthStarted = ProcessInfo.processInfo.systemUptime
        let month = try await service.archiveDaysOffMain(in: monthStart...monthEnd)
        let monthMilliseconds = (ProcessInfo.processInfo.systemUptime - monthStarted) * 1_000

        XCTAssertEqual(full.days.count, 1_825)
        XCTAssertEqual(full.days.reduce(0) { $0 + $1.writings }, entryCount)
        XCTAssertEqual(month.count, 31)
        XCTAssertTrue(month.allSatisfy { $0.day >= monthStart && $0.day <= monthEnd })
        XCTAssertEqual(month.map(\.day), monthInline.map(\.day))
        XCTAssertEqual(month.map(\.excerpt), monthInline.map(\.excerpt))
        XCTAssertEqual(month.map(\.writings), monthInline.map(\.writings))
        let metrics = "Synthetic diary archive: \(entryCount) entries / \(full.days.count) days. Full archive sync/main-actor: \(String(format: "%.2f", fullInlineMilliseconds)) ms; async/off-main: \(String(format: "%.2f", fullMilliseconds)) ms. Month archive sync/main-actor: \(String(format: "%.2f", monthInlineMilliseconds)) ms; async/off-main: \(String(format: "%.2f", monthMilliseconds)) ms for \(month.count) days."
        print(metrics)
    }
}
