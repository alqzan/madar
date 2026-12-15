import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarSnapshots

struct WidgetMakerMemoryOption: Identifiable, Hashable {
    let day: GregorianDay
    let excerpt: String
    let primaryDate: String
    let secondaryDate: String
    var id: String { day.description }
    var itemID: String { "memory:" + day.description }
}

extension AppSession {
    /// RD7 (owner, 16 Oct): diary text reaches a widget only after the owner turns on `notes.widgetContent`, and never
    /// under the whole-app lock (the caller passes no rows then). Each row is shown `.privacySensitive()`.
    func diaryWidgetRows(today: GregorianDay) -> [RoomWidgetSnapshot.Row] {
        let context = ModelContext(container), route = BuiltRoomWidget.diaryWrite.route
        func excerpt(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            return line.count > 140 ? String(line.prefix(139)) + "…" : line
        }
        // Only the money-pinned lines, not every diary line ever written, on each widget publish.
        let mal: String? = "mal"
        let moneyEntries = bool("core.hideMoneyOutside") ? Set(((try? context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.pinnedEventKind == mal }))) ?? []).map { $0.id.uuidString }) : []
        var rows: [RoomWidgetSnapshot.Row] = []
        let diary = AppDiaryService(app: self)
        // The nearest year with a written line, not just the nearest year (an imported photo-only day has no words).
        let written = { (day: GregorianDay) -> DiaryDisplayLine? in (try? diary.day(day))?.lines.first(where: { ["normal", "late"].contains($0.kind) && !moneyEntries.contains($0.id) && !excerpt($0.text).isEmpty }) }
        if let facts = try? diary.memoryFacts(), let found = diary.memorySelection(facts: facts, today: today).days.lazy.compactMap({ d in written(d).map { (d, $0) } }).first {
            let (day, line) = found
            let labels = dateLabels(day)
            rows.append(.init(id: "thatDay", title: "في مثل هذا اليوم", value: excerpt(line.text), detail: labels.primary, secondDate: labels.secondary, route: "madar://notes"))
        }
        var revisions = FetchDescriptor<Entry>(predicate: #Predicate { $0.source == "revision" && $0.deletedAt == nil && $0.mergedInto == nil })
        revisions.propertiesToFetch = [\.sourceID]
        guard let liveRevisions = try? context.fetch(revisions) else { return rows }
        let replaced = Set(liveRevisions.compactMap { $0.sourceID.flatMap(UUID.init(uuidString:)) })
        var newest = FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil },
                                            sortBy: [SortDescriptor(\.eventAt, order: .reverse)])
        newest.fetchLimit = 1
        while let last = (try? context.fetch(newest))?.first {
            if !replaced.contains(last.id), !moneyEntries.contains(last.id.uuidString), !excerpt(last.text).isEmpty {
                if let day = try? GregorianDay(last.dayKey) {
                    let labels = dateLabels(day)
                    rows.append(.init(id: "lastLine", title: "آخر سطر", value: excerpt(last.text), detail: labels.primary, secondDate: labels.secondary, route: route))
                }
                break
            }
            newest.fetchOffset = (newest.fetchOffset ?? 0) + 1
        }
        return rows
    }

    /// The maker offers only written, visible days and reads no media bytes. The existing diary-widget opt-in
    /// remains required; choosing a day then pins that exact day instead of the automatic annual memory.
    func widgetMakerMemoryOptions(limit: Int = 24) -> [WidgetMakerMemoryOption] {
        guard bool("notes.widgetContent"), limit > 0 else { return [] }
        let diary = AppDiaryService(app: self)
        let today = AppBahwService(session: self).today
        guard let facts = try? diary.memoryFacts() else { return [] }
        let candidates = facts.filter { $0.hasWriting && !$0.hidden && $0.day <= today && (!$0.dayOne || bool("notes.includeDayOne")) }
            .map(\.day).sorted(by: >)
        let candidateDays = Array(candidates.prefix(limit * 3))
        let rowsByDay = diaryWidgetMemoryRows(on: candidateDays, facts: facts)
        var options: [WidgetMakerMemoryOption] = []
        for day in candidateDays {
            guard let row = rowsByDay[day.description] else { continue }
            options.append(.init(day: day, excerpt: row.value, primaryDate: row.detail, secondaryDate: row.secondDate))
            if options.count == limit { break }
        }
        return options
    }

    /// Re-resolve a selected day at publication time. Deleted days, empty days, hidden widget content,
    /// and money-pinned diary entries excluded by the outside privacy setting yield no row.
    func diaryWidgetMemoryRow(on day: GregorianDay) -> RoomWidgetSnapshot.Row? {
        diaryWidgetMemoryRows(on: [day])[day.description]
    }

    /// Resolve selected memories in one pass over the privacy filter. No media bytes leave the store,
    /// and a failed money-privacy read returns no diary text.
    func diaryWidgetMemoryRows(on days: [GregorianDay]) -> [String: RoomWidgetSnapshot.Row] {
        guard bool("notes.widgetContent"), !days.isEmpty else { return [:] }
        let diary = AppDiaryService(app: self)
        guard let facts = try? diary.memoryFacts() else { return [:] }
        return diaryWidgetMemoryRows(on: days, facts: facts)
    }

    private func diaryWidgetMemoryRows(on days: [GregorianDay], facts: [DiaryMemoryDay]) -> [String: RoomWidgetSnapshot.Row] {
        guard bool("notes.widgetContent"), !days.isEmpty else { return [:] }
        let today = AppBahwService(session: self).today
        let allowedDays = Set(facts.filter { $0.hasWriting && !$0.hidden && $0.day <= today && (!$0.dayOne || bool("notes.includeDayOne")) }.map { $0.day.description })
        guard !allowedDays.isEmpty else { return [:] }
        let context = ModelContext(container)
        let moneyEntries: Set<String>
        if bool("core.hideMoneyOutside") {
            let mal: String? = "mal"
            let descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.pinnedEventKind == mal && $0.deletedAt == nil && $0.mergedInto == nil })
            guard let entries = try? context.fetch(descriptor) else { return [:] }
            moneyEntries = Set(entries.map { $0.id.uuidString })
        } else {
            moneyEntries = []
        }
        let diary = AppDiaryService(app: self)
        var result: [String: RoomWidgetSnapshot.Row] = [:]
        for day in Set(days) {
            guard allowedDays.contains(day.description) else { continue }
            guard let lines = try? diary.day(day).lines,
                  let line = lines.first(where: { ["normal", "late"].contains($0.kind) && !moneyEntries.contains($0.id) && !widgetMemoryExcerpt($0.text).isEmpty }) else { continue }
            let dates = dateLabels(day, first: diaryFirstCalendar)
            result[day.description] = .init(id: "memory:" + day.description, title: "ذكرى اخترتها", value: widgetMemoryExcerpt(line.text),
                                            detail: dates.primary, secondDate: dates.secondary, route: "madar://notes/day/" + day.description)
        }
        return result
    }

}

private func widgetMemoryExcerpt(_ text: String) -> String {
    let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
    return line.count > 140 ? String(line.prefix(139)) + "…" : line
}
