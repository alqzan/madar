import Foundation
import SwiftData
import MadarCore
import MadarData

/// Owner, 10 Dec 2026: «احذف موضوع النيه تماما من كل المذكرات بكل مكان». The diary intention (النيّة) is gone from every
/// surface, and its stored rows are deleted for good: each live `Niyya` row becomes a tombstone with its text and outcome
/// cleared. The model stays in the schema (CloudKit Production); nothing writes intentions any more.
/// Runs once per device store: the `DeviceSetting` marker makes a second pass a no-op.
public enum DiaryIntentionWipe {
    public static let markerKey = "sys.niyyaWipe.2026-12-10"

    /// Tombstones every live `Niyya` row and clears the words of every row (tombstones included). Returns how many rows changed;
    /// 0 once the marker is set.
    @discardableResult
    public static func run(context: ModelContext, now: Date, writer: String) throws -> Int {
        let markers = try context.fetch(FetchDescriptor<DeviceSetting>())
        guard !markers.contains(where: { $0.key == markerKey && $0.deletedAt == nil }) else { return 0 }
        var changed = 0
        for row in try context.fetch(FetchDescriptor<Niyya>()) {
            // A live row is tombstoned now. A tombstone that still holds words (an older «احذف» kept them for undo) loses them too.
            let live = row.deletedAt == nil
            let hasWords = !row.text.isEmpty || row.result != nil || row.weeklyReview != nil || row.monthlyReview != nil
            guard live || hasWords else { continue }
            if live {
                row.deletedAt = now
                row.deletionBarrierAt = now
            }
            row.text = ""
            row.result = nil
            row.weeklyReview = nil
            row.monthlyReview = nil
            row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt)
            row.writerID = writer
            changed += 1
        }
        let marker = DeviceSetting()
        marker.key = markerKey
        marker.valueJSON = Data("true".utf8)
        marker.createdAt = now
        marker.updatedAt = now
        marker.writerID = writer
        context.insert(marker)
        return changed
    }
}
