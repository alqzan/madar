import Foundation
import SwiftData
import CryptoKit
import MadarCore
import MadarData
import MadarPrayer

/// What an import would do, computed before any row is written (N01 «المعاينة قبل الحفظ»).
public struct DayOnePreview: Equatable, Sendable {
    public var actions: [String: DayOneMerge.Action] = [:]
    public var add = 0, update = 0, keepBoth = 0, same = 0, keepMine = 0, tagBackfill = 0
    public var days: [GregorianDay] = []
    /// Distinct files for the entries that will be written, by Media.kind.
    public var mediaFound: [String: Int] = [:]
    public var mediaMissing: [String: Int] = [:]
    /// Kept so older callers compile; a streamed import (P4) has no member size limit, so it stays empty.
    public var mediaTooLarge: [String: Int] = [:]
    public var mediaBytes = 0
    /// Files already in the diary from an earlier run of this export (a resumed import): not read again.
    public var mediaAlreadyHere = 0
    /// P4: what the files still to bring in should come to after shrinking, from the export's own sizes, types, pixels and durations.
    public var estimate: ImportEstimate?
    /// Entries the owner deleted in Madar after an earlier import: they stay deleted (§11).
    public var deletedHere = 0
    /// RD8: each entry's first tag becomes (or joins) a diary project; every tag stays in the archived JSON.
    public var projects: [String] = []
    public var tags: [String] = []
    public var skipped: [DayOneSkip] = []
    public var writes: Int { add + update + keepBoth + tagBackfill }
    public var changed: Int { update + keepBoth + keepMine }
    public var duplicates: Int { same + skipped.filter { $0.reason == .duplicateInFile || $0.reason == .madarExport }.count }
}

/// Stored in ImportBatch.summaryJSON: the counts the result screen shows, and what one undo needs.
/// Every field added after the first release is Optional: synthesized decoding ignores defaults, and old receipts must still decode.
public struct DayOneBatchSummary: Codable, Equatable, Sendable {
    public struct Missing: Codable, Equatable, Sendable { public let kind: String; public let key: String; public let entry: String }
    public struct TagBackfill: Codable, Equatable, Sendable {
        public let entryID: UUID
        public let previousTags: [String]?
        public let appliedTags: [String]
        public let editedInMadar: Bool
        public init(entryID: UUID, previousTags: [String]?, appliedTags: [String], editedInMadar: Bool) {
            self.entryID = entryID; self.previousTags = previousTags; self.appliedTags = appliedTags; self.editedInMadar = editedInMadar
        }
    }
    public var added = 0, updated = 0, keptBoth = 0, unchanged = 0, keptMine = 0, days = 0, deletedHere = 0
    public var mediaFound: [String: Int] = [:]
    public var missing: [Missing] = []
    public var tooLarge: [Missing] = []
    public var skipped: [DayOneSkip] = []
    public var projects: [String] = []
    /// Optional so undo receipts written before the tag field can still be decoded.
    public var restoredTags: Int? = nil
    /// Optional so existing import receipts remain decodable. A backfill changes tags only, and stores the edit
    /// status that was in effect before its updatedAt/import batch metadata was advanced.
    public var tagBackfills: [TagBackfill]? = nil
    /// P4: files that could neither be shrunk nor kept (a failed transcode above 1 GB). Their rows say «missing»; the summary lists
    /// them as «بقي في تصدير داي ون».
    public var leftInExport: [Missing]? = nil
    /// Media key → why this import left it without a file (`MediaGapReason` raw value). Kept across the runs of one batch; a key whose
    /// file arrived later is removed. Owner 13 Dec 2026: one reason per gap instead of one phrase for all.
    public var mediaReasons: [String: String]? = nil
    /// P4: bytes of the originals this batch read, and of what the diary keeps of them.
    public var mediaBytesRead: Int? = nil
    public var mediaBytesStored: Int? = nil
    /// P4: true once the entries, pages and projects are written. A batch without it stopped in its media pass and may be continued.
    public var entriesWritten: Bool? = nil
    public var firstDay: String?
    public var lastDay: String?
    var created: [String: [UUID]] = [:]
    var before: [DataRecord] = []
    var pageOrigins: [String: String] = [:]
    public var undoneAt: Date?
    /// Lines an undo kept because the owner changed them (or revised them) after the import; they count as the owner's from then on.
    public var keptLines: [UUID]? = nil
}

public struct DayOneReceipt: Equatable, Sendable {
    public let batchID: UUID
    public let status: String
    public let summary: DayOneBatchSummary
}

@MainActor public enum DayOneImportHandler {
    struct Context {
        let boundary: DayBoundary
        let home: ActivePlace
        let options: PrayerCalculationOptions
        func key(_ entry: DayOneEntryPlan) -> DayOneDayKey.Resolved {
            DayOneDayKey.resolve(entry, boundary: boundary, home: home) { PrayerTimesEngine.calculate(day: $1, place: $0, options: options) }
        }
    }
    static func environment(_ context: ModelContext) throws -> Context {
        let settings = try SettingsStore(context: context), prayer = try PrayerRepository(context: context)
        return .init(boundary: DayBoundary(rawValue: try settings.value(for: "core.dayStart").string ?? "") ?? .fajr, home: prayer.home, options: prayer.options)
    }
    static func live<T: MadarRecordModel>(_ rows: [T], deleted: KeyPath<T, Date?>, merged: KeyPath<T, UUID?>) -> [T] { rows.filter { $0[keyPath: deleted] == nil && $0[keyPath: merged] == nil } }

    /// Rows that an undone Day One import tombstoned, with the moment of that undo. Only these may be revived by a
    /// re-import; a row the owner deleted in Madar stays deleted (§11 tombstones).
    static func undoneRows(_ context: ModelContext) throws -> [UUID: Date] {
        var result: [UUID: Date] = [:]
        for batch in try context.fetch(FetchDescriptor<ImportBatch>()) where batch.kind == "dayOne" && batch.status == "cancelled" {
            guard let summary = try? JSONDecoder().decode(DayOneBatchSummary.self, from: batch.summaryJSON), let at = summary.undoneAt else { continue }
            for id in summary.created.values.joined() where (result[id] ?? .distantPast) < at { result[id] = at }
        }
        return result
    }
    /// The tombstone is the one that undo wrote (a later delete by the owner moves `deletedAt` past it).
    static func revivable(_ deletedAt: Date?, _ undoneAt: Date?) -> Bool {
        guard let deletedAt, let undoneAt else { return false }
        return abs(deletedAt.timeIntervalSince(undoneAt)) < 0.001
    }

    /// Primary (unbranched) Day One rows by sourceID, with whether the owner changed them in Madar after their last import.
    static func existingEntries(_ context: ModelContext) throws -> [String: (row: Entry, state: DayOneMerge.Existing)] {
        let entries = try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.source == "dayOne" && $0.deletedAt == nil && $0.mergedInto == nil }))
        let revised = Set(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.source == "revision" && $0.deletedAt == nil })).compactMap(\.sourceID))
        let importedBatches = try context.fetch(FetchDescriptor<ImportBatch>())
        let batches = Dictionary(uniqueKeysWithValues: importedBatches.map { ($0.id, $0) })
        let summaries = Dictionary(uniqueKeysWithValues: importedBatches.compactMap { batch in
            (try? JSONDecoder().decode(DayOneBatchSummary.self, from: batch.summaryJSON)).map { (batch.id, $0) }
        })
        let keptLines = Set(summaries.values.flatMap { $0.keptLines ?? [] })
        var result: [String: (Entry, DayOneMerge.Existing)] = [:]
        for row in entries where row.sourceBranch.isEmpty {
            guard let id = row.sourceID else { continue }
            let batchID = row.importBatchID
            let importedAt = batchID.flatMap { summaries[$0]?.undoneAt } ?? batchID.flatMap { batches[$0]?.finishedAt } ?? row.createdAt
            let backfillEditState = batchID.flatMap { summaries[$0]?.tagBackfills?.first(where: { $0.entryID == row.id })?.editedInMadar }
            let edited = revised.contains(row.id.uuidString) || backfillEditState == true || keptLines.contains(row.id) || row.updatedAt > importedAt.addingTimeInterval(1)
            result[id] = (row, .init(hash: row.sourceHash, editedInMadar: edited, tags: row.tags))
        }
        return result
    }

    /// Media rows as plain values: live ones by sourceID, tombstones by id. Only these columns are fetched, so a store that still
    /// holds inline legacy media never loads their bytes here.
    struct MediaState { let id: UUID; let state: String; let storage: String; let sha256: String; let size: Int }
    struct MediaSnapshot {
        var live: [String: MediaState] = [:]; var tombstoned: [UUID: Date] = [:]
        /// The live row for a reference: by its key, else by the identifier an earlier, md5-less export keyed it by.
        func row(for ref: DayOneMediaRef) -> MediaState? { live[ref.key] ?? ref.identifierAlias.flatMap { live[$0] } }
    }
    static func mediaSnapshot(_ context: ModelContext) throws -> MediaSnapshot {
        var descriptor = FetchDescriptor<Media>()
        descriptor.propertiesToFetch = [\.id, \.sourceID, \.state, \.storage, \.sha256, \.sizeBytes, \.deletedAt, \.mergedInto]
        var snapshot = MediaSnapshot()
        for row in try context.fetch(descriptor) {
            if let deletedAt = row.deletedAt { if snapshot.tombstoned[row.id] == nil { snapshot.tombstoned[row.id] = deletedAt }; continue }
            guard row.mergedInto == nil, let key = row.sourceID, snapshot.live[key] == nil else { continue }
            snapshot.live[key] = .init(id: row.id, state: row.state, storage: row.storage, sha256: row.sha256, size: row.sizeBytes)
        }
        return snapshot
    }
    /// A row that needs nothing more: ok, and its bytes are where it says (inline, or a file the store really has). A file-backed row
    /// whose file is gone (a phone restored without its media) is read again from the export.
    static func complete(_ state: MediaState, store: MediaFileStore?) -> Bool {
        guard state.state == "ok" else { return false }
        guard state.storage == Media.fileStorage, let store else { return true }
        // A file the device evicted, but the shared copy holds, is complete too: a re-import must not read and convert it again.
        return store.exists(sha256: state.sha256, size: state.size) || store.isInCloud(sha256: state.sha256, size: state.size)
    }

    public static func preview(_ plan: DayOnePlan, choice: DayOneMerge.Choice = .automatic, context: ModelContext,
                               store: MediaFileStore? = nil, settings: MediaTranscodeSettings = .init()) throws -> DayOnePreview {
        let env = try environment(context), existing = try existingEntries(context)
        // A keep-both branch is keyed by the incoming hash, so the same export never adds it twice.
        let branches = Set(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.source == "dayOne" && $0.deletedAt == nil && $0.mergedInto == nil }))
            .filter { !$0.sourceBranch.isEmpty }.compactMap { row in row.sourceID.map { $0 + ":" + row.sourceBranch } })
        let undone = try undoneRows(context)
        let tombstoned = Dictionary(try context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.source == "dayOne" && $0.deletedAt != nil })).map { ($0.id, $0.deletedAt) },
                                    uniquingKeysWith: { first, _ in first })
        var preview = DayOnePreview(); preview.skipped = plan.skipped
        var days = Set<GregorianDay>(), media: [String: DayOneMediaRef] = [:], tags: [String] = [], firsts: [String] = []
        var resumable: [String: DayOneMediaRef] = [:]
        for entry in plan.entries {
            var action = DayOneMerge.action(hash: entry.hash, existing: existing[entry.sourceID]?.state, choice: choice, incomingTags: entry.tags)
            if action == .keepBoth, branches.contains(entry.sourceID + ":" + entry.hash) { action = .same }
            if action == .add || action == .keepBoth {
                let id = StableIdentity.uuid(for: "DayOneEntry:" + entry.sourceID + (action == .keepBoth ? ":" + entry.hash : ""))
                if let deletedAt = tombstoned[id], !revivable(deletedAt, undone[id]) {
                    preview.actions[entry.sourceID] = .same; preview.deletedHere += 1; continue // written nowhere, counted on its own
                }
            }
            preview.actions[entry.sourceID] = action
            switch action {
            case .add: preview.add += 1
            case .update: preview.update += 1
            case .keepBoth: preview.keepBoth += 1
            case .backfillTags: preview.tagBackfill += 1
            case .same: preview.same += 1
            case .keepMine: preview.keepMine += 1
            }
            // An entry already here (text matches) still owes its incomplete attachments; see the commit's media pass.
            if [.same, .keepMine].contains(action), existing[entry.sourceID] != nil { for ref in entry.media { resumable[ref.key] = ref } }
            guard [.add, .update, .keepBoth, .backfillTags].contains(action) else { continue }
            let day = [.update, .backfillTags].contains(action)
                ? ((try? GregorianDay(existing[entry.sourceID]?.row.dayKey ?? "")) ?? env.key(entry).day)
                : env.key(entry).day
            days.insert(day)
            if action != .backfillTags { for ref in entry.media { media[ref.key] = ref } }
            for tag in entry.tags where !tags.contains(tag) { tags.append(tag) }
            if action != .backfillTags, let first = entry.tags.first, !firsts.contains(first) { firsts.append(first) }
        }
        if !resumable.isEmpty {
            let current = try mediaSnapshot(context)
            for (key, ref) in resumable where media[key] == nil {
                if let row = current.row(for: ref), complete(row, store: store) { continue }
                let stable = StableIdentity.uuid(for: "DayOneMedia:" + key)
                if current.row(for: ref) == nil, let deletedAt = current.tombstoned[stable], !revivable(deletedAt, undone[stable]) { continue }
                media[key] = ref
            }
        }
        preview.days = days.sorted()
        let snapshot = media.isEmpty ? MediaSnapshot() : try mediaSnapshot(context)
        var facts: [MediaItemFacts] = []
        for ref in media.values.sorted(by: { $0.key < $1.key }) {
            if !ref.found { preview.mediaMissing[ref.kind, default: 0] += 1; continue }
            preview.mediaFound[ref.kind, default: 0] += 1; preview.mediaBytes += ref.size
            // An empty member has nothing to estimate (and the policy's rate maths divides by its size).
            if let current = snapshot.row(for: ref), complete(current, store: store) { preview.mediaAlreadyHere += 1 } else if ref.size > 0 { facts.append(ref.transcodeFacts) }
        }
        if !facts.isEmpty { preview.estimate = ImportPreflight.estimate(facts, settings: settings) }
        preview.tags = tags; preview.projects = firsts
        return preview
    }

    // MARK: - Commit

    private struct InjectedFailure: Error {}
    /// The running video export was cancelled because the import paused: redo this item after the pause.
    private struct ItemInterrupted: Error {}
    struct WorkItem { let ref: DayOneMediaRef; let key: String; let rowID: UUID; let note: DayOneBatchSummary.Missing }
    struct Outcome {
        let item: WorkItem; let file: (sha256: String, size: Int)?; let contentType: String; let durationS: Int?; let leftInExport: Bool
        var reason: MediaGapReason? = nil
    }

    /// Compatibility entry point: one context for every batch, and a `(done, total)` progress.
    public static func commit(_ plan: DayOnePlan, archive: some DayOneArchive, fileName: String, fileHash: String, choice: DayOneMerge.Choice = .automatic,
                              context: ModelContext, now: Date, writer: String, media: DayOneMediaPipeline, progress: (@MainActor (Int, Int) -> Void)? = nil,
                              flushBytes: Int = 64 * 1024 * 1024, failAfterFlushForTesting: Bool = false) async throws -> DayOneReceipt {
        let control = DayOneImportControl.single(context, now: now) { value in progress?(value.done, value.total) }
        return try await commit(plan, archive: archive, fileName: fileName, fileHash: fileHash, choice: choice, media: media, control: control, writer: writer,
                                batchBytes: flushBytes, failAfterFlushForTesting: failAfterFlushForTesting)
    }

    /// Writes one ImportBatch (P4: streamed and file-backed). Entries, media, pages and projects are tied to it so `undo` can reverse it
    /// in one step.
    /// - Media pass: one item at a time, outside any lease: stream the member into the store's Incoming folder, measure it, shrink it
    ///   by the approved policy, hash what is kept and move it into the store **before** its row exists (a crash leaves only an orphan
    ///   file for the sweep). Rows are written in batches of `batchItems` items or `batchBytes` bytes, each under its own short lease
    ///   with a fresh context, and each batch saves the summary with it so a stop at any point leaves a batch that can be undone.
    /// - Resume: a live, complete row is never read or shrunk again, so a second run of the same export continues where the first
    ///   stopped. `resuming` names that first batch; when it is still open (not undone, entries not yet written, same file), this run
    ///   continues it, so a long import has one undo.
    /// - Entries, journals, projects and pages are written in one last lease, from a fresh read of the store.
    public static func commit(_ plan: DayOnePlan, archive: some DayOneArchive, fileName: String, fileHash: String, choice: DayOneMerge.Choice = .automatic,
                              media: DayOneMediaPipeline, control: DayOneImportControl, writer: String, resuming: UUID? = nil,
                              batchItems: Int = 40, batchBytes: Int = 64 * 1024 * 1024, failAfterFlushForTesting: Bool = false) async throws -> DayOneReceipt {
        let store = media.store
        var batchID = UUID(), summary = DayOneBatchSummary(), work: [WorkItem] = [], progress = DayOneImportProgress()
        var flushed = false

        // Lease 1: open (or continue) the batch and decide what the media pass has to do.
        try await control.lease { context, now in
            let preview = try preview(plan, choice: choice, context: context)
            if let id = resuming, let old = try batch(id, context), old.kind == "dayOne", old.fileHash == fileHash,
               let previous = try? JSONDecoder().decode(DayOneBatchSummary.self, from: old.summaryJSON), previous.undoneAt == nil, previous.entriesWritten != true {
                batchID = id; summary = previous
                old.status = "running"; old.updatedAt = StableIdentity.monotonic(now: now, previous: old.updatedAt); old.writerID = writer
                flushed = !summary.created.isEmpty || !summary.before.isEmpty
            } else {
                let batch = ImportBatch(); batch.kind = "dayOne"; batch.fileName = fileName; batch.fileHash = fileHash
                batch.startedAt = now; batch.status = "running"; batch.createdAt = now; batch.updatedAt = now; batch.writerID = writer
                context.insert(batch); batchID = batch.id
            }
            // Counts belong to this run; what earlier runs created stays listed for the one undo.
            summary.skipped = plan.skipped; summary.mediaFound = [:]; summary.missing = []; summary.leftInExport = nil
            if let row = try batch(batchID, context) { row.summaryJSON = try JSONEncoder().encode(summary) }
            try context.save()
            let contentWriting = plan.entries.filter { [.add, .update, .keepBoth].contains(preview.actions[$0.sourceID]) }
            // An entry already here whose text matches still owes its attachments: a file that stayed «missing» is brought in again.
            // Its complete attachments are left alone, and so are entries the owner deleted (they are not in `existing`).
            let existing = try existingEntries(context)
            let resuming = plan.entries.filter { [.same, .keepMine].contains(preview.actions[$0.sourceID]) && existing[$0.sourceID] != nil }
            var owner: [String: String] = [:]
            for entry in contentWriting + resuming { for ref in entry.media where owner[ref.key] == nil { owner[ref.key] = entry.sourceID } }
            let snapshot = try mediaSnapshot(context), undone = try undoneRows(context)
            var seen = Set<String>()
            let incomplete = resuming.flatMap(\.media).filter { ref in !(snapshot.row(for: ref).map { complete($0, store: store) } ?? false) }
            let refs = (contentWriting.flatMap(\.media) + incomplete).filter { seen.insert($0.key).inserted }
            for ref in refs {
                let key = ref.key, stable = StableIdentity.uuid(for: "DayOneMedia:" + key)
                let note = DayOneBatchSummary.Missing(kind: ref.kind, key: key, entry: owner[key] ?? "")
                // An attachment an earlier export named only by its identifier (no md5) is the same row when this export names its md5.
                if let current = snapshot.row(for: ref), complete(current, store: store) || !ref.found {
                    // A row whose local file is gone is not «found» just because its state says ok.
                    if complete(current, store: store) { summary.mediaFound[ref.kind, default: 0] += 1 }
                    else {
                        summary.missing.append(note)
                        if current.state == "missing" { summary.setReason(.absent(ref), for: key) }
                    }
                    continue
                }
                // Deleted by the owner: not linked again (§11). Only an undone import's own tombstone comes back.
                if snapshot.row(for: ref) == nil {
                    if let deletedAt = snapshot.tombstoned[stable], !revivable(deletedAt, undone[stable]) { continue }
                    // Deleted by the owner while it was keyed by its identifier: still deleted.
                    if let alias = ref.identifierAlias, let deletedAt = snapshot.tombstoned[StableIdentity.uuid(for: "DayOneMedia:" + alias)],
                       !revivable(deletedAt, undone[StableIdentity.uuid(for: "DayOneMedia:" + alias)]) { continue }
                }
                work.append(.init(ref: ref, key: key, rowID: snapshot.row(for: ref)?.id ?? stable, note: note))
            }
        }
        progress.total = work.count
        progress.batchID = batchID
        progress.totalBytes = work.reduce(0) { $0 + ($1.ref.found ? $1.ref.size : 0) }
        control.progress(progress)

        var pending: [Outcome] = [], pendingBytes = 0
        func flush() async throws {
            guard !pending.isEmpty else { return }
            let rows = pending, id = batchID
            progress.step = .saving; control.progress(progress)
            try await control.lease { context, now in
                guard let batch = try batch(id, context) else { throw DayOneImportError.batchLost }
                var createdBefore: Set<UUID>?
                for outcome in rows {
                    let rowID = outcome.item.rowID, ref = outcome.item.ref
                    let found = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { $0.id == rowID })).first
                    let row: Media
                    if let found, found.deletedAt == nil {
                        // A row an earlier run of this batch created is undone by tombstoning it; only a row the owner already had keeps a «before».
                        if createdBefore == nil { createdBefore = Set(summary.created["Media"] ?? []) }   // only a resumed batch gets here
                        if !(createdBefore?.contains(rowID) ?? false) { summary.before.append(try found.record()) }
                        row = found   // a missing file now found, or a lost file restored
                    }
                    else if let found { row = found; row.deletedAt = nil; row.restoredAt = now; summary.created["Media", default: []].append(rowID) }
                    else { row = Media(); row.id = rowID; row.createdAt = now; row.updatedAt = now; context.insert(row); summary.created["Media", default: []].append(rowID) }
                    row.kind = ref.kind; row.sourceID = outcome.item.key; row.importBatchID = id; row.writerID = writer
                    row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt)
                    if let file = outcome.file {
                        row.attachFile(sha256: file.sha256, size: file.size); row.contentType = outcome.contentType; row.durationS = outcome.durationS; row.state = "ok"
                        summary.mediaFound[ref.kind, default: 0] += 1; summary.setReason(nil, for: outcome.item.key)
                    } else {
                        row.clearContent(keepingHash: false); row.contentType = ref.contentType; row.durationS = ref.durationS; row.state = "missing"
                        if outcome.leftInExport { summary.leftInExport = (summary.leftInExport ?? []) + [outcome.item.note] } else { summary.missing.append(outcome.item.note) }
                        summary.setReason(outcome.reason ?? (outcome.leftInExport ? .notConverted : .absent(ref)), for: outcome.item.key)
                    }
                }
                summary.mediaBytesRead = progress.bytesRead; summary.mediaBytesStored = progress.bytesStored
                batch.summaryJSON = try JSONEncoder().encode(summary); batch.status = "running"
                batch.updatedAt = StableIdentity.monotonic(now: now, previous: batch.updatedAt)
                try context.save()
            }
            pending.removeAll(); pendingBytes = 0; flushed = true
        }

        do {
            var index = 0
            while index < work.count {
                let item = work[index]
                let facts = item.ref.transcodeFacts
                progress.nextBytes = item.ref.found ? item.ref.size : 0
                progress.nextIsVideo = facts.kind == .video
                progress.nextEstimatedBytes = facts.bytes > 0 ? MediaTranscodePolicy.estimatedOutputBytes(facts, decision: MediaTranscodePolicy.decide(facts, settings: media.settings), settings: media.settings) : 0
                // About to pause (user, background, heat) or stop: save what is finished first, so a suspended app that iOS ends
                // loses no adopted file and nothing is shrunk twice.
                if control.pausePending(progress) { try await flush() }
                try await control.checkpoint(progress)
                progress.step = step(for: item.ref); progress.stepFraction = nil; control.progress(progress)
                let outcome: Outcome
                do { outcome = try await process(item, archive: archive, media: media, control: control, progress: progress) }
                catch is ItemInterrupted { continue } // the checkpoint waits out the pause, then the item starts over
                pending.append(outcome); index += 1
                progress.done += 1
                progress.bytesRead += item.ref.found ? item.ref.size : 0
                progress.bytesStored += outcome.file?.size ?? 0
                pendingBytes += outcome.file?.size ?? 0
                if outcome.leftInExport { progress.leftInExport += 1 }
                control.progress(progress)
                if pending.count >= batchItems || pendingBytes >= batchBytes {
                    try await flush()
                    if failAfterFlushForTesting { throw InjectedFailure() }
                }
            }
            try await flush()

            // The original journal JSON is archived as it was: tags, mood, weather, starred and unknown fields are never lost.
            progress.step = .finishing; progress.stepFraction = nil; control.progress(progress)
            var journals: [(sha256: String, size: Int)] = []
            for journal in plan.journals {
                if let sha = journal.sha256, store.exists(sha256: sha, size: journal.size) { journals.append((sha, journal.size)); continue }
                let incoming = try store.newIncomingURL().appendingPathExtension("json")
                defer { try? FileManager.default.removeItem(at: incoming) }
                let path = journal.path
                let file = try await Task.detached(priority: .utility) { try archive.extractMember(path, to: incoming) }.value
                try store.adopt(incoming: incoming, sha256: file.sha256, size: file.bytes)
                journals.append((file.sha256, file.bytes))
            }

            // Last lease: entries, journals, projects and pages, from a fresh read so an edit made during the media pass is respected.
            let id = batchID
            var status = "done"
            try await control.lease { context, now in
                guard let batch = try batch(id, context) else { throw DayOneImportError.batchLost }
                let env = try environment(context), existing = try existingEntries(context)
                let preview = try preview(plan, choice: choice, context: context)
                summary.unchanged = preview.same; summary.keptMine = preview.keepMine; summary.deletedHere = preview.deletedHere
                @MainActor func created(_ model: String, _ id: UUID) { summary.created[model, default: []].append(id) }
                let undone = try undoneRows(context)
                var snapshot = try mediaSnapshot(context)
                for journal in journals {
                    let key = "dayOne.journal:" + journal.sha256
                    guard snapshot.live[key] == nil else { continue }
                    let rowID = StableIdentity.uuid(for: "DayOneMedia:" + key), row: Media
                    if let deletedAt = snapshot.tombstoned[rowID] {
                        guard revivable(deletedAt, undone[rowID]), let old = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { $0.id == rowID })).first else { continue }
                        row = old; row.deletedAt = nil; row.restoredAt = now; created("Media", rowID)
                    } else { row = Media(); row.id = rowID; row.createdAt = now; row.updatedAt = now; context.insert(row); created("Media", rowID) }
                    row.kind = "doc"; row.contentType = "application/json"; row.attachFile(sha256: journal.sha256, size: journal.size); row.sourceID = key
                    row.state = "ok"; row.importBatchID = id; row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt); row.writerID = writer
                    snapshot.live[key] = .init(id: rowID, state: "ok", storage: Media.fileStorage, sha256: journal.sha256, size: journal.size)
                }
                let mediaIDs = snapshot.live.mapValues(\.id)
                let writing = plan.entries.filter { [.add, .update, .keepBoth, .backfillTags].contains(preview.actions[$0.sourceID]) }
                let contentWriting = writing.filter { preview.actions[$0.sourceID] != .backfillTags }
                // RD8 tags: the first tag of an entry links it to a project of that name (an existing one, else a closed chapter).
                var projectIDs: [String: UUID] = [:]
                let projects = try context.fetch(FetchDescriptor<Project>())
                let liveProjects = live(projects, deleted: \.deletedAt, merged: \.mergedInto)
                var latestByTag: [String: Date] = [:]
                for entry in contentWriting { if let tag = entry.tags.first { latestByTag[tag] = max(latestByTag[tag] ?? entry.createdAt, entry.createdAt) } }
                for tag in preview.projects {
                    if let match = liveProjects.first(where: { normalized($0.name) == normalized(tag) }) { projectIDs[tag] = match.id; continue }
                    let id = StableIdentity.uuid(for: "DayOneTag:" + normalized(tag)), row: Project
                    if let old = projects.first(where: { $0.id == id }) {
                        if old.deletedAt == nil && old.mergedInto == nil { projectIDs[tag] = old.id; continue } // renamed by the owner
                        guard revivable(old.deletedAt, undone[id]) else { continue } // the owner deleted this project: entries stay unlinked
                        row = old; row.deletedAt = nil; row.restoredAt = now; created("Project", id)
                    } else { row = Project(); row.id = id; row.createdAt = now; row.updatedAt = now; context.insert(row); created("Project", id) }
                    row.name = tag; row.intention = ""; row.finishedAt = latestByTag[tag]
                    row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt); row.writerID = writer
                    projectIDs[tag] = row.id
                }
                summary.projects = preview.projects
                // Entries.
                let allEntries = try context.fetch(FetchDescriptor<Entry>())
                let entriesByID = Dictionary(allEntries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var days = Set<String>(), latest = now
                var written = 0
                for entry in writing {
                    // A large journal is thousands of rows on this actor; let the screen breathe between batches.
                    written += 1; if written % 200 == 0 { await Task.yield() }
                    let action = preview.actions[entry.sourceID]!
                    let resolved = env.key(entry)
                    @MainActor func fill(_ row: Entry) {
                        row.text = entry.text; row.textFormat = "markdown"; row.attachmentMediaIDs = entry.media.compactMap { mediaIDs[$0.key] ?? $0.identifierAlias.flatMap { mediaIDs[$0] } }
                        row.tags = entry.tags
                        row.projectID = entry.tags.first.flatMap { projectIDs[$0] } ?? row.projectID
                        row.place = entry.place; row.lat = entry.latitude; row.lon = entry.longitude
                        row.source = "dayOne"; row.sourceID = entry.sourceID; row.sourceJournal = entry.journal; row.sourceTimeZone = entry.timeZoneID
                        row.sourceModifiedAt = entry.modifiedAt; row.sourceHash = entry.hash; row.importBatchID = id
                        row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt); row.writerID = writer
                        latest = max(latest, row.updatedAt)
                    }
                    switch action {
                    case .update:
                        guard let row = existing[entry.sourceID]?.row else { continue }
                        summary.before.append(try row.record()); fill(row); summary.updated += 1; days.insert(row.dayKey)
                    case .backfillTags:
                        guard let row = existing[entry.sourceID]?.row else { continue }
                        summary.tagBackfills = (summary.tagBackfills ?? []) + [
                            .init(entryID: row.id, previousTags: row.tags, appliedTags: entry.tags,
                                  editedInMadar: existing[entry.sourceID]?.state.editedInMadar ?? false)
                        ]
                        row.tags = entry.tags; row.importBatchID = id
                        row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt); row.writerID = writer
                        latest = max(latest, row.updatedAt); summary.restoredTags = (summary.restoredTags ?? 0) + 1
                    case .add, .keepBoth:
                        let branch = action == .keepBoth ? entry.hash : ""
                        let entryID = StableIdentity.uuid(for: "DayOneEntry:" + entry.sourceID + (branch.isEmpty ? "" : ":" + branch))
                        let row: Entry
                        if let old = entriesByID[entryID] {
                            if old.deletedAt == nil && old.mergedInto == nil { summary.unchanged += 1; continue }
                            guard revivable(old.deletedAt, undone[entryID]) else { continue } // deleted by the owner (counted in the preview)
                            row = old; row.deletedAt = nil; row.restoredAt = now; created("Entry", entryID)
                        } else { row = Entry(); row.id = entryID; row.createdAt = now; row.updatedAt = now; context.insert(row); created("Entry", entryID) }
                        // The stored day is computed once at import and never recomputed.
                        row.dayKey = resolved.day.description; row.eventAt = entry.createdAt; row.tzID = resolved.timeZoneID; row.dayPolicy = resolved.policy
                        row.ink = "normal"; row.sourceBranch = branch; fill(row)
                        if action == .add { summary.added += 1 } else { summary.keptBoth += 1 }
                        days.insert(row.dayKey)
                    default: continue
                    }
                }
                // Day pages: origin = dayOne while the page has none of the owner's own content (N01): no native line,
                // intention, margin note, page photo or answer.
                let pages = try context.fetch(FetchDescriptor<DayPage>())
                var native = Set(live(allEntries, deleted: \.deletedAt, merged: \.mergedInto).filter { $0.source != "dayOne" }.map(\.dayKey))
                native.formUnion(live(try context.fetch(FetchDescriptor<Niyya>()), deleted: \.deletedAt, merged: \.mergedInto).map(\.dayKey))
                for margin in live(try context.fetch(FetchDescriptor<MarginNote>()), deleted: \.deletedAt, merged: \.mergedInto) { native.insert(margin.targetDayKey); native.insert(margin.writtenDayKey) }
                let pagesByDay = Dictionary(grouping: pages.filter { $0.mergedInto == nil }, by: \.dayKey)
                for key in days.sorted() {
                    let keyed = pagesByDay[key] ?? []
                    if keyed.contains(where: { $0.deletedAt != nil }) && !keyed.contains(where: { $0.deletedAt == nil }) { continue } // a deleted day stays deleted
                    if let page = keyed.filter({ $0.deletedAt == nil }).max(by: { $0.updatedAt < $1.updatedAt }) {
                        if page.origin != "dayOne", !native.contains(key), page.questionAnswer == nil, page.photoMediaID == nil {
                            summary.pageOrigins[page.id.uuidString] = page.origin; page.origin = "dayOne"
                            page.updatedAt = StableIdentity.monotonic(now: now, previous: page.updatedAt); page.writerID = writer
                        }
                    } else {
                        let page = DayPage(); page.dayKey = key; page.origin = native.contains(key) ? "native" : "dayOne"; page.createdAt = now; page.updatedAt = now; page.writerID = writer
                        context.insert(page); created("DayPage", page.id)
                    }
                }
                let keys = days.sorted(); summary.days = keys.count; summary.firstDay = keys.first; summary.lastDay = keys.last
                summary.entriesWritten = true
                summary.mediaBytesRead = progress.bytesRead; summary.mediaBytesStored = progress.bytesStored
                status = summary.missing.isEmpty && summary.tooLarge.isEmpty && (summary.leftInExport ?? []).isEmpty ? "done" : "partial"
                batch.status = status
                batch.finishedAt = latest; batch.summaryJSON = try JSONEncoder().encode(summary); batch.updatedAt = StableIdentity.monotonic(now: now, previous: batch.updatedAt)
                try context.save()
                // Dedupe pass after every import (natural keys).
                try RowMerger(context: context).run()
                try context.save()
            }
            return .init(batchID: batchID, status: status, summary: summary)
        } catch {
            // Finished items are already in the store: save their rows so a resume does not shrink them again.
            if !(error is InjectedFailure) { try? await flush() }
            let saved = flushed, id = batchID, record = summary
            try? await control.lease { context, now in
                context.rollback()
                guard let row = try? batch(id, context) else { return }
                row.status = saved ? "partial" : "failed"; row.finishedAt = now
                // Rows committed by earlier batches are listed in the summary written with them, so undo reverses exactly those.
                if saved, let data = try? JSONEncoder().encode(record) { row.summaryJSON = data }
                try? context.save()
            }
            if saved { throw DayOneImportError.partial(batch: batchID) }
            throw error
        }
    }

    static func batch(_ id: UUID, _ context: ModelContext) throws -> ImportBatch? {
        try context.fetch(FetchDescriptor<ImportBatch>(predicate: #Predicate { $0.id == id })).first
    }
    static func step(for ref: DayOneMediaRef) -> DayOneImportProgress.Step {
        guard ref.found else { return .missing }
        switch ref.kind { case "photo": return .photo; case "video": return .video; case "audio": return .audio; default: return .document }
    }

    /// One item: stream → measure → decide → shrink or keep → into the store. Never touches the database.
    /// `opens`, when given, must accept the extracted original before anything is kept (a restore checks every file it brings in).
    static func process(_ item: WorkItem, archive: some DayOneArchive, media: DayOneMediaPipeline, control: DayOneImportControl,
                        progress: DayOneImportProgress, opens: (@Sendable (URL) async -> Bool)? = nil) async throws -> Outcome {
        let ref = item.ref, store = media.store, settings = media.settings
        func gap(_ reason: MediaGapReason) -> Outcome { Outcome(item: item, file: nil, contentType: ref.contentType, durationS: ref.durationS, leftInExport: false, reason: reason) }
        guard ref.pathAmbiguous != true else { return gap(.ambiguousInExport) }
        guard let path = ref.path else { return gap(.absent(ref)) }
        var fallback = ref.transcodeFacts
        let ext = fallback.fileExtension.isEmpty ? "bin" : fallback.fileExtension
        let input = try store.newIncomingURL().appendingPathExtension(ext)
        defer { try? FileManager.default.removeItem(at: input) } // adopt moves it; this only clears a leftover
        let extracted: (bytes: Int, sha256: String)
        do { extracted = try await Task.detached(priority: .utility) { try archive.extractMember(path, to: input) }.value }
        catch is ZIPReaderError {
            // This member is damaged in the export (CRC, truncated stream): the entry keeps a «missing» attachment, as before P4.
            return gap(.damagedInExport)
        }
        // An empty member has nothing to show: it stays a gap with its reason instead of an «ok» row with no picture.
        guard extracted.bytes > 0 else { return gap(.emptyInExport) }
        // The JSON's byte count and MD5 name are independent identity checks. A readable file stored under another
        // attachment's name is still the wrong source and must never be linked to this row.
        guard extracted.bytes == ref.size else { return gap(.damagedInExport) }
        if let expectedMD5 = ref.md5, !expectedMD5.isEmpty, !(try DayOneSourceMD5.matches(expectedMD5, file: input)) {
            return gap(.damagedInExport)
        }
        if let opens, !(await opens(input)) { return gap(.doesNotOpen) }
        fallback.bytes = extracted.bytes
        let transcoder = media.transcoder, probed = fallback
        let facts = await Task.detached(priority: .utility) { await transcoder.probe(input, fallback: probed) }.value
        // An empty file is kept as it is: there is nothing to shrink, and the policy's rate maths divides by the size.
        let decision = facts.bytes > 0 ? MediaTranscodePolicy.decide(facts, settings: settings) : .keepOriginal(reason: .smallEnough)
        func keepOriginal() throws -> Outcome {
            try store.adopt(incoming: input, sha256: extracted.sha256, size: extracted.bytes)
            return Outcome(item: item, file: (extracted.sha256, extracted.bytes), contentType: ref.contentType, durationS: facts.durationSeconds.map { Int($0.rounded()) } ?? ref.durationS, leftInExport: false)
        }
        guard let format = MediaTranscodePolicy.outputFormat(for: decision) else { return try keepOriginal() }
        let output = try store.newIncomingURL().appendingPathExtension(format.fileExtension)
        defer { try? FileManager.default.removeItem(at: output) }
        do {
            let report = control.progress, snapshot = progress
            let task = Task.detached(priority: .utility) {
                try await transcoder.transcode(input, facts: facts, decision: decision, to: output) { fraction in
                    Task { @MainActor in var value = snapshot; value.stepFraction = fraction; report(value) }
                }
            }
            // Only a video export is cut short by a pause; a photo always finishes.
            if case .transcodeVideo = decision { control.setInterrupt { task.cancel() } }
            defer { control.setInterrupt(nil) }
            let result: DayOneTranscodeOutput
            do { result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() } }
            catch { if task.isCancelled && !Task.isCancelled { throw ItemInterrupted() }; throw error }
            let written = try await Task.detached(priority: .utility) { try MediaFileStore.hashFile(at: output) }.value
            // Measured, not estimated: an output that does not save the minimum is dropped and the original kept.
            guard written.size > 0, Double(written.size) <= Double(extracted.bytes) * (1 - settings.minimumSavingFraction) else { return try keepOriginal() }
            try store.adopt(incoming: output, sha256: written.sha256, size: written.size)
            return Outcome(item: item, file: (written.sha256, written.size), contentType: result.contentType, durationS: result.durationS ?? ref.durationS, leftInExport: false)
        } catch let interrupted as ItemInterrupted { throw interrupted }
        catch where Task.isCancelled { throw CancellationError() }
        catch {
            switch MediaTranscodePolicy.decideOnFailure(facts, settings: settings) {
            case .keepOriginal: return try keepOriginal()
            default: return Outcome(item: item, file: nil, contentType: ref.contentType, durationS: ref.durationS, leftInExport: true, reason: .notConverted)
            }
        }
    }

    /// One undo for the whole batch: rows it created are tombstoned, rows it changed or revived get their previous
    /// record back, and pages it relabelled return to their origin. Pages it created stay (empty), relabelled native,
    /// so writing on those days is never blocked by a tombstoned page.
    /// Undoes one import batch. Returns how many imported lines were kept because the owner changed them after the import (or revised
    /// them): those lines, their parents and every attachment they or another live row still name are not deleted.
    @discardableResult
    public static func undo(batch id: UUID, context: ModelContext, now: Date, writer: String) throws -> Int {
        guard let batch = try context.fetch(FetchDescriptor<ImportBatch>()).first(where: { $0.id == id }), batch.kind == "dayOne" else { throw DataError.invalidValue("import batch") }
        var summary = try JSONDecoder().decode(DayOneBatchSummary.self, from: batch.summaryJSON)
        guard summary.undoneAt == nil else { return 0 }
        // The owner's changes are anything after the batch finished (plus one second for writes of the same moment).
        let importedAt = batch.finishedAt ?? batch.startedAt
        let limit = importedAt.addingTimeInterval(1)
        let createdEntries = Set(summary.created["Entry"] ?? [])
        let createdMedia = Set(summary.created["Media"] ?? [])
        let updatedEntries = Set(summary.before.filter { $0.model == "Entry" }.map(\.id))
        let allEntries = try context.fetch(FetchDescriptor<Entry>())
        let liveEntries = allEntries.filter { $0.deletedAt == nil && $0.mergedInto == nil }
        // A revision names the line it replaces: the owner changed that line.
        let revisedParents = Set(liveEntries.compactMap { $0.source == "revision" ? $0.sourceID.flatMap(UUID.init(uuidString:)) : nil })
        // Attachments the owner changed after the import (a missing file filled in place): the lines naming them stay with them.
        let changedMedia = Set(try context.fetch(FetchDescriptor<Media>()).filter { createdMedia.contains($0.id) && $0.deletedAt == nil && $0.updatedAt > limit }.map(\.id))
        func namesChangedMedia(_ row: Entry) -> Bool { !changedMedia.isDisjoint(with: row.attachmentMediaIDs + (row.mediaID.map { [$0] } ?? [])) }
        var keptCreated = Set<UUID>()
        for row in liveEntries where createdEntries.contains(row.id) && (row.updatedAt > limit || revisedParents.contains(row.id) || namesChangedMedia(row)) {
            keptCreated.insert(row.id)
        }
        // A line the import updated, that the owner changed later: its earlier version is not written back over their change.
        var keptUpdated = Set<UUID>()
        for row in liveEntries where updatedEntries.contains(row.id) && (row.updatedAt > limit || revisedParents.contains(row.id)) {
            keptUpdated.insert(row.id)
        }
        let kept = keptCreated.union(keptUpdated)
        summary.keptLines = Array(kept)
        // Everything still live after the undo keeps its attachments and its project.
        var retainedMedia = changedMedia, retainedProjects = Set<UUID>()
        for row in liveEntries where !createdEntries.contains(row.id) || keptCreated.contains(row.id) {
            retainedMedia.formUnion(row.attachmentMediaIDs)
            if let audio = row.mediaID { retainedMedia.insert(audio) }
            if let project = row.projectID { retainedProjects.insert(project) }
        }
        func tombstone<T: MadarRecordModel>(_ type: T.Type, _ model: String, deleted: ReferenceWritableKeyPath<T, Date?>, updated: ReferenceWritableKeyPath<T, Date>,
                                           keep: Set<UUID> = []) throws {
            let ids = Set(summary.created[model] ?? []).subtracting(keep)
            // A row the owner already deleted keeps its own tombstone, so a re-import never revives it.
            for row in try context.fetch(FetchDescriptor<T>()) where ids.contains(row.id) && row[keyPath: deleted] == nil {
                row[keyPath: deleted] = now; row[keyPath: updated] = StableIdentity.monotonic(now: now, previous: row[keyPath: updated])
            }
        }
        try tombstone(Entry.self, "Entry", deleted: \.deletedAt, updated: \.updatedAt, keep: keptCreated)
        try tombstone(Media.self, "Media", deleted: \.deletedAt, updated: \.updatedAt, keep: retainedMedia)
        try tombstone(Project.self, "Project", deleted: \.deletedAt, updated: \.updatedAt, keep: retainedProjects)
        // Undo writes the batch's earlier versions back, but never over a row the owner deleted or changed after the import.
        func restore<T: MadarRecordModel>(_ type: T.Type, _ model: String, updated: ReferenceWritableKeyPath<T, Date>) throws {
            let records = Dictionary(summary.before.filter { $0.model == model }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for row in try context.fetch(FetchDescriptor<T>()) {
                guard let record = records[row.id], row.deletedAt == nil, row[keyPath: updated] <= limit else { continue }
                try row.apply(record); row[keyPath: updated] = StableIdentity.monotonic(now: now, previous: row[keyPath: updated])
            }
        }
        try restore(Entry.self, "Entry", updated: \.updatedAt)
        try restore(Media.self, "Media", updated: \.updatedAt)
        try restore(Project.self, "Project", updated: \.updatedAt)
        if let tagBackfills = summary.tagBackfills, !tagBackfills.isEmpty {
            let entries = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Entry>()).map { ($0.id, $0) })
            for backfill in tagBackfills {
                // Restore only the field this action changed, and only if it still contains our imported value.
                // Later text edits and later tag edits both remain intact.
                guard let row = entries[backfill.entryID], row.tags == backfill.appliedTags else { continue }
                row.tags = backfill.previousTags
                row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt)
                row.writerID = writer
            }
        }
        let createdPages = Set(summary.created["DayPage"] ?? [])
        for page in try context.fetch(FetchDescriptor<DayPage>()) {
            if let origin = summary.pageOrigins[page.id.uuidString] { page.origin = origin } else if createdPages.contains(page.id) { page.origin = "native" } else { continue }
            page.updatedAt = StableIdentity.monotonic(now: now, previous: page.updatedAt); page.writerID = writer
        }
        summary.undoneAt = now
        batch.summaryJSON = try JSONEncoder().encode(summary); batch.status = "cancelled"; batch.updatedAt = StableIdentity.monotonic(now: now, previous: batch.updatedAt); batch.writerID = writer
        try context.save()
        return kept.count
    }

    static func normalized(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

extension DayOneBatchSummary {
    mutating func setReason(_ reason: MediaGapReason?, for key: String) {
        var reasons = mediaReasons ?? [:]
        reasons[key] = reason?.rawValue
        mediaReasons = reasons.isEmpty ? nil : reasons
    }
}

extension DayOneMediaRef {
    /// The identifier, when it differs from the key (the export names an md5): the key an md5-less export gave the same attachment.
    var identifierAlias: String? { identifier.flatMap { $0.isEmpty || $0 == key ? nil : $0 } }
}
