import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import MadarPrayer
import MadarQuran

typealias DiaryDisplayLine = DiaryAutoLine
/// One photo of a day, decoded once with the day; the day's photos page through one gallery (owner, 30 Nov 2026).
struct DiaryDisplayPhoto: Identifiable, Sendable {
    let id: UUID
    let data: Data
}
struct DiaryDisplayDay: Identifiable, Sendable {
    var id: String { day.description }
    let day: GregorianDay
    let lines: [DiaryDisplayLine]
    let photo: Data?
    let place: String?
    let dayOne: Bool
    var photoID: UUID? = nil
    var media: [DiaryDisplayMedia] = []
    /// Every photo of the day that the export carried, in order (missing ones are only counted in `missingPhotos`).
    var photos: [DiaryDisplayPhoto] = []
    var marginDays: [String: GregorianDay] = [:]
    /// RD1: line id → the text it was first written with, for lines edited after the freeze.
    var originals: [String: String] = [:]
    /// Written lines the owner may edit (text entries; voice keeps its own transcript editor).
    var editable: Set<String> = []
    /// Current text-only diary lines whose full revision family can be deleted and restored safely.
    var deletable: Set<String> = []
    /// Line id → the real moment a line was added later to a day that had already passed (`ink == "late"`): its first write, never the day's own time.
    var added: [String: Date] = [:]
    /// The first line with words: an imported photo-only entry has an empty text and must not hide the next line.
    var excerpt: String {
        let written = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let line = written.first(where: { $0.kind == "normal" || $0.kind == "late" }) ?? written.first else { return "صفحة بلا كتابة" }
        return line.markdown == true ? DayOneMarkdown.plain(line.text) : line.text
    }
    /// Photos an import referenced but did not contain (N01: shown as missing, never invented).
    var missingPhotos: Int { media.filter { $0.kind == "missing" && $0.contentType == "photo" }.count }
    /// One definition of «a day with content» on the page (the archive's `DiaryDaySummary.hasSavedContent` counts the same things):
    /// the owner's own writing or a margin note, or any attachment the archive holds, so a video-only or audio-only day counts.
    var hasSavedContent: Bool {
        let roomKinds: Set<String> = ["quran", "mal", "mihbara", "habits", "salah"]
        let wrote = lines.contains { !roomKinds.contains($0.kind) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // An attachment that cannot be shown (missing, or found not to open) is not content a memory can show.
        return wrote || photo != nil || media.contains { $0.kind != "missing" && $0.kind != "unavailable" }
    }
}
struct DiaryLobbySummary {
    let count: Int
    var lastText: String? = nil
    let last: Date?
    let lastTZID: String?
    let photo: Data?
}
struct DiaryHomeSnapshot {
    let today: GregorianDay
    let selection: DiaryMemorySelection
    let days: [DiaryDisplayDay]
    let echoes: [DiaryEcho]
    let todayPage: DiaryDisplayDay
    /// Read once with the snapshot: the card must not ask the travel service on every redraw.
    var travellingToday = false
}
private struct DiaryHomePlan: Sendable {
    let selection: DiaryMemorySelection
    let echoes: [DiaryEcho]
    let visible: Set<GregorianDay>
    let rendered: Set<GregorianDay>
}
private struct DiaryHomePlanConfiguration: Sendable {
    let match: FirstCalendar
    let includeDayOne: Bool
    let yearsBack: Int?
    let noMemory: String
    let zone: TimeZone
    let hijriSource: HijriSource
    let sightingOffset: Int
}
struct DiaryDayReadConfiguration: Sendable {
    let timeZoneID: String
    let firstCalendar: FirstCalendar
    let hijriSource: HijriSource
    let sightingOffset: Int
    let numerals: NumeralStyle
    let enabledAutoLineKinds: Set<String>
    let showPhoto: Bool
    let showPlace: Bool

    func bothDates(_ day: GregorianDay, calendar: FirstCalendar? = nil) -> String {
        let zone = TimeZone(identifier: timeZoneID) ?? .current
        return DualDate(instant: day.date(in: zone).addingTimeInterval(12 * 3600), timeZone: zone,
            source: hijriSource, sightingOffset: sightingOffset)
            .labels(firstCalendar: calendar ?? firstCalendar, numerals: numerals).combined
    }
}

@MainActor final class AppDiaryService {
    unowned let app: AppSession
    let clock: @MainActor () -> Date
    init(app: AppSession, clock: @escaping @MainActor () -> Date = { prayerUITestClock(.now) }) { self.app = app; self.clock = clock }
    func authorizeRead() throws {
        guard !app.maintenanceInProgress else { throw BackupOperationError.busy }
        guard app.protectedDataAuthorized else { throw DataError.invalidValue("المذكرات غير جاهزة بعد") }
    }
    var digits: MadarNumberFormatter { .init(style: app.string("core.numerals") == "western" ? .western : .hindi) }
    var preferredMatch: FirstCalendar {
        if app.string("notes.match") != "auto" { return FirstCalendar(rawValue: app.string("notes.match")) ?? .gregorian }
        let h = HijriCalendar.date(for: clock(), timeZone: app.activePlace.timeZone,
            source: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: Int(app.number("core.hijriOffset")))
        return h.month == 9 || h.month == 12 || h.month == 10 && h.day <= 3 ? .hijri : .gregorian
    }
    /// «٢ تسجيلات، ١ صورة»: what the page already holds, in one line.
    func attachmentSummary(_ media: [DiaryDisplayMedia]) -> String {
        let audio = media.filter { $0.kind == "audio" }.count, photos = media.filter { $0.kind == "photo" }.count
        let other = media.count - audio - photos
        var parts: [String] = []
        if audio > 0 { parts.append(audio == 1 ? "تسجيل واحد" : audio == 2 ? "تسجيلان" : digitsFormatter.string(audio) + (audio <= 10 ? " تسجيلات" : " تسجيلًا")) }
        if photos > 0 { parts.append(photos == 1 ? "صورة واحدة" : photos == 2 ? "صورتان" : digitsFormatter.string(photos) + (photos <= 10 ? " صور" : " صورة")) }
        if other > 0 { parts.append(other == 1 ? "مرفق واحد" : other == 2 ? "مرفقان" : digitsFormatter.string(other) + (other <= 10 ? " مرفقات" : " مرفقًا")) }
        return parts.joined(separator: "، ") + " في هذه الصفحة"
    }
    private var digitsFormatter: MadarNumberFormatter { .init(style: app.string("core.numerals") == "western" ? .western : .hindi) }
    func hasWelcomed() throws -> Bool {
        try authorizeRead()
        let key = "sys.diaryWelcomeSeen"
        let context = ModelContext(app.container)
        if try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == key && $0.deletedAt == nil && $0.mergedInto == nil })).first?.valueJSON == Data("true".utf8) { return true }
        // An imported/restored diary already belongs to its writer. Open it without
        // an introduction or changing the saved source choices and calendar match.
        var existing = FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })
        existing.fetchLimit = 1
        existing.propertiesToFetch = [\.id]
        return try !context.fetch(existing).isEmpty
    }
    func currentDay() throws -> GregorianDay {
        try authorizeRead()
        return try diaryDay()
    }
    func currentDayOffMain() async throws -> GregorianDay {
        try authorizeRead()
        let container = app.container, revision = app.prayerRevision, generation = app.storeGeneration
        let now = clock(), boundary = DayBoundary(rawValue: app.string("core.dayStart")) ?? .fajr
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let repository = try PrayerRepository(context: ModelContext(container))
            let place = repository.place(at: now), options = repository.calculationOptions(at: now)
            let civil = GregorianDay.containing(now, in: place.timeZone)
            let days = [civil.adding(days: -1), civil].compactMap { PrayerTimesEngine.calculate(day: $0, place: place, options: options) }
            try Task.checkCancellation()
            return try MadarDay.resolve(instant: now, place: place, boundary: boundary, prayerDays: days).date
        }
        let day = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        guard app.prayerRevision == revision, app.storeGeneration == generation, app.container === container else {
            throw CancellationError()
        }
        try authorizeRead()
        return day
    }
    /// V12: the diary's day without a read authorization; reminder scheduling runs while the notes are locked.
    func diaryDay() throws -> GregorianDay {
        let repository = try PrayerRepository(context: ModelContext(app.container)), now = clock(), place = repository.place(at: now), options = repository.calculationOptions(at: now)
        let civil = GregorianDay.containing(now, in: place.timeZone)
        let days = [civil.adding(days: -1), civil].compactMap { PrayerTimesEngine.calculate(day: $0, place: place, options: options) }
        return try MadarDay.resolve(instant: now, place: place, boundary: DayBoundary(rawValue: app.string("core.dayStart")) ?? .fajr, prayerDays: days).date
    }
    func home(match: FirstCalendar? = nil) throws -> DiaryHomeSnapshot {
        try authorizeRead()
        let today = try currentDay(), plan = homePlan(facts: try memoryFacts(), today: today, match: match)
        let context = ModelContext(app.container), keys = Set(plan.rendered.map(\.description))
        let liveKeys = try Self.unfrozenDayKeys(keys, context: context)
        let lines = try DiaryLineRenderer.live(days: liveKeys, context: context)
        return try renderHome(today: today, plan: plan, automaticLines: lines)
    }
    func homeOffMain(match: FirstCalendar? = nil) async throws -> DiaryHomeSnapshot {
        try authorizeRead()
        let today = try await currentDayOffMain(), facts = try await memoryFactsOffMain()
        let configuration = homePlanConfiguration(match: match)
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let plan = Self.projectHomePlan(facts: facts, today: today, configuration: configuration)
            try Task.checkCancellation()
            return plan
        }
        let plan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        let lines = try await liveAutoLinesOffMain(for: plan.rendered)
        try authorizeRead()
        return try await renderHomeOffMain(today: today, plan: plan, automaticLines: lines)
    }
    private func homePlan(facts: [DiaryMemoryDay], today: GregorianDay, match: FirstCalendar?) -> DiaryHomePlan {
        Self.projectHomePlan(facts: facts, today: today, configuration: homePlanConfiguration(match: match))
    }
    private func homePlanConfiguration(match: FirstCalendar?) -> DiaryHomePlanConfiguration {
        let zone = app.activePlace.timeZone
        let hijriSource = HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura
        let sightingOffset = Int(app.number("core.hijriOffset"))
        let resolvedMatch = match ?? preferredMatch
        return DiaryHomePlanConfiguration(match: resolvedMatch, includeDayOne: app.bool("notes.includeDayOne"),
            yearsBack: app.values["notes.yearsBack"]?.number.map(Int.init), noMemory: app.string("notes.noMemory"),
            zone: zone, hijriSource: hijriSource, sightingOffset: sightingOffset)
    }
    nonisolated private static func projectHomePlan(
        facts: [DiaryMemoryDay], today: GregorianDay, configuration: DiaryHomePlanConfiguration
    ) -> DiaryHomePlan {
        let selection = DiaryMemories.select(days: facts, today: today, match: configuration.match,
            includeDayOne: configuration.includeDayOne, yearsBack: configuration.yearsBack, noMemory: configuration.noMemory,
            zone: configuration.zone, hijriSource: configuration.hijriSource, sightingOffset: configuration.sightingOffset)
        let recent = facts.map(\.day).filter { $0 < today }.sorted(by: >).prefix(5)
        let echoes = DiaryMemories.echoes(days: facts, today: today, includeDayOne: configuration.includeDayOne, zone: configuration.zone)
        let visible = Set(selection.days + Array(recent) + echoes.compactMap(\.day))
        return DiaryHomePlan(selection: selection, echoes: echoes, visible: visible, rendered: visible.union([today]))
    }
    private func renderHome(today: GregorianDay, plan: DiaryHomePlan, automaticLines: [String: [DiaryAutoLine]]) throws -> DiaryHomeSnapshot {
        try .init(today: today, selection: plan.selection,
            days: plan.visible.sorted(by: >).map { try self.day($0, liveAutoLines: automaticLines[$0.description] ?? []) }, echoes: plan.echoes,
            todayPage: day(today, liveAutoLines: automaticLines[today.description] ?? []),
            travellingToday: (try? travel(today)) != nil)
    }
    var dayReadConfiguration: DiaryDayReadConfiguration {
        let auto = app.values["notes.autoLines"]?.object ?? [:]
        var kinds = Set(auto.compactMap { $0.value == .bool(true) ? $0.key : nil })
        if auto["habits"] == nil { kinds.insert("habits") }
        kinds.remove("salah") // prayer recording is retired: its auto lines (live or frozen) are not shown
        return .init(timeZoneID: app.activePlace.timeZoneID, firstCalendar: app.diaryFirstCalendar,
            hijriSource: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura,
            sightingOffset: Int(app.number("core.hijriOffset")),
            numerals: app.string("core.numerals") == "western" ? .western : .hindi,
            enabledAutoLineKinds: kinds, showPhoto: app.bool("notes.showPhoto"), showPlace: app.bool("notes.showPlace"))
    }
    private func renderHomeOffMain(today: GregorianDay, plan: DiaryHomePlan, automaticLines: [String: [DiaryAutoLine]]) async throws -> DiaryHomeSnapshot {
        let container = app.container, configuration = dayReadConfiguration, days = plan.rendered
        let worker = Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let eventPlaces = try PrayerRepository(context: context)
            var result: [String: DiaryDisplayDay] = [:]
            result.reserveCapacity(days.count)
            for day in days {
                try Task.checkCancellation()
                result[day.description] = try Self.readDisplayDay(day, context: context,
                    liveAutoLines: automaticLines[day.description] ?? [], configuration: configuration, eventPlaces: eventPlaces)
            }
            return result
        }
        let pages = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try authorizeRead()
        let visible = try plan.visible.sorted(by: >).map { day -> DiaryDisplayDay in
            guard let page = pages[day.description] else { throw DataError.invalidValue("Diary page snapshot") }
            return page
        }
        guard let todayPage = pages[today.description] else { throw DataError.invalidValue("Diary today snapshot") }
        return .init(today: today, selection: plan.selection, days: visible, echoes: plan.echoes, todayPage: todayPage,
                     travellingToday: (try? travel(today)) != nil)
    }
    func memoryFactsOffMain() async throws -> [DiaryMemoryDay] {
        let container = app.container
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let facts = try Self.memoryFacts(context: ModelContext(container))
            try Task.checkCancellation()
            return facts
        }
        let facts = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try authorizeRead()
        return facts
    }
    private func liveAutoLinesOffMain(for days: Set<GregorianDay>) async throws -> [String: [DiaryAutoLine]] {
        let container = app.container, keys = Set(days.map(\.description))
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let context = ModelContext(container)
            let liveKeys = try Self.unfrozenDayKeys(keys, context: context)
            guard !liveKeys.isEmpty else { return (liveKeys, Optional<DiaryAutoLineVisibility>.none, [String: [DiaryAutoLine]]()) }
            let visibility = try DiaryLineRenderer.visibility(context: context)
            let lines = try DiaryLineRenderer.liveWithoutMoney(days: liveKeys, visibility: visibility, context: context)
            try Task.checkCancellation()
            return (liveKeys, Optional(visibility), lines)
        }
        let (liveKeys, visibility, nonMoneyLines) = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try authorizeRead()
        var lines = nonMoneyLines
        if let visibility {
            let moneyLines = try DiaryLineRenderer.liveMoneyLines(days: liveKeys, visibility: visibility, context: ModelContext(container))
            for (key, rows) in moneyLines { lines[key, default: []].append(contentsOf: rows) }
        }
        lines = lines.mapValues { $0.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at } }
        return lines
    }
    nonisolated private static func unfrozenDayKeys(_ keys: Set<String>, context: ModelContext) throws -> Set<String> {
        var liveKeys = keys
        for key in keys {
            try Task.checkCancellation()
            let frozenKey = "sys.diaryAutoLines." + key
            let descriptor = FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == frozenKey && $0.deletedAt == nil && $0.mergedInto == nil })
            if try !context.fetch(descriptor).isEmpty { liveKeys.remove(key) }
        }
        return liveKeys
    }
    /// Memory facts are day keys and booleans only (written, photo, Day One, hidden); no text leaves this function.
    func memoryFacts() throws -> [DiaryMemoryDay] {
        try Self.memoryFacts(context: ModelContext(app.container))
    }
    nonisolated private static func memoryFacts(context: ModelContext) throws -> [DiaryMemoryDay] {
        let pages = try context.fetch(FetchDescriptor<DayPage>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let entries = Self.visible(try context.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil })
        var photoDescriptor = FetchDescriptor<Media>(predicate: #Predicate { $0.kind == "photo" && $0.deletedAt == nil && $0.mergedInto == nil })
        photoDescriptor.propertiesToFetch = [\.id]
        let photos = Set(try context.fetch(photoDescriptor).map(\.id))
        // One pass per table: grouping by day key keeps this linear in the rows (it ran O(days × rows) before).
        var latestPage: [String: DayPage] = [:]
        for page in pages where (latestPage[page.dayKey]?.updatedAt ?? .distantPast) <= page.updatedAt { latestPage[page.dayKey] = page }
        let writtenByDay = Dictionary(grouping: entries, by: \.dayKey)
        let keys = Set(latestPage.keys).union(writtenByDay.keys)
        return keys.compactMap { key -> DiaryMemoryDay? in
            guard let day = try? GregorianDay(key) else { return nil }
            let page = latestPage[key]
            let written = writtenByDay[key] ?? []
            return .init(day: day, hasWriting: written.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                hasPhoto: page?.photoMediaID.map { photos.contains($0) } == true || written.contains { !photos.isDisjoint(with: $0.attachmentMediaIDs) }, dayOne: page?.origin == "dayOne", hidden: page?.hiddenFromMemories ?? false)
        }
    }
    func memorySelection(facts: [DiaryMemoryDay], today: GregorianDay, match: FirstCalendar? = nil) -> DiaryMemorySelection {
        DiaryMemories.select(days: facts, today: today,
            match: match ?? preferredMatch,
            includeDayOne: app.bool("notes.includeDayOne"), yearsBack: app.values["notes.yearsBack"]?.number.map(Int.init),
            noMemory: app.string("notes.noMemory"), zone: app.activePlace.timeZone,
            hijriSource: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: Int(app.number("core.hijriOffset")))
    }
    func day(_ day: GregorianDay) throws -> DiaryDisplayDay {
        try self.day(day, liveAutoLines: nil)
    }
    func dayOffMain(_ day: GregorianDay) async throws -> DiaryDisplayDay {
        try authorizeRead()
        let generation = app.storeGeneration, container = app.container, configuration = dayReadConfiguration
        let liveLines = try await liveAutoLinesOffMain(for: [day])
        try Task.checkCancellation()
        let lines = liveLines[day.description] ?? []
        try authorizeRead()
        guard app.storeGeneration == generation, app.container === container else { throw CancellationError() }
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let context = ModelContext(container), eventPlaces = try PrayerRepository(context: context)
            let page = try Self.readDisplayDay(day, context: context, liveAutoLines: lines,
                configuration: configuration, eventPlaces: eventPlaces)
            try Task.checkCancellation()
            return page
        }
        let page = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        try authorizeRead()
        guard app.storeGeneration == generation, app.container === container else { throw CancellationError() }
        return page
    }
    private func day(_ day: GregorianDay, liveAutoLines: [DiaryAutoLine]?) throws -> DiaryDisplayDay {
        try authorizeRead()
        let context = ModelContext(app.container)
        let autoLines: [DiaryAutoLine]
        if let liveAutoLines { autoLines = liveAutoLines }
        else {
            let frozenKey = "sys.diaryAutoLines." + day.description
            let descriptor = FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == frozenKey && $0.deletedAt == nil && $0.mergedInto == nil })
            autoLines = try context.fetch(descriptor).isEmpty ? DiaryLineRenderer.live(day: day, context: context) : []
        }
        let eventPlaces = try PrayerRepository(context: context)
        return try Self.readDisplayDay(day, context: context, liveAutoLines: autoLines,
            configuration: dayReadConfiguration, eventPlaces: eventPlaces)
    }
    nonisolated private static func readDisplayDay(_ day: GregorianDay, context: ModelContext, liveAutoLines: [DiaryAutoLine], configuration: DiaryDayReadConfiguration, eventPlaces: PrayerRepository) throws -> DiaryDisplayDay {
        try Task.checkCancellation()
        let key = day.description
        func eventTimeZoneID(_ stored: String?, at instant: Date) -> String {
            if let stored, TimeZone(identifier: stored) != nil { return stored }
            return eventPlaces.place(at: instant).timeZoneID
        }
        let all = try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil }, sortBy: [SortDescriptor(\.eventAt)]))
        let chains = Self.revisionChains(all), entries = all.filter { chains.heads.contains($0.id) }
        let deletable = Set(entries.filter { head in
            guard head.source != "autoPinned", ["normal", "late", "ghad"].contains(head.ink) else { return false }
            var family: Set<UUID> = [head.id]
            var changed = true
            while changed {
                changed = false
                for row in all {
                    let parent = row.source == "revision" ? row.sourceID.flatMap(UUID.init(uuidString:)) : nil
                    if family.contains(row.id) || parent.map(family.contains) == true {
                        if family.insert(row.id).inserted { changed = true }
                        if let parent, all.contains(where: { $0.id == parent }), family.insert(parent).inserted { changed = true }
                    }
                }
            }
            return all.filter { family.contains($0.id) }.allSatisfy { $0.source != "autoPinned" }
        }.map(\.id.uuidString))
        let page = try context.fetch(FetchDescriptor<DayPage>(predicate: #Predicate { $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil })).max { $0.updatedAt < $1.updatedAt }
        var lines = entries.map { row in
            let markdown = row.textFormat == "markdown"
            return DiaryDisplayLine(id: row.id.uuidString, at: row.eventAt, text: markdown ? DayOneMarkdown.displayed(row.text) : row.text, kind: row.ink,
                                    tzID: eventTimeZoneID(row.tzID, at: row.eventAt), markdown: markdown ? true : nil)
        }
        let margins = try context.fetch(FetchDescriptor<MarginNote>(
            predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && ($0.targetDayKey == key || $0.writtenDayKey == key) }
        ))
        for margin in margins {
            try Task.checkCancellation()
            let text = margin.targetDayKey == key ? margin.text : "كتبت في هامش " + ((try? GregorianDay(margin.targetDayKey)).map { configuration.bothDates($0, calendar: .gregorian) } ?? margin.targetDayKey) + ": " + margin.text
            lines.append(.init(id: "margin." + margin.id.uuidString, at: margin.writtenAt, text: text, kind: "margin",
                               tzID: eventTimeZoneID(margin.tzID, at: margin.writtenAt)))
        }
        let frozenKey = "sys.diaryAutoLines." + key
        let frozen = try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == frozenKey && $0.deletedAt == nil && $0.mergedInto == nil })).first
        do {
            let auto: [DiaryDisplayLine]
            // Prayer lines were frozen into old days before prayer recording was retired (17 Nov 2026); they stay stored but are no longer shown.
            if let frozen { auto = try JSONDecoder().decode([DiaryDisplayLine].self, from: frozen.valueJSON).filter { $0.kind != "salah" } }
            else { auto = liveAutoLines }
            lines += auto.filter { configuration.enabledAutoLineKinds.contains($0.kind) }.map { line in
                var dated = line
                dated.tzID = eventTimeZoneID(line.tzID, at: line.at)
                return dated
            }
        }
        let mediaLinks = entries.flatMap { entry in (entry.attachmentMediaIDs + (entry.mediaID.map { [$0] } ?? [])).map { (entry.id.uuidString, $0) } }
        let photoIDs = configuration.showPhoto ? (page?.photoMediaID.map { [$0] } ?? []) + entries.flatMap(\.attachmentMediaIDs) : []
        let requestedMediaIDs = Array(Set(mediaLinks.map(\.1) + photoIDs))
        let mediaRows: [Media]
        if requestedMediaIDs.isEmpty { mediaRows = [] }
        else {
            let descriptor = FetchDescriptor<Media>(predicate: #Predicate { requestedMediaIDs.contains($0.id) && $0.deletedAt == nil && $0.mergedInto == nil })
            mediaRows = try context.fetch(descriptor)
        }
        let mediaByID = Dictionary(mediaRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // One reason per attachment that cannot be shown (owner, 13 Dec 2026), from stored facts only: never a download, never a decode here.
        let gaps = mediaRows.isEmpty ? nil : try? MediaGapLookup(context: context, store: MediaFileStore.shared, rows: mediaRows)
        let ownRecordingIDs = Set(entries.compactMap(\.mediaID))
        var attachments: [DiaryDisplayMedia] = []
        for (entry, id) in mediaLinks {
            try Task.checkCancellation()
            guard let row = mediaByID[id] else { continue }
            // Owner setting «عرض الصور»: a photo the setting hides never reaches the page, on any entry.
            if row.kind == "photo", !configuration.showPhoto { continue }
            let gap = gaps?.reason(row)
            // Bytes that are here but were found not to open (or are empty) take the attachment's place with their reason, not a blank tile.
            if row.state != "missing", let gap, gap == .doesNotOpen || gap == .emptyInExport {
                attachments.append(.init(id: row.id, entryID: entry, kind: "unavailable", contentType: row.kind, data: Data(), duration: row.durationS, title: row.title,
                                         ownsLine: ownRecordingIDs.contains(row.id), availability: gap.rawValue))
                continue
            }
            // A stored video is opened by its file, never read whole into the day (the viewer loads it on open).
            if row.kind == "video", row.isFileBacked, let url = row.fileURL() {
                attachments.append(.init(id: row.id, entryID: entry, kind: "video", contentType: row.contentType, data: Data(), duration: row.durationS, title: row.title,
                                         ownsLine: ownRecordingIDs.contains(row.id), fileURL: url))
                continue
            }
            if let data = row.content() {
                let levels = row.audioLevelsJSON.flatMap { try? JSONDecoder().decode([Double].self, from: $0) } ?? []
                attachments.append(.init(id: row.id, entryID: entry, kind: row.kind, contentType: row.contentType, data: data, duration: row.durationS, assetID: DiaryPhotoLink.assetID(sourceID: row.sourceID), title: row.title, levelSamples: levels, ownsLine: ownRecordingIDs.contains(row.id)))
            }
            // N01: an attachment the export did not contain is shown as missing, never invented.
            else if row.state == "missing" {
                attachments.append(.init(id: row.id, entryID: entry, kind: "missing", contentType: row.kind, data: Data(), duration: nil, availability: (gap ?? .unknown).rawValue))
            }
            // The file is in the archive but has no bytes here: it stays on the page as an unavailable card, never vanishes.
            else {
                attachments.append(.init(id: row.id, entryID: entry, kind: "unavailable", contentType: row.kind, data: Data(), duration: row.durationS, title: row.title,
                                         ownsLine: ownRecordingIDs.contains(row.id), availability: row.isWaitingForCloud() ? MediaGapReason.waitingForCloud.rawValue : (gap ?? .lostOnDevice).rawValue))
            }
        }
        var photos = attachments.filter { $0.kind == "photo" }.map { DiaryDisplayPhoto(id: $0.id, data: $0.data) }
        if configuration.showPhoto, let cover = page?.photoMediaID, !photos.contains(where: { $0.id == cover }), let item = mediaByID[cover], item.kind == "photo", let data = item.content() {
            photos.insert(.init(id: cover, data: data), at: 0)
        }
        var photo: Data?
        var photoID: UUID?
        if configuration.showPhoto {
            for id in photoIDs {
                try Task.checkCancellation()
                if let item = mediaByID[id], item.kind == "photo", gaps?.reason(item) == nil, let data = item.content() {
                    photo = data; photoID = id; break
                }
            }
        }
        return .init(day: day, lines: lines.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }, photo: photo,
            place: configuration.showPlace ? entries.compactMap(\.place).first : nil, dayOne: page?.origin == "dayOne", photoID: photoID, media: attachments, photos: photos, marginDays: Dictionary(margins.compactMap { margin in
                guard let day = try? GregorianDay(margin.writtenDayKey) else { return nil }; return ("margin." + margin.id.uuidString, day)
            }, uniquingKeysWith: { first, _ in first }), originals: Dictionary(chains.originals.compactMap { head, root in all.first { $0.id == root }.map { (head.uuidString, $0.text) } }, uniquingKeysWith: { first, _ in first }),
            editable: Set(entries.filter { $0.mediaID == nil && $0.source != "autoPinned" && ["normal", "late", "ghad"].contains($0.ink) }.map(\.id.uuidString)),
            deletable: deletable,
            added: Dictionary(entries.compactMap { head -> (String, Date)? in
                guard head.ink == "late" else { return nil }
                // An edited line is a newer row of the same line: the add time is the first row's.
                let first = chains.originals[head.id].flatMap { root in all.first { $0.id == root } } ?? head
                return (head.id.uuidString, first.createdAt)
            }, uniquingKeysWith: { first, _ in first }))
    }

    /// The lobby needs a count, the latest writing time and one optional photo; building the full diary day also reads
    /// auto-lines, every margin, settings and all attached media, so keep this query scoped to the visible day.
    func lobbySummary(_ day: GregorianDay) throws -> DiaryLobbySummary {
        try authorizeRead()
        let context = ModelContext(app.container), key = day.description
        let allEntries = try context.fetch(FetchDescriptor<Entry>(
            predicate: #Predicate { $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil },
            sortBy: [SortDescriptor(\.eventAt)]
        ))
        let chains = Self.revisionChains(allEntries)
        let entries = allEntries.filter { chains.heads.contains($0.id) }
        let countedEntries = entries.filter { $0.ink == "normal" || $0.ink == "late" }
        let margins = try context.fetch(FetchDescriptor<MarginNote>(
            predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && ($0.targetDayKey == key || $0.writtenDayKey == key) }
        ))
        let latest = (countedEntries.map { ($0.eventAt, $0.tzID) } + margins.map { ($0.writtenAt, $0.tzID) })
            .max { $0.0 < $1.0 }
        var places: PrayerRepository?
        func timeZoneID(_ stored: String?, at instant: Date) -> String {
            if let stored, TimeZone(identifier: stored) != nil { return stored }
            if places == nil { places = try? PrayerRepository(context: context) }
            return places?.place(at: instant).timeZoneID ?? app.activePlace.timeZoneID
        }
        let lastTZID = latest.map { timeZoneID($0.1, at: $0.0) }

        var photo: Data?
        if app.bool("notes.showPhoto"),
           let page = try context.fetch(FetchDescriptor<DayPage>(predicate: #Predicate { $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil }))
            .max(by: { $0.updatedAt < $1.updatedAt }) {
            let mediaIDs = (page.photoMediaID.map { [$0] } ?? []) + entries.flatMap(\.attachmentMediaIDs)
            for id in mediaIDs {
                if let media = try context.fetch(FetchDescriptor<Media>(
                    predicate: #Predicate { $0.id == id && $0.kind == "photo" && $0.deletedAt == nil && $0.mergedInto == nil }
                )).first, let data = media.content() {
                    photo = data
                    break
                }
            }
        }
        // The lobby card quotes the day's latest written line instead of only counting it.
        let lastText = countedEntries.filter { $0.mediaID == nil }.max { $0.eventAt < $1.eventAt }
            .map { ($0.textFormat == "markdown" ? DayOneMarkdown.plain($0.text) : $0.text).trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        return DiaryLobbySummary(count: countedEntries.count + margins.count, lastText: lastText, last: latest?.0, lastTZID: lastTZID, photo: photo)
    }

    /// Authored text for a user-requested, temporary AI analysis.
    /// Sealed letters, photos, generated lines, and deleted/replaced revisions are excluded.
    func analysisRecords(from start: GregorianDay? = nil, through end: GregorianDay? = nil) throws -> [MadarAIDiaryRecord] {
        try authorizeRead()
        let context = ModelContext(app.container)
        // Day keys sort as text, so the range is cut in the store instead of reading every line ever written.
        let firstKey = start?.description ?? "0000-00-00", lastKey = end?.description ?? "9999-99-99"
        let allEntries = try context.fetch(FetchDescriptor<Entry>(
            predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= firstKey && $0.dayKey <= lastKey },
            sortBy: [SortDescriptor(\.eventAt)]
        ))
        let entries = Self.visible(allEntries).filter { row in
            guard row.source != "autoPinned", ["normal", "late", "ghad"].contains(row.ink),
                  !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let day = try? GregorianDay(row.dayKey) else { return false }
            return (start.map { day >= $0 } ?? true) && (end.map { day <= $0 } ?? true)
        }
        var records = entries.compactMap { row -> MadarAIDiaryRecord? in
            guard let day = try? GregorianDay(row.dayKey) else { return nil }
            let text = row.textFormat == "markdown" ? DayOneMarkdown.plain(row.text) : row.text
            return .init(id: row.id.uuidString, dayKey: day.description, kind: "كتابة", text: text)
        }

        func inAnalysisRange(_ key: String) -> GregorianDay? {
            guard let day = try? GregorianDay(key), (start.map { day >= $0 } ?? true),
                  (end.map { day <= $0 } ?? true) else { return nil }
            return day
        }
        let margins = try context.fetch(FetchDescriptor<MarginNote>(
            predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }
        )).compactMap { row -> MadarAIDiaryRecord? in
            guard !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let written = inAnalysisRange(row.writtenDayKey)
            let target = inAnalysisRange(row.targetDayKey)
            guard written != nil || target != nil,
                  let writtenDate = try? GregorianDay(row.writtenDayKey),
                  let targetDate = try? GregorianDay(row.targetDayKey) else { return nil }
            // A margin is visible on both its writing day and its target page; include it once per selected scope.
            let displayDay = written ?? target ?? writtenDate
            let prefix = targetDate == writtenDate
                ? "هامش: "
                : "هامش على \(bothDates(targetDate, calendar: .gregorian))، كُتب في \(bothDates(writtenDate, calendar: .gregorian)): "
            return .init(id: "margin." + row.id.uuidString, dayKey: displayDay.description, kind: "هامش", text: prefix + row.text)
        }
        records += margins

        return records.sorted { $0.dayKey == $1.dayKey ? $0.id < $1.id : $0.dayKey < $1.dayKey }
    }

    func dateTitle(_ day: GregorianDay, calendar: FirstCalendar) -> String {
        let labels = dateLabels(day, first: calendar)
        let suffix = calendar == .hijri ? " هـ" : " م"
        return String(labels.primary.dropLast(suffix.count))
    }

    /// Resolves a live, visible entry through its stored day key. A stale revision
    /// or tombstone never redirects to a different page.
    func entryDay(_ id: UUID) throws -> GregorianDay? {
        try authorizeRead()
        let context = ModelContext(app.container)
        let entries = try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        guard let entry = Self.visible(entries).first(where: { $0.id == id }) else { return nil }
        return try GregorianDay(entry.dayKey)
    }

    func prepareClosedDay(_ day: GregorianDay) async throws {
        _ = try await prepareClosedDays([day])
    }
    @discardableResult func prepareClosedDays(_ days: Set<GregorianDay>) async throws -> Bool {
        try authorizeRead()
        guard !days.isEmpty else { return false }
        // The page snapshot may have crossed a prayer-day or settings boundary before this write begins.
        // Resolve the live boundary here so a stale snapshot cannot freeze the current day.
        let today = try await currentDayOffMain()
        let closed = days.filter { $0 < today }
        guard !closed.isEmpty else { return false }
        let prefix = "sys.diaryAutoLines."
        let keys = closed.map { prefix + $0.description }
        let descriptor = FetchDescriptor<DeviceSetting>(predicate: #Predicate {
            keys.contains($0.key) && $0.deletedAt == nil && $0.mergedInto == nil
        })
        let existing = Set(try ModelContext(app.container).fetch(descriptor).map(\.key))
        var changed = false
        for day in closed.sorted() {
            try Task.checkCancellation()
            let key = prefix + day.description
            if !existing.contains(key) {
                try await app.executeDiaryCommand("diary.freezeDay", payload: ["dayKey": .string(day.description)])
                changed = true
            }
        }
        return changed
    }
    /// Hidden problem 28: a DateFormatter costs far more to build than to use; one per (format, locale, zone) is kept and reused.
    private static let formatterLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]
    private static func formatter(_ format: String, locale: String, zone: TimeZone, gregorian: Bool) -> DateFormatter {
        formatterLock.lock(); defer { formatterLock.unlock() }
        let key = format + "|" + locale + "|" + zone.identifier + (gregorian ? "|g" : "")
        if let cached = formatters[key] { return cached }
        let f = DateFormatter(); f.locale = Locale(identifier: locale); if gregorian { f.calendar = Calendar(identifier: .gregorian) }
        f.timeZone = zone; f.dateFormat = format; formatters[key] = f; return f
    }
    func time(_ at: Date, zone: String? = nil) -> String {
        Self.formatter("h:mm a", locale: app.string("core.numerals") == "western" ? "ar_SA@numbers=latn" : "ar_SA@numbers=arab",
                       zone: zone.flatMap(TimeZone.init(identifier:)) ?? app.activePlace.timeZone, gregorian: false).string(from: at)
    }
    func weekday(_ day: GregorianDay) -> String {
        Self.formatter("EEEE", locale: "ar_SA", zone: app.activePlace.timeZone, gregorian: true).string(from: day.date(in: app.activePlace.timeZone))
    }
    func comparisons(since day: GregorianDay) throws -> [(String, String)] {
        try authorizeRead()
        let context = ModelContext(app.container), today = try currentDay()
        let metrics = app.values["notes.sinceMetrics"]?.array?.compactMap(\.string) ?? []
        var result: [(String, String)] = []
        if metrics.contains("sadr") {
            let rows = try context.fetch(FetchDescriptor<HifzSession>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.kind == "hifz" && $0.dayKey <= today.description }
            if let first = rows.map(\.dayKey).min(), first <= day.description {
                let catalog = try QuranResources.catalog()
                func count(through key: String) throws -> Int {
                    let facts = try rows.filter { $0.dayKey <= key }.map { row in QuranCoverageSession(id: row.id.uuidString, kind: .hifz, ayahs: try QuranAyahRange(first: row.fromAyah, last: row.toAyah), endedAt: row.endedAt) }
                    return try QuranCoverageEngine.summarize(sessions: facts, catalog: catalog).completedPages.count
                }
                let now = try count(through: today.description)
                // The noun agrees with the number beside it: «٥ أوجه»، «١٢ وجهًا».
                let noun = now == 1 ? "وجه" : now == 2 ? "وجهان" : (3...10).contains(now % 100) || now == 0 ? "أوجه" : "وجهًا"
                result.append(("في صدرك", digits.string(try count(through: day.description)) + " ← " + digits.string(now) + " " + noun))
            } else { result.append(("في صدرك", "لم يكن مدار يسجّل هذا بعد")) }
        }
        if metrics.contains("fajrJamaah") {
            let first = try PrayerRepository(context: context).tracking(at: clock()).day
            let logs = try context.fetch(FetchDescriptor<PrayerLog>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.prayer == "fajr" && ["jamaah", "alone", "qada"].contains($0.status) }
            func ratio(through end: GregorianDay) -> String {
                guard end >= first else { return "لم يكن مدار يسجّل هذا بعد" }
                let start = max(first, end.adding(days: -29))
                let window = logs.filter { $0.dayKey >= start.description && $0.dayKey <= end.description }
                let recorded = Set(window.map(\.dayKey)), jamaah = Set(window.filter { $0.status == "jamaah" }.map(\.dayKey))
                guard !recorded.isEmpty else { return "لا تسجيل للفجر في هذه الفترة" }
                let n = recorded.count
                let days = n == 1 ? "يوم مسجّل" : n == 2 ? "يومين مسجّلين" : (3...10).contains(n % 100) ? "أيام مسجّلة" : "يومًا مسجّلًا"
                return digits.string(jamaah.count) + " من " + digits.string(n) + " " + days
            }
            result.append(("الفجر جماعة", ratio(through: day) + " ← " + ratio(through: today)))
        }
        return result
    }
    func distance(_ day: GregorianDay, _ today: GregorianDay) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = app.activePlace.timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: day.date(in: app.activePlace.timeZone), to: today.date(in: app.activePlace.timeZone))
        func unit(_ count: Int, _ one: String, _ two: String, _ few: String, _ many: String) -> String? {
            guard count > 0 else { return nil }
            if count == 1 { return one }; if count == 2 { return two }
            return digits.string(count) + " " + ((3...10).contains(count % 100) ? few : many)
        }
        let values = [unit(parts.year ?? 0, "سنة", "سنتين", "سنوات", "سنةً"), unit(parts.month ?? 0, "شهر", "شهرين", "أشهر", "شهرًا"), unit(parts.day ?? 0, "يوم", "يومين", "أيام", "يومًا")].compactMap { $0 }
        return values.isEmpty ? "اليوم" : "قبل " + values.joined(separator: " و")
    }

}

extension AppDiaryService {
    /// RD1 single choke point: every diary reader shows only the newest row of an edited line.
    nonisolated static func revisionChains(_ entries: [Entry]) -> DiaryRevisionChains {
        DiaryRevisionChains(entries.map { .init(id: $0.id, replaces: $0.source == "revision" ? $0.sourceID.flatMap(UUID.init(uuidString:)) : nil) })
    }
    nonisolated static func visible(_ entries: [Entry]) -> [Entry] { let chains = revisionChains(entries); return entries.filter { chains.heads.contains($0.id) } }
    /// Returns the id a revision would take: after the freeze the corrected line is a new row with it (before, the line keeps its id).
    @discardableResult func edit(_ line: String, text: String, expectedContainer: ModelContainer? = nil) async throws -> String {
        let revision = UUID().uuidString
        try await app.executeDiaryCommand("diary.editEntry", payload: ["entryID": .string(line), "revisionID": .string(revision), "text": .string(text)],
                                          expectedContainer: expectedContainer)
        let container = expectedContainer ?? app.container
        guard app.container === container else { throw CancellationError() }
        guard let lineID = UUID(uuidString: line), let revisionID = UUID(uuidString: revision) else {
            throw DataError.invalidValue("تعذّر تحديد السطر المحفوظ")
        }
        let context = ModelContext(container)
        let liveRows = try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }))
        // Before the freeze, the command edits the existing row in place; after it, it inserts the proposed revision id.
        // Return the actual stored head so another correction in the same session never follows a phantom UUID.
        if let savedRevision = liveRows.first(where: { $0.id == revisionID && $0.source == "revision" }) {
            return savedRevision.id.uuidString
        }
        if let savedLine = liveRows.first(where: { $0.id == lineID }) {
            return savedLine.id.uuidString
        }
        throw DataError.invalidValue("تعذّر العثور على السطر بعد حفظه")
    }
}
