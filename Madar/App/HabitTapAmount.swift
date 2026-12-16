import Foundation
import MadarCore

/// The amount one quick tap adds to a habit: the owner's saved choice («سجّل واجعله الافتراضي», Request B item 14), else 1 (15 minutes
/// for a duration habit). One place so the list, the habit page, the lobby, its blocks and Siri's quick log all add the same amount.
/// The key carries the measure and unit, so a saved «٣٠ صفحة» is never read as 30 minutes after the habit changes.
enum HabitTapAmount {
    static func key(id: UUID, rule: HabitRule?) -> String {
        "habit.tapAmount.\(id.uuidString).\(String(describing: rule?.measure)).\(rule?.unit ?? "")"
    }
    static func amount(id: UUID, rule: HabitRule?) -> Int {
        let saved = UserDefaults.standard.integer(forKey: key(id: id, rule: rule))
        if (1...100_000).contains(saved) { return saved }
        return rule?.measure == .duration ? 15 : 1
    }
    static func save(_ amount: Int, id: UUID, rule: HabitRule?) { UserDefaults.standard.set(amount, forKey: key(id: id, rule: rule)) }
}
