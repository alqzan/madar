import Foundation
import Compression
import CryptoKit

/// A failed read from the underlying file (not a malformed archive). Always thrown, never a crash.
public struct ZIPIOError: Error, Equatable, Sendable {
    public let code: Int32
    public init(code: Int32) { self.code = code }
}

/// Random access to an archive's bytes. `read` may return fewer bytes only at end of file; it throws on I/O error.
public protocol ZIPRandomAccessSource: Sendable {
    var size: Int { get }
    func read(offset: Int, length: Int) throws -> Data
}

/// Reads an archive in place with `pread(2)`. The file is never memory-mapped or copied.
public final class FileZIPSource: ZIPRandomAccessSource {
    public let size: Int
    private let descriptor: Int32

    public init(url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw ZIPIOError(code: errno) }
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            let code = errno
            close(fd)
            throw ZIPIOError(code: code)
        }
        guard info.st_size >= 0, let total = Int(exactly: info.st_size) else {
            close(fd)
            throw ZIPReaderError.corrupt
        }
        descriptor = fd
        size = total
    }

    deinit { close(descriptor) }

    public func read(offset: Int, length: Int) throws -> Data {
        guard offset >= 0, length >= 0 else { throw ZIPReaderError.corrupt }
        if length == 0 { return Data() }
        var out = Data(count: length)
        var done = 0
        try out.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            while done < length {
                let n = pread(descriptor, base + done, length - done, off_t(offset + done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw ZIPIOError(code: errno)
                }
                if n == 0 { break }
                done += n
            }
        }
        if done < length { out.removeSubrange(done..<length) }
        return out
    }
}

/// Random-access ZIP reader for archives far larger than memory. Sizes come only from the central directory.
/// Members are streamed one chunk at a time; nothing holds a whole member unless `read(_:maxBytes:)` is called.
public struct StreamingZIPArchive: Sendable {
    public struct Member: Equatable, Sendable {
        public let path: String
        /// Uncompressed size from the central directory.
        public let size: Int
        public let compressedSize: Int
        public let method: UInt16
        public let crc: UInt32
        public let localOffset: Int
        public let flags: UInt16
        public let externalAttributes: UInt32
        public let isSymbolicLink: Bool
        public var isEncrypted: Bool { flags & (0x0001 | 0x0040 | 0x2000) != 0 }
        public var isDirectory: Bool { path.hasSuffix("/") }
    }

    private let source: ZIPRandomAccessSource
    public let members: [Member]
    /// "cd-sha256:" + hex(SHA-256(UInt64 big-endian file size || central directory || ZIP64 end records if present || EOCD record)).
    /// Cheap provenance: it never reads member data.
    public let fileHash: String
    private let index: [String: Int]

    public init(source: ZIPRandomAccessSource, maxCentralDirectoryBytes: Int = 256 * 1024 * 1024) throws {
        let total = source.size
        guard total >= 22 else { throw ZIPReaderError.notZIP }
        // The EOCD record sits in the last 22 + 65_535 bytes (the longest possible comment).
        let window = min(total, 22 + 65_535)
        let tail = try Self.bytes(source, offset: total - window, length: window)
        var eocd = -1
        var cursor = tail.count - 22
        while cursor >= 0 {
            if Self.u32(tail, cursor) == 0x06054b50 { eocd = cursor; break }
            cursor -= 1
        }
        guard eocd >= 0 else { throw ZIPReaderError.notZIP }
        let eocdAbsolute = total - window + eocd
        var count = Int(Self.u16(tail, eocd + 10))
        var centralSize = Int(Self.u32(tail, eocd + 12))
        var centralOffset = Int(Self.u32(tail, eocd + 16))
        var zip64Records: [UInt8] = []
        if count == 0xFFFF || centralSize == 0xFFFF_FFFF || centralOffset == 0xFFFF_FFFF {
            let locatorAt = eocdAbsolute - 20
            guard locatorAt >= 0 else { throw ZIPReaderError.corrupt }
            let locator = try Self.bytes(source, offset: locatorAt, length: 20)
            guard Self.u32(locator, 0) == 0x07064b50,
                  let recordAt = Int(exactly: Self.u64(locator, 8)), recordAt >= 0, recordAt <= total - 56 else {
                throw ZIPReaderError.corrupt
            }
            let record = try Self.bytes(source, offset: recordAt, length: 56)
            guard Self.u32(record, 0) == 0x06064b50 else { throw ZIPReaderError.corrupt }
            guard let c = Int(exactly: Self.u64(record, 32)), let cs = Int(exactly: Self.u64(record, 40)),
                  let co = Int(exactly: Self.u64(record, 48)) else { throw ZIPReaderError.corrupt }
            count = c; centralSize = cs; centralOffset = co
            zip64Records = record + locator
        }
        guard count >= 0, count < 1_000_000, centralOffset >= 0, centralOffset <= total,
              centralSize >= 0, centralSize <= total - centralOffset, centralSize <= maxCentralDirectoryBytes else {
            throw ZIPReaderError.corrupt
        }
        let cd = try Self.bytes(source, offset: centralOffset, length: centralSize)

        var hasher = SHA256()
        withUnsafeBytes(of: UInt64(total).bigEndian) { hasher.update(bufferPointer: $0) }
        cd.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        zip64Records.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        Array(tail[eocd..<eocd + 22]).withUnsafeBytes { hasher.update(bufferPointer: $0) }
        fileHash = "cd-sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()

        var parsed: [Member] = []
        parsed.reserveCapacity(count)
        var seen = Set<String>()
        var at = 0
        for _ in 0..<count {
            guard at >= 0, at <= cd.count - 46, Self.u32(cd, at) == 0x02014b50 else { throw ZIPReaderError.corrupt }
            let madeBy = Self.u16(cd, at + 4)
            let flags = Self.u16(cd, at + 8), method = Self.u16(cd, at + 10), crc = Self.u32(cd, at + 16)
            let externalAttributes = Self.u32(cd, at + 38)
            var compressed = Int(Self.u32(cd, at + 20)), size = Int(Self.u32(cd, at + 24))
            let nameLength = Int(Self.u16(cd, at + 28)), extraLength = Int(Self.u16(cd, at + 30))
            let commentLength = Int(Self.u16(cd, at + 32))
            var offset = Int(Self.u32(cd, at + 42))
            let nameStart = at + 46
            guard nameStart <= cd.count, nameLength + extraLength + commentLength <= cd.count - nameStart else {
                throw ZIPReaderError.corrupt
            }
            let path = Self.name(cd, nameStart, nameLength)
            // ZIP64 extended information: only the fields saturated in the fixed record are present, in this order.
            var extra = nameStart + nameLength
            let extraEnd = extra + extraLength
            while extra + 4 <= extraEnd {
                let tag = Self.u16(cd, extra), length = Int(Self.u16(cd, extra + 2))
                let blockEnd = min(extra + 4 + length, extraEnd)
                if tag == 0x0001 {
                    var field = extra + 4
                    if size == 0xFFFF_FFFF, field + 8 <= blockEnd {
                        guard let v = Int(exactly: Self.u64(cd, field)) else { throw ZIPReaderError.corrupt }
                        size = v; field += 8
                    }
                    if compressed == 0xFFFF_FFFF, field + 8 <= blockEnd {
                        guard let v = Int(exactly: Self.u64(cd, field)) else { throw ZIPReaderError.corrupt }
                        compressed = v; field += 8
                    }
                    if offset == 0xFFFF_FFFF, field + 8 <= blockEnd {
                        guard let v = Int(exactly: Self.u64(cd, field)) else { throw ZIPReaderError.corrupt }
                        offset = v
                    }
                }
                extra += 4 + length
            }
            at = extraEnd + commentLength
            guard ZIPReader.safe(path) else { throw ZIPReaderError.unsafePath }
            guard size >= 0, compressed >= 0, offset >= 0, offset < total, seen.insert(path).inserted else {
                throw ZIPReaderError.corrupt
            }
            let host = madeBy >> 8
            let unixMode = UInt16((externalAttributes >> 16) & 0xFFFF)
            let isSymbolicLink = (host == 3 || host == 19) && unixMode & 0xF000 == 0xA000
            parsed.append(Member(path: path, size: size, compressedSize: compressed, method: method, crc: crc,
                                 localOffset: offset, flags: flags, externalAttributes: externalAttributes,
                                 isSymbolicLink: isSymbolicLink))
        }
        self.source = source
        self.members = parsed
        self.index = Dictionary(uniqueKeysWithValues: parsed.enumerated().map { ($1.path, $0) })
    }

    public func member(named path: String) -> Member? { index[path].map { members[$0] } }

    /// Streams one member's uncompressed bytes to `sink` in chunks of at most `chunkSize`.
    /// Throws before passing on bytes that would exceed the declared size. CRC-32 is verified after the last chunk,
    /// so a caller that writes chunks must discard its partial output when this throws.
    @discardableResult
    public func stream(_ member: Member, chunkSize: Int = 1 << 20, sink: (Data) throws -> Void) throws -> Int {
        try pump(member, chunkSize: chunkSize, sink)
    }

    /// Writes one member to a new file (never overwrites: O_EXCL) and returns its size and SHA-256.
    /// On failure the partial file is removed.
    public func extract(_ member: Member, to url: URL, chunkSize: Int = 1 << 20) throws -> (bytes: Int, sha256: String) {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw ZIPIOError(code: errno) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var hasher = SHA256()
        do {
            let produced = try pump(member, chunkSize: chunkSize) { chunk in
                hasher.update(data: chunk)
                try handle.write(contentsOf: chunk)
            }
            try handle.close()
            return (produced, hasher.finalize().map { String(format: "%02x", $0) }.joined())
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Reads a small member fully into memory. Refuses anything above `maxBytes` before reading it.
    public func read(_ member: Member, maxBytes: Int = 150 * 1024 * 1024) throws -> Data {
        guard member.size <= maxBytes else { throw ZIPReaderError.tooLarge }
        var out = Data()
        out.reserveCapacity(member.size)
        _ = try pump(member, chunkSize: 1 << 20) { out.append($0) }
        return out
    }

    // MARK: - Streaming core

    private func pump(_ member: Member, chunkSize: Int, _ body: (Data) throws -> Void) throws -> Int {
        guard !member.isEncrypted else { throw ZIPReaderError.encrypted }
        guard member.method == 0 || member.method == 8 else { throw ZIPReaderError.unsupportedMethod(member.method) }
        let chunk = max(1, chunkSize)
        let dataStart = try localDataStart(member)
        var crc = StreamingCRC32()
        var produced = 0
        func accept(_ piece: Data) throws {
            guard produced + piece.count <= member.size else { throw ZIPReaderError.corrupt }
            crc.update(piece)
            produced += piece.count
            try body(piece)
        }

        if member.method == 0 {
            guard member.compressedSize == member.size else { throw ZIPReaderError.corrupt }
            var offset = dataStart
            var remaining = member.size
            while remaining > 0 {
                try Self.checkCancellation()
                let n = min(chunk, remaining)
                let piece = try source.read(offset: offset, length: n)
                guard piece.count == n else { throw ZIPReaderError.corrupt }
                try accept(piece)
                offset += n
                remaining -= n
            }
        } else {
            try inflate(member, dataStart: dataStart, chunk: chunk, accept)
        }
        guard produced == member.size else { throw ZIPReaderError.corrupt }
        guard crc.value == member.crc else { throw ZIPReaderError.checksum }
        return produced
    }

    /// Raw DEFLATE through Compression, one input block and one output chunk at a time.
    private func inflate(_ member: Member, dataStart: Int, chunk: Int, _ accept: (Data) throws -> Void) throws {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZIPReaderError.corrupt
        }
        defer { compression_stream_destroy(stream) }
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { out.deallocate() }

        var inputOffset = 0
        var ended = false
        while !ended {
            try Self.checkCancellation()
            let remainingIn = member.compressedSize - inputOffset
            let blockLength = min(chunk, max(0, remainingIn))
            let block = try source.read(offset: dataStart + inputOffset, length: blockLength)
            guard block.count == blockLength else { throw ZIPReaderError.corrupt }
            inputOffset += blockLength
            let lastBlock = inputOffset >= member.compressedSize
            let flags: Int32 = lastBlock ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            try block.withUnsafeBytes { raw in
                stream.pointee.src_ptr = (raw.baseAddress ?? UnsafeRawPointer(out)).assumingMemoryBound(to: UInt8.self)
                stream.pointee.src_size = raw.count
                while true {
                    let sourceBefore = stream.pointee.src_size
                    stream.pointee.dst_ptr = out
                    stream.pointee.dst_size = chunk
                    let status = compression_stream_process(stream, flags)
                    let produce = chunk - stream.pointee.dst_size
                    if produce > 0 { try accept(Data(bytes: out, count: produce)) }
                    if status == COMPRESSION_STATUS_END { ended = true; break }
                    guard status == COMPRESSION_STATUS_OK else { throw ZIPReaderError.corrupt }
                    // Output not full and nothing produced: the decoder needs more input, or it has stalled.
                    // Apple's decoder can hold output internally after consuming all input, so keep calling while it produces.
                    if stream.pointee.dst_size > 0 && produce == 0 {
                        if stream.pointee.src_size == 0 { break }
                        if stream.pointee.src_size == sourceBefore { throw ZIPReaderError.corrupt }
                    }
                }
            }
            if lastBlock && !ended { throw ZIPReaderError.corrupt }
        }
    }

    /// Checks the 30-byte local header and returns where the member's data begins.
    private func localDataStart(_ member: Member) throws -> Int {
        let head = try Self.bytes(source, offset: member.localOffset, length: 30)
        guard Self.u32(head, 0) == 0x04034b50 else { throw ZIPReaderError.corrupt }
        let localFlags = Self.u16(head, 6), localMethod = Self.u16(head, 8)
        let nameLength = Int(Self.u16(head, 26)), extraLength = Int(Self.u16(head, 28))
        guard localFlags == member.flags, localMethod == member.method else { throw ZIPReaderError.corrupt }
        let variable = try Self.bytes(source, offset: member.localOffset + 30, length: nameLength + extraLength)
        guard Self.name(variable, 0, nameLength) == member.path else { throw ZIPReaderError.corrupt }
        return member.localOffset + 30 + nameLength + extraLength
    }

    private static func checkCancellation() throws {
        if Task.isCancelled { throw CancellationError() }
    }

    // MARK: - Byte helpers

    private static func bytes(_ source: ZIPRandomAccessSource, offset: Int, length: Int) throws -> [UInt8] {
        let data = try source.read(offset: offset, length: length)
        guard data.count == length else { throw ZIPReaderError.corrupt }
        return [UInt8](data)
    }

    private static func name(_ bytes: [UInt8], _ start: Int, _ length: Int) -> String {
        let slice = Array(bytes[start..<start + length])
        return String(bytes: slice, encoding: .utf8) ?? String(bytes: slice, encoding: .isoLatin1) ?? ""
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 {
        guard i >= 0, i + 2 <= b.count else { return 0 }
        return UInt16(b[i]) | UInt16(b[i + 1]) << 8
    }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        guard i >= 0, i + 4 <= b.count else { return 0 }
        return (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * $1) }
    }
    private static func u64(_ b: [UInt8], _ i: Int) -> UInt64 {
        guard i >= 0, i + 8 <= b.count else { return 0 }
        return (0..<8).reduce(0) { $0 | UInt64(b[i + $1]) << (8 * $1) }
    }
}

/// CRC-32 (IEEE) with slice-by-8 tables, incremental so a member can be checked while it streams.
struct StreamingCRC32 {
    private static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 8 * 256)
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
            t[n] = c
        }
        for n in 0..<256 {
            for k in 1..<8 {
                let previous = t[(k - 1) * 256 + n]
                t[k * 256 + n] = (previous >> 8) ^ t[Int(previous & 0xFF)]
            }
        }
        return t
    }()

    private var state: UInt32 = 0xFFFF_FFFF

    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func update(_ data: Data) {
        var c = state
        Self.table.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { raw in
                let n = raw.count
                var i = 0
                while i + 8 <= n {
                    let word = UInt32(raw[i]) | UInt32(raw[i + 1]) << 8 | UInt32(raw[i + 2]) << 16 | UInt32(raw[i + 3]) << 24
                    let x = c ^ word
                    c = t[7 * 256 + Int(x & 0xFF)]
                        ^ t[6 * 256 + Int((x >> 8) & 0xFF)]
                        ^ t[5 * 256 + Int((x >> 16) & 0xFF)]
                        ^ t[4 * 256 + Int(x >> 24)]
                    c ^= t[3 * 256 + Int(raw[i + 4])]
                        ^ t[2 * 256 + Int(raw[i + 5])]
                        ^ t[256 + Int(raw[i + 6])]
                        ^ t[Int(raw[i + 7])]
                    i += 8
                }
                while i < n {
                    c = t[Int((c ^ UInt32(raw[i])) & 0xFF)] ^ (c >> 8)
                    i += 1
                }
            }
        }
        state = c
    }
}
