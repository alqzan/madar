import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Report 13 Dec 2026, row 3: a Day One entry whose text is already in the diary, but whose video stayed `missing` after a failed
/// conversion, must get its attachment on the next import of the same archive. Expected values are built from the scenario:
/// the archive is the synthetic one of `DayOneStreamedImportTests`, and the failing conversion is the fake transcoder's.
@MainActor struct DayOneResumeMissingMediaTests {
    let base = FileManager.default.temporaryDirectory.appending(path: "DayOneResume-\(UUID())")
    var files: MediaFileStore { MediaFileStore(root: base.appending(path: "MediaFiles")) }
    let now = ISO8601DateFormatter().date(from: "2026-12-13T12:00:00+03:00")!

    private func open() throws -> (ModelContext, StreamingZIPArchive, DayOnePlan) {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let zipURL = base.appending(path: "Journal.zip")
        try DayOneStreamedImportTests.writeArchive(to: zipURL)
        let archive = try StreamingZIPArchive(source: FileZIPSource(url: zipURL))
        let container = try MadarContainerFactory.makeLocal(at: base.appending(path: "Data"))
        return (ModelContext(container), archive, try DayOneParser.plan(archive))
    }
    private func control(_ context: ModelContext, at moment: Date) -> DayOneImportControl {
        .single(context, now: moment) { _ in }
    }
    private func live(_ context: ModelContext) throws -> [Media] {
        try context.fetch(FetchDescriptor<Media>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
    }
    private func liveEntries(_ context: ModelContext) throws -> [Entry] {
        try context.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
    }
    /// First import, with a keep limit of 1 MB: the 2 MB video's conversion failed and it is not kept, so its row is `missing`.
    private func importWithMissingVideo(_ context: ModelContext, _ archive: StreamingZIPArchive, _ plan: DayOnePlan) async throws {
        let settings = MediaTranscodeSettings(failureKeepMaxBytes: 1_000_000)
        _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                 media: .init(store: files, transcoder: DayOneStreamedImportTests.FakeTranscoder(), settings: settings),
                                                 control: control(context, at: now), writer: "test")
    }

    @Test func aMissingAttachmentIsCompletedWhenTheSameEntryIsImportedAgain() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        try await importWithMissingVideo(context, archive, plan)
        let clipBefore = try #require(try live(context).first { $0.sourceID == DayOneStreamedImportTests.md5Video })
        #expect(clipBefore.state == "missing")
        // Second import of the same archive, with the default policy: the text matches, the video does not.
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: DayOneStreamedImportTests.FakeTranscoder()),
                                                           control: control(context, at: now.addingTimeInterval(3600)), writer: "test")
        #expect(receipt.summary.added == 0 && receipt.summary.unchanged == 2)           // no new entries
        let clips = try live(context).filter { $0.sourceID == DayOneStreamedImportTests.md5Video }
        #expect(clips.count == 1)                                                        // completed in place, not duplicated
        let clip = try #require(clips.first)
        #expect(clip.id == clipBefore.id)
        #expect(clip.state == "ok" && clip.sha256 == DayOneStreamedImportTests.sha(DayOneStreamedImportTests.video) && clip.sizeBytes == 2_000_000)
        #expect(files.exists(sha256: clip.sha256, size: 2_000_000))
        #expect(try live(context).count == 5)                                            // the complete rows were not touched again
        #expect(try liveEntries(context).count == 2)
        #expect(receipt.summary.mediaFound["video"] == 1)
    }

    @Test func anAttachmentTheOwnerDeletedIsNotResurrectedByAnotherImport() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        try await importWithMissingVideo(context, archive, plan)
        let clip = try #require(try context.fetch(FetchDescriptor<Media>()).first { $0.sourceID == DayOneStreamedImportTests.md5Video })
        clip.deletedAt = now.addingTimeInterval(120); clip.deletionBarrierAt = clip.deletedAt; try context.save()   // the owner deleted it
        _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                 media: .init(store: files, transcoder: DayOneStreamedImportTests.FakeTranscoder()),
                                                 control: control(context, at: now.addingTimeInterval(3600)), writer: "test")
        let revivedVideo = try live(context).contains { $0.sourceID == DayOneStreamedImportTests.md5Video }
        #expect(!revivedVideo)
        #expect(!files.exists(sha256: DayOneStreamedImportTests.sha(DayOneStreamedImportTests.video)))
        #expect(try liveEntries(context).count == 2)                                     // the entry itself stays
    }

    @Test func thePreviewCountsTheMissingAttachmentOfAnEntryAlreadyHere() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        try await importWithMissingVideo(context, archive, plan)
        let preview = try DayOneImportHandler.preview(plan, context: context, store: files)
        #expect(preview.add == 0 && preview.same == 2)
        #expect(preview.mediaFound["video"] == 1)                                         // the file still to bring in
        #expect(preview.mediaFound["photo"] == nil && preview.mediaAlreadyHere == 0)
    }
}
