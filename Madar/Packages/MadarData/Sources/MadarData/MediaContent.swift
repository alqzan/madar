import Foundation
import CryptoKit

/// One way to read and write a medium's bytes, whether they sit inline (`storage == ""`, every row before V20) or in the media file
/// store (`storage == "file"`). Every writer goes through `setContent`/`attachFile`/`clearContent` so `data`, `sha256`, `sizeBytes` and
/// `storage` never disagree (the backup check refuses a row where they do).
extension Media {
    public static let fileStorage = "file"
    public var isFileBacked: Bool { storage == Media.fileStorage }

    /// The stored file for a file-backed row, or nil (inline row, missing file, or no store configured).
    public func fileURL(in store: MediaFileStore? = MediaFileStore.shared) -> URL? {
        guard isFileBacked, let store else { return nil }
        guard store.exists(sha256: sha256, size: sizeBytes) else {
            // Not on this device: when the shared iCloud Drive copy has it, start fetching it and tell observers when it lands.
            store.requestFromCloud(sha256: sha256, size: sizeBytes)
            return nil
        }
        return store.url(sha256: sha256)
    }

    /// A file-backed medium that is not on this device yet but is in the shared iCloud Drive copy: show «يُنزَّل من iCloud», not «مفقود».
    public func isWaitingForCloud(in store: MediaFileStore? = MediaFileStore.shared) -> Bool {
        guard isFileBacked, let store, !store.exists(sha256: sha256, size: sizeBytes) else { return false }
        return store.isInCloud(sha256: sha256, size: sizeBytes)
    }

    /// Whether the bytes are reachable now. Does not load them.
    public func hasContent(in store: MediaFileStore? = MediaFileStore.shared) -> Bool {
        isFileBacked ? fileURL(in: store) != nil : (sizeBytes > 0 && data != nil)
    }

    /// The bytes, read whole. Fine for a photo or a voice note; use `fileURL` for video and long audio.
    public func content(in store: MediaFileStore? = MediaFileStore.shared) -> Data? {
        if isFileBacked {
            guard let url = fileURL(in: store) else { return nil }
            return try? Data(contentsOf: url, options: .mappedIfSafe)
        }
        return data
    }

    /// A URL the system can open directly. For a file-backed row it is the store file; an inline row is written once to `directory`.
    public func playableURL(extension ext: String, in store: MediaFileStore? = MediaFileStore.shared, directory: URL = FileManager.default.temporaryDirectory) -> URL? {
        if let url = fileURL(in: store) {
            // AVFoundation and QuickLook choose a reader by extension, and the store file has none: expose it through a hard link.
            let link = directory.appendingPathComponent("\(id.uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: link.path) { return link }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if (try? FileManager.default.linkItem(at: url, to: link)) != nil { return link }
            if (try? FileManager.default.copyItem(at: url, to: link)) != nil { return link }
            return nil
        }
        guard let data else { return nil }
        let url = directory.appendingPathComponent("\(id.uuidString).\(ext)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil { return url }
        return nil
    }

    /// Writes new bytes. With a store they go to a file and `data` stays nil; without one (tests, a store that is not configured yet)
    /// they stay inline exactly as before V20.
    public func setContent(_ bytes: Data, in store: MediaFileStore? = MediaFileStore.shared) throws {
        if let store {
            let identity = try store.ingest(data: bytes)
            sha256 = identity.sha256; sizeBytes = identity.size; storage = Media.fileStorage; data = nil
        } else {
            data = bytes; sizeBytes = bytes.count; sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(); storage = ""
        }
    }

    /// Writes bytes from a file on disk without loading them: into the store when there is one, otherwise inline.
    public func setContent(fileAt url: URL, move: Bool = false, in store: MediaFileStore? = MediaFileStore.shared) throws {
        if let store {
            let identity = try store.ingest(fileAt: url, move: move)
            sha256 = identity.sha256; sizeBytes = identity.size; storage = Media.fileStorage; data = nil
        } else { try setContent(Data(contentsOf: url, options: .mappedIfSafe), in: nil) }
    }

    /// Points the row at a file that is already in the store (an import or a restore wrote it).
    public func attachFile(sha256 hash: String, size: Int) {
        sha256 = hash; sizeBytes = size; storage = Media.fileStorage; data = nil
    }

    /// Drops the bytes: a tombstone, a cascade, a removed book file. The hash stays for the record; the file is collected by the sweep.
    public func clearContent(keepingHash: Bool = true, size: Int = 0) {
        data = nil; storage = ""; sizeBytes = size
        if !keepingHash { sha256 = "" }
    }
}
