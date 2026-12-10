import SwiftUI
import SwiftData
import MadarCommands
import MadarCore
import MadarData
import MadarDesign
import MadarMoney

// Owner, 22 Nov 2026 (mockup «ابحث في مدار», approved): one search from the lobby that finds a habit, a diary line,
// a book, a surah or a money movement, and opens it in its room. It only reads what each room already owns;
// nothing is written or copied, and each room keeps its own search for deeper filters.

struct MadarSearchHit: Identifiable, Equatable, Sendable {
    struct HabitLog: Equatable, Sendable {
        let habitID: UUID
        let periodKey: String
        let title: String
    }

    enum Room: String, CaseIterable, Sendable { case habits, notes, mihbara, quran, mal
        var title: String { switch self { case .habits: "العادات"; case .notes: "المذكرات"; case .mihbara: "المحبرة"; case .quran: "القرآن"; case .mal: "المال" } }
        var theme: String { switch self { case .habits: "bahw"; case .notes: "notes"; case .mihbara: "mihbara"; case .quran: "quran"; case .mal: "mal" } }
    }
    let id: String
    let room: Room
    let title: String
    let detail: String
    var day: GregorianDay? = nil
    let url: URL
    var habitLog: HabitLog? = nil
}

extension HabitReading {
    var searchLogPeriod: HabitPeriodResult? {
        guard source == nil, !archived, !paused, let period = summary.current,
              period.target > 0, period.rule.measure != .abstain,
              period.rule.measure != .health, period.rule.measure != .once || !period.met else { return nil }
        return period
    }
}

@MainActor struct MadarSearch {
    struct Results: Equatable, Sendable {
        var hits: [MadarSearchHit] = []
        var unreadableRooms: [MadarSearchHit.Room] = []

        mutating func append(_ hits: [MadarSearchHit]?, from room: MadarSearchHit.Room) {
            if let hits { self.hits.append(contentsOf: hits) }
            else { unreadableRooms.append(room) }
        }
    }

    let session: AppSession
    nonisolated static let limitPerRoom = 4

    /// Arabic-insensitive matching: diacritics, tatweel, alef forms, taa marbuta and yaa folded the same way the diary search folds them.
    nonisolated static func key(_ text: String) -> String { DiarySearchParser.normalize(text) }

    func search(for needle: String, attempt: Int) async -> Results {
        let container = session.container
        guard needle.count >= 2, canRead(container) else { return Results() }
        let now = session.prayerNow()
        let digits = AppBahwService(session: session).digits
        let records = Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            var results = Results()
            results.append(try? Self.habits(needle, at: now, digits: digits, in: context), from: .habits)
            results.append(try? Self.books(needle, in: context), from: .mihbara)
            results.append(try? Self.money(needle, in: context), from: .mal)
            return results
        }
        return await withTaskCancellationHandler {
            let quranHits = try? await quran(needle, attempt: attempt)
            guard canRead(container) else { records.cancel(); return Results() }
            let diaryHits = try? await diary(needle)
            guard canRead(container) else { records.cancel(); return Results() }
            var results = await records.value
            guard canRead(container) else { return Results() }
            results.append(quranHits, from: .quran)
            results.append(diaryHits, from: .notes)
            return results
        } onCancel: {
            records.cancel()
        }
    }

    private func canRead(_ container: ModelContainer) -> Bool {
        !Task.isCancelled && session.protectedDataAuthorized && !session.maintenanceInProgress && session.container === container
    }

    nonisolated private static func habits(_ needle: String, at now: Date, digits: MadarNumberFormatter, in context: ModelContext) throws -> [MadarSearchHit] {
        try Task.checkCancellation()
        return try HabitRepository(context: context).readings(at: now)
            .filter { Self.key($0.name).contains(needle) }
            .prefix(Self.limitPerRoom)
            .map { row in
                let log = row.searchLogPeriod.map { period in
                    let title = switch period.rule.measure {
                    case .once: "أتممتها"
                    case .duration: "أضف " + digits.string(15) + " دقيقة"
                    default: "أضف " + habitOneMore(period.rule.unit)
                    }
                    return MadarSearchHit.HabitLog(habitID: row.id, periodKey: period.key, title: title)
                }
                return MadarSearchHit(id: "habit-" + row.id.uuidString, room: .habits, title: row.name,
                               detail: row.paused ? "مجمّدة" : row.statusTitle(digits),
                               url: URL(string: "madar://bahw/habits/" + row.id.uuidString)!, habitLog: log)
            }
    }

    private func quran(_ needle: String, attempt: Int) async throws -> [MadarSearchHit] {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if attempt == 0, env["MADAR_UI_SEARCH_FAIL_QURAN"] == "1",
           env["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil {
            throw CocoaError(.fileReadUnknown)
        }
        #endif
        let items = try await AppQuranService(session: session).index(.surah)
        return items.filter { Self.key($0.title).contains(needle) || Self.key($0.searchText).contains(needle) }
            .prefix(Self.limitPerRoom)
            .map { item in
                MadarSearchHit(id: "surah-" + item.id, room: .quran, title: item.title, detail: item.subtitle,
                               url: URL(string: "madar://quran/page/\(item.firstPage)")!)
            }
    }

    nonisolated private static func books(_ needle: String, in context: ModelContext) throws -> [MadarSearchHit] {
        try Task.checkCancellation()
        let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil },
                                               sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        let rows = try context.fetch(descriptor)
        let matching = rows.lazy.filter { !Task.isCancelled && (Self.key($0.title).contains(needle) || Self.key($0.author).contains(needle)) }
            .prefix(Self.limitPerRoom)
        return matching.map { book in
            MadarSearchHit(id: "book-" + book.id.uuidString, room: .mihbara, title: book.title,
                           detail: book.author.isEmpty ? "كتاب في رفوفك" : book.author,
                           url: URL(string: "madar://mihbara/book/" + book.id.uuidString)!)
        }
    }

    private func diary(_ needle: String) async throws -> [MadarSearchHit] {
        let index = try await AppDiaryService(app: session).searchIndexOffMain()
        return index.documents.filter { Self.key($0.text).contains(needle) }
            .sorted { $0.day.description > $1.day.description }
            .prefix(Self.limitPerRoom)
            .map { document in
                let line = document.text.replacingOccurrences(of: "\n", with: " ")
                return MadarSearchHit(id: "diary-" + document.id, room: .notes,
                                      title: line.count > 70 ? String(line.prefix(70)) + "…" : line,
                                      detail: "", day: document.day,
                                      url: URL(string: "madar://notes/day/" + document.day.description)!)
            }
    }

    /// Movements by their name only; amounts stay in the money room, where «المال مخفي حتى اللمس» is honoured.
    nonisolated private static func money(_ needle: String, in context: ModelContext) throws -> [MadarSearchHit] {
        try Task.checkCancellation()
        let descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil },
                                                           sortBy: [SortDescriptor(\.dayKey, order: .reverse)])
        let rows = try context.fetch(descriptor)
        let matching = rows.lazy.filter { row in
            !Task.isCancelled && [row.merchant, row.counterparty].compactMap { $0 }.contains { Self.key($0).contains(needle) }
        }.prefix(Self.limitPerRoom)
        return matching.map { row in
            MadarSearchHit(id: "tx-" + row.id.uuidString, room: .mal, title: row.merchant ?? row.counterparty ?? "حركة",
                           detail: "", day: try? GregorianDay(row.dayKey),
                           url: URL(string: "madar://mal/tx/" + row.id.uuidString)!)
        }
    }
}

struct MadarSearchView: View {
    let session: AppSession
    let onSelect: (URL) -> Void
    /// A command that writes (a diary line, a habit) runs after the sheet closes, like a selected result opens.
    var onRequest: (MadarIntentRequest) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var result: (request: Request, attempt: Int, results: MadarSearch.Results)?
    @State private var attempt = 0
    @FocusState private var focused: Bool
    private var theme: RoomTheme { RoomTheme(room: "bahw", dark: colorScheme == .dark) }

    private struct Request: Equatable {
        let needle: String
        let container: ObjectIdentifier
        let canRead: Bool
        let maintenance: Bool
    }

    private var request: Request {
        Request(needle: MadarSearch.key(query), container: ObjectIdentifier(session.container),
                canRead: session.protectedDataAuthorized, maintenance: session.maintenanceInProgress)
    }
    private var currentResults: MadarSearch.Results? { result?.request == request ? result?.results : nil }
    private var hits: [MadarSearchHit] { currentResults?.hits ?? [] }
    private var unreadableRooms: [MadarSearchHit.Room] {
        MadarSearchHit.Room.allCases.filter { currentResults?.unreadableRooms.contains($0) == true }
    }
    private var rooms: Set<MadarSearchHit.Room> {
        Set(MadarSearchHit.Room.allCases.filter { room in
            switch room { case .habits: session.roomEnabled(.habits); case .notes: session.roomEnabled(.notes); case .mihbara: session.roomEnabled(.mihbara)
            case .quran: session.roomEnabled(.quran); case .mal: session.roomEnabled(.mal) }
        })
    }
    private var commands: [MadarSearchCommand] {
        guard request.canRead, !request.maintenance else { return [] }
        return MadarSearchCommands.commands(for: query, rooms: rooms, currencyExponent: CurrencyExponents.specified.exponent(session.string("core.currency")))
    }
    private var searching: Bool {
        request.needle.count >= 2 && request.canRead && !request.maintenance &&
            (result?.request != request || result?.attempt != attempt)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if request.needle.count < 2 && commands.isEmpty {
                        Text("اكتب حرفين أو أكثر: اسم عادة، سطر من مذكراتك، كتاب، سورة، أو اسم متجر.")
                            .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).padding(.top, 8)
                        if request.canRead, !request.maintenance { examples }
                    }
                    if !commands.isEmpty { commandSection }
                    if request.needle.count < 2 {
                    } else if request.maintenance {
                        Text("يتوفر البحث بعد انتهاء صيانة البيانات.")
                            .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).padding(.top, 8)
                    } else if !request.canRead {
                        Text("يتوفر البحث بعد اكتمال تجهيز البيانات.")
                            .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).padding(.top, 8)
                    } else if hits.isEmpty && !searching && unreadableRooms.isEmpty && commands.isEmpty {
                        Text("لا شيء في مدار يحتوي «\(query)».").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).padding(.top, 8)
                            .accessibilityIdentifier("madar-search-empty")
                    }
                    if !unreadableRooms.isEmpty { readFailure }
                    ForEach(MadarSearchHit.Room.allCases, id: \.self) { room in
                        let group = hits.filter { $0.room == room }
                        if !group.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(room.title).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                                ForEach(group) { hit in row(hit) }
                            }
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: hits)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: commands)
            }
            .safeAreaInset(edge: .top, spacing: 0) { field }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle("ابحث في مدار").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("تمّ") { dismiss() }.accessibilityIdentifier("madar-search-close") } }
            .task(id: Refresh(request: request, attempt: attempt)) { [request, attempt] in
                guard !Task.isCancelled, request == self.request, attempt == self.attempt else { return }
                if result?.request != request { result = nil }
                guard request.needle.count >= 2, request.canRead, !request.maintenance else { return }
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard !Task.isCancelled, request == self.request, attempt == self.attempt else { return }
                let found = await MadarSearch(session: session).search(for: request.needle, attempt: attempt)
                guard !Task.isCancelled, request == self.request, attempt == self.attempt else { return }
                result = (request, attempt, found)
            }
        }
        .environment(\.roomTheme, theme).tint(theme.accent)
        .onAppear { focused = true }
    }

    private struct Refresh: Equatable {
        let request: Request
        let attempt: Int
    }

    /// «ابحث في مدار» also does: before typing, three examples show what it understands; a tap writes one in.
    @ViewBuilder private var examples: some View {
        let items = MadarSearchCommands.examples(rooms: rooms)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("أو اكتب ما تريد فعله").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items, id: \.text) { item in
                            Button { query = item.text; focused = true } label: {
                                Text(item.text).font(MadarTypography.caption()).padding(.horizontal, 12).frame(minHeight: 44)
                                    .background(RoomTheme(room: item.room.theme, dark: colorScheme == .dark).accentFill.opacity(0.14), in: .capsule)
                            }
                            .buttonStyle(.madarPressableTile)
                            .accessibilityIdentifier("madar-search-example-" + item.room.rawValue)
                        }
                    }
                }
                .scrollClipDisabled()
            }
            .padding(.top, 4)
        }
    }

    private var commandSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("افعل").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            ForEach(commands) { command in
                let room = RoomTheme(room: command.room.theme, dark: colorScheme == .dark)
                Button { run(command) } label: {
                    HStack(spacing: 10) {
                        MadarGlyph(command.icon, size: 18).foregroundStyle(room.onAccent)
                            .frame(width: 34, height: 34).background(room.accentFill, in: .circle).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(command.title).font(MadarTypography.body().bold()).lineLimit(2).multilineTextAlignment(.leading)
                            Text(command.detail).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "return").font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryInk).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(theme.surface, in: .rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(room.accentFill.opacity(0.35), lineWidth: 1) }
                }
                .buttonStyle(.madarPressableTile)
                .accessibilityIdentifier("madar-search-command-" + command.id)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
    }

    private func run(_ command: MadarSearchCommand) {
        switch command.action {
        case .open(let url): onSelect(url)
        case .diaryLine(let line): onRequest(.diaryLine(text: line, day: "today", id: UUID()))
        }
        dismiss()
    }

    private var readFailure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("تعذّر البحث في \(unreadableRooms.map(\.title).joined(separator: "، ")).")
                .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                .accessibilityIdentifier("madar-search-read-failure")
            Button("أعد البحث") { attempt += 1 }
                .buttonStyle(.bordered).disabled(searching)
                .accessibilityIdentifier("madar-search-retry")
        }
        .padding(.top, 8)
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(theme.secondaryInk)
            TextField("ابحث في عاداتك ومذكراتك وكتبك ومالك", text: $query)
                .font(MadarTypography.body()).focused($focused).submitLabel(.search)
                .accessibilityIdentifier("madar-search-field")
            if searching { ProgressView().controlSize(.small).accessibilityIdentifier("madar-search-loading") }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(theme.secondaryInk).frame(width: 32, height: 44) }
                    .buttonStyle(.madarPlain).accessibilityLabel("امسح البحث")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func row(_ hit: MadarSearchHit) -> some View {
        let room = RoomTheme(room: hit.room.theme, dark: colorScheme == .dark)
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Button { open(hit) } label: {
                HStack(spacing: 10) {
                    Capsule().fill(room.accentFill).frame(width: 3, height: 30).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hit.title).font(MadarTypography.body()).lineLimit(2).multilineTextAlignment(.leading)
                        if let day = hit.day {
                            MadarDateLabel(session.dateLabels(day, first: hit.room == .notes ? session.diaryFirstCalendar : nil)).foregroundStyle(theme.secondaryInk)
                        } else if !hit.detail.isEmpty {
                            Text(hit.detail).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.left").font(.caption).foregroundStyle(theme.secondaryInk).accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.madarPressableTile)
            .accessibilityIdentifier("madar-search-hit-" + hit.id)
            if let log = hit.habitLog {
                Button {
                    onRequest(.completeHabit(habitID: log.habitID, id: UUID(), periodKey: log.periodKey))
                    dismiss()
                } label: {
                    Text(log.title).font(MadarTypography.caption().bold()).foregroundStyle(room.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 4).frame(minHeight: 32)
                        .background(room.accentFill, in: .capsule)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.madarPressableTile)
                .padding(.horizontal, 14)
                .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
                .accessibilityLabel(log.title + "، " + hit.title)
                .accessibilityIdentifier("madar-search-habit-log-" + log.habitID.uuidString)
            }
        }
        .background(theme.surface, in: .rect(cornerRadius: 16))
    }

    private func open(_ hit: MadarSearchHit) {
        onSelect(hit.url)
        dismiss()
    }
}
