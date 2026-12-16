import Foundation
import Testing
@testable import MadarCore

struct DiaryPhotoDaysTests {
    let riyadh = TimeZone(identifier: "Asia/Riyadh")!
    let today = try! GregorianDay("2026-12-16")
    func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func groupsPhotosByLocalDayAndSkipsWrittenAndFutureDaysNewestFirst() {
        let dates = [at("2026-12-10T09:00:00+03:00"), at("2026-12-10T21:30:00+03:00"), at("2026-12-01T12:00:00+03:00"),
                     at("2026-12-05T08:00:00+03:00"), at("2026-12-16T10:00:00+03:00"), at("2026-12-20T10:00:00+03:00")]
        let written: Set<GregorianDay> = [try! GregorianDay("2026-12-05")]
        let result = DiaryPhotoDays.unwritten(photoDates: dates, zone: riyadh, written: written, today: today)
        // 12-05 is written, 12-16 is today and 12-20 is the future; two photos fall on 12-10, one on 12-01.
        #expect(result == [.init(day: try! GregorianDay("2026-12-10"), photos: 2), .init(day: try! GregorianDay("2026-12-01"), photos: 1)])
    }
    @Test func aLateNightPhotoBelongsToTheLocalDayNotUTC() {
        // 23:30 in Riyadh on the 9th is 20:30 UTC on the 9th; 00:30 in Riyadh on the 10th is 21:30 UTC on the 9th.
        let dates = [at("2026-12-09T23:30:00+03:00"), at("2026-12-10T00:30:00+03:00")]
        let result = DiaryPhotoDays.unwritten(photoDates: dates, zone: riyadh, written: [], today: today)
        #expect(result.map(\.day.description) == ["2026-12-10", "2026-12-09"] && result.allSatisfy { $0.photos == 1 })
    }
    @Test func theLimitKeepsTheNewestDays() {
        let dates = (1...5).map { at("2026-12-0\($0)T12:00:00+03:00") }
        #expect(DiaryPhotoDays.unwritten(photoDates: dates, zone: riyadh, written: [], today: today, limit: 2).map(\.day.description) == ["2026-12-05", "2026-12-04"])
    }
}
