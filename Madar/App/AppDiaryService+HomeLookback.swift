import Foundation
import SwiftData
import ImageIO
import UniformTypeIdentifiers
import MadarCore
import MadarData

// Owner, 4 Dec 2026: the diary home looks back (the past days, a little of this month, one memory); today's page waits in a window
// docked at the bottom. This file is the one definition of what the home counts.

/// One past day on the home's strip: written or not, the owner's words, or the day's first photo.
struct DiaryLookbackDay: Identifiable, Sendable {
    var id: String { day.description }
    let day: GregorianDay
    /// The archive's own definition (`DiaryDaySummary.hasSavedContent`): the same day carries a dot in the month and counts in «هذا الشهر».
    let written: Bool
    /// The archive's excerpt (the newest line written), nil on a day with nothing saved.
    let excerpt: String?
    /// A small JPEG of the day's first photo: the page's cover first, then the entries' photos in the order the day has them.
    var thumbnail: Data? = nil
}

/// «هذا الشهر» on the home. Every figure is derived when it is read, never stored.
struct DiaryMonthFigures: Equatable, Sendable {
    /// Days of the diary calendar's current month, up to today, with something saved.
    let daysWritten: Int
    /// Written days in a row ending today, or ending yesterday while today is still open.
    let run: Int
    /// The run reached the oldest day the home reads back (`AppDiaryService.runReadLimit`): the true run is at least this long.
    let runCapped: Bool
    /// Words in the owner's own lines (normal and late ink) on the days of this month.
    let words: Int
}

struct DiaryHomeLookback: Sendable {
    let today: GregorianDay
    /// Yesterday first, then the thirteen days before it.
    let days: [DiaryLookbackDay]
    /// The diary calendar's current month (Gregorian or Hijri, by `notes.calendarFirst`).
    let monthDays: [GregorianDay]
    /// Written days among the month and the strip.
    let written: Set<GregorianDay>
    let figures: DiaryMonthFigures
    /// Something was written before the oldest day read: the archive is worth opening even when the strip is empty.
    let hasOlderWriting: Bool
}

private struct DiaryLookbackExtras: Sendable {
    let words: Int
    let thumbnails: [GregorianDay: Data]
    let hasOlderWriting: Bool
}

extension AppDiaryService {
    /// Days on the home's strip, yesterday included.
    nonisolated static let lookbackLength = 14
    /// How far back a run is followed in one more read, and the most the home ever reads back for it.
    nonisolated static let runReadChunk = 120
    nonisolated static let runReadLimit = 730

    /// A word is a run of characters between spaces that holds a letter or a digit: «سوّت» and «١٦:٤٠» are one word each, a lone «—» none.
    nonisolated static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).filter { token in token.contains { $0.isLetter || $0.isNumber } }.count
    }

    /// Written days in a row ending today, or yesterday while today has nothing yet (an open day does not break the run).
    /// `reachedFloor` says the run ran past `floor`, the oldest day the caller has read: the caller reads further back and asks again.
    nonisolated static func writtenRun(_ written: Set<GregorianDay>, today: GregorianDay, floor: GregorianDay) -> (days: Int, reachedFloor: Bool) {
        var day = written.contains(today) ? today : today.adding(days: -1)
        var days = 0
        while day >= floor, written.contains(day) {
            days += 1
            day = day.adding(days: -1)
        }
        return (days, days > 0 && day < floor)
    }

    /// Days of `month` up to today that hold something saved.
    nonisolated static func writtenDays(in month: [GregorianDay], through today: GregorianDay, written: Set<GregorianDay>) -> Int {
        month.filter { $0 <= today && written.contains($0) }.count
    }

    /// The home's look back: the fourteen days before today, this month's written days, run and words. One archive read over the
    /// month and the strip (the same summaries the archive shows), a further read only while the run reaches its oldest day, and one
    /// small read for the words and the strip's photo thumbnails.
    func homeLookbackOffMain(today: GregorianDay) async throws -> DiaryHomeLookback {
        try authorizeRead()
        let generation = app.storeGeneration, container = app.container
        let grid = diaryCalendar, parts = grid.parts(today)
        let monthDays = grid.days(year: parts.year ?? today.year, month: parts.month ?? today.month)
        let monthStart = min(monthDays.first ?? today, today)
        let strip = (1...Self.lookbackLength).map { today.adding(days: -$0) }
        let oldest = min(monthStart, strip.last ?? today)
        let summaries = try await archiveDaysOffMain(in: oldest...today)
        var written = Set(summaries.filter(\.hasSavedContent).map(\.day))
        var floor = oldest
        var run = Self.writtenRun(written, today: today, floor: floor)
        while run.reachedFloor, MadarCalendarDays.distance(from: floor, to: today) < Self.runReadLimit {
            let older = floor.adding(days: -Self.runReadChunk)
            let more = try await archiveDaysOffMain(in: older...floor.adding(days: -1))
            written.formUnion(more.filter(\.hasSavedContent).map(\.day))
            floor = older
            run = Self.writtenRun(written, today: today, floor: floor)
        }
        let summaryByDay = Dictionary(summaries.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        // `notes.showPhoto` off: the strip shows the day's words, as the memory does.
        let photoDays = app.bool("notes.showPhoto") ? strip.filter { !(summaryByDay[$0]?.photoIDs.isEmpty ?? true) } : []
        let extras = try await Self.readLookbackExtras(container: container, words: monthStart...today, photoDays: photoDays, olderThan: oldest)
        try authorizeRead()
        try Task.checkCancellation()
        guard app.storeGeneration == generation, app.container === container else { throw CancellationError() }
        let days = strip.map { day -> DiaryLookbackDay in
            let summary = summaryByDay[day], isWritten = summary?.hasSavedContent == true
            return DiaryLookbackDay(day: day, written: isWritten, excerpt: isWritten ? summary?.excerpt : nil, thumbnail: isWritten ? extras.thumbnails[day] : nil)
        }
        let figures = DiaryMonthFigures(daysWritten: Self.writtenDays(in: monthDays, through: today, written: written),
                                        run: run.days, runCapped: run.reachedFloor, words: extras.words)
        return .init(today: today, days: days, monthDays: monthDays, written: written.filter { $0 >= oldest }, figures: figures,
                     hasOlderWriting: extras.hasOlderWriting)
    }

    @concurrent private static func readLookbackExtras(container: ModelContainer, words range: ClosedRange<GregorianDay>,
                                                        photoDays: [GregorianDay], olderThan oldest: GregorianDay) async throws -> DiaryLookbackExtras {
        try Task.checkCancellation()
        let context = ModelContext(container)
        let first = range.lowerBound.description, last = range.upperBound.description
        let entries = visible(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= first && $0.dayKey <= last
        })))
        let words = entries.reduce(0) { total, entry in
            guard entry.source != "autoPinned", entry.ink == "normal" || entry.ink == "late" else { return total }
            return total + wordCount(entry.textFormat == "markdown" ? DayOneMarkdown.plain(entry.text) : entry.text)
        }
        var thumbnails: [GregorianDay: Data] = [:]
        for day in photoDays {
            try Task.checkCancellation()
            if let thumbnail = try firstPhotoThumbnail(day, context: context) { thumbnails[day] = thumbnail }
        }
        let oldestKey = oldest.description
        var older = FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey < oldestKey })
        older.fetchLimit = 1
        older.propertiesToFetch = [\.id]
        let hasOlderWriting = try !context.fetch(older).isEmpty
        try Task.checkCancellation()
        return .init(words: words, thumbnails: thumbnails, hasOlderWriting: hasOlderWriting)
    }

    /// The photo the day page itself leads with (`readDisplayDay`): the page's cover, then the entries' photos by the moment they describe.
    nonisolated private static func firstPhotoThumbnail(_ day: GregorianDay, context: ModelContext) throws -> Data? {
        let key = day.description
        let entries = visible(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate {
            $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil
        }, sortBy: [SortDescriptor(\.eventAt)])))
        let cover = try context.fetch(FetchDescriptor<DayPage>(predicate: #Predicate {
            $0.dayKey == key && $0.deletedAt == nil && $0.mergedInto == nil
        })).max { $0.updatedAt < $1.updatedAt }?.photoMediaID
        let candidates = (cover.map { [$0] } ?? []) + entries.flatMap(\.attachmentMediaIDs)
        guard !candidates.isEmpty else { return nil }
        let rows = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate {
            candidates.contains($0.id) && $0.deletedAt == nil && $0.mergedInto == nil
        }))
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in candidates {
            try Task.checkCancellation()
            guard let media = byID[id], media.kind == "photo", media.state != "missing" else { continue }
            if let thumbnail = thumbnail(of: media) { return thumbnail }
        }
        return nil
    }

    /// A strip-sized JPEG. A file-backed photo is read from its file without loading it whole; an inline one from its bytes.
    nonisolated private static func thumbnail(of media: Media) -> Data? {
        let source: CGImageSource?
        if let url = media.fileURL() { source = CGImageSourceCreateWithURL(url as CFURL, nil) }
        else if let data = media.content() { source = CGImageSourceCreateWithData(data as CFData, nil) }
        else { source = nil }
        guard let source else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 360]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
