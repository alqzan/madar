import Foundation

/// The shared copy of the media files, in the app's iCloud Drive folder (owner 6 Dec 2026: Day One's 92 GB goes from the Mac to the iPhone,
/// and the iPhone downloads a file when it is opened). The CloudKit mirror carries rows only; a file-backed `Media` row has `data == nil`.
///
/// - Same layout as `MediaFileStore`: `<root>/<first two hex>/<sha256>`. A file is named by its own hash and never changes, so two devices
///   can never disagree about it and there is nothing to merge.
/// - A device uploads what it adopts and downloads what it opens. **It never deletes anything here**: a local sweep, an undo or a
///   removed row leaves the shared file alone (a deletion that arrives through sync is a later, separately reviewed step).
/// - A file that iCloud Drive lists but has not downloaded is `.inCloud`: present, not lost.
public final class MediaCloudTier: @unchecked Sendable {
    public enum State: Equatable, Sendable { case absent, inCloud, downloaded }

    public let root: URL
    public init(root: URL) { self.root = root }

    public func url(sha256: String) -> URL {
        root.appendingPathComponent(String(sha256.prefix(2)), isDirectory: true).appendingPathComponent(sha256)
    }

    /// Whether the shared folder has this medium, without downloading it.
    public func state(sha256: String, size: Int) -> State {
        guard MediaFileStore.isValidHash(sha256) else { return .absent }
        let file = url(sha256: sha256)
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .ubiquitousItemDownloadingStatusKey]) else { return .absent }
        if let status = values.ubiquitousItemDownloadingStatus {
            if status == .notDownloaded { return .inCloud }
            return values.fileSize == size ? .downloaded : .absent
        }
        // Not a ubiquitous item (a folder that is not under iCloud Drive, as in tests): an ordinary file.
        return values.fileSize == size ? .downloaded : .absent
    }

    /// Copies a finished local file into the shared folder unless it is already there. The copy is written under a dot name (iCloud Drive does
    /// not sync those) and renamed into place, so another device never sees half a file.
    public func upload(sha256: String, size: Int, from local: URL) throws {
        guard state(sha256: sha256, size: size) == .absent else { return }
        let destination = url(sha256: sha256)
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".incoming-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: local, to: temporary)   // an APFS clone: no second copy on disk
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }   // wrong-size leftover
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch { try? FileManager.default.removeItem(at: temporary); throw error }
    }

    /// Asks iCloud Drive to download the file, and waits until it is on the device or `timeout` passes. The download goes on in the
    /// system after a timeout. Blocking: call it off the main thread.
    public func waitForDownload(sha256: String, size: Int, timeout: TimeInterval) -> Bool {
        let file = url(sha256: sha256)
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            switch state(sha256: sha256, size: size) {
            case .downloaded: return true
            case .absent: return false
            case .inCloud: try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            }
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}

extension MediaFileStore {
    /// Posted on the main thread when a medium finished downloading from the shared folder; `userInfo["sha256"]` names it.
    public static let didReceiveFile = Notification.Name("MadarMediaFileStoreDidReceiveFile")

    /// Whether the shared copy has this medium (downloaded or not).
    public func isInCloud(sha256: String, size: Int) -> Bool {
        (cloud?.state(sha256: sha256, size: size) ?? .absent) != .absent
    }

    /// Uploads every local file the shared folder lacks. Call off the main thread, at launch and after an import.
    @discardableResult public func uploadMissingToCloud() -> Int {
        guard let tier = cloud else { return 0 }
        var uploaded = 0
        for file in allFiles() where tier.state(sha256: file.sha256, size: file.size) == .absent {
            if (try? tier.upload(sha256: file.sha256, size: file.size, from: url(sha256: file.sha256))) != nil { uploaded += 1 }
        }
        return uploaded
    }

    /// Brings a medium from the shared folder into the local store, verified by its hash. Blocking; false when it is not in the shared
    /// folder, did not arrive in time, or its bytes do not match the hash (then nothing is kept).
    public func materializeFromCloud(sha256: String, size: Int, timeout: TimeInterval = 600) -> Bool {
        if exists(sha256: sha256, size: size) { return true }
        guard let tier = cloud, tier.waitForDownload(sha256: sha256, size: size, timeout: timeout) else { return false }
        // The shared bytes are verified in a private copy first. A shared file whose bytes do not match its name must never reach the local
        // store: its hash may name a healthy local file (another row's medium), and only the copy is ever removed here.
        guard let candidate = try? newIncomingURL() else { return false }
        do {
            try FileManager.default.copyItem(at: tier.url(sha256: sha256), to: candidate)
            let (hash, actual) = try Self.hashFile(at: candidate)
            guard hash == sha256, actual == size else { try? FileManager.default.removeItem(at: candidate); return false }
            try adopt(incoming: candidate, sha256: sha256, size: size)
            return true
        } catch {
            try? FileManager.default.removeItem(at: candidate)
            return false
        }
    }

    /// Starts a download in the background for a medium a reader found missing, once at a time per file, and tells observers when it lands.
    public func requestFromCloud(sha256: String, size: Int) {
        guard cloud != nil, Self.isValidHash(sha256), !exists(sha256: sha256, size: size), markRequested(sha256) else { return }
        DispatchQueue.global(qos: .utility).async { [self] in
            let arrived = materializeFromCloud(sha256: sha256, size: size)
            clearRequested(sha256)
            guard arrived else { return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didReceiveFile, object: nil, userInfo: ["sha256": sha256]) }
        }
    }
}
