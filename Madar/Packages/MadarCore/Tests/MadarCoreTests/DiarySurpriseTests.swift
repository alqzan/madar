import Testing
@testable import MadarCore

struct DiarySurpriseTests {
    func d(_ s: String) -> GregorianDay { try! GregorianDay(s) }
    let today = try! GregorianDay("2026-12-16")

    @Test func picksOnlyPastDaysByTheRollAndNeverToday() {
        let days = [d("2026-12-16"), d("2026-12-10"), d("2026-11-01"), d("2026-12-20")]
        // Past days sorted: 11-01, 12-10. roll 0 → first, roll 0.99 → last.
        #expect(DiarySurprise.pick(days: days, recent: [], today: today, roll: 0) == d("2026-11-01"))
        #expect(DiarySurprise.pick(days: days, recent: [], today: today, roll: 0.99) == d("2026-12-10"))
    }
    @Test func skipsRecentlyShownDaysAndFallsBackWhenAllWereShown() {
        let days = [d("2026-01-01"), d("2026-01-02"), d("2026-01-03")]
        #expect(DiarySurprise.pick(days: days, recent: [d("2026-01-01"), d("2026-01-02")], today: today, roll: 0) == d("2026-01-03"))
        #expect(DiarySurprise.pick(days: days, recent: days, today: today, roll: 0) == d("2026-01-01"))
    }
    @Test func nothingToOfferForAnEmptyOrFutureOnlyArchive() {
        #expect(DiarySurprise.pick(days: [], recent: [], today: today, roll: 0.5) == nil)
        #expect(DiarySurprise.pick(days: [d("2026-12-16")], recent: [], today: today, roll: 0.5) == nil)
    }
    @Test func rememberingKeepsNewestFirstWithoutRepeatsAndCapsAtTen() {
        var recent: [GregorianDay] = []
        for n in 1...12 { recent = DiarySurprise.remembering(d("2026-01-" + (n < 10 ? "0\(n)" : "\(n)")), in: recent) }
        #expect(recent.count == 10 && recent.first == d("2026-01-12") && recent.last == d("2026-01-03"))
        recent = DiarySurprise.remembering(d("2026-01-05"), in: recent)
        #expect(recent.first == d("2026-01-05") && recent.filter { $0 == d("2026-01-05") }.count == 1 && recent.count == 10)
    }
}
