import Foundation

/// Part 3 (owner, overnight order): engines for ready-made plans, a gentle wird streak with a weekly grace day, and the three-layer review
/// with its 7-day alert. Days are integer day numbers (any consistent day index); nothing is stored — the streak is derived (CLAUDE.md).

/// A ready-made plan the reader can pick instead of typing numbers: a total of pages over a number of days.
public struct QuranReadyPlan: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let totalPages: Int
    public let days: Int
    /// Pages for one day, rounded up so the plan always finishes on time.
    public var pagesPerDay: Int { (totalPages + days - 1) / days }
    public static let mushafPages = 604
    public static let all: [QuranReadyPlan] = [
        .init(id: "khatma-30", title: "ختمة في ٣٠ يومًا", totalPages: mushafPages, days: 30),
        .init(id: "khatma-60", title: "ختمة في شهرين", totalPages: mushafPages, days: 60),
        .init(id: "khatma-90", title: "ختمة في ٣ أشهر", totalPages: mushafPages, days: 90),
        .init(id: "khatma-180", title: "ختمة في ٦ أشهر", totalPages: mushafPages, days: 180),
        .init(id: "khatma-365", title: "ختمة في سنة", totalPages: mushafPages, days: 365),
        .init(id: "juz-day", title: "جزء كل يوم", totalPages: 20, days: 1)
    ]
}

/// A wird streak that forgives one missed day in any seven («يوم راحة»). Today never breaks it while it is still open.
public enum WirdStreak {
    /// Consecutive days up to `today` on which the wird was done, allowing one skipped day per rolling week when `grace` is on.
    public static func current(done: Set<Int>, today: Int, grace: Bool = true) -> Int {
        var day = done.contains(today) ? today : today - 1
        var count = 0, lastForgiven: Int?
        while day >= (done.min() ?? day) {
            if done.contains(day) { count += 1 }
            else if grace, lastForgiven.map({ $0 - day >= 7 }) ?? true, done.contains(day - 1) { lastForgiven = day }
            else { break }
            day -= 1
        }
        return count
    }
}

/// Memorized pages in three layers by how long ago they were memorized: near (up to 30 days), middle (up to 180), far. A page not
/// reviewed for 7 days raises the alert, whichever layer it is in.
public enum ThreeLayerReview {
    public enum Layer: String, Sendable, CaseIterable { case near, middle, far }
    public struct Page: Equatable, Sendable {
        public var page: Int; public var memorizedOn: Int; public var lastReviewedOn: Int?
        public init(page: Int, memorizedOn: Int, lastReviewedOn: Int? = nil) { self.page = page; self.memorizedOn = memorizedOn; self.lastReviewedOn = lastReviewedOn }
    }
    public static let alertDays = 7
    public static func layer(_ page: Page, today: Int) -> Layer {
        let age = today - page.memorizedOn
        return age <= 30 ? .near : age <= 180 ? .middle : .far
    }
    public static func layers(_ pages: [Page], today: Int) -> [Layer: [Int]] {
        Dictionary(grouping: pages, by: { layer($0, today: today) }).mapValues { $0.map(\.page).sorted() }
    }
    /// Pages whose last review (or, never reviewed, memorization) is `alertDays` or more days ago, the longest-waiting first.
    public static func overdue(_ pages: [Page], today: Int) -> [Int] {
        pages.filter { today - ($0.lastReviewedOn ?? $0.memorizedOn) >= alertDays }
            .sorted { ($0.lastReviewedOn ?? $0.memorizedOn) < ($1.lastReviewedOn ?? $1.memorizedOn) }.map(\.page)
    }
}
