import Foundation
import Testing
import SwiftData
import CryptoKit
import MadarCore
import MadarData
@testable import MadarCommands

/// Report-coordinator row 5: undoing a Day One import must not delete what the owner did after it. An entry edited after the import is
/// kept (and its attachments with it), and an attachment that another live row still names is never tombstoned.
/// Expected values come from the scenario; the archive is the synthetic fixture of MadarCore's tests.
@MainActor struct DayOneUndoKeepsEditsTests {
    private static let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "MadarCore/Tests/MadarCoreTests/Fixtures/dayone-synthetic.zip")
    private let base = FileManager.default.temporaryDirectory.appending(path: "DayOneUndoKeeps-\(UUID())")
    private var files: MediaFileStore { MediaFileStore(root: base.appending(path: "MediaFiles")) }
    private struct KeepEverything: DayOneMediaTranscoder {
        func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts { fallback }
        func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput {
            Issue.record("nothing in the fixture should be transcoded"); throw CocoaError(.featureUnsupported)
        }
    }
    private let now = ISO8601DateFormatter().date(from: "2026-10-16T12:00:00+03:00")!
    private func run(_ context: ModelContext) async throws -> DayOneReceipt {
        let zip = try ZIPReader(url: Self.fixtureURL)
        return try await DayOneImportHandler.commit(try DayOneParser.plan(zip), archive: zip, fileName: "Journal.zip", fileHash: "test", context: context, now: now,
                                                    writer: "test", media: .init(store: files, transcoder: KeepEverything()))
    }
    private func entries(_ c: ModelContext) throws -> [Entry] { try c.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }
    private func media(_ c: ModelContext) throws -> [Media] { try c.fetch(FetchDescriptor<Media>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }

    @Test func anEntryEditedAfterTheImportIsKeptWhenTheImportIsUndone() async throws {
        let root = base; defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data")); let context = ModelContext(container)
        let receipt = try await run(context)
        let imported = try entries(context).filter { $0.source == "dayOne" }
        #expect(imported.count == 5)
        let edited = try #require(imported.first)
        edited.text = "نص عدلته بعد الاستيراد"; edited.updatedAt = now.addingTimeInterval(60); try context.save()
        let kept = try DayOneImportHandler.undo(batch: receipt.batchID, context: context, now: now.addingTimeInterval(120), writer: "test")
        let after = try entries(context)
        #expect(kept == 1)
        #expect(after.count == 1)                                          // only the edited line remains
        #expect(after.first?.id == edited.id && after.first?.text == "نص عدلته بعد الاستيراد")
        // Reopened store: the same single line.
        let reopened = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        #expect(try entries(ModelContext(reopened)).map(\.text) == ["نص عدلته بعد الاستيراد"])
    }

    @Test func anAttachmentAnotherLiveRowStillNamesIsNeverDeletedByUndo() async throws {
        let root = base; defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data")); let context = ModelContext(container)
        let receipt = try await run(context)
        let photo = try #require(try media(context).first { $0.kind == "photo" })
        // The owner later wrote a line of their own with the imported photo attached.
        let own = Entry(); own.id = UUID(); own.dayKey = "2026-10-16"; own.eventAt = now; own.tzID = "Asia/Riyadh"; own.dayPolicy = "fajr@1"
        own.text = "صورة أخذتها بنفسي"; own.source = "native"; own.attachmentMediaIDs = [photo.id]
        own.createdAt = now.addingTimeInterval(60); own.updatedAt = now.addingTimeInterval(60); own.writerID = "test"
        context.insert(own); try context.save()
        _ = try DayOneImportHandler.undo(batch: receipt.batchID, context: context, now: now.addingTimeInterval(120), writer: "test")
        let liveMedia = try media(context)
        #expect(liveMedia.map(\.id) == [photo.id])                         // the referenced photo stays; the other imported media go
        #expect(try entries(context).map(\.id) == [own.id])
        #expect(try files.exists(sha256: photo.sha256, size: photo.sizeBytes))
    }
}
