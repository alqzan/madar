import XCTest
import SwiftData
import MadarCore
import MadarData
@testable import Madar

/// Owner, 30 Oct: «تقرأ غالبًا …» names the stretch between two prayers that holds most reading time,
/// only from three sessions up and only when that stretch holds at least 40٪ of the time.
@MainActor final class MihbaraReadingGoalTests: XCTestCase {
    func testUsualStretchFollowsPrayers() throws {
        let day = try GregorianDay("2026-10-15")
        let p = try XCTUnwrap(PrayerTimesEngine.calculate(day: day, place: .riyadh))
        let prayers: (Date) -> PrayerDay? = { _ in p }
        let afterIsha = p.isha.addingTimeInterval(1800), afterAsr = p.asr.addingTimeInterval(600), beforeFajr = p.fajr.addingTimeInterval(-1200)
        XCTAssertEqual(MihbaraReadingGoal.usualStretch([(afterIsha, 900), (beforeFajr, 600), (afterAsr, 600)], prayers: prayers), "بعد العشاء")
        XCTAssertEqual(MihbaraReadingGoal.usualStretch([(afterAsr, 1200), (afterIsha, 300), (p.sunrise.addingTimeInterval(3600), 300)], prayers: prayers), "بعد العصر")
        // Two sessions are not «غالبًا».
        XCTAssertNil(MihbaraReadingGoal.usualStretch([(afterIsha, 900), (afterIsha, 900)], prayers: prayers))
        // Four stretches at 25٪ each: none holds 40٪.
        let spread = [(p.fajr.addingTimeInterval(600), 600), (p.dhuhr.addingTimeInterval(600), 600), (afterAsr, 600), (p.maghrib.addingTimeInterval(600), 600)]
        XCTAssertNil(MihbaraReadingGoal.usualStretch(spread.map { (start: $0.0, seconds: $0.1) }, prayers: prayers))
    }

    /// Owner, 15 Dec 2026 (بند ١٥): a paper page advance (`manual`, no seconds) adds its pages to the goal's day, never minutes,
    /// never the pace (60 s a page from 1800 s over 30 timed pages) and never «تقرأ غالبًا».
    func testPaperPagesCountForTheGoalButNotForMinutesPaceOrUsualTime() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PaperGoal-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let today = try GregorianDay("2026-10-17"), instant = ISO8601DateFormatter().date(from: "2026-10-17T21:00:00+03:00")!
        let context = ModelContext(container)
        func add(seconds: Int, pages: Int, source: String, minutesBefore: Double) {
            let row = ReadingSession(); row.id = UUID(); row.bookID = UUID(); row.dayKey = today.description; row.tzID = "Asia/Riyadh"
            row.start = instant.addingTimeInterval(-minutesBefore * 60); row.end = row.start; row.activeSeconds = seconds; row.pagesCounted = pages; row.source = source
            context.insert(row)
        }
        // One timed session and two paper advances: three rows, but only one says when the reader reads.
        add(seconds: 600, pages: 10, source: "reader", minutesBefore: 30)
        add(seconds: 0, pages: 100, source: "manual", minutesBefore: 20)
        add(seconds: 0, pages: 50, source: "manual", minutesBefore: 10)
        try context.save()
        var goal = try AppMihbaraService(app: app).readingGoal(today: today, at: instant)
        XCTAssertEqual(goal.days.last?.pages, 160)
        XCTAssertEqual(goal.days.last?.minutes, 10)
        XCTAssertNil(goal.usual, "paper advances carry no reading time")
        XCTAssertNil(goal.secondsPerPage, "one timed session is not a pace")
        // Two more timed sessions: 1800 s over 30 timed pages = 60 s a page; the 150 paper pages do not dilute it.
        add(seconds: 600, pages: 10, source: "reader", minutesBefore: 40)
        add(seconds: 600, pages: 10, source: "reader", minutesBefore: 50)
        try context.save()
        goal = try AppMihbaraService(app: app).readingGoal(today: today, at: instant)
        XCTAssertEqual(goal.secondsPerPage, 60)
        XCTAssertEqual(goal.days.last?.pages, 180)
        XCTAssertEqual(goal.days.last?.minutes, 30)
    }

    /// A paper book read only by page advances still gets «بهذه الوتيرة تنهي…»: 70 pages over the 14-day window is 5 pages a
    /// day, so the 240 pages left (300 − 60) take 48 days. No timed session exists, so there is no page pace.
    func testPaperPagesGiveAPaperBookItsFinishDayWithoutAPace() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "PaperFinish-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let today = try GregorianDay("2026-10-17"), instant = ISO8601DateFormatter().date(from: "2026-10-17T21:00:00+03:00")!
        let context = ModelContext(container), bookID = UUID()
        for (back, pages) in [(0, 30), (1, 20), (2, 20)] {
            let row = ReadingSession(); row.id = UUID(); row.bookID = bookID; row.dayKey = today.adding(days: -back).description; row.tzID = "Asia/Riyadh"
            row.start = instant.addingTimeInterval(-Double(back) * 86_400 - 600); row.end = row.start; row.activeSeconds = 0; row.pagesCounted = pages; row.source = "manual"
            context.insert(row)
        }
        try context.save()
        let book = MihbaraBook(id: bookID, title: "كتاب ورقي", author: "", shelf: "reading", pages: 300, page: 60, finished: nil, updated: instant)
        let goal = try AppMihbaraService(app: app).readingGoal(today: today, at: instant, book: book)
        XCTAssertNil(goal.secondsPerPage)
        XCTAssertEqual(goal.finish?.days, 48)
        XCTAssertEqual(goal.finish?.day, today.adding(days: 48))
    }
}
