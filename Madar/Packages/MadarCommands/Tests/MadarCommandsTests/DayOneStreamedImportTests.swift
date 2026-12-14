import Foundation
import Testing
import SwiftData
import CryptoKit
import Compression
import MadarCore
import MadarData
@testable import MadarCommands

/// P4 (3 Dec 2026): a Day One export read in place and imported file by file. The archive is assembled here byte by byte and
/// written to a temporary file, then read through `FileZIPSource`; the executor is a fake whose outputs are fixed by the test.
/// Every expected size, hash and count comes from that construction or from the approved policy table, never from the importer.
@MainActor struct DayOneStreamedImportTests {
    // MARK: Synthetic export

    /// 4000×3000, 3,000,000 B: the policy shrinks it (owner 10 Dec 2026: 1280×960×0.2 = 245,760 ≤ 3,000,000×0.8).
    static let bigPhoto = [UInt8](repeating: 0xA1, count: 3_000_000)
    /// 1000×800, 100,000 B: at most 1280 px and 200 kB, so it is kept as is.
    static let smallPhoto = [UInt8](repeating: 0xB2, count: 100_000)
    /// 2,000,000 B over 1 s = 16 Mbit/s against the 8 Mbit/s target: estimate 1,000,000 ≤ 1,600,000, so it is transcoded.
    static let video = [UInt8](repeating: 0xC3, count: 2_000_000)
    /// 10,000 B of audio: under the 50 MB AAC threshold, kept.
    static let audio = [UInt8](repeating: 0xD4, count: 10_000)
    static var md5Big: String { md5(Data(bigPhoto)) }
    static var md5Small: String { md5(Data(smallPhoto)) }
    static var md5Video: String { md5(Data(video)) }
    static var md5Audio: String { md5(Data(audio)) }
    nonisolated static let fakePhotoOutput = Data(repeating: 0x5A, count: 300_000)
    nonisolated static let fakeVideoOutput = Data(repeating: 0x6B, count: 400_000)

    static var journal: [String: Any] {
        ["metadata": ["version": "1.0"], "entries": [
            ["uuid": "E1", "creationDate": "2025-07-14T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "صورتان\n\n![](dayone-moment://P1)\n\n![](dayone-moment://P2)",
             "photos": [["identifier": "P1", "md5": md5Big, "type": "jpeg", "width": 4000, "height": 3000],
                        ["identifier": "P2", "md5": md5Small, "type": "jpeg", "width": 1000, "height": 800]]],
            ["uuid": "E2", "creationDate": "2025-07-15T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "مقطع وصوت",
             "videos": [["identifier": "V1", "md5": md5Video, "type": "mov", "duration": 1]],
             "audios": [["identifier": "A1", "md5": md5Audio, "format": "m4a", "duration": 1]]],
        ]]
    }
    static var journalBytes: [UInt8] { Array(try! JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys])) }

    static func le(_ value: UInt64, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) } }
    static func deflated(_ input: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: input.count + 4096)
        let n = input.withUnsafeBufferPointer { s in out.withUnsafeMutableBufferPointer { d in compression_encode_buffer(d.baseAddress!, d.count, s.baseAddress!, s.count, nil, COMPRESSION_ZLIB) } }
        return Array(out[0..<n])
    }
    /// CRC is not under test here (StreamingZIPTests checks it bit by bit); the table version keeps a 5 MB archive quick in debug.
    static func crc(_ bytes: [UInt8]) -> UInt32 { CRC32.checksum(Data(bytes)) }
    /// Stored and deflated members, written as one ZIP file.
    static func writeArchive(to url: URL) throws {
        let members: [(String, [UInt8], Bool)] = [
            ("Journal.json", journalBytes, true),
            ("photos/\(md5Big).jpeg", bigPhoto, false),
            ("photos/\(md5Small).jpeg", smallPhoto, true),
            ("videos/\(md5Video).mov", video, false),
            ("audios/\(md5Audio).m4a", audio, true),
        ]
        var out: [UInt8] = [], central: [UInt8] = []
        for (name, content, deflate) in members {
            let payload = deflate ? deflated(content) : content, raw = Array(name.utf8), method: UInt64 = deflate ? 8 : 0, sum = UInt64(crc(content))
            let at = out.count
            out += le(0x04034b50, 4) + le(20, 2) + le(0x0800, 2) + le(method, 2) + le(0, 4) + le(sum, 4)
            out += le(UInt64(payload.count), 4) + le(UInt64(content.count), 4) + le(UInt64(raw.count), 2) + le(0, 2) + raw + payload
            central += le(0x02014b50, 4) + le(0x0314, 2) + le(20, 2) + le(0x0800, 2) + le(method, 2) + le(0, 4) + le(sum, 4)
            central += le(UInt64(payload.count), 4) + le(UInt64(content.count), 4) + le(UInt64(raw.count), 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 2)
            central += le(0o100644 << 16, 4) + le(UInt64(at), 4) + raw
        }
        let cdAt = out.count
        out += central + le(0x06054b50, 4) + le(0, 2) + le(0, 2) + le(UInt64(members.count), 2) + le(UInt64(members.count), 2)
        out += le(UInt64(central.count), 4) + le(UInt64(cdAt), 4) + le(0, 2)
        try Data(out).write(to: url)
    }
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func sha(_ bytes: [UInt8]) -> String { sha(Data(bytes)) }

    // MARK: Fake executor

    final class FakeTranscoder: DayOneMediaTranscoder, @unchecked Sendable {
        private let lock = NSLock()
        private var _probes = 0, _transcodes: [String] = []
        let failVideo: Bool
        /// Called once, when the first video export starts; the export then waits until it is cancelled.
        let onFirstVideo: (@Sendable () -> Void)?
        private var videoStarted = false
        init(failVideo: Bool = true, onFirstVideo: (@Sendable () -> Void)? = nil) { self.failVideo = failVideo; self.onFirstVideo = onFirstVideo }
        var probes: Int { lock.withLock { _probes } }
        /// The kind of each transcode asked for, in order: "photo" or "video".
        var transcodes: [String] { lock.withLock { _transcodes } }
        func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts { lock.withLock { _probes += 1 }; return fallback }
        func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput {
            switch decision {
            case .transcodePhoto:
                lock.withLock { _transcodes.append("photo") }
                try DayOneStreamedImportTests.fakePhotoOutput.write(to: output)
                return .init(contentType: "image/jpeg")
            case .transcodeVideo:
                let first = lock.withLock { () -> Bool in _transcodes.append("video"); defer { videoStarted = true }; return !videoStarted }
                if first, let onFirstVideo {
                    onFirstVideo()
                    try await Task.sleep(for: .seconds(600)) // ends only by cancellation
                }
                if failVideo { throw CocoaError(.fileReadCorruptFile) }
                progress(1)
                try DayOneStreamedImportTests.fakeVideoOutput.write(to: output)
                return .init(contentType: "video/mp4", durationS: 1)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }

    // MARK: Store

    let base = FileManager.default.temporaryDirectory.appending(path: "DayOneStreamed-\(UUID())")
    var files: MediaFileStore { MediaFileStore(root: base.appending(path: "MediaFiles")) }
    func open() throws -> (ModelContext, StreamingZIPArchive, DayOnePlan) {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let zipURL = base.appending(path: "Journal.zip")
        try Self.writeArchive(to: zipURL)
        let archive = try StreamingZIPArchive(source: FileZIPSource(url: zipURL))
        let container = try MadarContainerFactory.makeLocal(at: base.appending(path: "Data"))
        return (ModelContext(container), archive, try DayOneParser.plan(archive))
    }
    let now = ISO8601DateFormatter().date(from: "2026-12-03T12:00:00+03:00")!
    func media(_ c: ModelContext) throws -> [Media] { try c.fetch(FetchDescriptor<Media>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }
    func entries(_ c: ModelContext) throws -> [Entry] { try c.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }

    /// Counts leases (one per saved batch, plus the opening and closing ones) and can fail every lease from the n-th on.
    @MainActor final class LeaseLog: Sendable { var count = 0; var failFrom: Int?; var checkpoints = 0; var interrupt: (@Sendable () -> Void)? }
    struct Crash: Error {}
    func control(_ context: ModelContext, _ log: LeaseLog, progress: @escaping @MainActor @Sendable (DayOneImportProgress) -> Void = { _ in }) -> DayOneImportControl {
        DayOneImportControl(lease: { body in
            log.count += 1
            if let from = log.failFrom, log.count >= from { throw Crash() }
            try await body(context, self.now.addingTimeInterval(Double(log.count)))
        }, checkpoint: { _ in log.checkpoints += 1 }, setInterrupt: { log.interrupt = $0 }, progress: progress)
    }

    // MARK: Tests

    @Test func theEstimateIsWorkedOutFromTheExportAlone() throws {
        let (context, _, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let estimate = try #require(try DayOneImportHandler.preview(plan, context: context, store: files).estimate)
        // By hand from the approved table:
        // big photo 1280×960×0.2 = 245,760; small photo kept 100,000; video 2,000,000×1.5M/16M = 187,500 (540p rule, owner 10 Dec 2026); audio kept 10,000.
        #expect(estimate.sourceBytes == 3_000_000 + 100_000 + 2_000_000 + 10_000)
        #expect(estimate.estimatedOutputBytes == 543_260)
        #expect(estimate.photoCount == 2 && estimate.videoCount == 1 && estimate.audioCount == 1 && estimate.documentCount == 0)
        #expect(estimate.keptOriginalCount == 2)
        // 0.1 s per photo ×2 + 1 s of video at 6× realtime + 0.01 s for the audio.
        #expect(abs(estimate.estimatedSeconds - (0.2 + 1.0 / 6 + 0.01)) < 1e-9)
        // Output + largest original + largest output + the 2 GiB reserve (5% of the output is smaller).
        #expect(estimate.requiredFreeBytes == 543_260 + 3_000_000 + 245_760 + 2_147_483_648)
    }

    @Test func photosBecomeFileBackedRowsAndBatchesSaveAsTheyGo() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let fake = FakeTranscoder(), log = LeaseLog()
        var last = DayOneImportProgress()
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: fake), control: control(context, log) { last = $0 },
                                                           writer: "test", batchItems: 2)
        // Four items in batches of two: the opening lease, two batch saves, the closing lease.
        #expect(log.count == 4)
        #expect(log.checkpoints == 4)
        #expect(fake.probes == 4 && fake.transcodes == ["photo", "video"])
        let rows = Dictionary(uniqueKeysWithValues: try media(context).compactMap { row in row.sourceID.map { ($0, row) } })
        let big = try #require(rows[Self.md5Big]), small = try #require(rows[Self.md5Small])
        let clip = try #require(rows[Self.md5Video]), voice = try #require(rows[Self.md5Audio])
        // Shrunk: the row names the fake's output exactly.
        #expect(big.storage == "file" && big.data == nil && big.state == "ok" && big.contentType == "image/jpeg")
        #expect(big.sha256 == Self.sha(Self.fakePhotoOutput) && big.sizeBytes == 300_000)
        #expect(try files.read(sha256: big.sha256) == Self.fakePhotoOutput)
        // Kept: the original bytes, hashed while streamed.
        #expect(small.storage == "file" && small.data == nil && small.sha256 == Self.sha(Self.smallPhoto) && small.sizeBytes == 100_000)
        #expect(files.exists(sha256: small.sha256, size: 100_000))
        // The video export failed; at 2 MB (≤ 1 GB) the original stays, with its own type.
        #expect(clip.state == "ok" && clip.sha256 == Self.sha(Self.video) && clip.contentType == "video/quicktime" && clip.storage == "file")
        #expect(voice.sha256 == Self.sha(Self.audio) && voice.contentType == "audio/mp4")
        // The journal JSON is archived as a file too.
        let journal = try #require(rows["dayOne.journal:" + Self.sha(Self.journalBytes)])
        #expect(journal.storage == "file" && journal.data == nil && journal.sizeBytes == Self.journalBytes.count && journal.kind == "doc")
        #expect(receipt.status == "done" && receipt.summary.added == 2 && receipt.summary.entriesWritten == true)
        #expect(receipt.summary.mediaFound == ["photo": 2, "video": 1, "audio": 1])
        #expect(last.done == 4 && last.total == 4 && last.bytesRead == 5_110_000 && last.bytesStored == 300_000 + 100_000 + 2_000_000 + 10_000)
        #expect(receipt.summary.mediaBytesStored == 2_410_000)
        let e1 = try #require(try entries(context).first { $0.sourceID == "E1" })
        #expect(e1.attachmentMediaIDs == [big.id, small.id])
        // Nothing half-written stays behind in Incoming.
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: base.appending(path: "MediaFiles/Incoming").path)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test func reimportAddsNoRowsAndNeverCallsTheExecutor() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                 media: .init(store: files, transcoder: FakeTranscoder()), control: control(context, LeaseLog()), writer: "test")
        let before = try media(context).count, entryCount = try entries(context).count
        let again = FakeTranscoder()
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: again), control: control(context, LeaseLog()), writer: "test")
        #expect(again.probes == 0 && again.transcodes.isEmpty)
        #expect(try media(context).count == before && before == 5 && (try entries(context).count) == entryCount)
        #expect(receipt.summary.added == 0 && receipt.summary.unchanged == 2)
        #expect(try DayOneImportHandler.preview(plan, context: context, store: files).estimate == nil)
        #expect(try DayOneImportHandler.preview(plan, context: context, store: files).mediaAlreadyHere == 0) // no entry left to write
    }

    @Test func undoRemovesTheRowsTheImportWrote() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: FakeTranscoder()), control: control(context, LeaseLog()), writer: "test")
        try DayOneImportHandler.undo(batch: receipt.batchID, context: context, now: now.addingTimeInterval(60), writer: "test")
        #expect(try media(context).isEmpty && (try entries(context)).isEmpty)
    }

    @Test func aFailedTranscodeAboveTheKeepLimitIsLeftInTheExportAndListed() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        // A 1 MB keep limit stands in for the approved 1 GB: the 2 MB video is too large to keep after its export fails.
        let settings = MediaTranscodeSettings(failureKeepMaxBytes: 1_000_000)
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: FakeTranscoder(), settings: settings),
                                                           control: control(context, LeaseLog()), writer: "test")
        let clip = try #require(try media(context).first { $0.sourceID == Self.md5Video })
        #expect(clip.state == "missing" && clip.sha256 == "" && clip.data == nil && clip.storage == "")
        #expect(receipt.status == "partial" && receipt.summary.leftInExport?.map(\.key) == [Self.md5Video] && receipt.summary.missing.isEmpty)
        #expect(receipt.summary.leftInExport?.first?.entry == "E2")
        #expect(!files.exists(sha256: Self.sha(Self.video)))
    }

    @Test func aRunThatDiesMidwayResumesWithoutDuplicatesOrSecondTranscodes() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let first = FakeTranscoder(), dying = LeaseLog()
        dying.failFrom = 3 // opening lease and the first batch save succeed; then the process "dies" (no lease works any more)
        await #expect(throws: (any Error).self) {
            _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                     media: .init(store: self.files, transcoder: first), control: self.control(context, dying), writer: "test", batchItems: 2)
        }
        #expect(first.transcodes == ["photo", "video"])
        // What the first run saved: its batch, still open, and the two photos.
        let open = try #require(try context.fetch(FetchDescriptor<ImportBatch>()).first)
        #expect(open.status == "running")
        #expect(Set(try media(context).compactMap(\.sourceID)) == [Self.md5Big, Self.md5Small])
        // Restart: the same file continues the same batch.
        let second = FakeTranscoder()
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: second), control: control(context, LeaseLog()), writer: "test",
                                                           resuming: open.id, batchItems: 2)
        #expect(receipt.batchID == open.id)
        #expect(second.transcodes == ["video"]) // the big photo is not shrunk a second time
        #expect(second.probes == 2)
        let rows = try media(context)
        #expect(rows.count == 5 && Set(rows.compactMap(\.sourceID)).count == 5)
        #expect(try context.fetch(FetchDescriptor<ImportBatch>()).count == 1)
        #expect(receipt.summary.mediaFound == ["photo": 2, "video": 1, "audio": 1])
        // One undo reverses both runs.
        try DayOneImportHandler.undo(batch: receipt.batchID, context: context, now: now.addingTimeInterval(600), writer: "test")
        #expect(try media(context).isEmpty && (try entries(context)).isEmpty)
    }

    @Test func aPauseUnderAVideoRestartsThatVideoInsteadOfFailingIt() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let log = LeaseLog()
        // When the first export starts, the "app" goes to the background: the import cancels that export through its interrupt.
        let fake = FakeTranscoder(failVideo: false, onFirstVideo: { Task { @MainActor in log.interrupt?() } })
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                           media: .init(store: files, transcoder: fake), control: control(context, log), writer: "test")
        #expect(fake.transcodes == ["photo", "video", "video"])
        #expect(log.checkpoints == 5) // four items, the interrupted one passes its checkpoint twice
        let clip = try #require(try media(context).first { $0.sourceID == Self.md5Video })
        #expect(clip.state == "ok" && clip.sha256 == Self.sha(Self.fakeVideoOutput) && clip.contentType == "video/mp4" && clip.durationS == 1)
        #expect(receipt.status == "done")
    }

    @Test func aPauseSavesTheFinishedItemsBeforeItWaits() async throws {
        let (context, archive, plan) = try open(); defer { try? FileManager.default.removeItem(at: base) }
        let log = LeaseLog()
        var seenAtPause: [String: String] = [:]
        var control = control(context, log)
        // The app is about to pause after the first item (the big photo): a batch of 40 is far from full, yet the photo must be
        // saved before the wait, so an app that iOS ends while paused loses nothing and shrinks nothing twice.
        control.pausePending = { $0.done == 1 }
        control.checkpoint = { progress in
            log.checkpoints += 1
            if progress.done == 1 {
                for row in try self.media(context) { if let id = row.sourceID { seenAtPause[id] = row.storage } }
            }
        }
        _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Journal.zip", fileHash: archive.fileHash,
                                                 media: .init(store: files, transcoder: FakeTranscoder()), control: control, writer: "test")
        #expect(seenAtPause == [Self.md5Big: "file"])
        // Opening lease, the save before the pause (one item), the end-of-media save (three items), the closing lease.
        #expect(log.count == 4 && log.checkpoints == 4)
    }
}
