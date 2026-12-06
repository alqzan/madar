import Foundation
import SwiftData
import CryptoKit
import Testing
@testable import MadarData

/// The shared iCloud Drive copy of the media files (owner 6 Dec 2026). A plain temporary folder stands in for the iCloud Drive folder: the
/// tier treats a file with no ubiquity status as an ordinary downloaded file. Expected bytes and hashes are built here, never read back.
@Suite(.serialized) @MainActor struct MediaCloudTierTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MadarMediaCloud-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func bytes(_ seed: UInt8, count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 5 &+ Int(seed)) }) }
    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func makeStore(_ base: URL, _ name: String) throws -> ManagedDataStore {
        try ManagedDataStore(root: base.appendingPathComponent(name), commandLockURL: base.appendingPathComponent(name + ".lock"))
    }
    private func photo(in store: ManagedDataStore, _ data: Data, source: String) throws -> Media {
        let media = Media(); media.sourceID = source; media.kind = "photo"; media.contentType = "image/jpeg"
        try media.setContent(data, in: store.mediaFiles)
        store.container.mainContext.insert(media); try store.container.mainContext.save(); return media
    }
    /// A row as another device sees it after the CloudKit mirror delivered it: file-backed, with the bytes not on this device.
    private func arrivedRow(in store: ManagedDataStore, from media: Media) throws -> Media {
        let row = Media(); row.sourceID = media.sourceID; row.kind = media.kind; row.contentType = media.contentType
        row.attachFile(sha256: media.sha256, size: media.sizeBytes)
        store.container.mainContext.insert(row); try store.container.mainContext.save(); return row
    }

    @Test func aFileAdoptedWithTheTierOnIsCopiedToTheSharedFolderUnderItsHash() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore(base, "A"); let cloud = MediaCloudTier(root: base.appendingPathComponent("iCloud"))
        store.mediaFiles.cloud = cloud
        let data = bytes(1, count: 5_000)
        _ = try photo(in: store, data, source: "one")
        store.mediaFiles.waitForCloudUploads()
        #expect(cloud.state(sha256: sha(data), size: data.count) == .downloaded)
        #expect(try Data(contentsOf: cloud.root.appendingPathComponent(String(sha(data).prefix(2))).appendingPathComponent(sha(data))) == data)
    }

    @Test func filesAdoptedBeforeTheTierWasOnAreUploadedByTheCatchUpPass() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore(base, "A"); let first = bytes(2, count: 3_000), second = bytes(3, count: 4_000)
        _ = try photo(in: store, first, source: "a"); _ = try photo(in: store, second, source: "b")
        let cloud = MediaCloudTier(root: base.appendingPathComponent("iCloud")); store.mediaFiles.cloud = cloud
        #expect(store.mediaFiles.uploadMissingToCloud() == 2)
        #expect(store.mediaFiles.uploadMissingToCloud() == 0)
        #expect(cloud.state(sha256: sha(first), size: first.count) == .downloaded)
        #expect(cloud.state(sha256: sha(second), size: second.count) == .downloaded)
    }

    @Test func anotherDeviceOpeningAMissingFileFetchesItFromTheSharedFolderAndIsTold() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let shared = base.appendingPathComponent("iCloud")
        let mac = try makeStore(base, "Mac"); mac.mediaFiles.cloud = MediaCloudTier(root: shared)
        let data = bytes(4, count: 70_000); let original = try photo(in: mac, data, source: "p")
        mac.mediaFiles.waitForCloudUploads()
        let phone = try makeStore(base, "Phone"); phone.mediaFiles.cloud = MediaCloudTier(root: shared)
        let row = try arrivedRow(in: phone, from: original)
        #expect(row.fileURL(in: phone.mediaFiles) == nil)               // not here yet …
        #expect(row.isWaitingForCloud(in: phone.mediaFiles))              // … but not lost
        // The blocking core of `requestFromCloud`: same work, deterministic.
        #expect(phone.mediaFiles.materializeFromCloud(sha256: row.sha256, size: row.sizeBytes, timeout: 5))
        #expect(row.content(in: phone.mediaFiles) == data)
        #expect(!row.isWaitingForCloud(in: phone.mediaFiles))
    }

    @Test func aSharedFileWhoseBytesDoNotMatchItsHashIsRefusedAndLeavesNothingLocal() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let cloud = MediaCloudTier(root: base.appendingPathComponent("iCloud")); let good = bytes(5, count: 2_000)
        let hash = sha(good); let wrong = bytes(9, count: 2_000)
        let folder = cloud.root.appendingPathComponent(String(hash.prefix(2))); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try wrong.write(to: folder.appendingPathComponent(hash))
        let phone = try makeStore(base, "Phone"); phone.mediaFiles.cloud = cloud
        #expect(!phone.mediaFiles.materializeFromCloud(sha256: hash, size: good.count, timeout: 2))
        #expect(phone.mediaFiles.allFiles().isEmpty)
    }

    @Test func aLocalSweepNeverDeletesFromTheSharedFolder() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore(base, "A"); let cloud = MediaCloudTier(root: base.appendingPathComponent("iCloud")); store.mediaFiles.cloud = cloud
        let data = bytes(6, count: 3_000); let row = try photo(in: store, data, source: "gone")
        store.mediaFiles.waitForCloudUploads()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.mediaFiles.sweep(live: [], now: start); let result = store.mediaFiles.sweep(live: [], now: start.addingTimeInterval(8 * 86_400))
        #expect(result.removed == [row.sha256])
        #expect(!store.mediaFiles.exists(sha256: row.sha256, size: data.count))
        #expect(cloud.state(sha256: row.sha256, size: data.count) == .downloaded)
    }

    @Test func aBackupKeepsARowWhoseFileIsOnlyInTheSharedFolderAndAnotherDeviceCanOpenItAfterRestore() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let shared = base.appendingPathComponent("iCloud")
        let phone = try makeStore(base, "Phone"); phone.mediaFiles.cloud = MediaCloudTier(root: shared)
        let data = bytes(7, count: 8_000); let row = try photo(in: phone, data, source: "cloudonly")
        phone.mediaFiles.waitForCloudUploads()
        phone.mediaFiles.remove(sha256: row.sha256)                       // the phone evicted its copy; the shared folder keeps it
        let keys = MemoryBackupKeyStore()
        let backup = BackupCoordinator(store: phone, backupDirectory: base.appendingPathComponent("PhoneBackups"), keyStore: keys)
        try await backup.configurePassphrase("synthetic long password")
        let receipt = try await backup.export(kind: .automatic)
        let mac = try makeStore(base, "Mac"); mac.mediaFiles.cloud = MediaCloudTier(root: shared)
        let restoring = BackupCoordinator(store: mac, backupDirectory: base.appendingPathComponent("MacBackups"), keyStore: keys)
        let result = try await restoring.restore(preview: try await restoring.preview(file: receipt.fileURL), mode: .replace)
        let restored = try #require(try result.container.mainContext.fetch(FetchDescriptor<Media>()).first)
        #expect(restored.state == "ok")                                   // not written as a lost medium
        #expect(restored.isFileBacked)
        #expect(mac.mediaFiles.materializeFromCloud(sha256: restored.sha256, size: restored.sizeBytes, timeout: 5))
        #expect(restored.content(in: mac.mediaFiles) == data)
    }
}
