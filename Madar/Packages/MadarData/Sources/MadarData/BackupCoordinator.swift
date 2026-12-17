import Foundation
import SwiftData
import Darwin

@MainActor public final class BackupCoordinator {
    public let store: ManagedDataStore; public let backupDirectory: URL
    private let deriveCredential: @Sendable (String) async throws -> BackupCredential
    private let keyStore: any BackupKeyStore; private let lifecycle: BackupLifecycle; private let localOnly: Bool
    private var catalogURL: URL { backupDirectory.appendingPathComponent("BackupCatalog.json") }
    private var statusURL: URL { backupDirectory.appendingPathComponent("BackupStatus.json") }
    enum Checkpoint: String { case afterJournal, afterStagingSave, afterReady, afterPointer, afterHooks }
    var interruption: Checkpoint?
    /// RD4 archive budget; tests lower it to exercise book exclusion without large files.
    var bookBudget = BackupBookFiles.budget
    /// Extra folders (the iCloud Drive backup folder) where a restore may find pool objects. Set by the app; the folder's access stays open for the call.
    public var extraPoolRoots: @Sendable () -> [URL] = { [] }
    private func poolRoots(near file: URL) -> [URL] { [file.deletingLastPathComponent(), backupDirectory] + extraPoolRoots() }
    public init(store: ManagedDataStore, backupDirectory: URL, keyStore: any BackupKeyStore, lifecycle: BackupLifecycle = BackupLifecycle(), localOnly: Bool = true,
                deriveCredential: @escaping @Sendable (String) async throws -> BackupCredential = { passphrase in
                    try await Task.detached(priority: .userInitiated) { try BackupCredential.derive(passphrase: passphrase) }.value
                }) {
        self.store = store; self.backupDirectory = backupDirectory; self.keyStore = keyStore; self.lifecycle = lifecycle; self.localOnly = localOnly; self.deriveCredential = deriveCredential
    }
    public func hasConfiguredKey() throws -> Bool { try keyStore.exists() }
    /// Hidden problem 7: nil when the store cannot tell; false when the key lives on this phone only (no iCloud Keychain copy).
    public func keyIsSynced() -> Bool? { keyStore.isSynced() }
    public func recoveryKey() throws -> String? { try keyStore.load()?.recoveryKey }
    /// Adds a typed recovery key, so backups made with it open here. A malformed key changes nothing.
    public func useRecoveryKey(_ text: String) throws {
        guard let credential = BackupCredential(recoveryKey: text) else { throw DataError.invalidValue("مفتاح الاستعادة غير صحيح؛ تأكد من نسخه كاملًا.") }
        try keyStore.save(credential)
    }
    /// Owner, 29 Nov 2026: backups need no password. The first time, a random key is made and kept in iCloud Keychain.
    @discardableResult public func ensureKey() throws -> Bool {
        guard try keyStore.load() == nil else { return false }
        try keyStore.save(.random()); return true
    }
    public func configurePassphrase(_ passphrase: String, validation: @MainActor () throws -> Void = {}) async throws {
        let credential = try await deriveCredential(passphrase)
        try Task.checkCancellation(); try validation()
        try keyStore.save(credential)
    }
    /// T04: a new passphrase replaces the stored key. New backups open with it; older ones still need the passphrase they were made with.
    public func replacePassphrase(_ passphrase: String, validation: @MainActor () throws -> Void = {}) async throws {
        try await configurePassphrase(passphrase, validation: validation)
    }
    public func catalog() throws -> [BackupReceipt] {
        guard FileManager.default.fileExists(atPath:catalogURL.path) else { return [] }
        return try JSONDecoder().decode([BackupReceipt].self,from:Data(contentsOf:catalogURL)).sorted { a,b in a.createdAt == b.createdAt ? a.id.uuidString > b.id.uuidString : a.createdAt > b.createdAt }
    }
    /// RD4: the plaintext size a backup of the current data would have, shown before the user schedules one.
    public func estimatedBytes() throws -> Int { BackupBookFiles.estimatedBytes(try currentRecords()) }
    public func status() throws -> BackupStatus {
        guard FileManager.default.fileExists(atPath:statusURL.path) else { return .init(lastSuccessAt:nil,lastResult:"never",localOnly:localOnly) }
        return try JSONDecoder().decode(BackupStatus.self,from:Data(contentsOf:statusURL))
    }
    public func export(kind: BackupKind = .manual, passphrase: String? = nil, progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation(), now: Date = Date(), authorization: @MainActor () async throws -> Void = {}) async throws -> BackupReceipt {
        let lease = try await beginOperation()
        defer { finishOperation(lease:lease) }
        do { try await authorization(); try cancellation.check(); return try await exportUnderLease(kind:kind,passphrase:passphrase,progress:progress,cancellation:cancellation,now:now) }
        catch { try? recordFailure(error); throw error }
    }
    /// The plain export is one in-memory ZIP, so file-backed media come back inline for it (V20). Over the ZIP's 512 MiB bound the
    /// export says so in Arabic instead of failing later; a split by date is the answer for a big diary.
    nonisolated static func hydratingFileMedia(_ rows: [DataRecord], from store: MediaFileStore, cancellation: BackupCancellation,
                                               tooLarge: String = "حجم الصور والمقاطع أكبر من أن يُصدَّر ملفًا واحدًا مفتوحًا. استعمل النسخة الاحتياطية المشفّرة، أو صدّر الأيام على دفعات.") throws -> [DataRecord] {
        var rows = rows
        let targets = rows.indices.filter { rows[$0].model == "Media" && rows[$0].fields["storage"]?.string == Media.fileStorage && rows[$0].isLive && rows[$0].fields["state"] == .string("ok") }
        let total = targets.reduce(0) { $0 + Int(rows[$1].fields["sizeBytes"]?.number ?? 0) }
        guard total <= 400 * 1024 * 1024 else { throw DataError.invalidValue(tooLarge) }
        for i in targets {
            try cancellation.check()
            let sha = rows[i].fields["sha256"]?.string ?? "", size = Int(rows[i].fields["sizeBytes"]?.number ?? -1)
            // A file that is gone from this phone leaves its row as a lost medium; it never stops the export.
            // A file that is only in the shared iCloud Drive copy is fetched first (a bounded wait; the export is already limited to 400 MiB).
            _ = store.materializeFromCloud(sha256: sha, size: size, timeout: 120)
            guard store.exists(sha256: sha, size: size), let bytes = try? store.read(sha256: sha) else {
                rows[i].fields["data"] = .null; rows[i].fields["storage"] = .string(""); rows[i].fields["state"] = .string("missing"); continue
            }
            rows[i].fields["data"] = try JSONValue.encode(bytes); rows[i].fields["storage"] = .string("")
        }
        return rows
    }

    /// Captures logical rows under the same app writer barrier as encrypted backups.
    /// The share URL points to a dedicated ZIP, never to a live managed generation.
    public func exportPlain(progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation(), now: Date = Date(), authorization: @MainActor () async throws -> Void = {}) async throws -> URL {
        let lease = try await beginOperation()
        defer { finishOperation(lease: lease) }
        try await authorization()
        try cancellation.check()
        let rows = try currentRecords()
        try RecordValidator.validate(rows); try BackupCodec.validateTypedRows(rows)
        let exports = backupDirectory.appendingPathComponent("PlainExports")
        let directory = exports.appendingPathComponent(UUID().uuidString)
        let mediaStore = store.mediaFiles
        return try await background(cancellation) {
            let rows = try Self.hydratingFileMedia(rows, from: mediaStore, cancellation: cancellation)
            let bytes = try PortableExportCodec.export(records: rows, now: now, cancellation: cancellation)
            _ = try PortableExportCodec.validateContents(bytes, cancellation: cancellation)
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withFullDate]
            let destination = directory.appendingPathComponent("Madar-\(formatter.string(from: now))-plain.zip")
            let partial = directory.appendingPathComponent("Export.partial")
            var completed = false
            defer { if !completed { try? FileManager.default.removeItem(at: directory) } }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.complete
            #endif
            guard FileManager.default.createFile(atPath: partial.path, contents: nil, attributes: attributes) else { throw DataError.invalidBackup }
            let handle = try FileHandle(forWritingTo: partial)
            do {
                var offset = 0
                while offset < bytes.count {
                    try cancellation.check()
                    let end = min(offset + 64 * 1024, bytes.count)
                    try handle.write(contentsOf: bytes.subdata(in: offset..<end)); offset = end
                    progress(.init(phase: .writing, completedUnits: Int64(offset), totalUnits: Int64(bytes.count)))
                }
                try handle.synchronize(); try handle.close(); try cancellation.check()
                guard rename(partial.path, destination.path) == 0 else { throw DataError.invalidBackup }
            } catch { try? handle.close(); throw error }
            completed = true
            // An unencrypted export lives only until the next one succeeds: earlier copies (shared, closed or left by a quit) go.
            for old in (try? FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != directory.lastPathComponent {
                try? FileManager.default.removeItem(at: old)
            }
            progress(.init(phase: .completed, completedUnits: 1, totalUnits: 1))
            return destination
        }
    }
    public func preview(file: URL, passphrase: String? = nil, poolRoot: URL? = nil, progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation()) async throws -> RestorePreview {
        // T04: without a typed passphrase the key kept on this device (Keychain, this device only) opens this device's backups.
        // 29 Nov 2026: every key this phone knows (its own and those synced from the owner's other iPhones) is tried in turn.
        let candidates: [BackupCredential?] = passphrase == nil ? try keyStore.candidates() : [nil]
        guard !candidates.isEmpty else { throw BackupOperationError.backupNotConfigured }
        let roots = poolRoots(near: file) + (poolRoot.map { [$0] } ?? [])
        let value = try await background(cancellation) {
            var lastError: any Error = BackupOperationError.backupNotConfigured
            for storedCredential in candidates {
                try cancellation.check()
                do {
                    let validated = try BackupArtifact.validateContents(file: file, passphrase: passphrase, credential: storedCredential, poolRoots: roots, cancellation: cancellation, progress: progress)
                    return (validated, try BackupArtifact.fingerprint(file: file))
                } catch let error as BackupOperationError where error == .cancelled { throw error }
                catch { lastError = error }
            }
            throw lastError
        }
        try cancellation.check(); try BackupCodec.validateTypedRows(value.0.records)
        let lease = StoreLease(lockURL:store.commandLockURL); try lease.acquire(); defer { lease.release() }
        try store.refreshIfNeeded()
        let records = try currentRecords()
        let existingByKey = Dictionary(grouping: records, by: RecordFingerprint.key)
        let backupKeys = Set(value.0.records.map(RecordFingerprint.key))
        let updates = value.0.records.count { incoming in
            existingByKey[RecordFingerprint.key(incoming)]?.contains { $0 != incoming } == true
        }
        let dates = value.0.records.filter(\.isLive).compactMap { row in ["eventAt","endedAt","writtenAt","at","start","createdAt"].compactMap { row.date($0) }.first }
        var warnings = ["تتضمن الأعداد سجلات الحذف والأسماء البديلة.","عند الاستبدال: سيتغيّر هذا على كل أجهزتك بعد تفعيل المزامنة؛ السجلات الحالية الغائبة تصبح محذوفة."]
        if Self.hasMissingBookFiles(value.0.records) {
            warnings.append("النسخة لا تتضمن ملفات بعض الكتب. يحتفظ الاسترجاع بالملفات المطابقة الموجودة على هذا الجهاز؛ وإلا فأعد استيرادها.")
        }
        if let missing = value.0.pool?.missing, missing > 0 {
            warnings.append("تنقص هذه النسخة \(missing) من ملفات الصور أو التسجيلات في مكانها المعتاد. اتركها تُحمَّل من iCloud Drive أو ضعها بجوار النسخة قبل الاستعادة.")
        }
        if store.isCloudBacked { warnings.append("الاستعادة إلى مخزن مرتبط بالسحاب غير متاحة حتى تُثبت المصالحة وانتشار الحذف.") }
        return .init(id:UUID(),fileURL:file,fileName:file.lastPathComponent,createdAt:value.0.manifest.createdAt,counts:Self.counts(value.0.records),currentCounts:Self.counts(records),additions:value.0.records.count { existingByKey[RecordFingerprint.key($0)] == nil },updates:updates,deletions:records.filter { $0.isLive && !backupKeys.contains(RecordFingerprint.key($0)) }.count,earliestDate:dates.min(),latestDate:dates.max(),skippedCount:0,warnings:warnings,validated:value.0,fileHash:value.1,generationID:store.binding.generationID,currentFingerprint:try RecordFingerprint.hash(records),extraPoolRoots:poolRoot.map { [$0] } ?? [])
    }
    public func restore(preview: RestorePreview, mode: RestoreMode, passphrase: String? = nil, progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation(), now: Date = Date(), authorization: @MainActor () async throws -> Void = {}, validation: @MainActor () throws -> Void = {}) async throws -> RestoreResult {
        guard !store.isCloudBacked else { throw BackupOperationError.cloudRestoreUnsupported }
        let lease = try await beginOperation()
        var preserveRecovery = false; var stagedGeneration: UUID?
        defer { finishOperation(lease:lease,preserveRecovery:preserveRecovery) }
        do {
            guard !store.isCloudBacked else { throw BackupOperationError.cloudRestoreUnsupported }
            try await authorization(); try validation(); try cancellation.check()
            let fileHash = try await background(cancellation) { try BackupArtifact.fingerprint(file: preview.fileURL) }
            try validation(); try cancellation.check()
            guard fileHash == preview.fileHash, preview.generationID == store.binding.generationID else { throw BackupOperationError.stalePreview }
            let current = try currentRecords(); guard try RecordFingerprint.hash(current) == preview.currentFingerprint else { throw BackupOperationError.stalePreview }
            if let passphrase { let verified = try await background(cancellation) { try BackupArtifact.validateContents(file: preview.fileURL,passphrase:passphrase,cancellation:cancellation,progress:progress) }; guard try RecordFingerprint.hash(verified.records) == RecordFingerprint.hash(preview.validated.records) else { throw BackupOperationError.stalePreview } }
            try validation(); try cancellation.check()
            guard try hasConfiguredKey() else { throw BackupOperationError.backupNotConfigured }
            progress(.init(phase:.automaticBackup,completedUnits:0,totalUnits:1))
            let safety = try await exportUnderLease(kind:.safety,passphrase:nil,progress:progress,cancellation:cancellation,now:now,retaining:preview.fileHash)
            progress(.init(phase:.automaticBackup,completedUnits:1,totalUnits:1)); try validation(); try cancellation.check()
            let writerContext = ModelContext(store.container); writerContext.autosaveEnabled = false
            let writer = try SettingsStore(context:writerContext).writerIDForWrite(now:now); try writerContext.save()
            let plan = try Self.plan(existing:current,incoming:preview.validated.records,mode:mode,now:now,writerID:writer)
            let restoredCount = RecordFingerprint.changeCount(from: current, to: plan)
            // Every medium the result names must be in the media file store before anything is staged: a v3 set's come from the pool, and a v1/v2
            // file's inline bytes move into the store here. A medium that cannot be found stops the restore with nothing changed.
            let mediaStore = store.mediaFiles, pool = preview.validated.pool, roots = poolRoots(near: preview.fileURL) + preview.extraPoolRoots
            let planned = try await background(cancellation) { try BackupArtifact.materializeMedia(in: plan, pool: pool, poolRoots: roots, store: mediaStore, cancellation: cancellation, progress: progress) }
            try cancellation.check()
            let id = UUID(); stagedGeneration = id
            var journal = RestoreJournal(operationID:UUID(),oldGenerationID:store.binding.generationID,newGenerationID:id,phase:.preparing,hooksPending:true,keepSessionDrafts:mode == .merge)
            try DurableFiles.encode(journal,to:store.journalURL); try checkpoint(.afterJournal)
            try await stage(records:planned,id:id,cancellation:cancellation,progress:progress,now:now)
            try checkpoint(.afterStagingSave); try validation(); try cancellation.check()
            journal.phase = .ready; try DurableFiles.encode(journal,to:store.journalURL); try checkpoint(.afterReady)
            // Cancellation is accepted until the commit point. After promotion the result is committed.
            try validation(); try cancellation.check(); progress(.init(phase:.promoting,completedUnits:0,totalUnits:1))
            try store.promote(id); try checkpoint(.afterPointer)
            journal.phase = .promoted; try DurableFiles.encode(journal,to:store.journalURL)
            lifecycle.bindContainer(store.container)
            let warnings = await finishHooks(generationID:id)
            try checkpoint(.afterHooks)
            if warnings.isEmpty { try FileManager.default.removeItem(at:store.journalURL) }
            progress(.init(phase:.completed,completedUnits:1,totalUnits:1))
            return .init(generationID:id,restoredCount:restoredCount,skippedCount:0,automaticBackup:safety,warnings:warnings,container:store.container)
        } catch {
            if case BackupOperationError.simulatedInterruption = error { preserveRecovery = true }
            else if let journal = store.journal(), store.binding.generationID == journal.newGenerationID { preserveRecovery = true }
            if !preserveRecovery {
                if let id = stagedGeneration { try? FileManager.default.removeItem(at:store.generationDirectory(id)) }
                if FileManager.default.fileExists(atPath:store.journalURL.path) { try? FileManager.default.removeItem(at:store.journalURL) }
            }
            throw error
        }
    }
    /// Resume snapshot/history invalidation after a committed restore interrupted before the lifecycle hooks completed.
    public func completeRecovery() async throws -> [String] {
        let lease = try await beginOperation(); defer { finishOperation(lease:lease) }
        guard let journal = store.journal(), journal.phase == .promoted else { return [] }
        lifecycle.bindContainer(store.container); let warnings = await finishHooks(generationID:store.binding.generationID)
        if warnings.isEmpty { try FileManager.default.removeItem(at:store.journalURL) }; return warnings
    }
    @discardableResult public func recoverPendingLifecycle() async throws -> [String] { try await completeRecovery() }
    public func performScheduledBackupIfDue(schedule: BackupSchedule, now: Date = Date(), progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation()) async throws -> BackupReceipt? {
        guard schedule.isDue(lastSuccess:try status().lastSuccessAt,now:now) else { return nil }
        return try await export(kind:.automatic,progress:progress,cancellation:cancellation,now:now)
    }
    /// Local account partitioning only; CloudKit rotations are refused until delete propagation is verified.
    public func rotateLocalStore(accountHash: String?, preservingCurrentRows: Bool, progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }, cancellation: BackupCancellation = BackupCancellation(), now: Date = Date()) async throws -> RestoreResult {
        guard !store.isCloudBacked else { throw BackupOperationError.cloudRestoreUnsupported }
        let lease = try await beginOperation(); var preserveRecovery = false; let id = UUID()
        defer { finishOperation(lease:lease,preserveRecovery:preserveRecovery) }
        do {
            guard !store.isCloudBacked else { throw BackupOperationError.cloudRestoreUnsupported }
            guard try hasConfiguredKey() else { throw BackupOperationError.backupNotConfigured }
            let safety = try await exportUnderLease(kind:.safety,passphrase:nil,progress:progress,cancellation:cancellation,now:now)
            let records = preservingCurrentRows ? try currentRecords() : []
            var journal = RestoreJournal(operationID:UUID(),oldGenerationID:store.binding.generationID,newGenerationID:id,phase:.preparing,hooksPending:true)
            try DurableFiles.encode(journal,to:store.journalURL); try checkpoint(.afterJournal)
            try await stage(records:records,id:id,cancellation:cancellation,progress:progress,now:now); try checkpoint(.afterStagingSave)
            journal.phase = .ready; try DurableFiles.encode(journal,to:store.journalURL); try cancellation.check(); try checkpoint(.afterReady)
            try store.promote(id,accountHash:accountHash); try checkpoint(.afterPointer); journal.phase = .promoted; try DurableFiles.encode(journal,to:store.journalURL)
            lifecycle.bindContainer(store.container); let warnings = await finishHooks(generationID:id)
            if warnings.isEmpty { try FileManager.default.removeItem(at:store.journalURL) }
            return .init(generationID:id,restoredCount:records.count,skippedCount:0,automaticBackup:safety,warnings:warnings,container:store.container)
        } catch {
            if case BackupOperationError.simulatedInterruption = error { preserveRecovery = true }
            else if store.binding.generationID == id { preserveRecovery = true }
            if !preserveRecovery { try? FileManager.default.removeItem(at:store.generationDirectory(id)); try? FileManager.default.removeItem(at:store.journalURL) }; throw error
        }
    }
    private func beginOperation() async throws -> StoreLease {
        guard !store.isBusy else { throw BackupOperationError.busy }; store.setBusy(true)
        do {
            try await lifecycle.quiesce()
            let lease = StoreLease(lockURL:store.commandLockURL); try lease.acquire(); try store.refreshIfNeeded(); try lease.beginMaintenance(operationID:UUID()); return lease
        } catch { store.setBusy(false); lifecycle.resume(); throw error }
    }
    private func finishOperation(lease: StoreLease,preserveRecovery: Bool = false) {
        if !preserveRecovery { try? lease.endMaintenance() }
        lease.release(); store.setBusy(false); if !preserveRecovery { lifecycle.resume() }
    }
    private func currentRecords() throws -> [DataRecord] { let context = ModelContext(store.container); context.autosaveEnabled = false; return try RecordBridge.all(context) }
    /// Reads every synced row through its own context, so a big store is read off the main actor. Used only inside one synchronous
    /// background closure; the operation lease and quiesced lifecycle keep writers out while it runs, as for `currentRecords()`.
    nonisolated static func readRecords(_ container: ModelContainer) throws -> [DataRecord] {
        let context = ModelContext(container); context.autosaveEnabled = false; return try RecordBridge.all(context)
    }
    private func exportUnderLease(kind: BackupKind, passphrase: String?, progress: @escaping @Sendable (BackupProgress) -> Void, cancellation: BackupCancellation, now: Date, retaining sourceHash: String? = nil) async throws -> BackupReceipt {
        try cancellation.check()
        let generationID = store.binding.generationID
        // Manual and automatic (weekly) backups read the store off the main actor; the safety copy a restore or rotation takes keeps its read where it was.
        let container = store.container
        let rows = kind == .safety ? try currentRecords() : try await background(cancellation) { try Self.readRecords(container) }
        let budget = bookBudget
        // A store with any medium in the media file store writes a v3 set (media once, in the encrypted pool); older stores keep v1/v2 untouched.
        // A manual export is the one file the owner hands to a share sheet, so it cannot lean on a pool beside it: it carries its media inline
        // (up to the same limit as the plain export); an automatic or safety copy keeps its media in the pool.
        let pooled = kind != .manual && rows.contains { $0.model == "Media" && $0.isLive && $0.fields["storage"]?.string == Media.fileStorage && $0.fields["state"] == .string("ok") }
        let mediaStore = store.mediaFiles
        // SwiftData stays on its owning actor. The immutable projection needs only the captured rows and budget.
        let (archived, excludedBooks, counts, incremental, count, recordsHash) = try await background(cancellation) {
            // The archive writer verifies each media payload's hash and size. Validate the row shape without copying those bytes.
            try cancellation.check()
            let rows = kind == .manual
                ? try Self.hydratingFileMedia(rows, from: mediaStore, cancellation: cancellation,
                                              tooLarge: "حجم الصور والمقاطع أكبر من أن يُحفظ في نسخة يدوية واحدة. النسخة التلقائية في iCloud تحفظها كاملة؛ أو صدّر الأيام على دفعات.")
                : rows
            try RecordValidator.validate(rows.map { row in
                guard row.model == "Media", row.fields["data"] != nil else { return row }
                var metadata = row
                metadata.fields["data"] = .null
                return metadata
            })
            try cancellation.check()
            // The pool has no archive budget: nothing is left out of a v3 set.
            let fitted = pooled ? (records: rows, excluded: [BackupBookExclusion]()) : BackupBookFiles.fitting(rows, budget: budget)
            let incremental = !pooled && kind != .manual && fitted.records.contains { $0.model == "Media" && $0.fields["data"] != .null }
            let count = incremental ? BackupArtifact.envelopeCount(records: fitted.records) : 1
            let recordsHash = kind == .automatic && passphrase == nil ? try RecordFingerprint.hash(fitted.records) : nil
            return (fitted.records, fitted.excluded, Self.counts(rows), incremental, count, recordsHash)
        }
        try cancellation.check()
        var entries = try catalog()
        var recordsFingerprint: String?
        let credential: BackupCredential; let prefixes: [Data]
        if let passphrase {
            var fresh = try await background(cancellation) { try BackupCredential.derive(passphrase:passphrase) }
            prefixes = try (0..<count).map { _ in try fresh.reserveNoncePrefix() }; credential = fresh
        } else {
            guard var stored = try keyStore.load() else { throw BackupOperationError.backupNotConfigured }
            if let recordsHash {
                let fingerprint = BackupCodec.hash(stored.salt + Data(recordsHash.utf8))
                recordsFingerprint = fingerprint
                if let latest = entries.first(where: { $0.kind == .automatic }),
                   latest.generationID == generationID, latest.recordsFingerprint == fingerprint,
                   (0..<300).contains(now.timeIntervalSince(latest.createdAt)),
                   try await background(cancellation, operation: {
                       (try? BackupArtifact.fingerprint(file: latest.fileURL)) == latest.sha256
                   }) {
                    try cancellation.check()
                    progress(.init(phase: .completed, completedUnits: 1, totalUnits: 1))
                    return latest
                }
            }
            prefixes = try (0..<count).map { _ in try stored.reserveNoncePrefix() }
            try keyStore.save(stored); credential = stored
        }
        let prefix = prefixes[0]
        let directory = backupDirectory; let id = UUID()
        let previous = incremental ? entries.first(where: { $0.fileURL.pathExtension == "madarbackupset" })?.fileURL : nil
        var receipt: BackupReceipt
        let mediaOutcome = MediaOutcomeBox()
        if pooled {
            receipt = try await background(cancellation) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withFullDate]
                let destination = directory.appendingPathComponent("Madar-\(formatter.string(from: now))-\(id.uuidString).madarbackupset")
                let partial = destination.appendingPathExtension("partial")
                defer { try? FileManager.default.removeItem(at: partial) }
                let written = try BackupArtifact.writePackageV3(records: archived, to: partial, poolRoot: directory, mediaStore: mediaStore, credential: credential,
                                                                prefix: prefix, now: now, cancellation: cancellation, progress: progress)
                mediaOutcome.set(lost: written.lostMedia, cloudOnly: written.cloudOnlyMedia)
                let hash = try BackupArtifact.fingerprint(file: partial)
                try cancellation.check()
                guard rename(partial.path, destination.path) == 0 else { throw DataError.invalidBackup }
                let fd = open(directory.path, O_RDONLY); if fd >= 0 { _ = fsync(fd); close(fd) }
                return BackupReceipt(id: id, fileURL: destination, createdAt: now, kind: kind, generationID: generationID, sha256: hash, counts: counts)
            }
        } else if incremental {
            receipt = try await background(cancellation) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withFullDate]
                let destination = directory.appendingPathComponent("Madar-\(formatter.string(from: now))-\(id.uuidString).madarbackupset")
                let partial = destination.appendingPathExtension("partial")
                defer { try? FileManager.default.removeItem(at: partial) }
                try BackupArtifact.writePackage(records: archived, to: partial, previous: previous, credential: credential,
                                                prefixes: prefixes, now: now, cancellation: cancellation, progress: progress)
                let hash = try BackupArtifact.fingerprint(file: partial)
                try cancellation.check()
                guard rename(partial.path, destination.path) == 0 else { throw DataError.invalidBackup }
                let fd = open(directory.path, O_RDONLY); if fd >= 0 { _ = fsync(fd); close(fd) }
                return BackupReceipt(id: id, fileURL: destination, createdAt: now, kind: kind, generationID: generationID,
                                     sha256: hash, counts: counts)
            }
        } else {
            receipt = try await background(cancellation) {
                let archive = try BackupCodec.archive(records:archived,now:now); try cancellation.check()
                let encrypted = try BackupCodec.seal(archive:archive,credential:credential,noncePrefix:prefix,now:now,cancellation:cancellation,progress:progress)
                // Verify bytes before making a finished file visible or pruning previous automatic backups.
                _ = try BackupCodec.validateContents(encrypted,credential:credential,cancellation:cancellation)
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withFullDate]; let name = "Madar-\(formatter.string(from:now))-\(id.uuidString).madarbackup"
                let destination = directory.appendingPathComponent(name); let partial = directory.appendingPathComponent(name+".partial")
                defer { try? FileManager.default.removeItem(at:partial) }
                guard FileManager.default.createFile(atPath:partial.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw DataError.invalidBackup }
                let handle = try FileHandle(forWritingTo:partial)
                do {
                    let size = 64*1024; var offset = 0
                    while offset < encrypted.count { try cancellation.check(); let end = min(offset+size,encrypted.count); try handle.write(contentsOf:encrypted.subdata(in:offset..<end)); offset = end; progress(.init(phase:.writing,completedUnits:Int64(offset),totalUnits:Int64(encrypted.count))) }
                    try handle.synchronize(); try handle.close(); try cancellation.check()
                    guard rename(partial.path,destination.path) == 0 else { throw DataError.invalidBackup }
                    let fd = open(directory.path,O_RDONLY); if fd >= 0 { _ = fsync(fd); close(fd) }
                } catch { try? handle.close(); throw error }
                return BackupReceipt(id:id,fileURL:destination,createdAt:now,kind:kind,generationID:generationID,sha256:BackupCodec.hash(encrypted),counts:counts)
            }
        }
        receipt.recordsFingerprint = recordsFingerprint
        entries.append(receipt)
        try DurableFiles.encode(entries,to:catalogURL)
        if kind != .safety {
            try DurableFiles.encode(BackupStatus(lastSuccessAt:now,lastResult:"success",localOnly:localOnly,excludedBooks:excludedBooks,mediaLost:mediaOutcome.lost,mediaCloudOnly:mediaOutcome.cloudOnly),to:statusURL)
            try persistDeviceBackupStatus(at:now,result:"success")
        }
        try prune(entries, after: receipt, retaining: sourceHash)
        sweepUnusedMedia(rows: rows)
        progress(.init(phase:.completed,completedUnits:1,totalUnits:1)); return receipt
    }
    /// After a backup (still under the lease, so no import or restore is writing): drop pool objects no retained set names, and media files no row
    /// names, each only after its grace period. A doubt about any set or ledger deletes nothing.
    private func sweepUnusedMedia(rows: [DataRecord]) {
        let sets = ((try? FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "madarbackupset" }
        BackupPool.sweep(poolRoot: backupDirectory, setDirectories: sets)
        let live = Set(rows.filter { $0.model == "Media" && $0.fields["storage"]?.string == Media.fileStorage }.compactMap { $0.fields["sha256"]?.string })
        store.mediaFiles.sweep(live: live)
    }
    private func prune(_ entries: [BackupReceipt], after receipt: BackupReceipt, retaining sourceHash: String?) throws {
        guard let limit = receipt.kind.retentionLimit else { return }
        let group = entries.filter { $0.kind == receipt.kind }
        let protectedIDs = Set(group.filter { $0.id == receipt.id || $0.sha256 == sourceHash }.map(\.id))
        let others = group.filter { !protectedIDs.contains($0.id) }.sorted { a, b in
            a.createdAt == b.createdAt ? a.id.uuidString > b.id.uuidString : a.createdAt > b.createdAt
        }
        let removed = others.dropFirst(max(0, limit - protectedIDs.count))
        guard !removed.isEmpty else { return }
        let allowedParent = backupDirectory.standardizedFileURL.path
        for receipt in removed where receipt.fileURL.deletingLastPathComponent().standardizedFileURL.path == allowedParent {
            if FileManager.default.fileExists(atPath:receipt.fileURL.path) { try FileManager.default.removeItem(at:receipt.fileURL) }
        }
        let ids = Set(removed.map(\.id)); try DurableFiles.encode(entries.filter { !ids.contains($0.id) },to:catalogURL)
    }
    private func recordFailure(_ error: any Error) throws {
        let previous = try status(); let result = error is CancellationError || (error as? BackupOperationError) == .cancelled ? "cancelled" : "failed"
        try DurableFiles.encode(BackupStatus(lastSuccessAt:previous.lastSuccessAt,lastResult:result,localOnly:localOnly,excludedBooks:previous.excludedBooks,mediaLost:previous.mediaLost,mediaCloudOnly:previous.mediaCloudOnly),to:statusURL)
    }
    private func persistDeviceBackupStatus(at date: Date,result: String) throws {
        let context = ModelContext(store.container); context.autosaveEnabled = false; let writer = try SettingsStore(context:context).writerIDForWrite(now:date)
        for (key,value) in ["sys.lastBackupAt":try JSONValue.encode(date),"sys.lastBackupResult":JSONValue.string(result)] {
            let row = try context.fetch(FetchDescriptor<DeviceSetting>()).first { $0.key == key } ?? DeviceSetting()
            if row.modelContext == nil { row.id = StableIdentity.uuid(for:"DeviceSetting:\(key)"); context.insert(row) }
            row.key = key; row.valueJSON = try value.canonicalData(); row.writerID = writer; row.updatedAt = StableIdentity.monotonic(now:date,previous:row.updatedAt)
        }
        try context.save()
    }
    private func stage(records: [DataRecord], id: UUID, cancellation: BackupCancellation, progress: @Sendable (BackupProgress) -> Void, now: Date) async throws {
        try RecordValidator.validate(records); let directory = store.generationDirectory(id)
        let staging = try MadarContainerFactory.makeSyncedStaging(at:directory); let context = ModelContext(staging); context.autosaveEnabled = false
        for (index,row) in records.enumerated() {
            try cancellation.check(); try RecordBridge.insert(row,in:context); progress(.init(phase:.staging,completedUnits:Int64(index+1),totalUnits:Int64(records.count)))
            if index % 64 == 63 { await Task.yield(); try cancellation.check() }
        }
        try cancellation.check(); try context.save()
        let copied = try RecordBridge.all(context); guard copied.count == records.count, try RecordFingerprint.hash(copied) == RecordFingerprint.hash(records) else { throw BackupOperationError.invalidManagedStore }
        try DurableFiles.encode(GenerationReady(version:1,generationID:id,recordsHash:try RecordFingerprint.hash(copied),createdAt:now),to:directory.appendingPathComponent("GenerationReady.json"))
    }
    private func checkpoint(_ point: Checkpoint) throws { if interruption == point { throw BackupOperationError.simulatedInterruption(point.rawValue) } }
    private func finishHooks(generationID: UUID) async -> [String] {
        var warnings: [String] = []
        do {
            let context = ModelContext(store.container); context.autosaveEnabled = false
            // Restore changes facts. A model-name conversion preserves every fact and local row.
            if store.journal()?.preserveDeviceRows != true {
                for row in try context.fetch(FetchDescriptor<PageSchedule>()) { context.delete(row) }
                if store.journal()?.keepSessionDrafts != true { for row in try context.fetch(FetchDescriptor<SessionDraft>()) { context.delete(row) } }
                for row in try context.fetch(FetchDescriptor<ProcessingJob>()) { context.delete(row) }
            }
            if context.hasChanges { try context.save() }
        } catch { warnings.append("تعذّر إبطال الجدولة والمسودات والمهام؛ ستُعاد المحاولة عند الفتح.") }
        do { try await lifecycle.rebuildSnapshots(store.container) } catch { warnings.append("تعذّر تحديث اللقطات؛ ستُعاد المحاولة عند الفتح.") }
        do { try await lifecycle.resetHistory(generationID) } catch { warnings.append("تعذّر إعادة ضبط سجل المزامنة؛ ستُعاد المحاولة عند الفتح.") }
        return warnings
    }
    private func background<T: Sendable>(_ cancellation: BackupCancellation, operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await withTaskCancellationHandler { try await Task.detached(priority:.userInitiated,operation:operation).value } onCancel: { cancellation.cancel() }
    }
    nonisolated private static func readBounded(_ url: URL) throws -> Data {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0; guard size > 0, size <= 512*1024*1024 else { throw DataError.invalidBackup }; return try Data(contentsOf:url,options:.mappedIfSafe)
    }
    nonisolated private static func counts(_ records: [DataRecord]) -> [String:Int] { Dictionary(uniqueKeysWithValues:MadarSchema.syncedNames.map { name in (name,records.filter { $0.model == name }.count) }) }
    nonisolated private static func hasMissingBookFiles(_ records: [DataRecord]) -> Bool {
        let bookMediaIDs = Set(records.lazy
            .filter { $0.model == "Book" && $0.isLive }
            .compactMap { record -> UUID? in
                guard let rawID = record.fields["mediaID"]?.string else { return nil }
                return UUID(uuidString: rawID)
            })
        return records.contains { row in
            row.model == "Media" && row.isLive && bookMediaIDs.contains(row.id)
                && row.fields["kind"] == .string("doc")
                && row.fields["state"] == .string("missing")
                && (row.fields["data"] == nil || row.fields["data"] == .null)
        }
    }
    static func plan(existing: [DataRecord], incoming: [DataRecord], mode: RestoreMode, now: Date, writerID: String) throws -> [DataRecord] {
        if existing.isEmpty { return incoming } // Clean restore preserves every timestamp, alias, tombstone and media byte.
        return BackupBookFiles.retainingLocalFiles(try planned(existing:existing,incoming:incoming,mode:mode,now:now,writerID:writerID),existing:existing)
    }
    /// A book removed for good keeps only an emptied tombstone. Nothing an older backup carries for it may come back live:
    /// its highlights, notes, words, cover/ink media and the book's own file (known from the incoming book row).
    static func droppingPurgedBookDependents(_ incoming: [DataRecord], existing: [DataRecord]) -> [DataRecord] {
        let purged = Set(existing.filter { $0.model == "Book" && $0.deletedAt != nil && $0.fields["title"] == .string("") }.map(\.id))
        guard !purged.isEmpty else { return incoming }
        let purgedText = Set(purged.map(\.uuidString))
        let fileIDs = Set(incoming.filter { $0.model == "Book" && purged.contains($0.id) }.compactMap { $0.fields["mediaID"]?.string })
        let otherBooksFiles = Set(incoming.filter { $0.model == "Book" && !purged.contains($0.id) && $0.isLive }.compactMap { $0.fields["mediaID"]?.string })
        return incoming.filter { row in
            guard row.isLive else { return true }
            switch row.model {
            case "Highlight", "UserWord": return !(row.fields["bookID"]?.string.map(purgedText.contains) ?? false)
            case "NotebookNote":
                guard let target = row.fields["targetID"]?.string, purgedText.contains(target) else { return true }
                // The purge keeps a book's own «general» notes (only the Goodreads private note goes with it): they stay too.
                let goodreads = StableIdentity.uuid(for: "GoodreadsPrivateNote:\(target)")
                return row.fields["link"]?.string == "general" && row.id != goodreads
            case "Media":
                if fileIDs.contains(row.id.uuidString) && !otherBooksFiles.contains(row.id.uuidString) { return false }
                guard let source = row.fields["sourceID"]?.string else { return true }
                return !purgedText.contains { source == "book-cover:" + $0 || source.hasPrefix("pdf-ink:" + $0 + ":") }
            default: return true
            }
        }
    }
    private static func replacement(_ incoming: DataRecord, over current: DataRecord?, now: Date, writerID: String) throws -> DataRecord {
        var row = incoming
        let previous = max(row.date("updatedAt") ?? .distantPast, current?.date("updatedAt") ?? .distantPast)
        let stamp = StableIdentity.monotonic(now:now,previous:previous)
        let barrier = [row.deletedAt, row.date("deletionBarrierAt"), current?.deletedAt, current?.date("deletionBarrierAt")].compactMap { $0 }.max()
        try row.set(stamp, for: "updatedAt")
        try row.set(writerID, for: "writerID")
        try row.set(barrier, for: "deletionBarrierAt")
        if row.isLive { try row.set(max(stamp, (barrier ?? .distantPast).addingTimeInterval(0.001)), for: "restoredAt") }
        return row
    }
    private static func planned(existing: [DataRecord], incoming: [DataRecord], mode: RestoreMode, now: Date, writerID: String) throws -> [DataRecord] {
        let incomingKept = Self.droppingPurgedBookDependents(incoming, existing: existing)
        // Old stores can contain duplicate identities. Match the first row, as in a linear lookup.
        let existingIndices = Dictionary(existing.indices.map { (RecordFingerprint.key(existing[$0]), $0) }, uniquingKeysWith: { first, _ in first })
        if mode == .merge {
            var rows = existing
            var indices = existingIndices
            for record in incomingKept {
                let key = RecordFingerprint.key(record)
                if let index = indices[key] {
                    let local = rows[index]
                    if local.isLive && record.deletedAt != nil { continue }
                    if local.deletedAt != nil && record.isLive {
                        if local.model == "Book" && local.fields["title"] == .string("") { continue }
                        rows[index] = try replacement(record, over: local, now: now, writerID: writerID)
                    } else {
                        rows[index] = try RowMerger.mergeVersions(local, record)
                    }
                } else {
                    indices[key] = rows.endIndex
                    rows.append(record)
                }
            }
            return try RowMerger.reconciled(rows)
        }
        let keys = Set(incomingKept.map(RecordFingerprint.key))
        // A book the owner removed for good (emptied tombstone) is not brought back by an older copy inside a backup.
        var rows = try incomingKept.map { incoming -> DataRecord in
            let current = existingIndices[RecordFingerprint.key(incoming)].map { existing[$0] }
            var row = incoming
            if row.model == "Book", row.isLive, let current, current.deletedAt != nil, current.fields["title"] == .string("") {
                row = current
            }
            return try replacement(row, over: current, now: now, writerID: writerID)
        }
        for var absent in existing where !keys.contains(RecordFingerprint.key(absent)) {
            let stamp = StableIdentity.monotonic(now:now,previous:absent.date("updatedAt") ?? .distantPast)
            try absent.set(stamp,for:"updatedAt"); try absent.set(stamp,for:"deletedAt"); try absent.set(stamp,for:"deletionBarrierAt"); try absent.set(writerID,for:"writerID")
            if absent.model == "Media" { absent.fields["data"] = .null; absent.fields["storage"] = .string("") }; rows.append(absent)
        }
        return try RowMerger.reconciled(rows)
    }
}

/// Carries the pooled writer's media counts out of its background closure to the status file.
final class MediaOutcomeBox: @unchecked Sendable {
    private let lock = NSLock(); private var lostValue: Int?; private var cloudValue: Int?
    func set(lost: Int, cloudOnly: Int) { lock.lock(); lostValue = lost; cloudValue = cloudOnly; lock.unlock() }
    var lost: Int? { lock.lock(); defer { lock.unlock() }; return lostValue }
    var cloudOnly: Int? { lock.lock(); defer { lock.unlock() }; return cloudValue }
}
