import Foundation
import SwiftUI
import MadarDesign
import SwiftData
import WidgetKit
import MadarCore
import MadarData
import MadarCommands
import MadarSnapshots

/// A direct link resumes a saved Quran draft when one is waiting. The session route
/// opens the app's persisted draft; it does not commit or grade anything on the widget.
func quranWidgetDestination(_ snapshot: QuranWidgetSnapshot?) -> URL {
    let route = snapshot?.nextTitle == "تابع جلستك"
        ? "madar://quran/session/wird"
        : snapshot?.route ?? "madar://quran"
    return URL(string: route) ?? URL(string: "madar://quran")!
}

/// The room values every widget-maker draft reads, built once per catalogue publication instead of once per draft.
struct WidgetMakerInputs {
    let quran: QuranWidgetSnapshot?
    let rooms: [BuiltRoomWidget: RoomWidgetSnapshot]
    let book: MihbaraSnapshot
    let prayer: PrayerNextSnapshot?
}

struct WidgetMakerDraft: Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var familyID = "medium"
    var items: [String] = []
    var style = WidgetMakerStyle()

    var hasFamilyOverrides: Bool { items.contains { WidgetMakerStyle.familyScope($0) != nil } }

    func selectedItems(for familyID: String? = nil) -> [String] {
        let family = familyID ?? self.familyID
        let scoped = items.compactMap { value -> (familyID: String, item: String)? in
            guard let scope = WidgetMakerStyle.familyScope(value) else { return nil }
            return scope
        }.filter { $0.familyID == family }
        if scoped.contains(where: { $0.item == WidgetMakerStyle.familyScopeMarker }) {
            return scoped.compactMap { $0.item == WidgetMakerStyle.familyScopeMarker ? nil : $0.item }
        }
        return items.filter { WidgetMakerStyle.familyScope($0) == nil }
    }

    mutating func setSelectedItems(_ selected: [String], for familyID: String? = nil) {
        let family = familyID ?? self.familyID
        items.removeAll { WidgetMakerStyle.familyScope($0)?.familyID == family }
        items.append(WidgetMakerStyle.familyScopedItem(family, WidgetMakerStyle.familyScopeMarker))
        items.append(contentsOf: selected.map { WidgetMakerStyle.familyScopedItem(family, $0) })
    }
}

extension AppSession {
    func widgetMakerDrafts() throws -> [WidgetMakerDraft] {
        try ModelContext(container).fetch(FetchDescriptor<WidgetConfig>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
            .map { row in
                .init(id: row.id, name: row.name, familyID: row.familyID ?? "medium", items: row.items,
                      style: (try? JSONDecoder().decode(WidgetMakerStyle.self, from: row.styleJSON)) ?? .init())
            }
    }
    func saveWidget(_ draft: WidgetMakerDraft) async throws {
#if DEBUG
        try await holdWriteForUITest("MADAR_UI_WIDGET_WRITE_HOLD_MS")
#endif
        let style = try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(draft.style))
        try await executeDiaryCommand("widget.save", payload: ["id": .string(draft.id.uuidString), "name": .string(draft.name),
                                                             "familyID": .string(draft.familyID), "items": .array(draft.items.map(MadarCore.JSONValue.string)), "style": style])
    }
    func publishWidgetCatalog(at now: Date, readHabitReadings: (() throws -> [HabitReading])? = nil, inputs: WidgetMakerInputs) throws {
        let service = AppBahwService(session: self, evaluationDate: now), day = service.today, dates = dateLabels(day)
        let locked = false // the app lock is removed (owner 10 Nov 2026); the widget payload still carries the field
        let drafts = try widgetMakerDrafts()
        let configs = try drafts.map { draft in
            WidgetCatalogSnapshot.Config(id: draft.id, name: locked ? "ودجة مدار" : draft.name, familyID: draft.familyID,
                                         styleJSON: try JSONEncoder().encode(draft.style), rows: locked ? [] : widgetMakerRows(draft, at: now, readHabitReadings: readHabitReadings, inputs: inputs))
        }
        let location = service.prayerLocation(), nextDay = day.adding(days: 1)
        let end: Date?
        switch DayBoundary(rawValue: string("core.dayStart")) ?? .fajr {
        case .midnight: end = nextDay.date(in: location.place.timeZone)
        case .fajr: end = PrayerTimesEngine.calculate(day: nextDay, place: location.place, options: location.options)?.fajr
        case .maghrib: end = PrayerTimesEngine.calculate(day: nextDay, place: location.place, options: location.options)?.maghrib
        }
        let expiry = min(now.addingTimeInterval(3600), end ?? now.addingTimeInterval(900))
        try snapshotStore.withExclusiveAccess(for: WidgetCatalogSnapshot.valuesName) {
            var values = WidgetCatalogSnapshot(datePrimary: dates.primary, dateSecondary: dates.secondary, configs: configs, locked: locked)
            do {
                values.hideHabitActions(for: try pendingInbox.unacknowledgedHabitIDs())
            } catch {
                // An unreadable inbox record must not make a previously queued tap available again.
                let allHabitIDs = Set(configs.flatMap(\.rows).compactMap(\.habitID))
                values.hideHabitActions(for: allHabitIDs)
            }
            let envelope = SnapshotEnvelope(name: WidgetCatalogSnapshot.valuesName, generatedAt: now, validUntil: expiry, dayKey: day.description, tzID: service.prayerLocation().place.timeZoneID,
                                            privacy: SnapshotPrivacy(moneyHidden: bool("core.hideMoneyOutside"), notesLocked: locked), payload: values)
            try snapshotStore.write(envelope)
        }
        let metadata = configs.map { WidgetCatalogSnapshot.Config(id: $0.id, name: $0.name, familyID: $0.familyID, styleJSON: $0.styleJSON, rows: []) }
        try snapshotStore.write(SnapshotEnvelope(name: WidgetCatalogSnapshot.name, generatedAt: now, validUntil: now.addingTimeInterval(30 * 86400), dayKey: day.description, tzID: service.prayerLocation().place.timeZoneID,
                                                 privacy: SnapshotPrivacy(moneyHidden: true, notesLocked: locked),
                                                 payload: WidgetCatalogSnapshot(datePrimary: dates.primary, dateSecondary: dates.secondary, configs: metadata, locked: locked)))
        WidgetCenter.shared.reloadTimelines(ofKind: "MadarMaker")
    }
    func widgetMakerInputs(at now: Date, readHabitReadings: (() throws -> [HabitReading])? = nil) -> WidgetMakerInputs {
        .init(quran: try? AppQuranService(session: self, clock: { now }).widgetSnapshot().payload,
              rooms: roomWidgetPayloads(locked: false, at: now, readHabitReadings: readHabitReadings),
              book: mihbaraWidgetSnapshot(locked: false, at: now),
              prayer: snapshotStore.read("prayerNext", as: PrayerNextSnapshot.self, now: now)?.payload)
    }
    /// `inputs` (built once by `publishWidgetCatalog`) must come from the same `now`; `nil` builds them for this draft alone.
    func widgetMakerRows(_ draft: WidgetMakerDraft, at now: Date, outside: Bool = true, readHabitReadings: (() throws -> [HabitReading])? = nil, inputs: WidgetMakerInputs? = nil) -> [WidgetCatalogSnapshot.Row] {
        var cachedReadings: Result<[HabitReading], Error>?
        let readOnce: () throws -> [HabitReading] = {
            if let cachedReadings { return try cachedReadings.get() }
            do {
                let value = try readHabitReadings?() ?? HabitRepository(context: ModelContext(self.container)).readings(at: now)
                cachedReadings = .success(value)
                return value
            } catch {
                cachedReadings = .failure(error)
                throw error
            }
        }
        let source = inputs ?? widgetMakerInputs(at: now, readHabitReadings: readOnce)
        let familyIDs: [String?] = draft.hasFamilyOverrides ? WidgetMakerStyle.familyIDs.map { Optional($0) } : [nil]
        let selections = familyIDs.map { familyID -> (String?, [String]) in
            (familyID, familyID.map { draft.selectedItems(for: $0) } ?? draft.selectedItems())
        }
        let memoryDays = Set(selections.flatMap { $0.1 }.compactMap { item -> GregorianDay? in
            guard item.hasPrefix("memory:") else { return nil }
            return try? GregorianDay(String(item.dropFirst("memory:".count)))
        })
        let memoryRows = diaryWidgetMemoryRows(on: Array(memoryDays))
        return selections.flatMap { selection in
            makeWidgetMakerRows(draft, items: selection.1, familyID: selection.0, at: now, outside: outside,
                                readHabitReadings: readOnce, inputs: source, memoryRows: memoryRows)
        }
    }

    private func makeWidgetMakerRows(_ draft: WidgetMakerDraft, items: [String], familyID: String?, at now: Date,
                                     outside: Bool, readHabitReadings: () throws -> [HabitReading],
                                     inputs: WidgetMakerInputs, memoryRows: [String: RoomWidgetSnapshot.Row]) -> [WidgetCatalogSnapshot.Row] {
        let service = AppBahwService(session: self, evaluationDate: now), digits = service.digits, day = service.today
        let dates = dateLabels(day)
        let quran = inputs.quran
        var roomValues = inputs.rooms
        if !outside {
            roomValues[.diaryWrite]?.rows = diaryWidgetRows(today: day)
            roomValues[.money] = moneyWidgetPayload(hidden: bool("core.hideMoneyUntilTouch"), at: now)
        }
        let readings = (try? readHabitReadings()) ?? []
        let book = inputs.book, prayer = inputs.prayer
        var result: [WidgetCatalogSnapshot.Row] = []
        func from(_ row: RoomWidgetSnapshot.Row, id: String, glyph: String, money: Bool = false) -> WidgetCatalogSnapshot.Row {
            .init(id: id, title: row.title, value: row.value, detail: row.detail, secondDate: row.secondDate, glyph: glyph, route: row.route, share: money && ["•••", "—"].contains(row.value) ? nil : row.share, money: money)
        }
        for item in items {
            switch item {
            case "prayerNext":
                if let next = prayer?.state(at: now)?.item {
                    result.append(.init(id: item, title: next.name, value: "", detail: "الصلاة القادمة", glyph: "MadarPrayer", route: "madar://salah", targetDate: next.at))
                }
            case "habitsToday":
                let due = readings.filter { !$0.paused && ($0.summary.current?.target ?? 0) > 0 && $0.summary.current?.dueDays.contains(day) == true }
                let share = due.isEmpty ? nil : Double(due.filter { $0.summary.current?.met == true }.count) / Double(due.count)
                if let value = roomValues[.habits], !value.rows.isEmpty {
                    result.append(.init(id: item, title: "عادات اليوم", value: value.heading, detail: value.rows.first?.title ?? "", glyph: "MadarHabits", route: "madar://bahw/habits", share: share))
                }
            case "moneyNow":
                if let row = roomValues[.money]?.rows.first { result.append(from(row, id: item, glyph: "MadarMoney", money: true)) }
            case "quranCoverage":
                if let quran { result.append(.init(id: item, title: "في صدرك", value: quran.coverage, detail: quran.nextTitle, glyph: "MadarQuran", route: "madar://quran", share: quran.fraction)) }
            case "quranReview":
                if let quran, quran.total > quran.done { result.append(.init(id: item, title: "من القرآن اليوم", value: quran.nextTitle, detail: quran.nextDetail, glyph: "MadarQuran", route: quranWidgetDestination(quran).absoluteString)) }
            case "year":
                if let value = roomValues[.year], let row = value.rows.first {
                    // Both year labels travel together even in the smallest preview.
                    result.append(.init(id: item, title: "سنتك", value: row.value, detail: value.rows.map(\.title).joined(separator: "، "), glyph: "MadarYear", route: row.route, share: row.share))
                }
            case "upcoming":
                if let row = roomValues[.upcoming]?.rows.first { result.append(from(row, id: item, glyph: "MadarUpcoming")) }
            case "book":
                if let current = book.currentBook {
                    let page = current.currentPage.map { digits.string($0) } ?? "لم تبدأ بعد"
                    // Audit 28 Oct: «ابدأ القراءة من ٣٠٠» read as an instruction; same wording as the Mihbara widget.
                    let total = current.pages.map { (current.currentPage == nil ? "، " : " من ") + MihbaraCopy.pages($0, digits) } ?? ""
                    result.append(.init(id: item, title: current.title, value: page + total, glyph: "MadarMihbara",
                                        route: "madar://mihbara/book/" + current.id.uuidString,
                                        share: current.pages.flatMap { $0 > 0 ? Double(current.currentPage ?? 0) / Double($0) : nil }))
                }
            case "hadith":
                if let hadith = book.hadithToday { result.append(.init(id: item, title: "حديث اليوم", value: hadith.title, glyph: "MadarMihbara", route: "madar://mihbara")) }
            case "diaryLine":
                if let row = roomValues[.diaryWrite]?.rows.first(where: { $0.id == "lastLine" }) { result.append(from(row, id: item, glyph: "MadarDiary")) }
                else { result.append(.init(id: item, title: "سطر اليوم", value: "اكتب", detail: "فكرة صغيرة تستحق أن تبقى", glyph: "MadarDiary", route: "madar://notes/write")) }
            case "ramadan":
                if service.calendarDays.hijri(day).month == 9 { result.append(.init(id: item, title: "رمضان", value: "شهر القرآن", glyph: "moon", route: "madar://quran")) }
                else if let left = service.year().ramadanIn { result.append(.init(id: item, title: "رمضان", value: WidgetCopy.daysLeft(left, digits: digits, dayCount: service.dayCount), glyph: "moon", route: "madar://bahw/year")) }
            case "hijriClock":
                var calendar = Calendar(identifier: .gregorian); calendar.timeZone = service.prayerLocation().place.timeZone
                let parts = calendar.dateComponents([.hour, .minute], from: now)
                let clock = digits.localized(String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
                result.append(.init(id: item, title: "الآن", value: clock, detail: dates.primary, secondDate: dates.secondary, glyph: "clock", route: "madar://bahw"))
            default:
                if item.hasPrefix("memory:"), let day = try? GregorianDay(String(item.dropFirst("memory:".count))),
                   let row = memoryRows[day.description] {
                    result.append(.init(id: item, title: row.title, value: row.value, detail: row.detail,
                                        secondDate: row.secondDate, glyph: "MadarDiary", route: row.route))
                } else if let selection = WidgetMakerStyle.habitSelection(item), let habit = readings.first(where: { $0.id == selection.id }), let period = habit.summary.current {
                    let supportsAmount = period.rule.measure == .count || period.rule.measure == .duration
                    let step = supportsAmount ? (selection.step ?? (period.rule.measure == .duration ? 15 : 1)) : 1
                    let amountTitle = supportsAmount ? habitUnitCount(step, period.rule.measure == .duration ? "minutes" : period.rule.unit, digits) : nil
                    result.append(.init(id: item, title: habit.name, value: habit.statusTitle(digits),
                                        detail: WidgetCopy.habitProgress(value: period.value, target: period.target, measure: period.rule.measure, unit: period.rule.unit, digits: digits),
                                        glyph: habit.symbol, route: "madar://bahw/habits/" + selection.id.uuidString, share: Double(period.value) / Double(max(1, period.target)),
                                        habitID: habit.source == nil && !habit.paused && !period.met && period.target > 0 && period.rule.measure != .abstain && period.rule.measure != .health ? selection.id : nil,
                                        habitStep: step, habitStepTitle: amountTitle))
                } else if item.hasPrefix("day:"), let id = UUID(uuidString: String(item.dropFirst(4))), let row = service.upcoming(limit: Int.max).first(where: { $0.id == id.uuidString }) {
                    let date = dateLabels(row.day)
                    result.append(.init(id: item, title: row.title, value: row.elapsedDays.map(service.sincePhrase) ?? WidgetCopy.daysLeft(row.daysLeft, digits: digits, dayCount: service.dayCount), detail: date.primary, secondDate: date.secondary, glyph: "MadarUpcoming", route: "madar://bahw/year", share: row.closed))
                }
            }
        }
        if draft.style.iftarCountdown, service.calendarDays.hijri(day).month == 9,
           let maghrib = prayer?.items.first(where: { $0.prayer == "maghrib" && $0.at > now }) {
            result.insert(.init(id: "iftar", title: "إلى الإفطار", value: "", detail: "بتوقيت مدينتك", glyph: "moon", route: "madar://salah", targetDate: maghrib.at), at: 0)
        }
        let location = service.prayerLocation(), civil = GregorianDay.containing(now, in: location.place.timeZone)
        let todayPrayers = PrayerTimesEngine.calculate(day: civil, place: location.place, options: location.options)
        let tomorrowPrayers = PrayerTimesEngine.calculate(day: civil.adding(days: 1), place: location.place, options: location.options)
        for i in result.indices {
            if ["quranCoverage", "quranReview"].contains(result[i].id) {
                result[i].preferredFrom = todayPrayers?.fajr; result[i].preferredUntil = todayPrayers?.dhuhr
            } else if result[i].id == "diaryLine" {
                result[i].preferredFrom = todayPrayers?.maghrib; result[i].preferredUntil = tomorrowPrayers?.fajr
            } else if result[i].id == "habitsToday" || result[i].id.hasPrefix("habit:") {
                let relevant = readings.first { row in row.isNow && (result[i].id == "habitsToday" || result[i].habitID == row.id) }
                if let rule = relevant?.summary.current?.rule {
                    let windows = [civil.adding(days: -1), civil].compactMap { day in
                        HabitEngine.window(rule: rule, civilDay: day, place: location.place, prayer: PrayerTimesEngine.calculate(day: day, place: location.place, options: location.options))
                    }
                    if let window = windows.first(where: { now >= $0.start && now < $0.end }) {
                        result[i].preferredFrom = window.start; result[i].preferredUntil = window.end
                    }
                }
            }
        }
        guard let familyID else { return result }
        return result.map { row in
            var row = row
            row.id += "@" + familyID
            row.familyID = familyID
            return row
        }
    }
}


struct SavedLobbyWidgets: View {
    @Bindable var session: AppSession
    @State private var configs: [WidgetCatalogSnapshot.Config] = []
    @Environment(\.colorScheme) private var colorScheme
    private var key: String { "\(session.prayerRevision)-\(session.protectedDataAuthorized)-\(Int(session.prayerNow().timeIntervalSince1970 / 60))" }
    var body: some View {
        WidgetMakerGlassGroup {
        BahwGridLayout(placements: BahwGrid.pack(configs.map { ($0.id.uuidString, size($0)) })) {
            ForEach(configs) { config in
                let style = (try? JSONDecoder().decode(WidgetMakerStyle.self, from: config.styleJSON)) ?? .init()
                WidgetMakerContent(config: config, family: size(config) == .small ? .systemSmall : size(config) == .large ? .systemLarge : .systemMedium,
                                   date: session.prayerNow(), timeZoneID: AppBahwService(session: session).prayerLocation().place.timeZoneID)
                    .padding(12).modifier(WidgetMakerAppSurface(style: style, dark: colorScheme == .dark))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("maker-lobby-" + config.id.uuidString)
            }
        }
        }
        .task(id: key) {
            guard session.protectedDataAuthorized else { configs = []; return }
            let drafts = (try? session.widgetMakerDrafts()) ?? []
            configs = drafts.filter { $0.style.surface == "lobby" }.compactMap { draft in
                let rows = session.widgetMakerRows(draft, at: session.prayerNow(), outside: false)
                if draft.style.hideWhenEmpty && rows.isEmpty { return nil }
                return .init(id: draft.id, name: draft.name, familyID: draft.familyID, styleJSON: (try? JSONEncoder().encode(draft.style)) ?? Data(), rows: rows)
            }
        }
    }
    private func size(_ config: WidgetCatalogSnapshot.Config) -> BahwBlockSize {
        switch config.familyID { case "small": .small; case "large", "extraLargePortrait": .large; default: .wide }
    }
}
