import Foundation
import MadarData

/// The shared iCloud Drive copy of the diary's photos, videos and recordings (owner 6 Dec 2026). It is on only while iCloud sync is on:
/// every file this device adopts is copied there, and a file another device added is downloaded when it is opened.
enum AppMediaCloud {
    /// Outside `Documents`, so the Files app does not list thousands of hash-named files.
    nonisolated static let folderName = "MediaFiles"

    /// Finds the folder off the main thread (the first call can take a while), turns the tier on, and uploads what is missing there.
    static func attach(to store: MediaFileStore) {
        Task.detached(priority: .utility) {
            guard let root = FileManager.default.url(forUbiquityContainerIdentifier: AppBackupService.iCloudContainer) else { return }
            let folder = root.appending(path: folderName, directoryHint: .isDirectory)
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return }
            store.cloud = MediaCloudTier(root: folder)
            store.uploadMissingToCloud()
        }
    }
    /// Sync switched off: nothing more is uploaded or fetched. Nothing is deleted, here or in iCloud Drive.
    static func detach(from store: MediaFileStore) { store.cloud = nil }
}
