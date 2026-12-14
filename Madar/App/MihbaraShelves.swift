import SwiftData
import SwiftUI
import MadarCore
import MadarData
import MadarDesign

struct MihbaraReadSuggestion: Equatable {
    let book: MihbaraBook
    let availableMinutes: Int
    let estimatedSessionsRemaining: Int?
    let chapterTitle: String?
    let reason: Reason

    enum Reason: Equatable { case nearFinish, chapterFits, returnToBook, continueReading }
}

/// A small, read-only recommendation derived from the books already on the reading shelf and the reader's measured pace.
/// It never writes a reading session or changes the book's position.
enum MihbaraReadPlanner {
    static let availableMinutes = [5, 10, 20]

    static func suggestion(books: [MihbaraBook], minutes: Int, secondsPerPage: Double?, lastReadAtByBook: [UUID: Date] = [:], now: Date = .now) -> MihbaraReadSuggestion? {
        guard availableMinutes.contains(minutes) else { return nil }
        let active = books.filter { $0.shelf == "reading" && ($0.progress ?? 0) < 1 }
        guard !active.isEmpty else { return nil }
        let pagesThisSession = secondsPerPage.flatMap { ReadingPace.pages(forMinutes: minutes, secondsPerPage: $0) }

        struct Candidate {
            let book: MihbaraBook
            let nearFinish: Bool
            let fittingChapter: String?
            let awayDays: Int
            let lastReadAt: Date?
            let sessions: Int?
        }
        let candidates = active.map { book -> Candidate in
            // EPUB locators are positions in a publication, not paper/PDF pages. Never turn one into a page count.
            let hasStablePageCount = book.kind == "paper" || ["pdf", "pdfScanned"].contains(book.format ?? "")
            let read = hasStablePageCount ? (book.isReadablePDF ? MihbaraCopy.pagesRead(book) : book.page) : nil
            let remaining = hasStablePageCount ? book.pages.flatMap { total -> Int? in
                guard total > 0, let read, read >= 0 else { return nil }
                return max(0, total - read)
            } : nil
            let sessions: Int? = {
                guard let remaining, remaining > 0, let pagesThisSession, pagesThisSession > 0 else { return nil }
                return max(1, Int(ceil(Double(remaining) / Double(pagesThisSession))))
            }()
            let chapter = pagesThisSession.flatMap { pages in fittingChapter(for: book, currentPage: read ?? 0, sessionPages: pages) }
            // Metadata edits also change `book.updated`; only an actual reading session can establish that a book
            // has been left untouched for a while.
            let lastRead = lastReadAtByBook[book.id]
            let awayDays = lastRead.map { max(0, Calendar.current.dateComponents([.day], from: $0, to: now).day ?? 0) } ?? 0
            return Candidate(book: book, nearFinish: remaining.map { remaining in
                remaining > 0 && pagesThisSession.map { $0 >= remaining } == true
            } ?? false,
                             fittingChapter: chapter,
                             awayDays: awayDays, lastReadAt: lastRead, sessions: sessions)
        }
        // Prefer a book that can plausibly be finished in this short session, then one whose next chapter fits the time.
        // Otherwise bring back one left untouched for a while, then follow the most recently read book.
        guard let chosen = candidates.sorted(by: { left, right in
            if left.nearFinish != right.nearFinish { return left.nearFinish }
            if (left.fittingChapter != nil) != (right.fittingChapter != nil) { return left.fittingChapter != nil }
            let leftAway = left.awayDays >= 7, rightAway = right.awayDays >= 7
            if leftAway != rightAway { return leftAway }
            if leftAway && left.awayDays != right.awayDays { return left.awayDays > right.awayDays }
            if left.lastReadAt != right.lastReadAt {
                guard let leftReadAt = left.lastReadAt else { return false }
                guard let rightReadAt = right.lastReadAt else { return true }
                return leftReadAt > rightReadAt
            }
            return left.book.id.uuidString < right.book.id.uuidString
        }).first else { return nil }
        let reason: MihbaraReadSuggestion.Reason = chosen.nearFinish ? .nearFinish
            : (chosen.fittingChapter != nil ? .chapterFits : (chosen.awayDays >= 7 ? .returnToBook : .continueReading))
        return .init(book: chosen.book, availableMinutes: minutes, estimatedSessionsRemaining: chosen.sessions,
                     chapterTitle: chosen.fittingChapter, reason: reason)
    }

    /// A chapter fit is offered only when a stable paper/PDF page position, an outline, and a measured pace are available.
    /// EPUB hrefs and progression values do not map to paper pages, so they never enter this calculation.
    private static func fittingChapter(for book: MihbaraBook, currentPage: Int, sessionPages: Int) -> String? {
        guard book.kind == "paper" || ["pdf", "pdfScanned"].contains(book.format ?? ""),
              let data = book.tocJSON else { return nil }
        let entries: [(title: String, page: Int)]
        if book.kind == "paper", let chapters = PaperBookIndex.decode(data, pages: book.pages) {
            entries = chapters.compactMap { chapter in
                guard let page = chapter.page else { return nil }
                return (chapter.title, page)
            }
        } else if let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let outline = rows.compactMap { row -> (title: String, page: Int, depth: Int?)? in
                guard let title = row["title"] as? String, let page = row["page"] as? Int, page > 0 else { return nil }
                return (title, page, row["depth"] as? Int)
            }
            let depths = outline.compactMap { $0.depth }
            let hasDepthForEveryEntry = depths.count == outline.count
            let topDepth = depths.min()
            entries = outline
                .filter { !hasDepthForEveryEntry || $0.depth == topDepth }
                .map { ($0.title, $0.page) }
        } else {
            entries = []
        }
        let ordered = entries.sorted { $0.page == $1.page ? $0.title < $1.title : $0.page < $1.page }
        guard !ordered.isEmpty else { return nil }

        if let currentIndex = ordered.lastIndex(where: { $0.page <= currentPage }) {
            let current = ordered[currentIndex]
            let nextPage = currentIndex + 1 < ordered.count ? ordered[currentIndex + 1].page : (book.pages.map { $0 + 1 } ?? Int.max)
            let pagesUntilEnd = max(0, nextPage - currentPage - 1)
            if pagesUntilEnd > 0 && pagesUntilEnd <= sessionPages { return current.title }
            if pagesUntilEnd == 0, currentIndex + 1 < ordered.count {
                let next = ordered[currentIndex + 1]
                let followingPage = currentIndex + 2 < ordered.count ? ordered[currentIndex + 2].page : (book.pages.map { $0 + 1 } ?? Int.max)
                let chapterPages = followingPage == Int.max ? Int.max : max(1, followingPage - next.page)
                return chapterPages <= sessionPages ? next.title : nil
            }
            return nil
        }

        let first = ordered[0]
        let nextPage = ordered.dropFirst().first?.page ?? (book.pages.map { $0 + 1 } ?? Int.max)
        let chapterPages = nextPage == Int.max ? Int.max : max(0, nextPage - currentPage - 1)
        return chapterPages <= sessionPages ? first.title : nil
    }
}

/// FB-34 (owner, 5 Nov 2026): the bookcase stays as it was, and the stand under it is gone; «الاحصائيات حقت الكتب
/// شف لها طريقه». So every book in hand gets one line of what the stand used to tell: where you stand, what is left,
/// how long that is, the margin note waiting ahead of you, and the one button that continues it.
struct MihbaraReadingNow: View {
    let app: AppSession
    let books: [MihbaraBook]
    let shapes: [UUID: MihbaraBookShape]
    let digits: MadarNumberFormatter
    let madarDay: GregorianDay
    let secondsPerPage: Double?
    let open: (MihbaraBook, String?) -> Void
    @Environment(\.roomTheme) private var theme
    @State private var margins: [UUID: String] = [:]
    @State private var keptPassages: [UUID: MihbaraQuoteHit] = [:]
    @State private var resurfacedBenefit: MihbaraQuoteHit?
    @State private var chapters: [UUID: String] = [:]
    @State private var lastPositionLocators: [UUID: String] = [:]
    @State private var lastReadings: [UUID: Date] = [:]
    @State private var contextRevision = -1
    @State private var expandedBookIDs = Set<UUID>()
    @State private var selectedMinutes = 10

    private var reading: [MihbaraBook] { books.filter { $0.shelf == "reading" }.sorted { $0.updated > $1.updated } }
    private var leathers: [UUID: Int] { MihbaraBookCovers.leatherIndices(for: books) }
    private var ink: Color { theme.color("onDesk") }
    private var recommendation: MihbaraReadSuggestion? {
        MihbaraReadPlanner.suggestion(books: reading, minutes: selectedMinutes, secondsPerPage: secondsPerPage,
                                     lastReadAtByBook: lastReadings)
    }
    private var mayShowContext: Bool {
        app.protectedDataAuthorized && !app.maintenanceInProgress && contextRevision == app.booksRevision
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !reading.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("بين يديك").font(MadarTypography.section()).foregroundStyle(ink.opacity(0.9))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(reading.enumerated()), id: \.element.id) { index, book in
                        if index > 0 { Rectangle().fill(ink.opacity(0.12)).frame(height: 1) }
                        row(book, first: index == 0)
                    }
                    if mayShowContext, let recommendation { recommendationCard(recommendation) }
                    if mayShowContext, let resurfacedBenefit { olderBenefitCard(resurfacedBenefit) }
                    if let summary = finishedSummary { Text(summary).font(MadarTypography.fine()).foregroundStyle(ink.opacity(0.72)).padding(.top, 2) }
                }
                .padding(16)
                .background(LinearGradient(colors: [theme.color("desk").mix(with: theme.color("wood"), by: 0.35), theme.color("desk")], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(0.1), lineWidth: 1) }
                .shadow(color: theme.ink.opacity(0.16), radius: 8, y: 5)
                .accessibilityElement(children: .contain).accessibilityIdentifier("mihbara-reading-now")
            }
        }
        .task(id: "\(app.booksRevision)-\(app.protectedDataAuthorized)-\(app.maintenanceInProgress)-\(madarDay.description)-" + reading.map { "\($0.id)-\($0.page ?? -1)-\($0.progress ?? -1)-\($0.updated.timeIntervalSince1970)" }.joined()) { loadContext() }
        .onChange(of: app.protectedDataAuthorized) { _, authorized in if !authorized { clearContext() } }
        .onChange(of: app.maintenanceInProgress) { _, busy in if busy { clearContext() } }
    }

    private func row(_ b: MihbaraBook, first: Bool) -> some View {
        let stats = numbers(b)
        return HStack(alignment: .top, spacing: 14) {
            Button { open(b, nil) } label: {
                MihbaraBookCover(book: b, shape: shapes[b.id], leather: leathers[b.id] ?? 0, digits: digits)
                    .scaleEffect(0.5).frame(width: 60, height: 84)
            }
            .buttonStyle(.madarPlain).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(MihbaraBookCovers.split(b.title).main).font(.custom("thmanyahserifdisplay-Bold", size: 18, relativeTo: .headline))
                    .foregroundStyle(ink).lineLimit(2)
                if let p = b.progress {
                    Capsule().fill(ink.opacity(0.16)).frame(height: 5)
                        .overlay(alignment: .leading) { MihbaraProgressFill(progress: p, tint: theme.color("goldUnderstand")) }
                        .accessibilityHidden(true)
                }
                Text(stats.position).font(MadarTypography.caption()).foregroundStyle(ink)
                if let left = stats.left { Text(left).font(MadarTypography.fine()).foregroundStyle(ink.opacity(0.75)) }
                if mayShowContext, let margin = margins[b.id] {
                    Label(margin, systemImage: "text.quote").font(MadarTypography.fine()).foregroundStyle(theme.color("goldUnderstand"))
                        .lineLimit(2).accessibilityElement(children: .ignore).accessibilityLabel(margin)
                        .accessibilityIdentifier("mihbara-shelf-margin-" + b.id.uuidString)
                }
                if mayShowContext,
                   chapters[b.id] != nil || keptPassages[b.id] != nil || lastReadings[b.id] != nil {
                    DisclosureGroup(isExpanded: Binding(
                        get: { expandedBookIDs.contains(b.id) },
                        set: { isExpanded in if isExpanded { expandedBookIDs.insert(b.id) } else { expandedBookIDs.remove(b.id) } }
                    )) {
                        VStack(alignment: .leading, spacing: 10) {
                            if let lastRead = lastReadings[b.id] {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("آخر قراءة").font(MadarTypography.fine().weight(.semibold))
                                    MadarDateLabel(
                                        app.dateLabels(.containing(lastRead, in: app.activePlace.timeZone), compact: true),
                                        primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine()
                                    )
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("mihbara-last-reading-date-" + b.id.uuidString)
                            }
                            if let chapter = chapters[b.id] {
                                Button { open(b, lastPositionLocators[b.id]) } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: "text.book.closed").accessibilityHidden(true)
                                        Text("آخر فصل وصلت إليه: " + chapter)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Image(systemName: "arrow.up.forward").font(MadarTypography.fine())
                                            .accessibilityHidden(true)
                                    }
                                    .font(MadarTypography.fine()).foregroundStyle(ink.opacity(0.82))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.madarPlain)
                                .accessibilityLabel("افتح موضعك الأخير: آخر فصل وصلت إليه، " + chapter)
                                .accessibilityIdentifier("mihbara-reading-last-chapter-" + b.id.uuidString)
                            }
                            if let passage = keptPassages[b.id] {
                                Button { open(b, passage.locator) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(passage.passage).font(.custom("Amiri-Regular", size: 15, relativeTo: .body))
                                            .lineLimit(3).multilineTextAlignment(.leading)
                                        if let note = passage.note { Text(note).font(MadarTypography.fine()).lineLimit(2).foregroundStyle(theme.secondaryInk) }
                                        Text(passage.pageLabel.map { "«" + b.title + "»، صفحة " + (Int($0).map(digits.string) ?? $0) } ?? "من «" + b.title + "»")
                                            .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.madarPlain)
                                .accessibilityIdentifier("mihbara-reading-keep-" + b.id.uuidString)
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Text("آخر موضع وفوائدك").font(MadarTypography.fine().weight(.semibold)).foregroundStyle(theme.accent)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("mihbara-reading-context-" + b.id.uuidString)
                }
                Button { open(b, nil) } label: {
                    Text(stats.action).font(MadarTypography.caption()).bold()
                        .foregroundStyle(RoomTheme(room: "mihbara", dark: false).ink)
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        .background(theme.color("goldUnderstand"), in: .capsule)
                }
                .buttonStyle(.madarPlain).padding(.top, 2)
                // The latest book in hand keeps the desk's old «continue» identity, which routes and tests rely on.
                .accessibilityIdentifier(first ? "mihbara-book-continue" : "mihbara-continue-" + b.id.uuidString)
            }
            Spacer(minLength: 0)
        }
    }

    private func recommendationCard(_ suggestion: MihbaraReadSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("وش أقرأ؟").font(MadarTypography.body().bold())
                Spacer()
                Menu {
                    ForEach(MihbaraReadPlanner.availableMinutes, id: \.self) { minutes in
                        Button(PrayerCopy.minutes(minutes, digits: digits)) { selectedMinutes = minutes }
                    }
                } label: {
                    Label(PrayerCopy.minutes(selectedMinutes, digits: digits), systemImage: "timer")
                        .font(MadarTypography.caption()).padding(.horizontal, 10).frame(minHeight: 40)
                        .background(theme.background, in: .capsule)
                }
                .accessibilityIdentifier("mihbara-read-time")
            }
            Text(reasonCopy(for: suggestion))
                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            Button { open(suggestion.book, nil) } label: {
                Label("ابدأ " + MihbaraBookCovers.split(suggestion.book.title).main, systemImage: "book.pages")
                    .font(MadarTypography.caption().bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.madarPlain)
            .accessibilityIdentifier("mihbara-read-suggestion")
            if let sessions = suggestion.estimatedSessionsRemaining {
                Text("بحسب وتيرتك، قد تحتاج إلى " + Self.sessionCount(sessions, digits) + " (" + PrayerCopy.minutes(suggestion.availableMinutes, digits: digits) + " للجلسة).")
                    .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    .accessibilityIdentifier("mihbara-read-sessions-estimate")
            }
        }
        .padding(14)
        .background(theme.surface, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mihbara-read-recommendation")
    }

    private static func sessionCount(_ count: Int, _ digits: MadarNumberFormatter) -> String {
        if count == 1 { return "جلسة واحدة" }
        if count == 2 { return "جلستان" }
        return digits.string(count) + ((3...10).contains(count % 100) ? " جلسات" : " جلسة")
    }

    private func reasonCopy(for suggestion: MihbaraReadSuggestion) -> String {
        switch suggestion.reason {
        case .nearFinish: return "بحسب وتيرتك، قد يكفي هذا الوقت لإتمام الكتاب."
        case .chapterFits:
            guard let title = suggestion.chapterTitle else { return "تابع من آخر موضع محفوظ." }
            return "يبدو أن وقتك يكفي لنهاية فصل «" + title + "»."
        case .returnToBook: return "حان وقت العودة إلى هذا الكتاب."
        case .continueReading: return "تابع من آخر موضع محفوظ."
        }
    }

    @ViewBuilder private func olderBenefitCard(_ hit: MihbaraQuoteHit) -> some View {
        if let source = books.first(where: { $0.id == hit.bookID }) {
            Button { open(source, hit.locator) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Label("فائدة من مكتبتك", systemImage: "quote.opening")
                        .font(MadarTypography.fine().weight(.semibold)).foregroundStyle(theme.accent)
                    Text(hit.passage).font(.custom("Amiri-Regular", size: 16, relativeTo: .body))
                        .lineLimit(3).multilineTextAlignment(.leading).foregroundStyle(theme.ink)
                    Text(hit.pageLabel.map { "«" + hit.title + "»، صفحة " + (Int($0).map(digits.string) ?? $0) } ?? "من «" + hit.title + "»")
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    if let note = hit.note {
                        Text(note).font(MadarTypography.fine()).lineLimit(2).foregroundStyle(theme.secondaryInk)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(theme.surface, in: .rect(cornerRadius: 14))
                .contentShape(.rect(cornerRadius: 14))
            }
            .buttonStyle(.madarPlain)
            .accessibilityIdentifier("mihbara-resurfaced-benefit")
        }
    }

    /// Paper/PDF positions use their stable pages; an EPUB keeps its native progress percent instead of borrowing print pages.
    private func numbers(_ b: MihbaraBook) -> (position: String, left: String?, action: String) {
        if b.kind == "file", b.format == "epub" {
            guard let percent = MihbaraCopy.progressPercent(b.progress) else { return ("لم تبدأه بعد", nil, "ابدأ القراءة") }
            return ("تقدّمك " + digits.string(percent) + "٪", nil, "أكمل القراءة")
        }
        let file = b.isReadableEPUB || b.isReadablePDF
        let read = file ? MihbaraCopy.pagesRead(b) : b.page.flatMap { $0 > 0 ? $0 : nil }
        let total = b.pages.flatMap { $0 > 0 ? $0 : nil }
        let percent = MihbaraCopy.progressPercent(b.progress)
        guard let read, read > 0 || percent != nil else {
            return ("لم تبدأه بعد" + (total.map { "، " + MihbaraCopy.pages($0, digits) } ?? ""), nil, "ابدأ القراءة")
        }
        var position = total.map { "صفحة " + digits.string(read) + " من " + digits.string($0) } ?? "صفحة " + digits.string(read)
        if let percent { position += "، " + digits.string(percent) + "٪" }
        let left = MihbaraCopy.remaining(pages: total, read: read, digits)
        let action = total.map { read < $0 } ?? true ? "أكمل من صفحة " + digits.string(read + 1) : (file ? "أكمل القراءة" : "افتح الكتاب")
        return (position, left, action)
    }

    /// The year so far, in the user's first calendar: «أنهيت هذه السنة ٣ كتب».
    private var finishedSummary: String? {
        let hijriFirst = app.string("core.firstCalendar") != "gregorian"
        let calendar = Calendar(identifier: hijriFirst ? .islamicUmmAlQura : .gregorian)
        let year = calendar.component(.year, from: .now)
        let count = books.filter { $0.shelf == "finished" && $0.finished.map { calendar.component(.year, from: $0) == year } == true }.count
        guard count > 0 else { return nil }
        return "أنهيت هذه السنة " + (count == 1 ? "كتابًا واحدًا" : count == 2 ? "كتابين" : MihbaraCopy.books(count, digits))
    }

    /// The smart margin: the note at or just ahead of where you stand («حاشيتك في صفحة ٥٢»); with none ahead, the latest.
    private func loadContext() {
        clearContext()
        guard app.protectedDataAuthorized, !app.maintenanceInProgress else { return }
        guard !reading.isEmpty else { return }
        let context = ModelContext(app.container)
        var next: [UUID: String] = [:]
        for book in reading {
            let here = (book.isReadableEPUB || book.isReadablePDF ? MihbaraCopy.pagesRead(book) : book.page) ?? 0
            let bookIDs: [UUID?] = [book.id]
            var ahead = FetchDescriptor<NotebookNote>(predicate: #Predicate {
                bookIDs.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.deletedAt == nil
                    && $0.mergedInto == nil && $0.page != nil && ($0.page ?? -1) >= here && !$0.text.isEmpty
            }, sortBy: [SortDescriptor(\.page)])
            ahead.fetchLimit = 1
            if let note = try? context.fetch(ahead).first, let page = note.page {
                next[book.id] = "حاشيتك في صفحة " + digits.string(page)
                continue
            }

            var latest = FetchDescriptor<NotebookNote>(predicate: #Predicate {
                bookIDs.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.deletedAt == nil
                    && $0.mergedInto == nil && !$0.text.isEmpty
            }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
            latest.fetchLimit = 1
            if let note = try? context.fetch(latest).first {
                next[book.id] = "«" + String(note.text.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines) + "»"
            }
        }
        margins = next

        let activePassages = (try? MihbaraQuoteSearch.recent(in: reading, app: app, limit: max(1, reading.count))) ?? []
        keptPassages = activePassages.reduce(into: [:]) { result, hit in
            if result[hit.bookID] == nil { result[hit.bookID] = hit }
        }

        let oldPassages = (try? MihbaraQuoteSearch.older(in: books, before: app.prayerNow().addingTimeInterval(-30 * 86_400), app: app,
                                                         rotationDay: madarDay)) ?? []
        let activeKeys = Set(activePassages.map { MihbaraQuoteSearch.key(for: $0) })
        resurfacedBenefit = MihbaraQuoteSearch.resurfaced(from: oldPassages, excluding: activeKeys, on: madarDay)

        var lastByBook: [UUID: ReadingSession] = [:]
        for book in reading {
            let bookIDs: [UUID?] = [book.id]
            var sessions = FetchDescriptor<ReadingSession>(predicate: #Predicate {
                bookIDs.contains($0.bookID) && $0.deletedAt == nil && $0.mergedInto == nil
            }, sortBy: [SortDescriptor(\.start, order: .reverse)])
            sessions.fetchLimit = 1
            if let latest = try? context.fetch(sessions).first { lastByBook[book.id] = latest }
        }
        lastReadings = lastByBook.mapValues { $0.end ?? $0.start }
        lastPositionLocators = reading.reduce(into: [:]) { result, book in
            if let locator = lastPositionLocator(for: book, session: lastByBook[book.id]) {
                result[book.id] = locator
            }
        }
        chapters = reading.reduce(into: [:]) { result, book in
            if let title = chapterTitle(for: book, locatorJSON: lastPositionLocators[book.id]) { result[book.id] = title }
        }
        contextRevision = app.booksRevision
    }

    private func clearContext() {
        margins = [:]
        keptPassages = [:]
        resurfacedBenefit = nil
        chapters = [:]
        lastPositionLocators = [:]
        lastReadings = [:]
        contextRevision = -1
    }

    private func lastPositionLocator(for book: MihbaraBook, session: ReadingSession?) -> String? {
        guard book.kind == "file" else { return nil }
        let candidates = [book.locatorJSON, session?.endLocatorJSON].compactMap { data in data.flatMap { String(data: $0, encoding: .utf8) } }
        if ["pdf", "pdfScanned"].contains(book.format ?? "") {
            let pageCount = min(book.pages ?? 1_000, 1_000)
            return candidates.first { locator in
                guard let index = MihbaraPDFLocator.pageIndex(locatorJSON: locator, fileHash: book.fileHash) else { return false }
                return index < pageCount
            }
        }
        guard book.format == "epub" else { return nil }
        return candidates.first { locator in
            guard let data = locator.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let href = object["href"] as? String, !href.isEmpty,
                  let type = object["type"] as? String, !type.isEmpty else { return false }
            return true
        }
    }

    private func chapterTitle(for book: MihbaraBook, locatorJSON: String?) -> String? {
        guard let data = book.tocJSON else { return nil }
        if book.kind == "paper" {
            guard let page = book.page else { return nil }
            if let chapters = PaperBookIndex.decode(data, pages: book.pages) {
                return chapters.filter { ($0.page ?? Int.max) <= page }.max { ($0.page ?? 0) < ($1.page ?? 0) }?.title
            }
            // Older book outlines contain only title/page; accept them as read-only context, without rewriting them.
            guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
            return rows.compactMap { row -> (String, Int)? in
                guard let title = row["title"] as? String, let chapterPage = row["page"] as? Int, chapterPage <= page else { return nil }
                return (title, chapterPage)
            }.max { $0.1 < $1.1 }?.0
        }
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        if ["pdf", "pdfScanned"].contains(book.format ?? "") {
            guard let pageIndex = MihbaraPDFLocator.pageIndex(locatorJSON: locatorJSON, fileHash: book.fileHash) else { return nil }
            let currentPage = pageIndex + 1
            return rows.compactMap { row -> (String, Int)? in
                guard let title = row["title"] as? String, let page = row["page"] as? Int, page <= currentPage else { return nil }
                return (title, page)
            }.max { $0.1 < $1.1 }?.0
        }
        guard let locatorJSON,
              let data = locatorJSON.data(using: .utf8),
              let location = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawHref = location["href"] as? String else { return nil }
        let href = Self.pathWithoutFragment(rawHref)
        return rows.compactMap { row -> (String, String, Int)? in
            guard let title = row["title"] as? String, let itemHref = row["href"] as? String else { return nil }
            let itemPath = Self.pathWithoutFragment(itemHref)
            guard itemPath == href || href.hasPrefix(itemPath + "/") else { return nil }
            return (title, itemPath, itemPath.count)
        }.max { $0.2 < $1.2 }?.0
    }

    private static func pathWithoutFragment(_ raw: String) -> String {
        let path = raw.split(separator: "#", maxSplits: 1).first.map(String.init) ?? raw
        return path.removingPercentEncoding ?? path
    }
}

/// Micro-interactions (owner, 23 Nov): the gold reading line fills to where the reader stopped when the desk opens,
/// and follows a new page with a short glide; it simply sits there under Reduce Motion.
private struct MihbaraProgressFill: View {
    let progress: Double; let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    var body: some View {
        GeometryReader { g in
            Capsule().fill(tint).frame(width: max(5, g.size.width * min(1, progress) * (shown || reduceMotion ? 1 : 0)))
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.8), value: shown)
        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: progress)
        .onAppear { shown = true }
    }
}
