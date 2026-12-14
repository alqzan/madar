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

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [recent, paused], minutes: 5, secondsPerPage: nil, now: now))

        XCTAssertEqual(suggestion.book.id, paused.id)
        XCTAssertEqual(suggestion.reason, .returnToBook)
        XCTAssertNil(suggestion.estimatedSessionsRemaining)
    }

    func testEPUBLocatorIsNotTreatedAsPaperPagesForSessionEstimate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let locator = try JSONSerialization.data(withJSONObject: ["locations": ["totalProgression": 0.5]])
        let epub = MihbaraBook(id: UUID(), title: "كتاب منساب", author: "", shelf: "reading", pages: 200, page: nil, finished: nil,
                               updated: now.addingTimeInterval(-20 * 86_400), kind: "file", format: "epub", locatorJSON: locator)

        let suggestion = try XCTUnwrap(MihbaraReadPlanner.suggestion(books: [epub], minutes: 10, secondsPerPage: 60, now: now))

        XCTAssertEqual(suggestion.reason, .returnToBook)
        XCTAssertNil(suggestion.estimatedSessionsRemaining)
    }
}
