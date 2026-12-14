import XCTest
@testable import Madar

/// Owner, 30 Oct 2026: «أكمل القراءة» names the book on the stand everywhere; the stand survives a relaunch.
final class MihbaraStandTests: XCTestCase {
    private func book(_ shelf: String) -> MihbaraBook { MihbaraBook(id: UUID(), title: shelf, author: "", shelf: shelf, pages: nil, page: nil, finished: nil, updated: .distantPast) }
    private func defaults() -> UserDefaults { let d = UserDefaults(suiteName: "stand-\(UUID())")!; return d }

    func testSavedBookWinsOverShelfOrderAndSurvivesARelaunch() {
        let d = defaults(), first = book("reading"), second = book("reading"), later = book("later")
        let books = [first, later, second]
        XCTAssertEqual(MihbaraStand.pick(from: books, d)?.id, first.id)
        MihbaraStand.save(second.id, d)
        XCTAssertEqual(MihbaraStand.pick(from: books, d)?.id, second.id)
        XCTAssertEqual(MihbaraStand.savedID(d), second.id)
    }
    func testBookLeavingTheReadingShelfFallsBackAndNothingReadingIsNil() {
        let d = defaults(), first = book("reading"), moved = book("later")
        MihbaraStand.save(moved.id, d)
        XCTAssertEqual(MihbaraStand.pick(from: [moved, first], d)?.id, first.id)
        XCTAssertNil(MihbaraStand.pick(from: [moved], d))
    }
    func testThisSessionsChoiceBeatsTheSavedOne() {
        let d = defaults(), a = book("reading"), b = book("reading")
        MihbaraStand.save(a.id, d)
        XCTAssertEqual(MihbaraStand.pick(from: [a, b], preferred: b.id, d)?.id, b.id)
    }

    func testReadSuggestionPrefersBookThatFitsAndUsesMeasuredPaceForSessionEstimate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nearEnd = MihbaraBook(id: UUID(), title: "قريب من النهاية", author: "", shelf: "reading", pages: 100, page: 99, finished: nil,
                                  updated: now.addingTimeInterval(-20 * 86_400))
        let paused = MihbaraBook(id: UUID(), title: "كتاب متوقف", author: "", shelf: "reading", pages: 250, page: 20, finished: nil,
                                 updated: now.addingTimeInterval(-40 * 86_400))

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [paused, nearEnd], minutes: 10, secondsPerPage: 60, now: now))

        XCTAssertEqual(suggestion.book.id, nearEnd.id)
        XCTAssertEqual(suggestion.reason, .nearFinish)
        XCTAssertEqual(suggestion.estimatedSessionsRemaining, 1)
        XCTAssertNil(MihbaraReadPlanner.suggestion(books: [nearEnd], minutes: 7, secondsPerPage: 60, now: now), "Only the offered time choices are accepted.")
    }

    func testReadSuggestionCanPointBackToAnOldBookWithoutInventingPace() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = MihbaraBook(id: UUID(), title: "حديث", author: "", shelf: "reading", pages: 200, page: 20, finished: nil,
                                 updated: now.addingTimeInterval(-1 * 86_400))
        let paused = MihbaraBook(id: UUID(), title: "منسي", author: "", shelf: "reading", pages: 200, page: 20, finished: nil,
                                 updated: now.addingTimeInterval(-20 * 86_400))

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(
            books: [recent, paused], minutes: 5, secondsPerPage: nil,
            lastReadAtByBook: [recent.id: now.addingTimeInterval(-1 * 86_400), paused.id: now.addingTimeInterval(-20 * 86_400)],
            now: now
        ))

        XCTAssertEqual(suggestion.book.id, paused.id)
        XCTAssertEqual(suggestion.reason, .returnToBook)
        XCTAssertNil(suggestion.estimatedSessionsRemaining)
    }

    func testMetadataEditWithoutReadingSessionDoesNotClaimBookWasPaused() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let edited = MihbaraBook(id: UUID(), title: "معدّل بلا جلسة", author: "", shelf: "reading", pages: 200, page: 20, finished: nil,
                                 updated: now.addingTimeInterval(-20 * 86_400))

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [edited], minutes: 5, secondsPerPage: nil, now: now))

        XCTAssertEqual(suggestion.reason, .continueReading, "A metadata timestamp alone cannot establish when the user last read the book.")
    }

    func testReadSuggestionUsesLastSessionInsteadOfARecentBookMetadataEdit() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recentlyEdited = MihbaraBook(id: UUID(), title: "تغيّر عنوانه", author: "", shelf: "reading", pages: 200, page: 20, finished: nil,
                                         updated: now.addingTimeInterval(-1 * 86_400))
        let recentlyRead = MihbaraBook(id: UUID(), title: "قُرئ مؤخرًا", author: "", shelf: "reading", pages: 200, page: 20, finished: nil,
                                       updated: now.addingTimeInterval(-20 * 86_400))

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(
            books: [recentlyEdited, recentlyRead], minutes: 5, secondsPerPage: nil,
            lastReadAtByBook: [recentlyEdited.id: now.addingTimeInterval(-20 * 86_400), recentlyRead.id: now.addingTimeInterval(-1 * 86_400)],
            now: now
        ))

        XCTAssertEqual(suggestion.book.id, recentlyEdited.id)
        XCTAssertEqual(suggestion.reason, .returnToBook)
    }

    func testReadSuggestionCanChooseAChapterThatFitsTheAvailableTime() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let outline = try JSONSerialization.data(withJSONObject: [
            ["title": "الفصل الأول", "page": 1], ["title": "الفصل الثاني", "page": 7],
            ["title": "الفصل الثالث", "page": 16]
        ])
        let book = MihbaraBook(id: UUID(), title: "كتاب بفهرس", author: "", shelf: "reading", pages: 30, page: 3, finished: nil,
                               updated: now.addingTimeInterval(-1 * 86_400), tocJSON: outline)

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [book], minutes: 5, secondsPerPage: 60, now: now))

        XCTAssertEqual(suggestion.reason, .chapterFits)
        XCTAssertEqual(suggestion.chapterTitle, "الفصل الأول")
    }

    func testReadSuggestionIncludesPagesBeforeTheFirstOutlineChapter() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let outline = try JSONSerialization.data(withJSONObject: [
            ["title": "المقدمة", "page": 10], ["title": "الفصل الأول", "page": 20]
        ])
        let book = MihbaraBook(id: UUID(), title: "كتاب بمقدمة", author: "", shelf: "reading", pages: 30, page: 3, finished: nil,
                               updated: now.addingTimeInterval(-1 * 86_400), tocJSON: outline)

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [book], minutes: 20, secondsPerPage: 80, now: now))

        XCTAssertNotEqual(suggestion.reason, .chapterFits, "The estimate must include the pages between the current position and the first outline entry.")
        XCTAssertNil(suggestion.chapterTitle)
    }

    func testEPUBLocatorIsNotTreatedAsPaperPagesForSessionEstimate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let locator = try JSONSerialization.data(withJSONObject: ["locations": ["totalProgression": 0.5]])
        let epub = MihbaraBook(id: UUID(), title: "كتاب منساب", author: "", shelf: "reading", pages: 200, page: nil, finished: nil,
                               updated: now.addingTimeInterval(-20 * 86_400), kind: "file", format: "epub", locatorJSON: locator)

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(
            books: [epub], minutes: 10, secondsPerPage: 60,
            lastReadAtByBook: [epub.id: now.addingTimeInterval(-20 * 86_400)], now: now
        ))

        XCTAssertEqual(suggestion.reason, .returnToBook)
        XCTAssertNil(suggestion.estimatedSessionsRemaining)
    }

    func testPaperBookWithoutPageCountDoesNotGetAnInventedCompletionEstimate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let book = MihbaraBook(id: UUID(), title: "نسخة بلا عدد صفحات", author: "", shelf: "reading", pages: nil, page: 14, finished: nil,
                               updated: now.addingTimeInterval(-1 * 86_400))

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [book], minutes: 10, secondsPerPage: 60, now: now))

        XCTAssertNil(suggestion.estimatedSessionsRemaining)
    }
}
