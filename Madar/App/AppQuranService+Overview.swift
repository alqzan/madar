import Foundation
import MadarCore
import MadarData
import MadarQuran
import MadarCommands

/// What the memorization tools show from the room's own data: the gentle streak, the minor review (last 20 memorized pages), the three
/// layers and the 7-day alert. Nothing is stored; every number is derived from the sessions and completion days already recorded.
struct QuranToolsOverview: Sendable {
    var streak = 0
    var minorPages: [Int] = []
    var layers: [ThreeLayerReview.Layer: [Int]] = [:]
    var overdue: [Int] = []
    var memorizedCount = 0
}

extension AppQuranService {
    func toolsOverview(graceDay: Bool) async throws -> QuranToolsOverview {
        let (snapshots, _, _) = try await snapshotsOffMain(at: clock(), hifzLevels: [nil])
        guard let value = snapshots.first else { throw DataError.invalidValue("Quran tools snapshot") }
        return Self.overview(from: value, graceDay: graceDay)
    }
    nonisolated static func overview(from value: QuranDataSnapshot, graceDay: Bool) -> QuranToolsOverview {
        let today = value.day.date
        func index(_ day: GregorianDay) -> Int { MadarCalendarDays.distance(from: today, to: day) }
        let done = Set(value.activities.filter(\.countsForStreak).map { index($0.dayKey) })
        var lastReview: [Int: Int] = [:]
        for session in value.sessions where [.review, .free, .qiyam].contains(session.kind) {
            for grade in session.grades { lastReview[grade.page] = max(lastReview[grade.page] ?? Int.min, index(session.dayKey)) }
        }
        let pages = value.completedOn.map { ThreeLayerReview.Page(page: $0.key, memorizedOn: index($0.value), lastReviewedOn: lastReview[$0.key]) }
        return QuranToolsOverview(streak: WirdStreak.current(done: done, today: 0, grace: graceDay),
                                  minorPages: MinorReview.pages(completedOn: value.completedOn.mapValues { $0.date(in: .gmt) }),
                                  layers: ThreeLayerReview.layers(pages, today: 0), overdue: ThreeLayerReview.overdue(pages, today: 0), memorizedCount: pages.count)
    }
}
