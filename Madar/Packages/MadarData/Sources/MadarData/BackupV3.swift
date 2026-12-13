import Foundation
import CryptoKit
import Darwin

// Backup format v3 (owner 3 Dec 2026). A set is a small package: `Snapshot.madarindex` (every row, the media `data` left out, sealed with the
// v1 codec under header formatVersion 3) and `Objects.list` (the names of the pool objects the set needs). The media themselves live once, as
// encrypted objects in `Pool-<keyID>/<aa>/<name>.madarobj` beside the sets, shared by every set, so a backup writes only media it does not
// have yet and a restore never doubles them on disk. Version 1 files and version 2 packages are still read exactly as before.

/// One medium inside the pool: the Media row it belongs to, the object's name and the identity of the plaintext it must decrypt to.
struct BackupPoolObject: Codable, Sendable, Equatable { let mediaID: UUID; let name: String; let sha256: String; let size: Int }
struct BackupPackageIndexV3: Codable, Sendable { let formatVersion: Int; let keyID: String; let objects: [BackupPoolObject] }
/// What a validated v3 set tells a restore about its media. `master` opens the objects; `missing` counts objects not found when it was read.
struct BackupPoolReference: Sendable {
    let keyID: String; let master: Data; let objects: [UUID: BackupPoolObject]; var missing: Int
    var bySHA: [String: BackupPoolObject] { Dictionary(objects.values.map { ($0.sha256, $0) }, uniquingKeysWith: { first, _ in first }) }
}

enum BackupPool {
    static let listName = "Objects.list"
    static let objectSuffix = ".madarobj"
    static func directoryName(_ keyID: String) -> String { "Pool-" + keyID }
    static func objectURL(root: URL, keyID: String, name: String) -> URL {
        root.appendingPathComponent(directoryName(keyID), isDirectory: true).appendingPathComponent(String(name.prefix(2)), isDirectory: true).appendingPathComponent(name + objectSuffix)
    }
    static func isValidName(_ name: String) -> Bool { MediaFileStore.isValidHash(name) }
    static func isValidKeyID(_ id: String) -> Bool { id.utf8.count == 16 && id.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) } }
    static func list(keyID: String, names: [String]) -> Data { Data((([keyID] + names.sorted()).joined(separator: "\n") + "\n").utf8) }
    static func readList(at url: URL) throws -> (keyID: String, names: [String]) {
        let data = try BackupArtifact.readBounded(url)
        guard let text = String(data: data, encoding: .utf8) else { throw DataError.invalidBackup }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let keyID = lines.first, isValidKeyID(keyID), lines.dropFirst().allSatisfy(isValidName) else { throw DataError.invalidBackup }
        return (keyID, Array(lines.dropFirst()))
    }
    /// The pool is a copy of what the store already holds: keep it out of iPhone device backups.
    static func excludeFromDeviceBackup(_ url: URL) {
        var value = url; var values = URLResourceValues(); values.isExcludedFromBackup = true; try? value.setResourceValues(values)
    }
    /// The object file for `name` in the first root that has it (right length), or nil.
    static func locate(name: String, keyID: String, size: Int, in roots: [URL], chunkSize: Int = BackupObjectEnvelope.defaultChunkSize) -> URL? {
        let length = BackupObjectEnvelope.encryptedLength(forPlaintext: size, chunkSize: chunkSize)
        for root in roots {
            let url = objectURL(root: root, keyID: keyID, name: name)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), (attributes[.size] as? NSNumber)?.intValue == length { return url }
            // An iCloud Drive file that is not downloaded yet shows up as a hidden placeholder; asking for it starts the download.
            let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
            if FileManager.default.fileExists(atPath: placeholder.path) { try? FileManager.default.startDownloadingUbiquitousItem(at: url); return url }
        }
        return nil
    }

    /// Removes pool objects no retained v3 set names, once they are `minAge` old. Any set that looks like v3 but cannot be read stops the sweep
    /// (nothing is deleted on a doubt), and v1/v2 sets name no pool objects. Run only while no backup is being written into `poolRoot`.
    @discardableResult static func sweep(poolRoot: URL, setDirectories: [URL], now: Date = Date(), minAge: TimeInterval = 86_400) -> Int {
        var keep: [String: Set<String>] = [:]
        for set in setDirectories {
            // Anything that is not plainly a v3 set or a v2 package (a half-downloaded folder, a stranger) is a doubt: delete nothing.
            let children = Set((try? FileManager.default.contentsOfDirectory(atPath: set.path)) ?? ["?"])
            if children == [BackupArtifact.indexName, listName] {
                guard let parsed = try? readList(at: set.appendingPathComponent(listName)) else { return 0 }
                keep[parsed.keyID, default: []].formUnion(parsed.names)
            } else if children != [BackupArtifact.indexName, BackupArtifact.mediaDirectory] { return 0 }
        }
        let manager = FileManager.default; var removed = 0
        guard let pools = try? manager.contentsOfDirectory(at: poolRoot, includingPropertiesForKeys: nil) else { return 0 }
        for pool in pools where pool.lastPathComponent.hasPrefix("Pool-") {
            let keyID = String(pool.lastPathComponent.dropFirst("Pool-".count)); guard isValidKeyID(keyID) else { continue }
            guard let buckets = try? manager.contentsOfDirectory(at: pool, includingPropertiesForKeys: nil) else { continue }
            for bucket in buckets {
                guard let files = try? manager.contentsOfDirectory(at: bucket, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
                for file in files where file.lastPathComponent.hasSuffix(objectSuffix) {
                    let name = String(file.lastPathComponent.dropLast(objectSuffix.count)); guard isValidName(name) else { continue }
                    if keep[keyID]?.contains(name) == true { continue }
                    let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    guard now.timeIntervalSince(modified) >= minAge else { continue }
                    if (try? manager.removeItem(at: file)) != nil { removed += 1 }
                }
                if (try? manager.contentsOfDirectory(atPath: bucket.path))?.isEmpty == true { try? manager.removeItem(at: bucket) }
            }
        }
        return removed
    }
}

extension BackupArtifact {
    struct V3WriteResult: Sendable { var newObjects = 0; var reusedObjects = 0; var lostMedia = 0; var cloudOnlyMedia = 0 }

    /// A package folder holding exactly an index and an object list.
    static func v3Looking(_ directory: URL) throws -> Bool {
        guard try isDirectory(directory) else { return false }
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        return names == [indexName, BackupPool.listName]
    }

    /// Writes a v3 set. Media bytes are never held: each distinct medium streams from the media file store (or, for a row that still keeps its
    /// bytes inline, from a short temp file) into its encrypted pool object, which is verified once by decrypting it as a stream.
    @discardableResult static func writePackageV3(records: [DataRecord], to destination: URL, poolRoot: URL, mediaStore: MediaFileStore,
                                                  credential: BackupCredential, prefix: Data, now: Date, cancellation: BackupCancellation,
                                                  progress: @Sendable (BackupProgress) -> Void) throws -> V3WriteResult {
        try cancellation.check()
        guard credential.keyData.count == 32 else { throw DataError.invalidBackup }
        let master = SymmetricKey(data: credential.keyData); let keyID = BackupObjectNaming.keyID(master: master)
        let manager = FileManager.default
        // Which rows carry bytes, and where they are.
        var indexRows = records; var withBytes = Set<UUID>(); var cloudOnly = Set<UUID>(); var missing = 0
        var needed: [String: (size: Int, inline: Data?, sample: UUID)] = [:]
        var objectOf: [UUID: (sha: String, size: Int)] = [:]
        for i in indexRows.indices where indexRows[i].model == "Media" {
            let row = indexRows[i]
            let sha = row.fields["sha256"]?.string ?? "", size = Int(row.fields["sizeBytes"]?.number ?? -1)
            let isFile = row.fields["storage"]?.string == Media.fileStorage
            let inline = (try? row.decode("data", as: Data.self)).flatMap { $0.isEmpty ? nil : $0 }
            if isFile, row.isLive, row.fields["state"] == .string("ok") {
                guard MediaFileStore.isValidHash(sha), size >= 0 else { throw DataError.invalidBackup }
                if !mediaStore.exists(sha256: sha, size: size) {
                    // In the shared iCloud Drive copy but not downloaded here: the medium is not lost. The row is written as it is, without
                    // an object, and a device that restores it fetches the file from the shared folder when it is opened.
                    if mediaStore.isInCloud(sha256: sha, size: size) { cloudOnly.insert(row.id); continue }
                    // The file is gone from this phone. A pool object an earlier set wrote still carries it; otherwise the row is written as a lost
                    // medium (as an over-budget book is): one missing file never stops a backup, least of all the safety copy before a restore.
                    let name = BackupObjectNaming.name(master: master, sha256Hex: sha, size: size)
                    let target = BackupPool.objectURL(root: poolRoot, keyID: keyID, name: name)
                    let expected = BackupObjectEnvelope.encryptedLength(forPlaintext: size, chunkSize: BackupObjectEnvelope.defaultChunkSize)
                    if let attributes = try? manager.attributesOfItem(atPath: target.path), (attributes[.size] as? NSNumber)?.intValue == expected { needed[sha] = (size, nil, row.id) }
                    else {
                        missing += 1
                        indexRows[i].fields["data"] = .null; indexRows[i].fields["storage"] = .string(""); indexRows[i].fields["state"] = .string("missing")
                        continue
                    }
                } else { needed[sha] = (size, nil, row.id) }
            } else if row.isLive, row.fields["state"] == .string("ok"), let inline {
                guard BackupCodec.hash(inline) == sha, inline.count == size else { throw DataError.invalidBackup }
                if needed[sha] == nil { needed[sha] = (size, inline, row.id) }
            } else {
                // A removed or merged-away row (its bytes may still sit inline from before V20) or a row with no bytes carries none.
                indexRows[i].fields["data"] = .null; indexRows[i].fields["storage"] = .string(""); continue
            }
            withBytes.insert(row.id); objectOf[row.id] = (sha, size)
            indexRows[i].fields["data"] = .null; indexRows[i].fields["storage"] = .string(Media.fileStorage)
        }
        let poolDirectory = poolRoot.appendingPathComponent(BackupPool.directoryName(keyID), isDirectory: true)
        try manager.createDirectory(at: poolDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        BackupPool.excludeFromDeviceBackup(poolDirectory)
        var result = V3WriteResult(); result.lostMedia = missing; result.cloudOnlyMedia = cloudOnly.count; var names: [String: String] = [:]
        let ordered = needed.keys.sorted()
        for (position, sha) in ordered.enumerated() {
            try cancellation.check()
            let item = needed[sha]!
            let name = BackupObjectNaming.name(master: master, sha256Hex: sha, size: item.size); names[sha] = name
            let target = BackupPool.objectURL(root: poolRoot, keyID: keyID, name: name)
            let expectedLength = BackupObjectEnvelope.encryptedLength(forPlaintext: item.size, chunkSize: BackupObjectEnvelope.defaultChunkSize)
            if let attributes = try? manager.attributesOfItem(atPath: target.path), (attributes[.size] as? NSNumber)?.intValue == expectedLength { result.reusedObjects += 1 }
            else {
                var temporary: URL?
                defer { if let temporary { try? manager.removeItem(at: temporary) } }
                let source: URL
                if let inline = item.inline {
                    let url = try mediaStore.newIncomingURL(); temporary = url
                    guard manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw DataError.invalidBackup }
                    let handle = try FileHandle(forWritingTo: url); do { try handle.write(contentsOf: inline); try handle.close() } catch { try? handle.close(); throw error }
                    source = url
                } else { source = mediaStore.url(sha256: sha); guard manager.fileExists(atPath: source.path) else { throw BackupOperationError.missingMedia(1) } }
                try BackupObjectWriter.encrypt(source: source, to: target, master: master, sha256Hex: sha, size: item.size)
                try BackupObjectReader.verify(source: target, master: master, expectedName: name)
                result.newObjects += 1
            }
            progress(.init(phase: .writing, completedUnits: Int64(position + 1), totalUnits: Int64(ordered.count + 1)))
        }
        try cancellation.check()
        let objects = objectOf.map { id, value in BackupPoolObject(mediaID: id, name: names[value.sha]!, sha256: value.sha, size: value.size) }.sorted { $0.mediaID.uuidString < $1.mediaID.uuidString }
        var files = try BackupCodec.contentFiles(records: indexRows, now: now, externalMedia: withBytes.union(cloudOnly))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        files["package.json"] = try encoder.encode(BackupPackageIndexV3(formatVersion: 3, keyID: keyID, objects: objects))
        let index = try BackupCodec.seal(archive: BackupCodec.encodeArchive(files), credential: credential, noncePrefix: prefix, now: now, formatVersion: 3, cancellation: cancellation)
        try manager.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var completed = false
        defer { if !completed { try? manager.removeItem(at: destination) } }
        try write(index, to: destination.appendingPathComponent(indexName), cancellation: cancellation, progress: progress)
        try DurableFiles.write(BackupPool.list(keyID: keyID, names: Array(Set(names.values))), to: destination.appendingPathComponent(BackupPool.listName))
        _ = try readPackageV3(destination, credential: credential, poolRoots: [poolRoot], cancellation: cancellation)
        completed = true
        return result
    }

    /// Opens a v3 set's index and checks it against its object list and (when `poolRoots` are given) the pool. A missing object does not fail the
    /// read: it is counted in `pool.missing` so a preview can say so and a restore can refuse before changing anything.
    static func readPackageV3(_ directory: URL, passphrase: String? = nil, credential: BackupCredential? = nil, poolRoots: [URL] = [],
                              cancellation: BackupCancellation = BackupCancellation(), progress: @Sendable (BackupProgress) -> Void = { _ in }) throws -> ValidatedBackup {
        guard try v3Looking(directory) else { throw DataError.invalidBackup }
        _ = try artifactFiles(directory)
        let opened = try BackupCodec.openArchive(readBounded(directory.appendingPathComponent(indexName)), passphrase: passphrase, credential: credential, formatVersion: 3, cancellation: cancellation, progress: progress)
        var files = opened.files
        guard let indexData = files.removeValue(forKey: "package.json"), let manifestData = files["manifest.json"] else { throw DataError.invalidBackup }
        let index = try JSONDecoder().decode(BackupPackageIndexV3.self, from: indexData)
        let manifest = try JSONDecoder().decode(BackupManifest.self, from: manifestData)
        let master = SymmetricKey(data: opened.credential.keyData)
        guard index.formatVersion == 3, manifest.storeSchemaVersion == opened.header.storeSchemaVersion, index.keyID == BackupObjectNaming.keyID(master: master),
              Set(index.objects.map(\.mediaID)).count == index.objects.count,
              index.objects.allSatisfy({ BackupPool.isValidName($0.name) && MediaFileStore.isValidHash($0.sha256) && $0.size >= 0 }) else { throw DataError.invalidBackup }
        let list = try BackupPool.readList(at: directory.appendingPathComponent(BackupPool.listName))
        guard list.keyID == index.keyID, Set(list.names) == Set(index.objects.map(\.name)), list.names.count == Set(list.names).count else { throw DataError.invalidBackup }
        let models = try SchemaCompatibility.modelNames(version: manifest.storeSchemaVersion)
        let validated = try BackupCodec.validateFiles(files, manifest: manifest, sourceModels: models, hydrateMedia: false, cancellation: cancellation, progress: progress)
        // Every medium that travels names an object whose identity matches the row, and no object belongs to a row without bytes.
        let byID = Dictionary(index.objects.map { ($0.mediaID, $0) }, uniquingKeysWith: { first, _ in first })
        var carried = 0
        for row in validated.records where row.model == "Media" {
            if row.isLive, row.fields["state"] == .string("ok"), row.fields["storage"]?.string == Media.fileStorage {
                // A row with no object is one whose file lives only in the shared iCloud Drive copy (the writer kept it as it was); a device
                // that restores it fetches the file when it is opened. A row that has an object must match it.
                guard let object = byID[row.id] else { continue }
                guard object.sha256 == row.fields["sha256"]?.string, Double(object.size) == row.fields["sizeBytes"]?.number else { throw DataError.invalidBackup }
                carried += 1
            }
        }
        guard carried == index.objects.count else { throw DataError.invalidBackup }
        var missing = 0
        if !poolRoots.isEmpty {
            var seen = Set<String>()
            for object in index.objects where seen.insert(object.name).inserted {
                try cancellation.check()
                if BackupPool.locate(name: object.name, keyID: index.keyID, size: object.size, in: poolRoots) == nil { missing += 1 }
            }
        }
        let reference = BackupPoolReference(keyID: index.keyID, master: opened.credential.keyData, objects: byID, missing: missing)
        return ValidatedBackup(manifest: validated.manifest, records: validated.records, pool: reference)
    }

    /// Makes every medium the planned rows name available in the media file store, then rewrites inline rows to file-backed ones.
    /// A medium a v3 backup supplies that cannot be found or does not decrypt to its recorded identity stops the restore (`missingMedia`) before
    /// anything is staged. A local row whose file was lost and that the backup does not carry is left as it is.
    static func materializeMedia(in planned: [DataRecord], pool: BackupPoolReference?, poolRoots: [URL], store: MediaFileStore,
                                 cancellation: BackupCancellation, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws -> [DataRecord] {
        var rows = planned; var unresolved = 0
        let bySHA = pool?.bySHA ?? [:]
        let targets = rows.indices.filter { rows[$0].model == "Media" }
        for (position, i) in targets.enumerated() {
            try cancellation.check()
            let sha = rows[i].fields["sha256"]?.string ?? "", size = Int(rows[i].fields["sizeBytes"]?.number ?? -1)
            if rows[i].fields["storage"]?.string == Media.fileStorage, rows[i].isLive, rows[i].fields["state"] == .string("ok"),
                      !store.exists(sha256: sha, size: size) {
                guard let object = bySHA[sha], object.size == size, let pool else { continue }   // a lost local file the backup does not carry
                if !(try fetch(object, pool: pool, poolRoots: poolRoots, store: store)) { unresolved += 1 }
            }
            progress(.init(phase: .staging, completedUnits: Int64(position + 1), totalUnits: Int64(targets.count)))
        }
        guard unresolved == 0 else { throw BackupOperationError.missingMedia(unresolved) }
        return rows
    }

    /// Decrypts one pool object into the media file store. False when no pool root has it.
    private static func fetch(_ object: BackupPoolObject, pool: BackupPoolReference, poolRoots: [URL], store: MediaFileStore) throws -> Bool {
        guard let source = BackupPool.locate(name: object.name, keyID: pool.keyID, size: object.size, in: poolRoots) else { return false }
        let incoming = try store.newIncomingURL()
        var coordinationError: NSError?, failure: (any Error)?
        // A coordinated read makes iCloud Drive download the object first.
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { coordinated in
            do { try BackupObjectReader.decrypt(from: coordinated, to: incoming, master: SymmetricKey(data: pool.master), expectedName: object.name, expectedSha256Hex: object.sha256, expectedSize: object.size) }
            catch { failure = error }
        }
        if coordinationError != nil || failure != nil { try? FileManager.default.removeItem(at: incoming); return false }
        try store.adopt(incoming: incoming, sha256: object.sha256, size: object.size)
        return true
    }
}
