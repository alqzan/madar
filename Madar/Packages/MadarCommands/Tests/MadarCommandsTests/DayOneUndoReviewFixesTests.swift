import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Review of Day One undo and resume (13 Dec 2026): an owner's later change survives an undo, a re-import of a kept line stays the owner's,
/// and an attachment that lives only in the shared copy counts as complete. Expected values come from those rules, on the synthetic fixture.
@MainActor struct DayOneUndoReviewFixesTests {
    private static let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "MadarCore/Tests/MadarCoreTests/Fixtures/dayone-synthetic.zip")
    private let base = FileManager.default.temporaryDirectory.appending(path: "DayOneReview-\(UUID())")
    /// The target is always the fixture entry A1 (fetch order is unspecified; entry F6, a duplicate-photo line, keeps only the owner's text on re-import and is a known edge, see the handover).
    /// An hour ahead of the wall clock: model rows default `updatedAt` to the wall clock, and an import clock behind it makes a fresh row look
    /// edited. Ahead keeps the import's own writes at this moment, so the owner's later changes are the only ones after it.
    private let now = Date().addingTimeInterval(3600)
    private struct KeepEverything: DayOneMediaTranscoder {
        func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts { fallback }
        func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput {
            Issue.record("nothing in the fixture should be transcoded"); throw CocoaError(.featureUnsupported)
        }
    }

    private func zip() throws -> ZIPReader { try ZIPReader(url: Self.fixtureURL) }
    /// The fixture with one entry's Day One text changed, as a later export would carry it.
    private func changedArchive(uuid: String, text: String) throws -> ZIPReader {
        let original = try zip()
        var files: [String: Data] = [:]
        for member in original.members { files[member.path] = try original.read(member) }
        var root = try #require(try JSONSerialization.jsonObject(with: files["Journal.json"]!) as? [String: Any])
        var entries = try #require(root["entries"] as? [[String: Any]])
        for index in entries.indices where entries[index]["uuid"] as? String == uuid { entries[index]["text"] = text }
        root["entries"] = entries
        files["Journal.json"] = try JSONSerialization.data(withJSONObject: root)
        return try ZIPReader(data: DiaryExportArchive.encode(files))
    }
    private func run(_ zip: ZIPReader, _ context: ModelContext, _ store: MediaFileStore, at moment: Date) async throws -> DayOneReceipt {
        try await DayOneImportHandler.commit(try DayOneParser.plan(zip), archive: zip, fileName: "Journal.zip", fileHash: "test", context: context, now: moment,
                                             writer: "test", media: .init(store: store, transcoder: KeepEverything()))
    }
    private func entries(_ c: ModelContext) throws -> [Entry] { try c.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }
    private func media(_ c: ModelContext) throws -> [Media] { try c.fetch(FetchDescriptor<Media>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }
    private func projects(_ c: ModelContext) throws -> [Project] { try c.fetch(FetchDescriptor<Project>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }

    // Finding 1: the batch updated a line, the owner edited it afterwards, and undoing the batch must not write the earlier text back.
    @Test func anUpdatedLineTheOwnerChangedLaterKeepsTheOwnersEditWhenTheUpdateIsUndone() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        _ = try await run(try zip(), context, store, at: now)
        let target = try #require(try entries(context).first { $0.sourceID == "A1000000000000000000000000000001" })
        let uuid = try #require(target.sourceID)
        let update = try await run(try changedArchive(uuid: uuid, text: "نص تغيّر في Day One"), context, store, at: now.addingTimeInterval(60))
        #expect(update.summary.updated == 1)
        let line = try #require(try entries(context).first { $0.id == target.id })
        line.text = "تعديل المالك"; line.updatedAt = now.addingTimeInterval(120); try context.save()
        let kept = try DayOneImportHandler.undo(batch: update.batchID, context: context, now: now.addingTimeInterval(180), writer: "test")
        #expect(kept == 1)
        let owner = try entries(context).first { $0.id == target.id }
        #expect(owner?.text == "تعديل المالك")
    }

    // Finding 2: an updated line the owner deleted after the batch must not be revived by undoing the batch.
    @Test func anUpdatedLineTheOwnerDeletedIsNotRevivedByUndo() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        _ = try await run(try zip(), context, store, at: now)
        let target = try #require(try entries(context).first { $0.sourceID == "A1000000000000000000000000000001" })
        let uuid = try #require(target.sourceID)
        let update = try await run(try changedArchive(uuid: uuid, text: "نص تغيّر في Day One"), context, store, at: now.addingTimeInterval(60))
        let line = try #require(try context.fetch(FetchDescriptor<Entry>()).first { $0.id == target.id })
        line.deletedAt = now.addingTimeInterval(120); line.deletionBarrierAt = line.deletedAt; line.updatedAt = now.addingTimeInterval(120); try context.save()
        _ = try DayOneImportHandler.undo(batch: update.batchID, context: context, now: now.addingTimeInterval(180), writer: "test")
        let revived = try entries(context).contains { $0.id == target.id }
        #expect(!revived)
    }

    // Finding 3: a line kept through an undo is the owner's, so a later import whose Day One text changed keeps both versions.
    @Test func aLineKeptThroughUndoStaysTheOwnersOnReimport() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        let first = try await run(try zip(), context, store, at: now)
        let target = try #require(try entries(context).first { $0.sourceID == "A1000000000000000000000000000001" })
        let uuid = try #require(target.sourceID)
        target.text = "تعديل المالك"; target.updatedAt = now.addingTimeInterval(60); try context.save()
        #expect(try DayOneImportHandler.undo(batch: first.batchID, context: context, now: now.addingTimeInterval(120), writer: "test") == 1)
        _ = try await run(try changedArchive(uuid: uuid, text: "نص تغيّر في Day One"), context, store, at: now.addingTimeInterval(180))
        let live = try entries(context)
        let owner = live.first { $0.id == target.id }
        #expect(owner?.text == "تعديل المالك")
        let branch = live.contains { $0.text == "نص تغيّر في Day One" }
        #expect(branch)
    }

    // Finding 4: a project named by a kept line is kept too, so the line does not point at a deleted project.
    @Test func aProjectNamedByAKeptLineSurvivesUndo() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        let first = try await run(try zip(), context, store, at: now)
        let target = try #require(try entries(context).first { $0.source == "dayOne" && $0.projectID != nil })
        let project = try #require(target.projectID)
        target.text = "تعديل المالك"; target.updatedAt = now.addingTimeInterval(60); try context.save()
        _ = try DayOneImportHandler.undo(batch: first.batchID, context: context, now: now.addingTimeInterval(120), writer: "test")
        let stillLive = try entries(context).contains { $0.id == target.id }
        #expect(stillLive)
        let projectLive = try projects(context).contains { $0.id == project }
        #expect(projectLive)
    }

    // Finding 5: the attachment exists only in the shared copy (the local file was evicted). It is complete, so a re-import reads nothing again.
    @Test func anAttachmentThatIsOnlyInTheSharedCopyIsCompleteOnReimport() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let shared = base.appending(path: "iCloud")
        store.cloud = MediaCloudTier(root: shared)
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        let plan = try DayOneParser.plan(try zip())
        _ = try await run(try zip(), context, store, at: now)
        store.waitForCloudUploads()
        for row in try media(context) where row.storage == Media.fileStorage { store.remove(sha256: row.sha256) }
        let stillLocal = try media(context).filter { $0.storage == Media.fileStorage && store.exists(sha256: $0.sha256) }
        #expect(stillLocal.isEmpty)
        let preview = try DayOneImportHandler.preview(plan, context: context, store: store)
        #expect(preview.mediaFound.isEmpty)
        #expect(preview.estimate == nil)
    }

    // Low: an attachment the owner filled after the import is kept, and so is the line that names it.
    @Test func aFilledAttachmentKeepsTheLinesNamingItWhenTheImportIsUndone() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appending(path: "MediaFiles"))
        let context = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        let settings = MediaTranscodeSettings(failureKeepMaxBytes: 1_000_000)
        let receipt = try await DayOneImportHandler.commit(try DayOneParser.plan(try zip()), archive: try zip(), fileName: "Journal.zip", fileHash: "test",
                                                           context: context, now: now, writer: "test", media: .init(store: store, transcoder: KeepEverything(), settings: settings))
        let video = try #require(try media(context).first { $0.kind == "video" })
        #expect(video.state == "missing")
        video.updatedAt = now.addingTimeInterval(60); try context.save()
        _ = try DayOneImportHandler.undo(batch: receipt.batchID, context: context, now: now.addingTimeInterval(120), writer: "test")
        let videoLive = try media(context).contains { $0.id == video.id }
        let namedByLine = try entries(context).contains { $0.attachmentMediaIDs.contains(video.id) }
        #expect(videoLive)
        #expect(namedByLine)
    }
}
