import Foundation
import SwiftUI
import Observation
import SwiftData
import MadarData
import MadarCore
import MadarSnapshots
import WidgetKit
import MadarCommands
import MadarInbox
import MadarMoney
import MadarPrayer

typealias JSONValue = MadarData.JSONValue
struct AppUndoToken { let id: UUID; let expiresAt: Date }

struct MoneyObligationRouteRequest: Equatable {
    let id: UUID
    let due: MoneyObligationDue

    init(due: MoneyObligationDue) {
        id = UUID()
        self.due = due
    }
}

@MainActor @Observable
final class AppSession {
    let madarTour = MadarTour()
    private static let bahwReturnStateKey = "sys.bahwReturnPlan"
    let diaryPlayback = DiaryPlayback()
    /// One voice controller for the whole session, so a take survives the writing page being rebuilt or closed.
    @ObservationIgnored private(set) lazy var diaryVoice = DiaryVoiceController(app: self)
    var diaryRoute: Route?
    /// A diary root link waits for child editors that own an explicit save/discard path.
    var diaryRootRequestID: UUID?
    var diaryRootDraftBlockers: Set<UUID> = []
    var quranRoute: Route?
    /// M4-V03: «السنة وما يهمّك» pushed from the lobby (`madar://bahw/year`).
    var yearOpen = false
    var yearDayID: UUID?
    var widgetMakerRoute: Route?
    var widgetMakerRouteID: UUID?
    var moneyOpen = false
    /// One-shot: the money room opens straight on the bank messages (after the old-Madar move left some for review).
    var moneyOpensMessages = false
    var moneyRoute: Route?
    /// One-shot lobby handoff. The destination re-reads this due from the store before selecting it.
    var moneyObligationRequest: MoneyObligationRouteRequest?
    /// A money-root link closes the pushed screens, but waits while the expense draft holds unsaved input.
    var moneyRootRequestID: UUID?
    var moneyRootDraftBlockers: Set<UUID> = []
    /// A Mihbara link waits while a note editor (reader page note, notebook note) holds unsaved text.
    var mihbaraRootDraftBlockers: Set<UUID> = []
    var mihbaraOpen = false
    var mihbaraBookToOpen: UUID?
    var mihbaraRoute: Route?
    var searchRoute: Route?
    var settingsRoute: Route?
    var moneyExpenseSeed: MoneyExpenseSeed?
    @ObservationIgnored private var queuedMoneyExpenseSeeds: [MoneyExpenseSeed] = []
    /// Owner 17 Nov 2026: habits are a tab of their own; opening them selects the tab.
    var habitsOpen: Bool {
        get { false }
        set { if newValue { selectedTab = "habits" } }
    }
    /// The lobby habits card's chosen period; kept here so a block rebuilt after a save (e.g. leaving «رتّب») keeps it.
    var lobbyHabitPeriod: String?
    /// A lobby-root link waits for the habits editor to close so its local, unsaved fields stay visible.
    var bahwRootRequestID: UUID?
    var habitRouteID:UUID?
    /// One-shot return to the selected year-month after opening one of its habit records.
    var bahwYearReturnAfterHabitRoute = false
    /// A search result can open the matching saved trip leg in the lobby's travel sheet.
    var bahwTripRouteID: UUID?
    private(set) var container: ModelContainer
    let managedStore: ManagedDataStore?
    let snapshotStore: SnapshotStore
    private(set) var maintenanceInProgress = false
    /// A backup copy (weekly or manual) reads the store and never swaps it, so room reads go on while it runs (owner, 19 Dec 2026:
    /// the Quran room sat on a blank spinner for minutes while the weekly backup ran at launch). Writes and restores still wait.
    private(set) var maintenanceIsCopyOnly = false
    var storeReadsBlocked: Bool { maintenanceInProgress && !maintenanceIsCopyOnly }
    /// A write asked for while a backup copy runs waits for the copy instead of failing (the room is open during it).
    /// A restore still refuses writes as before.
    func waitOutBackupCopy() async {
        while maintenanceInProgress && maintenanceIsCopyOnly { await withCheckedContinuation { maintenanceWaiters.append($0) } }
    }
    func copyingBackup<T>(_ operation: () async throws -> T) async rethrows -> T {
        maintenanceIsCopyOnly = true
        defer { maintenanceIsCopyOnly = false }
        return try await operation()
    }
    /// Every decrement path (`endWrite`, `endNotificationStoreAccess`, the drain's `defer`) passes through here, so a waiting
    /// `quiesceWriters` is woken exactly when the last writer leaves instead of spinning the main actor.
    private var pendingWrites = 0 { didSet { if pendingWrites <= 0 { resumeQuiesceWaiters() } } }
    @ObservationIgnored private var quiesceWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var maintenanceWaiters: [CheckedContinuation<Void, Never>] = []
    /// P4: a Day One import is running (its media pass can take hours; the write lease is held per batch only).
    private(set) var diaryImportActive = false
    /// A scheduled backup that came due during the import: skipped then, run once when the import ends.
    @ObservationIgnored var backupDeferredByDiaryImport = false
    /// AU-97: writes the user started (every `beginWrite`), without inbox drains or notification-store reads; sheets read it
    /// through `madarSheetLock` so none can be swiped away mid-save.
    private(set) var userWritesInFlight = 0
    private var notificationStoreAccessSuspended = false
    var backupService: (any BackupUIService)?
    var syncService: (any SyncUIService)?
    /// Every protected read goes through this one check. With the app lock removed (owner, 10 Nov 2026) `MadarApp` opens it as soon as the store is open;
    /// it stays closed on a bare session (tests close and reopen it with `redactProtectedData()` / `authorizeProtectedData()`).
    private(set) var protectedDataAuthorized = false
    private(set) var notificationAuthorization = "unknown"
    private(set) var bahwReturnPlanDay: Int?
#if DEBUG
    var bankCorpusImportedInputCount = 0
    var diaryBoundaryUITestClockOverride: Date?
#endif
    /// Bumped each time a diary composer has left and saved its draft: another composer still on screen under it re-reads the shared draft.
    var diaryComposerEpoch = 0
    /// A failed inline correction stays recoverable while the app session lives, even if its day page disappears. Never persisted.
    @ObservationIgnored private var diaryCorrectionDrafts = DiaryCorrectionDraftCache()
    @ObservationIgnored private var diaryCorrectionRevision = 0
    func diaryCorrectionDraft(for id: String) -> DiaryLineCorrection? { diaryCorrectionDrafts.draft(for: id) }
    func failedDiaryCorrectionDraft(for id: String) -> DiaryLineCorrection? { diaryCorrectionDrafts.failedDraft(for: id) }
    func failedDiaryCorrectionDrafts(for ids: [String]) -> [DiaryLineCorrection] { diaryCorrectionDrafts.failedDrafts(for: Set(ids)) }
    func queuedDiaryCorrectionSave(_ correction: DiaryLineCorrection) -> DiaryLineCorrection? { diaryCorrectionDrafts.queuedSave(correction) }
    func nextDiaryCorrectionRevision() -> Int { diaryCorrectionRevision &+= 1; return diaryCorrectionRevision }
    func updateDiaryCorrectionDraft(_ correction: DiaryLineCorrection) { diaryCorrectionDrafts.update(correction) }
    func markDiaryCorrectionSaving(_ correction: DiaryLineCorrection) { diaryCorrectionDrafts.markSaving(correction) }
    func markDiaryCorrectionSubmitted(_ correction: DiaryLineCorrection) { diaryCorrectionDrafts.markSubmitted(correction) }
    func retainFailedDiaryCorrection(_ correction: DiaryLineCorrection) { diaryCorrectionDrafts.retainFailure(correction) }
    @discardableResult func completeDiaryCorrection(_ correction: DiaryLineCorrection, revisionID: String) -> DiaryLineCorrection? {
        diaryCorrectionDrafts.complete(correction, revisionID: revisionID)
    }
    func discardDiaryCorrectionDraft(_ correction: DiaryLineCorrection) { diaryCorrectionDrafts.discard(correction) }
    /// Bumped when a library photo is linked to a page: every day-photo strip on screen (page and grown composer) drops it at once.
    var diaryPhotoEpoch = 0
    @ObservationIgnored weak var prayerNotifications: PrayerNotificationCoordinator?
    @ObservationIgnored var plannedQuranReminderDetails: [String: PlannedQuranReminderDetail] = [:]
    @ObservationIgnored let moneyReadingCache = MoneyReadingCache()
    @ObservationIgnored private var widgetHabitRefreshPending = false
    let schema: SettingsSchema
    var store: SettingsStore
    private(set) var values: [String: JSONValue] = [:]
    private(set) var undoToken: AppUndoToken?
    private(set) var undoMessage = ""
    /// Owner, 24 Oct 2026: «التراجع متاح… يتكرر وصاير مزعج مره ويطول». The toast shows for a few seconds; the undo
    /// itself stays valid until its token expires.
    private(set) var undoToastVisible = false
    /// Owner 22 Nov 2026 (mockup «أ»): a removal made while the pill still shows leaves the earlier one peeking behind it.
    private(set) var undoEarlierMessage: String?
    /// Owner 28 Nov 2026: «يهمني الايموشنز». Every saved change answers once under the finger, from one place (`TabShell`),
    /// instead of ninety screens each closing in silence: a removal feels firm, a finished thing succeeds, a save is a soft tap.
    /// A habit completion is left to the ring's own sweep so it is never felt twice.
    enum Feel: Equatable { case done, saved, removed }
    private(set) var feel: Feel = .saved
    private(set) var feelPulse = 0
    /// Played from here, not from a view: a save made inside a full-screen cover (quick expense, Quran session, the reader)
    /// must be felt even when the tab shell is out of the window.
    private func answer(_ kind: Feel) {
        feel = kind; feelPulse &+= 1
        #if canImport(UIKit) && !os(watchOS)
        switch kind {
        case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .saved: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
        case .removed: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.75)
        }
        #endif
    }
    static func feel(for message: String) -> Feel? {
        if message == "سُجّلت" { return nil }
        if undoIsWorthShowing(message) { return .removed }
        if ["سُجّل المصروف", "سُجّل الدخل", "فُتحت الدورة", "سُجّلت الجلسة"].contains(message) || message.hasPrefix("خُتم") || message.hasPrefix("اكتمل") { return .done }
        return .saved
    }
    /// UI tests reach the toast after several steps, so a UI-test store keeps it two minutes unless
    /// MADAR_UI_UNDO_SECONDS says otherwise (DEBUG only). The app itself shows it for four seconds.
    static var undoToastSeconds: Double {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let text = environment["MADAR_UI_UNDO_SECONDS"], let seconds = Double(text) { return seconds }
        if environment["MADAR_UI_STORE_ID"] != nil { return 120 }
        #endif
        return 4
    }
    /// Owner, 30 Oct 2026: «الزر حق التراجع… طريقه خروجه وبقائه مزعجه». It popped in and out and every screen jumped
    /// under it; now it glides in and out with the screen, and stays four seconds instead of six.
    private func setUndoToast(_ visible: Bool) {
        guard undoToastVisible != visible else { return }
        withAnimation(.smooth(duration: 0.35)) { undoToastVisible = visible; if !visible { undoEarlierMessage = nil } }
    }
    /// A swipe down puts the toast away; the undo itself stays valid until its token expires, as before.
    func hideUndoToast() { toastTask?.cancel(); setUndoToast(false) }
    /// Screens that draw their own undo line right now (`hostsUndo`).
    var localUndoHosts = 0
    var errorMessage: String?
    var onboardingComplete = false
    var selectedTab = "foundation"
    /// The room whose first-open introduction is showing (RoomIntro.swift).
    var pendingIntro: BahwBlock?
    /// Focused full-screen flows (the expense keypad, the year) that hide the tab bar also hide the glass accessory.
    var accessoryHiders: Set<String> = []
    /// Sheets and covers on screen that carry their own error alert, oldest first. Only the newest shows the error: an outer one (or the
    /// root) presenting the same alert pushed the inner sheet away, which closed the Mihbara reader on a save error.
    var sheetErrorHosts: [UUID] = []
    /// Height of the floating bottom bar, measured by `TabShell`; each room's navigation root adds it to its own bottom safe area.
    var tabBarHeight: CGFloat = 0
    /// Raised by a lobby suggestion to open the «شيء ينتظرك» sheet instead of a room.
    var attentionRequest = 0
    /// Temporary in-app lobby deferrals. They are deliberately not notifications or persisted user data.
    var bahwSuggestionSnoozes: [String: Date] = [:]
    /// Active, actually scheduled lobby reminders loaded from the device-only notification ledger.
    var bahwScheduledSuggestionReminders: [String: Date] = [:]
    /// Current-process navigation context only; MoneyLogView never keeps free-text search here.
    var moneyLogViewState = MoneyLogViewState()
    /// Owner, 29 Nov 2026: unsorted bank and Shortcut messages pop up over any room; a bump asks the root to show them now.
    var messagesPopupRequest = 0
    /// True while that pop-up is up, so the lobby's own sheet waits instead of colliding with it.
    var messagesPopupShowing = false
    /// Bumped by every reload that may have changed data: the lobby, the widget maker and the diary (which shows every room's
    /// day) read it. A room's own pages read their room's counter instead, so a write in one room does not reload the others.
    private(set) var prayerRevision = 0
    private(set) var moneyRevision = 0
    private(set) var quranRevision = 0
    private(set) var booksRevision = 0
    /// Habits also count reading, wird and review, so Quran and Mihbara writes bump it too.
    private(set) var habitsRevision = 0
    /// T08: the lobby money tile reads this cached payload; the store is read again only when a write (a revision or a money
    /// command) or the five-minute bucket changes, never inside a view's `body` on every render.
    private(set) var moneyPayloadEpoch = 0
    @ObservationIgnored private var moneyPayloadCache: (revision: Int, epoch: Int, bucket: Int, hidden: Bool, value: RoomWidgetSnapshot)?
    func cachedMoneyWidgetPayload(hidden: Bool, at now: Date) -> RoomWidgetSnapshot {
        let revision = prayerRevision, epoch = moneyPayloadEpoch, bucket = Int(now.timeIntervalSince1970 / 300)
        if let cache = moneyPayloadCache, cache.revision == revision, cache.epoch == epoch, cache.bucket == bucket, cache.hidden == hidden { return cache.value }
        let value = moneyWidgetPayload(hidden: hidden, at: now)
        moneyPayloadCache = (revision, epoch, bucket, hidden, value)
        return value
    }
    /// The lobby asks for habit readings from several tiles every minute; the answer only changes after a write (a new revision)
    /// or when the five-minute bucket turns over, so it is read once per such change.
    @ObservationIgnored private var habitReadingsCache: (revision: Int, bucket: Int, rows: [HabitReading])?
    /// Bumped when a background habit read lands, so the tiles that showed the previous answer redraw with the new one.
    private(set) var habitReadingsVersion = 0
    @ObservationIgnored private var habitReadingsRefresh: (revision: Int, bucket: Int)?
    func habitReadings(at now: Date) -> [HabitReading] {
        let bucket = Int(now.timeIntervalSince1970 / 300), revision = prayerRevision
        _ = habitReadingsVersion
        if let cache = habitReadingsCache, cache.revision == revision, cache.bucket == bucket { return cache.rows }
        guard let stale = habitReadingsCache else {
            // The very first read is synchronous, so the lobby never draws an empty habits tile on launch.
            let rows = (try? HabitRepository(context: ModelContext(container)).readings(at: now)) ?? []
            habitReadingsCache = (revision, bucket, rows)
            return rows
        }
        // FB-38: after a write (a habit tap, a prayer) the last answer stays on screen while the new one is read off the main thread.
        if habitReadingsRefresh?.revision != revision || habitReadingsRefresh?.bucket != bucket {
            habitReadingsRefresh = (revision, bucket)
            let container = container
            Task {
                let rows = await Task.detached(priority: .userInitiated) { (try? HabitRepository(context: ModelContext(container)).readings(at: now)) ?? [] }.value
                // A write landed during the read: the next call reads again; the redraw makes that call happen.
                if prayerRevision == revision { habitReadingsCache = (revision, bucket, rows) } else { habitReadingsRefresh = nil }
                habitReadingsVersion &+= 1
            }
        }
        return stale.rows
    }
    @ObservationIgnored var bahwLocationCache: (revision: Int, valid: Range<Date>, place: ActivePlace, options: PrayerCalculationOptions)?
    @ObservationIgnored var bahwPrayerDays: (day: GregorianDay, place: ActivePlace, options: PrayerCalculationOptions, values: [PrayerDay])?
    /// The habit orbit reuses day starts and calendar periods while deriving its moving clock dot from the current instant.
    @ObservationIgnored var bahwHabitOrbitCache: BahwHabitOrbitSchedule?
    #if DEBUG
    @ObservationIgnored var failFirstNotebookSave = false
    @ObservationIgnored private var failFirstGoodreadsImport = false
    @ObservationIgnored private var failFirstQuranLevelWrite = false
    @ObservationIgnored private var remainingMihbaraLocatorFailures = 0
    @ObservationIgnored private var failMihbaraLocatorOnReaderClose = false
    @ObservationIgnored private var failFirstMihbaraSessionSave = false
    @ObservationIgnored private var failFirstMihbaraInkSave = false
    @ObservationIgnored private var quranLevelWriteHoldUsed = false
    @ObservationIgnored var afterInboxRefreshForTesting: (@MainActor () async -> Void)?
    #endif
    var settingsQuery = ""
    private let bus: CommandBus
    let commandAdapter: DurableCommandAdapter
    let pendingInbox: PendingInbox
    @ObservationIgnored private var inboxDrainRequestedAgain = false
    private(set) var inboxReviewRevision = 0
    @ObservationIgnored private lazy var inboxDrainer = InboxDrainer(inbox: pendingInbox, bus: bus, generation: { [weak self] in
        guard let self else { throw DataError.invalidValue("session unavailable") }
        return try self.inboxGeneration()
    }, hasReceipt: { [weak self] id in
        guard let self else { throw DataError.invalidValue("session unavailable") }
        return try self.commandAdapter.hasReceipt(commandID: id)
    }, refresh: { [weak self] in
        guard let self else { throw DataError.invalidValue("session unavailable") }
        try self.reload(); try self.publishSnapshot()
        try (self.syncService as? AppSyncService)?.processLocalHistory()
        WidgetCenter.shared.reloadAllTimelines()
        #if DEBUG
        await self.afterInboxRefreshForTesting?()
        #endif
    }, shouldPause: { [weak self] in
        self?.maintenanceInProgress != false || !MadarPlatform.isProtectedDataAvailable
    }, authorization: { [weak self] command in
        guard let self else { return .init(status: .needsApp) }
        guard MadarPlatform.isProtectedDataAvailable else { return .init(status: .needsUnlock) }
        // §16 authorize: prayer.log and habit.complete are blindWrite even with whole-app Face ID protection.
        // App-only settings never enter via transport, even if it claims source: app.
        if CommandBus.transportBlindWriteNames.contains(command.name) { return nil }
        return nil
    })
    private var expiryTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var spotlightBookSnapshot: [AppSpotlightBookRecord]?
    @ObservationIgnored private var spotlightDomainsClearedWhileDisabled = false
    @ObservationIgnored private var spotlightReconciliationRevision: UInt64 = 0
    @ObservationIgnored private var spotlightReconciliationTask: Task<Void, Never>?
    @ObservationIgnored private let spotlightIndexOperation: AppSpotlightIndexOperation

    static let supportedKeys = ["core.dayStart", "core.paperSound", "core.firstCalendar", "core.hijriSource", "core.hijriOffset", "core.weekStart", "core.theme", "core.numerals", "core.homeCity", "core.spotlightIndex", "core.essentials", "core.travelMode", "salah.tripMethod", "salah.travelShortenCombine", "notes.eveningLine", "salah.method", "salah.asr", "salah.highLatitudeRule", "salah.offsets", "notif.thisDeviceReminders", "notif.dailyBudget", "notif.quietAfterIsha", "notif.quietFrom", "notif.quietUntil", "bahw.yearWhich", "bahw.upcomingCount", "bahw.streakBreakAfter", "bahw.reminder", "bahw.travelFreezesHome", "bahw.smartPresence", "bahw.widgetScope"]

    init(
        container: ModelContainer,
        managedStore: ManagedDataStore? = nil,
        groupDirectory: URL? = nil,
        spotlightIndexOperation: @escaping AppSpotlightIndexOperation = { enabled, records in
            if enabled { try await AppSpotlightIndexing.replaceBookItems(records) }
            else { try await AppSpotlightIndexing.removeAppItems() }
        }
    ) throws {
        self.container = container
        self.managedStore = managedStore
        self.spotlightIndexOperation = spotlightIndexOperation
        guard let group = groupDirectory ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.alqzan.madar2") else { throw DataError.missingAppGroup }
        #if DEBUG
        let notebookTest = ProcessInfo.processInfo.environment
        failFirstNotebookSave = notebookTest["MADAR_UI_NOTE_FAIL_FIRST_SAVE"] == "1"
            && notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent
            && group.deletingLastPathComponent().lastPathComponent == "UITestStores"
        failFirstGoodreadsImport = notebookTest["MADAR_UI_MIHBARA_IMPORT_GOODREADS_FAIL_ONCE"] == "1"
            && notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent
            && group.deletingLastPathComponent().lastPathComponent == "UITestStores"
        failFirstQuranLevelWrite = notebookTest["MADAR_UI_QURAN_LEVEL_WRITE_FAIL_ONCE"] == "1"
            && notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent
            && group.deletingLastPathComponent().lastPathComponent == "UITestStores"
            && notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent
            && group.deletingLastPathComponent().lastPathComponent == "UITestStores"
        if notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent,
           group.deletingLastPathComponent().lastPathComponent == "UITestStores",
           let failures = Int(notebookTest["MADAR_UI_MIHBARA_LOCATOR_FAIL_COUNT"] ?? ""),
           (1...5).contains(failures) {
            remainingMihbaraLocatorFailures = failures
        }
        if notebookTest["MADAR_UI_STORE_ID"] == group.lastPathComponent,
           group.deletingLastPathComponent().lastPathComponent == "UITestStores" {
            failMihbaraLocatorOnReaderClose = notebookTest["MADAR_UI_MIHBARA_LOCATOR_FAIL_ON_CLOSE"] == "1"
            failFirstMihbaraSessionSave = notebookTest["MADAR_UI_MIHBARA_SESSION_SAVE_FAIL_ONCE"] == "1"
            failFirstMihbaraInkSave = notebookTest["MADAR_UI_MIHBARA_INK_SAVE_FAIL_ONCE"] == "1"
        }
        #endif
        snapshotStore = SnapshotStore(directory: group.appending(path: "Snapshots", directoryHint: .isDirectory))
        pendingInbox = PendingInbox(directory: group.appending(path: "PendingInbox", directoryHint: .isDirectory))
        commandAdapter = DurableCommandAdapter(containerProvider: { try managedStore?.containerForTransaction() ?? container }, lockDirectory: managedStore?.commandLockURL.deletingLastPathComponent() ?? group, transactionClock: { _ in prayerUITestClock(.now) }, generationProvider: {
            if let managedStore { return managedStore.binding.generationID }
            return try PendingInbox(directory: group.appending(path: "PendingInbox")).currentGeneration()?.generationID
        })
        bus = CommandBus(adapter: commandAdapter)
        schema = try SettingsSchema.bundled()
        store = SettingsStore(context: container.mainContext, schema: schema)
        _ = try PrayerHistoryMaintenance.removeUnperformedPrayerHistory(in: container.mainContext, now: prayerNow())
        _ = try PrayerHistoryMaintenance.removeAllPrayerRecords(in: container.mainContext, now: prayerNow())
        _ = try? HabitJamaahConversion.convert(in: container.mainContext, today: GregorianDay.containing(prayerNow(), in: ActivePlace.riyadh.timeZone), now: prayerNow())
        #if DEBUG
        try prepareStyleSettingsFixture()
        try prepareQuranHomeFixture(group: group)
        try prepareDiaryHomeFixture(group: group)
        try prepareLegacyTrial()
        try prepareHabitFixture(group: group)
        try prepareMoneyFixture(group: group)
        try prepareMihbaraFixture(group: group)
        // Fixture photos are written straight into the store; the app's own writes always hash them, and the backup refuses a row
        // whose bytes do not match its hash, so the first automatic backup at launch would fail on a fixture.
        try sealUITestFixtureMediaHashes()
        // Opens a room at launch for layout checks (iPad captures cannot tap the sidebar).
        if ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] != nil, let tab = ProcessInfo.processInfo.environment["MADAR_UI_START_TAB"] { selectedTab = tab }
        #endif
        try reload()
        let devices = try container.mainContext.fetch(FetchDescriptor<DeviceSetting>())
        onboardingComplete = devices.contains { $0.key == "sys.onboardingCompleted" && $0.valueJSON == Data("true".utf8) && $0.deletedAt == nil }
        try publishSnapshot()
    }

    /// Bumped on every store reload (after each write and each return to the app): derived read caches key on it.
    @ObservationIgnored private(set) var storeGeneration = 0
    @ObservationIgnored let bahwReads = BahwReadCache()
    /// `domains`: the rooms whose data may have changed. A command names its own room; settings, sync, undo, a restore and a
    /// return to the app reload all. An empty set (a read-only refresh such as the reminder re-plan) bumps no counter unless
    /// the store itself was swapped underneath.
    func reload(domains: DataDomains = .all) throws {
        if !domains.isEmpty { storeGeneration &+= 1 }
        let previousContainer = container
        if let managedStore { try managedStore.refreshIfNeeded(); container = managedStore.container }
        let containerChanged = container !== previousContainer
        let changed = containerChanged ? .all : domains
        if containerChanged { moneyReadingCache.invalidate(); diaryCorrectionDrafts.clearAll() }
        if changed.contains(.quran) { plannedQuranReminderDetails.removeAll() }
        store = SettingsStore(context: ModelContext(container), schema: schema)
        // One read per table, not one per setting: this runs after every write and every return to the app.
        // Assign only on a real change: every screen reads `values`, so an equal reassignment re-rendered them all.
        let fresh = try store.allValues()
        if fresh != values { values = fresh }
        // B2-13: the shortcut cannot open the store, so it reads the home currency from this one shared value.
        if case .string(let currency) = values["core.currency"], let defaults = UserDefaults(suiteName: "group.com.alqzan.madar2"), defaults.string(forKey: "core.currency") != currency {
            defaults.set(currency, forKey: "core.currency")
        }
        guard !changed.isEmpty else { return }
        if domains.isEmpty { storeGeneration &+= 1 }
        prayerRevision &+= 1
        if changed.contains(.money) { moneyRevision &+= 1 }
        if changed.contains(.quran) { quranRevision &+= 1 }
        if changed.contains(.books) { booksRevision &+= 1 }
        if !changed.isDisjoint(with: [.habits, .quran, .books]) { habitsRevision &+= 1 }
    }
    /// Records an authorized app visit. The state lives in a local DeviceSetting and is never sent to CloudKit.
    func recordBahwReturnVisit() {
        guard protectedDataAuthorized else { return }

        let now = prayerNow()
        let today = AppBahwService(session: self, evaluationDate: now).today
        let context = ModelContext(container)
        let key = Self.bahwReturnStateKey
        do {
            let rows = try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == key }))
            let existing = rows.filter { $0.mergedInto == nil }.max {
                $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt < $1.updatedAt
            }
            let previous = existing.flatMap { try? JSONDecoder().decode(BahwReturnVisitState.self, from: $0.valueJSON) }
            let next = BahwReturnPlanEngine.recordVisit(on: today, state: previous)
            let nextDay = BahwReturnPlanEngine.dayNumber(on: today, state: next)

            if next == previous {
                bahwReturnPlanDay = nextDay
                return
            }

            let row = existing ?? DeviceSetting()
            if row.modelContext == nil {
                row.id = StableIdentity.uuid(for: "DeviceSetting:\(key)")
                context.insert(row)
            }
            let localStore = SettingsStore(context: context, schema: schema)
            row.key = key
            row.valueJSON = try JSONEncoder().encode(next)
            row.writerID = try localStore.writerIDForWrite(now: now)
            row.updatedAt = StableIdentity.monotonic(now: now, previous: row.updatedAt)
            row.restoredAt = max(row.updatedAt, (row.deletionBarrierAt ?? .distantPast).addingTimeInterval(0.001))
            row.deletedAt = nil
            try context.save()
            bahwReturnPlanDay = nextDay
        } catch {
            bahwReturnPlanDay = nil
            errorMessage = "تعذّر حفظ خطة العودة على هذا الجهاز. حاول فتح البهو مرة أخرى."
        }
    }
#if DEBUG
    func seedBahwReturnPlanFixtureIfRequested() {
        guard ProcessInfo.processInfo.environment["MADAR_UI_RETURN_PLAN"] == "1" else { return }
        let key = Self.bahwReturnStateKey
        let context = ModelContext(container)
        do {
            let rows = try context.fetch(FetchDescriptor<DeviceSetting>(predicate: #Predicate { $0.key == key }))
            guard !rows.contains(where: { $0.deletedAt == nil && $0.mergedInto == nil }) else { return }
            let today = AppBahwService(session: self, evaluationDate: prayerNow()).today
            let state = BahwReturnVisitState(lastVisitedDay: today.adding(days: -3))
            let row = rows.first ?? DeviceSetting()
            if row.modelContext == nil {
                row.id = StableIdentity.uuid(for: "DeviceSetting:\(key)")
                context.insert(row)
            }
            let localStore = SettingsStore(context: context, schema: schema)
            row.key = key
            row.valueJSON = try JSONEncoder().encode(state)
            row.writerID = try localStore.writerIDForWrite(now: prayerNow())
            row.updatedAt = StableIdentity.monotonic(now: prayerNow(), previous: row.updatedAt)
            row.restoredAt = row.updatedAt
            row.deletedAt = nil
            try context.save()
        } catch {
            errorMessage = "تعذّر تجهيز حالة العودة للاختبار."
        }
    }
#endif
    func reconcileSpotlightIndex(reportFailure: Bool = false) async {
        spotlightReconciliationRevision &+= 1
        let revision = spotlightReconciliationRevision
        let enabled = bool("core.spotlightIndex")
        if enabled {
            spotlightDomainsClearedWhileDisabled = false
        } else {
            // An in-flight index or deletion may have changed Spotlight even if its
            // completion becomes stale. Never let a newer enable trust that snapshot.
            spotlightBookSnapshot = nil
        }
        if !enabled, spotlightDomainsClearedWhileDisabled, spotlightReconciliationTask == nil { return }

        let previousTask = spotlightReconciliationTask
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self, self.spotlightReconciliationRevision == revision else { return }
            await self.performSpotlightReconciliation(enabled: enabled, revision: revision, reportFailure: reportFailure)
        }
        spotlightReconciliationTask = task
        await task.value
        if spotlightReconciliationRevision == revision { spotlightReconciliationTask = nil }
    }

    private func performSpotlightReconciliation(enabled: Bool, revision: UInt64, reportFailure: Bool) async {
        guard spotlightReconciliationRevision == revision, bool("core.spotlightIndex") == enabled else { return }
        if !enabled {
            do {
                try await spotlightIndexOperation(false, [])
                guard spotlightReconciliationRevision == revision, !bool("core.spotlightIndex") else { return }
                spotlightBookSnapshot = nil
                spotlightDomainsClearedWhileDisabled = true
            } catch {
                guard spotlightReconciliationRevision == revision, !bool("core.spotlightIndex") else { return }
                if reportFailure { errorMessage = "تعذّر تنظيف نتائج البحث لهذا الجهاز." }
            }
            return
        }

        do {
            let books = try ModelContext(container).fetch(FetchDescriptor<Book>())
            let records = AppSpotlightIndexing.records(from: books)
            guard records != spotlightBookSnapshot || spotlightDomainsClearedWhileDisabled else { return }
            guard spotlightReconciliationRevision == revision, bool("core.spotlightIndex") else { return }
            // Once a write starts, a newer request must re-read/re-index even when it
            // returns to the previous snapshot; this operation may finish out of date.
            spotlightBookSnapshot = nil
            try await spotlightIndexOperation(true, records)
            guard spotlightReconciliationRevision == revision, bool("core.spotlightIndex") else { return }
            spotlightBookSnapshot = records
            spotlightDomainsClearedWhileDisabled = false
        } catch {
            guard spotlightReconciliationRevision == revision, bool("core.spotlightIndex") else { return }
            spotlightBookSnapshot = nil
            if reportFailure { errorMessage = "تعذّر تحديث نتائج بحث الكتب. أعد المحاولة بعد قليل." }
        }
    }
    func openSpotlightBook(_ id: UUID) {
        mihbaraBookToOpen = id
        selectedTab = "mihbara"
    }
    func prayerSnapshot(at now: Date) throws -> PrayerSnapshot {
        _ = prayerRevision // Observation invalidates the derived view after a committed write.
        // The prayer screen refreshes its clock once a minute; every tile asking during that minute can share this full history snapshot.
        // A committed write or settings reload bumps the revision, so the same minute is recomputed immediately when its facts change.
        let bucket = Int(now.timeIntervalSince1970 / 60)
        if prayerSnapshotCache.revision != prayerRevision { prayerSnapshotCache = (prayerRevision, [:]) }
        if let cached = prayerSnapshotCache.rows[bucket] { return cached }
        let snapshot = try PrayerRepository(context: ModelContext(container)).snapshot(now: now)
        if prayerSnapshotCache.rows.count >= 8 { prayerSnapshotCache.rows.removeAll() }
        prayerSnapshotCache.rows[bucket] = snapshot
        return snapshot
    }
    @ObservationIgnored private var prayerSnapshotCache: (revision: Int, rows: [Int: PrayerSnapshot]) = (-1, [:])
    /// Day-boundary checks use PrayerRepository too. Plan timelines and the Quran room share one read per minute
    /// so checking whether the day changed never scans prayer history on the main actor.
    func madarDayOffMain(at now: Date) async throws -> GregorianDay? {
        guard !storeReadsBlocked else { throw BackupOperationError.busy }
        let revision = prayerRevision, generation = storeGeneration, container = self.container
        let key = [Int(now.timeIntervalSince1970 / 60), revision, generation]
        if madarDayCache.key == key { return madarDayCache.day }

        let worker: Task<GregorianDay?, Error>
        if let current = madarDayLoad, current.key == key {
            worker = current.task
        } else {
            madarDayLoad?.task.cancel()
            worker = Task.detached(priority: .utility) {
                try Task.checkCancellation()
                let day = try? DiaryLineRenderer.today(context: ModelContext(container), now: now)
                try Task.checkCancellation()
                return day
            }
            madarDayLoad = (key, worker)
        }

        do {
            let day = try await worker.value
            guard !storeReadsBlocked else { throw BackupOperationError.busy }
            let isCurrent = prayerRevision == revision && storeGeneration == generation && self.container === container
            if isCurrent { madarDayCache = (key, day) }
            if madarDayLoad?.key == key { madarDayLoad = nil }
            try Task.checkCancellation()
            guard isCurrent else { throw CancellationError() }
            return day
        } catch {
            if madarDayLoad?.key == key { madarDayLoad = nil }
            throw error
        }
    }
    @ObservationIgnored private var madarDayCache: (key: [Int], day: GregorianDay?) = ([], nil)
    @ObservationIgnored private var madarDayLoad: (key: [Int], task: Task<GregorianDay?, Error>)?
    func prayerNow(_ fallback: Date = .now) -> Date {
#if DEBUG
        if let diaryBoundaryUITestClockOverride { return diaryBoundaryUITestClockOverride }
#endif
        return prayerUITestClock(fallback)
    }
#if DEBUG
    func advanceDiaryBoundaryUITestClock(hours: Int) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
              environment["MADAR_UI_DIARY_DAY_BOUNDARY_HARNESS"] == "1" else { return }
        diaryBoundaryUITestClockOverride = (diaryBoundaryUITestClockOverride ?? prayerUITestClock(.now))
            .addingTimeInterval(Double(hours) * 60 * 60)
    }
#endif
    #if DEBUG
    /// OR-15/16/27 screenshots: picks one of the appearance looks in an isolated UI-test store, e.g.
    /// MADAR_UI_STYLE_SETTINGS="mal.hawlStyle=orbit,notes.fridayStyle=medallion". Only these keys are accepted.
    private func prepareStyleSettingsFixture() throws {
        let environment = ProcessInfo.processInfo.environment
        guard UUID(uuidString: environment["MADAR_UI_STORE_ID"] ?? "") != nil, let raw = environment["MADAR_UI_STYLE_SETTINGS"] else { return }
        let allowed: Set = ["mal.figureStyle", "mal.hawlStyle", "notes.fridayStyle", "notes.ramadanStyle"]
        for pair in raw.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, allowed.contains(parts[0]) else { continue }
            try store.prepare(.string(parts[1]), for: parts[0], now: prayerNow())
        }
        try container.mainContext.save()
    }
    #endif
    var settingsWriteInProgress: Bool { pendingWrites > 0 || maintenanceInProgress }
    /// What a room read must wait for (30 Nov 2026): a user's own write or a backup. Notification bookkeeping and the widget inbox drain also
    /// count as writers for the backup's sake, but they can run for a long while at launch and must not keep a room on a read error.
    var roomReadBlocked: Bool { userWritesInFlight > 0 || storeReadsBlocked }
    func string(_ key: String) -> String { if case .string(let v) = values[key] { v } else { "" } }
    func bool(_ key: String) -> Bool { if case .bool(let v) = values[key] { v } else { false } }
    func number(_ key: String) -> Double { if case .number(let v) = values[key] { v } else { 0 } }
    func setDiaryRootDraftBlocker(_ id: UUID, active: Bool) {
        if active { diaryRootDraftBlockers.insert(id) }
        else { diaryRootDraftBlockers.remove(id) }
    }
    func setMihbaraRootDraftBlocker(_ id: UUID, active: Bool) {
        if active { mihbaraRootDraftBlockers.insert(id) }
        else { mihbaraRootDraftBlockers.remove(id) }
    }
    func setMoneyRootDraftBlocker(_ id: UUID, active: Bool) {
        if active { moneyRootDraftBlockers.insert(id) }
        else { moneyRootDraftBlockers.remove(id) }
    }
    func open(_ url: URL) {
        let today = GregorianDay.containing(.now, in: activePlace.timeZone)
        let settingsKeys = Set(Self.supportedKeys).union(RoomSettingsIndex.allKeys)
        let unavailableSettings = Set(schema.settings.map(\.key)).subtracting(settingsKeys)
        let context = RouteContext(trackingStart: today.adding(days: -36500), today: today, settingsKeys: settingsKeys, unavailableSettings: unavailableSettings, availability: .init(builtRooms: [.core, .salah, .quran, .notes, .bahw, .year, .habits, .mal, .mihbara]))
        do {
            var components=URLComponents(url:url,resolvingAgainstBaseURL:false)
            if components?.host == "prayer" {components?.host="salah"} // Existing placed widgets used this legacy alias.
            let route = try RouteRegistry.parse(components?.url ?? url, context: context)
            let settingKey = url.host == "settings" ? route.path.last : nil
            if let settingKey, let place = RoomSettingsIndex.place(for: settingKey) {
                guard place.destination.room == route.room, roomEnabled(place.destination.block) else { throw CoreError.unavailableFeature }
            }
            if madarTour.step != nil { endMadarTour(returnToLobby: false) }
            if let settingKey {
                settingsRoute = route
                settingsQuery = (try? schema.definition(for: settingKey).title) ?? ""
                selectedTab = "customize"
                return
            }
            if route.room == .mal, route.path == ["add"] {
                let raw = route.parameters["amount"].flatMap(Int.init).map { AppMoneyService(app: self).moneyInput($0) } ?? ""
                presentMoneyExpenseSeed(.init(amount: raw, merchant: String((route.parameters["merchant"] ?? "").prefix(80)), method: route.parameters["method"], homeCurrency: true)); return
            }
            if route.room == .mal, route.path.isEmpty || route.path == ["now"] { moneyRootRequestID = UUID(); selectedTab = "money"; return }
            if route.room == .mal { moneyRoute = route; selectedTab = "money"; return }
            if route.room == .salah {
                selectedTab = "habits"
                return
            }
            if route.room == .bahw, route.path.isEmpty {
                yearOpen = false; selectedTab = "foundation"
                if habitsOpen { bahwRootRequestID = UUID() }
                else { habitsOpen = false }
                return
            }
            if route.room == .bahw, route.path.count == 2, route.path[0] == "trip",
               let tripID = UUID(uuidString: route.path[1]) {
                guard roomEnabled(.upcoming) else {
                    bahwTripRouteID = nil
                    throw CoreError.unavailableFeature
                }
                bahwRootRequestID = nil; habitsOpen = false; yearOpen = false
                bahwTripRouteID = tripID; selectedTab = "foundation"; return
            }
            if route.room == .bahw, route.path == ["widget-maker"] { widgetMakerRoute = route; widgetMakerRouteID = UUID(); selectedTab = "customize"; return }
            if route.room == .quran {
                quranRoute = route; selectedTab = "quran"; return
            }
            if route.room == .notes {
                if route.path.isEmpty {
                    diaryRootRequestID = UUID()
                    if selectedTab != "notes" { selectedTab = "notes" }
                } else {
                    diaryRoute = route
                    selectedTab = "notes"
                }
                return
            }
            if route.room == .habits { bahwRootRequestID = nil; bahwYearReturnAfterHabitRoute = yearOpen; habitRouteID=route.path.last.flatMap(UUID.init(uuidString:)) ?? route.parameters["habit"].flatMap(UUID.init(uuidString:)); yearOpen = false; selectedTab = "foundation"; habitsOpen = true; return }
            if route.room == .year {
                yearDayID = route.path.count == 3 ? route.path.last.flatMap(UUID.init(uuidString:)) : nil
                bahwRootRequestID = nil; habitsOpen = false; selectedTab = "foundation"; yearOpen = true; return
            }
            if route.room == .mihbara { mihbaraRoute = route; selectedTab = "mihbara"; return }
            // A valid link whose inner screen has no direct route yet opens its room, never «هذا الرابط غير متاح».
            let roomTabs: [Room: String] = [.salah: "habits", .habits: "habits", .quran: "quran", .notes: "notes", .mal: "money", .mihbara: "mihbara", .bahw: "foundation", .year: "foundation"]
            if url.host == "search" {
                searchRoute = route
                selectedTab = route.parameters["room"].flatMap(Room.init(rawValue:)).flatMap { roomTabs[$0] } ?? "notes"
                return
            }
            if let tab = roomTabs[route.room] { selectedTab = tab; return }
            throw CoreError.unavailableFeature
        } catch { errorMessage = "هذا الرابط غير متاح في إصدار مدار الحالي." }
    }
    /// Keep later Capture/deep-link requests until the current local-only expense draft is dismissed.
    func presentMoneyExpenseSeed(_ seed: MoneyExpenseSeed) {
        if moneyExpenseSeed?.id == seed.id || queuedMoneyExpenseSeeds.contains(where: { $0.id == seed.id }) { return }
        if moneyExpenseSeed == nil && queuedMoneyExpenseSeeds.isEmpty {
            moneyExpenseSeed = seed
        } else {
            queuedMoneyExpenseSeeds.append(seed)
            if moneyExpenseSeed == nil { presentNextMoneyExpenseSeed() }
        }
    }
    /// Called only after SwiftUI has finished dismissing the current expense cover.
    func presentNextMoneyExpenseSeed() {
        guard moneyExpenseSeed == nil, !queuedMoneyExpenseSeeds.isEmpty else { return }
        moneyExpenseSeed = queuedMoneyExpenseSeeds.removeFirst()
    }
    func set(_ value: JSONValue, key: String, completion: (() -> Void)? = nil) {
        execute(name: "settings.set", values: [key: value], message: "حُفظ التعديل", completion: completion)
    }
    private func setWithResult(_ value: JSONValue, key: String, completion: @escaping (Bool) -> Void) {
        execute(name: "settings.set", values: [key: value], message: "حُفظ التعديل", resultCompletion: completion)
    }
    /// Travel stays after the prayer room left (owner plan, 17 Nov 2026: «يبقى… الموقع والسفر»). The trip feeds
    /// travel prayer times (habit windows, the post-Fajr wird), home-only habits, the diary's travel lines and the money trip.
    private(set) var tripWriteInProgress = false
    /// The method and the trip are two commands. When the trip is not written, the method goes back to its previous value,
    /// so a failed start never leaves the prayer method changed without a trip.
    func startTrip(city: String, country: String, place: ActivePlace, homeKm: Double?, method: PrayerCalculationMethod, completion: ((Bool) -> Void)? = nil) {
        let previous = values["salah.tripMethod"]
        setWithResult(.string(method.rawValue), key: "salah.tripMethod") { [self] saved in
            guard saved else { completion?(false); return }
            sendTripCommand(name: "prayer.startTrip", payload: tripPayload(city: city, country: country, place: place, homeKm: homeKm)) { [self] started in
                guard !started else { completion?(true); return }
                guard let previous else {
                    errorMessage = "لم تبدأ الرحلة، وطريقة الحساب تغيّرت إلى «\(TravelRule.methodName(method))». أعد المحاولة أو غيّرها من الإعدادات."
                    completion?(false)
                    return
                }
                setWithResult(previous, key: "salah.tripMethod") { [self] restored in
                    if !restored {
                        errorMessage = "لم تبدأ الرحلة، وطريقة الحساب تغيّرت إلى «\(TravelRule.methodName(method))». أعد المحاولة."
                    }
                    completion?(false)
                }
            }
        }
    }
    /// OR-09: the trip moves on to another city; the open leg closes and the next joins the same journey.
    func continueTrip(city: String, country: String, place: ActivePlace, homeKm: Double?, completion: ((Bool) -> Void)? = nil) {
        sendTripCommand(name: "prayer.continueTrip", payload: tripPayload(city: city, country: country, place: place, homeKm: homeKm), completion: completion)
    }
    func endTrip(_ id: UUID, completion: ((Bool) -> Void)? = nil) {
        sendTripCommand(name: "prayer.endTrip", payload: ["tripID": .string(id.uuidString)], completion: completion)
    }
    private func tripPayload(city: String, country: String, place: ActivePlace, homeKm: Double?) -> [String: MadarCore.JSONValue] {
        var payload: [String: MadarCore.JSONValue] = ["city": .string(city), "country": .string(country), "lat": .number(place.latitude), "lon": .number(place.longitude), "tzID": .string(place.timeZoneID)]
        if let homeKm { payload["homeKm"] = .number(homeKm) }
        return payload
    }
    private func sendTripCommand(name: String, payload: [String: MadarCore.JSONValue], completion: ((Bool) -> Void)?) {
        guard !tripWriteInProgress, beginWrite() else { completion?(false); return }
        tripWriteInProgress = true
        let now = prayerNow()
        Task {
            var succeeded = false
            defer { endWrite(); tripWriteInProgress = false; completion?(succeeded) }
            do {
                succeeded = try await withSerializedPrayerNotificationMutation {
                    let result = try await bus.execute(CommandEnvelope(name: name, payload: .object(payload), source: .app, issuedAt: now), now: now)
                    guard result.status == .applied || result.status == .duplicate else {
                        errorMessage = result.reason == "noActiveTrip" ? "لا توجد رحلة جارية." : "لم تُحفظ الرحلة. حاول مرة أخرى."
                        return false
                    }
                    try reload()
                    try publishSnapshot()
                    WidgetCenter.shared.reloadAllTimelines()
                    return true
                }
            } catch {
                errorMessage = "لم تُحفظ الرحلة. \(madarUserMessage(error))"
            }
        }
    }
    func setMany(_ values: [String: JSONValue], completion: (() -> Void)? = nil) {
        execute(name: "settings.set", values: values, message: "حُفظ التعديل", completion: completion)
    }
    func reset(_ keys: [String], completion: (() -> Void)? = nil) {
        let defaults = Dictionary(uniqueKeysWithValues: schema.settings.filter { keys.contains($0.key) }.map { ($0.key, $0.defaultValue) })
        execute(name: "settings.set", values: defaults, message: "عادت الإعدادات المتفق عليها", completion: completion)
    }
    func applyPreset(_ settings: [String: JSONValue], completion: (() -> Void)? = nil) {
        execute(name: "settings.applyPreset", values: settings, message: "طُبّق النمط", completion: completion)
    }
    func savePreset(name: String, completion: (() -> Void)? = nil) {
        guard beginWrite() else { return }
        let settings = values.filter { pair in schema.settings.contains { $0.key == pair.key && $0.preset && $0.type != "layout" } }
        var layouts: [String: JSONValue] = [:]
        for definition in schema.settings where definition.type == "layout" {
            layouts[definition.owner] = values[definition.key]
        }
        Task {
            defer { endWrite() }
            do {
                let encoder = JSONEncoder()
                let typed = try settings.mapValues { try JSONDecoder().decode(MadarCore.JSONValue.self, from: encoder.encode($0)) }
                let convertedLayouts = try layouts.mapValues { try JSONDecoder().decode(MadarCore.JSONValue.self, from: encoder.encode($0)) }
                let command = CommandEnvelope(name: "preset.save", payload: .object(["name": .string(name), "settings": .object(typed), "layouts": .object(convertedLayouts)]))
                let result = try await bus.execute(command)
                guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue("preset") }
                try reload(); completion?()
            } catch { errorMessage = "لم يُحفظ النمط. \(madarUserMessage(error))" }
        }
    }
    func completeOnboarding(displayName: String = "") {
        guard beginWrite() else { return }
        Task {
            defer { endWrite() }
            do {
                let result = try await bus.execute(CommandEnvelope(name: "core.completeOnboarding", payload: .object([:])))
                guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue("onboarding") }
                // Only a person who has just finished the first run gets the one-room start; an update never hides rooms (see applyProgressiveRoomsOnce).
                UserDefaults.standard.set(true, forKey: "Madar.progressiveRooms.pending")
                madarTour.prepareFirstRun(name: displayName)
                onboardingComplete = true
            } catch { errorMessage = "لم تُحفظ البداية. \(madarUserMessage(error))" }
        }
    }
    func undo() {
        guard let token = undoToken else { return }
        guard beginWrite() else { return }
        Task {
            defer { endWrite() }
            do {
                try await withSerializedPrayerNotificationMutation {
                    let result = try await bus.execute(CommandEnvelope(name: "system.undo", payload: .object(["undoToken": .string(token.id.uuidString)])))
                    guard result.status == .applied else { throw DataError.undoExpired }
                    try reload(); undoToken = nil; setUndoToast(false); expiryTask?.cancel(); try publishSnapshot()
                    await reconcileSpotlightIndex()
                    WidgetCenter.shared.reloadAllTimelines()
                }
            } catch { errorMessage = "لم يكتمل التراجع. \(madarUserMessage(error))" }
        }
    }
    private func execute(name: String, values: [String: JSONValue], message: String, completion: (() -> Void)? = nil,
                         resultCompletion: ((Bool) -> Void)? = nil) {
        guard beginWrite() else { resultCompletion?(false); return }
        Task {
            defer { endWrite() }
            do {
#if DEBUG
                try await holdWriteForUITest("MADAR_UI_TRIP_METHOD_WRITE_HOLD_MS", when: values["salah.tripMethod"] != nil)
                try await holdWriteForUITest("MADAR_UI_MONEY_WRITE_HOLD_MS", when: name == "settings.set")
#endif
                try await withSerializedPrayerNotificationMutation {
                    let encoder = JSONEncoder()
                    let typed = try values.mapValues { try JSONDecoder().decode(MadarCore.JSONValue.self, from: encoder.encode($0)) }
                    let command = CommandEnvelope(name: name, payload: .object(["settings": .object(typed)]))
                    let result = try await bus.execute(command)
                    guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue(result.reason ?? "command") }
                    try reload()
                    if let id = result.undoToken {
                        let context = ModelContext(container)
                        if let receipt = try context.fetch(FetchDescriptor<MadarData.CommandReceipt>()).first(where: { $0.commandID == id }), let deadline = receipt.undoExpiresAt {
                            showUndo(AppUndoToken(id: id, expiresAt: deadline), message: message)
                        }
                    }
                    try publishSnapshot()
                    WidgetCenter.shared.reloadAllTimelines()
                }
                if values["core.spotlightIndex"] != nil { await reconcileSpotlightIndex(reportFailure: true) }
                completion?()
                resultCompletion?(true)
            } catch {
                errorMessage = "لم يُحفظ التعديل. \(madarUserMessage(error))"
                resultCompletion?(false)
            }
        }
    }
    private func beginWrite() -> Bool {
        guard !maintenanceInProgress else {
            errorMessage = Self.maintenanceBusyMessage; return false
        }
        pendingWrites += 1; userWritesInFlight += 1; return true
    }
    private func endWrite() { pendingWrites -= 1; userWritesInFlight -= 1 }
    var userWriteInProgress: Bool { userWritesInFlight > 0 }
#if DEBUG
    /// Seeds a malformed device notification cache only in the named synthetic UI store.
    /// This exercises launch recovery without touching an owner's app-group data.
    func seedMalformedNotificationBudgetForUITestIfRequested() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MADAR_UI_NOTIFICATION_BUDGET_RECOVERY"] == "1",
              let storeID = environment["MADAR_UI_STORE_ID"],
              pendingInbox.directory.deletingLastPathComponent().lastPathComponent == storeID,
              pendingInbox.directory.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "UITestStores" else { return }
        let directory = notificationBudget.directory
        let file = directory.appending(path: "budget.json")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{malformed notification budget".utf8).write(to: file, options: .atomic)
    }

    /// Forces the exact post-maintenance refresh that used to surface a recurring JSON error.
    func resumeNotificationBudgetRecoveryUITestIfRequested() async {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MADAR_UI_NOTIFICATION_BUDGET_RECOVERY"] == "1",
              let storeID = environment["MADAR_UI_STORE_ID"],
              pendingInbox.directory.deletingLastPathComponent().lastPathComponent == storeID,
              pendingInbox.directory.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "UITestStores" else { return }
        await prayerNotifications?.resumeAfterStoreMaintenance()
    }

    /// UI tests only: the one write hold. A synthetic UI store and `key` set to 1–5000 ms keep the write open so a test can
    /// act while it saves (AU-97 folded the per-room copies of this into one helper; the keys stay per room).
    func holdWriteForUITest(_ key: String, when applies: Bool = true) async throws {
        let environment = ProcessInfo.processInfo.environment
        guard applies, environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
              let milliseconds = Int(environment[key] ?? ""), (1...5000).contains(milliseconds) else { return }
        try await Task.sleep(for: .milliseconds(milliseconds))
    }
#endif
    private static let maintenanceBusyMessage = "مدار يحدّث مخزن البيانات. حاول بعد اكتمال العملية."
    func clearRecoveredMaintenanceError() {
        if errorMessage == Self.maintenanceBusyMessage { errorMessage = nil }
    }
    func quiesceWriters() async throws {
        guard !maintenanceInProgress else { throw BackupOperationError.busy }
        maintenanceInProgress = true
        notificationStoreAccessSuspended = true
        if pendingWrites > 0 { await withCheckedContinuation { quiesceWaiters.append($0) } }
    }
    private func resumeQuiesceWaiters() {
        guard !quiesceWaiters.isEmpty else { return }
        let waiting = quiesceWaiters; quiesceWaiters.removeAll()
        waiting.forEach { $0.resume() }
    }
    func resumeWriters() {
        maintenanceInProgress = false
        let waiting = maintenanceWaiters; maintenanceWaiters.removeAll()
        waiting.forEach { $0.resume() }
        MihbaraReadingSaveCoordinator.storeMaintenanceEnded(for: self)
        // Rooms that read while a backup held the store (the weekly one runs at launch) read again now, instead of keeping
        // «انتظر انتهاء العملية الحالية» on screen until the next write.
        refreshAfterCommit()
        Task {
            do {
                guard try await drainInbox() else { return }
            } catch { errorMessage = "لم يكتمل تحديث البيانات. \(madarUserMessage(error))"; return }
            await MadarIntentHandoff.shared.flush()
        }
    }
    func beginNotificationStoreAccess() -> Bool {
        guard notificationStoreAccessAvailable else { return false }
        pendingWrites += 1
        return true
    }
    func endNotificationStoreAccess() {
        pendingWrites = max(0, pendingWrites - 1)
    }
    var notificationStoreAccessAvailable: Bool {
        !maintenanceInProgress && !notificationStoreAccessSuspended
    }
    /// Count the drain as an app writer so export/restore can quiesce it cooperatively.
    @discardableResult
    /// T11: «تمّت» from a habit reminder is written through the same inbox queue the widgets use. The command id comes from the
    /// notification and the action, so a repeated delivery is the same command and records once.
    func completeHabitFromNotification(habitID: UUID, dayKey: String, requestID: String, delta: Int = 1, action: String = "done") async throws {
        let day = try GregorianDay(dayKey)
        _ = try HabitInboxCommandWriter.complete(inbox: pendingInbox, habitID: habitID, delta: max(1, delta), periodKey: dayKey, source: .notification,
                                                 issuedAt: Date(), day: day, commandID: StableIdentity.uuid(for: "notification." + requestID + ".habit." + action))
        _ = try await drainInbox()
    }
    func drainInbox() async throws -> Bool {
        guard !maintenanceInProgress else { return false }
        if inboxDrainer.isDraining {
            inboxDrainRequestedAgain = true
            return false
        }
        pendingWrites += 1; defer { pendingWrites -= 1 }
        let drained: Bool
        do {
            drained = try await withSerializedPrayerNotificationMutation(shouldRefresh: { $0 }) {
                // An in-process delivery can arrive after the current batch was claimed.
                repeat {
                    inboxDrainRequestedAgain = false
                    let completed = try await inboxDrainer.drain()
                    if inboxDrainer.needsWidgetHabitRefresh { widgetHabitRefreshPending = true }
                    if inboxDrainer.needsReviewRefresh { inboxReviewRevision &+= 1 }
                    guard completed else { return false }
                } while inboxDrainRequestedAgain
                // An unreadable command pins every receipt but must leave media expiry running.
                let pinned = try? pendingInbox.unacknowledgedCommandIDs()
                try commandAdapter.purgeExpiredReceipts(pinnedIDs: pinned)
                return true
            }
        } catch {
            // A terminal move can finish and then report a directory-sync error. Reconcile from
            // durable state so cleared snapshot claims cannot strand their actions across retries.
            widgetHabitRefreshPending = true
            inboxReviewRevision &+= 1
            do { try reload(); try publishSnapshot(); widgetHabitRefreshPending = false } catch { }
            WidgetCenter.shared.reloadTimelines(ofKind: "MadarMaker")
            throw error
        }
        if drained, widgetHabitRefreshPending {
            // The drainer's refresh runs before acknowledgement. Publish after terminal moves,
            // including partial drains and quarantines, so a stale claim cannot remain hidden.
            do { try reload(); try publishSnapshot(); widgetHabitRefreshPending = false }
            catch { errorMessage = "تعذّر تحديث الودجة الآن. أعد فتح مدار." }
            WidgetCenter.shared.reloadTimelines(ofKind: "MadarMaker")
        }
        if drained && notificationStoreAccessSuspended && !maintenanceInProgress {
            notificationStoreAccessSuspended = false
            await prayerNotifications?.resumeAfterStoreMaintenance()
        }
        return drained
    }
    func inboxGeneration() throws -> InboxGeneration {
        let previous = try pendingInbox.currentGeneration()
        guard let managedStore else {
            return previous ?? .init(generationID: UUID(), acceptsUnstampedDeliveries: true)
        }
        try managedStore.refreshIfNeeded()
        // The active pointer retains restore provenance; unstamped legacy files must stay
        // unresolved after replacement, including a crash before snapshot publication.
        struct PointerProvenance: Decodable {
            let previousGenerationID: UUID?
            let previousGenerationIsSchemaMigration: Bool?
        }
        let pointer = try JSONDecoder().decode(PointerProvenance.self, from: Data(contentsOf: managedStore.root.appending(path: "ActiveGeneration.json")))
        let changed = previous.map { $0.generationID != managedStore.binding.generationID } ?? false
        let permitsLegacy = pointer.previousGenerationID == nil && !changed && previous?.acceptsUnstampedDeliveries != false
        return .init(generationID: managedStore.binding.generationID, acceptsUnstampedDeliveries: permitsLegacy,
                     previousSchemaGenerationID: pointer.previousGenerationIsSchemaMigration == true ? pointer.previousGenerationID : nil)
    }
    func executeQuranCommand(_ name: String, payload: [String: MadarCore.JSONValue]) async throws -> CommandOutcome {
        await waitOutBackupCopy()
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite() }
#if DEBUG
        if name == "quran.setTodayLevel", !quranLevelWriteHoldUsed {
            quranLevelWriteHoldUsed = true
            try await holdWriteForUITest("MADAR_UI_QURAN_LEVEL_WRITE_HOLD_MS")
        }
        if failFirstQuranLevelWrite && name == "quran.setTodayLevel" {
            failFirstQuranLevelWrite = false
            throw DataError.invalidValue("تعذّر حفظ مستوى الورد في اختبار الواجهة.")
        }
#endif
        let result = try await withSerializedPrayerNotificationMutation {
            let result = try await bus.execute(CommandEnvelope(name: name, payload: .object(payload)))
            guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue(result.reason ?? "Quran command") }
            refreshAfterCommit(domains: .quran)
            return result
        }
        if let id = result.undoToken, let receipt = try ModelContext(container).fetch(FetchDescriptor<MadarData.CommandReceipt>()).first(where: { $0.commandID == id }), let deadline = receipt.undoExpiresAt {
            let message = name == "quran.deleteSession" ? "حُذفت جلسة القرآن" : name == "quran.commitSession" ? "سُجّلت الجلسة" : "حُفظ التغيير"
            showUndo(AppUndoToken(id: id, expiresAt: deadline), message: message)
        }
        return result
    }

    #if DEBUG
    /// UI fixtures only: runs a command as its real producer (for example the Shortcut) would.
    @discardableResult
    func executeFixtureCommand(_ envelope: CommandEnvelope) async -> Bool {
        // A fixture runs while the app's own writers start (defaults, rates, widgets), so a busy store is retried for a few seconds
        // instead of silently dropping the seeded message (the inbox UI tests then saw 1 of 6 rows).
        var outcome: CommandOutcome?
        for attempt in 0..<40 {
            do { outcome = try await bus.execute(envelope, now: prayerNow()); break }
            catch { if attempt == 39 { return false }; try? await Task.sleep(for: .milliseconds(250)) }
        }
        guard let outcome else { return false }
        return outcome.status == .applied || outcome.status == .duplicate
    }
    #endif
    /// The six default categories, only while the store has no category at all (the handler checks again inside its
    /// transaction). One shared attempt: the money home and the expense screen can both ask at once, and a busy writer
    /// is retried briefly so the first expense screen does not open with no categories.
    func seedMoneyDefaults() async {
        if let moneySeed { return await moneySeed.value }
        guard ((try? ModelContext(container).fetchCount(FetchDescriptor<MadarData.Category>())) ?? 1) == 0 else { return }
        let task = Task { @MainActor in
            for attempt in 0..<5 {
                do { try await executeMoneyCommand("money.seedCategories"); return }
                // The seed is the app's own work: a backup holding the store is not the owner's failure to announce (30 Nov 2026).
                catch BackupOperationError.busy { clearRecoveredMaintenanceError(); if attempt == 4 { return }; try? await Task.sleep(for: .milliseconds(200)) }
                catch { return }
            }
        }
        moneySeed = task; await task.value; moneySeed = nil
    }
    private var moneySeed: Task<Void, Never>?
    /// D8: messages stored by an older bank reader are re-read once (the handler adds only printed extras). Cheap when none are left.
    /// Owner, 10 Dec 2026: «احذف موضوع النيه تماما». One pass per store deletes every stored diary intention; the command
    /// itself checks the device marker, and this skips the command once the marker exists.
    func wipeDiaryIntentionsOnce() async {
        guard protectedDataAuthorized, !maintenanceInProgress else { return }
        let done = ((try? ModelContext(container).fetch(FetchDescriptor<DeviceSetting>())) ?? []).contains { $0.key == DiaryIntentionWipe.markerKey && $0.deletedAt == nil }
        guard !done else { return }
        // Nothing stored: no command (a no-op command would still reload every room once at launch).
        let rows = (try? ModelContext(container).fetch(FetchDescriptor<Niyya>())) ?? []
        guard rows.contains(where: { $0.deletedAt == nil || !$0.text.isEmpty || $0.result != nil || $0.weeklyReview != nil || $0.monthlyReview != nil }) else { return }
        try? await executeDiaryCommand("diary.wipeIntentions", payload: [:])
    }
    func rereadStoredBankMessages() async {
        guard protectedDataAuthorized, !maintenanceInProgress else { return }
        let current = BankMessageParser.version
        // Batches of `MoneyCommandPayload.rereadBatchSize`; the screen moves between them (owner, 18 Dec 2026: Money hung on open).
        while !Task.isCancelled, protectedDataAuthorized, !maintenanceInProgress,
              ((try? ModelContext(container).fetchCount(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.parseVersion < current && $0.mergedInto == nil && $0.deletedAt == nil }))) ?? 0) > 0 {
            do { try await executeMoneyCommand("money.rereadStoredMessages") } catch { return }
            // A short breath between batches so scrolling and taps are served while the re-read goes on.
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// The old-Madar move (item 24) and its DEBUG trial: one command through the bus without the per-command reload and
    /// reminder re-plan; the caller holds the write and reloads once at the end. Returns the bus status.
    func executeImportCommand(_ name: String, payload: [String: MadarCore.JSONValue], id: UUID) async throws -> String {
        let now = prayerNow()
        let result = try await bus.execute(.init(commandID: id, name: name, payload: .object(payload), issuedAt: now), now: now)
        return result.status == .applied ? "applied" : result.status == .duplicate ? "duplicate" : "rejected:" + (result.reason ?? "")
    }
    /// Quiesces every other writer for a whole old-Madar move or its undo, then reloads, republishes and refreshes widgets once.
    func performLegacyMove<T>(_ body: (Date) async throws -> T) async throws -> T {
        guard protectedDataAuthorized else { throw DataError.authenticationFailed }
        // Every other writer (UI, inbox, backup) waits, so the before/after snapshots hold only the move's own rows.
        try await quiesceWriters()
        defer { resumeWriters() }
        let now = prayerNow()
        let result: T
        do { result = try await body(now) } catch { try? reload(); try? publishSnapshot(); throw error }
        try reload(); try publishSnapshot(); WidgetCenter.shared.reloadAllTimelines()
        requestPrayerNotificationRefresh()
        return result
    }

    func executeMoneyCommand(_ name: String, payload: [String: MadarCore.JSONValue] = [:], id: UUID = UUID()) async throws {
        guard protectedDataAuthorized else { throw DataError.authenticationFailed }
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite(); moneyPayloadEpoch &+= 1 }
#if DEBUG
        try await holdWriteForUITest("MADAR_UI_MONEY_WRITE_HOLD_MS", when: ["money.saveAccount", "money.saveCard", "money.saveZakat", "money.saveObligation", "money.setReserveGoal", "money.setCardCashback", "money.distributeBigExpense", "money.configureTrip", "money.fundTrip", "money.repriceTrip", "money.confirmSalary", "money.reconcile", "money.prepareGoal", "money.setEnvelopeSaving", "money.adoptRepayment", "money.repayEnvelopeNow"].contains(name))
#endif
        let now = prayerNow()
        let result = try await bus.execute(.init(commandID: id, name: name, payload: .object(payload), issuedAt: now), now: now)
        guard result.status == .applied || result.status == .duplicate else {
            // Review 02 ٦: the two refusals that protect a disputed figure say what to do, in Arabic.
            switch result.reason {
            case "amountDisputed": throw DataError.invalidValue("المبلغ المحفوظ يختلف عن نص الرسالة؛ راجع المبلغ أولًا. لم يُعتمد شيء.")
            case "amountUnchecked": throw DataError.invalidValue("تعذّر فحص المبلغ من رسالة البنك؛ لم يُعتمد شيء.")
            default: throw DataError.invalidValue(result.reason ?? "money command")
            }
        }
        if result.status == .applied {
            // The command is committed: a failed refresh must not read as a failed save, or a retry with a new ID records it twice.
            do { try reload(domains: .money); try publishSnapshot() } catch { errorMessage = "حُفظ التغيير، لكن تعذّر تحديث العرض. أغلق الصفحة وافتحها مرة أخرى." }
            // A confirmed spend can cross a category's 80% line (M5-V10); re-plan room reminders through the one arbiter.
            requestPrayerNotificationRefresh()
        }
        if let token = result.undoToken, name != "money.linkRefund" { showUndo(.init(id: token, expiresAt: now.addingTimeInterval(600)), message: name == "money.confirmSalary" ? "فُتحت الدورة" : name == "money.logExpense" ? "سُجّل المصروف" : name == "money.deleteTransaction" ? "حُذفت الحركة" : name == "money.removeAccount" ? "حُذف الحساب" : name == "money.setCurrencyRate" ? "حُفظ السعر" : name == "money.editTransaction" ? "عُدّلت الحركة" : name == "money.logIncome" ? "سُجّل الدخل" : name == "money.saveCategory" ? "حُفظت الفئة" : name == "money.removeCategory" ? "حُذفت الفئة" : name == "money.resolveManualDuplicate" ? "حُسم سؤال المطابقة" : "حُفظ التغيير") }
    }

    /// The command is already committed when this runs: a failed refresh is reported as a refresh problem, never as a failed save,
    /// so the person does not repeat a write that was kept (a repeat could record it twice).
    /// Owner 28 Nov 2026 («السرعة والثبات»): a page turn saved its position and then reloaded the settings and bumped the prayer,
    /// books and habits revisions, so screens across the app read again on every page. The position now saves quietly (the
    /// widget files still follow, debounced) and the rooms that show reading progress refresh once when the reader closes.
    @ObservationIgnored private var readingPositionPending = false
    func settleReadingPosition() {
        guard readingPositionPending else { return }
        readingPositionPending = false
        refreshAfterCommit(domains: .books)
    }
    func refreshAfterCommit(domains: DataDomains = .all) {
        do { try reload(domains: domains); try publishSnapshot() }
        catch { errorMessage = "حُفظ التغيير، لكن تعذّر تحديث العرض. أغلق الصفحة وافتحها مرة أخرى." }
    }

    func executeBookCommand(_ name: String, payload: [String: MadarCore.JSONValue], id: UUID = UUID(), undoMessage: String = "حُفظ في المحبرة") async throws {
        guard protectedDataAuthorized else { throw DataError.authenticationFailed }
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite() }
        #if DEBUG
        // One failed command in an explicitly named synthetic UI store; never applies to an owner store.
        if failFirstNotebookSave && name == "notebook.savePrivate" {
            failFirstNotebookSave = false
            throw DataError.invalidValue("notebook UI fixture write failure")
        }
        if failFirstGoodreadsImport && name == "book.importGoodreads" {
            failFirstGoodreadsImport = false
            throw DataError.invalidValue("تعذّرت إضافة كتب Goodreads إلى المحبرة. حاول مرة أخرى.")
        }
        if failFirstMihbaraInkSave && name == "ink.savePage" {
            failFirstMihbaraInkSave = false
            throw DataError.invalidValue("mihbara UI ink write failure")
        }
        if failFirstMihbaraSessionSave && name == "reading.saveSession" {
            failFirstMihbaraSessionSave = false
            throw DataError.invalidValue("mihbara UI reading-session write failure")
        }
        if name == "book.setLocator" {
            if remainingMihbaraLocatorFailures > 0 {
                remainingMihbaraLocatorFailures -= 1
                throw DataError.invalidValue("mihbara UI locator write failure")
            }
        }
        #endif
        let now = prayerNow()
        let result = try await bus.execute(.init(commandID: id, name: name, payload: .object(payload), issuedAt: now), now: now)
        guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue(result.reason ?? "تعذّر حفظ الكتاب") }
        // A reading position is saved on every page turn: it is neither a change to undo nor one to feel. Answering it replaced
        // the last real undo (a removed highlight) with the page, tapped once per page and reloaded the highlights (Opus review, 28 Nov 2026).
        if name == "book.setLocator" { readingPositionPending = true; try? publishSnapshot(); return }
        refreshAfterCommit(domains: .books)
        if ["book.importPDF", "book.importEPUB", "book.importGoodreads", "book.savePaper", "book.updatePaper", "book.delete", "book.restore"].contains(name) {
            await reconcileSpotlightIndex()
        }
        if let token = result.undoToken { showUndo(.init(id: token, expiresAt: now.addingTimeInterval(600)), message: undoMessage) }
        else if BookCommand.parse(name, payload)?.isUndoable == false { clearUndo() }
    }

    func armMihbaraLocatorFailureOnReaderCloseForUITest() {
        #if DEBUG
        guard failMihbaraLocatorOnReaderClose else { return }
        failMihbaraLocatorOnReaderClose = false
        remainingMihbaraLocatorFailures = max(remainingMihbaraLocatorFailures, 1)
        #endif
    }

    var diaryStagingDirectory: URL { commandAdapter.diaryStagingDirectory }
    var bookStagingDirectory: URL { commandAdapter.bookStagingDirectory }
    func executeDiaryCommand(_ name: String, payload: [String: MadarCore.JSONValue], id: UUID = UUID(), updatesPresentation: Bool = true,
                             expectedContainer: ModelContainer? = nil) async throws {
        guard expectedContainer == nil || container === expectedContainer else { throw CancellationError() }
        guard !name.hasPrefix("diary.") || (protectedDataAuthorized) else { throw DataError.invalidValue("المذكرات غير جاهزة بعد") }
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite() }
#if DEBUG
        try await holdWriteForUITest("MADAR_UI_HABIT_WRITE_HOLD_MS", when: name == "habit.complete")
        try await holdWriteForUITest("MADAR_UI_DIARY_COMMAND_HOLD_MS", when: ["diary.sealLetter", "widget.delete"].contains(name))
#endif
        let now = prayerNow()
        func run() async throws -> CommandOutcome {
            guard expectedContainer == nil || self.container === expectedContainer else { throw CancellationError() }
            let result = try await bus.execute(CommandEnvelope(commandID: id, name: name, payload: .object(payload), issuedAt: now), now: now)
            guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue(result.reason ?? "diary command") }
            if updatesPresentation { refreshAfterCommit(domains: name.hasPrefix("habit.") ? .habits : .all) }
            return result
        }
        // F02/V12: a habit change or a letter reschedules its reminder. The diary intention is gone (owner, 10 Dec 2026): its wipe re-plans once.
        let reschedules = name.hasPrefix("habit.") || ["diary.wipeIntentions", "diary.sealLetter", "diary.openLetter", "diary.rescheduleLetter", "diary.refreshLetters"].contains(name)
        // A line written (or removed) today re-plans the evening «كيف كان يومك؟» right away instead of at the next return to the app,
        // through the debounced refresh so the save itself never waits for the plan (notifications audit, 23 Nov).
        let replansLine = ["diary.appendLine", "diary.commitDraft", "diary.editEntry", "diary.appendMedia", "diary.deleteEntry"].contains(name)
        let result: CommandOutcome
        if name == "habit.complete" {
            // FB-32 (owner: «تعليق… لما اضغط على العادة»): the tap returns as soon as the record is saved; the
            // reminder reschedule still runs inside the same serialized lock (RP3 holds), but the ring does not wait for it.
            result = try await withCheckedThrowingContinuation { continuation in
                Task { @MainActor in
                    _ = try? await self.withSerializedPrayerNotificationMutation {
                        do { let value = try await run(); continuation.resume(returning: value); return value }
                        catch { continuation.resume(throwing: error); throw error }
                    }
                }
            }
        } else {
            result = reschedules ? try await withSerializedPrayerNotificationMutation { try await run() } : try await run()
        }
        if replansLine { requestPrayerNotificationRefresh() }
        if let id = result.undoToken {
            let token = AppUndoToken(id: id, expiresAt: now.addingTimeInterval(600))
            showUndo(token, message: name == "habit.archive" ? "حُذفت العادة" : name == "habit.deleteArchived" ? "حُذفت العادة نهائيًا" : name == "habit.pause" ? "جُمّدت العادة" : name == "habit.resume" ? "عادت العادة" : name == "habit.complete" ? "سُجّلت" : name.hasPrefix("habit.") ? "حُفظت العادة" : name == "widget.save" ? "حُفظت الودجة" : name == "widget.delete" ? "حُذفت الودجة" : name == "bahw.saveUpcomingDay" ? "حُفظ اليوم" : name == "bahw.deleteUpcomingDay" ? "حُذف اليوم" : name == "diary.deleteEntry" ? "حُذف السطر" : name == "diary.setAudioInsights" ? "حُفظ عنوان التسجيل" : "حُفظ السطر")
            if name == "diary.deleteEntry" { scheduleDiaryMediaCleanup(after: token.expiresAt) }
        }
    }
    /// Keep deleted diary attachments restorable during the ten-minute undo window, then apply the
    /// dictionary's tombstone policy only to Media with no remaining live references.
    private func scheduleDiaryMediaCleanup(after expiry: Date) {
        Task { [weak self] in
            guard let self else { return }
            let delay = max(0, expiry.timeIntervalSince(self.prayerNow()))
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            let pinned = try? self.pendingInbox.unacknowledgedCommandIDs()
            try? self.commandAdapter.purgeExpiredReceipts(pinnedIDs: pinned, now: self.prayerNow())
        }
    }
    /// M3-V09: a Day One import (or its undo) is one app-process write (RA2), gated like a diary command so
    /// backup/restore can quiesce it and a locked diary refuses it.
    func performDiaryImport<T>(_ body: (Date) async throws -> T) async throws -> T {
        guard protectedDataAuthorized else { throw DataError.invalidValue("المذكرات غير جاهزة بعد") }
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite() }
        let result = try await body(prayerNow())
        refreshAfterCommit(); WidgetCenter.shared.reloadAllTimelines()
        return result
    }
    /// P4: a long Day One import. No lease is held across it: `lease` takes the write lease for one batch at a time, with a fresh
    /// context (a restore between batches swaps the container), so other writes, the UI and a backup's quiesce stay alive between
    /// batches. A scheduled backup that comes due meanwhile is skipped and runs once when the import ends.
    func performLongDiaryImport<T>(_ body: (_ lease: @escaping @MainActor (DayOneLeaseBody) async throws -> Void) async throws -> T) async throws -> T {
        guard protectedDataAuthorized else { throw DataError.invalidValue("المذكرات غير جاهزة بعد") }
        guard !maintenanceInProgress, !diaryImportActive else { throw BackupOperationError.busy }
        diaryImportActive = true
        defer {
            diaryImportActive = false
            refreshAfterCommit(); WidgetCenter.shared.reloadAllTimelines()
            if backupDeferredByDiaryImport {
                backupDeferredByDiaryImport = false
                Task { [weak self] in try? await (self?.backupService as? AppBackupService)?.runScheduledBackup() }
            }
        }
        return try await body { [weak self] inner in
            guard let self else { throw CancellationError() }
            try await self.withDiaryImportLease(inner)
        }
    }
    /// One batch of a long import: waits out a backup or restore that holds the store (never raises the busy alert), then writes
    /// under the lease like any diary command.
    private func withDiaryImportLease(_ body: DayOneLeaseBody) async throws {
        while maintenanceInProgress { await withCheckedContinuation { maintenanceWaiters.append($0) } }
        guard protectedDataAuthorized else { throw DataError.invalidValue("المذكرات غير جاهزة بعد") }
        pendingWrites += 1; userWritesInFlight += 1
        defer { endWrite() }
        try await body(ModelContext(container), prayerNow())
    }

    func applySettingsAndWait(_ changes: [String: JSONValue]) async throws {
        guard beginWrite() else { throw BackupOperationError.busy }
        defer { endWrite() }
        try await withSerializedPrayerNotificationMutation {
            let typed = try changes.mapValues { try JSONDecoder().decode(MadarCore.JSONValue.self, from: $0.canonicalData()) }
            let result = try await bus.execute(CommandEnvelope(name: "settings.set", payload: .object(["settings": .object(typed)])))
            guard result.status == .applied || result.status == .duplicate else { throw DataError.invalidValue(result.reason ?? "settings") }
            try reload(); try publishSnapshot()
        }
        if changes["core.spotlightIndex"] != nil { await reconcileSpotlightIndex(reportFailure: true) }
    }
    func attachPrayerNotifications(_ coordinator: PrayerNotificationCoordinator) async {
        prayerNotifications = coordinator
        await refreshEligibleDiaryLettersForNotificationLifecycle()
        await coordinator.attach(to: self)
    }
    /// Diary eligibility is a forward-only, protected-state change. Reconcile it
    /// when the app opens or returns to the foreground, but only after the diary
    /// access gate is open; the notification coordinator then sees the new state.
    func refreshEligibleDiaryLettersForNotificationLifecycle() async {
        guard protectedDataAuthorized,
              notificationStoreAccessAvailable else { return }
        do { try await AppDiaryService(app: self).refreshLetters() }
        catch BackupOperationError.busy { }
        catch { errorMessage = "تعذّر تحديث موعد الرسالة. \(madarUserMessage(error))" }
    }
    /// Pull-to-refresh in the lobby (owner 7 Nov 2026): bank messages and Shortcuts waiting in the inbox come in, every tile reads again
    /// (the reload bumps the revision the lobby caches key on), and the widgets and reminders follow.
    func refreshFromPull() async {
        do { try await drainInbox() }
        catch BackupOperationError.busy { }
        catch { errorMessage = "لم يكتمل تحديث البيانات. \(madarUserMessage(error))" }
        do { try reload(); try publishSnapshot() }
        catch { errorMessage = "تعذّر تحديث الواجهة. \(madarUserMessage(error))" }
        requestPrayerNotificationRefresh()
    }
    /// Lifecycle asks (launch, return, unlock, a save) share one plan that runs once they settle; see `requestRefresh`.
    func requestPrayerNotificationRefresh() { prayerNotifications?.requestRefresh() }
    private func withSerializedPrayerNotificationMutation<T>(
        shouldRefresh: (T) -> Bool = { _ in true },
        _ operation: @MainActor () async throws -> T
    ) async rethrows -> T {
        guard let coordinator = prayerNotifications else { return try await operation() }
        return try await coordinator.withSerializedMutation {
            do {
                let result = try await operation()
                if shouldRefresh(result) { await coordinator.refreshAfterSerializedMutation() }
                return result
            } catch {
                // A store command can commit before a later reload or snapshot write fails.
                // Reconcile while still holding the lifecycle lock so that committed prayer
                // state cannot leave an old request queued.
                await coordinator.refreshAfterSerializedMutation()
                throw error
            }
        }
    }
    func requestPrayerNotificationPermission() {
        Task {
            do { try await prayerNotifications?.requestAuthorization() }
            catch { errorMessage = "تعذّر طلب إذن الإشعارات. \(madarUserMessage(error))" }
        }
    }
    func openPrayerNotificationSettings() {
        MadarPlatform.openNotificationSettings()
    }
    func updateNotificationAuthorization(_ state: String) { notificationAuthorization = state }
    var notificationsAuthorized: Bool { ["authorized", "provisional", "ephemeral"].contains(notificationAuthorization) }
    var canRequestNotificationPermission: Bool { notificationAuthorization == "notDetermined" }
    var shouldOpenNotificationSettings: Bool { notificationAuthorization == "denied" }
    var notificationPermissionTitle: String {
        switch notificationAuthorization {
        case "authorized", "provisional", "ephemeral": "إذن الإشعارات مفعّل لهذا الجهاز."
        case "denied": "إشعارات الصلاة مطفأة في إعدادات النظام."
        case "notDetermined": "اسمح بالإشعارات لتصلك أسئلة الصلاة بعد انتهاء وقتها."
        default: "تُقرأ حالة إذن الإشعارات من النظام."
        }
    }
    /// The plain protected-data seam: closes every protected read (tests use it) until `authorizeProtectedData()`.
    func redactProtectedData() {
        protectedDataAuthorized = false
        undoToken = nil; setUndoToast(false); expiryTask?.cancel()
    }
    func authorizeProtectedData() { protectedDataAuthorized = true }
    func redactQuranWidgetSnapshot() throws {
        try snapshotStore.remove("quran")
        WidgetCenter.shared.reloadTimelines(ofKind: "MadarQuran")
    }
    func bindContainer(_ replacement: ModelContainer) {
        container = replacement
        diaryCorrectionDrafts.clearAll()
        plannedQuranReminderDetails.removeAll()
        moneyReadingCache.invalidate()
        let context = ModelContext(replacement)
        store = SettingsStore(context: context, schema: schema)
        do { _ = try PrayerHistoryMaintenance.removeUnperformedPrayerHistory(in: context, now: prayerNow()); _ = try PrayerHistoryMaintenance.removeAllPrayerRecords(in: context, now: prayerNow()); _ = try? HabitJamaahConversion.convert(in: context, today: GregorianDay.containing(prayerNow(), in: ActivePlace.riyadh.timeZone), now: prayerNow()) }
        catch { errorMessage = "لم يكتمل تنظيف سجلات الصلاة القديمة. \(madarUserMessage(error))" }
        undoToken = nil; setUndoToast(false); expiryTask?.cancel()
    }
    /// Owner, 5 Nov 2026: only changes worth reversing show a «تراجع» chip. Owner, 10 Dec: a newly logged habit is explicitly
    /// reversible too; its success feedback stays with the habit ring so the person never feels it twice.
    static func undoIsWorthShowing(_ message: String) -> Bool {
        // A removal, an explicitly reversible habit log, bank-match decision, reading-position correction, or a confirmed return to defaults.
        message == "سُجّلت" || ["حُذف", "حذف", "أُزيل", "أزيل", "حُسم", "تحدّث موضع القراءة", "عادت الإعدادات المتفق عليها"].contains { message.hasPrefix($0) }
    }
    private func showUndo(_ token: AppUndoToken, message: String) {
        let earlier = undoToastVisible && Self.undoIsWorthShowing(message) ? undoMessage : nil
        undoToken = token; undoMessage = message; expiryTask?.cancel(); toastTask?.cancel()
        if let kind = Self.feel(for: message) { answer(kind) }
        withAnimation(.smooth(duration: 0.3)) { undoEarlierMessage = earlier }
        setUndoToast(Self.undoIsWorthShowing(message))
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoToastSeconds))
            guard !Task.isCancelled else { return }
            if self?.undoToken?.id == token.id { self?.setUndoToast(false) }
        }
        expiryTask = Task { [weak self] in
            let delay = max(0, token.expiresAt.timeIntervalSince(self?.prayerNow() ?? .now))
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if self?.undoToken?.id == token.id { self?.undoToken = nil; self?.setUndoToast(false) }
        }
    }
    private func clearUndo() {
        undoToken = nil; setUndoToast(false)
        expiryTask?.cancel(); expiryTask = nil
        toastTask?.cancel(); toastTask = nil
    }
    var homeCity: [String: JSONValue] { if case .object(let place) = values["core.homeCity"] { place } else { [:] } }
    var cityName: String { if case .string(let name) = homeCity["name"] { name } else { "" } }
    /// The diary has its own calendar order (`notes.calendarFirst`, Gregorian by default); every other room follows `core.firstCalendar`.
    var diaryFirstCalendar: FirstCalendar { FirstCalendar(rawValue: string("notes.calendarFirst")) ?? .gregorian }
    var activePlace: ActivePlace {
        let city = homeCity
        guard case .number(let lat) = city["lat"], case .number(let lon) = city["lon"], case .string(let zone) = city["tz"], let place = try? ActivePlace(latitude: lat, longitude: lon, timeZoneID: zone) else { return .riyadh }
        return place
    }
    /// Owner, 5 Nov 2026: «يعلق التطبيق… بالتحريك بالانتقال بين الاقسام بالخروج والدخول». Every write and every return to the app
    /// rebuilt every widget snapshot (prayer times, Quran, each room, the catalogue) on the main thread before the screen could move.
    /// Widgets only need the files when the user looks away, so writes now ask for one coalesced publication shortly after the
    /// last change, and leaving the app (`flushPendingSnapshot`) writes it at once. Privacy redaction and hosted tests stay immediate.
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    static let publishesSnapshotsImmediately = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    func publishSnapshot() throws {
        // In the background (a prayer logged from its notification, a widget's inbox drain) there is no screen to keep smooth and the
        // app may be suspended at any moment, so the files are written now. `.inactive` is NOT background: it is the state of a cold
        // launch and of every return to the app, exactly when the first screen must appear (owner 7 Nov: «أول ما أفتح التطبيق يعلق»);
        // leaving the app still writes at once through `flushPendingSnapshot`.
        if Self.publishesSnapshotsImmediately || MadarPlatform.isInBackground {
            snapshotTask?.cancel(); snapshotTask = nil; try publishSnapshotNow(); return
        }
        snapshotTask?.cancel()
        snapshotTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            // The habit read is the heavy part; it runs off the main thread. `snapshotTask` stays set meanwhile so leaving the app
            // still publishes at once through `flushPendingSnapshot` (which cancels this task).
            let container = self.container, instant = self.prayerNow()
            let generation = self.storeGeneration
            let hidden = self.bool("core.hideMoneyOutside")
            async let money = self.moneyWidgetPayloadOffMain(hidden: hidden, at: instant)
            let rows = await Task.detached(priority: .utility) { try? HabitRepository(context: ModelContext(container)).readings(at: instant) }.value
            let moneyPayload = await money
            guard !Task.isCancelled else { return }
            self.snapshotTask = nil
            guard self.container === container, self.storeGeneration == generation,
                  self.bool("core.hideMoneyOutside") == hidden else {
                FailureLog.attempt("widget snapshot") { try self.publishSnapshot() }
                return
            }
            FailureLog.attempt("widget snapshot") { try self.publishSnapshotNow(at: instant, readHabitReadings: rows.map { rows -> () throws -> [HabitReading] in { rows } },
                                         moneyPayload: moneyPayload) }
            // Callers that reloaded every timeline right after asking ran before the files existed; reload once they do.
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
    /// Writes a waiting widget publication now (the app is leaving the screen).
    func flushPendingSnapshot() {
        guard snapshotTask != nil else { return }
        snapshotTask?.cancel(); snapshotTask = nil
        try? publishSnapshotNow()
        WidgetCenter.shared.reloadAllTimelines()
    }
    func publishSnapshotNow(at date: Date? = nil, readHabitReadings: (() throws -> [HabitReading])? = nil,
                            moneyPayload: RoomWidgetSnapshot? = nil) throws {
        let instant = date ?? prayerNow()
        var habitResult: Result<[HabitReading], Error>?
        func sharedHabitReadings() throws -> [HabitReading] {
            if let habitResult { return try habitResult.get() }
            let result = Result { try readHabitReadings?() ?? HabitRepository(context: ModelContext(container)).readings(at: instant) }
            habitResult = result
            return try result.get()
        }
        try pendingInbox.publishGeneration(inboxGeneration())
        try publishNotificationBudget(at: instant)
        let prayerSource=try PrayerRepository(context:ModelContext(container)),place=prayerSource.place(at:instant),options=prayerSource.calculationOptions(at:instant)
        let day = GregorianDay.containing(instant, in: place.timeZone)
        let prayers = [day.adding(days: -1), day].compactMap { PrayerTimesEngine.calculate(day: $0, place: place,options:options) }
        guard let key = try? MadarDay.resolve(instant: instant, place: place, boundary: DayBoundary(rawValue: string("core.dayStart")) ?? .fajr, prayerDays: prayers, hijriSource: HijriSource(rawValue: string("core.hijriSource")) ?? .ummAlQura, sightingOffset: Int(number("core.hijriOffset"))) else {
            try snapshotStore.remove("foundation")
            try? snapshotStore.remove("quran")
            for room in BuiltRoomWidget.allCases {try? snapshotStore.remove(room.rawValue)}
            try? snapshotStore.remove(HabitShortcutSnapshot.name)
            try? snapshotStore.remove(WidgetCatalogSnapshot.name)
            try? snapshotStore.remove(WidgetCatalogSnapshot.valuesName)
            return
        }
        let snapshot = SnapshotEnvelope(name: "foundation", generatedAt: instant, validUntil: instant.addingTimeInterval(12 * 3600), dayKey: key.dayKey, tzID: place.timeZoneID, privacy: SnapshotPrivacy(), payload: FoundationSnapshot(firstCalendar: string("core.firstCalendar"), numerals: string("core.numerals")))
        try snapshotStore.write(snapshot)
        let rooms = roomWidgetPayloads(locked: false, at: instant, readHabitReadings: sharedHabitReadings, moneyPayload: moneyPayload)
        let book = mihbaraWidgetSnapshot(locked: false, at: instant)
        let watchDayEnd = try publishRoomWidgetSnapshots(at: instant, readHabitReadings: sharedHabitReadings, rooms: rooms, book: book)
        publishPrayerNextSnapshot(at: instant, tzID: place.timeZoneID, dayKey: key.dayKey)
        let quran = AppQuranService(session: self, clock: { instant })
        let quranSnapshot = Result { try quran.widgetSnapshot() }
        do { try snapshotStore.write(quranSnapshot.get()); WidgetCenter.shared.reloadTimelines(ofKind: "MadarQuran") }
        catch { try? redactQuranWidgetSnapshot() }
        let inputs = WidgetMakerInputs(quran: try? quranSnapshot.get().payload, rooms: rooms, book: book,
                                       prayer: snapshotStore.read("prayerNext", as: PrayerNextSnapshot.self, now: instant)?.payload)
        try publishWidgetCatalog(at: instant, readHabitReadings: sharedHabitReadings, inputs: inputs)
#if os(iOS)
        publishWatchDashboard(at: instant, dayKey: key.dayKey, timeZoneID: place.timeZoneID, dayEnd: watchDayEnd)
#endif
    }
#if os(iOS)
    private func publishWatchDashboard(at instant: Date, dayKey: String, timeZoneID: String, dayEnd: Date) {
        let quran = snapshotStore.read("quran", as: QuranWidgetSnapshot.self, now: instant)?.payload
        let habits = snapshotStore.read(BuiltRoomWidget.habits.rawValue, as: RoomWidgetSnapshot.self, now: instant)
        let foundation = snapshotStore.read("foundation", as: FoundationSnapshot.self, now: instant)?.payload
        let today = AppBahwService(session: self, evaluationDate: instant).today
        let dates = dateLabels(today)
        let habitProgress: WatchDashboardSnapshot.Progress?
        if let completed = habits?.payload.habitCompletedToday, let total = habits?.payload.habitDueToday {
            habitProgress = .init(completed: completed, total: total)
        } else {
            habitProgress = nil
        }
        let payload = WatchDashboardSnapshot(
            datePrimary: dates.primary,
            dateSecondary: dates.secondary,
            numerals: foundation?.numerals ?? string("core.numerals"),
            prayers: [], // the watch no longer shows prayer times; the field stays so an older watch still decodes
            quran: quran.map { .init(completed: $0.done, total: $0.total) },
            habits: habitProgress
        )
        let envelope = SnapshotEnvelope(name: "watchDashboard", generatedAt: instant,
                                        validUntil: min(instant.addingTimeInterval(8 * 3600), max(instant.addingTimeInterval(60), dayEnd)),
                                        dayKey: dayKey, tzID: timeZoneID,
                                        privacy: SnapshotPrivacy(), payload: payload)
        try? MadarWatchSnapshotPublisher.shared.publish(envelope)
    }
#endif
    /// The next-prayer widget reads this file only; it holds times, never counts or streaks (RP9, RU2).
    private func publishPrayerNextSnapshot(at instant: Date, tzID: String, dayKey: String) {
        let names: [Prayer: String] = [.fajr: "الفجر", .dhuhr: "الظهر", .asr: "العصر", .maghrib: "المغرب", .isha: "العشاء"]
        var items: [PrayerNextSnapshot.Item] = []
        // Times only: the repository's occurrence rule (home or trip place) for each day, no history snapshot per day.
        let repository = try? PrayerRepository(context: ModelContext(container))
        if let repository {
            let first = repository.prayerDay(at: instant)
            for offset in 0..<(PrayerNextSnapshot.publishedDays + 1) {
                let day = first.adding(days: offset)
                for prayer in Prayer.allCases {
                    guard let at = repository.occurrence(.init(day: day, prayer: prayer))?.time, !items.contains(where: { $0.at == at }) else { continue }
                    items.append(.init(prayer: prayer.rawValue, name: names[prayer] ?? "", at: at))
                }
            }
        }
        let snapshotItems = PrayerNextSnapshot.itemsForDays(
            items, at: instant, timeZone: TimeZone(identifier: tzID) ?? .current, days: PrayerNextSnapshot.publishedDays
        )
        guard let last = snapshotItems.map(\.at).max(), last > instant else { try? snapshotStore.remove("prayerNext"); return }
        let envelope = SnapshotEnvelope(name: "prayerNext", generatedAt: instant, validUntil: last, dayKey: dayKey, tzID: tzID, privacy: SnapshotPrivacy(),
                                        payload: PrayerNextSnapshot(items: snapshotItems, numerals: string("core.numerals") == "western" ? "western" : "hindi"))
        try? snapshotStore.write(envelope)
    }
}

func prayerUITestClock(_ fallback: Date) -> Date {
    #if DEBUG
    if let raw = ProcessInfo.processInfo.environment["MADAR_UI_NOW"] {
        let formatter = ISO8601DateFormatter()
        if let value = formatter.date(from: raw) { return value }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = formatter.date(from: raw) { return value }
    }
    #endif
    return fallback
}

/// The rooms a store reload concerns (owner, 22 Nov 2026: a write in one room no longer reloads every other room's pages).
struct DataDomains: OptionSet, Sendable {
    let rawValue: Int
    static let money = DataDomains(rawValue: 1 << 0)
    static let quran = DataDomains(rawValue: 1 << 1)
    static let books = DataDomains(rawValue: 1 << 2)
    static let habits = DataDomains(rawValue: 1 << 3)
    /// Settings, diary, sync, undo, restore and a return to the app: anything may have changed.
    static let all: DataDomains = [.money, .quran, .books, .habits, DataDomains(rawValue: 1 << 4)]
}
