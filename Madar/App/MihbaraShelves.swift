import SwiftData
import SwiftUI
import MadarCore
import MadarData
import MadarDesign

struct MihbaraReadSuggestion: Equatable {
    let book: MihbaraBook
    let availableMinutes: Int
    let estimatedSessionsRemaining: Int?
    let reason: Reason

    enum Reason: Equatable { case nearFinish, returnToBook, continueReading }
}

/// A small, read-only recommendation derived from the books already on the reading shelf and the reader's measured pace.
/// It never writes a reading session or changes the book's position.
enum MihbaraReadPlanner {
    static let availableMinutes = [5, 10, 20]

    static func suggestion(books: [MihbaraBook], minutes: Int, secondsPerPage: Double?, now: Date = .now) -> MihbaraReadSuggestion? {
        guard availableMinutes.contains(minutes) else { return nil }
        let active = books.filter { $0.shelf == "reading" && ($0.progress ?? 0) < 1 }
        guard !active.isEmpty else { return nil }
        let pagesThisSession = secondsPerPage.flatMap { ReadingPace.pages(forMinutes: minutes, secondsPerPage: $0) }

        struct Candidate {
            let book: MihbaraBook
            let nearFinish: Bool
            let awayDays: Int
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
            let awayDays = max(0, Calendar.current.dateComponents([.day], from: book.updated, to: now).day ?? 0)
            return Candidate(book: book, nearFinish: remaining.map { remaining in
                remaining > 0 && pagesThisSession.map { $0 >= remaining } == true
            } ?? false,
                             awayDays: awayDays, sessions: sessions)
        }
        // Prefer a book that can plausibly be finished in this short session. Otherwise bring back one left untouched
        // for a while, then follow the most recently read book. The time estimate itself is shown only with real pace data.
        guard let chosen = candidates.sorted(by: { left, right in
            if left.nearFinish != right.nearFinish { return left.nearFinish }
            let leftAway = left.awayDays >= 7, rightAway = right.awayDays >= 7
            if leftAway != rightAway { return leftAway }
            if leftAway && left.awayDays != right.awayDays { return left.awayDays > right.awayDays }
            return left.book.updated > right.book.updated
        }).first else { return nil }
        let reason: MihbaraReadSuggestion.Reason = chosen.nearFinish ? .nearFinish : (chosen.awayDays >= 7 ? .returnToBook : .continueReading)
        return .init(book: chosen.book, availableMinutes: minutes, estimatedSessionsRemaining: chosen.sessions, reason: reason)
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
    let secondsPerPage: Double?
    let open: (MihbaraBook, String?) -> Void
    @Environment(\.roomTheme) private var theme
    @State private var margins: [UUID: String] = [:]
    @State private var keptPassages: [UUID: MihbaraQuoteHit] = [:]
    @State private var chapters: [UUID: String] = [:]
    @State private var expandedBookIDs = Set<UUID>()
    @State private var selectedMinutes = 10

    private var reading: [MihbaraBook] { books.filter { $0.shelf == "reading" }.sorted { $0.updated > $1.updated } }
    private var leathers: [UUID: Int] { MihbaraBookCovers.leatherIndices(for: books) }
    private var ink: Color { theme.color("onDesk") }
    private var recommendation: MihbaraReadSuggestion? {
        MihbaraReadPlanner.suggestion(books: reading, minutes: selectedMinutes, secondsPerPage: secondsPerPage)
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
                    if let recommendation { recommendationCard(recommendation) }
                    if let summary = finishedSummary { Text(summary).font(MadarTypography.fine()).foregroundStyle(ink.opacity(0.72)).padding(.top, 2) }
                }
                .padding(16)
                .background(LinearGradient(colors: [theme.color("desk").mix(with: theme.color("wood"), by: 0.35), theme.color("desk")], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(0.1), lineWidth: 1) }
                .shadow(color: theme.ink.opacity(0.16), radius: 8, y: 5)
                .accessibilityElement(children: .contain).accessibilityIdentifier("mihbara-reading-now")
            }
        }
        .task(id: reading.map { "\($0.id)-\($0.page ?? -1)-\($0.progress ?? -1)-\($0.updated.timeIntervalSince1970)" }) { loadContext() }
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
                if let margin = margins[b.id] {
                    Label(margin, systemImage: "text.quote").font(MadarTypography.fine()).foregroundStyle(theme.color("goldUnderstand"))
                        .lineLimit(2).accessibilityElement(children: .ignore).accessibilityLabel(margin)
                        .accessibilityIdentifier("mihbara-shelf-margin-" + b.id.uuidString)
                }
                if chapters[b.id] != nil || keptPassages[b.id] != nil {
                    DisclosureGroup(isExpanded: Binding(
                        get: { expandedBookIDs.contains(b.id) },
                        set: { isExpanded in if isExpanded { expandedBookIDs.insert(b.id) } else { expandedBookIDs.remove(b.id) } }
                    )) {
                        VStack(alignment: .leading, spacing: 10) {
                            if let chapter = chapters[b.id] {
                                Label("آخر فصل وصلت إليه: " + chapter, systemImage: "text.book.closed")
                                    .font(MadarTypography.fine()).foregroundStyle(ink.opacity(0.82))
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
            Text(suggestion.reason == .nearFinish ? "هذا الكتاب قريب من نهايته."
                 : suggestion.reason == .returnToBook ? "هذا كتاب لم تفتحه منذ مدة."
                 : "تابع من آخر موضع محفوظ.")
                .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            Button { open(suggestion.book, nil) } label: {
                Label("ابدأ " + MihbaraBookCovers.split(suggestion.book.title).main, systemImage: "book.pages")
                    .font(MadarTypography.caption().bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.madarPlain)
            .accessibilityIdentifier("mihbara-read-suggestion")
            if let sessions = suggestion.estimatedSessionsRemaining {
                Text("من وتيرتك: نحو " + Self.sessionCount(sessions, digits) + " من " + PrayerCopy.minutes(suggestion.availableMinutes, digits: digits) + " لإتمامه.")
                    .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    .accessibilityIdentifier("mihbara-read-sessions-estimate")
            }
        }
        .padding(14)
        .background(theme.surface, in: .rect(cornerRadius: 14))
        .accessibilityIdentifier("mihbara-read-recommendation")
    }

    private static func sessionCount(_ count: Int, _ digits: MadarNumberFormatter) -> String {
        if count == 1 { return "جلسة واحدة" }
        if count == 2 { return "جلستان" }
        return digits.string(count) + ((3...10).contains(count % 100) ? " جلسات" : " جلسة")
    }

    /// «صفحة ١٤٧ من ٢٥٠، ٥٩٪» / «بقيت ١٠٣ صفحات، نحو ساعتين» / «أكمل من صفحة ١٤٨»; a book not begun says so.
    private func numbers(_ b: MihbaraBook) -> (position: String, left: String?, action: String) {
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
        let ids: [UUID?] = reading.map { $0.id }
        guard !ids.isEmpty else { margins = [:]; keptPassages = [:]; chapters = [:]; return }
        let descriptor = FetchDescriptor<NotebookNote>(predicate: #Predicate {
            ids.contains($0.targetID) && $0.link == "page" && !$0.isPrivate && $0.deletedAt == nil && $0.mergedInto == nil
        })
        let context = ModelContext(app.container)
        guard let rows = try? context.fetch(descriptor) else { margins = [:]; keptPassages = [:]; chapters = [:]; return }
        var notesByBook: [UUID: [NotebookNote]] = [:]
        for row in rows {
            guard let target = row.targetID,
                  !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            notesByBook[target, default: []].append(row)
        }
        var next: [UUID: String] = [:]
        for book in reading {
            guard let notes = notesByBook[book.id], !notes.isEmpty else { continue }
            let here = (book.isReadableEPUB || book.isReadablePDF ? MihbaraCopy.pagesRead(book) : book.page) ?? 0
            if let ahead = notes.filter({ ($0.page ?? -1) >= here }).min(by: { ($0.page ?? 0) < ($1.page ?? 0) }), let page = ahead.page {
                next[book.id] = "حاشيتك في صفحة " + digits.string(page)
            } else if let latest = notes.max(by: { $0.updatedAt < $1.updatedAt }) {
                next[book.id] = "«" + String(latest.text.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines) + "»"
            }
        }
        margins = next

        keptPassages = (try? MihbaraQuoteSearch.recent(in: reading, app: app))?.reduce(into: [:]) { result, hit in
            if result[hit.bookID] == nil { result[hit.bookID] = hit }
        } ?? [:]

        var sessions = FetchDescriptor<ReadingSession>(predicate: #Predicate {
            ids.contains($0.bookID) && $0.deletedAt == nil && $0.mergedInto == nil
        }, sortBy: [SortDescriptor(\.start, order: .reverse)])
        sessions.fetchLimit = 60
        guard let readSessions = try? context.fetch(sessions) else { chapters = [:]; return }
        var lastByBook: [UUID: ReadingSession] = [:]
        for session in readSessions {
            guard let id = session.bookID, lastByBook[id] == nil else { continue }
            lastByBook[id] = session
        }
        chapters = reading.reduce(into: [:]) { result, book in
            if let title = chapterTitle(for: book, session: lastByBook[book.id]) { result[book.id] = title }
        }
    }

    private func chapterTitle(for book: MihbaraBook, session: ReadingSession?) -> String? {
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
        let savedLocator = book.locatorJSON ?? session?.endLocatorJSON
        if ["pdf", "pdfScanned"].contains(book.format ?? "") {
            guard let locator = savedLocator,
                  let position = try? JSONSerialization.jsonObject(with: locator) as? [String: Any],
                  let pageIndex = position["pdfPageIndex"] as? NSNumber,
                  pageIndex.doubleValue >= 0,
                  pageIndex.doubleValue.rounded(.down) == pageIndex.doubleValue else { return nil }
            let currentPage = Int(pageIndex.doubleValue) + 1
            return rows.compactMap { row -> (String, Int)? in
                guard let title = row["title"] as? String, let page = row["page"] as? Int, page <= currentPage else { return nil }
                return (title, page)
            }.max { $0.1 < $1.1 }?.0
        }
        guard let locator = savedLocator,
              let location = try? JSONSerialization.jsonObject(with: locator) as? [String: Any],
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
