import Foundation
import SwiftData
import CryptoKit
import Testing
@testable import MadarData

/// Schema V20 and the media file store: a stored V19 medium keeps its bytes, and backup format v3 writes media once, restores them as files, and
/// never changes a thing when a pool object is missing or tampered with. Every expected value is built here, never read back from the code.
@Suite(.serialized) @MainActor struct MediaFileBackupTests {
    private let password = "synthetic long password"
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MadarMediaFiles-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func bytes(_ seed: UInt8, count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(seed)) }) }
    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func makeStore(_ base: URL, _ name: String) throws -> ManagedDataStore {
        try ManagedDataStore(root: base.appendingPathComponent(name), commandLockURL: base.appendingPathComponent(name + ".lock"))
    }
    private func coordinator(_ store: ManagedDataStore, _ base: URL, _ name: String, keys: MemoryBackupKeyStore = MemoryBackupKeyStore()) async throws -> BackupCoordinator {
        let value = BackupCoordinator(store: store, backupDirectory: base.appendingPathComponent(name), keyStore: keys)
        if try !value.hasConfiguredKey() { try await value.configurePassphrase(password) }
        return value
    }
    @discardableResult private func addFileMedia(_ store: ManagedDataStore, _ data: Data, source: String) throws -> Media {
        let media = Media(); media.sourceID = source; media.kind = "photo"; media.contentType = "image/jpeg"
        try media.setContent(data, in: store.mediaFiles)
        store.container.mainContext.insert(media); try store.container.mainContext.save(); return media
    }

    // MARK: Schema V20

    @Test func schemaV19UpgradeKeepsInlineMediaBytesAndMarksThemInline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MadarV20-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldID = UUID(), generation = root.appendingPathComponent("Generations/\(oldID.uuidString)")
        try FileManager.default.createDirectory(at: generation, withIntermediateDirectories: true)
        let stamp = Date(timeIntervalSince1970: 1_797_000_000), mediaID = UUID(), payload = bytes(3, count: 4_096)
        var beforeFields: [String: JSONValue] = [:]
        do {
            let old = try ModelContainer(for: MadarSchemaV19.schema, configurations: [
                ModelConfiguration("synced", schema: Schema(MadarSchemaV19.syncedTypes), url: generation.appendingPathComponent("Madar.store"), cloudKitDatabase: .none),
                ModelConfiguration("deviceOnly", schema: Schema(MadarSchemaV19.deviceTypes), url: root.appendingPathComponent("Device.store"), cloudKitDatabase: .none)])
            old.mainContext.autosaveEnabled = false
            let media = MadarFrozenMediaV19.Media(); media.id = mediaID; media.kind = "photo"; media.contentType = "image/jpeg"; media.data = payload
            media.sizeBytes = payload.count; media.sha256 = sha(payload); media.createdAt = stamp; media.updatedAt = stamp; media.writerID = "synthetic-v19"
            old.mainContext.insert(media); try old.mainContext.save()
            beforeFields = ["sha256": .string(sha(payload)), "sizeBytes": .number(Double(payload.count))]
        }
        try DurableFiles.encode(19, to: generation.appendingPathComponent("SchemaVersion.json"))
        try DurableFiles.encode(1, to: root.appendingPathComponent("DeviceSchemaVersion.json"))
        try DurableFiles.encode(GenerationReady(version: 1, generationID: oldID, recordsHash: RecordFingerprint.hash([]), createdAt: stamp), to: generation.appendingPathComponent("GenerationReady.json"))
        try DurableFiles.encode(ManagedPointer(version: 1, generationID: oldID, previousGenerationID: nil, accountHash: nil, cloudKitContainerIdentifier: nil), to: root.appendingPathComponent("ActiveGeneration.json"))
        let upgraded = try ManagedDataStore(root: root)
        #expect(upgraded.binding.generationID != oldID)
        let row = try #require(try upgraded.container.mainContext.fetch(FetchDescriptor<Media>()).first { $0.id == mediaID })
        #expect(row.data == payload); #expect(row.storage == ""); #expect(row.sha256 == beforeFields["sha256"]?.string)
        #expect(Double(row.sizeBytes) == beforeFields["sizeBytes"]?.number); #expect(!row.isFileBacked); #expect(row.content(in: upgraded.mediaFiles) == payload)
    }

    @Test func olderBackupRowsGetTheInlineDefault() throws {
        let row = DataRecord(model: "Media", fields: ["kind": .string("photo")])
        let upgraded = try SchemaCompatibility.currentRecords([row], from: 19)
        #expect(upgraded[0].fields["storage"] == .string(""))
        let already = DataRecord(model: "Media", fields: ["storage": .string("file")])
        #expect(try SchemaCompatibility.currentRecords([already], from: 20)[0].fields["storage"] == .string("file"))
    }

    // MARK: Media file store

    @Test func storeKeepsOneFilePerHashAndSweepsOnlyAfterTheGrace() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appendingPathComponent("MediaFiles"))
        let a = bytes(1, count: 3_000), b = bytes(2, count: 5_000)
        let first = try store.ingest(data: a), again = try store.ingest(data: a), other = try store.ingest(data: b)
        #expect(first.sha256 == sha(a)); #expect(first.size == 3_000); #expect(again == first); #expect(other.sha256 == sha(b))
        #expect(store.allFiles().count == 2); #expect(try store.read(sha256: sha(a)) == a)
        let day = TimeInterval(86_400), t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // `b` is live, `a` is not. `a` was just claimed by the second ingest of the same bytes, so the first sweep counts it as seen now
        // (its grace runs from there); nothing is removed.
        var result = store.sweep(live: [sha(b)], now: t0)
        #expect(result.removed.isEmpty); #expect(result.graceStarted == 0); #expect(store.exists(sha256: sha(a)))
        result = store.sweep(live: [sha(b)], now: t0.addingTimeInterval(6 * day))
        #expect(result.removed.isEmpty); #expect(store.exists(sha256: sha(a)))
        // A row names `a` again before the week is out: its grace starts over.
        _ = store.sweep(live: [sha(a), sha(b)], now: t0.addingTimeInterval(6.5 * day))
        result = store.sweep(live: [sha(b)], now: t0.addingTimeInterval(8 * day))
        #expect(result.removed.isEmpty); #expect(store.exists(sha256: sha(a)))
        result = store.sweep(live: [sha(b)], now: t0.addingTimeInterval(14 * day))
        #expect(result.removed == [sha(a)]); #expect(!store.exists(sha256: sha(a))); #expect(store.exists(sha256: sha(b)))
    }

    @Test func aWrongSizedFileIsRefusedAndNeverBecomesVisible() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appendingPathComponent("MediaFiles"))
        let incoming = try store.newIncomingURL(); try bytes(1, count: 100).write(to: incoming)
        #expect(throws: (any Error).self) { try store.adopt(incoming: incoming, sha256: String(repeating: "a", count: 64), size: 99) }
        #expect(store.allFiles().isEmpty); #expect(!FileManager.default.fileExists(atPath: incoming.path))
    }

    @Test func rowMergerLeavesFileBackedMediaUntouched() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore(base, "Managed"); let data = bytes(5, count: 2_048)
        let media = try addFileMedia(store, data, source: "synthetic")
        _ = try RowMerger(context: store.container.mainContext).run()
        let row = try #require(try store.container.mainContext.fetch(FetchDescriptor<Media>()).first)
        #expect(row.id == media.id); #expect(row.data == nil); #expect(row.storage == "file"); #expect(row.fileURL(in: store.mediaFiles) != nil)
        #expect(row.content(in: store.mediaFiles) == data)
    }

    // MARK: Plain export

    @Test func plainExportBringsFileBackedMediaBackInline() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"), alpha = bytes(5, count: 120_000)
        let media = try addFileMedia(source, alpha, source: "plain")
        let backup = try await coordinator(source, base, "Backups")
        let zip = try await backup.exportPlain()
        let exported = try PortableExportCodec.validateContents(Data(contentsOf: zip))
        let row = try #require(exported.records.first { $0.id == media.id })
        #expect(row.fields["storage"] == .string("")); #expect(try row.decode("data", as: Data.self) == alpha)
        // Too much media for one open ZIP is refused in Arabic, before any work.
        let big = DataRecord(model: "Media", fields: ["id": .string(UUID().uuidString), "storage": .string("file"), "state": .string("ok"), "sha256": .string(String(repeating: "a", count: 64)), "sizeBytes": .number(500 * 1024 * 1024)])
        #expect(throws: DataError.self) { try BackupCoordinator.hydratingFileMedia([big], from: source.mediaFiles, cancellation: BackupCancellation()) }
    }

    // MARK: Backup v3

    @Test func v3BackupWritesMediaOnceRestoresThemAsFilesAndInlineRowsBecomeFiles() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"), alpha = bytes(1, count: 300_000), beta = bytes(2, count: 70_001), inline = bytes(9, count: 5_000)
        let a1 = try addFileMedia(source, alpha, source: "a1"), a2 = try addFileMedia(source, alpha, source: "a2"), b = try addFileMedia(source, beta, source: "b")
        let legacy = Media(); legacy.sourceID = "legacy"; legacy.kind = "photo"; legacy.data = inline; legacy.sizeBytes = inline.count; legacy.sha256 = sha(inline)
        source.container.mainContext.insert(legacy); try source.container.mainContext.save()
        let keys = MemoryBackupKeyStore()
        let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        // The set is just an index and an object list; the pool holds one object per distinct medium (alpha is shared by two rows).
        let children = try FileManager.default.contentsOfDirectory(atPath: receipt.fileURL.path).sorted()
        #expect(children == ["Objects.list", "Snapshot.madarindex"])
        let pool = try #require(try FileManager.default.contentsOfDirectory(at: base.appendingPathComponent("SourceBackups"), includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("Pool-") })
        let objects = try FileManager.default.subpathsOfDirectory(atPath: pool.path).filter { $0.hasSuffix(".madarobj") }
        #expect(objects.count == 3)
        // The index holds no media bytes at all.
        let index = try Data(contentsOf: receipt.fileURL.appendingPathComponent("Snapshot.madarindex"))
        #expect(index.count < 60_000)
        // A second backup with nothing changed writes no new object.
        let second = try await backup.export(kind: .automatic, now: Date().addingTimeInterval(1000))
        #expect(try FileManager.default.subpathsOfDirectory(atPath: pool.path).filter { $0.hasSuffix(".madarobj") }.count == 3)
        #expect(second.id != receipt.id)

        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let preview = try await restoring.preview(file: receipt.fileURL)
        let result = try await restoring.restore(preview: preview, mode: .replace)
        let rows = try result.container.mainContext.fetch(FetchDescriptor<Media>())
        #expect(rows.count == 4); #expect(rows.allSatisfy { $0.isFileBacked && $0.data == nil })
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        #expect(byID[a1.id]?.content(in: target.mediaFiles) == alpha); #expect(byID[a2.id]?.content(in: target.mediaFiles) == alpha)
        #expect(byID[b.id]?.content(in: target.mediaFiles) == beta); #expect(byID[legacy.id]?.content(in: target.mediaFiles) == inline)
        #expect(Set(target.mediaFiles.allFiles().map(\.sha256)) == [sha(alpha), sha(beta), sha(inline)])
    }

    @Test func aMissingPoolObjectStopsTheRestoreBeforeAnythingChanges() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let data = bytes(4, count: 20_000)
        try addFileMedia(source, data, source: "only")
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let preview = try await restoring.preview(file: receipt.fileURL)
        #expect(preview.warnings.allSatisfy { !$0.contains("تنقص") })
        // The object disappears (an iCloud copy not downloaded, a folder moved): the preview now says so and the restore refuses.
        let pool = try #require(try FileManager.default.contentsOfDirectory(at: base.appendingPathComponent("SourceBackups"), includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("Pool-") })
        try FileManager.default.removeItem(at: pool)
        let degraded = try await restoring.preview(file: receipt.fileURL)
        #expect(degraded.warnings.contains { $0.contains("تنقص") })
        let before = try RecordFingerprint.hash(RecordBridge.all(ModelContext(target.container)))
        await #expect(throws: BackupOperationError.missingMedia(1)) { try await restoring.restore(preview: degraded, mode: .replace) }
        #expect(try RecordFingerprint.hash(RecordBridge.all(ModelContext(target.container))) == before)
        #expect(target.mediaFiles.allFiles().isEmpty)
    }

    @Test func aTamperedPoolObjectIsRefusedAndLeavesNoFile() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let data = bytes(8, count: 40_000)
        try addFileMedia(source, data, source: "only")
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        let pool = try #require(try FileManager.default.contentsOfDirectory(at: base.appendingPathComponent("SourceBackups"), includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("Pool-") })
        let object = try #require(try FileManager.default.subpathsOfDirectory(atPath: pool.path).first { $0.hasSuffix(".madarobj") })
        let url = pool.appendingPathComponent(object); var raw = try Data(contentsOf: url); raw[raw.count - 20] ^= 0xFF; try raw.write(to: url)
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let preview = try await restoring.preview(file: receipt.fileURL)
        await #expect(throws: BackupOperationError.missingMedia(1)) { try await restoring.restore(preview: preview, mode: .replace) }
        #expect(target.mediaFiles.allFiles().isEmpty)
    }

    @Test func aFileBackedRowWhoseFileIsGoneIsBackedUpAsALostMediumAndNeverStopsTheBackup() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let kept = bytes(7, count: 6_000)
        let healthy = try addFileMedia(source, kept, source: "kept"); let lost = try addFileMedia(source, bytes(6, count: 9_000), source: "gone")
        source.mediaFiles.remove(sha256: lost.sha256)
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        #expect(try backup.catalog().count == 1)
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let result = try await restoring.restore(preview: try await restoring.preview(file: receipt.fileURL), mode: .replace)
        let rows = Dictionary(uniqueKeysWithValues: try result.container.mainContext.fetch(FetchDescriptor<Media>()).map { ($0.id, $0) })
        #expect(rows[healthy.id]?.content(in: target.mediaFiles) == kept)
        #expect(rows[lost.id]?.state == "missing"); #expect(rows[lost.id]?.content(in: target.mediaFiles) == nil)
    }

    @Test func aFileGoneFromThePhoneIsTakenFromThePoolAnEarlierSetAlreadyHolds() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let data = bytes(3, count: 12_000)
        let media = try addFileMedia(source, data, source: "once")
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        _ = try await backup.export(kind: .automatic)
        source.mediaFiles.remove(sha256: media.sha256)
        let second = try await backup.export(kind: .automatic, now: Date().addingTimeInterval(100))
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let result = try await restoring.restore(preview: try await restoring.preview(file: second.fileURL), mode: .replace)
        let row = try #require(try result.container.mainContext.fetch(FetchDescriptor<Media>()).first)
        #expect(row.content(in: target.mediaFiles) == data); #expect(row.state == "ok")
    }

    @Test func aRemovedRowThatStillKeepsItsBytesInlineDoesNotBreakBackupOrRestore() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let live = bytes(1, count: 8_000), old = bytes(2, count: 4_000)
        let liveRow = try addFileMedia(source, live, source: "live")
        // What a Day One undo before V20 left behind: a tombstoned row whose bytes are still inline.
        let ghost = Media(); ghost.sourceID = "ghost"; ghost.kind = "photo"; ghost.data = old; ghost.sizeBytes = old.count; ghost.sha256 = sha(old); ghost.deletedAt = Date()
        source.container.mainContext.insert(ghost); try source.container.mainContext.save()
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let result = try await restoring.restore(preview: try await restoring.preview(file: receipt.fileURL), mode: .replace)
        let rows = Dictionary(uniqueKeysWithValues: try result.container.mainContext.fetch(FetchDescriptor<Media>()).map { ($0.id, $0) })
        #expect(rows[liveRow.id]?.content(in: target.mediaFiles) == live)
        #expect(rows[ghost.id]?.deletedAt != nil)
        #expect(Set(target.mediaFiles.allFiles().map(\.sha256)) == [sha(live)])
    }

    @Test func aSetCopiedAwayFromItsPoolRestoresWhenTheRestoreIsToldWhereThePoolIs() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let data = bytes(5, count: 30_000)
        let media = try addFileMedia(source, data, source: "far")
        let keys = MemoryBackupKeyStore(); let backup = try await coordinator(source, base, "SourceBackups", keys: keys)
        let receipt = try await backup.export(kind: .automatic)
        // The app copies a set into a temporary folder before reading it (the iCloud Drive case): the pool stays behind.
        let copy = base.appendingPathComponent("Temporary").appendingPathComponent(receipt.fileURL.lastPathComponent)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: receipt.fileURL, to: copy)
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: keys)
        let blind = try await restoring.preview(file: copy)
        #expect(blind.warnings.contains { $0.contains("تنقص") })
        let preview = try await restoring.preview(file: copy, poolRoot: base.appendingPathComponent("SourceBackups"))
        #expect(preview.warnings.allSatisfy { !$0.contains("تنقص") })
        let result = try await restoring.restore(preview: preview, mode: .replace)
        let row = try #require(try result.container.mainContext.fetch(FetchDescriptor<Media>()).first { $0.id == media.id })
        #expect(row.content(in: target.mediaFiles) == data)
    }

    @Test func aManualExportCarriesItsMediaInsideSoAnyPhoneCanRestoreIt() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source"); let data = bytes(4, count: 25_000)
        let media = try addFileMedia(source, data, source: "shared")
        let backup = try await coordinator(source, base, "SourceBackups")
        let receipt = try await backup.export(kind: .manual, passphrase: password)
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: receipt.fileURL.path, isDirectory: &isDirectory)); #expect(!isDirectory.boolValue)
        // A different phone: its own key store, no pool anywhere near.
        let target = try makeStore(base, "Target")
        let restoring = BackupCoordinator(store: target, backupDirectory: base.appendingPathComponent("TargetBackups"), keyStore: MemoryBackupKeyStore())
        try await restoring.configurePassphrase("another phone key")
        let shared = base.appendingPathComponent("Shared").appendingPathComponent(receipt.fileURL.lastPathComponent)
        try FileManager.default.createDirectory(at: shared.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: receipt.fileURL, to: shared)
        let preview = try await restoring.preview(file: shared, passphrase: password)
        let result = try await restoring.restore(preview: preview, mode: .replace)
        let row = try #require(try result.container.mainContext.fetch(FetchDescriptor<Media>()).first { $0.id == media.id })
        #expect(row.content(in: target.mediaFiles) == data)
    }

    @Test func aFileAWriterFoundAlreadyStoredIsNotSweptBetweenTheCheckAndTheRowSave() throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let store = MediaFileStore(root: base.appendingPathComponent("MediaFiles"))
        let data = bytes(1, count: 3_000), day = TimeInterval(86_400), t0 = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try store.ingest(data: data)
        _ = store.sweep(live: [], now: t0)                       // no row names it: the grace starts
        _ = try store.ingest(data: data)                          // an import brings the same bytes back and will name them from a row
        var result = store.sweep(live: [], now: t0.addingTimeInterval(8 * day))   // the old grace would be over
        #expect(result.removed.isEmpty); #expect(store.exists(sha256: sha(data)))
        result = store.sweep(live: [], now: t0.addingTimeInterval(14 * day))      // six days after the claim: still inside the new grace
        #expect(result.removed.isEmpty)
        result = store.sweep(live: [], now: t0.addingTimeInterval(16 * day))
        #expect(result.removed == [sha(data)])
    }

    @Test func poolSweepKeepsEveryObjectARetainedSetNamesAndDeletesTheRestAfterTheGrace() async throws {
        let base = try scratch(); defer { try? FileManager.default.removeItem(at: base) }
        let source = try makeStore(base, "Source")
        let first = try addFileMedia(source, bytes(1, count: 10_000), source: "one")
        let backup = try await coordinator(source, base, "SourceBackups")
        let one = try await backup.export(kind: .automatic)
        let second = try addFileMedia(source, bytes(2, count: 11_000), source: "two")
        let two = try await backup.export(kind: .automatic, now: Date().addingTimeInterval(10))
        let root = base.appendingPathComponent("SourceBackups")
        func objectCount() throws -> Int {
            let pool = try #require(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("Pool-") })
            return try FileManager.default.subpathsOfDirectory(atPath: pool.path).filter { $0.hasSuffix(".madarobj") }.count
        }
        #expect(try objectCount() == 2)
        // With both sets retained nothing goes, however old.
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [one.fileURL, two.fileURL], now: .distantFuture) == 0)
        // Only the second set is retained: the first set's object (the only one it alone names) goes once it is a day old, not before.
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [two.fileURL], now: Date()) == 0)
        // The second set names both media (the first one still exists), so nothing is unreferenced.
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [two.fileURL], now: .distantFuture) == 0)
        // Delete the first medium; a third backup no longer names it, and the sweep then removes its object.
        let context = store(source).mainContext
        let row = try #require(try context.fetch(FetchDescriptor<Media>()).first { $0.id == first.id })
        row.deletedAt = Date(); row.deletionBarrierAt = Date(); row.clearContent(); try context.save()
        let three = try await backup.export(kind: .automatic, now: Date().addingTimeInterval(20))
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [three.fileURL], now: Date()) == 0)   // too young
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [three.fileURL], now: .distantFuture) == 1)
        #expect(try objectCount() == 1); _ = second
        // A set that cannot be read stops the sweep.
        let broken = base.appendingPathComponent("Broken.madarbackupset"); try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        #expect(BackupPool.sweep(poolRoot: root, setDirectories: [three.fileURL, broken], now: .distantFuture) == 0)
    }
    private func store(_ s: ManagedDataStore) -> ModelContainer { s.container }
}
