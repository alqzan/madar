import Foundation
import Testing
@testable import MadarCore

/// Expected values are worked out by hand from the rule: elapsed = banked + (now - runningSince), minutes = round(elapsed / 60) with a floor of 1 above 10 s.
struct HabitTimerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let reading = UUID(), sport = UUID()

    @Test func runPauseResumeAddsOnlyRunningTime() {
        var timer = HabitTimer(periodKey: "2026-12-15", dayKey: "2026-12-15", now: t0)
        timer.pause(at: t0.addingTimeInterval(20 * 60))
        // Paused for an hour: nothing accrues.
        #expect(timer.elapsed(at: t0.addingTimeInterval(80 * 60)) == 1_200)
        timer.resume(at: t0.addingTimeInterval(80 * 60))
        #expect(timer.elapsed(at: t0.addingTimeInterval(90 * 60)) == 1_200 + 600)
        #expect(timer.minutesToLog(at: t0.addingTimeInterval(90 * 60)) == 30)
    }
    @Test func elapsedSurvivesRelaunchBecauseItIsStoredNotCounted() throws {
        var timers = HabitTimers(); timers.start(reading, periodKey: "d1", dayKey: "d1", now: t0)
        let stored = try JSONEncoder().encode(timers)
        let restored = try JSONDecoder().decode(HabitTimers.self, from: stored)
        // The app was closed for 45 minutes; the restored timer still knows.
        #expect(restored[habit: reading]?.elapsed(at: t0.addingTimeInterval(45 * 60)) == 2_700)
    }
    @Test func clockMovedBackNeverGoesNegativeOrShrinksBankedTime() {
        var timer = HabitTimer(periodKey: "d1", dayKey: "d1", now: t0)
        timer.pause(at: t0.addingTimeInterval(600))
        timer.resume(at: t0.addingTimeInterval(700))
        #expect(timer.elapsed(at: t0.addingTimeInterval(100)) == 600)
    }
    @Test func twoHabitsRunIndependentlyAndFinishLogsOnce() {
        var timers = HabitTimers()
        let startedReading = timers.start(reading, periodKey: "d1", dayKey: "d1", now: t0)
        let startedSport = timers.start(sport, periodKey: "d1", dayKey: "d1", now: t0.addingTimeInterval(600))
        let startedReadingAgain = timers.start(reading, periodKey: "d1", dayKey: "d1", now: t0.addingTimeInterval(700))
        #expect(startedReading && startedSport)
        #expect(!startedReadingAgain, "a second start never makes a second timer")
        timers.pause(sport, now: t0.addingTimeInterval(1_200))
        let first = timers.finish(reading, now: t0.addingTimeInterval(2_400))
        #expect(first?.minutes == 40)
        let second = timers.finish(reading, now: t0.addingTimeInterval(2_500))
        #expect(second == nil, "pressing finish twice logs nothing the second time")
        // The sport timer is untouched: 10 minutes ran, then paused.
        #expect(timers[habit: sport]?.elapsed(at: t0.addingTimeInterval(9_999)) == 600)
        let sportDone = timers.finish(sport, now: t0.addingTimeInterval(9_999))
        #expect(sportDone?.minutes == 10)
    }
    @Test func sessionKeepsThePeriodItStartedIn() {
        var timers = HabitTimers(); timers.start(reading, periodKey: "2026-12-15", dayKey: "2026-12-15", now: t0)
        // Finished the next day: still logged to the period it began in.
        let done = timers.finish(reading, now: t0.addingTimeInterval(26 * 3_600))
        #expect(done?.periodKey == "2026-12-15"); #expect(done?.dayKey == "2026-12-15")
    }
    @Test func tinyRunsLogNothingAndShortOnesLogAtLeastOneMinute() {
        #expect(HabitTimer(periodKey: "d", dayKey: "d", now: t0).minutesToLog(at: t0.addingTimeInterval(9)) == 0)
        #expect(HabitTimer(periodKey: "d", dayKey: "d", now: t0).minutesToLog(at: t0.addingTimeInterval(20)) == 1)
        #expect(HabitTimer(periodKey: "d", dayKey: "d", now: t0).minutesToLog(at: t0.addingTimeInterval(89)) == 1)
        #expect(HabitTimer(periodKey: "d", dayKey: "d", now: t0).minutesToLog(at: t0.addingTimeInterval(91)) == 2)
    }
    @Test func failedLogCanPutTheTimerBackUnchangedAndPruneKeepsOnlyValidHabits() {
        var timers = HabitTimers(); timers.start(reading, periodKey: "p", dayKey: "d", now: t0); timers.start(sport, periodKey: "p", dayKey: "d", now: t0)
        let done = timers.finish(reading, now: t0.addingTimeInterval(600))
        #expect(done?.minutes == 10)
        if let done { timers.restore(reading, done.timer) }
        #expect(timers[habit: reading]?.elapsed(at: t0.addingTimeInterval(600)) == 600)
        timers.prune(keeping: [sport])
        #expect(timers[habit: reading] == nil); #expect(timers[habit: sport] != nil)
    }
}
