import Foundation

/// Plain, open diary bundles. Reuses the bounded ZIP writer without exporting the store.
public enum DiaryExportArchive {
    public static func encode(_ files: [String: Data]) throws -> Data { try PortableZIP.encode(files) }
    public static func files(_ data: Data) throws -> [String: Data] { try PortableZIP.decode(data) }
}

/// Hidden problem 4: a diary export written entry by entry. Each file is handed over, written and released before the next, so a year of
/// photos is never held in memory at once (the in-memory `encode` kept every byte and its copy). Stored (uncompressed), same layout as `encode`,
/// so `files(_:)` reads it back. Entries over 4 GB or more than 65 534 files are refused rather than written in a form older readers misread.
public final class StreamingZIPWriter {
    private let handle: FileHandle
    private var entries: [(path: String, size: Int, crc: UInt32, offset: Int)] = []
    private var paths = Set<String>()
    private var written = 0
    public private(set) var finished = false
    public init(url: URL, protection: FileProtectionType = .complete) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: protection])
        handle = try FileHandle(forWritingTo: url)
    }
    /// A path that was already added is skipped (the same photo twice); returns whether the bytes were written.
    @discardableResult public func add(_ path: String, _ bytes: Data) throws -> Bool {
        guard !finished, PortableZIP.safe(path) else { throw DataError.invalidBackup }
        guard paths.insert(path).inserted else { return false }
        let name = Data(path.utf8)
        guard entries.count < 65_534, name.count <= 65_535, bytes.count < 0xFFFF_FFFF, written <= 0xFFFF_FFFF - bytes.count - name.count - 30 else { throw DataError.invalidBackup }
        let crc = PortableZIP.crc32(bytes)
        var header = PortableZIP.le(0x04034b50, 4) + PortableZIP.le(20, 2) + PortableZIP.le(0x800, 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(33, 2)
        header += PortableZIP.le(UInt64(crc), 4) + PortableZIP.le(UInt64(bytes.count), 4) + PortableZIP.le(UInt64(bytes.count), 4)
        header += PortableZIP.le(UInt64(name.count), 2) + PortableZIP.le(0, 2) + name
        try handle.write(contentsOf: header); try handle.write(contentsOf: bytes)
        entries.append((path, bytes.count, crc, written)); written += header.count + bytes.count
        return true
    }
    public func finish() throws {
        guard !finished else { return }
        var central = Data()
        var centralSize = 0
        for entry in entries {
            let name = Data(entry.path.utf8)
            central += PortableZIP.le(0x02014b50, 4) + PortableZIP.le(20, 2) + PortableZIP.le(20, 2) + PortableZIP.le(0x800, 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(33, 2)
            central += PortableZIP.le(UInt64(entry.crc), 4) + PortableZIP.le(UInt64(entry.size), 4) + PortableZIP.le(UInt64(entry.size), 4)
            central += PortableZIP.le(UInt64(name.count), 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(0, 4) + PortableZIP.le(UInt64(entry.offset), 4) + name
        }
        centralSize = central.count
        central += PortableZIP.le(0x06054b50, 4) + PortableZIP.le(0, 2) + PortableZIP.le(0, 2) + PortableZIP.le(UInt64(entries.count), 2) + PortableZIP.le(UInt64(entries.count), 2)
        central += PortableZIP.le(UInt64(centralSize), 4) + PortableZIP.le(UInt64(written), 4) + PortableZIP.le(0, 2)
        try handle.write(contentsOf: central); try handle.synchronize(); try handle.close(); finished = true
    }
    deinit { if !finished { try? handle.close() } }
}
