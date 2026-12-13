import Foundation
import SwiftData
import CryptoKit
import Testing
@testable import MadarData

/// Data-safety regressions for the shared copy (report 13 Dec 2026, row 1): a shared file whose bytes do not match its name must never
/// remove a healthy local file that happens to share its bytes. All bytes are synthetic and built here.
@Suite(.serialized) @MainActor struct MediaCloudTierSafetyTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MadarMediaCloudSafety-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func bytes(_ seed: UInt8, count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(seed)) }) }
    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func makeStore(_ base: URL, _ name: String) throws -> ManagedDataStore {
        try ManagedDataStore(root: base.appendingPathComponent(name), commandLockURL: base.appendingPathComponent(name + ".lock"))
    }
    private func photo(in store: ManagedDataStore, _ data: Data, source: String) throws -> Media {
        let media = Media(); media.sourceID = source; media.kind = "photo"; media.contentType = "image/jpeg"
        try media.setContent(data, in: store.mediaFiles)
        store.container.mainContext.insert(media); try store.container.mainContext.save(); return media
    }
    /// Writes `bytes` into the shared folder under `name`, the way a device would find a file it did not write.
    private func placeShared(_ cloud: MediaCloudTier, name: String, bytes: Data) throws {
        let folder = cloud.root.appendingPathComponent(String(name.prefix(2)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: folder.appendingPathComponent(name))
    }

    @Test func aSharedFileWithAnotherHealthyLocalFilesBytesIsRefusedAndLeavesThatFileIntact() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let shared = base.appendingPathComponent("iCloud"); let cloud = MediaCloudTier(root: shared)
        let healthy = bytes(1, count: 2_000)                    // file B, healthy and referenced here
        let wanted = bytes(2, count: 2_000)                     // file A, the name another device asks for
        let phone = try makeStore(base, "Phone")
        let first = try photo(in: phone, healthy, source: "b")
        let second = try photo(in: phone, healthy, source: "b-again")   // a second reference to B
        phone.mediaFiles.cloud = cloud
        // The shared folder holds B's bytes under A's name (same length, wrong content).
        try placeShared(cloud, name: sha(wanted), bytes: healthy)

        #expect(!phone.mediaFiles.materializeFromCloud(sha256: sha(wanted), size: wanted.count, timeout: 2))
        #expect(phone.mediaFiles.exists(sha256: sha(healthy), size: healthy.count))        // B survived the refusal
        #expect(try phone.mediaFiles.read(sha256: sha(healthy)) == healthy)
        #expect(first.content(in: phone.mediaFiles) == healthy)
        #expect(second.content(in: phone.mediaFiles) == healthy)
        #expect(!phone.mediaFiles.exists(sha256: sha(wanted)))                              // nothing adopted under A
        let leftovers = (try? FileManager.default.contentsOfDirectory(at: phone.mediaFiles.incomingDirectory, includingPropertiesForKeys: nil)) ?? []
        #expect(leftovers.isEmpty)                                                          // only the private temp copy was removed
    }

    @Test func healthyLocalFileIsIntactAfterReopeningTheStoreAndBothReferencesResolve() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let shared = base.appendingPathComponent("iCloud"); let cloud = MediaCloudTier(root: shared)
        let healthy = bytes(3, count: 4_000); let wanted = bytes(4, count: 4_000)
        do {
            let phone = try makeStore(base, "Phone")
            _ = try photo(in: phone, healthy, source: "b")
            phone.mediaFiles.cloud = cloud
            try placeShared(cloud, name: sha(wanted), bytes: healthy)
            #expect(!phone.mediaFiles.materializeFromCloud(sha256: sha(wanted), size: wanted.count, timeout: 2))
        }
        let reopened = try makeStore(base, "Phone")
        let rows = try reopened.container.mainContext.fetch(FetchDescriptor<Media>())
        #expect(rows.count == 1)
        #expect(rows.allSatisfy { $0.content(in: reopened.mediaFiles) == healthy })
        #expect(reopened.mediaFiles.exists(sha256: sha(healthy), size: healthy.count))
    }

    @Test func aSharedFileWithTheRightBytesStillAdoptsAfterARefusedOne() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let shared = base.appendingPathComponent("iCloud"); let cloud = MediaCloudTier(root: shared)
        let healthy = bytes(5, count: 1_500); let wanted = bytes(6, count: 1_500)
        let phone = try makeStore(base, "Phone"); _ = try photo(in: phone, healthy, source: "b")
        phone.mediaFiles.cloud = cloud
        try placeShared(cloud, name: sha(wanted), bytes: healthy)
        #expect(!phone.mediaFiles.materializeFromCloud(sha256: sha(wanted), size: wanted.count, timeout: 2))
        try placeShared(cloud, name: sha(wanted), bytes: wanted)               // the correct copy arrives later
        #expect(phone.mediaFiles.materializeFromCloud(sha256: sha(wanted), size: wanted.count, timeout: 2))
        #expect(try phone.mediaFiles.read(sha256: sha(wanted)) == wanted)
        #expect(try phone.mediaFiles.read(sha256: sha(healthy)) == healthy)
    }
}
