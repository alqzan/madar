import Foundation

/// «استكشف أيامًا من صورك» (Request B item 19): the past days that have photos in the library but nothing saved in the diary yet,
/// newest first. Pure: the app gives the photos' dates and the days the diary already holds. Nothing is attached by this.
public enum DiaryPhotoDays {
    public struct Suggestion: Equatable, Sendable { public let day: GregorianDay; public let photos: Int }
    public static func unwritten(photoDates: [Date], zone: TimeZone, written: Set<GregorianDay>, today: GregorianDay, limit: Int = 60) -> [Suggestion] {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        var counts: [GregorianDay: Int] = [:]
        for date in photoDates {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day,
                  let day = try? GregorianDay(String(format: "%04d-%02d-%02d", y, m, d)), day < today, !written.contains(day) else { continue }
            counts[day, default: 0] += 1
        }
        return counts.map { Suggestion(day: $0.key, photos: $0.value) }.sorted { $0.day > $1.day }.prefix(max(0, limit)).map { $0 }
    }
}
