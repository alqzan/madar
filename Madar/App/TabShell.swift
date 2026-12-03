import SwiftUI
import UIKit
import MadarDesign
import MadarData
import MadarCore

@MainActor private final class StoreSettleBackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var endRequested = false
    private var ended = false

    func install(_ identifier: UIBackgroundTaskIdentifier) {
        self.identifier = identifier
        if endRequested { endOnce() }
    }

    func endOnce() {
        guard !ended else { return }
        guard identifier != .invalid else { endRequested = true; return }
        ended = true
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// The iPad layout (sidebar, wide lobby, two-column rooms) is for iPad only: a large iPhone in landscape also reports a regular
/// width but has too little height and width for it, so it keeps the iPhone layout.
@MainActor func isPadWide(_ sizeClass: UserInterfaceSizeClass?) -> Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad }



/// Only built destinations enter this shell. Future rooms supply destinations at their milestone.
struct TabShell<Content: View>: View {
    let session: AppSession
    @Binding var selection: String
    let tabs: [FoundationTab]
    @ViewBuilder let content: (String) -> Content
    @Environment(\.roomTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Rooms already built, most recent last. Owner, 5 Nov 2026: «الترانزشن بين الاقسام غبيه ويعلق التطبيق… قاسي صلب». Each tap used
    /// to destroy the room on screen and build the next one from nothing (`.id(selection)`), with a hard cut. Now a room is built on its
    /// first visit and kept, so going back is instant and the switch is a short cross-fade. At most four stay alive (the lobby always).
    @State private var alive: [String] = []
    @State private var visits: [String: Int] = [:]

    @State private var barHeight: CGFloat = 0
    @State private var bottomInset: CGFloat = 0

    @Environment(\.horizontalSizeClass) private var sizeClass
    private var usesSidebar: Bool { isPadWide(sizeClass) }
    private var demonstratesNavigation: Bool { session.madarTour.step == .navigation }
    private var showsSidebar: Bool { usesSidebar && (!sidebarHidden || demonstratesNavigation) }

    /// Owner, 9 Nov 2026: «ابيك تبدا ببناء نسخه للايباد» — on a wide screen (iPad, regular width) the rooms sit beside a sidebar on the
    /// leading (right) edge instead of above the bottom bar. iPhone keeps the bar.
    var body: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                MadarSidebar(tabs: tabs, selection: selection, select: select, fold: { setSidebarHidden(true) })
                    .frame(width: 250).madarTourAnchor(.navigation)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                Rectangle().fill(theme.ink.opacity(0.08)).frame(width: 0.5).ignoresSafeArea()
            }
            // Keep each room's navigation and local drafts alive as the iPad window crosses size classes.
            roomColumn
        }
        .tint(theme.accent)
        .onChange(of: usesSidebar, initial: true) { _, _ in updateTabBarHeight() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            guard !usesSidebar else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { keyboardUp = true }; updateTabBarHeight()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { keyboardUp = false }; updateTabBarHeight()
        }
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: selection, initial: true) { _, tab in
            // Retained rooms keep drafts, but their keyboard must not cover the destination.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            remember(tab)
        }
        .onChange(of: hasProtectedDraft) { _, protected in
            if !protected { trimAliveRooms(keeping: selection) }
        }
    }

    /// B2-19: the sidebar folds away so a room can use the whole wide screen (reading, the Mushaf, a long diary page).
    @AppStorage("Madar.pad.sidebarHidden") private var sidebarHidden = false
    private func setSidebarHidden(_ hidden: Bool) {
        withAnimation(reduceMotion ? nil : .snappy) { sidebarHidden = hidden }
    }

    private var roomColumn: some View {
        VStack(spacing: 0) {
            if usesSidebar && !showsSidebar {
                Button { setSidebarHidden(false) } label: {
                    Image(systemName: "sidebar.trailing").font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.ink)
                        .frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.madarPlain)
                .accessibilityLabel("أظهر القائمة").accessibilityIdentifier("pad-sidebar-show")
                .padding(.horizontal, 12).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .background(theme.background)
            }
            rooms.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: {
                bottomInset = $0
                updateTabBarHeight()
            }
            // A `safeAreaInset` outside the navigation stack never reached the rooms' own layouts, so the bar is an overlay and its
            // measured height is added to the safe area of everything inside.
            .overlay(alignment: .bottom) {
                if barShown {
                    fixedBar
                        // Slid away, not removed: taking the UIKit bar out of the tree and putting it back reset the rooms' state.
                        .opacity(keyboardUp ? 0 : 1)
                        .offset(y: keyboardUp ? 140 : 0)
                        .allowsHitTesting(!keyboardUp)
                        // The system bar reaches down over the home indicator; only the part above it is added to the rooms' safe area.
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            barHeight = $0
                            updateTabBarHeight()
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: barShown)
            #if DEBUG
            // UI tests reach «خصّص» from any room; the bar no longer lists it, so tests get a tiny invisible handle (never in a release
            // build). It sits in the corner under the bar: on the bar it lay over the Quran tab, and a tap there opened the Quran.
            .overlay(alignment: .bottomLeading) {
                if barShown, ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] != nil {
                    Button { selection = "customize" } label: { Rectangle().fill(.black.opacity(0.02)).frame(width: 14, height: 14) }
                        .accessibilityIdentifier("tab-customize").accessibilityLabel("خصّص")
                        // Just above the system bar: a UIKit bar takes every touch inside its own frame.
                        .padding(.bottom, max(0, barHeight - bottomInset) + 2)
                }
            }
            #endif
    }

    private func updateTabBarHeight() {
        let height = usesSidebar ? 0 : max(0, barHeight - bottomInset)
        if session.tabBarHeight != height { session.tabBarHeight = height }
    }

    private var rooms: some View {
        ZStack {
            ForEach(alive, id: \.self) { tab in
                let front = tab == selection
                content(tab)
                    .environment(\.roomVisit, visits[tab] ?? 0)
                    .environment(\.isFrontRoom, front)
                    .accessibilityIdentifier(tab == "customize" ? "settings-tab" : tab + "-tab")
                    .allowsHitTesting(front)
                    .accessibilityHidden(!front)
                    .zIndex(front ? 1 : 0)
                    // The room arriving lifts through opacity, a small scale and an 8-point offset; the compact transform keeps the
                    // retained room subtree inexpensive to composite while each switch stays settled and direct.
                    .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.86)) { room in
                        room.opacity(front ? 1 : 0)
                            .scaleEffect(front || reduceMotion ? 1 : 0.98)
                            .offset(y: front || reduceMotion ? 0 : 8)
                    }
            }
        }
    }

    private func remember(_ tab: String) {
        visits[tab, default: 0] += 1
        alive.removeAll { $0 == tab }
        alive.append(tab)
        trimAliveRooms(keeping: tab)
    }

    private func trimAliveRooms(keeping tab: String) {
        // Keep draft-bearing rooms alive until their own save/discard flow releases the blocker.
        while alive.count > 4, !hasProtectedDraft,
              let oldest = alive.first(where: { $0 != "foundation" && $0 != tab }) { alive.removeAll { $0 == oldest } }
    }

    private var hasProtectedDraft: Bool {
        !session.diaryRootDraftBlockers.isEmpty || !session.moneyRootDraftBlockers.isEmpty
            || !session.mihbaraRootDraftBlockers.isEmpty
    }

    /// Owner, 3 Dec 2026: with the keyboard up the floating bar sat on top of the field being typed in and hid the text. The bar steps
    /// aside while the keyboard is up (a room's own keyboard handling then gets the whole space) and returns when it closes.
    @State private var keyboardUp = false
    private var barShown: Bool { !usesSidebar && (session.accessoryHiders.isEmpty || demonstratesNavigation) }
    private var barTabs: [FoundationTab] { tabs.filter { $0.id != "customize" } }

    private func select(_ id: String) {
        guard id != selection else { return }
        selection = id
    }

    /// Owner, 6 Nov 2026: «الجلاس ضعيف… ولاهب بالمرونه اطلاقاً». The hand-drawn capsule never refracted or moved like the system bar, so the
    /// bar is now the system's own `UITabBar` (Liquid Glass, the liquid selection lens, press and drag-to-switch), holding every room with no
    /// «More» (a standalone bar has no More tab; owner FB-15). «خصّص» stays out of it and lights no tab.
    private var fixedBar: some View {
        MadarSystemTabBar(tabs: barTabs, selection: selection, accent: theme.accent, ink: theme.ink, select: select)
            .accessibilityIdentifier("fixed-tab-bar")
            .madarTourAnchor(.navigation)
            .ignoresSafeArea(.container, edges: .bottom)
            .ignoresSafeArea(.keyboard)
    }
}

/// The system tab bar hosted alone: it draws, refracts and animates itself; Madar only feeds it rooms and reads the tap.
private struct MadarSystemTabBar: UIViewRepresentable {
    let tabs: [FoundationTab]
    let selection: String
    let accent: Color
    let ink: Color
    let select: (String) -> Void
    @Environment(\.layoutDirection) private var layoutDirection

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.delegate = context.coordinator
        bar.isTranslucent = true
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        let coordinator = context.coordinator
        coordinator.select = select
        bar.semanticContentAttribute = layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        bar.tintColor = UIColor(accent)
        bar.unselectedItemTintColor = UIColor(ink.opacity(0.72))
        if coordinator.ids != tabs.map(\.id) {
            coordinator.ids = tabs.map(\.id)
            bar.setItems(tabs.map(Self.item), animated: false)
            bar.standardAppearance = Self.appearance
            bar.scrollEdgeAppearance = Self.appearance
        }
        let target = bar.items?.first { $0.accessibilityIdentifier == "tab-" + selection }
        if bar.selectedItem !== target { bar.selectedItem = target }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITabBar, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.window?.bounds.width ?? 390
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    private static func item(_ tab: FoundationTab) -> UITabBarItem {
        // Owner, 6 Nov 2026: «مضغوط النص… المذكرات داخله بالشعار». Madar's own glyphs were drawn taller than system symbols, so the
        // Arabic ascenders of the label touched them; every icon now fits the system's 24-point box and the label sits a little lower.
        let custom = tab.symbol.hasPrefix("Madar")
        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let image = custom ? fitted(UIImage(named: tab.symbol)) : UIImage(systemName: tab.symbol, withConfiguration: symbol)
        let selected = custom ? fitted(UIImage(named: tab.symbol + "Selected")) : UIImage(systemName: tab.symbol + ".fill", withConfiguration: symbol)
        let item = UITabBarItem(title: tab.title, image: image, selectedImage: selected ?? image)
        item.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: 2)
        item.accessibilityIdentifier = "tab-" + tab.id
        return item
    }

    /// Scales a glyph to fit 24 × 24 points, keeping its proportions, as a template the bar tints.
    private static func fitted(_ image: UIImage?) -> UIImage? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return image }
        let box: CGFloat = 24
        let scale = min(box / image.size.width, box / image.size.height)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.withRenderingMode(.alwaysTemplate)
    }

    private static var appearance: UITabBarAppearance {
        let appearance = UITabBarAppearance()
        // Fixed size, as the system bar keeps it: a label that grew with the owner's larger text ran into its icon. Larger text
        // still reads through the system's long-press large-content view on the bar.
        let font = UIFont(name: "thmanyahsans-Medium", size: 11) ?? .systemFont(ofSize: 11, weight: .medium)
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.titleTextAttributes = [.font: font]
            layout.selected.titleTextAttributes = [.font: font]
        }
        return appearance
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        var ids: [String] = []
        var select: (String) -> Void = { _ in }
        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            guard let id = item.accessibilityIdentifier?.replacingOccurrences(of: "tab-", with: "") else { return }
            select(id)
        }
    }
}




/// One room's navigation root. Its only inputs are the session (a stable reference) and the tab, so when the app root redraws after a
/// write the rooms kept alive behind the one on screen are not rebuilt with it; each redraws only for what it reads itself.
struct MadarRoomRoot: View {
    let session: AppSession
    let tab: String
    var body: some View {
        let showsAccessory = session.accessoryHiders.isEmpty || session.madarTour.step == .navigation
        NavigationStack {
            Group {
                if tab == "customize" { CustomizeMadar(session: session) }
                else if tab == "habits" { HabitsRoomView(session: session) }
                else if tab == "quran" { QuranHomeView(service: AppQuranService(session: session)) }
                else if tab == "notes" { DiaryRoomView(app: session) }
                else if tab == "money" { MoneyRoomView(app: session, isTabRoot: true) }
                else if tab == "mihbara" { MihbaraHomeView(app: session, isTabRoot: true) }
                // M4-V01: the lobby replaces the M0 foundation home.
                else { BahwLobbyView(session: session) }
            }
            .safeAreaPadding(.bottom, showsAccessory ? session.tabBarHeight : 0)
            // Every scrolling page in the room, settings and pushed pages included, fades softly under the clock instead of a hard cut.
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }
}

struct MadarRootView: View {
    @Bindable var session: AppSession
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var messagesPopup = false
    /// The sheet really on screen (a room's own cover can stop it from appearing although `messagesPopup` is set).
    @State private var messagesPopupAppeared = false
    @State private var messagesPopupClose: Task<Void, Never>?
    /// The pop-up comes on a real return to Madar, not when Control Center, an alert or the share sheet closes.
    @State private var returnedFromBackground = false
    @State private var messagesRevealed = false
    #if DEBUG
    @State private var testPadSizeClass: UserInterfaceSizeClass?
    private var testsPadSizeChanges: Bool {
        let environment = ProcessInfo.processInfo.environment
        return UIDevice.current.userInterfaceIdiom == .pad
            && environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil
            && environment["MADAR_UI_PAD_SIZE_CHANGE"] == "1"
    }
    #endif
    var body: some View {
        let readingSaveCoordinator = MihbaraReadingSaveCoordinator.forSession(session)
        let dark = forcedColorScheme == .dark || (forcedColorScheme == nil && colorScheme == .dark)
        let theme = RoomTheme(dark: dark, calmPaper: false)
        // Owner, 3 Nov 2026: every room sits in the bottom bar from the start; opening one for the first time turns it on and shows its short intro.
        let enabledTabs = AppSession.roomTabs.map(\.tab)
        let allTabs: [FoundationTab] = ([FoundationTab(id: "foundation", title: "البهو", symbol: "MadarOrbit")]
            + enabledTabs.compactMap { id in AppSession.tabInfo[id] } + [FoundationTab(id: "customize", title: "خصّص", symbol: "MadarCustomize")])
        TabShell(session: session, selection: $session.selectedTab, tabs: allTabs) { tab in
            MadarRoomRoot(session: session, tab: tab)
        }
        #if DEBUG
        .transformEnvironment(\.horizontalSizeClass) { sizeClass in
            if let testPadSizeClass { sizeClass = testPadSizeClass }
        }
        .overlay(alignment: .top) {
            if testsPadSizeChanges {
                Button("بدّل عرض الاختبار") { testPadSizeClass = testPadSizeClass == .compact ? .regular : .compact }
                    .padding(.horizontal, 12).frame(height: 44).background(.regularMaterial, in: .capsule)
                    .accessibilityIdentifier("pad-size-class-test-toggle")
            }
        }
        #endif
        .madarTourHost(session)
        // Owner, 30 Oct 2026: the «افتح المحبرة» door in «خصّص» used to hang this cover on the settings page, which is rebuilt after every write,
        // so saving a note closed the whole room. Hosted here at the root it stays up until the reader leaves.
        .fullScreenCover(isPresented: $session.mihbaraOpen) { MihbaraHomeView(app: session).environment(\.roomTheme, theme).madarSheetErrorAlert(session) }
        .fullScreenCover(item: $session.moneyExpenseSeed, onDismiss: { session.presentNextMoneyExpenseSeed() }) { seed in MoneyQuickExpense(app: session, seed: seed) }
        // Owner, 29 Nov 2026: unsorted bank and Shortcut messages come to the owner in any room, every time Madar opens, and are sorted
        // right in this sheet, so they never pile up waiting for a visit to the money room.
        .sheet(isPresented: $messagesPopup) {
            NavigationStack { MoneyMessagesView(app: session, revealed: $messagesRevealed) }
                .environment(\.roomTheme, RoomTheme(room: "mal", dark: dark)).madarSheetErrorAlert(session)
                .presentationDragIndicator(.visible)
                .onAppear { messagesPopupAppeared = true; session.messagesPopupShowing = true }
                .onDisappear { messagesPopupAppeared = false; session.messagesPopupShowing = false }
        }
        .onChange(of: session.messagesPopupRequest) { _, _ in presentPendingMessages(force: true) }
        .onChange(of: messagesPopup) { _, shown in
            guard shown else { return }
            // A room's own sheet or cover was up, so nothing appeared: let go, so the lobby and the next open are not blocked.
            Task {
                try? await Task.sleep(for: .seconds(1))
                if messagesPopup, !messagesPopupAppeared { messagesPopup = false }
            }
        }
        // The last message sorted: the pop-up closes itself instead of leaving «لا شيء ينتظر» on screen (after a beat, so a follow-up sheet can open).
        .onChange(of: session.moneyRevision) { _, _ in
            guard messagesPopup else { return }
            // Sorting several messages quickly checks once, after the last one.
            messagesPopupClose?.cancel()
            messagesPopupClose = Task {
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                if messagesPopup, AppBahwService(session: session).pendingBankDecisions() == 0 { messagesPopup = false }
            }
        }
        .sheet(item: $session.pendingIntro) { block in RoomIntroSheet(session: session, block: block).environment(\.roomTheme, RoomTheme(room: block.themeRoom, dark: dark)) }
        .onChange(of: session.selectedTab) { _, tab in
            if session.madarTour.step == nil { session.prepareRoomTab(tab) }
        }
        .font(MadarTypography.body())
        .environment(\.roomTheme, theme)
        .dynamicTypeSize(effectiveType)
        .preferredColorScheme(forcedColorScheme)
        .animation(themeAnimation, value: session.string("core.theme"))
        .task {
            session.startPendingMadarTour()
            #if DEBUG
            session.seedBahwReturnPlanFixtureIfRequested()
            #endif
            await session.applyProgressiveRoomsOnce()
            session.recordBahwReturnVisit()
            #if DEBUG
            await session.runLegacyDiaryTrialIfRequested()
            #endif
            do {
                try await session.drainInbox()
                try (session.syncService as? AppSyncService)?.processLocalHistory()
                try await (session.backupService as? AppBackupService)?.runScheduledBackup()
            } catch BackupOperationError.busy { }
            catch { session.errorMessage = "لم يكتمل تحديث البيانات. \(madarUserMessage(error))" }
            session.requestPrayerNotificationRefresh()
            try? await Task.sleep(for: .seconds(1.2))
            presentPendingMessages(force: false)
        }
        .overlay { AnchoredUndo(session: session) }
        .overlay(alignment: .top) { RecordingBadge(session: session) }
        .fullScreenCover(isPresented: Binding(get: { !session.onboardingComplete }, set: { _ in }),
                         onDismiss: { session.startPendingMadarTour() }) {
            FirstRunView(session: session).environment(\.roomTheme, theme).madarSheetErrorAlert(session)
        }
        .alert("لم تكتمل العملية", isPresented: Binding(get: {
            // A sheet or cover with its own alert shows the error itself; raising this one as well dismissed it (the reader closed on a save error).
            session.errorMessage != nil && session.sheetErrorHosts.isEmpty && !(session.mihbaraOpen && readingSaveCoordinator.canRetryPendingWriteErrorNow)
        }, set: { if !$0 { session.errorMessage = nil } })) {
            if readingSaveCoordinator.canRetryPendingWriteErrorNow {
                Button("إعادة المحاولة") {
                    readingSaveCoordinator.dismissPendingWriteError()
                    readingSaveCoordinator.retryPendingWritesNow()
                }
                .accessibilityIdentifier("mihbara-reading-save-retry")
            }
            Button("حسنًا") { session.errorMessage = nil }
        } message: { Text(session.errorMessage ?? "") }
        .onChange(of: session.string("core.backup")) { _, _ in
            Task { await (session.backupService as? AppBackupService)?.refreshBackgroundSchedule() }
        }
        // A new time zone moves every prayer time: plan the reminders again while the app is open (on return it already does).
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            session.requestPrayerNotificationRefresh()
        }
        // A new day while the app stays open plans the new day's reminders too (notifications audit, 23 Nov).
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            session.requestPrayerNotificationRefresh()
        }
        .onChange(of: scenePhase) { _, phase in
            // The crash log from the owner's iPhone (3 Nov, termination 0xDEAD10CC) shows the app suspended while a SwiftData read
            // held the store's file lock. Asking the system for a few seconds when the app leaves the screen lets that work finish first.
            // A pop-up that could not appear (a room's own sheet was up) must not stay "shown" and block the next open.
            if phase == .background { messagesPopup = false; returnedFromBackground = true }
            if phase != .active {
                let task = StoreSettleBackgroundTask()
                let identifier = UIApplication.shared.beginBackgroundTask(withName: "madar.store.settle") {
                    Task { @MainActor in task.endOnce() }
                }
                task.install(identifier)
                // Inside the background grant, so the store write never races suspension (0xDEAD10CC).
                session.flushPendingSnapshot()
                // A reminder plan still waiting for saves to settle runs now, so leaving the app never strands an old request.
                if phase == .background { Task { await session.prayerNotifications?.flushPendingRefresh() } }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(8))
                    task.endOnce()
                }
            }
            if phase == .active && !session.maintenanceInProgress {
                let opened = returnedFromBackground
                returnedFromBackground = false
                // Returning to the app used to reload, rebuild every widget and drain the inbox before the first frame moved.
                // The first frame now shows what is already on screen; the refresh follows once the system animation has settled.
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    do {
                        try session.reload()
                        try session.publishSnapshot()
                        session.recordBahwReturnVisit()
                    }
                    catch { session.errorMessage = "تعذّر تحديث الواجهة. \(madarUserMessage(error))" }
                    do {
                        try await session.drainInbox()
                        try (session.syncService as? AppSyncService)?.processLocalHistory()
                    } catch BackupOperationError.busy { }
                    catch { session.errorMessage = "لم يكتمل تحديث البيانات. \(madarUserMessage(error))" }
                    // A failed automatic backup is named as such, not as a data refresh.
                    do { try await (session.backupService as? AppBackupService)?.runScheduledBackup() }
                    catch BackupOperationError.busy { }
                    catch { session.errorMessage = "لم تكتمل النسخة التلقائية. \(madarUserMessage(error))" }
                    session.requestPrayerNotificationRefresh()
                    // After the inbox drain, so a message the Shortcut queued while Madar was closed is counted too.
                    if opened { presentPendingMessages(force: false) }
                }
            }
        }
    }
    /// Shows the unsorted messages over whatever room is in front, each time Madar opens while any wait; never during first run,
    /// the tour, a room's intro, the reader or a quick expense, and only once the device is unlocked.
    private func presentPendingMessages(force: Bool) {
        guard scenePhase == .active, !messagesPopup, session.onboardingComplete, session.pendingIntro == nil,
              !session.madarTour.pending, session.madarTour.step == nil, !session.mihbaraOpen, session.moneyExpenseSeed == nil,
              session.protectedDataAuthorized, session.roomEnabled(.mal) else { return }
        #if DEBUG
        // UI tests run on fixed fixtures; the pop-up appears there only on request.
        let environment = ProcessInfo.processInfo.environment
        if !force, environment["MADAR_UI_STORE_ID"] != nil && environment["MADAR_UI_MESSAGES_POPUP"] != "1" { return }
        #endif
        guard AppBahwService(session: session).pendingBankDecisions() > 0 else { return }
        messagesPopup = true
    }
    private var themeAnimation: Animation? {
        // RA8: motion is fixed at its agreed default (full); Reduce Motion is still honoured.
        if reduceMotion { return .easeInOut(duration: 0.2) }
        let metrics = MadarMetric.values
        return .timingCurve(metrics["motion.themeSwitch.curve.0"]!, metrics["motion.themeSwitch.curve.1"]!, metrics["motion.themeSwitch.curve.2"]!, metrics["motion.themeSwitch.curve.3"]!, duration: metrics["motion.themeSwitch.duration"]!)
    }
    private var forcedColorScheme: ColorScheme? {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["MADAR_UI_THEME"] { return value == "dark" ? .dark : .light }
        #endif
        return session.string("core.theme") == "auto" ? nil : session.string("core.theme") == "dark" ? .dark : .light
    }
    private var effectiveType: DynamicTypeSize {
        #if DEBUG
        if let size = ProcessInfo.processInfo.environment["MADAR_UI_SIZE"] {
            return size == "AX5" ? .accessibility5 : size == "AX3" ? .accessibility3 : .large
        }
        #endif
        // RA8: core.fontScale is cut; the system's Dynamic Type setting is followed as is.
        return dynamicType
    }
}






/// The iPad room list: every room, «خصّص» last and apart, the chosen room lit in its accent. Leading edge, so the right side in Arabic.
private struct MadarSidebar: View {
    let tabs: [FoundationTab]
    let selection: String
    let select: (String) -> Void
    let fold: () -> Void
    @Environment(\.roomTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("مدار").font(.custom("thmanyahserifdisplay-Bold", size: 30, relativeTo: .largeTitle)).foregroundStyle(theme.ink)
                Spacer()
                Button(action: fold) { Image(systemName: "sidebar.trailing").foregroundStyle(theme.secondaryInk).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.madarPlain).accessibilityLabel("أخفِ القائمة").accessibilityIdentifier("pad-sidebar-hide")
            }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tabs.filter { $0.id != "customize" }) { row($0) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            if let customize = tabs.first(where: { $0.id == "customize" }) { row(customize) }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.background.ignoresSafeArea())
    }
    private func row(_ tab: FoundationTab) -> some View {
        let on = tab.id == selection
        return Button { select(tab.id) } label: {
            HStack(spacing: 12) {
                Group {
                    if UIImage(named: tab.symbol) != nil { Image(tab.symbol + (on ? "Selected" : "")).renderingMode(.template).resizable().scaledToFit() }
                    else { Image(systemName: tab.symbol + (on ? ".fill" : "")).resizable().scaledToFit() }
                }.frame(width: 24, height: 24)
                Text(tab.title).font(MadarTypography.section())
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? theme.accent : theme.ink)
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(on ? theme.accent.opacity(0.12) : .clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.madarPlain)
        .accessibilityIdentifier("tab-" + tab.id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}


/// A take goes on while the user moves between rooms (it survives Home and the lock screen too). This is its one visible sign outside the diary:
/// a small pill with the running time, a tap to go back to the diary, and a stop that saves.
private struct RecordingBadge: View {
    @Bindable var session: AppSession
    @Environment(\.roomTheme) private var theme
    var body: some View {
        let voice = session.diaryVoice
        if voice.recording, session.selectedTab != "notes" {
            HStack(spacing: 10) {
                Button { session.selectedTab = "notes" } label: {
                    HStack(spacing: 8) {
                        Circle().fill(theme.color("late")).frame(width: 9, height: 9)
                        Text("يُسجَّل صوتك، " + DiaryDurationFormat.elapsed(voice.elapsedSeconds, digits: AppDiaryService(app: session).digits))
                            .font(MadarTypography.caption()).monospacedDigit().foregroundStyle(theme.ink)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).accessibilityIdentifier("recording-badge-open")
                Button { Task { await voice.stop() } } label: {
                    Text("أوقف واحفظ").font(MadarTypography.caption()).foregroundStyle(theme.background).padding(.horizontal, 12).frame(minHeight: 32)
                        .background(theme.color("late"), in: .capsule).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).accessibilityIdentifier("recording-badge-stop")
            }
            .padding(.horizontal, 14).background(theme.surface, in: .capsule).overlay { Capsule().stroke(theme.line, lineWidth: 0.7) }
            .padding(.top, 6).transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
