import Foundation

/// Optional stopwatch for a duration habit (Request B item 14). It never counts in the background: it stores only when it
/// started running and how much was already banked, so elapsed time is always `now - runningSince + banked`, which survives
/// the app being closed. Each habit has its own independent state, so two habits can run at once.
public struct HabitTimer: Codable, Equatable, Sendable {
    /// The period the user saw when the timer started: a session that runs past midnight or a period change is still
    /// logged to the period it began in.
    public let periodKey: String
    /// The civil day the timer began on («٢٠٢٦-١٢-١٥»): a timer finished after midnight is logged to this day, not to today.
    public let dayKey: String
    /// Seconds banked before the current run started (set by pause).
    public private(set) var bankedSeconds: TimeInterval
    /// When the current run began; nil while paused.
    public private(set) var runningSince: Date?

    public init(periodKey: String, dayKey: String, now: Date) { self.periodKey = periodKey; self.dayKey = dayKey; bankedSeconds = 0; runningSince = now }

    public var isRunning: Bool { runningSince != nil }

    /// Elapsed seconds at `now`. A clock moved backwards never makes it negative or shorter than what was banked.
    public func elapsed(at now: Date) -> TimeInterval {
        bankedSeconds + max(0, runningSince.map { now.timeIntervalSince($0) } ?? 0)
    }
    public mutating func pause(at now: Date) {
        guard runningSince != nil else { return }
        bankedSeconds = elapsed(at: now); runningSince = nil
    }
    public mutating func resume(at now: Date) {
        guard runningSince == nil else { return }
        runningSince = now
    }
    /// Whole minutes to log: rounded to the nearest minute, and at least one if anything was timed; 0 means nothing to log.
    public func minutesToLog(at now: Date) -> Int {
        let seconds = elapsed(at: now)
        guard seconds >= 10 else { return 0 }
        return max(1, Int((seconds / 60).rounded()))
    }
}

/// All running timers by habit id, as JSON for a device-local preference. A habit has at most one timer, so pressing start
/// twice never creates a second one and finishing twice logs once (the timer is removed on the first finish).
public struct HabitTimers: Codable, Equatable, Sendable {
    public private(set) var byHabit: [String: HabitTimer] = [:]
    public init() {}

    public subscript(habit id: UUID) -> HabitTimer? { byHabit[id.uuidString] }

    /// Starts a timer unless one already exists; returns whether a new one began.
    @discardableResult public mutating func start(_ id: UUID, periodKey: String, dayKey: String, now: Date) -> Bool {
        guard byHabit[id.uuidString] == nil else { return false }
        byHabit[id.uuidString] = HabitTimer(periodKey: periodKey, dayKey: dayKey, now: now); return true
    }
    public mutating func pause(_ id: UUID, now: Date) { byHabit[id.uuidString]?.pause(at: now) }
    public mutating func resume(_ id: UUID, now: Date) { byHabit[id.uuidString]?.resume(at: now) }
    /// Removes a timer and returns it, so a failed log can put it back unchanged.
    @discardableResult public mutating func discard(_ id: UUID) -> HabitTimer? { byHabit.removeValue(forKey: id.uuidString) }
    public mutating func restore(_ id: UUID, _ timer: HabitTimer) { byHabit[id.uuidString] = timer }
    /// Drops every timer whose habit is not in `valid` (archived, frozen, deleted or no longer a duration habit).
    public mutating func prune(keeping valid: Set<UUID>) { byHabit = byHabit.filter { UUID(uuidString: $0.key).map(valid.contains) == true } }
    /// Ends the timer and returns what to log (and the timer itself, to restore on failure), removing it so a second press logs nothing.
    public mutating func finish(_ id: UUID, now: Date) -> (minutes: Int, periodKey: String, dayKey: String, timer: HabitTimer)? {
        guard let timer = byHabit.removeValue(forKey: id.uuidString) else { return nil }
        let minutes = timer.minutesToLog(at: now)
        return minutes > 0 ? (minutes, timer.periodKey, timer.dayKey, timer) : nil
    }
    public func running(_ now: Date) -> [UUID] { byHabit.compactMap { $0.value.isRunning ? UUID(uuidString: $0.key) : nil } }
}
