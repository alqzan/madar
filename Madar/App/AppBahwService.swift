import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarPrayer
import MadarCommands
import MadarSnapshots

struct BahwHabitOrbitPeriod: Equatable {
    let elapsed: Int
    let length: Int
}

struct BahwHabitOrbitSchedule {
    let key: [Int]
    let dayStart: Date?
    let nextDayStart: Date?
    let periods: [HabitFrequency: BahwHabitOrbitPeriod]
}

/// §7.1 lobby read models. Every number is read from the room that owns it; the lobby stores only its layout.
struct BahwQuranModel: Equatable {
    let coverage: String
    let next: String
    let days: [QuranWidgetSnapshot.Day]
}
struct BahwDiaryModel: Equatable {
    let count: Int
    var lastText: String? = nil
    let last: Date?
    let lastTZID: String?
    let photo: Data?
}
struct BahwYearModel: Equatable {
    let hijri: MadarPeriod
    let gregorian: MadarPeriod
    let hijriYear: Int
    let gregorianYear: Int
    let hijriMonthIndex: Int
    let gregorianMonthIndex: Int
    let ramadanIn: Int?
    let landmarks: [MadarLandmark]
}
struct BahwUpcomingItem: Identifiable, Equatable {
    let id: String
    let title: String
    let day: GregorianDay
    let daysLeft: Int
    let closed: Double
    let hijri: Bool
    /// Set once a one-time day that keeps counting (`countUpAfter`) has passed: whole days since it.
    var elapsedDays: Int? = nil
    /// The number the ring shows: days left, or days since for a day that keeps counting.
    var count: Int { elapsedDays ?? daysLeft }
}

/// Lobby reads that the view body asks for on every render; kept on the session so stores never share them.
@MainActor final class BahwReadCache {
    struct Key: Equatable {
        let container: ObjectIdentifier
        let generation: Int
        let day: GregorianDay
        let place: ActivePlace
    }

    var key: Key?
    var upcoming: [String: [BahwUpcomingItem]] = [:]
    var year: BahwYearModel?
    var quran: (key: Key, value: QuranWidgetSnapshot?)?
    var suggestionFacts: (key: Key, stand: UUID?, scope: String, value: AppBahwService.SuggestionFacts)?
    var diary: (key: Key, value: BahwDiaryModel?)?
    var automatic: (container: ObjectIdentifier, key: String, value: [BahwUpcomingItem])?
}

@MainActor struct AppBahwService {
    let session: AppSession
    var evaluationDate: Date? = nil
    var now: Date { evaluationDate ?? session.prayerNow() }
    var digits: MadarNumberFormatter { .init(style: session.string("core.numerals") == "western" ? .western : .hindi) }
    func prayerLocation() -> (place: ActivePlace, options: PrayerCalculationOptions) {
        let revision = session.prayerRevision, instant = now
        if let cached = session.bahwLocationCache, cached.revision == revision, cached.valid.contains(instant) {
            return (cached.place, cached.options)
        }
        guard let repository = try? PrayerRepository(context: ModelContext(session.container)) else { return (session.activePlace, .init()) }
        let place = repository.place(at: instant), options = repository.calculationOptions(at: instant)
        session.bahwLocationCache = (revision, repository.locationValidity(at: instant), place, options)
        return (place, options)
    }

    private func nearbyPrayerDays() -> [PrayerDay] {
        let (place, options) = prayerLocation()
        let civil = GregorianDay.containing(now, in: place.timeZone)
        if let cached = session.bahwPrayerDays, cached.day == civil, cached.place == place, cached.options == options {
            return cached.values
        }
        let values = (-2...1).compactMap { PrayerTimesEngine.calculate(day: civil.adding(days: $0), place: place, options: options) }
        session.bahwPrayerDays = (civil, place, options, values)
        return values
    }

    private var civilPrayerDay: PrayerDay? {
        let zone = prayerLocation().place.timeZone
        let civil = GregorianDay.containing(now, in: zone)
        return nearbyPrayerDays().first { $0.day == civil }
    }
    var greeting: String {
        guard let times = civilPrayerDay else { return "أهلًا بك" }
        return now >= times.fajr && now < times.dhuhr ? "صباح الخير" : "مساء الخير"
    }
    /// «ليلتك في سطر» (owner idea): from Isha until Fajr the lobby may sum up the day. Uses the cached prayer location only (no store read here).
    var isAfterIsha: Bool {
        guard let times = civilPrayerDay else { return false }
        return now >= times.isha || now < times.fajr
    }
    /// What the rooms already own for `today`. Read off the main actor with its own `ModelContext`; never called from a view body.
    struct NightFacts: Sendable, Equatable {
        var habitsDone = 0, habitsTotal = 0, quranRemainingSteps = 0, pages = 0, wrote = false
    }
    nonisolated static func readNightFacts(container: ModelContainer, now: Date, today: GregorianDay, habits: Bool, quran: Bool, diary: Bool) -> NightFacts {
        var facts = NightFacts()
        if habits, let readings = try? HabitRepository(context: ModelContext(container)).readings(at: now) {
            let due = readings.filter { !$0.archived && !$0.paused && !$0.quitting && ($0.summary.current?.target ?? 0) > 0 && $0.summary.current?.dueDays.contains(today) == true }
            facts.habitsTotal = due.count
            facts.habitsDone = due.filter { $0.summary.current?.met == true }.count
        }
        if quran, !Task.isCancelled, let catalog = try? QuranResources.catalog(),
           let value = try? QuranRepository(context: ModelContext(container), catalog: catalog).snapshot(at: now) {
            let day = value.day.date
            let reviewed = Set(value.sessions.filter { $0.dayKey == day && [.review, .free, .qiyam].contains($0.kind) }.flatMap { $0.grades.map(\.page) })
            facts.pages = reviewed.count + value.completedOn.values.filter { $0 == day }.count
            let savedHifz = value.sessions.contains { $0.kind == .hifz && $0.dayKey == day }
            let hasHifz = value.hifz?.portion != nil
            let hasReview = !value.review.allPages.isEmpty || !value.partialRecent.isEmpty
            let hasDrill = !value.drillBoard.todayQueue.isEmpty || !value.drillBoard.mineQueue.isEmpty
            let reviewDone = !reviewed.isEmpty && !hasReview
            let drillDone = value.drillBoard.drilledToday > 0 && !hasDrill
            let total = (hasHifz ? 1 : 0) + ((hasReview || reviewDone) ? 1 : 0) + ((hasDrill || drillDone) ? 1 : 0)
            let done = (savedHifz && hasHifz ? 1 : 0) + (reviewDone ? 1 : 0) + (drillDone ? 1 : 0)
            facts.quranRemainingSteps = max(0, total - done)
        }
        if diary, !Task.isCancelled {
            let key = today.description
            var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil && ($0.ink == "normal" || $0.ink == "late") })
            descriptor.fetchLimit = 1
            facts.wrote = ((try? ModelContext(container).fetch(descriptor)) ?? []).isEmpty == false
        }
        return facts
    }
    /// One quiet sentence, only the parts that have data; nil when nothing happened.
    func nightLine(_ facts: NightFacts) -> String? {
        var parts: [String] = []
        if facts.habitsTotal > 0, facts.habitsDone > 0 {
            let total = facts.habitsTotal
            parts.append(facts.habitsDone >= total ? (total == 1 ? "أتممت عادتك" : "أتممت عاداتك كلها")
                : "أتممت " + digits.string(facts.habitsDone) + " من " + digits.string(total) + " " + (total == 2 ? "عادتين" : (3...10).contains(total % 100) ? "عادات" : "عادة"))
        }
        let habitsRemaining = max(0, facts.habitsTotal - facts.habitsDone)
        if habitsRemaining > 0 {
            let count = arabicCount(habitsRemaining, ["عادة واحدة", "عادتان", "عادات", "عادة"], digits)
            parts.append("بقيت " + count)
        }
        if facts.pages > 0 { parts.append("قرأت " + arabicCount(facts.pages, ["صفحة واحدة", "صفحتين", "صفحات", "صفحة"], digits)) }
        if facts.quranRemainingSteps > 0 {
            parts.append("بقيت " + arabicCount(facts.quranRemainingSteps, ["خطوة واحدة", "خطوتان", "خطوات", "خطوة"], digits) + " من مسار القرآن")
        }
        if facts.wrote { parts.append("كتبت في مذكراتك") }
        return parts.isEmpty ? nil : parts.joined(separator: "، و")
    }
    var calendarDays: MadarCalendarDays {
        .init(zone: prayerLocation().place.timeZone, source: HijriSource(rawValue: session.string("core.hijriSource")) ?? .ummAlQura, offset: Int(session.number("core.hijriOffset")))
    }
    /// The Madar day under `core.dayStart` (RL10: never midnight unless chosen).
    var today: GregorianDay {
        let place = prayerLocation().place
        let civil = GregorianDay.containing(now, in: place.timeZone)
        switch DayBoundary(rawValue: session.string("core.dayStart")) ?? .fajr {
        case .midnight: return civil
        case .fajr: return civilPrayerDay.map { now < $0.fajr ? civil.adding(days: -1) : civil } ?? civil
        case .maghrib: return civilPrayerDay.map { now < $0.maghrib ? civil.adding(days: -1) : civil } ?? civil
        }
    }

    /// The next boundary of the Madar day, used only by the lobby's temporary "not now" action.
    func nextMadarDayStart() -> Date {
        let place = prayerLocation().place
        let nextDay = today.adding(days: 1)
        switch DayBoundary(rawValue: session.string("core.dayStart")) ?? .fajr {
        case .midnight:
            return nextDay.date(in: place.timeZone)
        case .fajr:
            return nearbyPrayerDays().first(where: { $0.day == nextDay })?.fajr ?? nextDay.date(in: place.timeZone)
        case .maghrib:
            return nearbyPrayerDays().first(where: { $0.day == nextDay })?.maghrib ?? nextDay.date(in: place.timeZone)
        }
    }

    /// W2's black clock dots show elapsed time, independently of a habit's completion or reminder window.
    func habitOrbitPositions() -> [HabitFrequency: Double] {
        let key = [session.prayerRevision, Int(now.timeIntervalSince1970 / 60)]
        let schedule: BahwHabitOrbitSchedule
        if let cached = session.bahwHabitOrbitCache, cached.key == key {
            schedule = cached
        } else {
            let location = prayerLocation(), place = location.place, day = today
            let boundary = DayBoundary(rawValue: session.string("core.dayStart")) ?? .fajr
            func start(_ key: GregorianDay) -> Date? {
                DiaryFreeze.dayEnd(day: key.adding(days: -1), boundary: boundary, timeZone: place.timeZone,
                    nextDay: PrayerTimesEngine.calculate(day: key, place: place, options: location.options))
            }
            let days = MadarCalendarDays(zone: place.timeZone, source: HijriSource(rawValue: session.string("core.hijriSource")) ?? .ummAlQura, offset: Int(session.number("core.hijriOffset")))
            let hijri = session.string("core.firstCalendar") == "hijri"
            let periods: [(HabitFrequency, MadarPeriod)] = [
                (.weekly, MadarYear.week(day, start: MadarWeekStart(rawValue: session.string("core.weekStart")) ?? .saturday)),
                (.monthly, hijri ? MadarYear.hijriMonth(day, days) : MadarYear.gregorianMonth(day)),
                (.yearly, hijri ? MadarYear.hijriYear(day, days) : MadarYear.gregorianYear(day))
            ]
            schedule = BahwHabitOrbitSchedule(
                key: key,
                dayStart: start(day),
                nextDayStart: start(day.adding(days: 1)),
                periods: Dictionary(uniqueKeysWithValues: periods.map { ($0.0, BahwHabitOrbitPeriod(elapsed: $0.1.elapsed, length: $0.1.length)) })
            )
            session.bahwHabitOrbitCache = schedule
        }
        guard let from = schedule.dayStart, let to = schedule.nextDayStart, to > from else { return [:] }
        let daily = min(1, max(0, now.timeIntervalSince(from) / to.timeIntervalSince(from)))
        var positions: [HabitFrequency: Double] = [.daily: daily]
        for (frequency, period) in schedule.periods { positions[frequency] = (Double(period.elapsed) + daily) / Double(period.length) }
        return positions
    }

    /// FB-32 (owner: no freezes): the lobby body asks for these on every render; the Quran snapshot and the diary day
    /// are read once per store generation, day and place.
    private var cacheKey: BahwReadCache.Key {
        .init(container: ObjectIdentifier(session.container), generation: session.storeGeneration,
              day: today, place: prayerLocation().place)
    }
    func quran() -> BahwQuranModel? {
        quranPayload().map { .init(coverage: $0.coverage, next: Self.quranNextLine($0.nextTitle, $0.nextDetail), days: $0.days) }
    }

    private func quranPayload() -> QuranWidgetSnapshot? {
        let cache = session.bahwReads, key = cacheKey
        // Keep the existing reading available while the launch backup holds reads.
        guard !session.maintenanceInProgress else { return cache.quran?.value ?? nil }
        if let cached = cache.quran, cached.key == key { return cached.value }
        let value = try? AppQuranService(session: session, clock: { now }).widgetSnapshot().payload
        if let value { cache.quran = (key, value) }
        return value
    }
    /// «الورد: الإسراء ٢٨–٣٨» names the passage; «التالي: الورد» alone said nothing the card could not.
    static func quranNextLine(_ title: String, _ detail: String) -> String {
        guard title.hasPrefix("التالي: "), !detail.isEmpty else { return title }
        return String(title.dropFirst("التالي: ".count)) + ": " + detail
    }
    func diary() -> BahwDiaryModel? {
        guard session.protectedDataAuthorized else { return nil }
        let cache = session.bahwReads, key = cacheKey
        guard !session.maintenanceInProgress else { return cache.diary?.value ?? nil }
        if let cached = cache.diary, cached.key == key { return cached.value }
        let value = readDiary()
        cache.diary = (key, value)
        return value
    }
    private func readDiary() -> BahwDiaryModel? {
        let service = AppDiaryService(app: session)
        guard let summary = try? service.lobbySummary(today) else { return nil }
        return .init(count: summary.count, lastText: summary.lastText, last: summary.last, lastTZID: summary.lastTZID, photo: summary.photo)
    }
    private var reads: BahwReadCache {
        let cache = session.bahwReads, key = cacheKey
        if cache.key != key { cache.key = key; cache.upcoming = [:]; cache.year = nil }
        return cache
    }
    func year() -> BahwYearModel {
        let cache = reads
        if let cached = cache.year { return cached }
        let value = readYear(); cache.year = value; return value
    }
    /// User days (stored rules) and the seasons as read models; a user day with the same title and date hides the automatic one.
    /// `outside`: the widget snapshot; the salary day stays in the app when money is hidden outside it (`core.hideMoneyOutside`).
    func upcoming(limit: Int, outside: Bool = false) -> [BahwUpcomingItem] {
        let cache = reads, slot = "\(limit):\(outside)"
        if let cached = cache.upcoming[slot] { return cached }
        let value = readUpcoming(limit: limit, outside: outside); cache.upcoming[slot] = value; return value
    }
    private func readYear() -> BahwYearModel {
        let days = calendarDays, day = today
        return .init(hijri: MadarYear.hijriYear(day, days), gregorian: MadarYear.gregorianYear(day), hijriYear: days.hijri(day).year, gregorianYear: day.year,
                     hijriMonthIndex: days.hijri(day).month - 1, gregorianMonthIndex: day.month - 1, ramadanIn: MadarYear.ramadanIn(day, days), landmarks: MadarYear.landmarks(day, days))
    }
    /// User days (stored rules) and the seasons as read models; a user day with the same title and date hides the automatic one.
    /// `outside`: the widget snapshot; the salary day stays in the app when money is hidden outside it (`core.hideMoneyOutside`).
    private func readUpcoming(limit: Int, outside: Bool) -> [BahwUpcomingItem] {
        let days = calendarDays, day = today
        var items: [BahwUpcomingItem] = []
        if let rows = try? ModelContext(session.container).fetch(FetchDescriptor<UpcomingDay>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })) {
            for row in rows {
                let rule = MadarUpcomingRule(calendar: row.calendar == "hijri" ? .hijri : .gregorian, year: row.year, month: row.month, day: row.day,
                                             repeats: MadarUpcomingRule.Repeats(rawValue: row.repeats) ?? .yearly, countFrom: try? GregorianDay(row.countFromDayKey), countUpAfter: row.countUpAfter)
                if let counter = rule.counter(today: day, days) {
                    items.append(.init(id: row.id.uuidString, title: row.title, day: counter.occurrence, daysLeft: counter.daysLeft, closed: counter.closed, hijri: rule.calendar == .hijri, elapsedDays: counter.elapsedDays))
                }
            }
        }
        // §8 seasons (14-shared): Ramadan, the white days, the ten of Dhul-Hijjah and Arafah, the two Eids.
        let seasons: [(String, Int, Int, MadarUpcomingRule.Repeats)] = [("رمضان", 9, 1, .yearly), ("عيد الفطر", 10, 1, .yearly), ("عشر ذي الحجة", 12, 1, .yearly),
                                                                        ("يوم عرفة", 12, 9, .yearly), ("عيد الأضحى", 12, 10, .yearly), ("الأيام البيض", 1, 13, .monthly)]
        for item in automaticUpcoming() where !(outside && item.id == "auto-salary" && session.bool("core.hideMoneyOutside")) {
            guard !items.contains(where: { $0.title == item.title && $0.day == item.day }) else { continue }
            items.append(item)
        }
        for (title, month, date, repeats) in seasons {
            let rule = MadarUpcomingRule(calendar: .hijri, month: month, day: date, repeats: repeats)
            guard let ring = rule.ring(today: day, days), !items.contains(where: { $0.title == title && $0.day == ring.next }) else { continue }
            // The white days are three (13–15): on the 14th and 15th they are still «اليوم», not next month.
            if repeats == .monthly, (14...15).contains(days.hijri(day).day) {
                items.append(.init(id: "season-\(month)-\(date)", title: title, day: day, daysLeft: 0, closed: 1, hijri: true)); continue
            }
            items.append(.init(id: "season-\(month)-\(date)", title: title, day: ring.next, daysLeft: ring.daysLeft, closed: ring.closed, hijri: true))
        }
        return Array(items.sorted { Self.nearestFirst(($0.elapsedDays, $0.daysLeft, $0.title), ($1.elapsedDays, $1.daysLeft, $1.title)) }.prefix(limit))
    }
    /// Days still ahead come first, nearest first; days that keep counting follow, the most recent first.
    static func nearestFirst(_ a: (Int?, Int, String), _ b: (Int?, Int, String)) -> Bool {
        switch (a.0, b.0) {
        case (nil, .some): return true
        case (.some, nil): return false
        case let (.some(x), .some(y)) where x != y: return x < y
        case (nil, nil) where a.1 != b.1: return a.1 < b.1
        default: return a.2 < b.2
        }
    }
    /// Owner 29 Nov (whole-app pass): a big number over «يومان» reads «٢ يومان». Zero, one and two days are a word
    /// on their own, shown large instead of a digit: «اليوم»، «غدًا»، «بعد غد»، «منذ أمس»، «منذ يومين».
    func countWord(daysLeft: Int, elapsed: Int?) -> String? {
        if let elapsed { return elapsed <= 0 ? "اليوم" : elapsed == 1 ? "منذ أمس" : elapsed == 2 ? "منذ يومين" : nil }
        return daysLeft <= 0 ? "اليوم" : daysLeft == 1 ? "غدًا" : daysLeft == 2 ? "بعد غد" : nil
    }
    /// «مضى» wording under a count-up number, agreeing with the count.
    func sinceCount(_ n: Int) -> String {
        n <= 0 ? "اليوم" : n == 1 ? "يوم مضى" : n == 2 ? "يومان مضيا" : dayCount(n) + ((3...10).contains(n % 100) ? " مضت" : " مضى")
    }
    /// «مضى يوم»، «مضى يومان»، «مضت ٥ أيام»، «مضى ٤٠ يومًا»: no digit beside the singular or dual word.
    func sincePhrase(_ n: Int) -> String {
        n <= 0 ? "اليوم" : n == 1 ? "مضى يوم" : n == 2 ? "مضى يومان" : ((3...10).contains(n % 100) ? "مضت " : "مضى ") + digits.string(n) + " " + dayCount(n)
    }
    /// One line for a day: «بعد ٥ أيام» ahead, «اليوم» on it, «مضى ٤٠ يومًا» after it when it keeps counting.
    func countPhrase(daysLeft: Int, elapsed: Int?) -> String {
        if let elapsed { return sincePhrase(elapsed) }
        return daysLeft == 0 ? "اليوم" : daysLeft == 1 ? "بعد يوم" : daysLeft == 2 ? "بعد يومين" : "بعد " + digits.string(daysLeft) + " " + dayCount(daysLeft)
    }

    /// One visual scale for all lobby countdowns; recurrence-cycle progress stays unchanged in the year room.
    func upcomingCloseness(daysLeft: Int) -> Double {
        1 - min(1, max(0, Double(daysLeft) / Double(MadarYear.gregorianYear(today).length)))
    }
    /// «يوم واحد»، «يومان» (after a preposition «يومين»)، «٣ أيام»: one and two take no digit (audit 28 Oct: «بقي ١ يوم»، «٢ يومان»).
    func daysPhrase(_ n: Int, afterPreposition: Bool = false) -> String {
        if n == 1 { return "يوم واحد" }; if n == 2 { return afterPreposition ? "يومين" : "يومان" }
        return digits.string(n) + " " + dayCount(n)
    }
    func dayCount(_ n: Int) -> String {
        if n == 1 { return "يوم" }; if n == 2 { return "يومان" }
        let r = n % 100; return (3...10).contains(r) ? "أيام" : (r <= 2 && n >= 100) ? "يوم" : "يومًا"
    }
    func lineCount(_ n: Int) -> String {
        switch n { case 0: "لا سطور بعد"; case 1: "سطر واحد"; case 2: "سطران"; default: digits.string(n) + ((3...10).contains(n % 100) ? " أسطر" : " سطرًا") }
    }
    func shortDate(_ day: GregorianDay, hijri: Bool) -> String {
        session.dateLabels(day, first: hijri ? .hijri : .gregorian, compact: true).primary
    }

    func time(_ at: Date, zone: String? = nil) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ar_SA@numbers=" + (session.string("core.numerals") == "western" ? "latn" : "arab"))
        formatter.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? session.activePlace.timeZone; formatter.dateFormat = "h:mm a"
        return formatter.string(from: at)
    }
}


struct BahwSuggestion: Identifiable {
    enum Destination { case habit(UUID), habits, quran(route: String?), diary, obligation(MoneyObligationDue), moneyMessages, mihbara(book: UUID?) }
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let destination: Destination

    /// Stable, non-display identity used for this step's in-app deferral and scheduled reminder.
    var snoozeKey: String {
        switch destination {
        case .habit(let id): "habit:\(id.uuidString)"
        case .obligation(let due): "obligation:\(due.id)"
        case .mihbara(let book): "mihbara:\(book?.uuidString ?? "none")"
        case .habits, .quran, .diary, .moneyMessages: id
        }
    }

    /// The copy can stay identical while the action target changes (for example, the next habit has the same name).
    var renderKey: String {
        let target: String
        switch destination {
        case .habit(let id): target = "habit:\(id.uuidString)"
        case .habits: target = "habits"
        case .quran(let route): target = "quran:\(route ?? "home")"
        case .diary: target = "diary"
        case .obligation(let due): target = "obligation:\(due.id)"
        case .moneyMessages: target = "moneyMessages"
        case .mihbara(let book): target = "mihbara:\(book?.uuidString ?? "none")"
        }
        return [id, title, detail, target].joined(separator: "\u{1F}")
    }
}

extension AppBahwService {
    struct SuggestionFacts: Sendable {
        var obligation: MoneyObligationDue?
        var pendingBankDecisions = 0
        var book: MihbaraSnapshot.BookSummary?
    }

    func suggestions(ignoringSanctityMoment: Bool = false) async -> [BahwSuggestion] {
        guard session.protectedDataAuthorized, ignoringSanctityMoment || lobbyMoment() != .quiet else { return [] }
        let key = cacheKey, level = session.string("bahw.smartPresence"), stand = MihbaraStand.savedID()
        let money = session.roomEnabled(.mal), present = level == "present"
        let books = present && session.roomEnabled(.mihbara)
        // The facts depend on the level and on which rooms are on, so a change of either must not reuse them.
        let scope = "\(present)-\(money)-\(books)"
        if let cached = session.bahwReads.suggestionFacts, cached.key == key, cached.stand == stand, cached.scope == scope {
            return suggestions(facts: cached.value, ignoringSanctityMoment: ignoringSanctityMoment)
        }
        guard !session.maintenanceInProgress else { return [] }
        let container = session.container, instant = now, today = key.day
        let links = books ? MihbaraConversions.links(session) : [:]
        let preferred = books ? stand : nil
        let zone = session.activePlace.timeZone, currency = session.string("core.currency"), digits = digits
        let worker = Task.detached(priority: .utility) {
            let context = ModelContext(container)
            var facts = SuggestionFacts()
            if money, !Task.isCancelled {
                if let reading = try? AppMoneyService.readObligations(context: context, now: instant, zone: zone, home: currency,
                                                                     digits: digits, includesSubscriptionSuggestions: false) {
                    let all = reading.cycle + reading.installments + reading.bills + reading.subscriptions + reading.statements
                    facts.obligation = all.filter { $0.due <= today.adding(days: 2) }.min { $0.due < $1.due }
                }
                if present { facts.pendingBankDecisions = (try? MoneyRepository(context: context).pendingDecisionCount()) ?? 0 }
            }
            if books, !Task.isCancelled {
                facts.book = (try? AppMihbaraService.readWidgetSnapshot(context: context, links: links, preferred: preferred))?.currentBook
            }
            return facts
        }
        let facts = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, session.protectedDataAuthorized, cacheKey == key, level == session.string("bahw.smartPresence") else { return [] }
        if !session.maintenanceInProgress { session.bahwReads.suggestionFacts = (key, stand, scope, facts) }
        return suggestions(facts: facts, ignoringSanctityMoment: ignoringSanctityMoment)
    }

#if DEBUG
    /// Deletes only a synthetic UI-test obligation after its lobby suggestion was already rendered.
    /// This exercises the stale-route path; a real room has no corresponding test hook or delete action here.
    func deleteSyntheticObligationForUITestIfRequested(_ due: MoneyObligationDue) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MADAR_UI_DELETE_OBLIGATION_ON_LOBBY_OPEN"] == "1",
              environment["MADAR_UI_MONEY_FIXTURE"] == "showcase",
              let storeID = environment["MADAR_UI_STORE_ID"], UUID(uuidString: storeID) != nil,
              session.pendingInbox.directory.deletingLastPathComponent().lastPathComponent == storeID,
              session.pendingInbox.directory.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "UITestStores",
              let obligationID = due.obligationID else { return }
        do {
            let context = ModelContext(session.container)
            guard let obligation = try context.fetch(FetchDescriptor<Obligation>()).first(where: {
                $0.id == obligationID && $0.deletedAt == nil && $0.mergedInto == nil
            }) else { return }
            obligation.deletedAt = now
            try context.save()
        } catch {
            session.errorMessage = "تعذّر تجهيز اختبار الموعد المحذوف."
        }
    }
#endif

    /// Owner 27 Oct: levels add useful in-app steps without modifying room records.
    private func suggestions(facts: SuggestionFacts, ignoringSanctityMoment: Bool = false) -> [BahwSuggestion] {
        guard session.protectedDataAuthorized else { return [] }
        let level = session.string("bahw.smartPresence")
        let includesToday = ["medium", "present"].contains(level)
        var result: [BahwSuggestion] = []
        // B3-1: the moment of the day decides which step leads. Inside a sanctity window the lobby offers nothing (RP3).
        let moment = lobbyMoment()
        if moment == .quiet && !ignoringSanctityMoment { return [] }
        let readings = session.habitReadings(at: now)
        let due = readings.filter { !$0.paused && $0.summary.current?.met != true && ($0.summary.current?.target ?? 0) > 0 && $0.summary.current?.dueDays.contains(today) == true }
        if session.roomEnabled(.habits), let habit = due.first(where: \.isNow) ?? (includesToday ? due.first : nil) {
            result.append(.init(id: "habit", title: habit.name, detail: habit.isNow ? "وقتها الآن" : habitRemainingPhrase(habit), symbol: "MadarHabits", destination: .habit(habit.id)))
        }
        // Idea 5 (owner, 17 Nov 2026): on Friday the lobby carries the week's harvest of daily habits — a note, never a notification.
        if session.roomEnabled(.habits), Calendar(identifier: .gregorian).component(.weekday, from: today.date(in: session.activePlace.timeZone).addingTimeInterval(43200)) == 6 {
            let week = readings.filter { !$0.archived }.flatMap { $0.summary.periods.filter { $0.rule.frequency == .daily && $0.target > 0 && $0.start > today.adding(days: -7) && $0.start <= today } }
            if !week.isEmpty {
                let kept = week.filter(\.met).count
                result.append(.init(id: "friday", title: "حصاد أسبوعك", detail: fridayHarvestText(kept: kept, total: week.count, digits: digits), symbol: "MadarHabits", destination: .habits))
            }
        }
        // Idea 2 (owner, 17 Nov 2026): on Saturday, the new week, the lobby names the daily habit that met fewer than three of the
        // last seven days and offers to ease it. It opens the habit; nothing changes until the user edits and saves it there.
        if session.roomEnabled(.habits), Calendar(identifier: .gregorian).component(.weekday, from: today.date(in: session.activePlace.timeZone).addingTimeInterval(43200)) == 7,
           let (habit, week) = strugglingHabit(readings) {
            result.append(.init(id: "habitHelp", title: "«" + habit.name + "» تتعثّر", detail: habitHelpText(met: week.met, total: week.total, digits: digits), symbol: "MadarHabits", destination: .habit(habit.id)))
        }
        // T13: a bill, instalment, subscription or card statement due within two days enters the order (never an amount).
        if session.roomEnabled(.mal), let due = facts.obligation {
            result.append(.init(id: "obligation", title: "موعد " + due.name, detail: due.due <= today ? "يستحق اليوم أو تأخّر" : "يستحق خلال يومين", symbol: "MadarMoney", destination: .obligation(due)))
        }
        if includesToday, session.roomEnabled(.quran), let quran = quranPayload(),
           quran.done < quran.total {
            // Same shape as the habit row above («الماء / بقي ٨ أكواب»): the step's name, then the passage.
            let title = quran.nextTitle.hasPrefix("التالي: ") ? String(quran.nextTitle.dropFirst("التالي: ".count)) : quran.nextTitle
            result.append(.init(id: "quran", title: title, detail: quran.nextDetail, symbol: "MadarQuran", destination: .quran(route: quran.route)))
        }
        if level == "present" {
            if session.roomEnabled(.notes), let diary = diary(), diary.count == 0 {
                result.append(.init(id: "notes", title: "سطر من يومك", detail: "ما الذي تحب أن يبقى من هذا اليوم؟", symbol: "MadarDiary", destination: .diary))
            }
            if session.roomEnabled(.mal), facts.pendingBankDecisions > 0 {
                result.append(.init(id: "money", title: "راجع رسائلك البنكية", detail: "رسائل تنتظر قرارك قبل أن تصبح حركات", symbol: "MadarMoney", destination: .moneyMessages))
            }
            if session.roomEnabled(.mihbara), let book = facts.book {
                result.append(.init(id: "mihbara", title: "أكمل «" + book.title + "»", detail: book.currentPage.map { "موضعك محفوظ عند الصفحة " + digits.string($0) } ?? "ابدأ القراءة من رحل المحبرة", symbol: "MadarMihbara", destination: .mihbara(book: book.id)))
            }
        }
        let order = LobbyMomentPlan.order(result.map(\.id), moment: moment)
        return order.compactMap { id in result.first { $0.id == id } }
    }
    /// Yesterday, today and tomorrow of the active place (a night spans two civil days); with no calculable times the moment is `.general`.
    func lobbyMoment() -> LobbyMoment {
        let place = prayerLocation().place, civil = GregorianDay.containing(now, in: place.timeZone)
        let first = civilPrayerDay.map { now < $0.fajr ? civil.adding(days: -1) : civil } ?? civil
        let days = nearbyPrayerDays().filter { $0.day >= first.adding(days: -1) && $0.day <= first.adding(days: 1) }
        return LobbyMomentPlan.moment(at: now, days: days)
    }

    /// Observe the cached habit readings so planned windows still refresh when their reading changes.
    var suggestionHabitVersion: Int {
        if session.roomEnabled(.habits) { _ = session.habitReadings(at: now) }
        return session.habitReadingsVersion
    }

    var suggestionMomentKey: LobbyMoment {
        let moment = lobbyMoment()
        if case .beforeAdhan(let prayer, _) = moment { return .beforeAdhan(prayer, minutes: 0) }
        return moment
    }
    /// The daily habit with the lowest share of the last seven days met, when that is under three of seven.
    private func strugglingHabit(_ readings: [HabitReading]) -> (HabitReading, HabitInsights.WeekBehaviour)? {
        var worst: (reading: HabitReading, week: HabitInsights.WeekBehaviour)?
        for reading in readings where !reading.archived && !reading.paused && (reading.source == nil || reading.source == "walking") {
            guard let week = HabitInsights.lastWeek(of: reading.summary, today: today), week.struggling else { continue }
            let share = Double(week.met) / Double(week.total), worstShare = worst.map { Double($0.week.met) / Double($0.week.total) }
            if worstShare == nil || share < worstShare! || (share == worstShare! && reading.name < worst!.reading.name) { worst = (reading, week) }
        }
        return worst.map { ($0.reading, $0.week) }
    }
    /// The amount itself («بقي ٥ أكواب»), never a generic «خطوة صغيرة».
    private func habitRemainingPhrase(_ habit: HabitReading) -> String {
        guard let period = habit.summary.current else { return "باقية اليوم" }
        if period.rule.measure == .once || period.target <= 1 { return "باقية اليوم" }
        return "بقي " + habitUnitCount(max(0, period.target - period.value), period.rule.unit, digits) + " اليوم"
    }
}

/// The Friday harvest note: daily habit-days kept out of those due in the last seven days, said as times, never a bare zero.
func fridayHarvestText(kept: Int, total: Int, digits: MadarNumberFormatter) -> String {
    if kept == 0 { return "لم تُتمّ أيًّا من عاداتك اليومية في الأيام السبعة الماضية" }
    if kept >= total { return "أتممت عاداتك اليومية كلها في سبعة أيام" }
    return "أتممت عاداتك اليومية " + arabicCount(kept, ["مرة واحدة", "مرتين", "مرات", "مرة"], digits) + " من " + digits.string(total) + " في سبعة أيام"
}

/// The Saturday «تتعثّر» note: days kept out of the last week's due days, never «٠ من ٧ أيام» or «١ من ٧ أيام».
func habitHelpText(met: Int, total: Int, digits: MadarNumberFormatter) -> String {
    let kept = met == 0 ? "لم تُتمّها هذا الأسبوع" : "أتممتها " + arabicCount(met, ["يومًا واحدًا", "يومين", "أيام", "يومًا"], digits) + " من " + digits.string(total)
    return kept + ". خفّف هدفها أو غيّر وقتها"
}
