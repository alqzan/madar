import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarCommands
#if canImport(UIKit)
import UIKit
#endif

/// Keeps a picked file readable for as long as its draft lives (P4: the export is read in place, never copied).
final class DayOneSourceAccess: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var scoped: Bool
    init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    func close() { lock.withLock { if scoped { url.stopAccessingSecurityScopedResource(); scoped = false } } }
    deinit { close() }
}

/// A picked Day One export, read in place and planned. Nothing is written yet.
struct DayOneImportDraft: Identifiable {
    let id = UUID()
    let fileName: String
    let access: DayOneSourceAccess
    let archive: StreamingZIPArchive
    let plan: DayOnePlan
    /// "cd-sha256:…" from the central directory: cheap, and it changes when any member changes.
    let fileHash: String
    let fileSize: Int
}

enum DayOneSourceError: Error, Equatable {
    /// In iCloud Drive and not on the phone: a coordinated read would download the whole export first.
    case notOnDevice
    /// A small export not yet downloaded: its download has started.
    case downloading
    /// The media file store is not open (the store itself is not ready).
    case storeNotReady
}

/// The small record that lets a stopped import be continued (P5): which file, which batch, how far it got.
struct DayOneImportSessionRecord: Codable, Equatable {
    var fileName: String
    var fileHash: String
    var bookmark: Data?
    var batchID: UUID?
    var done = 0, total = 0, bytesRead = 0, totalBytes = 0
    var updatedAt = Date()

    static var url: URL { URL.applicationSupportDirectory.appending(path: "DayOneImport/session.json") }
    static func load() -> DayOneImportSessionRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DayOneImportSessionRecord.self, from: data)
    }
    func save() {
        let folder = Self.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
    static func clear() { try? FileManager.default.removeItem(at: url) }
}

/// One running import, as the screen sees it (P5): progress, why it is paused, and the controls. The importer asks it at every
/// checkpoint whether to go on; it pauses for the user, for the background, for heat, for Low Power Mode and for low disk space.
@MainActor @Observable final class DayOneImportRun {
    enum Pause: Equatable { case user, background, heat, lowPower, lowDisk(needed: Int, available: Int) }
    private(set) var progress = DayOneImportProgress()
    private(set) var userPaused = false
    private(set) var inBackground = false
    private(set) var hot = false
    private(set) var lowPower = false
    private(set) var diskShort: (needed: Int, available: Int)?
    private(set) var cancelled = false
    /// Seconds of real work so far (paused time is not counted), for the time-left estimate.
    private(set) var activeSeconds: TimeInterval = 0
    let estimatedSeconds: Double?
    @ObservationIgnored private var activeSince: Date? = Date()
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var interrupt: (@Sendable () -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var record: DayOneImportSessionRecord?
    @ObservationIgnored private var lastDiskCheck = -1
    #if canImport(UIKit)
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif

    init(record: DayOneImportSessionRecord?, estimatedSeconds: Double?) {
        self.record = record; self.estimatedSeconds = estimatedSeconds
        refreshConditions()
        let center = NotificationCenter.default
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshConditions() }
            })
        }
    }
    func stopObserving() { observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll(); endBackgroundTask() }

    /// The reason shown first, or nil while it runs.
    var pause: Pause? {
        if let diskShort { return .lowDisk(needed: diskShort.needed, available: diskShort.available) }
        if inBackground { return .background }
        if hot { return .heat }
        if lowPower { return .lowPower }
        return userPaused ? .user : nil
    }
    var isPaused: Bool { pause != nil }

    /// Seconds left: measured from the bytes moved per working second once there is enough to measure, else the preview's estimate.
    var secondsLeft: Double? {
        let worked = activeSeconds + (activeSince.map { Date().timeIntervalSince($0) } ?? 0)
        if progress.bytesRead > 0, worked > 20, progress.done >= 3 {
            let rate = Double(progress.bytesRead) / worked
            return rate > 0 ? Double(max(0, progress.totalBytes - progress.bytesRead)) / rate : nil
        }
        return estimatedSeconds.map { max(0, $0 - worked) }
    }

    // MARK: Called by the importer

    /// Extra listener (the fixtures' `(done, total)` callback).
    @ObservationIgnored var onProgress: ((DayOneImportProgress) -> Void)?
    func update(_ value: DayOneImportProgress) {
        progress = value
        onProgress?(value)
        if let batch = value.batchID, record != nil, record?.batchID != batch { record?.batchID = batch; saveRecord() }
    }
    func setInterrupt(_ action: (@Sendable () -> Void)?) { interrupt = action }

    /// Asked before every item, ahead of `checkpoint`: checks free space (before every video, and every 20 items otherwise) and says
    /// whether the checkpoint will wait, so the importer saves what is finished first.
    func willPause(_ value: DayOneImportProgress) -> Bool {
        update(value)
        if value.nextIsVideo || value.done - lastDiskCheck >= 20 || lastDiskCheck < 0 {
            lastDiskCheck = value.done
            let available = Self.availableBytes()
            if ImportPreflight.shouldPause(availableBytes: available, nextItemBytes: value.nextBytes, nextItemEstimatedOutputBytes: value.nextEstimatedBytes), let available {
                diskShort = (ImportPreflight.runningReserveBytes + value.nextBytes + value.nextEstimatedBytes, available)
            }
        }
        return isPaused || cancelled
    }

    func checkpoint(_ value: DayOneImportProgress) async throws {
        update(value)
        if value.done % 10 == 0 { saveRecord() }
        while isPaused && !cancelled {
            stopClock(); saveRecord(); endBackgroundTask()
            await withCheckedContinuation { waiters.append($0) }
        }
        if cancelled { throw CancellationError() }
        startClock()
    }

    // MARK: Controls

    func pauseByUser() { userPaused = true; interrupt?(); changed() }
    func resumeByUser() {
        userPaused = false
        if diskShort != nil {
            // «تابع» after freeing space: check again; stay paused if it is still short.
            let available = Self.availableBytes()
            if !ImportPreflight.shouldPause(availableBytes: available, nextItemBytes: progress.nextBytes, nextItemEstimatedOutputBytes: progress.nextEstimatedBytes) { diskShort = nil }
            else if let available { diskShort = (ImportPreflight.runningReserveBytes + progress.nextBytes + progress.nextEstimatedBytes, available) }
        }
        changed()
    }
    func cancel() { cancelled = true; interrupt?(); changed() }
    /// Leaving the app pauses: a photo in hand finishes and its batch saves (under a short background task); a video restarts later.
    func setBackground(_ background: Bool) {
        guard background != inBackground else { return }
        inBackground = background
        if !background { endBackgroundTask() }
        if background {
            #if canImport(UIKit)
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "DayOneImport") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
            #endif
            interrupt?()
        }
        changed()
    }

    // MARK: Private

    private func refreshConditions() {
        let thermal = ProcessInfo.processInfo.thermalState
        let wasHot = hot
        hot = thermal == .serious || thermal == .critical
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        // The encoder is what heats the phone: stop the running clip now, it restarts when the phone cools.
        if hot && !wasHot { interrupt?() }
        changed()
    }
    private func changed() {
        guard !isPaused || cancelled else { return }
        let waiting = waiters; waiters.removeAll()
        waiting.forEach { $0.resume() }
    }
    private func startClock() { if activeSince == nil { activeSince = Date() } }
    private func stopClock() { if let since = activeSince { activeSeconds += Date().timeIntervalSince(since); activeSince = nil } }
    private func endBackgroundTask() {
        #if canImport(UIKit)
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
        #endif
    }
    private func saveRecord() {
        guard var record else { return }
        record.done = progress.done; record.total = progress.total; record.bytesRead = progress.bytesRead; record.totalBytes = progress.totalBytes
        record.updatedAt = Date(); self.record = record; record.save()
    }
    static func availableBytes() -> Int? {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map { Int($0) }
    }
}

/// M3-V09 (N01, RD8): file → preview → explicit «استورد» → result with one undo. P4/P5 (3 Dec 2026): the export is read in place,
/// photos and videos are shrunk on the phone, and a long import pauses and continues instead of starting over.
@MainActor struct AppDiaryImportService {
    let app: AppSession
    private static let writer = "madar.app.dayOneImport"
    private var diary: AppDiaryService { .init(app: app) }
    private var files: MediaFileStore? { app.managedStore?.mediaFiles ?? MediaFileStore.shared }

    func open(_ url: URL) async throws -> DayOneImportDraft {
        try diary.authorizeRead()
        let access = DayOneSourceAccess(url)
        do {
            try Self.checkOnDevice(url)
            let opened = try await Task.detached(priority: .userInitiated) { () throws -> (StreamingZIPArchive, DayOnePlan, Int) in
                let source = try FileZIPSource(url: url)
                let archive = try StreamingZIPArchive(source: source)
                return (archive, try DayOneParser.plan(archive), source.size)
            }.value
            return .init(fileName: url.lastPathComponent, access: access, archive: opened.0, plan: opened.1, fileHash: opened.0.fileHash, fileSize: opened.2)
        } catch {
            access.close()
            throw error
        }
    }
    /// An iCloud Drive file that is not on the phone cannot be read in place: reading it would download all of it first.
    static func checkOnDevice(_ url: URL) throws {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .fileSizeKey]),
              values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus, status != .current else { return }
        if let size = values.fileSize, size > 0, size <= 2_000_000_000 {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw DayOneSourceError.downloading
        }
        throw DayOneSourceError.notOnDevice
    }
    func preview(_ draft: DayOneImportDraft, choice: DayOneMerge.Choice) throws -> DayOnePreview {
        try diary.authorizeRead()
        return try DayOneImportHandler.preview(draft.plan, choice: choice, context: ModelContext(app.container), store: files)
    }
    func availableBytes() -> Int? { DayOneImportRun.availableBytes() }

    /// The long import. `run` pauses, continues and cancels it; `resuming` continues an earlier batch of the same file.
    func commit(_ draft: DayOneImportDraft, choice: DayOneMerge.Choice, run: DayOneImportRun, resuming: UUID?) async throws -> DayOneReceipt {
        try diary.authorizeRead()
        guard let files else { throw DayOneSourceError.storeNotReady }
        let pipeline = DayOneMediaPipeline(store: files, transcoder: DiaryMediaTranscoder())
        return try await app.performLongDiaryImport { lease in
            let control = DayOneImportControl(lease: lease,
                                              checkpoint: { try await run.checkpoint($0) },
                                              setInterrupt: { run.setInterrupt($0) },
                                              progress: { run.update($0) },
                                              pausePending: { run.willPause($0) })
            return try await DayOneImportHandler.commit(draft.plan, archive: draft.archive, fileName: draft.fileName, fileHash: draft.fileHash, choice: choice,
                                                        media: pipeline, control: control, writer: Self.writer, resuming: resuming)
        }
    }
    /// Compatibility path (fixtures): no session record, a `(done, total)` progress.
    func commit(_ draft: DayOneImportDraft, choice: DayOneMerge.Choice, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> DayOneReceipt {
        let run = DayOneImportRun(record: nil, estimatedSeconds: nil)
        defer { run.stopObserving() }
        run.onProgress = { progress($0.done, $0.total) }
        return try await commit(draft, choice: choice, run: run, resuming: nil)
    }
    func undo(_ batch: UUID) async throws {
        let container = app.container
        try await app.performDiaryImport { now in try DayOneImportHandler.undo(batch: batch, context: ModelContext(container), now: now, writer: Self.writer) }
        if DayOneImportSessionRecord.load()?.batchID == batch { DayOneImportSessionRecord.clear() }
    }
    func discard(_ draft: DayOneImportDraft?) { draft?.access.close() }

    /// The record a run keeps while it works, so a stopped import can be continued from the same file.
    func startRecord(for draft: DayOneImportDraft, resuming: UUID?) -> DayOneImportSessionRecord {
        DayOneImportSessionRecord(fileName: draft.fileName, fileHash: draft.fileHash,
                                  bookmark: try? draft.access.url.bookmarkData(options: .minimalBookmark), batchID: resuming)
    }
    /// The saved record, only while its batch can still be continued in this store: a record left by another store (a restore, a
    /// UI-test store) or by a batch that finished or was undone is cleared instead of offered.
    func continuableRecord() -> DayOneImportSessionRecord? {
        guard let record = DayOneImportSessionRecord.load() else { return nil }
        if let id = record.batchID {
            let batch = try? ModelContext(app.container).fetch(FetchDescriptor<ImportBatch>(predicate: #Predicate { $0.id == id })).first
            let summary = batch.flatMap { try? JSONDecoder().decode(DayOneBatchSummary.self, from: $0.summaryJSON) }
            guard let batch, batch.kind == "dayOne", batch.fileHash == record.fileHash, let summary, summary.undoneAt == nil, summary.entriesWritten != true else {
                DayOneImportSessionRecord.clear(); return nil
            }
        }
        return record
    }
    /// The file a record names, when it can still be reached without asking.
    func resolve(_ record: DayOneImportSessionRecord) -> URL? {
        guard let bookmark = record.bookmark else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [], bookmarkDataIsStale: &stale)
    }

    static func message(_ error: Error) -> String {
        switch error {
        case DayOneImportError.noJournal: "لم نجد في الملف دفترًا من داي ون. صدّر من داي ون بصيغة JSON، ثم اختر ملف ZIP كما هو."
        case DayOneImportError.archive(let inner): message(inner)
        case DayOneImportError.partial: "توقّف الاستيراد في منتصفه، وما نُقل منه صار في دفترك. تابعه من الملف نفسه ليكمل ما بقي دون تكرار، أو تراجع عنه من سجل الاستيراد."
        case DayOneImportError.journalTooLarge(let name, _): "دفتر «\(name)» في هذا الملف أكبر من أن يُقرأ دفعة واحدة. صدّره من داي ون على أجزاء بالتاريخ، واستورد كل جزء وحده. لم يُكتب شيء."
        case DayOneImportError.batchLost: "تغيّر مخزن مدار أثناء الاستيراد (استُعيدت نسخة احتياطية). ما حُفظ قبلها بقي؛ أعد الاستيراد من الملف نفسه ليكمل."
        case DayOneSourceError.notOnDevice: "الملف في iCloud Drive ولم يُنزَّل إلى الآيفون، ومدار لا يقرأ ملفًا بهذا الحجم من iCloud مباشرة. انقله في تطبيق الملفات إلى «على الآيفون» أو إلى قرص خارجي، أو صدّره من داي ون على أجزاء أصغر."
        case DayOneSourceError.downloading: "بدأ تنزيل الملف من iCloud Drive. اختره مرة أخرى حين يكتمل تنزيله في تطبيق الملفات."
        case DayOneSourceError.storeNotReady: "مخزن المرفقات لم يُفتح بعد. أغلق مدار وافتحه ثم أعد المحاولة. لم يُكتب شيء."
        case is ZIPIOError: "تعذّرت قراءة الملف. إن كان على قرص خارجي فتأكد أنه موصول، ثم اختره مرة أخرى."
        case ZIPReaderError.notZIP: "هذا الملف ليس ملف ZIP. اختر الملف الذي أعطاك إياه داي ون عند التصدير بصيغة JSON."
        case ZIPReaderError.encrypted: "الملف مقفل بكلمة سر. صدّره من داي ون دون تشفير ثم أعد المحاولة."
        case ZIPReaderError.tooLarge: "في الملف جزء أكبر مما يستطيع مدار قراءته دفعة واحدة. صدّر من داي ون على أجزاء. لم يُكتب شيء."
        case ZIPReaderError.unsupportedMethod: "الملف مضغوط بطريقة لا يقرؤها مدار. أعد التصدير من داي ون."
        case ZIPReaderError.corrupt, ZIPReaderError.checksum, ZIPReaderError.unsafePath: "الملف ناقص أو تالف. أعد التصدير من داي ون ثم جرّب مرة أخرى."
        case let error as DataError: if case .invalidValue(let text) = error, text.contains("غير جاهزة") { "المذكرات غير جاهزة بعد. أعد المحاولة بعد لحظات." } else { "لم يكتمل الاستيراد، ولم يتغيّر شيء في دفترك." }
        case is BackupOperationError: "مدار مشغول بنسخة احتياطية الآن. أعد المحاولة بعد قليل."
        default: "لم يكتمل الاستيراد قبل أن يُحفظ شيء، فدفترك كما كان."
        }
    }
}
