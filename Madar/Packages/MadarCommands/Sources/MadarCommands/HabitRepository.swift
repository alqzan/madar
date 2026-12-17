import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarPrayer
import MadarQuran

public struct HabitReading: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let source: String?
    public let archived: Bool
    public let homeOnly: Bool
    public let reminder: String
    public let summary: HabitSummary
    public let firstEffectiveFrom: GregorianDay
    public let paused: Bool
    public let isNow: Bool
    /// Days the habit was done, newest first, each with the diary line linked to it (item 26 «منذ آخر مرة»).
    public var times: [HabitTime] = []
    public var lastTime: HabitTime? { times.first }
    /// Every pause and home-only trip freeze of this habit; a day inside one never counts.
    public var breaks: [HabitBreak] = []
    /// The newest saved rule, also before the habit starts (D6): the editor shows it instead of a default rule.
    public var latestRule: HabitRule? = nil
    /// When the newest logged times happened (up to 14, newest first); a push habit with no window is reminded at their median.
    public var eventTimes: [Date] = []
    /// Every instant a log was made (up to 800, newest first): the hour chart of the habits room reads it.
    public var loggedAt: [Date] = []
    /// Times of logs made at the moment they happened (a backfilled past day is stamped at noon and is left out): the sample
    /// the reminder-time suggestion reads (newest first, up to 60).
    public var liveTimes: [Date] = []
    /// The saved versions of the rule dated after today, oldest first: the steps of a growing goal or a Ramadan window.
    public var upcomingRules: [HabitRule] = []
    /// A habit you quit (owner, 17 Nov 2026, idea 10): never «open», never asked, logged only by an explicit slip.
    public var quitting: Bool { (summary.current?.rule ?? latestRule)?.measure == .abstain }
    public func refreshed(in readings: [HabitReading]) -> HabitReading? {
        readings.first { $0.id == id }
    }
}
public struct HabitTime: Equatable, Sendable {
    public let day: GregorianDay
    public let entryID: UUID?
}
public struct HabitRepository {
    public let context: ModelContext
    public init(context: ModelContext) { self.context = context }
    static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    static func rule(_ row: HabitPolicy) throws -> HabitRule {
        var r = HabitRule(effectiveFrom: try GregorianDay(row.effectiveFrom))
        r.frequency = HabitFrequency(rawValue: row.frequency) ?? .daily; r.measure = HabitMeasure(rawValue: row.measure) ?? .once
        r.target = row.target ?? 1; r.minimum = row.minimum; r.unit = row.unit
        r.weekdays = (row.weekdays ?? []).compactMap { weekdays.firstIndex(of: $0).map { $0 + 1 } }
        r.restWeekdays = (row.restWeekdays ?? []).compactMap { weekdays.firstIndex(of: $0).map { $0 + 1 } }
        r.monthDays = row.monthDays ?? []; r.hijri = row.monthCalendar == "hijri"; r.yearMonth = row.yearMonth ?? 1; r.yearDay = row.yearDay ?? 1
        r.windowAnchor = row.windowAnchor.flatMap(Prayer.init(rawValue:)); r.windowStart = row.windowStartMin; r.windowEnd = row.windowEndMin
        r.intervalDays = r.frequency == .interval ? row.intervalDays.map { max(1, $0) } : nil // a stored 0 would divide by zero on restore
        return r
    }
    static func apply(_ rule: HabitRule, to row: HabitPolicy) {
        row.effectiveFrom = rule.effectiveFrom.description; row.frequency = rule.frequency.rawValue; row.measure = rule.measure.rawValue
        row.unit = rule.unit; row.target = rule.target; row.minimum = rule.minimum
        row.weekdays = rule.weekdays.map { weekdays[$0-1] }; row.restWeekdays = rule.restWeekdays.map { weekdays[$0-1] }
        row.monthDays = rule.monthDays; row.monthCalendar = rule.hijri ? "hijri" : "gregorian"; row.yearMonth = rule.yearMonth; row.yearDay = rule.yearDay
        row.windowAnchor = rule.windowAnchor?.rawValue; row.windowStartMin = rule.windowStart; row.windowEndMin = rule.windowEnd
        row.intervalDays = rule.intervalDays
    }
    static func travelDay(at instant: Date, place: ActivePlace, boundary: DayBoundary, options: PrayerCalculationOptions) -> GregorianDay {
        let civil = GregorianDay.containing(instant, in: place.timeZone)
        guard boundary != .midnight else { return civil }
        let days = [civil.adding(days: -1), civil].compactMap { PrayerTimesEngine.calculate(day: $0, place: place, options: options) }
        return (try? MadarDay.resolve(instant: instant, place: place, boundary: boundary, prayerDays: days).date) ?? civil
    }
    static func travelBreak(start: Date, end: Date?, place: ActivePlace, boundary: DayBoundary, options: PrayerCalculationOptions) -> HabitBreak {
        let from = travelDay(at: start, place: place, boundary: boundary, options: options)
        let returnDay = end.map { travelDay(at: $0, place: place, boundary: boundary, options: options) }
        // Trips use half-open instants, but habits are evaluated in whole day buckets.
        // Keep the travel day frozen when departure and return share one date instead of
        // constructing an empty [day, day) break.
        let until = returnDay == from ? from.adding(days: 1) : returnDay
        return HabitBreak(from: from, until: until)
    }
    public func reading(id: UUID, at now: Date) throws -> HabitReading? {
        try readings(at: now, includeQuitting: true, onlyHabitID: id).first
    }
    public func readings(at now: Date, includeArchived: Bool = false, liveHealth: [UUID:Int] = [:], includeQuitting: Bool = false, onlyHabitID: UUID? = nil) throws -> [HabitReading] {
        // A habit left behind (idea 10) is never a due item: lobby lists, notifications, widgets and intents read without it; only the room and its detail ask for it.
        let all = try allReadings(at: now, includeArchived: includeArchived, liveHealth: liveHealth, onlyHabitID: onlyHabitID)
        return includeQuitting ? all : all.filter { !$0.quitting }
    }
    private func allReadings(at now: Date, includeArchived: Bool, liveHealth: [UUID:Int], onlyHabitID: UUID?) throws -> [HabitReading] {
        let settings = try SettingsStore(context: context), prayers = try PrayerRepository(context: context), place = prayers.place(at: now)
        let today = try DiaryLineRenderer.today(context: context, now: now)
        let boundary = DayBoundary(rawValue: try settings.value(for: "core.dayStart").string ?? "fajr") ?? .fajr
        let calendar = MadarCalendarDays(zone: place.timeZone, source: HijriSource(rawValue: (try settings.value(for: "core.hijriSource")).string ?? "ummAlQura") ?? .ummAlQura, offset: Int((try settings.value(for: "core.hijriOffset")).number ?? 0))
        let policies: [HabitPolicy], events: [HabitEvent], pauses: [HabitPause], legacy: [HabitLog], fetchedHabits: [Habit]
        if let onlyHabitID {
            let id = onlyHabitID
            policies = try context.fetch(FetchDescriptor<HabitPolicy>(predicate: #Predicate { $0.habitID == id && $0.deletedAt == nil && $0.mergedInto == nil }))
            events = try context.fetch(FetchDescriptor<HabitEvent>(predicate: #Predicate { $0.habitID == id && $0.deletedAt == nil && $0.mergedInto == nil }))
            pauses = try context.fetch(FetchDescriptor<HabitPause>(predicate: #Predicate { $0.habitID == id && $0.deletedAt == nil && $0.mergedInto == nil }))
            legacy = try context.fetch(FetchDescriptor<HabitLog>(predicate: #Predicate { $0.habitID == id && $0.deletedAt == nil && $0.mergedInto == nil }))
            fetchedHabits = try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id && $0.deletedAt == nil && $0.mergedInto == nil }))
        } else {
            policies = try context.fetch(FetchDescriptor<HabitPolicy>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
            events = try context.fetch(FetchDescriptor<HabitEvent>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
            pauses = try context.fetch(FetchDescriptor<HabitPause>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
            legacy = try context.fetch(FetchDescriptor<HabitLog>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
            fetchedHabits = try context.fetch(FetchDescriptor<Habit>())
        }
        let trips = try context.fetch(FetchDescriptor<Trip>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.start != nil }
        let habits = fetchedHabits.filter { $0.deletedAt == nil && $0.mergedInto == nil && (includeArchived || $0.archivedAt == nil) }.sorted { $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order }
        // Group the rows once: each habit then reads its own rows instead of scanning every row three or four times.
        let policiesByHabit = Dictionary(grouping: policies, by: \.habitID)
        let eventsByHabit = Dictionary(grouping: events, by: \.habitID)
        let pausesByHabit = Dictionary(grouping: pauses, by: \.habitID)
        let legacyByHabit = Dictionary(grouping: legacy, by: \.habitID)
        let weekHistory = try HabitWeekHistory.load(context)
        // Linked sources do not depend on the habit, so each is read once per call.
        var jamaahCache: (facts: [HabitFact], streak: Int)?
        var reviewCache: (facts: [HabitFact], streak: Int)?
        var readingCache: [HabitFact]?
        var diaryCache: [HabitFact]?
        var wirdCache: (facts: [HabitFact], streak: Int)?
        // The review and wird habits read the same Quran snapshot; build it once per call.
        var quranCache: QuranDataSnapshot?
        func quranSnapshot() throws -> QuranDataSnapshot {
            if let quranCache { return quranCache }
            let built = try QuranRepository(context: context, catalog: QuranResources.catalog()).snapshot(at: now)
            quranCache = built
            return built
        }
        var result: [HabitReading] = []
        for habit in habits {
            let habitEvents = eventsByHabit[habit.id] ?? []
            let rules = try (policiesByHabit[habit.id] ?? []).map(Self.rule)
            let epochs=habitEvents.filter{$0.calendarSource != nil}.sorted { $0.dayKey == $1.dayKey ? $0.updatedAt < $1.updatedAt : $0.dayKey < $1.dayKey }
            var breaks = try (pausesByHabit[habit.id] ?? []).map { p -> HabitBreak in
                var until = try p.toDayKey.map(GregorianDay.init)
                // D7 (owner, 27 Oct / 11 Nov 2026): a trip dismissed with a recorded date ends its pause on that day.
                if let tripID = p.tripID, let trip = trips.first(where: { $0.id == tripID }),
                   let end = trip.dismissed && trip.dismissedAt != nil ? min(trip.end ?? .distantFuture, trip.dismissedAt!) : trip.end,
                   let tripPlace = try? ActivePlace(latitude: trip.lat, longitude: trip.lon, timeZoneID: trip.tzID) {
                    until = Self.travelDay(at: end, place: tripPlace, boundary: boundary, options: prayers.tripOptions)
                }
                return .init(from: try GregorianDay(p.fromDayKey), until: until)
            }
            if habit.homeOnly, (try settings.value(for: "bahw.travelFreezesHome")) == .bool(true) {
                // A dismissed trip freezes the habit only up to its dismissal day (D7); one dismissed before V18 has no date and none.
                breaks += trips.filter { !$0.dismissed || $0.dismissedAt != nil }.compactMap { trip in
                    guard let start = trip.start,
                          let tripPlace = try? ActivePlace(latitude: trip.lat, longitude: trip.lon, timeZoneID: trip.tzID) else { return nil }
                    let end = trip.dismissed ? min(trip.end ?? .distantFuture, trip.dismissedAt ?? .distantFuture) : trip.end
                    return Self.travelBreak(start: start, end: end, place: tripPlace, boundary: boundary, options: prayers.tripOptions)
                }
            }
            var facts = try habitEvents.filter { $0.delta != 0 }.map { HabitFact(id: $0.id, day: try GregorianDay($0.dayKey), periodKey: $0.periodKey, delta: $0.delta, unit: $0.unit) }
            facts += (legacyByHabit[habit.id] ?? []).map { .init(id: $0.id, day: (try? GregorianDay($0.periodKey)) ?? GregorianDay.containing($0.eventAt, in: TimeZone(identifier: $0.tzID) ?? place.timeZone), periodKey: $0.periodKey, delta: $0.value) }
            var ownerStreak: Int? = nil
            if let source = habit.linkedSource {
                if source != "walking" { facts = [] }
                switch source {
                case "walking":
                    facts = facts.map { fact in
                        let unit = rules.filter{$0.effectiveFrom<=fact.day}.max(by:{$0.effectiveFrom<$1.effectiveFrom})?.unit
                        return HabitFact(id:fact.id,day:fact.day,periodKey:"",delta:fact.delta,unit:unit)
                    }
                    if let value=liveHealth[habit.id],let rule=rules.max(by:{$0.effectiveFrom<$1.effectiveFrom}) {facts.append(.init(id:StableIdentity.uuid(for:"live-health:\(habit.id):\(today)"),day:today,periodKey:"",delta:value,unit:rule.unit))}

                case "jamaah":
                    if jamaahCache == nil {
                        jamaahCache = (try context.fetch(FetchDescriptor<PrayerLog>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.status == "jamaah" }.map { .init(id: $0.id, day: try GregorianDay($0.dayKey), periodKey: "", delta: 1) },
                                       try prayers.snapshot(now: now).statistics.congregationStreak)
                    }
                    facts = jamaahCache!.facts; ownerStreak = jamaahCache!.streak
                case "review":
                    if reviewCache == nil {
                        let snapshot = try quranSnapshot()
                        var seen = Set<String>()
                        let reviewFacts: [HabitFact] = snapshot.sessions.filter { [.review, .free, .qiyam].contains($0.kind) }.flatMap { session in
                            session.grades.compactMap { grade -> HabitFact? in
                                guard seen.insert(session.dayKey.description + ":" + String(grade.page)).inserted else { return nil }
                                return HabitFact(id: StableIdentity.uuid(for: "habit-review:\(session.dayKey):\(grade.page)"), day: session.dayKey, periodKey: "", delta: 1)
                            }
                        }
                        reviewCache = (reviewFacts, QuranProgressEngine.streak(activities: snapshot.activities, through: today, restDay: snapshot.restDay).days)
                    }
                    facts = reviewCache!.facts; ownerStreak = reviewCache!.streak
                case "reading":
                    // §7.6: a session under 60 active seconds keeps its place but never counts for the habit.
                    // Both units are offered per day; the engine keeps the one the period's rule measures.
                    // Owner, 30 Oct: «فصول» is the third unit, counted from the pages read and the book's outline (a book with no outline adds none).
                    // Owner, 15 Dec (بند ١٥): a paper page advance (`manual`, no seconds) adds its pages and chapters, never minutes.
                    if let cached = readingCache { facts = cached; break }
                    var seconds: [String: Int] = [:], pages: [String: Int] = [:], chapters: [String: Double] = [:], timedDays = Set<String>()
                    let outlines = Dictionary(try context.fetch(FetchDescriptor<Book>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }.map { ($0.id, ($0.pages, ReadingChapters.chapterCount(tocJSON: $0.tocJSON))) }, uniquingKeysWith: { first, _ in first })
                    for row in try context.fetch(FetchDescriptor<ReadingSession>()) where row.deletedAt == nil && row.mergedInto == nil && !row.dayKey.isEmpty
                        && ReadingCredit.counts(activeSeconds: row.activeSeconds, source: row.source, pagesCounted: row.pagesCounted) {
                        if ReadingCredit.isTimed(activeSeconds: row.activeSeconds) { seconds[row.dayKey, default: 0] += row.activeSeconds; timedDays.insert(row.dayKey) }
                        pages[row.dayKey, default: 0] += max(0, row.pagesCounted)
                        if let id = row.bookID, let outline = outlines[id], let share = ReadingChapters.chapters(pagesRead: row.pagesCounted, bookPages: outline.0, chapterCount: outline.1) { chapters[row.dayKey, default: 0] += share }
                    }
                    facts = try Set(pages.keys).union(timedDays).sorted().flatMap { key -> [HabitFact] in
                        let day = try GregorianDay(key)
                        let minutes = timedDays.contains(key) ? [HabitFact(id: StableIdentity.uuid(for: "habit-reading:\(key):minutes"), day: day, periodKey: "", delta: seconds[key, default: 0] / 60, unit: "minutes")] : []
                        return minutes + [
                                HabitFact(id: StableIdentity.uuid(for: "habit-reading:\(key):pages"), day: day, periodKey: "", delta: pages[key, default: 0], unit: "pages"),
                                HabitFact(id: StableIdentity.uuid(for: "habit-reading:\(key):chapters"), day: day, periodKey: "", delta: Int(chapters[key, default: 0].rounded(.down)), unit: "chapters")]
                    }
                    readingCache = facts
                case "wird":
                    // Owner, 6 Nov 2026 («عادات التطبيق… والورد»): one time per day on which a new hifz portion was
                    // recorded in the Quran room (a hifz session with its ayahs, not deleted), the Quran's own fact.
                    if wirdCache == nil {
                        let snapshot = try quranSnapshot()
                        let days = Set(snapshot.activities.filter { $0.kind == .hifz && $0.countsForStreak }.map(\.dayKey))
                        wirdCache = (days.sorted().map { HabitFact(id: StableIdentity.uuid(for: "habit-wird:\($0)"), day: $0, periodKey: "", delta: 1) },
                                     QuranProgressEngine.streak(activities: snapshot.activities, through: today, restDay: snapshot.restDay).days)
                    }
                    facts = wirdCache!.facts; ownerStreak = wirdCache!.streak
                case "diaryLine":
                    if let cached = diaryCache { facts = cached; break }
                    let entries = try context.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && $0.source != "autoPinned" && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    let chains = DiaryRevisionChains(entries.map { .init(id: $0.id, replaces: $0.source == "revision" ? $0.sourceID.flatMap(UUID.init(uuidString:)) : nil) })
                    facts = try entries.filter { chains.heads.contains($0.id) }.map { .init(id: $0.id, day: try GregorianDay($0.dayKey), periodKey: "", delta: 1) }
                    diaryCache = facts
                    // Diary has no independent streak counter; no second competing definition is exposed.
                default: continue
                }
            }
            let firstDay = rules.map(\.effectiveFrom).min() ?? today
            let fallbackWeek = try settings.value(for: "core.weekStart").string ?? "saturday"
            let initialWeek = weekHistory.flatMap { h in h.changes.last(where: { $0.day < firstDay.description })?.start ?? h.initial } ?? fallbackWeek
            let legacyWeekChanges = try (weekHistory?.changes ?? []).filter { $0.day >= firstDay.description }.map { HabitWeekChange(day: try GregorianDay($0.day), start: MadarWeekStart(rawValue: $0.start) ?? .saturday) }
            let initialEpoch=epochs.first
            let epochCalendar=MadarCalendarDays(zone:calendar.zone,source:initialEpoch?.calendarSource.flatMap(HijriSource.init(rawValue:)) ?? calendar.source,offset:initialEpoch?.calendarOffset ?? calendar.offset)
            let calendarChanges=try epochs.map { HabitCalendarChange(day:try GregorianDay($0.dayKey),source:$0.calendarSource.flatMap(HijriSource.init(rawValue:)) ?? calendar.source,offset:$0.calendarOffset ?? calendar.offset) }
            let weekChanges=epochs.isEmpty ? legacyWeekChanges : try epochs.map {HabitWeekChange(day:try GregorianDay($0.dayKey),start:$0.weekStart.flatMap(MadarWeekStart.init(rawValue:)) ?? MadarWeekStart(rawValue: initialWeek) ?? .saturday)}
            let epochWeek=initialEpoch?.weekStart ?? initialWeek
            let summary = try HabitEngine.evaluate(rules: rules, facts: facts, pauses: breaks, today: today, days: epochCalendar,
                weekStart: MadarWeekStart(rawValue: epochWeek) ?? .saturday, weekChanges: weekChanges, calendarChanges:calendarChanges,
                breakAfter: Int((try settings.value(for: "bahw.streakBreakAfter")).number ?? 2), ownerStreak: ownerStreak, earnedRestEvery: 30)
            let civil = GregorianDay.containing(now, in: place.timeZone), options = prayers.activeTrip(at: now) == nil ? prayers.options : prayers.tripOptions
            let window = summary.current.flatMap { current in
                [civil.adding(days: -1), civil].compactMap { day -> DateInterval? in
                    let anchor = PrayerTimesEngine.calculate(day: day, place: place, options: options)
                    guard let candidate = HabitEngine.window(rule: current.rule, civilDay: day, place: place, prayer: anchor) else { return nil }
                    let startDay = GregorianDay.containing(candidate.start, in: place.timeZone)
                    let startPrayers = PrayerTimesEngine.calculate(day: startDay, place: place, options: options).map { [$0] } ?? []
                    guard let owned = try? MadarDay.resolve(instant: candidate.start, place: place, boundary: boundary, prayerDays: startPrayers), owned.date == today else { return nil }
                    return candidate
                }.first { now >= $0.start && now < $0.end }
            }
            // A day counts as done when its logged times net above zero (an undo writes the inverse event).
            let links = Dictionary(habitEvents.filter { $0.delta > 0 && $0.entryID != nil }.sorted { $0.updatedAt < $1.updatedAt }.map { ($0.dayKey, $0.entryID!) }, uniquingKeysWith: { _, b in b })
            // Owner, 15 Dec (بند ١٥): a paper-only reading day has pages but no minutes, so a minutes reading habit counts only
            // its minutes facts; pages and chapters habits keep counting any reading day as before.
            let measuresMinutes = habit.linkedSource == "reading" && rules.max(by: { $0.effectiveFrom < $1.effectiveFrom })?.unit == "minutes"
            let counted = measuresMinutes ? facts.filter { $0.unit == "minutes" } : facts
            let net = Dictionary(counted.map { ($0.day, $0.delta) }, uniquingKeysWith: +)
            let times = net.filter { $0.value > 0 && $0.key <= today }.keys.sorted(by: >).map { HabitTime(day: $0, entryID: links[$0.description]) }
            result.append(.init(id: habit.id, name: habit.name, source: habit.linkedSource, archived: habit.archivedAt != nil, homeOnly: habit.homeOnly, reminder: habit.reminder, summary: summary, firstEffectiveFrom: firstDay, paused: breaks.contains { $0.contains(today) }, isNow: summary.current.map { HabitEngine.isNow($0, today: today, instant: now, window: window, pauses: breaks) } ?? false, times: times, breaks: breaks,
                                 latestRule: rules.max { $0.effectiveFrom < $1.effectiveFrom },
                                 eventTimes: habitEvents.filter { $0.delta > 0 }.map(\.eventAt).sorted(by: >).prefix(RoomReminders.learnedTimeSample).map { $0 },
                                 loggedAt: habitEvents.filter { $0.delta > 0 }.map(\.eventAt).sorted(by: >).prefix(800).map { $0 },
                                 liveTimes: habitEvents.filter { $0.delta > 0 && abs($0.createdAt.timeIntervalSince($0.eventAt)) < 60 }.map(\.eventAt).sorted(by: >).prefix(60).map { $0 },
                                 upcomingRules: rules.filter { $0.effectiveFrom > today }.sorted { $0.effectiveFrom < $1.effectiveFrom }))
        }
        return result
    }
}
