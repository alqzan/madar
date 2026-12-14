import Foundation
import SwiftData
import SwiftUI
import MadarCore
import MadarData
import MadarDesign

/// Owner, 29 Nov 2026 («بحث الاقتباسات»): one search over every passage the reader kept — the paragraphs they highlighted
/// and the passages they wrote a margin note on — in all their books, as they type in the library search. It reads the
/// passage saved in each locator («text.highlight»), so nothing new is stored or indexed. Turath books stay outside it
/// (owner D1: Turath is untouched), and a tap opens the book at the passage.
struct MihbaraQuoteHit: Identifiable, Equatable, Sendable {
    let id: UUID
    let bookID: UUID
    let title: String
    let passage: String
    let note: String?
    let locator: String
    let pageLabel: String?
    let recordedAt: Date
}

@MainActor enum MihbaraQuoteSearch {
    nonisolated static let limit = 30

    /// A kept passage before it is matched: one per highlight or margin note.
    struct Candidate: Sendable { let id: UUID; let bookID: UUID; let locator: String; let note: String?; let pageLabel: String?; let date: Date }

    /// Only books whose saved passages may be searched or shown as quote sources.
    static func savedPassageBooks(in books: [MihbaraBook]) -> [MihbaraBook] {
        books.filter { $0.turathID == nil }
    }

    static func hits(_ query: String, in books: [MihbaraBook], within bookID: UUID? = nil, app: AppSession) throws -> [MihbaraQuoteHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2, app.protectedDataAuthorized else { return [] }
        let allowed = Dictionary(savedPassageBooks(in: books).filter { bookID == nil || $0.id == bookID }.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        guard !allowed.isEmpty else { return [] }
        return try readHits(needle, titles: allowed, container: app.container)
    }

    /// The library calls this while the user types. The managed context and locator parsing run away from SwiftUI's
    /// main actor; only immutable book titles and the sendable container cross the boundary.
    static func hitsOffMain(_ query: String, in books: [MihbaraBook], within bookID: UUID? = nil,
                            container: ModelContainer) async throws -> [MihbaraQuoteHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2 else { return [] }
        let allowed = Dictionary(savedPassageBooks(in: books).filter { bookID == nil || $0.id == bookID }.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        guard !allowed.isEmpty else { return [] }
        return try await readHitsOffMain(needle, titles: allowed, container: container)
    }

    @concurrent private static func readHitsOffMain(_ query: String, titles: [UUID: String],
                                                    container: ModelContainer) async throws -> [MihbaraQuoteHit] {
        try readHits(query, titles: titles, container: container)
    }

    nonisolated private static func readHits(_ query: String, titles: [UUID: String],
                                             container: ModelContainer) throws -> [MihbaraQuoteHit] {
        try Task.checkCancellation()
        let ids: [UUID?] = Array(titles.keys).map { Optional($0) }
        let context = ModelContext(container)
        var candidates: [Candidate] = []
        let highlights = FetchDescriptor<Highlight>(predicate: #Predicate {
            ids.contains($0.bookID) && $0.deletedAt == nil && $0.mergedInto == nil
        })
        for row in try context.fetch(highlights) where MihbaraHighlight.colors.contains(row.color) {
            try Task.checkCancellation()
            guard let book = row.bookID, titles[book] != nil, let locator = String(data: row.locatorJSON, encoding: .utf8) else { continue }
            candidates.append(.init(id: row.id, bookID: book, locator: locator, note: row.note, pageLabel: row.pageLabel, date: row.createdAt))
        }
        try Task.checkCancellation()
        let notes = FetchDescriptor<NotebookNote>(predicate: #Predicate {
            ids.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.deletedAt == nil && $0.mergedInto == nil
        })
        for row in try context.fetch(notes) {
            try Task.checkCancellation()
            guard let book = row.targetID, titles[book] != nil, let data = row.locatorJSON, let locator = String(data: data, encoding: .utf8) else { continue }
            candidates.append(.init(id: row.id, bookID: book, locator: locator, note: row.text, pageLabel: row.page.map { String($0) }, date: row.updatedAt))
        }
        try Task.checkCancellation()
        return match(query, candidates: candidates, titles: titles)
    }

    /// The most recent kept passages for a small set of active books. Used on the stand, without loading every book's
    /// notes into a user-facing list. Private notes, deleted passages and Turath books are never included.
    static func recent(in books: [MihbaraBook], app: AppSession, limit: Int = 30) throws -> [MihbaraQuoteHit] {
        guard app.protectedDataAuthorized, limit > 0 else { return [] }
        let allowed = Dictionary(savedPassageBooks(in: books).map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        guard !allowed.isEmpty else { return [] }
        let context = ModelContext(app.container)
        var latestByBook: [MihbaraQuoteHit] = []
        for bookID in allowed.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let title = allowed[bookID] else { continue }
            let ids: [UUID?] = [bookID]
            var candidates: [Candidate] = []

            var highlights = FetchDescriptor<Highlight>(predicate: #Predicate {
                ids.contains($0.bookID) && $0.deletedAt == nil && $0.mergedInto == nil
            }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            highlights.fetchLimit = 60
            for row in try context.fetch(highlights) where MihbaraHighlight.colors.contains(row.color) {
                guard let locator = String(data: row.locatorJSON, encoding: .utf8) else { continue }
                candidates.append(.init(id: row.id, bookID: bookID, locator: locator, note: row.note, pageLabel: row.pageLabel, date: row.createdAt))
            }

            var notes = FetchDescriptor<NotebookNote>(predicate: #Predicate {
                ids.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.deletedAt == nil && $0.mergedInto == nil
            }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
            notes.fetchLimit = 60
            for row in try context.fetch(notes) {
                guard let data = row.locatorJSON, let locator = String(data: data, encoding: .utf8) else { continue }
                candidates.append(.init(id: row.id, bookID: bookID, locator: locator, note: row.text, pageLabel: row.page.map(String.init), date: row.updatedAt))
            }

            if let latest = passages(candidates: candidates, titles: [bookID: title]).first { latestByBook.append(latest) }
        }
        return Array(latestByBook.sorted { lhs, rhs in
            lhs.recordedAt == rhs.recordedAt ? lhs.id.uuidString < rhs.id.uuidString : lhs.recordedAt > rhs.recordedAt
        }.prefix(limit))
    }

    /// Older saved passages can be surfaced occasionally without becoming a permanent extra list. The caller rotates
    /// these over the local day and excludes passages already shown beside an active book.
    static func older(in books: [MihbaraBook], before date: Date, app: AppSession,
                      rotationDay: GregorianDay? = nil, limit: Int = 180) throws -> [MihbaraQuoteHit] {
        guard app.protectedDataAuthorized, limit > 0 else { return [] }
        let allowed = Dictionary(savedPassageBooks(in: books).map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        guard !allowed.isEmpty else { return [] }
        let orderedBookIDs = allowed.keys.sorted { $0.uuidString < $1.uuidString }
        let cohortSize = min(10, orderedBookIDs.count, max(1, min(60, limit)))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let cohortDay = rotationDay ?? GregorianDay.containing(date, in: .gmt)
        let ordinal = max(0, calendar.ordinality(of: .day, in: .era, for: cohortDay.date(in: .gmt)) ?? 0)
        let startIndex = ordinal % orderedBookIDs.count
        let cohort = (0..<cohortSize).map { orderedBookIDs[(startIndex + $0) % orderedBookIDs.count] }
        let perBookBudget = max(1, min(60, limit) / cohortSize)
        let extraBudget = min(cohortSize, min(60, limit) % cohortSize)
        let context = ModelContext(app.container)
        var candidates: [Candidate] = []

        for (index, bookID) in cohort.enumerated() {
            try Task.checkCancellation()
            let ids: [UUID?] = [bookID]
            let budget = perBookBudget + (index < extraBudget ? 1 : 0)
            var highlights = FetchDescriptor<Highlight>(predicate: #Predicate {
                ids.contains($0.bookID) && $0.createdAt <= date && $0.deletedAt == nil && $0.mergedInto == nil
                    && ["yellow", "green", "rose"].contains($0.color)
            }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            highlights.fetchLimit = budget
            for row in try context.fetch(highlights) {
                try Task.checkCancellation()
                guard let locator = String(data: row.locatorJSON, encoding: .utf8) else { continue }
                candidates.append(.init(id: row.id, bookID: bookID, locator: locator, note: row.note, pageLabel: row.pageLabel, date: row.createdAt))
            }

            var notes = FetchDescriptor<NotebookNote>(predicate: #Predicate {
                ids.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.updatedAt <= date && $0.deletedAt == nil && $0.mergedInto == nil
            }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
            notes.fetchLimit = budget
            for row in try context.fetch(notes) {
                try Task.checkCancellation()
                guard let data = row.locatorJSON, let locator = String(data: data, encoding: .utf8) else { continue }
                candidates.append(.init(id: row.id, bookID: bookID, locator: locator, note: row.text, pageLabel: row.page.map(String.init), date: row.updatedAt))
            }
        }
        return Array(passages(candidates: candidates, titles: allowed).prefix(limit))
    }

    static func resurfaced(from hits: [MihbaraQuoteHit], excluding: Set<String>, on day: GregorianDay) -> MihbaraQuoteHit? {
        let candidates = hits.filter { !excluding.contains(key(for: $0)) }.sorted { lhs, rhs in
            lhs.recordedAt == rhs.recordedAt ? lhs.id.uuidString < rhs.id.uuidString : lhs.recordedAt > rhs.recordedAt
        }
        guard !candidates.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let ordinal = max(0, calendar.ordinality(of: .day, in: .era, for: day.date(in: .gmt)) ?? 0)
        return candidates[ordinal % candidates.count]
    }

    nonisolated static func key(for hit: MihbaraQuoteHit) -> String {
        hit.bookID.uuidString + "|" + fold(hit.passage)
    }

    /// Diacritics and case ignored, as the library search does; newest first; one row per passage even when it was both
    /// highlighted and noted (the noted one wins, it carries more).
    nonisolated static func match(_ needle: String, candidates: [Candidate], titles: [UUID: String]) -> [MihbaraQuoteHit] {
        let folded = fold(needle)
        guard folded.count >= 2 else { return [] }
        let matching = candidates.filter { candidate in
            guard let passage = passage(candidate.locator) else { return false }
            return fold(passage).contains(folded) || candidate.note.map { fold($0).contains(folded) } == true
        }
        return Array(passages(candidates: matching, titles: titles).prefix(limit))
    }

    /// One result per kept passage. When a passage was both highlighted and noted, keep the copy with the note.
    nonisolated private static func passages(candidates: [Candidate], titles: [UUID: String]) -> [MihbaraQuoteHit] {
        var seen = Set<String>()
        var result: [MihbaraQuoteHit] = []
        let ordered = candidates.sorted { (($0.note ?? "").isEmpty ? 1 : 0, $1.date) < (($1.note ?? "").isEmpty ? 1 : 0, $0.date) }
        for candidate in ordered {
            guard let title = titles[candidate.bookID], let passage = passage(candidate.locator) else { continue }
            let note = candidate.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            guard seen.insert(candidate.bookID.uuidString + "|" + passage).inserted else { continue }
            result.append(.init(id: candidate.id, bookID: candidate.bookID, title: title, passage: passage, note: note,
                                locator: candidate.locator, pageLabel: candidate.pageLabel?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                                recordedAt: candidate.date))
        }
        return result.sorted { lhs, rhs in
            lhs.recordedAt == rhs.recordedAt ? lhs.id.uuidString < rhs.id.uuidString : lhs.recordedAt > rhs.recordedAt
        }
    }

    nonisolated static func passage(_ locator: String) -> String? {
        guard let data = locator.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? [String: Any] else { return nil }
        return ((text["highlight"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ar"))
            // Foundation's folding keeps Arabic harakat; the tashkeel, superscript alef and tatweel are dropped here.
            .unicodeScalars.filter { !(0x064B...0x065F).contains($0.value) && $0.value != 0x0670 && $0.value != 0x0640 }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// The kept passages that match, above the full-text search, so what the reader marked comes first.
struct MihbaraQuoteSearchSection: View {
    let query: String
    let books: [MihbaraBook]
    let bookID: UUID?
    let app: AppSession
    let digits: MadarNumberFormatter
    let open: (MihbaraQuoteHit) -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hits: [MihbaraQuoteHit] = []
    @State private var hitsRevision = -1
    @State private var hitsRequestKey = ""

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var requestKey: String { trimmed + "|" + (bookID?.uuidString ?? "all") + "|" + books.map(\.id.uuidString).joined() }
    private var mayShowHits: Bool {
        app.protectedDataAuthorized && !app.maintenanceInProgress && hitsRevision == app.booksRevision && hitsRequestKey == requestKey
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if mayShowHits, !hits.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "quote.opening").foregroundStyle(theme.accent).accessibilityHidden(true)
                    Text("فوائد ومواضع من كتبك").font(MadarTypography.body().bold())
                    Spacer()
                    Text(MihbaraQuoteSearchCopy.count(hits.count, digits)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("mihbara-quote-search-header")
                ForEach(hits) { hit in
                    Button { open(hit) } label: { row(hit) }
                        .buttonStyle(.madarPlain)
                        .accessibilityIdentifier("mihbara-quote-hit")
                        .transition(.opacity)
                }
            }
        }
        .task(id: requestKey + "|\(app.booksRevision)|\(app.protectedDataAuthorized)|\(app.maintenanceInProgress)") {
            guard app.protectedDataAuthorized, !app.maintenanceInProgress else { hits = []; hitsRevision = -1; return }
            let revision = app.booksRevision
            let container = app.container
            do {
                let next = try await MihbaraQuoteSearch.hitsOffMain(trimmed, in: books, within: bookID, container: container)
                guard !Task.isCancelled, app.protectedDataAuthorized, !app.maintenanceInProgress,
                      app.booksRevision == revision, app.container === container else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { hits = next }
                hitsRevision = revision
                hitsRequestKey = requestKey
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, app.booksRevision == revision, app.container === container else { return }
                hits = []; hitsRevision = revision; hitsRequestKey = requestKey
            }
        }
        .onChange(of: app.protectedDataAuthorized) { _, authorized in if !authorized { hits = []; hitsRevision = -1 } }
        .onChange(of: app.maintenanceInProgress) { _, busy in if busy { hits = []; hitsRevision = -1 } }
    }

    private func row(_ hit: MihbaraQuoteHit) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // The room's gold rule, like a pencil line in the margin beside a kept passage.
            Capsule().fill(theme.color("goldUnderstand")).frame(width: 3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(highlighted(hit.passage))
                    .font(.custom("Amiri-Regular", size: 16, relativeTo: .body)).lineLimit(4).multilineTextAlignment(.leading)
                if let note = hit.note {
                    Label { Text(note).lineLimit(2) } icon: { Image(systemName: "pencil.line") }
                        .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                }
                Text(hit.pageLabel.map { "«" + hit.title + "»، صفحة " + (Int($0).map(digits.string) ?? $0) } ?? "«" + hit.title + "»")
                    .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(theme.surface, in: .rect(cornerRadius: 14))
        .contentShape(.rect)
    }

    /// The matched words in the room's accent, wherever they sit in the passage.
    private func highlighted(_ passage: String) -> AttributedString {
        var text = AttributedString(passage)
        let needle = MihbaraQuoteSearch.fold(trimmed)
        guard needle.count >= 2 else { return text }
        let folded = MihbaraQuoteSearch.fold(passage)
        // Folding only drops marks, so map by walking the original characters and matching their folded forms.
        var map: [String.Index] = [], foldedChars = ""
        for index in passage.indices {
            let piece = MihbaraQuoteSearch.fold(String(passage[index]))
            for _ in piece { map.append(index) }
            foldedChars += piece
        }
        guard foldedChars == folded, let range = foldedChars.range(of: needle) else { return text }
        let start = foldedChars.distance(from: foldedChars.startIndex, to: range.lowerBound)
        let end = foldedChars.distance(from: foldedChars.startIndex, to: range.upperBound)
        guard start < map.count, end - 1 < map.count else { return text }
        let lower = map[start], upper = passage.index(after: map[end - 1])
        if let a = AttributedString.Index(lower, within: text), let b = AttributedString.Index(upper, within: text) {
            text[a..<b].foregroundColor = theme.accent
            text[a..<b].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

enum MihbaraQuoteSearchCopy {
    static func count(_ n: Int, _ digits: MadarNumberFormatter) -> String {
        switch n {
        case 1: "اقتباس واحد"
        case 2: "اقتباسان"
        case 3...10: digits.string(n) + " اقتباسات"
        default: digits.string(n) + " اقتباسًا"
        }
    }
}
