import Foundation
import Testing
@testable import MadarCore

/// Hidden problem 16 and cities without prayer times. Expected values come from the owner's description.
struct HiddenProblemsCalendarTests {
    @Test func aMaghribDayAlreadyCarriesTheNextHijriDay() throws {
        let day = try GregorianDay("2027-02-07")
        let prayers = try #require(PrayerTimesEngine.calculate(day: day, place: .riyadh))
        let after = prayers.maghrib.addingTimeInterval(60)
        let stored = try MadarDay.resolve(instant: after, place: .riyadh, boundary: .maghrib, prayerDays: [prayers])
        #expect(stored.dayKey == "2027-02-07")
        // The same evening the diary already shows the night's Hijri date; the stored key must agree with it.
        #expect(stored.hijri == DualDate.diaryNightHijri(instant: after, prayers: prayers))
        // And with a Fajr-boundary day the stored Hijri stays that of its own civil day.
        let fajr = try MadarDay.resolve(instant: after, place: .riyadh, boundary: .fajr, prayerDays: [prayers])
        #expect(fajr.hijri == HijriCalendar.date(for: day.date(in: ActivePlace.riyadh.timeZone).addingTimeInterval(12 * 3600), timeZone: ActivePlace.riyadh.timeZone))
    }
    @Test func aCityWithNoPrayerTimesFallsBackToMidnight() throws {
        let instant = ISO8601DateFormatter().date(from: "2026-06-21T01:00:00Z")!
        let stored = try MadarDay.resolve(instant: instant, place: .riyadh, boundary: .fajr, prayerDays: [])
        #expect(stored.dayKey == "2026-06-21")
    }
}
