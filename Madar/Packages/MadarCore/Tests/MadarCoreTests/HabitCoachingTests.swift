import Foundation
import Testing
@testable import MadarCore

/// Expected values are worked out by hand from the rules in HabitCoaching, not read from the code.
struct HabitCoachingTests {
    let gmt = TimeZone(identifier: "GMT")!
    func clock(_ hour: Int, _ minute: Int, day: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(1_800_000_000 - 1_800_000_000 % 86_400 + day * 86_400 + hour * 3_600 + minute * 60)) }
    func rule(start: Int? = 1_200, end: Int? = 1_260, anchor: Prayer? = nil) -> HabitRule {
        var r = HabitRule(effectiveFrom: try! GregorianDay("2026-12-01")); r.windowStart = start; r.windowEnd = end; r.windowAnchor = anchor; return r
    }
    func times(_ list: [(Int, Int)]) -> [Date] { list.enumerated().map { clock($1.0, $1.1, day: $0) } }

    @Test func morningLoggerOfAnEveningReminderIsSuggestedAQuarterHourBeforeTheirUsualTime() {
        let logs = times([(6, 10), (6, 20), (6, 25), (6, 30), (6, 30), (6, 40), (6, 45), (6, 50)])
        let s = HabitCoaching.suggestedWindow(rule: rule(), completionTimes: logs, timeZone: gmt)
        // Median of 390,... = (390+390)/2 = 390 → (390-15)/15*15 = 375; length 60 → end 435.
        #expect(s?.start == 375); #expect(s?.end == 435)
    }
    @Test func tooFewLogsAnAlreadyCloseWindowScatteredLogsAndPrayerAnchorsGetNoSuggestion() {
        let seven = times([(6, 10), (6, 20), (6, 25), (6, 30), (6, 30), (6, 40), (6, 45)])
        #expect(HabitCoaching.suggestedWindow(rule: rule(), completionTimes: seven, timeZone: gmt) == nil)
        let close = times([(20, 0), (20, 5), (20, 10), (20, 10), (20, 15), (20, 20), (20, 25), (20, 30)])
        #expect(HabitCoaching.suggestedWindow(rule: rule(), completionTimes: close, timeZone: gmt) == nil)
        let scattered = times([(7, 0), (9, 0), (11, 0), (13, 0), (15, 0), (17, 0), (19, 0), (21, 0)])
        #expect(HabitCoaching.suggestedWindow(rule: rule(), completionTimes: scattered, timeZone: gmt) == nil)
        let morning = times([(6, 10), (6, 20), (6, 25), (6, 30), (6, 30), (6, 40), (6, 45), (6, 50)])
        #expect(HabitCoaching.suggestedWindow(rule: rule(anchor: .fajr), completionTimes: morning, timeZone: gmt) == nil)
        #expect(HabitCoaching.suggestedWindow(rule: rule(start: nil, end: nil), completionTimes: morning, timeZone: gmt) == nil)
    }
    @Test func midnightLoggersWrapAroundTheClock() {
        let logs = times([(23, 50), (0, 10), (23, 50), (0, 10), (23, 50), (0, 10), (23, 50), (0, 10)])
        // Median minute 0 → (0-15) wraps to 1425 → /15*15 = 1425; length 60 → end (1425+60) % 1440 = 45.
        let s = HabitCoaching.suggestedWindow(rule: rule(), completionTimes: logs, timeZone: gmt)
        #expect(s?.start == 1_425); #expect(s?.end == 45)
    }

    func summary(streak: Int, misses: Int) -> HabitSummary { .init(periods: [], streak: streak, consecutiveMisses: misses) }
    func daily(_ target: Int, minimum: Int? = nil, measure: HabitMeasure = .count) -> HabitRule {
        var r = HabitRule(effectiveFrom: try! GregorianDay("2026-12-01")); r.measure = measure; r.target = target; r.minimum = minimum; r.unit = measure == .duration ? "minutes" : "cups"; return r
    }
    let today = try! GregorianDay("2026-12-16")

    @Test func lighterWeekHalvesTheTargetForSevenDaysThenReturnsOnItsOwn() throws {
        let offer = try #require(HabitCoaching.lighterWeek(current: daily(8), summary: summary(streak: 0, misses: 3), upcoming: [], today: today, breakAfter: 2))
        #expect(offer.rule.target == 4); #expect(offer.rule.effectiveFrom == today)
        #expect(offer.steps.count == 1); #expect(offer.steps[0].target == 8); #expect(offer.steps[0].effectiveFrom == today.adding(days: 7))
        #expect(offer.lightTarget == 4); #expect(offer.lastLightDay == today.adding(days: 6))
    }
    @Test func aMinimumOfOneLeavesNothingLighterToOffer() {
        #expect(HabitCoaching.lighterWeek(current: daily(8, minimum: 1), summary: summary(streak: 0, misses: 3), upcoming: [], today: today, breakAfter: 2) == nil)
    }
    @Test func lighterWeekUsesTheHabitsOwnMinimumAndKeepsItOnReturn() throws {
        let offer = try #require(HabitCoaching.lighterWeek(current: daily(30, minimum: 10, measure: .duration), summary: summary(streak: 0, misses: 2), upcoming: [], today: today, breakAfter: 2))
        #expect(offer.rule.target == 5); #expect(offer.rule.minimum == nil); #expect(offer.steps[0].target == 30); #expect(offer.steps[0].minimum == 10)
    }
    @Test func lighterWeekIsNotOfferedWhileAStreakLivesOrForOnceHabitsOrWithPlannedChanges() {
        #expect(HabitCoaching.lighterWeek(current: daily(8), summary: summary(streak: 5, misses: 1), upcoming: [], today: today, breakAfter: 2) == nil)
        #expect(HabitCoaching.lighterWeek(current: daily(1, measure: .once), summary: summary(streak: 0, misses: 3), upcoming: [], today: today, breakAfter: 2) == nil)
        #expect(HabitCoaching.lighterWeek(current: daily(8), summary: summary(streak: 0, misses: 3), upcoming: [daily(10)], today: today, breakAfter: 2) == nil)
        #expect(HabitCoaching.lighterWeek(current: daily(8), summary: summary(streak: 0, misses: 1), upcoming: [], today: today, breakAfter: 2) == nil)
    }
}
