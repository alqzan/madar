import Foundation

/// Request B item 14: two suggestions that are only ever offered, never applied silently. Pure; the app asks the user first.
public enum HabitCoaching {
    /// A better clock window for a habit's reminder, from when its user really logs it. Needs a clock window (not one anchored to
    /// a prayer), at least `HabitRoomInsights.minimumLogs` live completion times, 60% of them within an hour of the median, and a
    /// median at least an hour away from the current start. The new window keeps its length and starts on a quarter hour.
    public static func suggestedWindow(rule: HabitRule, completionTimes: [Date], timeZone: TimeZone) -> (start: Int, end: Int)? {
        guard rule.windowAnchor == nil, let currentStart = rule.windowStart, let currentEnd = rule.windowEnd,
              completionTimes.count >= HabitRoomInsights.minimumLogs,
              let median = RoomReminders.learnedHabitMinute(eventTimes: completionTimes, timeZone: timeZone) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let sample = completionTimes.sorted(by: >).prefix(RoomReminders.learnedTimeSample)
        func distance(_ a: Int, _ b: Int) -> Int { let d = abs(a - b) % 1_440; return min(d, 1_440 - d) }
        let near = sample.filter { distance(calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0), median) <= 60 }.count
        guard Double(near) / Double(sample.count) >= 0.6, distance(currentStart, median) >= 60 else { return nil }
        let length = (currentEnd - currentStart + 1_440) % 1_440
        let start = (((median - 15) % 1_440 + 1_440) % 1_440) / 15 * 15
        return (start, (start + length) % 1_440)
    }

    /// The lighter week offered after a lapse: today's rule at a lighter target for seven days, then a dated step that returns
    /// the original rule on its own. The past is not rewritten, and a streak already broken stays broken.
    public static func lighterWeek(current: HabitRule, summary: HabitSummary, upcoming: [HabitRule], today: GregorianDay, breakAfter: Int)
        -> (rule: HabitRule, steps: [HabitRule], lightTarget: Int, lastLightDay: GregorianDay)? {
        guard current.frequency == .daily, [.count, .duration, .health].contains(current.measure), current.target >= 2,
              upcoming.isEmpty, summary.streak == 0, summary.consecutiveMisses >= breakAfter else { return nil }
        // Lighter than what already counts: a habit with a minimum is halved from that minimum, since the minimum keeps its streak anyway.
        let base = current.minimum ?? current.target
        let light = (base + 1) / 2
        guard light >= 1, light < base else { return nil }
        var lighter = current; lighter.effectiveFrom = today; lighter.target = light; lighter.minimum = nil
        var back = current; back.effectiveFrom = today.adding(days: 7)
        return (lighter, [back], light, today.adding(days: 6))
    }
}
