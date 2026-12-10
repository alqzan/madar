import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Owner, 10 Dec 2026: stored diary intentions are deleted for good, once per store. Expected values come from that decision.
@MainActor struct DiaryIntentionWipeTests {
    private let earlier = ISO8601DateFormatter().date(from: "2026-11-01T09:00:00+03:00")!
    private let now = ISO8601DateFormatter().date(from: "2026-12-10T09:00:00+03:00")!

    /// Synthetic in-memory store: two live intentions (one with an outcome and a weekly review), one older tombstone that still
    /// holds its words, and one diary line that must never change.
    private func seed(_ context: ModelContext) -> (live: [Niyya], old: Niyya, entry: Entry) {
        let first = Niyya(); first.dayKey = "2026-11-20"; first.text = "أن أكتب كل يوم"; first.result = "done"
        first.weeklyReview = "تعلمت أن أبدأ بخطوة أصغر"; first.createdAt = earlier; first.updatedAt = earlier
        let second = Niyya(); second.dayKey = "2026-11-21"; second.text = "أن أمشي"; second.createdAt = earlier; second.updatedAt = earlier
        let old = Niyya(); old.dayKey = "2026-11-22"; old.text = "نيّة قديمة"; old.deletedAt = earlier; old.deletionBarrierAt = earlier
        old.createdAt = earlier; old.updatedAt = earlier
        let entry = Entry(); entry.dayKey = "2026-11-20"; entry.text = "سطر عادي يبقى"; entry.createdAt = earlier; entry.updatedAt = earlier
        [first, second, old].forEach { context.insert($0) }
        context.insert(entry)
        try? context.save()
        return ([first, second], old, entry)
    }

    @Test func liveIntentionsAreTombstonedAndTheirWordsCleared() throws {
        let context = ModelContext(try MadarContainerFactory.makeInMemory())
        let seeded = seed(context)
        let changed = try DiaryIntentionWipe.run(context: context, now: now, writer: "wipe-test")
        #expect(changed == 3)   // two live rows plus the tombstone that still held words
        for row in seeded.live {
            #expect(row.deletedAt == now)
            #expect(row.deletionBarrierAt == now)
            #expect(row.text == "")
            #expect(row.result == nil)
            #expect(row.weeklyReview == nil)
            #expect(row.monthlyReview == nil)
            #expect(row.updatedAt == now)
            #expect(row.writerID == "wipe-test")
        }
    }

    @Test func aTombstoneKeepsItsTombstoneButLosesItsWords() throws {
        let context = ModelContext(try MadarContainerFactory.makeInMemory())
        let seeded = seed(context)
        _ = try DiaryIntentionWipe.run(context: context, now: now, writer: "wipe-test")
        #expect(seeded.old.deletedAt == earlier)
        #expect(seeded.old.text == "")
        #expect(seeded.old.updatedAt == now)
    }

    @Test func aSecondPassChangesNothing() throws {
        let context = ModelContext(try MadarContainerFactory.makeInMemory())
        _ = seed(context)
        _ = try DiaryIntentionWipe.run(context: context, now: now, writer: "wipe-test")
        let snapshot = try context.fetch(FetchDescriptor<Niyya>()).map { "\($0.id)|\(String(describing: $0.deletedAt))|\($0.text)|\($0.updatedAt)" }.sorted()
        let again = try DiaryIntentionWipe.run(context: context, now: now.addingTimeInterval(60), writer: "second")
        #expect(again == 0)
        let after = try context.fetch(FetchDescriptor<Niyya>()).map { "\($0.id)|\(String(describing: $0.deletedAt))|\($0.text)|\($0.updatedAt)" }.sorted()
        #expect(after == snapshot)
        let markers = try context.fetch(FetchDescriptor<DeviceSetting>()).filter { $0.key == DiaryIntentionWipe.markerKey }
        #expect(markers.count == 1)
    }

    @Test func otherModelsAreUntouched() throws {
        let context = ModelContext(try MadarContainerFactory.makeInMemory())
        let seeded = seed(context)
        _ = try DiaryIntentionWipe.run(context: context, now: now, writer: "wipe-test")
        #expect(seeded.entry.text == "سطر عادي يبقى")
        #expect(seeded.entry.updatedAt == earlier)
        #expect(seeded.entry.deletedAt == nil)
    }
}
