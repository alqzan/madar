import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Owner, 13 Dec 2026: a photo or a recording can be added to any past diary day. The row lives on the CHOSEN day (its stored
/// `dayKey` is that day), keeps its real creation time, never lands on today, and undo removes only it.
@MainActor struct DiaryPastDayAdditionTests {
    private let past = "2026-12-10", today = "2026-12-13"
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func makeBus(_ root: URL) throws -> CommandBus {
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        return CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
    }
    private func makeBusAndContainer(_ root: URL) throws -> (ModelContainer, CommandBus) {
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        return (container, CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 })))
    }
    private func reopen(_ root: URL) throws -> ModelContext { ModelContext(try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))) }
    private func stage(_ root: URL, _ id: UUID, ext: String) throws {
        let directory = root.appending(path: "DiaryStaging"); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: directory.appending(path: id.uuidString + ext))
    }
    private func append(_ bus: CommandBus, id: UUID, kind: String, day: String, now: Date) async throws -> CommandOutcome {
        try await bus.execute(.init(commandID: id, name: "diary.appendMedia", payload: .object([
            "fileID": .string(id.uuidString), "kind": .string(kind), "contentType": .string(kind == "audio" ? "audio/mp4" : "image/jpeg"),
            "caption": .string(""), "day": .string("today"), "writingDayKey": .string(day)]), issuedAt: now), now: now)
    }
    private func write(_ bus: CommandBus, id: UUID, text: String, day: String, now: Date) async throws {
        let payload: [String: MadarCore.JSONValue] = ["id": .string(id.uuidString), "text": .string(text), "day": .string("today"), "writingDayKey": .string(day)]
        _ = try await bus.execute(.init(name: "diary.saveDraft", payload: .object(payload), issuedAt: now), now: now)
        _ = try await bus.execute(.init(commandID: id, name: "diary.commitDraft", payload: .object(["id": .string(id.uuidString)]), issuedAt: now), now: now)
    }

    @Test func aPastDayPhotoStaysOnThatDayAfterReopeningKeepsItsAddTimeAndIsNotOnToday() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryPast-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), now = date("2026-12-13T12:00:00+03:00")
        try await {
            let bus = try makeBus(root); try stage(root, id, ext: ".blob")
            #expect(try await append(bus, id: id, kind: "photo", day: past, now: now).status == .applied)
        }()
        let context = try reopen(root), rows = try context.fetch(FetchDescriptor<Entry>())
        let entry = try #require(rows.first)
        #expect(rows.count == 1); #expect(entry.dayKey == past); #expect(entry.createdAt == now); #expect(entry.ink == "late")
        #expect(entry.attachmentMediaIDs == [id]); #expect(entry.deletedAt == nil)
        #expect(!rows.contains { $0.dayKey == today })
        #expect(try context.fetch(FetchDescriptor<Media>()).first { $0.id == id }?.kind == "photo")
    }

    @Test func aPastDayVoiceEntryStaysOnThatDayAfterReopeningKeepsItsAddTimeAndIsNotOnToday() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryPast-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), now = date("2026-12-13T12:00:00+03:00")
        try await {
            let bus = try makeBus(root); try stage(root, id, ext: ".m4a")
            #expect(try await append(bus, id: id, kind: "audio", day: past, now: now).status == .applied)
        }()
        let context = try reopen(root), rows = try context.fetch(FetchDescriptor<Entry>())
        let entry = try #require(rows.first)
        #expect(rows.count == 1); #expect(entry.dayKey == past); #expect(entry.createdAt == now); #expect(entry.ink == "late")
        #expect(entry.mediaID == id); #expect(entry.attachmentMediaIDs.isEmpty)
        #expect(!rows.contains { $0.dayKey == today })
        #expect(try context.fetch(FetchDescriptor<Media>()).first { $0.id == id }?.kind == "audio")
    }

    @Test func undoRemovesOnlyThePastDayAdditionAndLeavesOtherLinesUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryPast-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let (container, bus) = try makeBusAndContainer(root)
        let earlier = date("2026-12-10T10:00:00+03:00"), now = date("2026-12-13T12:00:00+03:00")
        let seededPast = UUID(), seededToday = UUID(), photo = UUID(), voice = UUID()
        try await write(bus, id: seededPast, text: "سطر ذلك اليوم", day: past, now: earlier)
        try await write(bus, id: seededToday, text: "سطر اليوم", day: today, now: now)
        try stage(root, photo, ext: ".blob"); try stage(root, voice, ext: ".m4a")
        let addedPhoto = try await append(bus, id: photo, kind: "photo", day: past, now: now.addingTimeInterval(1))
        let addedVoice = try await append(bus, id: voice, kind: "audio", day: past, now: now.addingTimeInterval(2))
        let before = try ModelContext(container).fetch(FetchDescriptor<Entry>())
        #expect(before.filter { $0.dayKey == past && $0.deletedAt == nil }.count == 3)

        _ = try await bus.execute(.init(name: "system.undo", payload: .object(["undoToken": .string(try #require(addedPhoto.undoToken).uuidString)]), issuedAt: now), now: now.addingTimeInterval(3))
        let after = try reopen(root).fetch(FetchDescriptor<Entry>())
        func live(_ id: UUID) -> Bool { after.first { $0.id == id }?.deletedAt == nil }
        #expect(!live(photo)); #expect(live(voice)); #expect(live(seededPast)); #expect(live(seededToday))
        #expect(after.first { $0.id == seededPast }?.text == "سطر ذلك اليوم"); #expect(after.first { $0.id == seededToday }?.dayKey == today)
        _ = addedVoice
    }
}
