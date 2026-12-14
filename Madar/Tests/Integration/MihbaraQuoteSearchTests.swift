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
        XCTAssertEqual(Set(MihbaraQuoteSearch.savedPassageBooks(in: books).map(\.id)), Set([first.id, second.id]),
                       "The quote-source filter should not offer books whose source content is excluded from v1 search.")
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

    func testOldBenefitsRotateWithoutRepeatingAnActiveBookPassageOrShowingPrivateAndTurath() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraOldBenefits-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func book(_ title: String, shelf: String, turath: Int? = nil) -> Book {
            let row = Book(); row.title = title; row.shelf = shelf; row.turathID = turath; context.insert(row); return row
        }
        let current = book("أقرؤه الآن", shelf: "reading"), oldBook = book("كتاب قديم", shelf: "old"), turath = book("تراث", shelf: "old", turath: 40)
        func highlight(_ book: Book, passage: String, date: Date) -> Highlight {
            let row = Highlight(); row.bookID = book.id; row.color = "yellow"; row.locatorJSON = locator(passage); row.createdAt = date; context.insert(row); return row
        }
        _ = highlight(current, passage: "فائدة أولى", date: now.addingTimeInterval(-60 * 86_400))
        _ = highlight(current, passage: "فائدة أولى", date: now.addingTimeInterval(-10 * 86_400))
        _ = highlight(oldBook, passage: "فائدة ثانية", date: now.addingTimeInterval(-45 * 86_400))
        _ = highlight(turath, passage: "فائدة من التراث", date: now.addingTimeInterval(-70 * 86_400))
        let privateNote = NotebookNote(); privateNote.link = "page"; privateNote.targetID = current.id; privateNote.isPrivate = true
        privateNote.text = "ملاحظة خاصة"; privateNote.updatedAt = now.addingTimeInterval(-50 * 86_400); privateNote.locatorJSON = locator("سطر خاص"); context.insert(privateNote)
        let deleted = highlight(oldBook, passage: "فائدة محذوفة", date: now.addingTimeInterval(-55 * 86_400)); deleted.deletedAt = now
        try context.save()

        let books = try AppMihbaraService(app: app).load().books
        let old = try MihbaraQuoteSearch.older(in: books, before: now.addingTimeInterval(-30 * 86_400), app: app)
        XCTAssertEqual(Set(old.map(\.passage)), Set(["فائدة أولى", "فائدة ثانية"]))
        XCTAssertFalse(old.contains { $0.title == "تراث" || $0.passage.contains("خاص") || $0.passage.contains("محذوفة") })

        let currentBook = try XCTUnwrap(books.first { $0.id == current.id })
        let currentPassage = try MihbaraQuoteSearch.recent(in: [currentBook], app: app)
        let excluded = Set(currentPassage.map { MihbaraQuoteSearch.key(for: $0) })
        let today = GregorianDay.containing(now, in: .gmt)
        let returned = try XCTUnwrap(MihbaraQuoteSearch.resurfaced(from: old, excluding: excluded, on: today))
        XCTAssertEqual(returned.passage, "فائدة ثانية")

        let firstDay = try GregorianDay("2027-01-15")
        let first = try XCTUnwrap(MihbaraQuoteSearch.resurfaced(from: old, excluding: [], on: firstDay))
        let next = try XCTUnwrap(MihbaraQuoteSearch.resurfaced(from: old, excluding: [], on: firstDay.adding(days: 1)))
        XCTAssertNotEqual(first.id, next.id, "The resurfaced benefit rotates by Madar day instead of repeating the same passage.")
    }

    func testRecentBenefitsKeepOneResultForEveryBookWithManyNotes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraRecentPerBook-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        func book(_ title: String) -> Book {
            let row = Book(); row.title = title; row.shelf = "reading"; context.insert(row); return row
        }
        let busy = book("ملاحظات كثيرة"), quiet = book("ملاحظة واحدة")
        for index in 1...100 {
            let note = NotebookNote(); note.link = "page"; note.targetID = busy.id; note.text = "هامش \(index)"
            note.page = index; note.updatedAt = Date(timeIntervalSince1970: Double(index)); note.locatorJSON = locator("عبارة رقم \(index)")
            context.insert(note)
        }
        let onlyNote = NotebookNote(); onlyNote.link = "page"; onlyNote.targetID = quiet.id; onlyNote.text = "عودة إلى هذا المعنى"
        onlyNote.page = 4; onlyNote.updatedAt = Date(timeIntervalSince1970: 500); onlyNote.locatorJSON = locator("المعنى الباقي")
        context.insert(onlyNote)
        try context.save()

        let books = try AppMihbaraService(app: app).load().books
        let recent = try MihbaraQuoteSearch.recent(in: books, app: app)

        XCTAssertEqual(Set(recent.map(\.bookID)), Set([busy.id, quiet.id]))
        XCTAssertEqual(recent.first(where: { $0.bookID == busy.id })?.passage, "عبارة رقم 100")
        XCTAssertEqual(recent.first(where: { $0.bookID == quiet.id })?.passage, "المعنى الباقي")
    }

    func testOlderBenefitsAreBoundedPerPassageTypeEvenWhenCallerRequestsMore() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraOlderBound-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let book = Book(); book.title = "دفتر واسع"; book.shelf = "old"; context.insert(book)
        let start = Date(timeIntervalSince1970: 1_600_000_000)
        for index in 0..<100 {
            let highlight = Highlight(); highlight.bookID = book.id; highlight.color = "yellow"
            highlight.locatorJSON = locator("عبارة مظللة \(index)"); highlight.createdAt = start.addingTimeInterval(Double(index))
            context.insert(highlight)
            let note = NotebookNote(); note.link = "page"; note.targetID = book.id; note.text = "تعليق \(index)"
            note.locatorJSON = locator("عبارة مشروحة \(index)"); note.updatedAt = start.addingTimeInterval(Double(index))
            context.insert(note)
        }
        try context.save()

        let books = try AppMihbaraService(app: app).load().books
        let old = try MihbaraQuoteSearch.older(in: books, before: start.addingTimeInterval(1_000), app: app, limit: 500)
        XCTAssertEqual(old.count, 120, "The shelf may inspect at most 60 recent highlights and 60 recent notes, even when asked for 500.")
    }

    func testOlderBenefitsGiveEachBookABoundedShareAndRotateAcrossLargeLibraries() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MihbaraOlderFairness-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let context = ModelContext(container)
        let start = Date(timeIntervalSince1970: 1_600_000_000)
        var books: [Book] = []
        for index in 0..<11 {
            let book = Book(); book.title = "كتاب \(index)"; book.shelf = "old"; context.insert(book); books.append(book)
            let count = index == 0 ? 100 : 1
            for item in 0..<count {
                let row = Highlight(); row.bookID = book.id; row.color = "yellow"
                row.locatorJSON = locator("فائدة من \(index) رقم \(item)"); row.createdAt = start.addingTimeInterval(Double(item))
                context.insert(row)
            }
        }
        try context.save()
        let library = try AppMihbaraService(app: app).load().books

        let quietBook = try XCTUnwrap(library.first { $0.title == "كتاب 1" })
        let capped = try MihbaraQuoteSearch.older(in: library.filter { $0.id == quietBook.id || $0.title == "كتاب 0" },
                                                   before: start.addingTimeInterval(1_000), app: app, limit: 500)
        XCTAssertTrue(capped.contains { $0.bookID == quietBook.id }, "A prolific book must not use the entire passage budget and hide another book.")
        XCTAssertLessThanOrEqual(capped.filter { $0.bookID == library.first { $0.title == "كتاب 0" }?.id }.count, 30)

        var surfacedBookIDs = Set<UUID>()
        let fixedCutoff = start.addingTimeInterval(2_000)
        let firstRotationDay = try GregorianDay("2024-09-13")
        for day in 0..<11 {
            let hits = try MihbaraQuoteSearch.older(in: library, before: fixedCutoff, app: app,
                                                     rotationDay: firstRotationDay.adding(days: day), limit: 500)
            surfacedBookIDs.formUnion(hits.map(\.bookID))
            XCTAssertLessThanOrEqual(hits.count, 120)
        }
        XCTAssertEqual(surfacedBookIDs, Set(books.map(\.id)), "Daily rotation should eventually include every book after the ten-book cohort limit.")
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
