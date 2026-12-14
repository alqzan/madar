import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Review plan 02 §٣: every editor sends the text the page shows; the stored Day One Markdown keeps its media
/// references, heading, link and order, before and after the line freezes. Synthetic data only.
@MainActor struct DiaryDayOneEditTests {
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private static let source = "# رحلة الساحل\n\nبدأنا الصباح على البحر.\n\n![](dayone-moment://P1)\n\nثم مشينا طويلًا #سفر، والتفاصيل في [المدونة](https://example.com/a).\n\n![](dayone-moment://P2)\n\nعدنا مساءً."

    private func setUp(_ written: Date) async throws -> (ModelContainer, CommandBus, UUID, [UUID], URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryDayOneEdit-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        #expect(try await bus.execute(.init(commandID: UUID(), name: "diary.appendLine", payload: .object(["text": .string("سطر"), "day": .string("today")]), issuedAt: written), now: written).status == .applied)
        let context = ModelContext(container)
        let entry = try #require(try context.fetch(FetchDescriptor<Entry>()).first)
        let media = [UUID(), UUID()]
        entry.text = Self.source; entry.textFormat = "markdown"; entry.source = "dayOne"; entry.attachmentMediaIDs = media
        try context.save()
        return (container, bus, entry.id, media, root)
    }

    private func edit(_ bus: CommandBus, _ id: UUID, _ text: String, at now: Date, revision: UUID = UUID()) async throws -> CommandStatus {
        try await bus.execute(.init(commandID: UUID(), name: "diary.editEntry", payload: .object(["entryID": .string(id.uuidString), "revisionID": .string(revision.uuidString), "text": .string(text)]), issuedAt: now), now: now).status
    }

    @Test func aWordCorrectedBeforeTheFreezeKeepsTheDayOneStructure() async throws {
        let written = date("2026-10-15T22:00:00+03:00")
        let (container, bus, id, media, root) = try await setUp(written); defer { try? FileManager.default.removeItem(at: root) }
        let shown = DayOneMarkdown.displayed(Self.source)
        let edited = shown.replacingOccurrences(of: "طويلًا", with: "كثيرًا")
        #expect(try await edit(bus, id, edited, at: written.addingTimeInterval(600)) == .applied)
        let row = try #require(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first { $0.id == id })
        #expect(row.text == Self.source.replacingOccurrences(of: "طويلًا", with: "كثيرًا"))
        #expect(row.textFormat == "markdown")
        #expect(DayOneMarkdown.inlineIdentifiers(row.text) == ["P1", "P2"])
        #expect(row.attachmentMediaIDs == media)
        #expect(DayOneMarkdown.displayed(row.text) == edited)
        // Saving the shown text again changes nothing.
        #expect(try await edit(bus, id, edited, at: written.addingTimeInterval(700)) != .rejected)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first { $0.id == id }?.text == row.text)
    }

    @Test func aWordCorrectedAfterTheFreezeKeepsTheDayOneStructureAndRetries() async throws {
        let written = date("2026-10-15T22:00:00+03:00")
        let (container, bus, id, media, root) = try await setUp(written); defer { try? FileManager.default.removeItem(at: root) }
        let edited = DayOneMarkdown.displayed(Self.source).replacingOccurrences(of: "الساحل", with: "الشاطئ")
        let late = date("2026-10-22T12:00:00+03:00"), revision = UUID()
        #expect(try await edit(bus, id, edited, at: late, revision: revision) == .applied)
        let rows = try ModelContext(container).fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let head = try #require(rows.first { $0.source == "revision" })
        #expect(head.text == Self.source.replacingOccurrences(of: "# رحلة الساحل", with: "# رحلة الشاطئ"))
        #expect(head.textFormat == "markdown")
        #expect(DayOneMarkdown.inlineIdentifiers(head.text) == ["P1", "P2"])
        #expect(head.attachmentMediaIDs == media)
        #expect(rows.first { $0.id == id }?.text == Self.source)
        // The same revision sent again is a retry, not a conflict.
        #expect(try DiaryMutationHandler.edit(entry: id, revision: revision, text: edited, context: ModelContext(container), now: late, writer: "test") == nil)
    }

    /// Same path: a plain line given bold in the editor is stored as Markdown, so the page does not show raw asterisks.
    @Test func aPlainLineGivenBoldIsStoredAsMarkdown() async throws {
        let written = date("2026-10-15T22:00:00+03:00")
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryDayOneEdit-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        #expect(try await bus.execute(.init(commandID: UUID(), name: "diary.appendLine", payload: .object(["text": .string("كان يومًا طويلًا"), "day": .string("today")]), issuedAt: written), now: written).status == .applied)
        let id = try #require(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first).id
        #expect(try await edit(bus, id, "كان يومًا **طويلًا**", at: written.addingTimeInterval(600)) == .applied)
        let row = try #require(try ModelContext(container).fetch(FetchDescriptor<Entry>()).first { $0.id == id })
        #expect(row.text == "كان يومًا **طويلًا**")
        #expect(row.textFormat == "markdown")
    }
}
