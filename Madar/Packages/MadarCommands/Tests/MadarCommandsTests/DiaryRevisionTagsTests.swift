import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Report 13 Dec 2026 (coordinator row 4): a line's tags must survive an edit made after its freeze, which writes a new revision row.
@MainActor struct DiaryRevisionTagsTests {
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    @Test func tagsSurviveAnEditOfAnOldEntryAfterItFreezes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryRevisionTags-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        let written = date("2026-10-15T22:00:00+03:00")
        #expect(try await bus.execute(.init(commandID: UUID(), name: "diary.appendLine", payload: .object(["text": .string("كتبت مساءً"), "day": .string("today")]), issuedAt: written), now: written).status == .applied)
        let context = ModelContext(container)
        let entry = try #require(try context.fetch(FetchDescriptor<Entry>()).first)
        entry.tags = ["سفر", "عمل"]; try context.save()
        // A week later the line is frozen: the edit writes a new revision row.
        let late = date("2026-10-22T12:00:00+03:00")
        #expect(try await bus.execute(.init(commandID: UUID(), name: "diary.editEntry", payload: .object(["entryID": .string(entry.id.uuidString), "revisionID": .string(UUID().uuidString), "text": .string("كتبت مساءً، بعد العشاء")]), issuedAt: late), now: late).status == .applied)
        let rows = try ModelContext(container).fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let head = try #require(rows.first { $0.source == "revision" })
        #expect(head.text == "كتبت مساءً، بعد العشاء")
        #expect(Set(head.tags ?? []) == ["سفر", "عمل"])
    }
}
