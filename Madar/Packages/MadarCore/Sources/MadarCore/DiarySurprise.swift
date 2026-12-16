import Foundation

/// «فاجئني» in the diary archive (Request B item 19): one saved day chosen for the user to reread. Pure; the app supplies the days that
/// have saved content and may be read now, so a hidden diary offers nothing. A day shown in the recent few is not offered again.
public enum DiarySurprise {
    public static let rememberLast = 10
    /// `roll` is a number in 0..<1 (the app passes a random one; tests pass fixed ones).
    public static func pick(days: [GregorianDay], recent: [GregorianDay], today: GregorianDay, roll: Double) -> GregorianDay? {
        let past = Array(Set(days.filter { $0 < today })).sorted()
        guard !past.isEmpty else { return nil }
        let seen = Set(recent.prefix(rememberLast))
        let fresh = past.filter { !seen.contains($0) }
        let pool = fresh.isEmpty ? past : fresh
        let index = min(pool.count - 1, max(0, Int(roll * Double(pool.count))))
        return pool[index]
    }
    /// The recent list after showing `day`: newest first, no repeats, at most `rememberLast`.
    public static func remembering(_ day: GregorianDay, in recent: [GregorianDay]) -> [GregorianDay] {
        Array(([day] + recent.filter { $0 != day }).prefix(rememberLast))
    }
}
