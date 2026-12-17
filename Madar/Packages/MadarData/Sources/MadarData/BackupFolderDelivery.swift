import Foundation
import CryptoKit

/// Device-only permission and ownership metadata; never included in a data backup.
public struct BackupFolderConfiguration: Codable, Sendable {
    public var bookmark: Data
    public let ownerID: UUID
    public let folderName: String
    public var owned: [BackupFolderFile]
    public var lastCopiedAt: Date?
    public init(bookmark: Data, ownerID: UUID = UUID(), folderName: String) {
        self.bookmark = bookmark; self.ownerID = ownerID; self.folderName = folderName
        owned = []; lastCopiedAt = nil
    }
}
extension BackupFolderConfiguration {
    /// Hidden problem 5: a new phone (or a reinstall) sees the same iCloud Drive folder at another address, so the saved bookmark no longer
    /// resolves. Only names are kept: the owner id and the owned file names stay, and the folder they live in is found again from the
    /// current location instead of starting a second «Madar-…» folder that never rotates the first.
    public func rebound(to folder: URL) throws -> BackupFolderConfiguration {
        let fresh = try BackupFolderDelivery.select(folder)
        var result = BackupFolderConfiguration(bookmark: fresh.bookmark, ownerID: ownerID, folderName: fresh.folderName)
        result.owned = owned; result.lastCopiedAt = lastCopiedAt
        return result
    }
}
public struct BackupFolderFile: Codable, Sendable {
    public let id: UUID
    public let name: String
    public let sha256: String
    public let kind: BackupKind
    public let createdAt: Date
}
public struct BackupFolderResult: Sendable {
    public let configuration: BackupFolderConfiguration
    /// nil means this provider does not expose an iCloud upload result.
    public let uploadedToICloud: Bool?
    public let preservedChangedFiles: Int
}
public enum BackupFolderError: Error, Equatable { case invalidFolder, invalidSource, changedDestination }

/// Copies only coordinator-verified encrypted receipts. Local success remains valid
/// when a provider is unavailable; callers retain configuration and retry later.
public enum BackupFolderDelivery {
    public static func select(_ folder: URL) throws -> BackupFolderConfiguration {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isFileURL, values.isDirectory == true, values.isSymbolicLink != true else { throw BackupFolderError.invalidFolder }
        return try .init(bookmark: folder.bookmarkData(options: .minimalBookmark), folderName: folder.lastPathComponent)
    }

    public static func deliver(_ receipts: [BackupReceipt], from sourceDirectory: URL, to configuration: BackupFolderConfiguration,
                               now: Date = .now, retaining sourceHash: String? = nil) async throws -> BackupFolderResult {
        let task = Task.detached(priority: .utility) {
            try copy(receipts, from: sourceDirectory, to: configuration, now: now, retaining: sourceHash)
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    public static func uploadStatus(_ configuration: BackupFolderConfiguration) async -> Bool? {
        await Task.detached(priority: .utility) {
            guard let latest = configuration.owned.max(by: { $0.createdAt < $1.createdAt }),
                  latest.name == (latest.name as NSString).lastPathComponent else { return nil as Bool? }
            var stale = false
            guard let folder = try? URL(resolvingBookmarkData: configuration.bookmark, options: .withoutUI, bookmarkDataIsStale: &stale) else { return nil }
            let access = folder.startAccessingSecurityScopedResource(); defer { if access { folder.stopAccessingSecurityScopedResource() } }
            let file = folder.appendingPathComponent("Madar-" + configuration.ownerID.uuidString).appendingPathComponent(latest.name)
            return cloudStatus(file)
        }.value
    }

    /// Hidden problem fix: the folder (iCloud Drive) kept only the newest four automatic copies, so a problem noticed a week late had
    /// nothing older to restore from. Besides the newest four, keep the newest copy of each of the last 8 weeks and 12 months.
    static func historyToKeep(_ files: [BackupFolderFile], now: Date) -> Set<UUID> {
        var calendar = Calendar(identifier: .gregorian); calendar.firstWeekday = 7; calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var weeks: [Int: BackupFolderFile] = [:], months: [Int: BackupFolderFile] = [:]
        for file in files.sorted(by: { $0.createdAt > $1.createdAt }) where file.createdAt <= now {
            let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear, .year, .month], from: file.createdAt)
            let ageDays = now.timeIntervalSince(file.createdAt) / 86_400
            if ageDays <= 8 * 7 { let key = (c.yearForWeekOfYear ?? 0) * 100 + (c.weekOfYear ?? 0); if weeks[key] == nil { weeks[key] = file } }
            if ageDays <= 366 { let key = (c.year ?? 0) * 100 + (c.month ?? 0); if months[key] == nil { months[key] = file } }
        }
        return Set(weeks.values.map(\.id)).union(months.values.map(\.id))
    }

    private static func copy(_ receipts: [BackupReceipt], from sourceDirectory: URL, to configuration: BackupFolderConfiguration,
                             now: Date, retaining sourceHash: String?) throws -> BackupFolderResult {
        var result = configuration, stale = false
        let folder = try URL(resolvingBookmarkData: configuration.bookmark, options: .withoutUI, bookmarkDataIsStale: &stale)
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        if stale { result.bookmark = try folder.bookmarkData(options: .minimalBookmark) }
        let manager = FileManager.default
        let directory = folder.appendingPathComponent("Madar-" + configuration.ownerID.uuidString, isDirectory: true)
        if manager.fileExists(atPath: directory.path) {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw BackupFolderError.invalidFolder }
        } else { try manager.createDirectory(at: directory, withIntermediateDirectories: false) }
        var owned = Dictionary(configuration.owned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var lastFile: URL?
        var copiedAny = false
        for receipt in receipts.sorted(by: { $0.createdAt < $1.createdAt }) {
            try Task.checkCancellation()
            let source = receipt.fileURL, name = source.lastPathComponent
            guard source.isFileURL, source.deletingLastPathComponent().resolvingSymlinksInPath() == sourceDirectory.resolvingSymlinksInPath(),
                  (name.hasSuffix(".madarbackup") || name.hasSuffix(".madarbackupset")), name.contains(receipt.id.uuidString),
                  try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try encryptedHeader(at: source), try hash(source) == receipt.sha256 else { throw BackupFolderError.invalidSource }
            let target = directory.appendingPathComponent(name)
            var coordinationError: NSError?, copyError: Error?
            NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { coordinated in
                do {
                    if manager.fileExists(atPath: coordinated.path) {
                        guard try coordinated.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                              try hash(coordinated) == receipt.sha256 else { throw BackupFolderError.changedDestination }
                    } else {
                        let partial = coordinated.deletingLastPathComponent().appendingPathComponent(".Madar-" + UUID().uuidString + ".partial")
                        defer { try? manager.removeItem(at: partial) }
                        try manager.copyItem(at: source, to: partial)
                        guard try hash(partial) == receipt.sha256 else { throw BackupFolderError.invalidSource }
                        // moveItem refuses an existing target: never replace someone else's bytes.
                        try manager.moveItem(at: partial, to: coordinated)
                        copiedAny = true
                    }
                } catch { copyError = error }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
            if try deliverPool(of: source, from: sourceDirectory, to: directory) { copiedAny = true }
            owned[receipt.id] = .init(id: receipt.id, name: name, sha256: receipt.sha256, kind: receipt.kind, createdAt: receipt.createdAt)
            lastFile = target
        }
        // Rotation is independent for safety and ordinary backups. Manual exports are always kept.
        // All current receipts have been copied and verified before this starts.
        let active = Set(receipts.map(\.id))
        var preserved = 0
        let cutoffs = Dictionary(grouping: receipts, by: \.kind).compactMapValues { group -> Date? in
            guard let limit = group.first?.kind.retentionLimit, group.count >= limit else { return nil }
            return group.map(\.createdAt).min()
        }
        let history = historyToKeep(Array(owned.values.filter { $0.kind == .automatic }), now: now)
        for file in owned.values where !active.contains(file.id) && file.sha256 != sourceHash {
            guard let cutoff = cutoffs[file.kind], file.createdAt < cutoff, !history.contains(file.id) else { continue }
            guard file.name == (file.name as NSString).lastPathComponent, file.name.contains(file.id.uuidString), (file.name.hasSuffix(".madarbackup") || file.name.hasSuffix(".madarbackupset")) else { throw BackupFolderError.invalidSource }
            let target = directory.appendingPathComponent(file.name)
            if try !removeUnchanged(at: target, expectedHash: file.sha256) { preserved += 1; continue }
            owned.removeValue(forKey: file.id)
        }
        // Pool objects no remaining remote set names go too, after their grace; a doubt about any remote set deletes nothing.
        let remoteSets = ((try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "madarbackupset" }
        BackupPool.sweep(poolRoot: directory, setDirectories: remoteSets)
        result.owned = owned.values.sorted { $0.id.uuidString < $1.id.uuidString }
        if copiedAny || (result.lastCopiedAt == nil && !receipts.isEmpty) { result.lastCopiedAt = now }
        return .init(configuration: result,
                     uploadedToICloud: lastFile.flatMap(cloudStatus),
                     preservedChangedFiles: preserved)
    }

    /// File providers may replace bytes while relinquishing a file for deletion.
    /// Validate only inside the coordinated accessor, after that relinquishment.
    static func removeUnchanged(at target: URL, expectedHash: String, coordinator: NSFileCoordinator = NSFileCoordinator()) throws -> Bool {
        var coordinationError: NSError?, deletionError: Error?
        var removed = false
        coordinator.coordinate(writingItemAt: target, options: .forDeleting, error: &coordinationError) { coordinated in
            do {
                guard FileManager.default.fileExists(atPath: coordinated.path) else { removed = true; return }
                guard try coordinated.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { return }
                let currentHash: String
                do { currentHash = try hash(coordinated) }
                catch is CancellationError { throw CancellationError() }
                catch { return } // An unreadable or structurally changed package belongs to the provider now.
                guard currentHash == expectedHash else { return }
                try FileManager.default.removeItem(at: coordinated); removed = true
            } catch { deletionError = error }
        }
        if let coordinationError { throw coordinationError }
        if let deletionError { throw deletionError }
        return removed
    }

    /// Copies the pool objects a v3 set names that the destination does not have yet, by name and size (an existing object is never re-read:
    /// its name commits to its content, and a restore decrypts and checks it). Returns whether anything was copied.
    private static func deliverPool(of set: URL, from sourceDirectory: URL, to directory: URL) throws -> Bool {
        let manager = FileManager.default
        let listURL = set.appendingPathComponent(BackupPool.listName)
        guard manager.fileExists(atPath: listURL.path) else { return false }
        let list = try BackupPool.readList(at: listURL)
        var copied = false
        for name in list.names {
            try Task.checkCancellation()
            let from = BackupPool.objectURL(root: sourceDirectory, keyID: list.keyID, name: name)
            let to = BackupPool.objectURL(root: directory, keyID: list.keyID, name: name)
            guard let size = (try? manager.attributesOfItem(atPath: from.path))?[.size] as? NSNumber else { throw BackupFolderError.invalidSource }
            if let remote = (try? manager.attributesOfItem(atPath: to.path))?[.size] as? NSNumber { if remote == size { continue } else { throw BackupFolderError.changedDestination } }
            // Not downloaded on this phone but present in iCloud Drive: it is already there.
            if manager.fileExists(atPath: to.deletingLastPathComponent().appendingPathComponent("." + to.lastPathComponent + ".icloud").path) { continue }
            var coordinationError: NSError?, copyError: Error?
            NSFileCoordinator().coordinate(writingItemAt: to, options: .forReplacing, error: &coordinationError) { coordinated in
                do {
                    try manager.createDirectory(at: coordinated.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let partial = coordinated.deletingLastPathComponent().appendingPathComponent(".Madar-" + UUID().uuidString + ".partial")
                    defer { try? manager.removeItem(at: partial) }
                    try manager.copyItem(at: from, to: partial)
                    guard (try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ NSNumber(value: $0) }) == size else { throw BackupFolderError.invalidSource }
                    try manager.moveItem(at: partial, to: coordinated)
                    copied = true
                } catch { copyError = error }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
        }
        return copied
    }

    private static func cloudStatus(_ file: URL) -> Bool? {
        guard let files = try? BackupArtifact.artifactFiles(file) else { return nil }
        var uploaded = true
        for (_, child) in files {
            guard let values = try? child.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey]),
                  values.isUbiquitousItem == true, let complete = values.ubiquitousItemIsUploaded else { return nil }
            uploaded = uploaded && complete
        }
        // A v3 set is uploaded only when the pool objects it names are too.
        if let list = try? BackupPool.readList(at: file.appendingPathComponent(BackupPool.listName)) {
            let root = file.deletingLastPathComponent()
            for name in list.names.prefix(50_000) {
                let object = BackupPool.objectURL(root: root, keyID: list.keyID, name: name)
                guard let values = try? object.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey]),
                      values.isUbiquitousItem == true, let complete = values.ubiquitousItemIsUploaded else { return nil }
                uploaded = uploaded && complete
            }
        }
        return uploaded
    }
    private static func hash(_ file: URL) throws -> String { try BackupArtifact.fingerprint(file: file) }
    private static func encryptedHeader(at file: URL) throws -> Bool { try BackupArtifact.encryptedHeader(file: file) }
}
