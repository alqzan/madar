import Foundation
import SwiftData
import CommonCrypto
import MadarCore
import MadarData

/// «استكمال المرفقات»: brings gaps back from a Day One export the owner chooses again (the same export, or a fuller one). Media only: no
/// entry, page, project or journal is written, so an export that is newer than the diary never rewrites a line.
/// - Matching: the gap's Day One key (md5, else identifier) and its kind; one member per key. A key the export names twice with
///   different files is ambiguous and left alone.
/// - Each file is extracted to a private incoming copy and must open **before** it is kept; then it goes through the import's own
///   shrink policy and into the store.
/// - Written in place on the same row, and only while that row is still a gap: a healthy file is never replaced, a row or entry the
///   owner deleted is never brought back, and running it again (after a stop, or twice) does nothing more.
@MainActor public enum DayOneMediaRestore {
    public struct Plan: Equatable, Sendable {
        /// Gap id → the export member that matches it.
        public var matches: [UUID: DayOneMediaRef] = [:]
        /// Gaps this export does not hold a file for.
        public var notInSource: [UUID] = []
        /// Gaps the export names with more than one different file, or as another kind.
        public var ambiguous: [UUID] = []
        /// Gaps an older import left without a reason, told apart by this export: it names them but does not hold their file.
        public var learned: [UUID: MediaGapReason] = [:]
        public var restorable: Int { matches.count }
    }
    public struct Report: Equatable, Sendable {
        public var restored: [UUID] = []
        /// The candidate did not pass extraction, fingerprint, size or open checks; each gap keeps its specific reason.
        public var rejected: [UUID: MediaGapReason] = [:]
        /// Matched, but before it was written the row stopped being a gap (deleted, filled meanwhile, or its own file opens after all).
        public var skipped: [UUID] = []
    }

    /// What this export can restore of `gaps` (or of `only` among them).
    public static func plan(_ gaps: [MediaGap], source: DayOnePlan, only: Set<UUID>? = nil) -> Plan {
        var byEntry: [String: [DayOneMediaRef]] = [:]
        var byMD5: [String: [DayOneMediaRef]] = [:]
        for entry in source.entries {
            byEntry[entry.sourceID, default: []].append(contentsOf: entry.media)
            for ref in entry.media {
                if let md5 = ref.md5, !md5.isEmpty { byMD5[md5.lowercased(), default: []].append(ref) }
            }
        }
        var plan = Plan()
        for gap in gaps where gap.reason.restorable && (only?.contains(gap.id) ?? true) {
            guard let key = gap.sourceKey, !key.isEmpty, !key.hasPrefix(DiaryPhotoLink.prefix) else { plan.notInSource.append(gap.id); continue }
            let refs: [DayOneMediaRef]
            if !gap.sourceEntryIDs.isEmpty {
                // Prefer all original entries that still reference this exact medium. This supports identifier-only
                // references shared by entries without guessing across unrelated entries that reuse an identifier.
                refs = gap.sourceEntryIDs.flatMap { byEntry[$0] ?? [] }.filter { $0.key == key || $0.identifier == key }
            } else if isMD5(key) {
                // Older/native lines may not retain their source-entry id. A content fingerprint is still independently
                // checked against the extracted bytes before anything is kept.
                refs = byMD5[key.lowercased()] ?? []
            } else {
                plan.notInSource.append(gap.id)
                continue
            }
            guard !refs.isEmpty else { plan.notInSource.append(gap.id); continue }
            guard !refs.contains(where: { $0.pathAmbiguous == true }) else { plan.ambiguous.append(gap.id); continue }
            let found = refs.filter(\.found)
            let files = Set(found.map { "\($0.path!)|\($0.size)" })
            if found.isEmpty {
                plan.notInSource.append(gap.id)
                if gap.reason == .unknown, let ref = refs.first { plan.learned[gap.id] = .absent(ref) }
                continue
            }
            guard files.count == 1, let ref = found.first, ref.kind == gap.kind else { plan.ambiguous.append(gap.id); continue }
            plan.matches[gap.id] = ref
        }
        return plan
    }

    private static func isMD5(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) }
    }

    /// Restores the plan's matches in batches of `batchItems`. A stop (the control's checkpoint throws) keeps every batch already saved.
    public static func restore(_ plan: Plan, archive: some DayOneArchive, media: DayOneMediaPipeline, verifier: any MediaOpenVerifier,
                               control: DayOneImportControl, writer: String, batchItems: Int = 10) async throws -> Report {
        var report = Report(), pending: [(UUID, DayOneImportHandler.Outcome)] = [], progress = DayOneImportProgress()
        let ids = plan.matches.keys.sorted { $0.uuidString < $1.uuidString }
        progress.total = ids.count; progress.totalBytes = ids.reduce(0) { $0 + (plan.matches[$1]?.size ?? 0) }
        control.progress(progress)
        let store = media.store
        func flush() async throws {
            guard !pending.isEmpty else { return }
            let rows = pending; pending.removeAll()
            try await control.lease { context, now in
                for (id, outcome) in rows {
                    guard let file = outcome.file else { report.rejected[id] = outcome.reason ?? .unknown; continue }
                    guard let row = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { $0.id == id })).first,
                          row.deletedAt == nil, row.mergedInto == nil, stillAGap(row, store: store) else { report.skipped.append(id); continue }
                    row.attachFile(sha256: file.sha256, size: file.size); row.contentType = outcome.contentType; row.durationS = outcome.durationS
                    row.state = "ok"; row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt); row.writerID = writer
                    report.restored.append(id)
                }
                try context.save()
            }
        }
        var learned = plan.learned
        do {
            for id in ids {
                guard let ref = plan.matches[id] else { continue }
                try await control.checkpoint(progress)
                // A row whose own file is here is re-opened first: a check that once failed is not reason enough to replace a file.
                var current: (kind: String, contentType: String, sha256: String, size: Int)?
                try await control.lease { context, _ in
                    if let row = try context.fetch(FetchDescriptor<Media>(predicate: #Predicate { $0.id == id })).first, row.isFileBacked,
                       store.exists(sha256: row.sha256, size: row.sizeBytes) { current = (row.kind, row.contentType, row.sha256, row.sizeBytes) }
                }
                if let current {
                    let file = store.url(sha256: current.sha256)
                    if await verifier.opens(file, kind: current.kind, contentType: current.contentType) {
                        try? MediaHealthLedger.update(store) { $0.checks[id] = .init(sha256: current.sha256, size: current.size, opens: true) }
                        report.skipped.append(id); progress.done += 1; control.progress(progress)
                        continue
                    }
                }
                progress.step = DayOneImportHandler.step(for: ref); control.progress(progress)
                let item = DayOneImportHandler.WorkItem(ref: ref, key: ref.key, rowID: id, note: .init(kind: ref.kind, key: ref.key, entry: ""))
                let outcome = try await DayOneImportHandler.process(item, archive: archive, media: media, control: control, progress: progress) { url in
                    await verifier.opens(url, kind: ref.kind, contentType: ref.contentType)
                }
                if outcome.file == nil, let reason = outcome.reason { learned[id] = reason }
                pending.append((id, outcome))
                progress.done += 1; progress.bytesRead += ref.size; progress.bytesStored += outcome.file?.size ?? 0
                control.progress(progress)
                if pending.count >= batchItems { try await flush() }
            }
            try await flush()
        } catch {
            try? await flush()
            saveLearned(learned, store: store)
            throw error
        }
        saveLearned(learned, store: store)
        return report
    }

    static func saveLearned(_ learned: [UUID: MediaGapReason], store: MediaFileStore) {
        guard !learned.isEmpty else { return }
        try? MediaHealthLedger.update(store) { ledger in
            var known = ledger.learned ?? [:]
            for (id, reason) in learned { known[id] = reason }
            ledger.learned = known
        }
    }

    /// A row may be filled only while it is a gap: missing, its file gone from the device (and not waiting in iCloud), or its bytes
    /// known not to open. Anything else is a healthy file and is never replaced.
    static func stillAGap(_ row: Media, store: MediaFileStore) -> Bool {
        if row.state == "missing" { return true }
        if row.isFileBacked {
            if !store.exists(sha256: row.sha256, size: row.sizeBytes) { return !store.isInCloud(sha256: row.sha256, size: row.sizeBytes) }
            return MediaHealthLedger.load(store).opens(row.id, sha256: row.sha256, size: row.sizeBytes) == false
        }
        return row.sizeBytes == 0 || MediaHealthLedger.load(store).opens(row.id, sha256: row.sha256, size: row.sizeBytes) == false
    }
}

/// Day One names media by MD5. Read in bounded chunks so a large video cannot be loaded into memory just to establish identity.
enum DayOneSourceMD5 {
    static func matches(_ expected: String, file: URL) throws -> Bool {
        let normalized = expected.lowercased()
        guard normalized.utf8.count == 32,
              normalized.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }) else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var context = CC_MD5_CTX()
        CC_MD5_Init(&context)
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            chunk.withUnsafeBytes { buffer in
                if let baseAddress = buffer.baseAddress { _ = CC_MD5_Update(&context, baseAddress, CC_LONG(buffer.count)) }
            }
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        CC_MD5_Final(&digest, &context)
        let actual = digest.map { String(format: "%02x", $0) }.joined()
        return actual == normalized
    }
}
