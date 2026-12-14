import XCTest
import SwiftData
import MadarCore
import MadarData
@testable import Madar

/// Owner, 29 Nov 2026 («بحث الاقتباسات»): the library search also finds the passages the reader kept — highlights and
/// margin notes — across every book, newest first, diacritics ignored; Turath books, deleted highlights and private
/// notes stay out.
@MainActor final class MihbaraQuoteSearchTests: XCTestCase {
    private func locator(_ passage: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["href": "ch1.xhtml", "type": "application/xhtml+xml", "text": ["highlight": passage]])
    }

    func testQuoteSearchFindsKeptPassagesAcrossBooksAndKeepsTurathOut() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraQuotes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        func book(_ title: String, turath: Int? = nil) -> Book {
            let row = Book(); row.title = title; row.kind = "file"; row.format = "epub"; row.turathID = turath; context.insert(row); return row
        }
        let first = book("الأيام"), second = book("وحي القلم"), turath = book("كتاب من تراث", turath: 42)
        let old = Highlight(); old.bookID = first.id; old.color = "yellow"; old.locatorJSON = locator("الصَّبرُ مفتاحُ الفرج"); old.pageLabel = "12"
        old.createdAt = Date(timeIntervalSince1970: 1_000)
        let newer = Highlight(); newer.bookID = second.id; newer.color = "green"; newer.locatorJSON = locator("لا يأتي الصبر إلا بخير")
        newer.createdAt = Date(timeIntervalSince1970: 2_000)
        let deleted = Highlight(); deleted.bookID = first.id; deleted.color = "rose"; deleted.locatorJSON = locator("الصبر المحذوف"); deleted.deletedAt = .now
        let inTurath = Highlight(); inTurath.bookID = turath.id; inTurath.color = "yellow"; inTurath.locatorJSON = locator("الصبر في تراث")
        let note = NotebookNote(); note.link = "page"; note.targetID = first.id; note.text = "أعود إليها حين يضيق صدري"
        note.locatorJSON = locator("وفي الليل سكينة"); note.page = 30; note.updatedAt = Date(timeIntervalSince1970: 3_000)
        let hidden = NotebookNote(); hidden.link = "page"; hidden.targetID = first.id; hidden.text = "الصبر سرّ"; hidden.isPrivate = true
        hidden.locatorJSON = locator("سطر خاص")
        [old, newer, deleted, inTurath].forEach(context.insert); context.insert(note); context.insert(hidden)
        try context.save()

        let books = try AppMihbaraService(app: app).load().books
        // «الصبر» without marks finds the marked passage too; newest first; deleted, Turath and private stay out.
        let patience = try MihbaraQuoteSearch.hits("الصبر", in: books, app: app)
        XCTAssertEqual(patience.map(\.passage), ["لا يأتي الصبر إلا بخير", "الصَّبرُ مفتاحُ الفرج"])
        XCTAssertEqual(patience.map(\.title), ["وحي القلم", "الأيام"])
        XCTAssertEqual(patience.last?.pageLabel, "12")
        let onlyFirst = try MihbaraQuoteSearch.hits("الصبر", in: books, within: first.id, app: app)
        XCTAssertEqual(onlyFirst.map(\.passage), ["الصَّبرُ مفتاحُ الفرج"], "A book filter must narrow kept passages without changing the search text.")
        // A margin note is found by its own words and carries the passage it was written on.
        let byNote = try MihbaraQuoteSearch.hits("صدري", in: books, app: app)
        XCTAssertEqual(byNote.map(\.passage), ["وفي الليل سكينة"])
        XCTAssertEqual(byNote.first?.note, "أعود إليها حين يضيق صدري")
        XCTAssertEqual(byNote.first?.pageLabel, "30")
        let recent = try MihbaraQuoteSearch.recent(in: books, app: app)
        XCTAssertEqual(recent.first?.passage, "وفي الليل سكينة", "The most recently saved useful passage is the first one shown on the stand.")
        XCTAssertFalse(recent.contains { $0.passage.contains("خاص") || $0.title.contains("تراث") })
        // One letter is not a search, and a book title alone does not list every quote in it.
        XCTAssertTrue(try MihbaraQuoteSearch.hits("ص", in: books, app: app).isEmpty)
        XCTAssertTrue(try MihbaraQuoteSearch.hits("الأيام", in: books, app: app).isEmpty)
    }

    func testSamePassageHighlightedAndNotedShowsOnceWithTheNote() {
        let book = UUID(), passage = try! XCTUnwrap(String(data: locator("العلم صيد"), encoding: .utf8))
        let highlight = MihbaraQuoteSearch.Candidate(id: UUID(), bookID: book, locator: passage, note: nil, pageLabel: nil, date: Date(timeIntervalSince1970: 5))
        let noted = MihbaraQuoteSearch.Candidate(id: UUID(), bookID: book, locator: passage, note: "والكتابة قيده", pageLabel: "4", date: Date(timeIntervalSince1970: 1))
        let hits = MihbaraQuoteSearch.match("صيد", candidates: [highlight, noted], titles: [book: "كتاب"])
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.note, "والكتابة قيده")
    }
}
