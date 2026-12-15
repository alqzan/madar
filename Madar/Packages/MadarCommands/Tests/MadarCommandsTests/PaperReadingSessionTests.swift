import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Owner, 15 Dec 2026 (بند ١٥, docs/DECISIONS.md): a paper-book page advance records ONE ReadingSession with source
/// `manual` and `activeSeconds = 0`. Its pages (and chapters from the book's outline) count for the reading habit, the
/// diary line and the reading goal, never minutes and never pace. A correction down or a no-op save records nothing,
/// and a page is never counted twice. Expected values below are worked out from that rule, not read from the code.
@MainActor struct PaperReadingSessionTests {
    let now = ISO8601DateFormatter().date(from: "2026-10-17T12:00:00+03:00")!
    let title = "كتاب ورقي"

    struct Fixture {
        let root: URL, container: ModelContainer, bus: CommandBus, bookID: UUID
        var context: ModelContext { ModelContext(container) }
        func manual() throws -> [ReadingSession] {
            try context.fetch(FetchDescriptor<ReadingSession>()).filter { $0.source == "manual" && $0.deletedAt == nil }.sorted { $0.fromPage < $1.fromPage }
        }
        func book() throws -> Book { try #require(context.fetch(FetchDescriptor<Book>()).first { $0.id == bookID }) }
    }

    /// A 300-page paper book on the reading shelf with a ten-chapter outline (30 pages a chapter).
    func fixture(_ name: String) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root)
        let bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        let chapters = (0..<10).map { PaperBookChapter(title: "فصل \($0 + 1)", page: 1 + $0 * 30, pageSource: .entered) }
        let toc = try #require(PaperBookIndex.encode(chapters, pages: 300))
        #expect(ReadingChapters.chapterCount(tocJSON: toc) == 10)
        let id = UUID()
        let saved = try await bus.execute(.init(name: "book.savePaper", payload: .object([
            "id": .string(id.uuidString), "title": .string(title), "author": .string(""), "pages": .number(300), "shelf": .string("reading"),
            "tocJSON": .string(String(decoding: toc, as: UTF8.self))]), issuedAt: now), now: now)
        #expect(saved.status == .applied)
        return .init(root: root, container: container, bus: bus, bookID: id)
    }

    @discardableResult
    func setPosition(_ f: Fixture, _ page: Int, finished: Bool = false, commandID: UUID = UUID(), at offset: TimeInterval = 1) async throws -> CommandOutcome {
        let at = now.addingTimeInterval(offset)
        let result = try await f.bus.execute(.init(commandID: commandID, name: "book.setPosition", payload: .object([
            "id": .string(f.bookID.uuidString), "page": .number(Double(page)), "finished": .bool(finished)]), issuedAt: at), now: at)
        #expect(result.status == .applied)
        return result
    }

    @Test func advanceRecordsOneManualSessionWithoutSeconds() async throws {
        let f = try await fixture("PaperAdvance"); defer { try? FileManager.default.removeItem(at: f.root) }
        let commandID = UUID()
        let result = try await setPosition(f, 40, commandID: commandID)
        #expect(result.undoToken != nil, "the page advance stays undoable")
        let sessions = try f.manual()
        #expect(sessions.count == 1)
        let s = try #require(sessions.first)
        #expect(s.id == StableIdentity.uuid(for: "paper-session:\(commandID.uuidString)"))
        #expect(s.bookID == f.bookID); #expect(s.activeSeconds == 0); #expect(s.source == "manual")
        #expect(s.fromPage == 0); #expect(s.toPage == 40); #expect(s.pagesCounted == 40)
        #expect(s.dayKey == "2026-10-17"); #expect(s.tzID == "Asia/Riyadh"); #expect(s.dayPolicy == "fajr@1")
        #expect(try f.book().currentPage == 40)
    }

    @Test func correctionDownNoOpAndReplayRecordNothing() async throws {
        let f = try await fixture("PaperCorrect"); defer { try? FileManager.default.removeItem(at: f.root) }
        let first = UUID()
        let original = try await setPosition(f, 40, commandID: first)
        // Replaying the same command (same id) is the same durable answer and no second row.
        let replay = try await setPosition(f, 40, commandID: first)
        #expect(replay == original)
        #expect(try f.manual().count == 1)
        // Saving the same page again is a no-op save.
        try await setPosition(f, 40, at: 2)
        #expect(try f.manual().count == 1)
        // A correction down moves the position and records nothing.
        try await setPosition(f, 30, at: 3)
        #expect(try f.manual().count == 1)
        #expect(try f.book().currentPage == 30)
        // Back up past the furthest credited page: only 41…45 are new, so 5 pages.
        try await setPosition(f, 45, at: 4)
        let sessions = try f.manual()
        #expect(sessions.map(\.pagesCounted) == [40, 5])
        #expect(sessions.last?.fromPage == 40); #expect(sessions.last?.toPage == 45)
    }

    @Test func pageIsNeverCreditedTwiceAfterGoingBackOne() async throws {
        let f = try await fixture("Paper149"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 149, at: 1)
        try await setPosition(f, 148, at: 2)
        try await setPosition(f, 149, at: 3)
        let sessions = try f.manual()
        #expect(sessions.count == 1)
        #expect(sessions.reduce(0) { $0 + $1.pagesCounted } == 149)
    }

    @Test func undoTombstonesTheSessionAndALaterAdvanceCountsAgain() async throws {
        let f = try await fixture("PaperUndo"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 30, at: 1)
        let advance = UUID()
        try await setPosition(f, 45, commandID: advance, at: 2)
        #expect(try f.manual().map(\.pagesCounted) == [30, 15])
        let undo = try await f.bus.execute(.init(name: "system.undo", payload: .object(["undoToken": .string(advance.uuidString)]), issuedAt: now.addingTimeInterval(3)), now: now.addingTimeInterval(3))
        #expect(undo.status == .applied)
        #expect(try f.book().currentPage == 30)
        #expect(try f.manual().map(\.pagesCounted) == [30])
        let undone = try #require(f.context.fetch(FetchDescriptor<ReadingSession>()).first { $0.id == StableIdentity.uuid(for: "paper-session:\(advance.uuidString)") })
        #expect(undone.deletedAt != nil, "undo keeps a tombstone (deletes are tombstones)")
        // The undone pages were never kept, so reading them again counts them, under a new id.
        try await setPosition(f, 45, at: 4)
        #expect(try f.manual().map(\.pagesCounted) == [30, 15])
        #expect(try f.context.fetchCount(FetchDescriptor<ReadingSession>()) == 3)
    }

    @Test func rereadingACompletedPaperBookCountsItsPagesAgain() async throws {
        let f = try await fixture("PaperReread"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 300, finished: true, at: 1)
        // A second reading starts from page 10 and reaches page 50: those 40 pages are new reading (review fix, Opus 15 Dec).
        try await setPosition(f, 10, at: 2)
        try await setPosition(f, 50, at: 3)
        #expect(try f.manual().map(\.pagesCounted) == [300, 40])
        // Going down and back up inside that second reading still never counts a page twice.
        try await setPosition(f, 45, at: 4)
        try await setPosition(f, 50, at: 5)
        #expect(try f.manual().count == 2)
    }

    @Test func finishingAPaperBookCreditsTheRemainingPages() async throws {
        let f = try await fixture("PaperFinish"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 120, at: 1)
        // «أنهيته» jumps to the last page with the explicit finish.
        try await setPosition(f, 300, finished: true, at: 2)
        let book = try f.book()
        #expect(book.shelf == "finished"); #expect(book.readCount == 1)
        let sessions = try f.manual()
        #expect(sessions.map(\.pagesCounted) == [120, 180])
        // A second finish at the same page is a no-op.
        try await setPosition(f, 300, finished: true, at: 3)
        #expect(try f.manual().count == 2)
    }

    @Test func paperIndexEditorPositionAdvanceAlsoCounts() async throws {
        let f = try await fixture("PaperIndex"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 10, at: 1)
        func update(_ position: Int, at offset: TimeInterval) async throws {
            let at = now.addingTimeInterval(offset)
            let result = try await f.bus.execute(.init(name: "book.updatePaper", payload: .object([
                "id": .string(f.bookID.uuidString), "title": .string(title), "author": .string(""), "pages": .number(300),
                "position": .number(Double(position)), "isbn13": .null, "tocJSON": .null]), issuedAt: at), now: at)
            #expect(result.status == .applied)
        }
        try await update(25, at: 2)
        #expect(try f.manual().map(\.pagesCounted) == [10, 15])
        // Editing the details without moving the position records nothing.
        try await update(25, at: 3)
        #expect(try f.manual().count == 2)
    }

    /// The reading habit: pages and chapters count the paper pages; a minutes habit gets nothing from them and a
    /// paper-only day is not one of its logged days.
    @Test func readingHabitCountsPaperPagesAndChaptersButNeverMinutes() async throws {
        let f = try await fixture("PaperHabit"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 40, at: 1)
        // A timed reader session the same day: 10 minutes, 4 pages (another book with no outline).
        let context = f.context
        let timed = ReadingSession(); timed.id = UUID(); timed.bookID = UUID(); timed.dayKey = "2026-10-17"; timed.start = now; timed.end = now
        timed.activeSeconds = 600; timed.pagesCounted = 4; context.insert(timed)
        // The day before: paper pages only.
        let paperOnly = ReadingSession(); paperOnly.id = UUID(); paperOnly.bookID = f.bookID; paperOnly.dayKey = "2026-10-16"; paperOnly.start = now.addingTimeInterval(-86_400)
        paperOnly.source = "manual"; paperOnly.activeSeconds = 0; paperOnly.pagesCounted = 6; context.insert(paperOnly)
        try context.save()
        func rule(_ measure: HabitMeasure, _ unit: String, _ target: Int) throws -> HabitRule {
            var r = HabitRule(effectiveFrom: try GregorianDay("2026-10-17")); r.measure = measure; r.unit = unit; r.target = target; return r
        }
        func save(_ id: UUID, _ r: HabitRule) async throws {
            let payload: [String: MadarCore.JSONValue] = ["id": .string(id.uuidString), "name": .string("القراءة"), "source": .string("reading"),
                "rule": try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(r))]
            #expect(try await f.bus.execute(.init(name: "habit.save", payload: .object(payload), issuedAt: now), now: now).status == .applied)
        }
        let minutes = UUID(), pages = UUID(), chapters = UUID()
        try await save(minutes, try rule(.duration, "minutes", 15))
        try await save(pages, try rule(.count, "pages", 50))
        try await save(chapters, try rule(.count, "chapters", 1))
        let readings = try HabitRepository(context: f.context).readings(at: now.addingTimeInterval(10))
        let byMinutes = try #require(readings.first { $0.id == minutes })
        let byPages = try #require(readings.first { $0.id == pages })
        let byChapters = try #require(readings.first { $0.id == chapters })
        // Minutes: only the timed 600 seconds = 10 minutes; paper adds none.
        #expect(byMinutes.summary.current?.value == 10); #expect(byMinutes.summary.current?.met == false)
        #expect(byMinutes.times.map(\.day.description) == ["2026-10-17"], "the paper-only day is not a minutes reading day")
        // Pages: 40 paper + 4 timed = 44.
        #expect(byPages.summary.current?.value == 44); #expect(byPages.summary.current?.met == false)
        #expect(byPages.times.map(\.day.description) == ["2026-10-17", "2026-10-16"])
        // Chapters: 40 pages of a 300-page, 10-chapter book = 1.33, so 1 whole chapter (the timed book has no outline).
        #expect(byChapters.summary.current?.value == 1); #expect(byChapters.summary.current?.met == true)
        #expect(try f.context.fetchCount(FetchDescriptor<HabitEvent>()) == 0, "the habit writes no event of its own")
    }

    @Test func diaryLineTellsThePaperPages() async throws {
        let f = try await fixture("PaperDiary"); defer { try? FileManager.default.removeItem(at: f.root) }
        try await setPosition(f, 40, at: 1)
        let lines = try DiaryLineRenderer.live(day: try GregorianDay("2026-10-17"), context: f.context).filter { $0.kind == "mihbara" }
        #expect(lines.map(\.text) == ["قرأت ٤٠ صفحة من \(title)"])
        // A correction down writes no line.
        try await setPosition(f, 20, at: 2)
        #expect(try DiaryLineRenderer.live(day: try GregorianDay("2026-10-17"), context: f.context).filter { $0.kind == "mihbara" }.count == 1)
    }

    @Test func paceIgnoresPaperSessionsWithoutSeconds() {
        let day = try! GregorianDay("2026-10-17")
        let timed = (0..<3).map { ReadingPaceSample(day: day.adding(days: -$0), seconds: 600, pages: 10) }
        // 1800 seconds over 30 pages = 60 seconds a page; 200 paper pages with no seconds change nothing.
        #expect(ReadingPace.secondsPerPage(timed) == 60)
        #expect(ReadingPace.secondsPerPage(timed + [ReadingPaceSample(day: day, seconds: 0, pages: 200)]) == 60)
        #expect(ReadingCredit.counts(activeSeconds: 0, source: "manual", pagesCounted: 3))
        #expect(!ReadingCredit.counts(activeSeconds: 0, source: "manual", pagesCounted: 0))
        #expect(!ReadingCredit.counts(activeSeconds: 59, source: "reader", pagesCounted: 9))
        #expect(!ReadingCredit.isTimed(activeSeconds: 0))
    }
}
