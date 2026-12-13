import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Report 13 Dec 2026, row 2: a sent line is undone, then approved again. The approval must create exactly one live line with the text
/// (or the edited text, or the margin target) kept, and it must survive reopening the store. Expected values come from the scenario.
///
/// The composer approves under a fresh command identity after an undo, because the command bus replays the stored receipt of a command id
/// it has already applied. The handler itself must never report a line as saved when the id names a deleted line or note.
@MainActor struct DiaryResendAfterUndoTests {
    private func fixture() throws -> (ModelContainer, CommandBus, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryResend-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        return (container, CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 })), root)
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func saveDraft(_ bus: CommandBus, id: UUID, text: String, target: String? = nil, now: Date) async throws {
        var payload: [String: MadarCore.JSONValue] = ["id": .string(id.uuidString), "text": .string(text), "day": .string("today"), "writingDayKey": .string("2026-10-15")]
        if let target { payload["targetDayKey"] = .string(target) }
        _ = try await bus.execute(.init(name: "diary.saveDraft", payload: .object(payload), issuedAt: now), now: now)
    }
    /// Approves the draft `draft` under the command identity `command`, as the composer does for one attempt.
    private func approve(_ bus: CommandBus, draft: UUID, command: UUID, now: Date) async throws -> CommandStatus {
        try await bus.execute(.init(commandID: command, name: "diary.commitDraft", payload: .object(["id": .string(draft.uuidString)]), issuedAt: now), now: now).status
    }
    private func undo(_ bus: CommandBus, token: UUID, now: Date) async throws {
        _ = try await bus.execute(.init(name: "system.undo", payload: .object(["undoToken": .string(token.uuidString)]), issuedAt: now), now: now)
    }
    private func liveEntries(_ container: ModelContainer) throws -> [Entry] {
        try ModelContext(container).fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
    }
    private func liveMargins(_ container: ModelContainer) throws -> [MarginNote] {
        try ModelContext(container).fetch(FetchDescriptor<MarginNote>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
    }

    @Test func approvingAgainWithAFreshAttemptIdSavesOneLiveOriginalLineAfterReopening() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        try await saveDraft(bus, id: id, text: "نص لا يضيع", now: t0)
        #expect(try await approve(bus, draft: id, command: id, now: t0) == .applied)
        try await undo(bus, token: id, now: t0.addingTimeInterval(2))
        try await saveDraft(bus, id: id, text: "نص لا يضيع", now: t0.addingTimeInterval(5))
        let attempt = UUID()                                   // the composer's new identity for this approval only
        #expect(try await approve(bus, draft: id, command: attempt, now: t0.addingTimeInterval(5)) == .applied)
        #expect(try liveEntries(container).count == 1)
        let reopened = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let lines = try liveEntries(reopened)
        #expect(lines.count == 1)
        #expect(lines.first?.text == "نص لا يضيع")
    }

    @Test func approvingAgainWithAFreshAttemptIdKeepsTheEditedText() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        try await saveDraft(bus, id: id, text: "نص لا يضيع", now: t0)
        try await approve(bus, draft: id, command: id, now: t0)
        try await undo(bus, token: id, now: t0.addingTimeInterval(2))
        try await saveDraft(bus, id: id, text: "نص معدل", now: t0.addingTimeInterval(3))
        #expect(try await approve(bus, draft: id, command: UUID(), now: t0.addingTimeInterval(5)) == .applied)
        let lines = try liveEntries(container)
        #expect(lines.count == 1)
        #expect(lines.first?.text == "نص معدل")
    }

    @Test func approvingAgainWithAFreshAttemptIdKeepsTheMarginTarget() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        try await saveDraft(bus, id: id, text: "هامش لا يضيع", target: "2026-10-10", now: t0)
        try await approve(bus, draft: id, command: id, now: t0)
        try await undo(bus, token: id, now: t0.addingTimeInterval(2))
        try await saveDraft(bus, id: id, text: "هامش لا يضيع", target: "2026-10-10", now: t0.addingTimeInterval(5))
        #expect(try await approve(bus, draft: id, command: UUID(), now: t0.addingTimeInterval(5)) == .applied)
        let notes = try liveMargins(container)
        #expect(notes.count == 1)
        #expect(notes.first?.text == "هامش لا يضيع")
        #expect(notes.first?.targetDayKey == "2026-10-10")
        #expect(try liveEntries(container).isEmpty)
    }

    // Handler level, no bus: an id that names a deleted line is refused, so the caller keeps its text instead of reporting it saved.
    @Test func theHandlerRefusesAnIdThatNamesADeletedLine() throws {
        let (container, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let context = ModelContext(container), id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        _ = try DiaryMutationHandler.stage(text: "نص أول", day: "today", targetDay: nil, id: id, context: context, now: t0, writer: "test", storedDay: try GregorianDay("2026-10-15"))
        try context.save()
        let row = try #require(try context.fetch(FetchDescriptor<Entry>()).first { $0.id == id })
        row.deletedAt = t0.addingTimeInterval(2); row.deletionBarrierAt = t0.addingTimeInterval(2); try context.save()
        #expect(throws: DataError.self) {
            _ = try DiaryMutationHandler.stage(text: "نص أول", day: "today", targetDay: nil, id: id, context: context, now: t0.addingTimeInterval(5), writer: "test", storedDay: try GregorianDay("2026-10-15"))
        }
        #expect(try liveEntries(container).isEmpty)
    }

    @Test func theHandlerRefusesAnIdThatNamesADeletedMargin() throws {
        let (container, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let context = ModelContext(container), id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        _ = try DiaryMutationHandler.stage(text: "هامش", day: "today", targetDay: "2026-10-10", id: id, context: context, now: t0, writer: "test")
        try context.save()
        let note = try #require(try context.fetch(FetchDescriptor<MarginNote>()).first { $0.id == id })
        note.deletedAt = t0.addingTimeInterval(2); note.deletionBarrierAt = t0.addingTimeInterval(2); try context.save()
        #expect(throws: DataError.self) {
            _ = try DiaryMutationHandler.stage(text: "هامش", day: "today", targetDay: "2026-10-10", id: id, context: context, now: t0.addingTimeInterval(5), writer: "test")
        }
        #expect(try liveMargins(container).isEmpty)
    }

    @Test func theHandlerStillTreatsALiveIdAsARetry() throws {
        let (container, _, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let context = ModelContext(container), id = UUID(), t0 = date("2026-10-15T12:00:00+03:00")
        _ = try DiaryMutationHandler.stage(text: "نص أول", day: "today", targetDay: nil, id: id, context: context, now: t0, writer: "test", storedDay: try GregorianDay("2026-10-15"))
        try context.save()
        #expect(try DiaryMutationHandler.stage(text: "نص أول", day: "today", targetDay: nil, id: id, context: context, now: t0, writer: "test", storedDay: try GregorianDay("2026-10-15")) == nil)
        #expect(try liveEntries(container).count == 1)
    }
}
