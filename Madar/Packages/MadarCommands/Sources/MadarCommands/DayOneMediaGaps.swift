import Foundation
import SwiftData
import Synchronization
import MadarCore
import MadarData

// Owner's first priority (13 Dec 2026): «لم تصل مع الاستيراد» was one phrase for every reason an attachment is not in the diary. Each
// gap now has one reason, computed from stored facts only: the row's state and storage, whether its file is on this device or in the
// shared iCloud copy, why the import left it out (the batch summaries) and whether its bytes opened when they were last checked.
// Nothing here changes the schema: reasons live in the import batch summaries, checks in a ledger file beside the media store.

/// Why an attachment of the diary cannot be shown. `MediaGapReason.of` returns nil for a healthy attachment (or one not checked yet).
public enum MediaGapReason: String, Codable, Sendable, CaseIterable, Comparable {
    /// The export's JSON names the file but the export did not contain it.
    case notInExport
    /// The export's JSON gave the file no md5, so the file it holds could not be matched by name.
    case unnamedInExport
    /// The export held the file, but it could not be read from the archive (checksum, truncated stream, unsupported packing).
    case damagedInExport
    /// The export held the file with no bytes.
    case emptyInExport
    /// The file could not be converted and is larger than what is kept unconverted; it stayed in the export.
    case notConverted
    /// The file was copied, but its bytes do not open as a photo, a video, a recording or a document.
    case doesNotOpen
    /// The diary names a file that is no longer on this device, and the shared iCloud copy does not have it.
    case lostOnDevice
    /// The file is in the shared iCloud copy and comes down when it is opened. Not a loss: never offered for restore.
    case waitingForCloud
    /// An import from before this change left it out without recording why.
    case unknown
    /// More than one different archive member matches the same Day One media reference.
    case ambiguousInExport

    /// One short line, shown only where the attachment would be and in «استكمال المرفقات».
    public var text: String {
        switch self {
        case .notInExport: "لم يكن الملف في ملف التصدير"
        case .unnamedInExport: "لم يذكر ملف التصدير اسم الملف"
        case .damagedInExport: "الملف تالف في ملف التصدير"
        case .emptyInExport: "الملف فارغ في ملف التصدير"
        case .notConverted: "تعذّر تحويله، وهو أكبر من أن يُحفظ كما هو"
        case .doesNotOpen: "نُسخ الملف لكنه لا يُفتح"
        case .lostOnDevice: "نسخته على هذا الجهاز مفقودة"
        case .waitingForCloud: "يُنزَّل من iCloud عند فتحه"
        case .unknown: "تعذّر تحديد السبب"
        case .ambiguousInExport: "توجد أكثر من نسخة محتملة في ملف التصدير"
        }
    }
    /// Whether a source (the Day One export again, a fuller export, the Photos library) can bring it back.
    public var restorable: Bool { self != .waitingForCloud }
    public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }

    /// The import-time reason for a reference the export did not contain.
    static func absent(_ ref: DayOneMediaRef) -> MediaGapReason {
        if ref.pathAmbiguous == true { return .ambiguousInExport }
        return (ref.md5 ?? "").isEmpty ? .unnamedInExport : .notInExport
    }
}

/// The stored facts one reason is computed from. Values only: building them never reads a medium's bytes or starts a download.
public struct MediaGapFacts: Equatable, Sendable {
    public var state: String
    public var storage: String
    public var sha256: String
    public var size: Int
    public var fileOnDevice: Bool
    public var inCloud: Bool
    /// Why the import that wrote the row left it without a file (batch summaries), when it said.
    public var importReason: MediaGapReason?
    /// Whether these bytes (this sha256 and size) opened when they were checked; nil = not checked.
    public var opens: Bool?
    public init(state: String, storage: String, sha256: String, size: Int, fileOnDevice: Bool, inCloud: Bool, importReason: MediaGapReason? = nil, opens: Bool? = nil) {
        self.state = state; self.storage = storage; self.sha256 = sha256; self.size = size
        self.fileOnDevice = fileOnDevice; self.inCloud = inCloud; self.importReason = importReason; self.opens = opens
    }
}

extension MediaGapReason {
    /// The single reason for one attachment, or nil when nothing is known to be wrong with it.
    public static func of(_ facts: MediaGapFacts) -> MediaGapReason? {
        if facts.state == "missing" { return facts.importReason ?? .unknown }
        if facts.storage == Media.fileStorage {
            if !facts.fileOnDevice { return facts.inCloud ? .waitingForCloud : .lostOnDevice }
        }
        if facts.size == 0 { return .emptyInExport }
        if facts.opens == false { return .doesNotOpen }
        return nil
    }
}

// MARK: - Checks ledger

/// What the open checks found, kept beside the media store (`MediaFiles/MediaHealth.json`; the store's sweep ignores it). A check belongs
/// to the bytes it opened: when a row's file changes (a restore), its old result no longer applies and it counts as not checked.
public struct MediaHealthLedger: Codable, Equatable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public var sha256: String
        public var size: Int
        public var opens: Bool
        public init(sha256: String, size: Int, opens: Bool) { self.sha256 = sha256; self.size = size; self.opens = opens }
    }
    public var checks: [UUID: Check] = [:]
    /// The full archive check: the last media id (in id order) it finished. Nil when no full check is under way.
    public var scanCursor: String? = nil
    public var scanStartedAt: Date? = nil
    public var scanFinishedAt: Date? = nil
    /// Attachments the owner chose to leave as they are: still shown where they belong, listed apart, never asked about again.
    public var leftAsIs: Set<UUID> = []
    /// More specific reasons learned from a later, owner-selected export (for example, that export held a damaged member). These
    /// override the older import's reason for that row. Optional so a ledger written before it still reads.
    public var learned: [UUID: MediaGapReason]? = nil
    /// An import whose new files were not all opened yet (the screen closed first): the next visit to the gaps finishes it.
    public var pendingImport: UUID? = nil
    public init() {}
    enum CodingKeys: String, CodingKey { case checks, scanCursor, scanStartedAt, scanFinishedAt, leftAsIs, learned, pendingImport }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checks = try c.decodeIfPresent([UUID: Check].self, forKey: .checks) ?? [:]
        scanCursor = try c.decodeIfPresent(String.self, forKey: .scanCursor)
        scanStartedAt = try c.decodeIfPresent(Date.self, forKey: .scanStartedAt)
        scanFinishedAt = try c.decodeIfPresent(Date.self, forKey: .scanFinishedAt)
        leftAsIs = try c.decodeIfPresent(Set<UUID>.self, forKey: .leftAsIs) ?? []
        learned = try c.decodeIfPresent([UUID: MediaGapReason].self, forKey: .learned)
        pendingImport = try c.decodeIfPresent(UUID.self, forKey: .pendingImport)
    }

    public func opens(_ id: UUID, sha256: String, size: Int) -> Bool? {
        guard let check = checks[id], check.sha256 == sha256, check.size == size else { return nil }
        return check.opens
    }
    public var scanning: Bool { scanCursor != nil }

    public static func url(_ store: MediaFileStore) -> URL { store.root.appendingPathComponent("MediaHealth.json") }
    public static func load(_ store: MediaFileStore) -> MediaHealthLedger {
        (try? JSONDecoder().decode(MediaHealthLedger.self, from: Data(contentsOf: url(store)))) ?? MediaHealthLedger()
    }
    /// True when a ledger file exists but cannot be read: an update must not overwrite it with an empty one.
    static func unreadable(_ store: MediaFileStore) -> Bool {
        guard let data = try? Data(contentsOf: url(store)) else { return FileManager.default.fileExists(atPath: url(store).path) }
        return (try? JSONDecoder().decode(MediaHealthLedger.self, from: data)) == nil
    }
    public func save(_ store: MediaFileStore) throws {
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.url(store), options: .atomic)
    }
    /// Read, change, write in one step on the file as it is now, so two writers (a running check and «اتركه كما هو») never undo each other.
    @discardableResult
    public static func update(_ store: MediaFileStore, _ change: (inout MediaHealthLedger) -> Void) throws -> MediaHealthLedger {
        lock.lock(); defer { lock.unlock() }
        // An unreadable ledger is set aside, not overwritten: the choices in it stay recoverable by hand.
        if unreadable(store) {
            let aside = url(store).deletingLastPathComponent().appendingPathComponent("MediaHealth.unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url(store), to: aside)
        }
        var ledger = load(store)
        change(&ledger)
        try ledger.save(store)
        return ledger
    }
    private static let lock = NSLock()
}

// MARK: - Import reasons

/// Reasons the Day One imports recorded per media key (`Media.sourceID`). A later batch overrides an earlier one; an undone batch says nothing.
public enum DayOneMediaReasons {
    public static func load(_ context: ModelContext) throws -> [String: MediaGapReason] {
        // Summaries can be large (every created id): decode them once per change of the batches, not on every page that opens.
        var descriptor = FetchDescriptor<ImportBatch>(predicate: #Predicate { $0.kind == "dayOne" })
        descriptor.propertiesToFetch = [\ImportBatch.id, \ImportBatch.updatedAt, \ImportBatch.startedAt, \ImportBatch.kind]
        let batches = try context.fetch(descriptor).sorted { ($0.startedAt, $0.id.uuidString) < ($1.startedAt, $1.id.uuidString) }
        let stamp = batches.map { $0.id.uuidString + "@" + String($0.updatedAt.timeIntervalSinceReferenceDate) }.joined(separator: ",")
        if let cached = cache.withLock({ $0 }), cached.stamp == stamp { return cached.reasons }
        var result: [String: MediaGapReason] = [:]
        for batch in batches {
            guard let summary = try? JSONDecoder().decode(DayOneBatchSummary.self, from: batch.summaryJSON), summary.undoneAt == nil else { continue }
            // Batches from before reasons were recorded: only «left in the export» was told apart.
            for note in summary.leftInExport ?? [] { result[note.key] = .notConverted }
            for (key, raw) in summary.mediaReasons ?? [:] { result[key] = MediaGapReason(rawValue: raw) }
        }
        cache.withLock { $0 = (stamp, result) }
        return result
    }
    private static let cache = Mutex<(stamp: String, reasons: [String: MediaGapReason])?>(nil)
}

// MARK: - Gaps

/// One attachment that cannot be shown, with the way to its day.
public struct MediaGap: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: String
    public let reason: MediaGapReason
    /// The Day One key (md5 or identifier) the restore matches on; nil for a medium that did not come from Day One.
    public let sourceKey: String?
    /// Every original Day One entry that still references this medium, following local revision rows back to their source.
    /// Keeping all references lets a shared attachment match without borrowing an identifier from an unrelated entry.
    public let sourceEntryIDs: [String]
    /// Compatibility convenience for a single-source gap.
    public var sourceEntryID: String? { sourceEntryIDs.count == 1 ? sourceEntryIDs[0] : nil }
    public let entryID: UUID
    public let dayKey: String
    public let eventAt: Date
    public let tzID: String
    public let leftAsIs: Bool

    public init(id: UUID, kind: String, reason: MediaGapReason, sourceKey: String?, sourceEntryID: String? = nil,
                sourceEntryIDs: [String] = [], entryID: UUID, dayKey: String, eventAt: Date, tzID: String, leftAsIs: Bool) {
        self.id = id; self.kind = kind; self.reason = reason; self.sourceKey = sourceKey
        self.sourceEntryIDs = Array(Set(sourceEntryIDs + (sourceEntryID.map { [$0] } ?? []))).sorted()
        self.entryID = entryID; self.dayKey = dayKey; self.eventAt = eventAt; self.tzID = tzID; self.leftAsIs = leftAsIs
    }
}

public enum MediaGaps {
    struct Row { let id: UUID; let kind: String; let state: String; let storage: String; let sha256: String; let size: Int; let sourceID: String? }

    /// Live media rows by id, without their bytes.
    static func rows(_ context: ModelContext, ids: Set<UUID>? = nil) throws -> [UUID: Row] {
        var descriptor = FetchDescriptor<Media>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })
        descriptor.propertiesToFetch = [\.id, \.kind, \.state, \.storage, \.sha256, \.sizeBytes, \.sourceID]
        var result: [UUID: Row] = [:]
        for row in try context.fetch(descriptor) where ids?.contains(row.id) ?? true {
            result[row.id] = .init(id: row.id, kind: row.kind, state: row.state, storage: row.storage, sha256: row.sha256, size: row.sizeBytes, sourceID: row.sourceID)
        }
        return result
    }

    static func facts(_ row: Row, store: MediaFileStore?, reasons: [String: MediaGapReason], ledger: MediaHealthLedger) -> MediaGapFacts {
        let fileBacked = row.storage == Media.fileStorage
        let onDevice = fileBacked ? (store?.exists(sha256: row.sha256, size: row.size) ?? false) : true
        // Only asked when the file is not here; never starts a download.
        let inCloud = fileBacked && !onDevice ? (store?.isInCloud(sha256: row.sha256, size: row.size) ?? false) : false
        return MediaGapFacts(state: row.state, storage: row.storage, sha256: row.sha256, size: row.size, fileOnDevice: onDevice, inCloud: inCloud,
                             importReason: ledger.learned?[row.id] ?? row.sourceID.flatMap { reasons[$0] }, opens: ledger.opens(row.id, sha256: row.sha256, size: row.size))
    }

    /// Every gap of the diary: attachments named by a live entry (an attachment or entry the owner deleted is not a gap), one per medium.
    public static func list(_ context: ModelContext, store: MediaFileStore?, ledger: MediaHealthLedger? = nil) throws -> [MediaGap] {
        let ledger = ledger ?? store.map(MediaHealthLedger.load) ?? MediaHealthLedger()
        let reasons = try DayOneMediaReasons.load(context)
        let media = try rows(context)
        var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil })
        descriptor.propertiesToFetch = [\.id, \.dayKey, \.eventAt, \.tzID, \.attachmentMediaIDs, \.mediaID, \.createdAt, \.source, \.sourceID]
        // The newest live entry naming a medium carries its page position; all live references retain their restore identity.
        var owner: [UUID: Entry] = [:]
        var references: [UUID: [Entry]] = [:]
        let entries = try context.fetch(descriptor)
        let entriesByID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in entries {
            for id in entry.attachmentMediaIDs + (entry.mediaID.map { [$0] } ?? []) where media[id] != nil {
                references[id, default: []].append(entry)
                if let current = owner[id], current.createdAt >= entry.createdAt { continue }
                owner[id] = entry
            }
        }
        func dayOneSourceID(_ entry: Entry) -> String? {
            var current: Entry? = entry
            var visited = Set<UUID>()
            while let row = current {
                guard visited.insert(row.id).inserted else { return nil }
                if row.source == "dayOne" { return row.sourceID }
                guard row.source == "revision", let parent = row.sourceID.flatMap(UUID.init(uuidString:)) else { return nil }
                current = entriesByID[parent]
            }
            return nil
        }
        var gaps: [MediaGap] = []
        for (id, entry) in owner {
            guard let row = media[id], let reason = MediaGapReason.of(facts(row, store: store, reasons: reasons, ledger: ledger)) else { continue }
            gaps.append(.init(id: id, kind: row.kind, reason: reason, sourceKey: row.sourceID,
                              sourceEntryIDs: Array(Set((references[id] ?? []).compactMap(dayOneSourceID))).sorted(),
                              entryID: entry.id, dayKey: entry.dayKey,
                              eventAt: entry.eventAt, tzID: entry.tzID, leftAsIs: ledger.leftAsIs.contains(id)))
        }
        return gaps.sorted { ($0.dayKey, $0.eventAt, $0.id.uuidString) > ($1.dayKey, $1.eventAt, $1.id.uuidString) }
    }
}

/// Reasons for the attachments of one page, read once per page from the same facts as `MediaGaps.list`.
public struct MediaGapLookup {
    let store: MediaFileStore?
    let reasons: [String: MediaGapReason]
    public let ledger: MediaHealthLedger
    /// `rows` lets a page skip reading the import reasons when none of its attachments is missing.
    public init(context: ModelContext, store: MediaFileStore?, rows: [Media]? = nil) throws {
        self.store = store
        reasons = rows?.contains(where: { $0.state == "missing" }) == false ? [:] : try DayOneMediaReasons.load(context)
        ledger = store.map(MediaHealthLedger.cachedLoad) ?? MediaHealthLedger()
    }
    public func reason(_ row: Media) -> MediaGapReason? {
        MediaGapReason.of(MediaGaps.facts(.init(id: row.id, kind: row.kind, state: row.state, storage: row.storage, sha256: row.sha256, size: row.sizeBytes, sourceID: row.sourceID),
                                          store: store, reasons: reasons, ledger: ledger))
    }
}

extension MediaHealthLedger {
    private static let cache = Mutex<(url: URL, modified: Date, size: Int, ledger: MediaHealthLedger)?>(nil)
    /// The ledger as a page reads it: decoded again only when the file changed.
    public static func cachedLoad(_ store: MediaFileStore) -> MediaHealthLedger {
        let url = url(store)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, let size = values.fileSize else { return MediaHealthLedger() }
        if let cached = cache.withLock({ $0 }), cached.url == url, cached.modified == modified, cached.size == size { return cached.ledger }
        let ledger = load(store)
        cache.withLock { $0 = (url, modified, size, ledger) }
        return ledger
    }
}
