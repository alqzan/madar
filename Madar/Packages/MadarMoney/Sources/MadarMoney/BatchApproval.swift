import Foundation

/// Review 02 ٧: «اعتمد المحدد» never turns into «اعتمد الواضح». The rows ready for a one-tap approval are listed in full; the
/// owner's ticks are intersected with that full list (never with a shortened prefix); only then is the command's limit applied,
/// and whatever stays out is counted so the button can say so before anything runs.
public enum BatchApproval {
    public enum Mode: Equatable, Sendable {
        /// No tick: every ready row («اعتمد الواضح»).
        case all
        /// The owner ticked rows. An empty set stays «المحدد» with nothing in it; it never widens to every row.
        case picked(Set<UUID>)
    }
    public struct Plan: Equatable, Sendable {
        /// What this press sends, in the list's order, at most `limit` rows.
        public let send: [UUID]
        /// How many rows the mode covers before the limit.
        public let covered: Int
        /// Covered rows that wait for the next press.
        public var leftOver: Int { covered - send.count }
    }

    public static func plan(ready: [UUID], mode: Mode, limit: Int) -> Plan {
        let covered: [UUID]
        switch mode {
        case .all: covered = ready
        case .picked(let ticked): covered = ready.filter(ticked.contains)
        }
        return .init(send: Array(covered.prefix(max(0, limit))), covered: covered.count)
    }

    /// After the list is read again (a new message, a failed or undone command): ticks on rows that are no longer ready fall away,
    /// and the mode stays «المحدد» even when none is left.
    public static func refreshed(_ mode: Mode, ready: [UUID]) -> Mode {
        guard case .picked(let ticked) = mode else { return .all }
        return .picked(ticked.intersection(ready))
    }

    /// A tick or an untick. Unticking the last row is the owner's own way back to «اعتمد الواضح».
    public static func toggled(_ mode: Mode, _ id: UUID) -> Mode {
        var ticked: Set<UUID> = if case .picked(let current) = mode { current } else { [] }
        if ticked.remove(id) == nil { ticked.insert(id) }
        return ticked.isEmpty ? .all : .picked(ticked)
    }
}
