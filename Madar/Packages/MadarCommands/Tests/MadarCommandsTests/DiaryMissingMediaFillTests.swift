import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Owner, 10 Dec 2026: a Day One photo the export never carried can be filled from the Photos library, in its own row.
@MainActor struct DiaryMissingMediaFillTests {
    private func fixture() throws -> (ModelContainer, CommandBus, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryMissingFill-\(UUID())")
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        return (container, CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 })), root)
    }
    private let now = ISO8601DateFormatter().date(from: "2026-12-10T20:00:00+03:00")!

    private func insertMissing(_ container: ModelContainer, kind: String = "photo", state: String = "missing") throws -> UUID {
        let context = ModelContext(container), row = Media()
        row.kind = kind; row.contentType = kind; row.state = state; row.sourceID = "d41d8cd98f00b204e9800998ecf8427e"
        context.insert(row); try context.save()
        return row.id
    }
    private func stage(_ root: URL, _ bytes: Data) throws -> UUID {
        let directory = root.appending(path: "DiaryStaging"); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID(); try bytes.write(to: directory.appending(path: id.uuidString + ".blob")); return id
    }
    private func fill(_ bus: CommandBus, media: UUID, file: UUID) async throws -> CommandOutcome {
        try await bus.execute(.init(name: "diary.fillMissingMedia", payload: .object([
            "mediaID": .string(media.uuidString), "fileID": .string(file.uuidString), "contentType": .string("image/jpeg")]), issuedAt: now), now: now)
    }

    @Test func aMissingPhotoIsFilledInPlaceAndKeepsItsDayOneKey() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let media = try insertMissing(container), bytes = Data("jpeg".utf8), file = try stage(root, bytes)
        let result = try await fill(bus, media: media, file: file)
        #expect(result.status == .applied)
        let rows = try ModelContext(container).fetch(FetchDescriptor<Media>())
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.id == media); #expect(row.state == "ok"); #expect(row.contentType == "image/jpeg")
        #expect(row.content() == bytes)
        #expect(row.sourceID == "d41d8cd98f00b204e9800998ecf8427e")
    }

    @Test func aPhotoThatIsNoLongerMissingIsNotOverwritten() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let media = try insertMissing(container, state: "ok"), file = try stage(root, Data("new".utf8))
        await #expect(throws: (any Error).self) { _ = try await fill(bus, media: media, file: file) }
        let row = try #require(ModelContext(container).fetch(FetchDescriptor<Media>()).first)
        #expect(row.state == "ok"); #expect(row.content() == nil)
    }

    @Test func onlyPhotosAndOnlyAStagedFileAreAccepted() async throws {
        let (container, bus, root) = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let audio = try insertMissing(container, kind: "audio"), file = try stage(root, Data("x".utf8))
        await #expect(throws: (any Error).self) { _ = try await fill(bus, media: audio, file: file) }
        let photo = try insertMissing(container)
        await #expect(throws: (any Error).self) { _ = try await fill(bus, media: photo, file: UUID()) }
        let still = try ModelContext(container).fetch(FetchDescriptor<Media>()).filter { $0.state == "missing" }
        #expect(still.count == 2)
        #expect(DiaryEditorCommand.parse("diary.fillMissingMedia", ["mediaID": .string(photo.uuidString), "fileID": .string(file.uuidString), "contentType": .string("image/png")]) == nil)
    }
}
