import Compression
import CryptoKit
import Foundation
import Testing
@testable import MadarCore

/// Archives are built byte by byte here, so expected contents and offsets come from construction, never from the reader.
@Suite struct StreamingZIPTests {

    // MARK: - Construction helpers

    private struct Spec {
        var name: String
        var content: [UInt8]
        var method: UInt16 = 0
        var flags: UInt16 = 0x0800
        var declaredSize: Int? = nil
        var crcOverride: UInt32? = nil
        var payload: [UInt8]? = nil
        var externalAttributes: UInt32 = 0o100644 << 16
    }

    /// In-memory source with holes (zeros) between pieces, so an archive can sit beyond 4 GiB without a huge buffer.
    private struct SparseSource: ZIPRandomAccessSource {
        let size: Int
        let pieces: [(offset: Int, bytes: [UInt8])]

        func read(offset: Int, length: Int) throws -> Data {
            guard offset >= 0, length >= 0 else { throw ZIPReaderError.corrupt }
            let end = min(size, offset + length)
            guard end > offset else { return Data() }
            var out = [UInt8](repeating: 0, count: end - offset)
            for piece in pieces {
                let lo = max(offset, piece.offset), hi = min(end, piece.offset + piece.bytes.count)
                if lo < hi { out.replaceSubrange((lo - offset)..<(hi - offset), with: piece.bytes[(lo - piece.offset)..<(hi - piece.offset)]) }
            }
            return Data(out)
        }
    }

    private struct FailingInRange: ZIPRandomAccessSource {
        let inner: SparseSource
        let failing: Range<Int>
        var size: Int { inner.size }
        func read(offset: Int, length: Int) throws -> Data {
            if offset < failing.upperBound, offset + length > failing.lowerBound { throw ZIPIOError(code: EIO) }
            return try inner.read(offset: offset, length: length)
        }
    }

    private func le(_ value: UInt64, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) } }

    /// RFC 1951 raw DEFLATE through Apple's encoder; the empty input is the fixed-Huffman final block.
    private func deflate(_ input: [UInt8]) -> [UInt8] {
        if input.isEmpty { return [0x03, 0x00] }
        var out = [UInt8](repeating: 0, count: input.count + 4096)
        let written = input.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_encode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        precondition(written > 0, "encoder failed")
        return Array(out[0..<written])
    }

    /// Bitwise CRC-32, independent of the slice-by-8 table under test.
    private func referenceCRC(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    private func pattern(_ count: Int, seed: Int = 0) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 31) &+ ($0 >> 8) &+ seed) }
    }

    /// Builds a complete archive whose first byte sits at absolute offset `base`.
    /// `zip64` writes saturated size/offset fields plus ZIP64 extra fields, a ZIP64 end record and locator.
    private func buildZIP(_ specs: [Spec], base: Int = 0, zip64: Bool = false) -> [UInt8] {
        var out: [UInt8] = []
        var central: [UInt8] = []
        for spec in specs {
            let payload = spec.payload ?? (spec.method == 8 ? deflate(spec.content) : spec.content)
            let crc = spec.crcOverride ?? referenceCRC(spec.content)
            let usize = spec.declaredSize ?? spec.content.count
            let name = Array(spec.name.utf8)
            let localAt = base + out.count
            out += le(0x04034b50, 4) + le(20, 2) + le(UInt64(spec.flags), 2) + le(UInt64(spec.method), 2) + le(0, 4)
            out += le(UInt64(crc), 4) + le(UInt64(payload.count), 4) + le(UInt64(usize), 4) + le(UInt64(name.count), 2) + le(0, 2)
            out += name + payload

            var extra: [UInt8] = []
            var sizeField = UInt64(usize), compressedField = UInt64(payload.count), offsetField = UInt64(localAt)
            if zip64 {
                extra = le(0x0001, 2) + le(24, 2) + le(UInt64(usize), 8) + le(UInt64(payload.count), 8) + le(UInt64(localAt), 8)
                sizeField = 0xFFFF_FFFF; compressedField = 0xFFFF_FFFF; offsetField = 0xFFFF_FFFF
            }
            central += le(0x02014b50, 4) + le(0x0314, 2) + le(20, 2) + le(UInt64(spec.flags), 2) + le(UInt64(spec.method), 2) + le(0, 4)
            central += le(UInt64(crc), 4) + le(compressedField, 4) + le(sizeField, 4) + le(UInt64(name.count), 2) + le(UInt64(extra.count), 2)
            central += le(0, 2) + le(0, 2) + le(0, 2) + le(UInt64(spec.externalAttributes), 4) + le(offsetField, 4)
            central += name + extra
        }
        let centralAt = base + out.count
        out += central
        var eocdCount = UInt64(specs.count), eocdSize = UInt64(central.count), eocdOffset = UInt64(centralAt)
        if zip64 {
            let recordAt = base + out.count
            out += le(0x06064b50, 4) + le(44, 8) + le(45, 2) + le(45, 2) + le(0, 4) + le(0, 4)
            out += le(UInt64(specs.count), 8) + le(UInt64(specs.count), 8) + le(UInt64(central.count), 8) + le(UInt64(centralAt), 8)
            out += le(0x07064b50, 4) + le(0, 4) + le(UInt64(recordAt), 8) + le(1, 4)
            eocdCount = 0xFFFF; eocdSize = 0xFFFF_FFFF; eocdOffset = 0xFFFF_FFFF
        }
        out += le(0x06054b50, 4) + le(0, 2) + le(0, 2) + le(eocdCount, 2) + le(eocdCount, 2)
        out += le(eocdSize, 4) + le(eocdOffset, 4) + le(0, 2)
        return out
    }

    private func source(_ bytes: [UInt8]) -> SparseSource { SparseSource(size: bytes.count, pieces: [(0, bytes)]) }

    private func archive(_ specs: [Spec], zip64: Bool = false) throws -> StreamingZIPArchive {
        try StreamingZIPArchive(source: source(buildZIP(specs, zip64: zip64)))
    }

    private func collect(_ zip: StreamingZIPArchive, _ member: StreamingZIPArchive.Member, chunkSize: Int = 1 << 20) throws -> (data: Data, chunks: [Int]) {
        var data = Data()
        var chunks: [Int] = []
        let produced = try zip.stream(member, chunkSize: chunkSize) { piece in
            data.append(piece)
            chunks.append(piece.count)
        }
        #expect(produced == data.count)
        return (data, chunks)
    }

    // MARK: - Layout and members

    @Test func storedAndDeflatedMembersReadBack() throws {
        let a = Array("hello stored".utf8)
        let b = pattern(5000)
        let zip = try archive([Spec(name: "a.txt", content: a), Spec(name: "dir/", content: []),
                               Spec(name: "dir/b.bin", content: b, method: 8)])
        #expect(zip.members.map(\.path) == ["a.txt", "dir/", "dir/b.bin"])
        let stored = try #require(zip.member(named: "a.txt"))
        #expect(stored.method == 0 && stored.size == a.count && !stored.isEncrypted && !stored.isDirectory)
        #expect(try zip.read(stored) == Data(a))
        let deflated = try #require(zip.member(named: "dir/b.bin"))
        #expect(deflated.method == 8)
        #expect(try zip.read(deflated) == Data(b))
        #expect(try #require(zip.member(named: "dir/")).isDirectory)
        #expect(zip.member(named: "missing") == nil)
    }

    @Test func symbolicLinkFromUnixAttributesIsFlagged() throws {
        let zip = try archive([Spec(name: "link", content: Array("target".utf8), externalAttributes: 0o120777 << 16),
                               Spec(name: "file", content: [1])])
        #expect(try #require(zip.member(named: "link")).isSymbolicLink)
        #expect(try #require(zip.member(named: "file")).isSymbolicLink == false)
    }

    @Test func pythonZipfileFixtureWithForcedZIP64() throws {
        let url = try #require(Bundle.module.url(forResource: "streaming-zip64-v1", withExtension: "zip", subdirectory: "Fixtures"))
        let zip = try StreamingZIPArchive(source: try FileZIPSource(url: url))
        // Constants mirror scripts/make-zip-fixtures.py.
        #expect(zip.members.map(\.path) == ["stored-ascii.txt", "يوميات/ملاحظة-١.txt", "emoji-🌙.txt", "empty-deflated.txt"])
        #expect(zip.members.map(\.method) == [0, 8, 0, 8])
        let expected: [(String, Data)] = [
            ("stored-ascii.txt", Data("stored line one\nstored line two\n".utf8)),
            ("يوميات/ملاحظة-١.txt", Data(String(repeating: "سطر متكرر من يوميات مدار\n", count: 200).utf8)),
            ("emoji-🌙.txt", Data("هلال 🌙\n".utf8)),
            ("empty-deflated.txt", Data()),
        ]
        for (name, content) in expected {
            #expect(try zip.read(try #require(zip.member(named: name))) == content, "\(name)")
        }
    }

    @Test func unicodeNamesAreFoundByExactPath() throws {
        let name = "صورة-🌙/ملف ١.txt"
        let zip = try archive([Spec(name: name, content: [7, 8, 9])])
        #expect(try zip.read(try #require(zip.member(named: name))) == Data([7, 8, 9]))
    }

    @Test(arguments: ["../x.txt", "/abs.txt", "a/../b.txt", "C:evil.txt", "back\\slash.txt"])
    func unsafePathsAreRejected(name: String) {
        let bytes = buildZIP([Spec(name: name, content: [1])])
        #expect(throws: ZIPReaderError.unsafePath) { try StreamingZIPArchive(source: source(bytes)) }
    }

    @Test func duplicateNamesAreRejected() {
        let bytes = buildZIP([Spec(name: "same.txt", content: [1]), Spec(name: "same.txt", content: [2])])
        #expect(throws: ZIPReaderError.corrupt) { try StreamingZIPArchive(source: source(bytes)) }
    }

    @Test func centralDirectoryLargerThanLimitIsRefused() {
        let bytes = buildZIP([Spec(name: "a.txt", content: [1])])
        #expect(throws: ZIPReaderError.corrupt) { try StreamingZIPArchive(source: source(bytes), maxCentralDirectoryBytes: 10) }
    }

    // MARK: - Integrity and refusals

    @Test func badCRCThrowsChecksumWhenStreamedAndRead() throws {
        let content = Array("checksum me".utf8)
        let zip = try archive([Spec(name: "bad.txt", content: content, crcOverride: referenceCRC(content) ^ 1)])
        let member = try #require(zip.member(named: "bad.txt"))
        #expect(throws: ZIPReaderError.checksum) { try zip.read(member) }
        #expect(throws: ZIPReaderError.checksum) { try zip.stream(member) { _ in } }
    }

    @Test func truncatedArchiveWithoutEndRecordThrows() {
        let bytes = buildZIP([Spec(name: "a.txt", content: pattern(100))])
        #expect(throws: ZIPReaderError.self) { try StreamingZIPArchive(source: source(Array(bytes.dropLast(30)))) }
        #expect(throws: ZIPReaderError.notZIP) { try StreamingZIPArchive(source: source(Array(repeating: 0x41, count: 40))) }
    }

    @Test func truncatedDeflateDataThrowsCorrupt() throws {
        let content = pattern(9000)
        let full = deflate(content)
        let zip = try archive([Spec(name: "half.bin", content: content, method: 8, payload: Array(full.prefix(full.count / 2)))])
        let member = try #require(zip.member(named: "half.bin"))
        #expect(throws: ZIPReaderError.corrupt) { try zip.read(member) }
    }

    @Test func deflateStreamLargerThanDeclaredSizeIsStoppedAtTheDeclaredSize() throws {
        let content = pattern(10_000)
        let zip = try archive([Spec(name: "bomb.bin", content: content, method: 8, declaredSize: 1000)])
        let member = try #require(zip.member(named: "bomb.bin"))
        var emitted = 0
        #expect(throws: ZIPReaderError.corrupt) {
            try zip.stream(member, chunkSize: 512) { emitted += $0.count }
        }
        #expect(emitted <= 1000)
    }

    @Test func encryptedMembersAreRefused() throws {
        let zip = try archive([Spec(name: "secret.txt", content: [1, 2, 3], flags: 0x0801)])
        let member = try #require(zip.member(named: "secret.txt"))
        #expect(member.isEncrypted)
        #expect(throws: ZIPReaderError.encrypted) { try zip.read(member) }
        #expect(throws: ZIPReaderError.encrypted) { try zip.stream(member) { _ in } }
    }

    @Test func unsupportedMethodIsRefused() throws {
        let zip = try archive([Spec(name: "bzip.bin", content: [1, 2, 3], method: 12)])
        let member = try #require(zip.member(named: "bzip.bin"))
        #expect(throws: ZIPReaderError.unsupportedMethod(12)) { try zip.read(member) }
    }

    @Test func emptyMembersStoredAndDeflated() throws {
        let zip = try archive([Spec(name: "empty-stored", content: []), Spec(name: "empty-deflated", content: [], method: 8)])
        for name in ["empty-stored", "empty-deflated"] {
            let member = try #require(zip.member(named: name))
            #expect(try zip.read(member).isEmpty)
            #expect(try collect(zip, member).data.isEmpty)
        }
    }

    // MARK: - Chunked streaming

    @Test(arguments: [(1 << 20) - 1, 1 << 20, (1 << 20) + 1, 3 * (1 << 20) + 17])
    func streamedSizesAroundOneMiBRoundTrip(size: Int) throws {
        let content = pattern(size, seed: size & 0xFF)
        let zip = try archive([Spec(name: "stored.bin", content: content), Spec(name: "deflated.bin", content: content, method: 8)])
        let stored = try collect(zip, try #require(zip.member(named: "stored.bin")))
        #expect(stored.data == Data(content))
        #expect(stored.chunks.allSatisfy { $0 <= 1 << 20 })
        #expect(stored.chunks.count == (size + (1 << 20) - 1) / (1 << 20))
        let deflated = try collect(zip, try #require(zip.member(named: "deflated.bin")))
        #expect(deflated.data == Data(content))
        #expect(deflated.chunks.allSatisfy { $0 <= 1 << 20 })
    }

    @Test func smallChunksBoundEveryDeliveredPiece() throws {
        let content = pattern(100_000, seed: 3)
        let zip = try archive([Spec(name: "deflated.bin", content: content, method: 8)])
        let result = try collect(zip, try #require(zip.member(named: "deflated.bin")), chunkSize: 4096)
        #expect(result.data == Data(content))
        #expect(result.chunks.allSatisfy { $0 <= 4096 })
        #expect(result.chunks.count > 1)
    }

    @Test func extractWritesFileAndSHA256AndRefusesToOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "streaming-zip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let content = pattern((1 << 20) + 1)
        let zip = try archive([Spec(name: "x.bin", content: content, method: 8)])
        let member = try #require(zip.member(named: "x.bin"))
        let destination = dir.appending(path: "x.bin")
        let result = try zip.extract(member, to: destination, chunkSize: 4096)
        #expect(result.bytes == content.count)
        #expect(result.sha256 == SHA256.hash(data: Data(content)).map { String(format: "%02x", $0) }.joined())
        #expect(try Data(contentsOf: destination) == Data(content))
        #expect(throws: ZIPIOError.self) { try zip.extract(member, to: destination) }
    }

    @Test func failedExtractionRemovesThePartialFile() throws {
        let content = Array("partial".utf8)
        let zip = try archive([Spec(name: "bad.txt", content: content, crcOverride: 0)])
        let dir = FileManager.default.temporaryDirectory.appending(path: "streaming-zip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let destination = dir.appending(path: "bad.txt")
        #expect(throws: ZIPReaderError.checksum) { try zip.extract(try #require(zip.member(named: "bad.txt")), to: destination) }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func cancellationStopsStreaming() async throws {
        let zip = try archive([Spec(name: "a.bin", content: pattern(3 << 20), method: 8)])
        let member = try #require(zip.member(named: "a.bin"))
        let task = Task { () throws -> Int in
            while !Task.isCancelled { await Task.yield() }
            return try zip.stream(member, chunkSize: 1024) { _ in }
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("stream finished despite cancellation")
        } catch is CancellationError {
        }
    }

    // MARK: - Sources

    @Test func readErrorFromSourceThrowsAtOpen() {
        let failing = FailingInRange(inner: SparseSource(size: 1000, pieces: []), failing: 0..<1000)
        #expect(throws: ZIPIOError(code: EIO)) { try StreamingZIPArchive(source: failing) }
    }

    @Test func readErrorInsideMemberDataThrowsWhileStreaming() throws {
        // Larger than the 64 KiB end-record window, so opening the archive does not touch the failing byte.
        let content = pattern(200_000)
        let bytes = buildZIP([Spec(name: "a.bin", content: content)])
        let dataStart = 30 + "a.bin".utf8.count
        let zip = try StreamingZIPArchive(source: FailingInRange(inner: source(bytes), failing: (dataStart + 1000)..<(dataStart + 1001)))
        let member = try #require(zip.member(named: "a.bin"))
        #expect(throws: ZIPIOError(code: EIO)) { try zip.read(member) }
    }

    @Test func fileSourceMatchesInMemoryArchiveAndReadsShortAtEOF() throws {
        let bytes = buildZIP([Spec(name: "file.bin", content: pattern(777), method: 8)])
        let url = FileManager.default.temporaryDirectory.appending(path: "streaming-zip-\(UUID().uuidString).zip")
        try Data(bytes).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fileSource = try FileZIPSource(url: url)
        #expect(fileSource.size == bytes.count)
        #expect(try fileSource.read(offset: bytes.count - 4, length: 100).count == 4)
        let fromFile = try StreamingZIPArchive(source: fileSource)
        let fromMemory = try StreamingZIPArchive(source: source(bytes))
        #expect(fromFile.fileHash == fromMemory.fileHash)
        #expect(try fromFile.read(try #require(fromFile.member(named: "file.bin"))) == Data(pattern(777)))
    }

    @Test func archiveBeyondFourGiBIsReadInPlaceWithZIP64() throws {
        let base = 5 * (1 << 30) + 123
        let stored = pattern(3 * (1 << 20) + 17, seed: 7)
        let deflated = pattern(2 * (1 << 20), seed: 9)
        let bytes = buildZIP([Spec(name: "big/stored.bin", content: stored),
                              Spec(name: "big/deflated.bin", content: deflated, method: 8)], base: base, zip64: true)
        let virtual = SparseSource(size: base + bytes.count, pieces: [(base, bytes)])
        let zip = try StreamingZIPArchive(source: virtual)
        #expect(zip.members.count == 2)
        let storedMember = try #require(zip.member(named: "big/stored.bin"))
        #expect(storedMember.localOffset == base)
        #expect(storedMember.localOffset > 1 << 32)
        #expect(try zip.read(storedMember) == Data(stored))
        let deflatedMember = try #require(zip.member(named: "big/deflated.bin"))
        #expect(try collect(zip, deflatedMember, chunkSize: 256 * 1024).data == Data(deflated))
        #expect(zip.fileHash.hasPrefix("cd-sha256:"))
    }

    // MARK: - Provenance hash

    @Test func fileHashIsStableAndChangesWithCRCOrName() throws {
        let content = Array("same".utf8)
        let first = try archive([Spec(name: "a.txt", content: content), Spec(name: "b.txt", content: [5])]).fileHash
        let again = try archive([Spec(name: "a.txt", content: content), Spec(name: "b.txt", content: [5])]).fileHash
        #expect(first == again)
        #expect(first.hasPrefix("cd-sha256:") && first.count == "cd-sha256:".count + 64)
        let crcChanged = try archive([Spec(name: "a.txt", content: content, crcOverride: 1), Spec(name: "b.txt", content: [5])]).fileHash
        let nameChanged = try archive([Spec(name: "a2.txt", content: content), Spec(name: "b.txt", content: [5])]).fileHash
        #expect(crcChanged != first)
        #expect(nameChanged != first)
    }

    // MARK: - CRC-32

    @Test func streamingCRCMatchesStandardCheckValueAndReference() {
        var check = StreamingCRC32()
        check.update(Data("123456789".utf8))
        #expect(check.value == 0xCBF4_3926)

        let bytes = pattern(1000, seed: 11)
        var incremental = StreamingCRC32()
        var offset = 0
        while offset < bytes.count {
            let end = min(bytes.count, offset + 13)
            incremental.update(Data(bytes[offset..<end]))
            offset = end
        }
        #expect(incremental.value == referenceCRC(bytes))
    }
}
