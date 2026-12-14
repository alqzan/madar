import Compression
import CryptoKit
import Foundation
import Testing
@testable import MadarCore

/// P4 (3 Dec 2026): the Day One plan is built from a streamed archive. Archives are assembled byte by byte here, so every expected
/// path, size and hash comes from construction; the reader's own output is never the reference.
@Suite struct DayOneStreamingPlanTests {
    // MARK: Construction

    private func mediaMember(_ folder: String, in archive: StreamingZIPArchive) throws -> StreamingZIPArchive.Member {
        try #require(archive.members.first { $0.path.hasPrefix(folder + "/") })
    }
    private func md5(_ member: StreamingZIPArchive.Member, in archive: StreamingZIPArchive) throws -> String {
        Insecure.MD5.hash(data: try archive.read(member)).map { String(format: "%02x", $0) }.joined()
    }

    struct Member { var name: String; var content: [UInt8]; var deflate = false; var declaredSize: Int? = nil }

    /// Records every byte range read, so a test can prove a member's data was never touched.
    final class RecordingSource: ZIPRandomAccessSource, @unchecked Sendable {
        let bytes: [UInt8]
        private let lock = NSLock()
        private var ranges: [Range<Int>] = []
        init(_ bytes: [UInt8]) { self.bytes = bytes }
        var size: Int { bytes.count }
        func read(offset: Int, length: Int) throws -> Data {
            lock.lock(); ranges.append(offset..<(offset + length)); lock.unlock()
            let end = min(bytes.count, offset + length)
            return end > offset ? Data(bytes[offset..<end]) : Data()
        }
        /// Forgets the reads the archive made while opening (its tail window covers a small archive whole).
        func reset() { lock.lock(); ranges.removeAll(); lock.unlock() }
        func touched(_ range: Range<Int>) -> Bool { lock.lock(); defer { lock.unlock() }; return ranges.contains { $0.overlaps(range) } }
    }

    static func le(_ value: UInt64, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) } }
    static func deflated(_ input: [UInt8]) -> [UInt8] {
        if input.isEmpty { return [0x03, 0x00] }
        var out = [UInt8](repeating: 0, count: input.count + 4096)
        let n = input.withUnsafeBufferPointer { s in out.withUnsafeMutableBufferPointer { d in compression_encode_buffer(d.baseAddress!, d.count, s.baseAddress!, s.count, nil, COMPRESSION_ZLIB) } }
        return Array(out[0..<n])
    }
    static func crc(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c ^= UInt32(b); for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 } }
        return ~c
    }
    /// Returns the archive and, per member, the byte range its data occupies.
    static func build(_ members: [Member]) -> (bytes: [UInt8], data: [String: Range<Int>]) {
        var out: [UInt8] = [], central: [UInt8] = [], ranges: [String: Range<Int>] = [:]
        for m in members {
            let payload = m.deflate ? deflated(m.content) : m.content
            let size = m.declaredSize ?? m.content.count, name = Array(m.name.utf8), method: UInt64 = m.deflate ? 8 : 0, sum = crc(m.content)
            let at = out.count
            out += le(0x04034b50, 4) + le(20, 2) + le(0x0800, 2) + le(method, 2) + le(0, 4) + le(UInt64(sum), 4)
            out += le(UInt64(payload.count), 4) + le(UInt64(size), 4) + le(UInt64(name.count), 2) + le(0, 2) + name
            ranges[m.name] = out.count..<(out.count + payload.count)
            out += payload
            central += le(0x02014b50, 4) + le(0x0314, 2) + le(20, 2) + le(0x0800, 2) + le(method, 2) + le(0, 4) + le(UInt64(sum), 4)
            central += le(UInt64(payload.count), 4) + le(UInt64(size), 4) + le(UInt64(name.count), 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 2)
            central += le(0o100644 << 16, 4) + le(UInt64(at), 4) + name
        }
        let cdAt = out.count
        out += central
        out += le(0x06054b50, 4) + le(0, 2) + le(0, 2) + le(UInt64(members.count), 2) + le(UInt64(members.count), 2)
        out += le(UInt64(central.count), 4) + le(UInt64(cdAt), 4) + le(0, 2)
        return (out, ranges)
    }
    static func json(_ object: Any) -> [UInt8] { Array(try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) }

    nonisolated(unsafe) static let journal: [String: Any] = ["metadata": ["version": "1.0"], "entries": [
        ["uuid": "S1", "creationDate": "2025-07-14T09:00:00Z", "timeZone": "Asia/Riyadh", "text": "صورة\n\n![](dayone-moment://P1)",
         "photos": [["identifier": "P1", "md5": "aaaa0000aaaa0000aaaa0000aaaa0000", "type": "jpeg", "width": 4000, "height": 3000]],
         "videos": [["identifier": "V1", "md5": "bbbb0000bbbb0000bbbb0000bbbb0000", "type": "mov", "duration": 60]]],
    ]]

    // MARK: Tests

    @Test func planReadsOnlyTheJournalAndTakesMediaSizesFromTheDirectory() throws {
        let journalBytes = Self.json(Self.journal)
        let photo = [UInt8](repeating: 0xAB, count: 5_000), video = [UInt8](repeating: 0x11, count: 9_000)
        let built = Self.build([
            .init(name: "Journal.json", content: journalBytes, deflate: true),
            .init(name: "photos/aaaa0000aaaa0000aaaa0000aaaa0000.jpeg", content: photo),
            .init(name: "videos/bbbb0000bbbb0000bbbb0000bbbb0000.mov", content: video, deflate: true),
        ])
        let source = RecordingSource(built.bytes)
        let archive = try StreamingZIPArchive(source: source)
        source.reset()
        let plan = try DayOneParser.plan(archive)
        #expect(plan.entries.map(\.sourceID) == ["S1"])
        #expect(plan.journals.map(\.name) == ["Journal"] && plan.journals[0].size == journalBytes.count)
        #expect(plan.journals[0].sha256 == SHA256.hash(data: Data(journalBytes)).map { String(format: "%02x", $0) }.joined())
        let media = plan.entries[0].media
        #expect(media.map(\.kind) == ["photo", "video"])
        #expect(media.map(\.size) == [5_000, 9_000])
        #expect(media[0].pixelWidth == 4000 && media[0].pixelHeight == 3000 && media[1].durationS == 60)
        #expect(media[0].path == "photos/aaaa0000aaaa0000aaaa0000aaaa0000.jpeg")
        // The journal was read; neither media member's data was.
        #expect(source.touched(built.data["Journal.json"]!))
        #expect(!source.touched(built.data["photos/aaaa0000aaaa0000aaaa0000aaaa0000.jpeg"]!))
        #expect(!source.touched(built.data["videos/bbbb0000bbbb0000bbbb0000bbbb0000.mov"]!))
        // The facts the estimate uses are the export's own: kind, type, directory size, JSON pixels and duration.
        #expect(media[0].transcodeFacts == MediaItemFacts(kind: .photo, contentType: "image/jpeg", fileExtension: "jpeg", bytes: 5_000, pixelWidth: 4000, pixelHeight: 3000))
        #expect(media[1].transcodeFacts == MediaItemFacts(kind: .video, contentType: "video/quicktime", fileExtension: "mov", bytes: 9_000, durationSeconds: 60))
    }

    @Test func duplicateMediaStemsStayAmbiguousInsteadOfFollowingArchiveOrder() throws {
        let md5 = "aaaa0000aaaa0000aaaa0000aaaa0000"
        let journal: [String: Any] = ["metadata": ["version": "1.0"], "entries": [[
            "uuid": "AMBIGUOUS-ENTRY", "creationDate": "2025-07-14T09:00:00Z", "text": "صورة",
            "photos": [["identifier": "P1", "md5": md5, "type": "jpeg"]]
        ]]]
        let built = Self.build([
            .init(name: "Journal.json", content: Self.json(journal)),
            .init(name: "photos/\(md5).jpeg", content: [1, 2, 3]),
            .init(name: "photos/\(md5).jpg", content: [4, 5, 6])
        ])

        let plan = try DayOneParser.plan(ZIPReader(data: Data(built.bytes)))
        let media = try #require(plan.entries.first?.media.first)

        #expect(media.path == nil)
        #expect(media.pathAmbiguous == true)
    }

    @Test func olderStoredMediaReferenceDecodesWithoutAmbiguityFlag() throws {
        let json = Data(#"{"kind":"photo","identifier":"P1","md5":null,"fileExtension":"jpeg","durationS":null,"path":null,"size":0,"inline":false}"#.utf8)
        let media = try JSONDecoder().decode(DayOneMediaRef.self, from: json)
        #expect(media.pathAmbiguous == nil)
    }

    @Test func aJournalAboveTheCapIsRefusedBeforeAnyOfItIsRead() throws {
        // 150 MiB = 157,286,400 bytes; one more is over the cap. The payload is tiny, the directory says otherwise.
        let declared = 150 * 1024 * 1024 + 1
        let built = Self.build([
            .init(name: "Small.json", content: Self.json(Self.journal)),
            .init(name: "Big.json", content: Array("{}".utf8), declaredSize: declared),
        ])
        let source = RecordingSource(built.bytes)
        let archive = try StreamingZIPArchive(source: source)
        source.reset()
        #expect(throws: DayOneImportError.journalTooLarge(name: "Big", bytes: declared)) { try DayOneParser.plan(archive) }
        #expect(!source.touched(built.data["Big.json"]!) && !source.touched(built.data["Small.json"]!))
    }

    @Test func theSyntheticExportPlansTheSameFromAFileInPlace() throws {
        let url = try #require(Bundle.module.url(forResource: "dayone-synthetic", withExtension: "zip", subdirectory: "Fixtures"))
        let streamed = try StreamingZIPArchive(source: FileZIPSource(url: url))
        let plan = try DayOneParser.plan(streamed)
        let photo = try mediaMember("photos", in: streamed), audio = try mediaMember("audios", in: streamed)
        let pdf = try mediaMember("pdfs", in: streamed)
        let keys = [try md5(photo, in: streamed), try md5(audio, in: streamed),
                    "3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c", try md5(pdf, in: streamed)]
        // Same expectations as DayOneImportTests (worked out from the fixture script's inputs).
        #expect(plan.journals.map(\.name) == ["Journal", "رحلات"])
        #expect(plan.entries.map(\.sourceID) == ["A1000000000000000000000000000001", "B2000000000000000000000000000002", "C3000000000000000000000000000003",
                                                 "D4000000000000000000000000000004", "F6000000000000000000000000000006"])
        #expect(plan.skipped.map(\.reason) == [.empty, .noIdentity, .duplicateInFile])
        #expect(plan.media.map(\.key) == keys)
        // The fixture's London photo carries width/height 8×8 in its JSON.
        #expect(plan.media[0].pixelWidth == 8 && plan.media[0].pixelHeight == 8)
        #expect(streamed.fileHash.hasPrefix("cd-sha256:") && streamed.fileHash.count == "cd-sha256:".count + 64)
    }

    @Test func amountsReadAsTheOwnerWouldSayThem() {
        let d = MadarNumberFormatter(style: .hindi)
        #expect(DayOneImportText.bytes(94_000_000_000, digits: d) == "٩٤ غ.ب")
        #expect(DayOneImportText.bytes(15_400_000_000, digits: d) == "١٥ غ.ب")
        #expect(DayOneImportText.bytes(2_500_000_000, digits: d) == "٢٫٥ غ.ب")
        #expect(DayOneImportText.bytes(3_000_000_000, digits: d) == "٣ غ.ب")
        #expect(DayOneImportText.bytes(450_000_000, digits: d) == "٤٥٠ م.ب")
        #expect(DayOneImportText.bytes(200_000, digits: d) == "أقل من ١ م.ب")
        // 2.2 h: whole hours down (2) to a quarter more rounded up (2.75 → 3).
        #expect(DayOneImportText.duration(7_920, digits: d) == "قرابة ٢–٣ ساعات")
        // 1.5 h: 1 to 1.875 → 2.
        #expect(DayOneImportText.duration(5_400, digits: d) == "قرابة ساعة إلى ساعتين")
        #expect(DayOneImportText.duration(2_700, digits: d) == "قرابة ٤٥ دقيقة")
        #expect(DayOneImportText.duration(600, digits: d) == "قرابة ١٠ دقائق")
        #expect(DayOneImportText.duration(30, digits: d) == "أقل من دقيقة")
    }

    @Test func runningReservePausesOnlyWhenTheNextItemWouldEatIntoIt() {
        // Reserve 2 GiB = 2,147,483,648. Next item 600 MB in + 200 MB out → needs 2,947,483,648.
        #expect(!ImportPreflight.shouldPause(availableBytes: 3_221_225_472, nextItemBytes: 600_000_000, nextItemEstimatedOutputBytes: 200_000_000))
        #expect(ImportPreflight.shouldPause(availableBytes: 2_900_000_000, nextItemBytes: 600_000_000, nextItemEstimatedOutputBytes: 200_000_000))
        #expect(!ImportPreflight.shouldPause(availableBytes: nil, nextItemBytes: 600_000_000, nextItemEstimatedOutputBytes: 200_000_000))
    }
}
