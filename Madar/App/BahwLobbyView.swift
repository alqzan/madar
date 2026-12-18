import SwiftUI
import UniformTypeIdentifiers
import MadarCore
import MadarDesign
import MadarPrayer
import MadarCommands

/// M4-V01 · `bahw/02-W1-Bahw.jpg`: the flexible lobby (RL1 labelled blocks first).
/// A room enters the lobby after its milestone builds its block; RL9 still excludes deferred options.
enum BahwBlock: String, CaseIterable {
    case habits, salah, quran, mal, year, upcoming, notes, mihbara
    /// Owner 17 Nov 2026: the prayer room is gone; `.salah` stays only so saved layouts still decode.
    static let built: Set<BahwBlock> = [.habits, .quran, .mal, .year, .upcoming, .notes, .mihbara]
    var title: String {
        switch self { case .habits: "عاداتك"; case .salah: "الصلاة"; case .quran: "القرآن"; case .mal: "المال"; case .year: "السنة"; case .upcoming: "الأيام القادمة"; case .notes: "المذكرات"; case .mihbara: "المحبرة" }
    }
    var symbol: String {
        switch self { case .habits: "MadarHabits"; case .salah: "MadarPrayer"; case .quran: "MadarQuran"; case .year: "MadarYear"; case .upcoming: "MadarUpcoming"; case .notes: "MadarDiary"; case .mihbara: "MadarMihbara"; case .mal: "MadarMoney" }
    }
    var tab: String? { switch self { case .habits: "habits"; case .quran: "quran"; case .notes: "notes"; default: nil } }
}

struct BahwLayoutValue: Equatable {
    var blocks: [String]
    var hidden: [String]
    var pinned: [String]
    var sizes: [String: String]
    init(_ value: JSONValue?) {
        func strings(_ key: String) -> [String] { if case .object(let o) = value, case .array(let a) = o[key] { a.compactMap { if case .string(let s) = $0 { s } else { nil } } } else { [] } }
        blocks = strings("blocks"); hidden = strings("hidden"); pinned = strings("pinned")
        var sizes: [String: String] = [:]
        if case .object(let o) = value, case .object(let s) = o["sizes"] { for (k, v) in s { if case .string(let raw) = v { sizes[k] = raw } } }
        self.sizes = sizes
    }
    var json: JSONValue {
        .object(["blocks": .array(blocks.map { .string($0) }), "hidden": .array(hidden.map { .string($0) }), "pinned": .array(pinned.map { .string($0) }),
                 "sizes": .object(sizes.mapValues { .string($0) })])
    }
    func size(_ block: BahwBlock) -> BahwBlockSize { sizes[block.rawValue].flatMap(BahwBlockSize.init(rawValue:)) ?? .small }
    var visible: [BahwBlock] { blocks.compactMap(BahwBlock.init(rawValue:)).filter { BahwBlock.built.contains($0) && !hidden.contains($0.rawValue) } }
    /// Hidden rooms, plus any built room the saved list does not mention yet (a room added in a later version can always be turned on).
    var hiddenBuilt: [BahwBlock] {
        let listed = blocks.compactMap(BahwBlock.init(rawValue:)).filter { BahwBlock.built.contains($0) && hidden.contains($0.rawValue) }
        let unlisted = BahwBlock.built.filter { !blocks.contains($0.rawValue) }.sorted { $0.rawValue < $1.rawValue }
        return listed + unlisted
    }
}

struct BahwGridLayout: Layout {
    let placements: [BahwPlacement]
    var columns: Int = 4
    let gap: CGFloat = 10
    func cell(_ width: CGFloat) -> CGFloat { (width - CGFloat(columns - 1) * gap) / CGFloat(columns) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 365, rows = CGFloat(BahwGrid.rows(placements))
        return .init(width: width, height: rows * cell(width) + max(0, rows - 1) * gap)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let unit = cell(bounds.width)
        for (subview, place) in zip(subviews, placements) {
            let w = CGFloat(place.size.columns) * unit + CGFloat(place.size.columns - 1) * gap, h = CGFloat(place.size.rows) * unit + CGFloat(place.size.rows - 1) * gap
            // Column 0 is the leading edge; SwiftUI mirrors custom layouts in right-to-left, so it lands on the right.
            subview.place(at: .init(x: bounds.minX + CGFloat(place.column) * (unit + gap), y: bounds.minY + CGFloat(place.row) * (unit + gap)), proposal: .init(width: w, height: h))
        }
    }
}

private struct BahwMinuteTimelineSchedule: TimelineSchedule, Equatable, Sendable {
    let isActive: Bool

    func entries(from startDate: Date, mode: Mode) -> AnySequence<Date> {
        guard isActive else { return AnySequence(EmptyCollection<Date>()) }
        let minuteStart = Date(timeIntervalSince1970: floor(startDate.timeIntervalSince1970 / 60) * 60)
        let schedule = PeriodicTimelineSchedule(from: minuteStart, by: 60)
        return AnySequence(schedule.entries(from: startDate, mode: mode))
    }
}

enum BahwTravelSheet: Identifiable {
    case question(TravelFix, Double)
    case manual
    case trip(PrayerTrip, isActive: Bool)
    case status
    var id: String {
        switch self {
        case .question(let fix, _): "q-" + fix.city
        case .manual: "manual"
        case .trip(let trip, _): "t-" + trip.id.uuidString
        case .status: "status"
        }
    }
}

struct BahwLobbyView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isFrontRoom) private var isFrontRoom
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arranging = false
    @State private var reorders = 0
    @State private var drawerOpen = false
    @State private var wiggle = false
    @State private var attention: BahwAttention?
    @State private var moneyRevealed = false
    @State private var moneyRevealID = 0
    @State private var searchOpen = false
    @State private var pendingSearchRoute: URL?
    @State private var pendingSearchRequest: MadarIntentRequest?
    @State private var travel = BahwTravelModel()
    @State private var travelSheet: BahwTravelSheet?
    @State private var routedTripSheet: BahwTripSheetRoute?
    /// «ليلتك في سطر»: computed off the main actor in `.task(id:)`, never in `body`.
    @State private var nightLine: String?
    @State private var nightWrote = false
    /// The tiles fade up one after another the first time the lobby appears in a launch, never on every return.
    @State private var entered = BahwEntrance.played
    @Environment(\.scenePhase) private var scenePhase
    private var theme: RoomTheme { RoomTheme(room: "bahw", dark: colorScheme == .dark) }
    private var service: AppBahwService { .init(session: session) }
    private var layout: BahwLayoutValue { BahwLayoutValue(session.values["bahw.layout"]) }
    var body: some View {
        TimelineView(BahwMinuteTimelineSchedule(isActive: isFrontRoom)) { _ in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header.padding(.top, 8).padding(.bottom, 4)
                    if !arranging, let text = travel.pillText(session) {
                        BahwTravelPill(text: text, showsPlane: travel.trip != nil || travel.isManual(session)) { openTravel() }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if !arranging, let day = session.bahwReturnPlanDay {
                        BahwReturnPlanCard(day: day, digits: service.digits, theme: theme,
                                           openQuran: { session.selectedTab = "quran" },
                                           openHabits: { session.habitsOpen = true })
                    }
                    // B3-1: what to do now leads the lobby (it used to sit under the grid, past the fold).
                    if !arranging { BahwSuggestionsView(session: session) }
                    let visible = layout.visible
                    let columns = isPadWide(sizeClass) ? 8 : 4
                    let placements = BahwGrid.pack(visible.map { ($0.rawValue, layout.size($0)) }, columns: columns)
                    BahwGridLayout(placements: placements, columns: columns) {
                        ForEach(visible, id: \.self) { block in
                            tile(block, size: layout.size(block)).madarEntrance(order: visible.firstIndex(of: block) ?? 0, shown: entered)
                        }
                    }
                    .onAppear {
                        guard !entered else { return }
                        BahwEntrance.played = true
                        Task { @MainActor in entered = true }
                    }
                    // AU-32: hiding every widget leaves a way back, not a blank lobby.
                    if visible.isEmpty && !arranging {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("تقدر تعرض في البهو ما تتابعه كل يوم.").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                            Button { arranging = true; drawerOpen = true } label: { Text("اختر ما يظهر في البهو").font(MadarTypography.body().bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.accessibilityIdentifier("bahw-show-hidden")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !arranging {
                        SavedLobbyWidgets(session: session)
                    }
                    if arranging && !layout.hiddenBuilt.isEmpty {
                        Button { drawerOpen = true } label: {
                            Label("المخفية: " + WidgetCopy.agree(layout.hiddenBuilt.count, service.digits, one: "قسم واحد", two: "قسمان", few: "أقسام", many: "قسمًا"), systemImage: "plus")
                                .font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 46).glassEffect(.regular.interactive(), in: .capsule)
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-drawer")
                    }
                }.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 24).frame(maxWidth: isPadWide(sizeClass) ? 1100 : 620).frame(maxWidth: .infinity)
            }
            // Owner 7 Nov 2026: pull down to bring in what arrived outside the app and read every tile again now.
            .refreshable { await session.refreshFromPull() }
            // The hidden navigation bar must not let scrolling ink enter the status-bar safe area.
            .madarTopClipped()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if arranging {
                HStack {
                    Text("رتّب البهو").font(MadarTypography.section())
                    Spacer()
                    Button { withAnimation(.snappy) { arranging = false } } label: { Text("تمّ")
                        .font(MadarTypography.section()).frame(minHeight: 44).padding(.horizontal, 20)
                        .background(theme.accentFill, in: .capsule).contentShape(.capsule).foregroundStyle(theme.onAccent) }
                        .accessibilityIdentifier("bahw-arrange")
                }.padding(.horizontal, 14).padding(.vertical, 6).background(theme.background)
            }
        }
        .background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink)
        .environment(\.roomTheme, theme)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $session.habitsOpen) { HabitsRoomView(session: session) }
        .navigationDestination(isPresented: $session.yearOpen) { BahwYearView(session: session) }
        .sheet(item: $travelSheet, onDismiss: { routedTripSheet = nil; travel.refresh(session) }) { sheet in
            Group {
                switch sheet {
                case .question(let fix, let km): BahwTravelQuestionSheet(session: session, fix: fix, homeKm: km) { travelSheet = nil }
                case .manual:
                    BahwTravelCitySheet(session: session, finished: { travelSheet = nil }) { travelSheet = nil }
                        .presentationDetents([.medium, .large])
                case .status:
                    BahwTravelStatusSheet(session: session, travel: travel, finished: { travelSheet = nil }) { travelSheet = .manual }
                case .trip(let trip, let isActive):
                    let route = routedTripSheet?.trip.id == trip.id ? routedTripSheet : nil
                    BahwTripSheet(session: session, trip: trip, legs: route?.legs ?? travel.legs, fix: travel.detectedFix(session),
                                  thresholdKm: travel.thresholdKm(session), manual: travel.isManual(session), isActive: isActive) { travelSheet = nil }
                }
            }.madarSheetErrorAlert(session)
        }
        .task(id: "\(session.bahwTripRouteID?.uuidString ?? "")-\(session.protectedDataAuthorized)-\(session.maintenanceInProgress)-\(session.roomEnabled(.upcoming))") {
            guard session.roomEnabled(.upcoming), session.protectedDataAuthorized, !session.maintenanceInProgress else {
                session.bahwTripRouteID = nil
                if routedTripSheet != nil {
                    routedTripSheet = nil
                    travelSheet = nil
                }
                return
            }
            guard let tripID = session.bahwTripRouteID else { return }
            do {
                guard let route = try travel.routeSheet(for: tripID, in: session) else {
                    session.bahwTripRouteID = nil
                    session.errorMessage = "لم تعد هذه الرحلة متاحة."
                    return
                }
                guard session.roomEnabled(.upcoming) else { session.bahwTripRouteID = nil; return }
                routedTripSheet = route
                travelSheet = .trip(route.trip, isActive: route.isActive)
                session.bahwTripRouteID = nil
            } catch {
                session.bahwTripRouteID = nil
                session.errorMessage = madarUserMessage(error)
            }
        }
        .task { travel.refresh(session) }
        .onChange(of: session.string("core.travelMode")) { _, _ in travel.refresh(session) }
        // Owner, 18 Dec 2026: a trip to Qatar and back went unnoticed; the only sign was a small pill. A fresh reading away from
        // home now asks the trip question once for that place (no background tracking; «لا، أنا مقيم هنا» still silences it).
        .onChange(of: travel.awayFix(session).map { "\($0.city)|\($0.country)" }) { _, key in
            guard key != nil else { return }
            askAboutTripIfNew()
        }
        .sheet(isPresented: $searchOpen, onDismiss: {
            if let request = pendingSearchRequest {
                pendingSearchRequest = nil
                // Held by the handoff while the store is busy or locked, so the command is never lost or written twice.
                Task { await MadarIntentHandoff.shared.submit(request) }
            }
            guard let route = pendingSearchRoute else { return }
            pendingSearchRoute = nil
            session.open(route)
        }) {
            MadarSearchView(session: session, onSelect: { pendingSearchRoute = $0 }, onRequest: { pendingSearchRequest = $0 }).madarSheetErrorAlert(session)
        }
        .sheet(isPresented: $drawerOpen) { drawer.presentationDetents([.medium]).madarSheetErrorAlert(session) }
        .onChange(of: arranging) { _, on in wiggle = on && !reduceMotion }
        .sensoryFeedback(trigger: arranging) { o, n in n && !o ? .impact(weight: .medium) : nil }
        .sensoryFeedback(.selection, trigger: reorders)
        .task(id: moneyRevealID) {
            guard moneyRevealed else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { moneyRevealed = false }
        }
        .onChange(of: session.selectedTab) { moneyRevealed = false }
        .sheet(item: $attention) { value in
            BahwAttentionSheet(session: session, attention: value).madarSheetErrorAlert(session)
        }
        // On opening, after the splash has settled: what waits (unlogged prayers, unsorted messages) appears once, never as a notification.
        .task { try? await Task.sleep(for: .seconds(1.4)); presentAttention(force: false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { travel.refresh(session); Task { try? await Task.sleep(for: .seconds(0.9)); presentAttention(force: false); askAboutTripIfNew() } }
        }
        .onChange(of: session.attentionRequest) { _, _ in presentAttention(force: true) }
        // FB-39: an app opened into another room (a widget, a notification) never showed what waits once the lobby came to the front.
        .onChange(of: session.selectedTab) { _, tab in
            if tab == "foundation" { Task { try? await Task.sleep(for: .seconds(0.5)); presentAttention(force: false); askAboutTripIfNew() } }
        }
    }

    /// Asks «خارج مدينتك؟» on its own the first time the phone is read away from home at a place, when nothing else is on screen.
    private func askAboutTripIfNew() {
        guard scenePhase == .active, isFrontRoom, session.onboardingComplete, travelSheet == nil, attention == nil,
              !searchOpen, !drawerOpen, !arranging, travel.trip == nil, !travel.isManual(session) else { return }
        // Back home, by the reading or by the phone's zone: forget what was asked so the next trip is asked about again.
        let atHome = travel.locator.currentFix.map { !TravelRule.isAway(home: session.activePlace, current: $0.place, thresholdKm: travel.thresholdKm(session)) }
        if atHome == true || (atHome == nil && TimeZone.current.identifier == session.activePlace.timeZone.identifier) { TravelRule.clearAsked() }
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["MADAR_UI_STORE_ID"] != nil && environment["MADAR_UI_TRAVEL_ASK"] != "1" { return }
        #endif
        if let fix = travel.awayFix(session) {
            guard !TravelRule.asked(near: fix.place, thresholdKm: travel.thresholdKm(session)) else { return }
            TravelRule.markAsked(fix.place)
            travelSheet = .question(fix, max(0, TravelRule.distanceKm(from: session.activePlace, to: fix.place) - TravelRule.homeRadiusKm))
            return
        }
        // Without a location reading (never allowed, or it failed), a phone clock in another country's zone is the sign:
        // Qatar keeps Riyadh's hour but has its own zone. The sheet explains and offers the reading or a city by hand.
        guard travel.locator.currentFix == nil, TravelRule.zoneSuggestsTravel(TimeZone.current.identifier, home: session.activePlace.timeZone.identifier) else { return }
        travelSheet = .status
    }

    private func openTravel() {
        routedTripSheet = nil
        if let trip = travel.trip { travelSheet = .trip(trip, isActive: true); return }
        if travel.isManual(session) { travelSheet = .manual; return }
        guard let fix = travel.awayFix(session) else { travelSheet = .status; return }
        travelSheet = .question(fix, max(0, TravelRule.distanceKm(from: session.activePlace, to: fix.place) - TravelRule.homeRadiusKm))
    }

    private func presentAttention(force: Bool) {
        guard scenePhase == .active, isFrontRoom, session.onboardingComplete,
              session.pendingIntro == nil, !session.madarTour.pending, session.madarTour.step == nil,
              !session.yearOpen, session.moneyExpenseSeed == nil, !session.mihbaraOpen,
              !arranging, !drawerOpen, !searchOpen, travelSheet == nil, attention == nil else { return }
        #if DEBUG
        // UI tests drive the lobby behind a fixed clock and a fresh store; the sheet is opened there only on request (`MADAR_UI_ATTENTION=1`).
        let environment = ProcessInfo.processInfo.environment
        if !force, environment["MADAR_UI_STORE_ID"] != nil && environment["MADAR_UI_ATTENTION"] != "1" { return }
        #endif
        // Unsorted messages are a quiet counter (owner, 13 Dec 2026: no pop-up on open), so they never hold the lobby sheet back;
        // the sheet keeps balance checks only. Only an inbox the owner opened himself pauses it.
        guard !session.messagesPopupShowing else { return }
        var value = service.attention(includeReconcile: true, ignoringThrottle: force)
        value.moneyCount = 0
        guard !value.isEmpty, force || BahwAttentionMemory.isNew(value) else { return }
        attention = value
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                MadarDateLabel(session.dateLabels(service.today, weekday: true)).foregroundStyle(theme.secondaryInk).accessibilityElement(children: .combine).accessibilityIdentifier("bahw-date")
                Text(greeting).font(MadarTypography.title()).contentTransition(.interpolate).animation(reduceMotion ? nil : .smooth(duration: 0.8), value: greeting)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("bahw-greeting")
                    .madarTourAnchor(.welcome)
                if let nightLine {
                    Text(nightLine).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).lineLimit(2)
                        .transition(.opacity).accessibilityIdentifier("bahw-night-line")
                }
                if isFrontRoom, service.isAfterIsha, session.roomEnabled(.notes), session.protectedDataAuthorized, !nightWrote {
                    Button {
                        if let url = URL(string: "madar://notes/write") { session.open(url) }
                    } label: {
                        Label("اكتب سطرًا في يومك", systemImage: "pencil.line")
                            .font(MadarTypography.caption())
                            .foregroundStyle(theme.accent)
                            .frame(minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.madarPlain)
                    .accessibilityIdentifier("bahw-night-write")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : .smooth, value: nightLine)
            .task(id: nightKey) { await refreshNightLine() }

            // Owner 10 Dec 2026: the cloud picture for iCloud sync; it exists only while sync is on.
            if let cloud = (session.syncService as? AppSyncService)?.cloud { SyncCloudBadge(model: cloud, glass: true).animation(.smooth, value: cloud.state) }

            // Owner 22 Nov 2026 («ابحث في مدار», approved): one search across the rooms. Pulling the lobby down stays the refresh.
            Button { searchOpen = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .regular))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.madarPlain)
            .accessibilityLabel("ابحث في مدار")
            .accessibilityIdentifier("bahw-search")
            .madarTourAnchor(.search)

            Button { withAnimation(.snappy) { arranging = true } } label: {
                Text("رتّب")
                    .font(.custom("thmanyahsans-Bold", size: 14, relativeTo: .caption))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.madarPlain)
            .accessibilityIdentifier("bahw-arrange-start")
            .madarTourAnchor(.arrange)

            Button { session.selectedTab = "customize" } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .regular))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.madarPlain)
            .accessibilityLabel("خصّص مدار")
            .accessibilityIdentifier("bahw-customize")
            .madarTourAnchor(.settingsDoor)
        }
    }
    private var nightKey: String {
        guard isFrontRoom, session.onboardingComplete else { return "behind" }
        return "\(service.today)-\(service.isAfterIsha)-\(session.prayerRevision)-\(session.roomEnabled(.habits))-\(session.roomEnabled(.quran))-\(session.roomEnabled(.notes))-\(session.protectedDataAuthorized)"
    }
    private func refreshNightLine() async {
        guard isFrontRoom, session.onboardingComplete, !session.maintenanceInProgress else { return }
        guard service.isAfterIsha else { nightLine = nil; nightWrote = false; return }
        let container = session.container, now = service.now, today = service.today
        let habits = session.roomEnabled(.habits), quran = session.roomEnabled(.quran), diary = session.roomEnabled(.notes) && session.protectedDataAuthorized
        let facts = await Task.detached(priority: .utility) {
            AppBahwService.readNightFacts(container: container, now: now, today: today, habits: habits, quran: quran, diary: diary)
        }.value
        guard !Task.isCancelled else { return }
        nightLine = service.nightLine(facts)
        nightWrote = facts.wrote
    }
    private var greeting: String {
        let name = session.madarTour.displayName
        return name.isEmpty ? service.greeting : service.greeting + " يا " + MadarTour.isolate(name)
    }

    @ViewBuilder private func tile(_ block: BahwBlock, size: BahwBlockSize) -> some View {
        if arranging {
            tileContent(block, size: size)
                .draggable(block.rawValue) { BahwBlockView(service: service, block: block, size: .icon).frame(width: 84, height: 84) }
        } else { tileContent(block, size: size) }
    }
    private func tileContent(_ block: BahwBlock, size: BahwBlockSize) -> some View {
        Group {
            // Larger habits cards contain real quick-log buttons, so their header opens the room.
            // The icon has no quick actions and remains a single room-entry button.
            if block == .habits && size == .icon { Button { open(block) } label: { BahwBlockView(service: service, block: block, size: size, interactive: !arranging, moneyRevealed: block == .mal && moneyRevealed).contentShape(.rect(cornerRadius:22)) } }
            else if block == .habits { BahwBlockView(service: service, block: block, size: size, interactive: !arranging, moneyRevealed: block == .mal && moneyRevealed).contentShape(.rect(cornerRadius:22)) }
            else { Button { open(block) } label: { BahwBlockView(service: service, block: block, size: size, interactive: !arranging, moneyRevealed: block == .mal && moneyRevealed).contentShape(.rect(cornerRadius:22)) } }
        }.buttonStyle(.madarPressableTile)
            .rotationEffect(.degrees(wiggle ? 0.7 : 0)).animation(wiggle ? .easeInOut(duration: 0.14).repeatForever(autoreverses: true) : .default, value: wiggle)
            .overlay(alignment: .topLeading) {
                if arranging {
                    Button { update { $0.hidden.append(block.rawValue) } } label: { Image(systemName: "minus").font(.body.bold()).frame(width: 30, height: 30).background(theme.surface, in: .circle).glassEffect(.regular.interactive(), in: .circle) }
                        .buttonStyle(.madarPlain).frame(width: 44, height: 44).offset(x: -10, y: -10).accessibilityLabel("أخفِ " + block.title).accessibilityIdentifier("bahw-hide-" + block.rawValue)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if arranging {
                    Menu {
                        ForEach(BahwBlockSize.allCases, id: \.self) { option in
                            Button { update { $0.sizes[block.rawValue] = option.rawValue } } label: { Label(sizeTitle(option), systemImage: option == size ? "checkmark" : "square") }
                        }
                    } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.bold()).frame(width: 30, height: 30).foregroundStyle(theme.onAccent).background(theme.accentFill, in: .circle) }
                        .frame(width: 44, height: 44).accessibilityLabel("حجم " + block.title).accessibilityIdentifier("bahw-size-" + block.rawValue)
                }
            }
            .contentShape(.rect(cornerRadius: 22))
            .highPriorityGesture(LongPressGesture(minimumDuration: 0.52).onEnded { _ in withAnimation(.snappy) { arranging = true } })
            .dropDestination(for: String.self) { items, _ in
                guard arranging, let moved = items.first, moved != block.rawValue else { return false }
                update { value in
                    guard let from = value.blocks.firstIndex(of: moved) else { return }
                    value.blocks.remove(at: from)
                    value.blocks.insert(moved, at: value.blocks.firstIndex(of: block.rawValue) ?? value.blocks.endIndex)
                }
                reorders &+= 1
                return true
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "افتح") { open(block) }
            .accessibilityIdentifier("bahw-block-" + block.rawValue)
    }
    private func open(_ block: BahwBlock) {
        guard !arranging else { return }
        // The first touch on hidden money shows it for four seconds; a touch while it shows opens the room.
        if block == .mal, session.bool("core.hideMoneyUntilTouch"), !moneyRevealed {
            withAnimation(.easeOut(duration: 0.2)) { moneyRevealed = true }
            moneyRevealID &+= 1
            return
        }
        session.requestOpen(block)
    }
    private func sizeTitle(_ size: BahwBlockSize) -> String {
        switch size { case .icon: "أيقونة"; case .small: "صغيرة"; case .wide: "عريضة"; case .large: "كبيرة" }
    }
    /// Every layout change goes through settings, so it has undo and a reset like any setting.
    private func update(_ change: (inout BahwLayoutValue) -> Void) {
        var value = layout; change(&value)
        guard value != layout else { return }
        session.set(value.json, key: "bahw.layout")
    }
    private var drawer: some View {
        NavigationStack {
            List(layout.hiddenBuilt, id: \.self) { block in
                Button { update { $0.hidden.removeAll { $0 == block.rawValue } }; drawerOpen = layout.hiddenBuilt.count > 1 } label: { Label { Text(block.title) } icon: { MadarGlyph(block.symbol) } }
                    .accessibilityIdentifier("bahw-show-" + block.rawValue)
            }
            .scrollContentBackground(.hidden).background(theme.background)
            .navigationTitle("الأقسام المخفية").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("تمّ") { drawerOpen = false } } }
        }.environment(\.roomTheme, theme).tint(theme.accent)
    }
}

@MainActor enum BahwEntrance { static var played = false }

private struct BahwReturnPlanCard: View {
    let day: Int
    let digits: MadarNumberFormatter
    let theme: RoomTheme
    let openQuran: () -> Void
    let openHabits: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("أهلًا بك من جديد")
                    .font(MadarTypography.section())
                    .foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Text("اليوم \(digits.string(day)) من \(digits.string(3))")
                    .font(MadarTypography.caption())
                    .foregroundStyle(theme.secondaryInk)
                    .accessibilityIdentifier("bahw-return-day")
            }
            Text("نصف وردك، وعادة واحدة تكفي اليوم.")
                .font(MadarTypography.body())
                .foregroundStyle(theme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bahw-return-plan-copy")
            HStack(spacing: 10) {
                action("افتح القرآن", glyph: "MadarQuran", identifier: "bahw-return-quran", primary: true, action: openQuran)
                action("افتح العادات", glyph: "MadarHabits", identifier: "bahw-return-habits", primary: false, action: openHabits)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(theme.line, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bahw-return-plan")
    }

    private func action(_ title: String, glyph: String, identifier: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                MadarGlyph(glyph, size: 16)
                Text(title).font(MadarTypography.caption()).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(primary ? theme.onAccent : theme.accent)
            .background(primary ? theme.accentFill : .clear, in: .capsule)
            .overlay { Capsule().stroke(primary ? Color.clear : theme.line, lineWidth: 1) }
        }
        .buttonStyle(.madarPlain)
        .accessibilityIdentifier(identifier)
    }
}


private struct BahwSuggestionsView: View {
    @Bindable var session: AppSession
    @State private var suggestions: [BahwSuggestion] = []
    @State private var hasLoadedSuggestions = false
    @State private var habitCompletionsInFlight: Set<UUID> = []
    @Environment(\.roomTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFrontRoom) private var isFrontRoom
    /// Refresh at day and prayer transitions, or when room data changes.
    private var refreshKey: String {
        guard isFrontRoom else { return "behind" }
        let service = AppBahwService(session: session)
        return "\(session.prayerRevision)-\(service.suggestionHabitVersion)-\(session.string("bahw.smartPresence"))-\(service.today)-\(service.suggestionMomentKey)-\(service.prayerLocation().place)-\(session.protectedDataAuthorized)-\(session.maintenanceInProgress)"
    }
    /// «الآن» for the one step that leads; the following rows are «بعدها».
    private var visibleSuggestions: [BahwSuggestion] {
        let now = AppBahwService(session: session).now
        return suggestions.filter { suggestion in
            let inApp = session.bahwSuggestionSnoozes[suggestion.snoozeKey] ?? .distantPast
            let scheduled = session.bahwScheduledSuggestionReminders[suggestion.snoozeKey] ?? .distantPast
            return max(inApp, scheduled) <= now
        }
    }
    private var heading: String { visibleSuggestions.count > 1 ? "الآن، ثم بعدها" : "الآن" }
    private var nextSnooze: (id: String, until: Date)? {
        let combined = session.bahwSuggestionSnoozes.merging(session.bahwScheduledSuggestionReminders) { max($0, $1) }
        return combined.min { $0.value < $1.value }.map { (id: $0.key, until: $0.value) }
    }
    private var nextSnoozeTaskID: String {
        guard let nextSnooze else { return "none" }
        return nextSnooze.id + "|" + String(nextSnooze.until.timeIntervalSince1970)
    }
    var body: some View {
        VStack(spacing: 0) {
            if !visibleSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(heading).font(MadarTypography.section())
                    ForEach(Array(visibleSuggestions.enumerated()), id: \.element.id) { index, suggestion in
                        let lead = index == 0
                        if let action = suggestedHabitLog(for: suggestion) {
                            HStack(spacing: 8) {
                                suggestionButton(suggestion, lead: lead)
                                Button { record(action.row, delta: action.delta) } label: {
                                    Label("سجّل", systemImage: "plus")
                                        .font(MadarTypography.caption())
                                        .frame(minWidth: 72, minHeight: lead ? 72 : 52)
                                        .padding(.horizontal, 8)
                                        .foregroundStyle(theme.accent)
                                        .background(theme.surface, in: .rect(cornerRadius: lead ? 20 : 16))
                                }
                                .buttonStyle(.madarPressableTile)
                                .disabled(habitCompletionsInFlight.contains(action.row.id))
                                .accessibilityLabel(quickLogLabel(action.row, delta: action.delta))
                                .accessibilityHint("يسجّل العادة مع إمكانية التراجع")
                                .accessibilityIdentifier("bahw-suggestion-habit-log-" + action.row.id.uuidString)
                            }
                            .transition(suggestionTransition)
                        } else {
                            suggestionButton(suggestion, lead: lead)
                                .transition(suggestionTransition)
                        }
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("bahw-suggestions")
            }
        }.task(id: refreshKey) {
            await loadSuggestions()
        }
        .task(id: nextSnoozeTaskID) {
            guard let nextSnooze else { return }
            let delay = max(0, nextSnooze.until.timeIntervalSince(AppBahwService(session: session).now))
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard session.bahwSuggestionSnoozes[nextSnooze.id] == nextSnooze.until
                    || session.bahwScheduledSuggestionReminders[nextSnooze.id] == nextSnooze.until else { return }
            if session.bahwSuggestionSnoozes[nextSnooze.id] == nextSnooze.until { session.bahwSuggestionSnoozes[nextSnooze.id] = nil }
            if session.bahwScheduledSuggestionReminders[nextSnooze.id] == nextSnooze.until { session.bahwScheduledSuggestionReminders[nextSnooze.id] = nil }
            await loadSuggestions()
        }
    }
    @MainActor private func loadSuggestions() async {
        guard isFrontRoom else { return }
        let next = await AppBahwService(session: session).suggestions()
        guard !Task.isCancelled else { return }
        let now = AppBahwService(session: session).now
        let nextKeys = Set(next.map(\.snoozeKey))
        let pending = await RoomNotificationContent.pendingBahwSuggestionSnoozes(session: session, now: now)
        session.bahwScheduledSuggestionReminders = pending.filter { nextKeys.contains($0.key) }
        let expired = session.bahwSuggestionSnoozes.filter { $0.value <= now }.map(\.key)
        for id in expired { session.bahwSuggestionSnoozes[id] = nil }
        guard hasLoadedSuggestions else {
            hasLoadedSuggestions = true
            suggestions = next
            return
        }
        guard next.map(\.renderKey) != suggestions.map(\.renderKey) else { return }
        // The first reading arrives quietly. Later, the completed row fades and its successor settles into place.
        if reduceMotion {
            suggestions = next
        } else {
            withAnimation(MadarMotion.settle.animation) { suggestions = next }
        }
    }
    private var suggestionTransition: AnyTransition {
        reduceMotion ? .opacity.animation(MadarMotion.reduced) : .opacity
    }
    private func suggestionButton(_ suggestion: BahwSuggestion, lead: Bool) -> some View {
        Button { open(suggestion.destination) } label: {
            HStack(spacing: 12) {
                MadarGlyph(suggestion.symbol, size: lead ? 28 : 22).foregroundStyle(lead ? theme.onAccent : theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(suggestion.title).font(lead ? MadarTypography.section() : MadarTypography.body())
                    Text(suggestion.detail).font(MadarTypography.fine()).foregroundStyle(lead ? theme.onAccent.opacity(0.85) : theme.secondaryInk)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.left").font(.caption).foregroundStyle(lead ? theme.onAccent.opacity(0.85) : theme.secondaryInk)
            }.frame(maxWidth: .infinity, minHeight: lead ? 72 : 52, alignment: .leading).padding(12)
                .foregroundStyle(lead ? theme.onAccent : theme.ink)
                .background(lead ? theme.accentFill : theme.surface, in: .rect(cornerRadius: lead ? 22 : 18))
                // A new step taking the lead (the last one done) is greeted by one pass of light.
                .madarLightSweep(trigger: lead ? suggestion.id : "", cornerRadius: lead ? 22 : 18)
        }
        .buttonStyle(.madarPressableTile)
        .accessibilityIdentifier("bahw-suggestion-" + suggestion.id)
        .accessibilityHint(suggestion.id == "habit" ? "يفتح تفاصيل العادة؛ اضغط مطولًا لتأجيلها أو تذكيرك بها" : "يفتح هذا العنصر؛ اضغط مطولًا لتأجيله أو تذكيرك به")
        .contextMenu {
            Button("مو الآن", systemImage: "moon.zzz") {
                session.bahwSuggestionSnoozes[suggestion.snoozeKey] = AppBahwService(session: session).nextMadarDayStart()
            }
            Button("ذكّرني بعد ساعة", systemImage: "bell.badge") {
                scheduleReminder(for: suggestion)
            }
            .accessibilityIdentifier("bahw-suggestion-remind-hour-" + suggestion.id)
        }
    }

    private func scheduleReminder(for suggestion: BahwSuggestion) {
        Task { @MainActor in
            guard let coordinator = session.prayerNotifications else {
                session.errorMessage = "تعذّر الوصول إلى جدولة التذكيرات."
                return
            }
            do {
                switch try await coordinator.scheduleBahwSuggestionReminder(snoozeKey: suggestion.snoozeKey) {
                case .scheduled(let date):
                    session.bahwScheduledSuggestionReminders[suggestion.snoozeKey] = date
                case .remindersOff:
                    session.errorMessage = "تذكيرات هذا الجهاز متوقفة؛ لم يُجدول أي إشعار."
                case .permissionDenied:
                    session.errorMessage = "إشعارات مدار غير مسموحة؛ فعّلها من إعدادات الجهاز ليصلك التذكير."
                case .digestOnly:
                    session.errorMessage = "لم يُجدول تنبيه الساعة؛ أُضيفت الخطوة إلى ملخص التذكيرات."
                case .quietHours:
                    session.errorMessage = "وقت التذكير ضمن ساعات الهدوء؛ لم يُجدول."
                case .dailyBudget:
                    session.errorMessage = "بلغت تذكيرات هذا اليوم حدها؛ لم يُجدول التنبيه."
                case .noLongerRelevant:
                    await loadSuggestions()
                case .unavailable:
                    session.errorMessage = "تعذّر جدولة التذكير الآن؛ بقيت الخطوة في البهو."
                }
            } catch {
                session.errorMessage = "تعذّر جدولة التذكير. \(madarUserMessage(error))"
            }
        }
    }
    private func suggestedHabitLog(for suggestion: BahwSuggestion) -> (row: MadarCommands.HabitReading, delta: Int)? {
        guard case .habit(let id) = suggestion.destination,
              let row = session.habitReadings(at: AppBahwService(session: session).now).first(where: { $0.id == id }),
              row.source == nil, !row.paused,
              let period = row.summary.current, period.target > 0,
              period.rule.measure != .abstain, period.rule.measure != .health,
              !period.met else { return nil }
        return (row, HabitTapAmount.amount(id: row.id, rule: period.rule))
    }
    private func quickLogLabel(_ row: MadarCommands.HabitReading, delta: Int) -> String {
        guard let period = row.summary.current else { return "سجّل " + row.name }
        if period.rule.measure == .duration {
            return "أضف " + habitUnitCount(delta, period.rule.unit ?? "minutes", AppBahwService(session: session).digits) + " إلى " + row.name
        }
        if let unit = period.rule.unit {
            return "أضف " + habitUnitCount(delta, unit, AppBahwService(session: session).digits) + " إلى " + row.name
        }
        return "أتمم " + row.name
    }
    private func record(_ row: MadarCommands.HabitReading, delta: Int) {
        guard !habitCompletionsInFlight.contains(row.id), let period = row.summary.current else { return }
        habitCompletionsInFlight.insert(row.id)
        Task {
            defer { habitCompletionsInFlight.remove(row.id) }
            do {
                try await session.executeDiaryCommand("habit.complete", payload: [
                    "id": .string(row.id.uuidString),
                    "delta": .number(Double(delta)),
                    "periodKey": .string(period.key)
                ])
            } catch {
                try? session.reload(domains: .habits)
                session.errorMessage = madarUserMessage(error)
            }
        }
    }
    private func open(_ destination: BahwSuggestion.Destination) {
        switch destination {
        case .habits:
            session.selectedTab = "habits"
        case .habit(let id): session.habitRouteID = id; session.habitsOpen = true
        case .quran(let route):
            // Batch 3: the step opens the session itself (madar://quran/session/hifz|review|drill) when the Quran room has one ready.
            if let route, route.contains("/session/"), let url = URL(string: route) { session.open(url) } else { session.selectedTab = "quran" }
        case .diary:
            if let url = URL(string: "madar://notes/write") { session.open(url) }
        case .obligation(let due):
#if DEBUG
            AppBahwService(session: session).deleteSyntheticObligationForUITestIfRequested(due)
#endif
            session.moneyObligationRequest = MoneyObligationRouteRequest(due: due)
            session.selectedTab = "money"
        case .moneyMessages:
            if AppBahwService(session: session).attention().moneyCount > 0 { session.messagesPopupRequest += 1 } else { session.open(URL(string: "madar://mal/messages")!) }
        // The suggestion names a book, so it opens that book (a stale id falls back to the room's own alert).
        case .mihbara(let book): if let book { session.openSpotlightBook(book) } else { session.selectedTab = "mihbara" }
        }
    }
}
