import Foundation
import Testing
import SwiftData
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import MadarCore
import MadarData
@testable import MadarCommands

/// Owner's first priority (13 Dec 2026): each attachment that did not arrive has one reason, an incomplete export can be completed from
/// a fuller one in place, and what opens is counted. Every archive here is built byte by byte by the test: real JPEG and WAV bytes,
/// md5 names computed from those bytes, one member with a wrong CRC, one empty member, one photo the JSON gives no md5. Expected
/// reasons and counts follow from that construction and the spec (review item 0), never from the code's output.
@MainActor struct DayOneAttachmentGapsTests {
    // MARK: Synthetic media

    static func jpeg(_ shade: UInt8) -> Data {
        let width = 48, height = 32
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels[i] = shade; pixels[i + 1] = UInt8(truncatingIfNeeded: i / 4); pixels[i + 2] = 255 &- shade; pixels[i + 3] = 255 }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return out as Data
    }
    /// One second of 8 kHz, 16-bit mono PCM silence in a WAV container.
    static var wav: Data {
        let rate = 8000, samples = rate, bytes = samples * 2
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        var out = Array("RIFF".utf8) + le(36 + bytes, 4) + Array("WAVE".utf8)
        out += Array("fmt ".utf8) + le(16, 4) + le(1, 2) + le(1, 2) + le(rate, 4) + le(rate * 2, 4) + le(2, 2) + le(16, 2)
        out += Array("data".utf8) + le(bytes, 4) + [UInt8](repeating: 0, count: bytes)
        return Data(out)
    }
    static func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static let photo1 = jpeg(10), photo2 = jpeg(80), photo3 = jpeg(150), photo4 = jpeg(200), photo6 = jpeg(240)
    static let audio = wav
    /// Not a movie: the bytes of a QuickTime file that was cut off before its header.
    static let brokenVideo = Data(repeating: 0x00, count: 4096)
    static let empty = Data()
    static var md5P1: String { md5(photo1) }; static var md5P2: String { md5(photo2) }; static var md5P3: String { md5(photo3) }
    static var md5P4: String { md5(photo4) }; static var md5P6: String { md5(photo6) }; static var md5A1: String { md5(audio) }
    static var md5P7: String { md5P2.replacingOccurrences(of: "a", with: "b").replacingOccurrences(of: "0", with: "1") }
    static var md5V1: String { md5(brokenVideo) }; static var md5P5: String { md5(empty) }

    /// E1: text with two inline photos, P1 (in the export) and P2 (not in the incomplete export), and P8 (not in it either).
    /// E2: P3 (damaged member in the incomplete export) and P4 (the JSON gives no md5). E3: a WAV recording and a broken video.
    /// E4: an empty photo member. E6: a photo not in the incomplete export, on an entry the owner will delete.
    static func journal(p4md5: Bool = false) -> [String: Any] {
        var p4: [String: Any] = ["identifier": "P4", "type": "jpeg"]
        if p4md5 { p4["md5"] = md5P4 }
        return ["metadata": ["version": "1.0"], "entries": [
            ["uuid": "E1", "creationDate": "2025-03-01T09:00:00Z", "timeZone": "Asia/Riyadh",
             "text": "صباح\n\n![](dayone-moment://P1)\n\nثم\n\n![](dayone-moment://P2)\n\n![](dayone-moment://P8)",
             "photos": [["identifier": "P1", "md5": md5P1, "type": "jpeg"], ["identifier": "P2", "md5": md5P2, "type": "jpeg"],
                        ["identifier": "P8", "md5": md5P6, "type": "jpeg"]]],
            ["uuid": "E2", "creationDate": "2025-03-02T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "صورتان",
             "photos": [["identifier": "P3", "md5": md5P3, "type": "jpeg"], p4]],
            ["uuid": "E3", "creationDate": "2025-03-03T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "صوت ومقطع",
             "audios": [["identifier": "A1", "md5": md5A1, "format": "wav", "duration": 1]],
             "videos": [["identifier": "V1", "md5": md5V1, "type": "mov", "duration": 1]]],
            ["uuid": "E4", "creationDate": "2025-03-04T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "",
             "photos": [["identifier": "P5", "md5": md5P5, "type": "jpeg"]]],
            ["uuid": "E6", "creationDate": "2025-03-06T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "سأحذف هذا",
             "photos": [["identifier": "P7", "md5": md5P7, "type": "jpeg"]]],
        ]]
    }
    struct Member { let name: String; let bytes: Data; var badCRC = false }
    /// The incomplete export: P2, P8 and P7 absent, P3 damaged (wrong CRC), P4's file present under its md5 but unnamed in the JSON.
    static var incomplete: [Member] {
        [.init(name: "Journal.json", bytes: try! JSONSerialization.data(withJSONObject: journal(), options: [.sortedKeys])),
         .init(name: "photos/\(md5P1).jpeg", bytes: photo1),
         .init(name: "photos/\(md5P3).jpeg", bytes: photo3, badCRC: true),
         .init(name: "photos/\(md5P4).jpeg", bytes: photo4),
         .init(name: "photos/\(md5P5).jpeg", bytes: empty),
         .init(name: "audios/\(md5A1).wav", bytes: audio),
         .init(name: "videos/\(md5V1).mov", bytes: brokenVideo)]
    }
    /// The fuller export: every file present and sound, and the JSON now names P4 by its md5.
    static func complete(p4md5: Bool = true) -> [Member] {
        let key7 = (journal()["entries"] as! [[String: Any]])[4]["photos"] as! [[String: Any]]
        return [.init(name: "Journal.json", bytes: try! JSONSerialization.data(withJSONObject: journal(p4md5: p4md5), options: [.sortedKeys])),
                .init(name: "photos/\(md5P1).jpeg", bytes: photo1),
                .init(name: "photos/\(md5P2).jpeg", bytes: photo2),
                .init(name: "photos/\(md5P3).jpeg", bytes: photo3),
                .init(name: "photos/\(md5P4).jpeg", bytes: photo4),
                .init(name: "photos/\(md5P5).jpeg", bytes: empty),
                .init(name: "photos/\(md5P6).jpeg", bytes: photo6),
                .init(name: "photos/\(key7[0]["md5"] as! String).jpeg", bytes: photo6),
                .init(name: "audios/\(md5A1).wav", bytes: audio),
                .init(name: "videos/\(md5V1).mov", bytes: brokenVideo)]
    }
    static func completeSharingP4() throws -> [Member] {
        var members = complete()
        var contents = try JSONSerialization.jsonObject(with: members[0].bytes) as! [String: Any]
        var entries = contents["entries"] as! [[String: Any]]
        entries.append(["uuid": "E5", "creationDate": "2025-03-05T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "الصورة نفسها",
                        "photos": [["identifier": "P4", "md5": md5P4, "type": "jpeg"]]])
        contents["entries"] = entries
        members[0] = .init(name: members[0].name, bytes: try JSONSerialization.data(withJSONObject: contents, options: [.sortedKeys]))
        return members
    }
    static func write(_ members: [Member], to url: URL) throws {
        typealias Z = DayOneStreamedImportTests
        var out: [UInt8] = [], central: [UInt8] = []
        for member in members {
            let content = [UInt8](member.bytes), raw = Array(member.name.utf8)
            let sum = UInt64(Z.crc(content)) ^ (member.badCRC ? 1 : 0)
            let at = out.count
            out += Z.le(0x04034b50, 4) + Z.le(20, 2) + Z.le(0x0800, 2) + Z.le(0, 2) + Z.le(0, 4) + Z.le(sum, 4)
            out += Z.le(UInt64(content.count), 4) + Z.le(UInt64(content.count), 4) + Z.le(UInt64(raw.count), 2) + Z.le(0, 2) + raw + content
            central += Z.le(0x02014b50, 4) + Z.le(0x0314, 2) + Z.le(20, 2) + Z.le(0x0800, 2) + Z.le(0, 2) + Z.le(0, 4) + Z.le(sum, 4)
            central += Z.le(UInt64(content.count), 4) + Z.le(UInt64(content.count), 4) + Z.le(UInt64(raw.count), 2) + Z.le(0, 2) + Z.le(0, 2) + Z.le(0, 2) + Z.le(0, 2)
            central += Z.le(0o100644 << 16, 4) + Z.le(UInt64(at), 4) + raw
        }
        let at = out.count
        out += central + Z.le(0x06054b50, 4) + Z.le(0, 2) + Z.le(0, 2) + Z.le(UInt64(members.count), 2) + Z.le(UInt64(members.count), 2)
        out += Z.le(UInt64(central.count), 4) + Z.le(UInt64(at), 4) + Z.le(0, 2)
        try Data(out).write(to: url)
    }

    /// Keeps every file as it is: no conversion, so what is stored is the export's own bytes.
    struct KeepTranscoder: DayOneMediaTranscoder {
        func probe(_ file: URL, fallback: MediaItemFacts) async -> MediaItemFacts { fallback }
        func transcode(_ file: URL, facts: MediaItemFacts, decision: MediaDecision, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DayOneTranscodeOutput {
            throw CocoaError(.featureUnsupported)   // a failed conversion keeps the original (all files here are far under 1 GB)
        }
    }
    /// Counts what it is asked to open; answers with the real check.
    final class CountingVerifier: MediaOpenVerifier, @unchecked Sendable {
        private let lock = NSLock(); private var _calls = 0
        var calls: Int { lock.withLock { _calls } }
        func opens(_ file: URL, kind: String, contentType: String) async -> Bool {
            lock.withLock { _calls += 1 }
            return await SystemMediaOpenVerifier().opens(file, kind: kind, contentType: contentType)
        }
    }

    // MARK: Store

    let base = FileManager.default.temporaryDirectory.appending(path: "DayOneGaps-\(UUID())")
    var files: MediaFileStore { MediaFileStore(root: base.appending(path: "MediaFiles")) }
    let now = ISO8601DateFormatter().date(from: "2026-12-13T12:00:00+03:00")!
    var pipeline: DayOneMediaPipeline { .init(store: files, transcoder: KeepTranscoder()) }

    func container() throws -> ModelContainer {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return try MadarContainerFactory.makeLocal(at: base.appending(path: "Data"))
    }
    func archive(_ members: [Member], _ name: String) throws -> (StreamingZIPArchive, DayOnePlan) {
        let url = base.appending(path: name); try Self.write(members, to: url)
        let archive = try StreamingZIPArchive(source: FileZIPSource(url: url))
        return (archive, try DayOneParser.plan(archive))
    }
    @discardableResult
    func importIncomplete(_ context: ModelContext) async throws -> DayOneReceipt {
        let (archive, plan) = try archive(Self.incomplete, "Incomplete.zip")
        return try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Incomplete.zip", fileHash: archive.fileHash, media: pipeline,
                                                    control: .single(context, now: now), writer: "test")
    }
    func liveMedia(_ context: ModelContext) throws -> [Media] { try context.fetch(FetchDescriptor<Media>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && !($0.sourceID ?? "").hasPrefix("dayOne.journal:") } }
    func liveEntries(_ context: ModelContext) throws -> [Entry] { try context.fetch(FetchDescriptor<Entry>()).filter { $0.deletedAt == nil && $0.mergedInto == nil } }
    func row(_ context: ModelContext, _ key: String) throws -> Media { try #require(try liveMedia(context).first { $0.sourceID == key }) }
    /// The owner deletes entry E6 and the missing attachment P8 of E1.
    func ownerDeletes(_ context: ModelContext) throws {
        let e6 = try #require(try liveEntries(context).first { $0.sourceID == "E6" })
        e6.deletedAt = now.addingTimeInterval(60); e6.deletionBarrierAt = e6.deletedAt
        let p8 = try row(context, Self.md5P6)
        p8.deletedAt = now.addingTimeInterval(60); p8.deletionBarrierAt = p8.deletedAt
        try context.save()
    }
    func reasons(_ gaps: [MediaGap]) -> [String: MediaGapReason] { Dictionary(uniqueKeysWithValues: gaps.map { ($0.sourceKey ?? "", $0.reason) }) }

    // MARK: Tests

    @Test func eachAttachmentThatDidNotArriveHasItsOwnReason() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        let receipt = try await importIncomplete(context)
        // After the import, only what it brought in is opened.
        var ledger = MediaHealthLedger.load(files)
        let verifier = CountingVerifier()
        let tally = try await MediaHealthCheck.check(ids: try MediaHealthCheck.importedIDs(batch: receipt.batchID, context: context), context: context,
                                                     store: files, verifier: verifier, ledger: &ledger)
        // Stored with a file: P1, A1, V1 (kept unconverted). P5 is an empty member: no longer «ok» with nothing in it.
        #expect(tally == .init(opened: 2, failed: 1, notHere: 0))
        #expect(verifier.calls == 3)
        try ownerDeletes(context)
        let gaps = try MediaGaps.list(context, store: files)
        #expect(reasons(gaps) == [Self.md5P2: .notInExport, Self.md5P3: .damagedInExport, "P4": .unnamedInExport,
                                  Self.md5P5: .emptyInExport, Self.md5V1: .doesNotOpen])
        // The deleted entry's photo and the deleted attachment are not gaps.
        #expect(!gaps.contains { $0.sourceKey == Self.md5P6 })
        // Each gap leads to its day.
        #expect(gaps.first { $0.sourceKey == Self.md5P2 }?.dayKey == "2025-03-01")
        #expect(gaps.first { $0.sourceKey == Self.md5P2 }?.sourceEntryID == "E1")
        #expect(gaps.first { $0.sourceKey == "P4" }?.dayKey == "2025-03-02")
        // Not one phrase: five gaps, five different reasons, each with its own words.
        #expect(Set(gaps.map(\.reason.text)).count == 5)
        // Reasons survive a reopened store (they are in the batch summary and the ledger file).
        let reopened = ModelContext(try MadarContainerFactory.makeLocal(at: base.appending(path: "Data")))
        #expect(reasons(try MediaGaps.list(reopened, store: files)) == reasons(gaps))
    }

    @Test func identifierOnlyGapKeepsItsDayOneIdentityThroughRevisionAndSharedReferences() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        _ = try await importIncomplete(context)
        let original = try #require(try liveEntries(context).first { $0.sourceID == "E2" })
        let shared = Entry(); shared.dayKey = original.dayKey; shared.eventAt = original.eventAt; shared.tzID = original.tzID
        shared.dayPolicy = original.dayPolicy; shared.source = "dayOne"; shared.sourceID = "E5"
        shared.attachmentMediaIDs = original.attachmentMediaIDs; shared.createdAt = now.addingTimeInterval(100)
        context.insert(shared)
        let revision = Entry(); revision.dayKey = original.dayKey; revision.eventAt = original.eventAt; revision.tzID = original.tzID
        revision.dayPolicy = original.dayPolicy; revision.source = "revision"; revision.sourceID = original.id.uuidString
        revision.attachmentMediaIDs = original.attachmentMediaIDs; revision.createdAt = now.addingTimeInterval(200)
        context.insert(revision)
        try context.save()

        let gap = try #require(try MediaGaps.list(context, store: files).first { $0.sourceKey == "P4" })
        #expect(gap.entryID == revision.id, "The current page owner is the newest revision.")
        #expect(gap.sourceEntryIDs == ["E2", "E5"], "Restore identity follows the revision and preserves every live reference to the shared medium.")
        let (archive, source) = try archive(Self.completeSharingP4(), "SharedIdentity.zip")
        let plan = DayOneMediaRestore.plan([gap], source: source)
        #expect(plan.restorable == 1 && plan.ambiguous.isEmpty && plan.notInSource.isEmpty)
        #expect(plan.matches[gap.id]?.identifier == "P4")
        _ = archive // The plan is built from this synthetic export; retain it to keep the archive alive through parsing.
    }

    @Test func aFullerExportFillsTheGapsInPlaceWithoutDuplicatesAndKeepsWhatIsHealthyOrDeleted() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        let receipt = try await importIncomplete(context)
        var ledger = MediaHealthLedger.load(files)
        try await MediaHealthCheck.check(ids: try MediaHealthCheck.importedIDs(batch: receipt.batchID, context: context), context: context, store: files, verifier: SystemMediaOpenVerifier(), ledger: &ledger)
        try ownerDeletes(context)
        let healthy = try row(context, Self.md5P1)
        let (healthyID, healthySHA, healthyUpdated) = (healthy.id, healthy.sha256, healthy.updatedAt)
        let mediaBefore = try liveMedia(context).count, entriesBefore = try liveEntries(context).count
        let ids = Dictionary(uniqueKeysWithValues: try liveMedia(context).compactMap { row in row.sourceID.map { ($0, row.id) } })

        let (archive, plan) = try archive(Self.complete(), "Complete.zip")
        let gaps = try MediaGaps.list(context, store: files)
        let restorePlan = DayOneMediaRestore.plan(gaps, source: plan)
        // P2, P3, P4 (matched by its identifier), P5 and V1 are named in the fuller export; nothing is ambiguous.
        #expect(restorePlan.restorable == 5 && restorePlan.notInSource.isEmpty && restorePlan.ambiguous.isEmpty)
        let report = try await DayOneMediaRestore.restore(restorePlan, archive: archive, media: pipeline, verifier: SystemMediaOpenVerifier(),
                                                         control: .single(context, now: now.addingTimeInterval(600)), writer: "test")
        #expect(Set(report.restored) == Set([ids[Self.md5P2]!, ids[Self.md5P3]!, ids["P4"]!]))
        // The empty photo and the broken video are no better in the fuller export: they did not open, so nothing was kept.
        #expect(report.rejected == [ids[Self.md5P5]!: .emptyInExport, ids[Self.md5V1]!: .doesNotOpen])
        // In place: same rows, same entries, nothing duplicated or brought back.
        #expect(try liveMedia(context).count == mediaBefore && liveEntries(context).count == entriesBefore)
        #expect(try row(context, Self.md5P2).id == ids[Self.md5P2] && row(context, Self.md5P2).sha256 == DayOneStreamedImportTests.sha(Self.photo2))
        #expect(try row(context, "P4").content(in: files) == Self.photo4)
        #expect(try liveEntries(context).allSatisfy { $0.sourceID != "E6" })
        #expect(try context.fetch(FetchDescriptor<Media>()).filter { $0.sourceID == Self.md5P6 }.allSatisfy { $0.deletedAt != nil })
        // The healthy photo was not touched.
        let after = try row(context, Self.md5P1)
        #expect(after.id == healthyID && after.sha256 == healthySHA && after.updatedAt == healthyUpdated)
        // What opens now, and what remains and why.
        ledger = MediaHealthLedger.load(files)
        let tally = try await MediaHealthCheck.check(ids: report.restored, context: context, store: files, verifier: SystemMediaOpenVerifier(), ledger: &ledger)
        #expect(tally.opened == 3 && tally.failed == 0)
        let remaining = try MediaGaps.list(context, store: files)
        #expect(reasons(remaining) == [Self.md5P5: .emptyInExport, Self.md5V1: .doesNotOpen])
        let opened = try liveMedia(context).filter { ledger.opens($0.id, sha256: $0.sha256, size: $0.sizeBytes) == true }
        #expect(Set(opened.compactMap(\.sourceID)) == [Self.md5P1, Self.md5A1, Self.md5P2, Self.md5P3, "P4"])
        // A second run restores nothing more.
        let again = DayOneMediaRestore.plan(remaining, source: plan)
        let second = try await DayOneMediaRestore.restore(again, archive: archive, media: pipeline, verifier: SystemMediaOpenVerifier(),
                                                         control: .single(context, now: now.addingTimeInterval(900)), writer: "test")
        #expect(try second.restored.isEmpty && liveMedia(context).count == mediaBefore)
    }

    @Test func aReadableFileUnderTheExpectedNameMustStillMatchTheExpectedMD5() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let gap = try #require(MediaGaps.list(context, store: files).first { $0.sourceKey == Self.md5P2 })
        var wrongBytes = Self.photo2
        wrongBytes[wrongBytes.count / 2] ^= 1
        #expect(wrongBytes.count == Self.photo2.count)
        var members = Self.complete()
        members[2] = .init(name: "photos/\(Self.md5P2).jpeg", bytes: wrongBytes)
        let (archive, source) = try archive(members, "WrongContent.zip")
        let restorePlan = DayOneMediaRestore.plan([gap], source: source)
        #expect(restorePlan.restorable == 1)
        let verifier = CountingVerifier()
        let report = try await DayOneMediaRestore.restore(restorePlan, archive: archive, media: pipeline, verifier: verifier,
                                                         control: .single(context, now: now.addingTimeInterval(600)), writer: "test")
        #expect(report.restored.isEmpty)
        #expect(report.rejected == [gap.id: .damagedInExport])
        #expect(verifier.calls == 0)
        #expect(try row(context, Self.md5P2).state == "missing")
        let remaining = try MediaGaps.list(context, store: files)
        #expect(reasons(remaining)[Self.md5P2] == .damagedInExport)
    }

    @Test func identifierOnlyMediaCannotBeBorrowedFromAnotherDayOneEntry() throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let (_, source) = try archive(Self.complete(), "EntryIdentity.zip")
        let gap = MediaGap(id: UUID(), kind: "photo", reason: .notInExport, sourceKey: "P4", sourceEntryID: "E1",
                           entryID: UUID(), dayKey: "2025-03-02", eventAt: now, tzID: "Asia/Riyadh", leftAsIs: false)
        let plan = DayOneMediaRestore.plan([gap], source: source)
        #expect(plan.restorable == 0 && plan.notInSource == [gap.id] && plan.ambiguous.isEmpty)
    }

    @Test func duplicateArchiveMembersRemainAnExplicitGapAndCannotBeRestoredArbitrarily() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container), md5 = "aaaa0000aaaa0000aaaa0000aaaa0000"
        let journal: [String: Any] = ["metadata": ["version": "1.0"], "entries": [[
            "uuid": "AMBIGUOUS-ENTRY", "creationDate": "2025-03-01T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "صورة",
            "photos": [["identifier": "P1", "md5": md5, "type": "jpeg"]]
        ]]]
        let members = [
            Self.Member(name: "Journal.json", bytes: try JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys])),
            Self.Member(name: "photos/\(md5).jpeg", bytes: Self.photo1),
            Self.Member(name: "photos/\(md5).jpg", bytes: Self.photo2)
        ]
        let (archive, source) = try archive(members, "Ambiguous.zip")
        let ref = try #require(source.entries.first?.media.first)
        #expect(ref.path == nil && ref.pathAmbiguous == true)

        _ = try await DayOneImportHandler.commit(source, archive: archive, fileName: "Ambiguous.zip", fileHash: archive.fileHash,
                                                 media: pipeline, control: .single(context, now: now), writer: "test")

        let gaps = try MediaGaps.list(context, store: files)
        let gap = try #require(gaps.first)
        #expect(gap.reason == .ambiguousInExport)
        let restore = DayOneMediaRestore.plan(gaps, source: source)
        #expect(restore.restorable == 0 && restore.ambiguous == [gap.id])
    }

    @Test func aHealthyFileIsNeverReplacedEvenFromAStaleList() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let healthy = try row(context, Self.md5P1)
        let (sha, size, updated) = (healthy.sha256, healthy.sizeBytes, healthy.updatedAt)
        // A list read earlier (or a wrong export) claims the healthy photo is missing, and the source holds other bytes under its name.
        var members = Self.complete(); members[1] = .init(name: "photos/\(Self.md5P1).jpeg", bytes: Self.photo2)
        let (archive, plan) = try archive(members, "Other.zip")
        let stale = MediaGap(id: healthy.id, kind: "photo", reason: .unknown, sourceKey: Self.md5P1, entryID: UUID(), dayKey: "2025-03-01",
                             eventAt: now, tzID: "Asia/Riyadh", leftAsIs: false)
        let restorePlan = DayOneMediaRestore.plan([stale], source: plan)
        #expect(restorePlan.restorable == 1)
        let report = try await DayOneMediaRestore.restore(restorePlan, archive: archive, media: pipeline, verifier: SystemMediaOpenVerifier(),
                                                         control: .single(context, now: now.addingTimeInterval(600)), writer: "test")
        #expect(report.restored.isEmpty && report.skipped == [healthy.id])
        let after = try row(context, Self.md5P1)
        #expect(after.sha256 == sha && after.sizeBytes == size && after.updatedAt == updated && after.content(in: files) == Self.photo1)
    }

    @Test func aSourceWithoutTheFilesRestoresNothing() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let (_, wrong) = try archive([.init(name: "Other.json", bytes: try JSONSerialization.data(withJSONObject: ["entries": [["uuid": "X", "creationDate": "2025-01-01T00:00:00Z", "text": "غيره"]]]))], "Other.zip")
        let gaps = try MediaGaps.list(context, store: files)
        let plan = DayOneMediaRestore.plan(gaps, source: wrong)
        #expect(plan.restorable == 0 && Set(plan.notInSource) == Set(gaps.map(\.id)))
    }

    @Test func aStoppedRestoreContinuesWithoutDuplicates() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let mediaBefore = try liveMedia(context).count
        let (archive, plan) = try archive(Self.complete(), "Complete.zip")
        let restorePlan = DayOneMediaRestore.plan(try MediaGaps.list(context, store: files), source: plan)
        // Stops before the second item: the first is saved on its own.
        final class Calls { var count = 0 }
        let calls = Calls()
        let stopping = DayOneImportControl(lease: { body in try await body(context, now) }, checkpoint: { _ in calls.count += 1; if calls.count == 2 { throw CancellationError() } })
        await #expect(throws: CancellationError.self) {
            _ = try await DayOneMediaRestore.restore(restorePlan, archive: archive, media: pipeline, verifier: SystemMediaOpenVerifier(), control: stopping, writer: "test", batchItems: 1)
        }
        // Gaps before (no check has run, so the broken video is not one yet): P2, P3, P4, P5, P7, P8. Five of them can come back
        // (P5 is empty in every export); the first item, whichever it was, is saved on its own.
        #expect(restorePlan.restorable == 6)
        let afterStop = try MediaGaps.list(context, store: files)
        #expect(afterStop.count == 5 || afterStop.count == 6)
        let resumed = try await DayOneMediaRestore.restore(DayOneMediaRestore.plan(afterStop, source: plan), archive: archive, media: pipeline,
                                                           verifier: SystemMediaOpenVerifier(), control: .single(context, now: now), writer: "test")
        #expect(resumed.restored.count + (6 - afterStop.count) == 4)
        #expect(reasons(try MediaGaps.list(context, store: files)) == [Self.md5P5: .emptyInExport, Self.md5P7: .damagedInExport])
        #expect(try liveMedia(context).count == mediaBefore)
        #expect(Set(try liveMedia(context).compactMap(\.sourceID)).count == mediaBefore)
    }

    @Test func aSecondImportOfTheFullerExportAlsoFillsInPlace() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let ids = Dictionary(uniqueKeysWithValues: try liveMedia(context).compactMap { row in row.sourceID.map { ($0, row.id) } })
        let mediaBefore = try liveMedia(context).count
        // The same JSON (P4 still unnamed), now with every file: a normal import of it.
        let (archive, plan) = try archive(Self.complete(p4md5: false), "Complete.zip")
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Complete.zip", fileHash: archive.fileHash, media: pipeline,
                                                           control: .single(context, now: now.addingTimeInterval(3600)), writer: "test")
        #expect(receipt.summary.added == 0)
        #expect(try liveMedia(context).count == mediaBefore)
        #expect(try row(context, Self.md5P2).id == ids[Self.md5P2] && row(context, Self.md5P2).state == "ok")
        #expect(try row(context, Self.md5P3).state == "ok")
        let gaps = reasons(try MediaGaps.list(context, store: files))
        #expect(gaps["P4"] == .unnamedInExport && gaps[Self.md5P2] == nil && gaps[Self.md5P3] == nil)
        // Importing it a third time changes nothing.
        let third = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Complete.zip", fileHash: archive.fileHash, media: pipeline,
                                                         control: .single(context, now: now.addingTimeInterval(7200)), writer: "test")
        #expect(try third.summary.added == 0 && liveMedia(context).count == mediaBefore)
    }

    @Test func anImportStoppedMidwayResumesAndRecordsTheSameReasons() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        let (archive, plan) = try archive(Self.incomplete, "Incomplete.zip")
        var batch: UUID?
        do {
            _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Incomplete.zip", fileHash: archive.fileHash, media: pipeline,
                                                     control: .single(context, now: now), writer: "test", batchItems: 2, failAfterFlushForTesting: true)
            Issue.record("the injected stop did not stop the import")
        } catch DayOneImportError.partial(let id) { batch = id }
        let receipt = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Incomplete.zip", fileHash: archive.fileHash, media: pipeline,
                                                           control: .single(context, now: now.addingTimeInterval(60)), writer: "test", resuming: batch)
        #expect(receipt.batchID == batch)
        #expect(try liveEntries(context).count == 5)
        #expect(Set(try liveMedia(context).compactMap(\.sourceID)).count == (try liveMedia(context)).count)
        let gaps = reasons(try MediaGaps.list(context, store: files))
        #expect(gaps[Self.md5P2] == .notInExport && gaps[Self.md5P3] == .damagedInExport && gaps["P4"] == .unnamedInExport && gaps[Self.md5P5] == .emptyInExport)
    }

    @Test func theFullCheckStopsAndContinuesFromItsCursor() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let verifier = CountingVerifier()
        var ledger = MediaHealthLedger.load(files)
        MediaHealthCheck.startScan(&ledger, now: now)
        let first = try await MediaHealthCheck.scanStep(context: context, store: files, verifier: verifier, ledger: &ledger, now: now, batchSize: 2)
        #expect(first == .init(done: 2, total: 3, finished: false))     // P1, A1, V1 hold a file
        // The app ends here; a relaunch reads the cursor from the ledger file.
        var reloaded = MediaHealthLedger.load(files)
        #expect(reloaded.scanning && reloaded.checks.count == 2)
        let second = try await MediaHealthCheck.scanStep(context: context, store: files, verifier: verifier, ledger: &reloaded, now: now, batchSize: 2)
        #expect(second == .init(done: 3, total: 3, finished: true))
        #expect(verifier.calls == 3)                                    // each file opened once
        #expect(!reloaded.scanning && reloaded.checks.count == 3)
        // A file that changes after its check is not judged by the old result.
        let video = try row(context, Self.md5V1)
        let replacement = try files.ingest(data: Self.photo1)
        video.attachFile(sha256: replacement.sha256, size: replacement.size); try context.save()
        #expect(reloaded.opens(video.id, sha256: video.sha256, size: video.sizeBytes) == nil)
    }

    /// The formats a real Day One export holds: HEIC photos, H.264 QuickTime movies and AAC recordings, written here by the system encoders.
    static func heic() throws -> Data {
        let source = CGImageSourceCreateWithData(jpeg(60) as CFData, nil)!, image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let out = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(out as CFMutableData, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return out as Data
    }
    static func movie(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                                                                kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input); #expect(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, []); memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 8), CVPixelBufferGetDataSize(pixels)); CVPixelBufferUnlockBaseAddress(pixels, [])
            #expect(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        input.markAsFinished(); await writer.finishWriting()
        #expect(writer.status == .completed)
    }
    static func aac(at url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)); buffer.frameLength = 8000
        try file.write(from: buffer)
    }

    @Test func theSystemCheckOpensRealFilesAndRefusesBrokenOnes() async throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: base) }
        // Store files carry no extension: the check must name the type itself.
        func file(_ data: Data) throws -> URL { let url = base.appending(path: UUID().uuidString); try data.write(to: url); return url }
        func half(_ data: Data) -> Data { data.prefix(data.count / 2) }
        let check = SystemMediaOpenVerifier()
        #expect(await check.opens(try file(Self.photo1), kind: "photo", contentType: "image/jpeg"))
        #expect(!(await check.opens(try file(half(Self.photo1)), kind: "photo", contentType: "image/jpeg")))
        let heic = try Self.heic()
        #expect(await check.opens(try file(heic), kind: "photo", contentType: "image/heic"))
        #expect(!(await check.opens(try file(half(heic)), kind: "photo", contentType: "image/heic")))
        #expect(await check.opens(try file(Self.audio), kind: "audio", contentType: "audio/wav"))
        let m4a = base.appending(path: "voice.m4a"); try Self.aac(at: m4a)
        let m4aBytes = try Data(contentsOf: m4a)
        #expect(await check.opens(try file(m4aBytes), kind: "audio", contentType: "audio/mp4"))
        #expect(!(await check.opens(try file(half(m4aBytes)), kind: "audio", contentType: "audio/mp4")))
        let mov = base.appending(path: "clip.mov"); try await Self.movie(at: mov)
        let movBytes = try Data(contentsOf: mov)
        #expect(await check.opens(try file(movBytes), kind: "video", contentType: "video/quicktime"))
        #expect(!(await check.opens(try file(half(movBytes)), kind: "video", contentType: "video/quicktime")))
        #expect(!(await check.opens(try file(Self.brokenVideo), kind: "video", contentType: "video/quicktime")))
        #expect(!(await check.opens(try file(Self.empty), kind: "photo", contentType: "image/jpeg")))
    }

    /// A fresh Day One export usually names the md5 that an older, md5-less export left out. The attachment the import keyed by its
    /// identifier is the same row: filled in place, whether the entry is rewritten (unchanged here) or kept (edited here).
    @Test(arguments: [false, true]) func anExportThatNowNamesTheMd5FillsTheSameRow(edited: Bool) async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        try await importIncomplete(context)
        let unnamed = try row(context, "P4"), id = unnamed.id
        let e2 = try #require(try liveEntries(context).first { $0.sourceID == "E2" })
        if edited { e2.text = "صورتان، وعدّلتها"; e2.updatedAt = now.addingTimeInterval(1800); try context.save() }
        let mediaBefore = try liveMedia(context).count
        let (archive, plan) = try archive(Self.complete(p4md5: true), "Complete.zip")
        _ = try await DayOneImportHandler.commit(plan, archive: archive, fileName: "Complete.zip", fileHash: archive.fileHash, media: pipeline,
                                                 control: .single(context, now: now.addingTimeInterval(3600)), writer: "test")
        #expect(try liveMedia(context).count == mediaBefore)                     // no second row for the same photo
        let filled = try row(context, Self.md5P4)
        #expect(filled.id == id && filled.state == "ok" && filled.content(in: files) == Self.photo4)
        let entry = try #require(try liveEntries(context).first { $0.sourceID == "E2" })
        #expect(entry.attachmentMediaIDs.contains(id))
        #expect(edited ? entry.text == "صورتان، وعدّلتها" : entry.text == "صورتان")
        #expect(!(try MediaGaps.list(context, store: files)).contains { $0.id == id })
    }

    /// Gaps an import from before this change left with no reason read «تعذّر تحديد السبب» until a chosen export tells them apart.
    @Test func anOlderGapLearnsItsReasonFromTheChosenExport() async throws {
        let container = try container(); defer { try? FileManager.default.removeItem(at: base) }
        let context = ModelContext(container)
        let receipt = try await importIncomplete(context)
        // As an older batch: no recorded reasons.
        let batchID = receipt.batchID
        let batch = try #require(try context.fetch(FetchDescriptor<ImportBatch>(predicate: #Predicate { $0.id == batchID })).first)
        var summary = try JSONDecoder().decode(DayOneBatchSummary.self, from: batch.summaryJSON); summary.mediaReasons = nil
        batch.summaryJSON = try JSONEncoder().encode(summary); batch.updatedAt = now.addingTimeInterval(5); try context.save()
        #expect(reasons(try MediaGaps.list(context, store: files))[Self.md5P2] == .unknown)
        // The same incomplete export chosen again: P2 is named there but not held; P3 is held but damaged.
        let (archive, plan) = try archive(Self.incomplete, "Incomplete.zip")
        let restorePlan = DayOneMediaRestore.plan(try MediaGaps.list(context, store: files), source: plan)
        _ = try await DayOneMediaRestore.restore(restorePlan, archive: archive, media: pipeline, verifier: SystemMediaOpenVerifier(),
                                                 control: .single(context, now: now.addingTimeInterval(60)), writer: "test")
        let learned = reasons(try MediaGaps.list(context, store: files))
        #expect(learned[Self.md5P2] == .notInExport && learned[Self.md5P3] == .damagedInExport && learned[Self.md5P5] == .emptyInExport)
    }

    @Test func theReasonIsComputedFromStoredFactsOnly() {
        func facts(_ state: String = "ok", storage: String = Media.fileStorage, size: Int = 10, here: Bool = true, cloud: Bool = false,
                   imported: MediaGapReason? = nil, opens: Bool? = nil) -> MediaGapFacts {
            .init(state: state, storage: storage, sha256: String(repeating: "a", count: 64), size: size, fileOnDevice: here, inCloud: cloud, importReason: imported, opens: opens)
        }
        #expect(MediaGapReason.of(facts()) == nil)
        #expect(MediaGapReason.of(facts(opens: true)) == nil)
        #expect(MediaGapReason.of(facts("missing", storage: "", size: 0)) == .unknown)              // an older batch that kept no reason
        #expect(MediaGapReason.of(facts("missing", storage: "", size: 0, imported: .notConverted)) == .notConverted)
        #expect(MediaGapReason.of(facts(here: false)) == .lostOnDevice)
        #expect(MediaGapReason.of(facts(here: false, cloud: true)) == .waitingForCloud)
        #expect(!MediaGapReason.waitingForCloud.restorable)
        #expect(MediaGapReason.of(facts(opens: false)) == .doesNotOpen)
        #expect(MediaGapReason.of(facts(size: 0)) == .emptyInExport)
    }
}
