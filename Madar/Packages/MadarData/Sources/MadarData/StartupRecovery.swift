import Foundation

/// Recovery when the store cannot be opened (T03). Everything here works without a session: it only reads the
/// backup folder and the pre-migration copies, and it never deletes the store that failed to open.
public enum StartupRecovery {
    public struct Candidate: Equatable, Sendable, Identifiable {
        public enum Source: String, Sendable { case manual, automatic, safety, preMigration }
        public let url: URL, date: Date, bytes: Int64, source: Source
        public var id: String { url.path }
    }

    /// Automatic and manual backups from the catalogue, then folders kept before a migration. Newest first.
    public static func candidates(groupDirectory: URL) -> [Candidate] {
        let fm = FileManager.default
        var result: [Candidate] = []
        let backups = groupDirectory.appendingPathComponent("Backups", isDirectory: true)
        let catalogURL = backups.appendingPathComponent("BackupCatalog.json")
        if let data = try? Data(contentsOf: catalogURL), let receipts = try? JSONDecoder().decode([BackupReceipt].self, from: data) {
            for receipt in receipts {
                // The container path can change between launches, so the file is found again by its name.
                let url = backups.appendingPathComponent(receipt.fileURL.lastPathComponent)
                guard fm.fileExists(atPath: url.path) else { continue }
                let source: Candidate.Source = switch receipt.kind {
                case .manual: .manual
                case .automatic: .automatic
                case .safety: .safety
                }
                result.append(.init(url: url, date: receipt.createdAt, bytes: size(of: url), source: source))
            }
        }
        // A missing or damaged catalogue must not hide backups that are still on disk: unlisted files are found by their extension.
        let listed = Set(result.map(\.url.lastPathComponent))
        for url in (try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        where ["madarbackup", "madarbackupset"].contains(url.pathExtension) && !listed.contains(url.lastPathComponent) {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            result.append(.init(url: url, date: date, bytes: size(of: url), source: .automatic))
        }
        for folder in (try? MadarContainerFactory.preMigrationBackups(in: groupDirectory)) ?? [] {
            let date = (try? fm.attributesOfItem(atPath: folder.path)[.modificationDate] as? Date) ?? .distantPast
            result.append(.init(url: folder, date: date, bytes: size(of: folder), source: .preMigration))
        }
        return result.sorted { $0.date > $1.date }
    }

    /// Moves the unreadable store next to itself (never deletes it) so a clean store can open and a backup be restored.
    @discardableResult public static func setAsideStore(groupDirectory: URL, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        let root = groupDirectory.appendingPathComponent("ManagedData", isDirectory: true)
        guard fm.fileExists(atPath: root.path) else { throw DataError.invalidValue("no store to set aside") }
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
        let target = groupDirectory.appendingPathComponent("ManagedData.unreadable-\(stamp)", isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else { throw DataError.invalidValue("recovery folder exists") }
        try fm.moveItem(at: root, to: target)
        return target
    }

    /// Puts the set-aside store back, used when the clean store also fails to open.
    public static func putBack(_ setAside: URL, groupDirectory: URL) throws {
        let fm = FileManager.default
        let root = groupDirectory.appendingPathComponent("ManagedData", isDirectory: true)
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) } // only the empty replacement that just failed
        try fm.moveItem(at: setAside, to: root)
    }

    /// Stores that were set aside («ManagedData.unreadable-…»), newest first: a phone that started fresh keeps them until the owner decides.
    public static func asideStores(groupDirectory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: groupDirectory.path)) ?? []
        return names.filter { $0.hasPrefix("ManagedData.unreadable-") }.sorted(by: >).map { groupDirectory.appendingPathComponent($0, isDirectory: true) }
    }

    /// Hidden problem 11: brings a set-aside store back as the store. The store now in place is moved beside it
    /// («ManagedData.replaced-…»), never deleted, so either side can be put back again.
    @discardableResult public static func restoreAside(_ setAside: URL, groupDirectory: URL, now: Date = Date()) throws -> URL? {
        let fm = FileManager.default
        guard setAside.deletingLastPathComponent().standardizedFileURL == groupDirectory.standardizedFileURL, fm.fileExists(atPath: setAside.path) else {
            throw DataError.invalidValue("no set-aside store to restore")
        }
        let root = groupDirectory.appendingPathComponent("ManagedData", isDirectory: true)
        var replaced: URL?
        if fm.fileExists(atPath: root.path) {
            let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "")
            let target = groupDirectory.appendingPathComponent("ManagedData.replaced-\(stamp)", isDirectory: true)
            guard !fm.fileExists(atPath: target.path) else { throw DataError.invalidValue("recovery folder exists") }
            try fm.moveItem(at: root, to: target); replaced = target
        }
        try fm.moveItem(at: setAside, to: root)
        return replaced
    }

    private static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue { return ((try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0 }
        let files = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { (try? ($0 as? URL)?.resourceValues(forKeys: [.fileSizeKey]))??.fileSize } ?? []
        return files.reduce(0) { $0 + Int64($1) }
    }
}
