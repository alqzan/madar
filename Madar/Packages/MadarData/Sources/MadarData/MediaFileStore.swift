import Foundation
import CryptoKit
import Darwin

/// The media file store (owner 3 Dec 2026, schema V20). Every medium the diary holds from now on is one immutable file named by the
/// SHA-256 of its bytes, kept beside the store at `ManagedData/MediaFiles/<first two hex>/<sha256>`.
/// - Files are shared by every store generation, so a restore or a migration never copies them.
/// - A file is written to `Incoming/`, flushed, then renamed into place: a reader never sees half a file.
/// - Nothing here knows about rows. `sweep` deletes only files no live row names, after a seven-day grace.
public final class MediaFileStore: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    /// Hashes a writer found already stored and is about to name from a row. The next sweep treats them as live (and forgets their old
    /// «unnamed» date), so a file whose grace was nearly over is not deleted between the writer's check and its row's save.
    private var claimed = Set<String>()
    private var requested = Set<String>()
    private var cloudTier: MediaCloudTier?
    /// One upload at a time, behind the writers: a big import adopts thousands of files and must not open thousands of copies at once.
    private let uploadQueue = DispatchQueue(label: "madar.media.cloud-upload", qos: .utility)
    /// Returns when every upload started so far has finished (tests, and the end of an import).
    public func waitForCloudUploads() { uploadQueue.sync {} }
    public init(root: URL) { self.root = root }

    /// The shared iCloud Drive copy (see `MediaCloudTier`), or nil while sync is off. Every file adopted afterwards is also uploaded there.
    public var cloud: MediaCloudTier? {
        get { lock.lock(); defer { lock.unlock() }; return cloudTier }
        set { lock.lock(); cloudTier = newValue; lock.unlock() }
    }
    func markRequested(_ sha256: String) -> Bool { lock.lock(); defer { lock.unlock() }; return requested.insert(sha256).inserted }
    func clearRequested(_ sha256: String) { lock.lock(); requested.remove(sha256); lock.unlock() }

    // MARK: Process-wide store for the readers inside the app

    private static let sharedLock = NSLock()
    nonisolated(unsafe) private static var sharedStore: MediaFileStore?
    /// The app sets this once at launch. Package code and tests pass a store explicitly and never read this.
    public static var shared: MediaFileStore? {
        get { sharedLock.lock(); defer { sharedLock.unlock() }; return sharedStore }
        set { sharedLock.lock(); defer { sharedLock.unlock() }; sharedStore = newValue }
    }

    // MARK: Layout

    public static func isValidHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }
    public func url(sha256: String) -> URL {
        root.appendingPathComponent(String(sha256.prefix(2)), isDirectory: true).appendingPathComponent(sha256)
    }
    var incomingDirectory: URL { root.appendingPathComponent("Incoming", isDirectory: true) }
    var ledgerURL: URL { root.appendingPathComponent("Ledger.json") }

    /// Size of the stored file, or nil when it is absent.
    public func size(sha256: String) -> Int? {
        guard Self.isValidHash(sha256),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url(sha256: sha256).path),
              let size = attributes[.size] as? NSNumber else { return nil }
        return size.intValue
    }
    public func exists(sha256: String, size expected: Int? = nil) -> Bool {
        guard let size = size(sha256: sha256) else { return false }
        return expected.map { $0 == size } ?? true
    }

    // MARK: Writing

    /// Whether the file is stored; if so it is claimed against the next sweep, atomically with the check.
    private func claimExisting(_ sha256: String, size: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard exists(sha256: sha256, size: size) else { return false }
        claimed.insert(sha256); return true
    }

    /// A fresh path inside `Incoming/` for a writer to fill, then hand to `adopt`.
    public func newIncomingURL() throws -> URL {
        try FileManager.default.createDirectory(at: incomingDirectory, withIntermediateDirectories: true)
        return incomingDirectory.appendingPathComponent(UUID().uuidString)
    }

    /// Moves a finished file into place under its hash. The caller has already computed `sha256` and `size` over the same bytes; this
    /// checks the size again (a cheap guard against a torn write) but does not re-hash. An existing file with that hash wins and the
    /// incoming copy is dropped, so two media with equal bytes share one file.
    public func adopt(incoming: URL, sha256: String, size: Int) throws {
        guard Self.isValidHash(sha256) else { throw DataError.invalidValue("media hash") }
        let attributes = try FileManager.default.attributesOfItem(atPath: incoming.path)
        guard (attributes[.size] as? NSNumber)?.intValue == size else { try? FileManager.default.removeItem(at: incoming); throw DataError.invalidValue("media size") }
        let destination = url(sha256: sha256)
        lock.lock(); defer { lock.unlock() }
        if exists(sha256: sha256, size: size) { claimed.insert(sha256); try? FileManager.default.removeItem(at: incoming); return }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        Self.flush(incoming)
        if FileManager.default.fileExists(atPath: destination.path) { try? FileManager.default.removeItem(at: destination) }   // wrong-size leftover
        guard rename(incoming.path, destination.path) == 0 else { try? FileManager.default.removeItem(at: incoming); throw DataError.invalidValue("media store") }
        Self.protect(destination)
        let fd = open(destination.deletingLastPathComponent().path, O_RDONLY); if fd >= 0 { _ = fsync(fd); close(fd) }
        if let tier = cloudTier {
            uploadQueue.async { try? tier.upload(sha256: sha256, size: size, from: destination) }
        }
    }

    /// Stores in-memory bytes (a camera photo, a recording) and returns their identity.
    @discardableResult public func ingest(data: Data) throws -> (sha256: String, size: Int) {
        let hash = Self.hex(SHA256.hash(data: data))
        if claimExisting(hash, size: data.count) { return (hash, data.count) }
        let incoming = try newIncomingURL()
        guard FileManager.default.createFile(atPath: incoming.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw DataError.invalidValue("media store") }
        let handle = try FileHandle(forWritingTo: incoming)
        do { try handle.write(contentsOf: data); try handle.synchronize(); try handle.close() } catch { try? handle.close(); try? FileManager.default.removeItem(at: incoming); throw error }
        try adopt(incoming: incoming, sha256: hash, size: data.count)
        return (hash, data.count)
    }

    /// Stores a file already on disk. `move: true` consumes the source (same volume rename, no copy); otherwise it is copied.
    @discardableResult public func ingest(fileAt source: URL, move: Bool) throws -> (sha256: String, size: Int) {
        let (hash, size) = try Self.hashFile(at: source)
        if claimExisting(hash, size: size) { if move { try? FileManager.default.removeItem(at: source) }; return (hash, size) }
        let incoming = try newIncomingURL()
        if move, rename(source.path, incoming.path) == 0 {} else { try FileManager.default.copyItem(at: source, to: incoming); if move { try? FileManager.default.removeItem(at: source) } }
        try adopt(incoming: incoming, sha256: hash, size: size)
        return (hash, size)
    }

    // MARK: Reading

    public func read(sha256: String) throws -> Data {
        guard Self.isValidHash(sha256) else { throw DataError.invalidValue("media hash") }
        return try Data(contentsOf: url(sha256: sha256), options: .mappedIfSafe)
    }
    public func remove(sha256: String) {
        guard Self.isValidHash(sha256) else { return }
        try? FileManager.default.removeItem(at: url(sha256: sha256))
    }

    /// Every stored file: hash, size and modification date. Skips `Incoming/` and anything not named like a hash.
    public func allFiles() -> [(sha256: String, size: Int, modified: Date)] {
        let fm = FileManager.default
        guard let buckets = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var files: [(String, Int, Date)] = []
        for bucket in buckets where bucket.lastPathComponent.utf8.count == 2 {
            guard let names = try? fm.contentsOfDirectory(at: bucket, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            for file in names where Self.isValidHash(file.lastPathComponent) {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                files.append((file.lastPathComponent, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast))
            }
        }
        return files
    }
    public func totalBytes() -> Int { allFiles().reduce(0) { $0 + $1.size } }

    // MARK: Garbage collection

    public struct Ledger: Codable, Equatable, Sendable { public var lastSeen: [String: Double] = [:] }
    public struct SweepResult: Equatable, Sendable { public var removed: [String]; public var kept: Int; public var graceStarted: Int }
    /// A file stays while any live row names it. A file no live row names is not deleted until it has gone unnamed for `grace`
    /// (seven days: well past the 600 s undo window and the 24 h generation prune), counted from the first sweep that saw it unnamed.
    /// Run only while no import, backup or restore is in flight; the caller guarantees that.
    @discardableResult public func sweep(live: Set<String>, now: Date = Date(), grace: TimeInterval = 7 * 86_400) -> SweepResult {
        lock.lock(); defer { lock.unlock() }
        let live = live.union(claimed); claimed.removeAll()
        var ledger = (try? JSONDecoder().decode(Ledger.self, from: Data(contentsOf: ledgerURL))) ?? Ledger()
        var removed: [String] = []; var graceStarted = 0
        var present = Set<String>()
        for file in allFiles() {
            present.insert(file.sha256)
            if live.contains(file.sha256) { ledger.lastSeen[file.sha256] = now.timeIntervalSince1970; continue }
            if let seen = ledger.lastSeen[file.sha256] {
                if now.timeIntervalSince1970 - seen >= grace { try? FileManager.default.removeItem(at: url(sha256: file.sha256)); ledger.lastSeen[file.sha256] = nil; removed.append(file.sha256) }
            } else { ledger.lastSeen[file.sha256] = now.timeIntervalSince1970; graceStarted += 1 }
        }
        for key in ledger.lastSeen.keys where !present.contains(key) { ledger.lastSeen[key] = nil }
        try? DurableFiles.encode(ledger, to: ledgerURL)
        // Half-written files older than a day belong to a crashed run.
        if let stale = try? FileManager.default.contentsOfDirectory(at: incomingDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for file in stale where (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).flatMap({ now.timeIntervalSince($0) > 86_400 }) ?? false { try? FileManager.default.removeItem(at: file) }
        }
        return SweepResult(removed: removed, kept: present.count - removed.count, graceStarted: graceStarted)
    }

    // MARK: Helpers

    public static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
    /// SHA-256 and size of a file, read in 1 MiB steps.
    public static func hashFile(at url: URL) throws -> (sha256: String, size: Int) {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hasher = SHA256(); var total = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk); total += chunk.count }
        return (hex(hasher.finalize()), total)
    }
    static func flush(_ url: URL) {
        let fd = open(url.path, O_RDONLY); guard fd >= 0 else { return }
        if fcntl(fd, F_FULLFSYNC) != 0 { _ = fsync(fd) }
        close(fd)
    }
    static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }
}
