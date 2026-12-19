import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import MadarCore
import MadarDesign
import MadarData

enum DiaryType {
    static let title = Font.custom("thmanyahserifdisplay-Bold", size: 28, relativeTo: .largeTitle)
    static let heading = Font.custom("thmanyahserifdisplay-Bold", size: 21, relativeTo: .title2)
    static let writing = Font.custom("thmanyahseriftext-Regular", size: 19, relativeTo: .body)
    static let label = Font.custom("thmanyahsans-Regular", size: 12, relativeTo: .caption)
}
struct DiaryRoomView: View {
    @Bindable var app: AppSession
    @Environment(\.roomTheme) private var outerTheme
    var body: some View {
        DiaryLaunchView(app: app)
        .environment(\.roomTheme, RoomTheme(room: "notes", dark: outerTheme.dark, calmPaper: app.string("core.roomIdentity") == "calmPaper"))
    }
}
private struct DiaryRootDraftBlocking: ViewModifier {
    @Bindable var app: AppSession
    let isBlocking: Bool
    @State private var blockerID = UUID()
    func body(content: Content) -> some View {
        content
            .onChange(of: isBlocking, initial: true) { _, blocked in app.setDiaryRootDraftBlocker(blockerID, active: blocked) }
            .onDisappear { app.setDiaryRootDraftBlocker(blockerID, active: false) }
    }
}
extension View {
    func diaryRootDraftBlocking(_ app: AppSession, isBlocking: Bool = true) -> some View {
        modifier(DiaryRootDraftBlocking(app: app, isBlocking: isBlocking))
    }
}
/// Owner, 4 Dec 2026: the diary home is for looking back: the past days, a little of this month and one memory. Today's page is not on
/// the home; it waits in a small window docked above the tab bar, and a tap pushes it (with the back arrow) with the cursor in its field.
struct DiaryHomeView: View {
    @Bindable var app: AppSession
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.roomVisit) private var roomVisit
    @Environment(\.isFrontRoom) private var isFrontRoom
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 128
    @ScaledMetric(relativeTo: .body) private var tileHeight: CGFloat = 168
    @State private var roomWidth: CGFloat = 0
    /// The docked window steps aside while a keyboard is up.
    @State private var keyboardUp = false
    /// The sections fade up once, when the home's data first arrives.
    @State private var shown = false
    /// iPad (and a wide Mac window): the days run across the whole width, the month and the memory stand side by side under them, not a stretched phone column.
    private var wide: Bool { isPadWide(sizeClass) && roomWidth >= 760 }
    private var rootToday: Bool { rootEnabled && snapshot != nil && failure == nil }
    /// The today-page suites drive the page the docked window opens, as the room's root (`MADAR_UI_DIARY_ROOT=1`): same page, same composer.
    private var rootEnabled: Bool {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["MADAR_UI_STORE_ID"] != nil, environment["MADAR_UI_DIARY_ROOT"] == "1" { return true }
#endif
        return false
    }
    private struct RootParams { var entryID: UUID?; var routeID: UUID?; var focus = false; var prompt: String?; var expand = false; var preset: String?; var launch: DiaryComposerLaunch.Kind?; var token = UUID(); var returnToTodayToken = UUID() }
    @State private var rootParams = RootParams()
    @State private var snapshot: DiaryHomeSnapshot?
    @State private var lookback: DiaryHomeLookback?
    @State private var customizing = false
    @State private var archiveOpen = false
    @State private var searchOpen = false
    @State private var queuedDiaryRoute: Route?
    @State private var reader: GregorianDay?
    /// Set by the docked window: the day page opens with the cursor already in its one writing field.
    @State private var focusReaderComposer = false
    @State private var readerPrompt: String?
    @State private var readerPreset: String?
    @State private var readerExpandComposer = false
    @State private var readerLaunch: DiaryComposerLaunch.Kind?
    @State private var pendingDiaryRootRequestID: UUID?
    @State private var readerEntryID: UUID?
    @State private var routedHubTab: String?
    /// The home calendar's month name opens the archive at that month (owner, 10 Dec 2026).
    @State private var routedHubYear: Int?
    @State private var routedHubMonth: Int?
    /// «كل السنين»: the memory shows three years, then every year when asked.
    @State private var allMemoryYears = false
    @State private var returnToTodayAfterHubDismiss = false
    @State private var routedLetterID: UUID?
    @State private var routedLetterRequestID: UUID?
    @State private var routedSearchQuery: String?
    @State private var routedSearchRequestID: UUID?
    @State private var readerEntryRouteID: UUID?
    @State private var failure: String?
#if DEBUG
    @State private var injectedReadFailure = false
#endif
    @State private var refreshGeneration = 0
    /// A backup (the first automatic one runs at launch) holds the diary's reads; the page waits for it instead of showing an error.
    @State private var refreshAfterMaintenance = false
    private var service: AppDiaryService { AppDiaryService(app: app) }
    private func rootDayView(_ snapshot: DiaryHomeSnapshot) -> some View {
        DiaryDayView(app: app, day: snapshot.today, initialEntryID: rootParams.entryID, initialEntryRouteID: rootParams.routeID,
                     embeddedInNavigationStack: true, focusComposerOnOpen: rootParams.focus, prompt: rootParams.prompt,
                     expandComposerOnOpen: rootParams.expand,
                     onCustomize: { customizing = true }, writeDayPreset: rootParams.preset,
                     rootReturnToTodayToken: rootParams.returnToTodayToken, launch: rootParams.launch)
            .task(id: rootParams.token) { if rootParams.preset != nil { guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }; rootParams.preset = nil } }
            .id(rootParams.token).environment(\.roomTheme, theme)
    }
    var body: some View {
        Group {
            if rootToday, let snapshot {
                rootDayView(snapshot)
            } else if rootEnabled && snapshot == nil && failure == nil {
                ProgressView("تُفتح صفحتك…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                front
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { roomWidth = $0 }
        .background(theme.background).foregroundStyle(theme.ink)
        .scrollDismissesKeyboard(.interactively)
        .toolbarVisibility(rootToday ? .visible : .hidden, for: .navigationBar)
        .task(id: [isFrontRoom ? app.prayerRevision : -1, roomVisit]) {
            guard isFrontRoom else { return }
            await refresh()
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            if environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
               environment["MADAR_UI_DIARY_HOME_READ_FAILURE_AFTER_FIRST"] == "1" {
                await refresh()
            }
            #endif
        }
        .task(id: isFrontRoom) {
            guard isFrontRoom else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                guard isFrontRoom, !Task.isCancelled else { break }
                if let previous = snapshot?.today, let current = try? await service.currentDayOffMain(), current != previous {
                    try? await service.prepareClosedDay(previous)
                    await refresh()
                }
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        #endif
        .fullScreenCover(isPresented: $searchOpen, onDismiss: { routedSearchQuery = nil; routedSearchRequestID = nil; applyPendingDiaryRootIfReady() }) { DiarySearchView(app: app, initialQuery: routedSearchQuery, initialQueryRequestID: routedSearchRequestID, onReturnToToday: { returnRootToToday() }).environment(\.roomTheme, theme) }
        .fullScreenCover(isPresented: $archiveOpen, onDismiss: {
            clearHubRoute()
            if returnToTodayAfterHubDismiss {
                returnToTodayAfterHubDismiss = false
                returnRootToToday()
            }
            applyPendingDiaryRootIfReady()
        }) {
            DiaryHubView(app: app, initialTab: routedHubTab, initialLetterID: routedLetterID,
                initialLetterRequestID: routedLetterRequestID, initialYear: routedHubYear, initialMonth: routedHubMonth,
                onReturnToToday: { returnToTodayAfterHubDismiss = true })
                .environment(\.roomTheme, theme).madarSheetErrorAlert(app)
        }
        .sheet(isPresented: $customizing, onDismiss: { Task { await refresh() }; applyPendingDiaryRootIfReady() }) { DiaryCustomizeView(app: app).environment(\.roomTheme, theme).madarSheetErrorAlert(app) }
        .navigationDestination(item: $reader) { day in
            DiaryDayView(app: app, day: day, initialEntryID: readerEntryID, initialEntryRouteID: readerEntryRouteID, embeddedInNavigationStack: true, focusComposerOnOpen: focusReaderComposer, prompt: readerPrompt, expandComposerOnOpen: readerExpandComposer, onReturnToToday: { returnRootToToday() }, writeDayPreset: readerPreset, launch: readerLaunch)
                .id(day).environment(\.roomTheme, theme).madarSheetErrorAlert(app).toolbarVisibility(.visible, for: .navigationBar)
                .hidesRoomAccessory(app, id: "diary-day-destination")
                .task { if readerPreset != nil { guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }; readerPreset = nil } }
        }
        .onChange(of: rootToday) { _, on in
            if on {
                // A route that arrived before the first load pushed nothing yet to show: hand it to the root instead of a second copy of today.
                if let r = reader, r == snapshot?.today {
                    rootParams = RootParams(entryID: readerEntryID, routeID: readerEntryRouteID, focus: focusReaderComposer, prompt: readerPrompt, expand: readerExpandComposer, preset: readerPreset, launch: readerLaunch)
                    reader = nil
                }
            } else {
                // A recreated root page must not replay an old request.
                rootParams.focus = false; rootParams.preset = nil; rootParams.prompt = nil; rootParams.entryID = nil; rootParams.routeID = nil; rootParams.expand = false; rootParams.launch = nil
            }
        }
        .onChange(of: reader) { old, new in
            if rootToday, let new, new == snapshot?.today {
                // Today is the root page: the same request (entry, prompt, cursor) is handed to it instead of pushing a second copy.
                rootParams = RootParams(entryID: readerEntryID, routeID: readerEntryRouteID, focus: focusReaderComposer, prompt: readerPrompt, expand: readerExpandComposer, preset: readerPreset, launch: readerLaunch)
                reader = nil
                return
            }
            if old != nil, new == nil {
                readerEntryID = nil; readerEntryRouteID = nil; focusReaderComposer = false; readerPrompt = nil; readerPreset = nil; readerExpandComposer = false; readerLaunch = nil
                applyPendingDiaryRootIfReady()
            }
        }
        .onChange(of: app.diaryRoute, initial: true) { _, route in
            guard let route else { return }; app.diaryRoute = nil
            if !app.diaryRootDraftBlockers.isEmpty {
                queuedDiaryRoute = route
                return
            }
            openDiaryRoute(route)
        }
        .onChange(of: app.diaryRootRequestID, initial: true) { _, requestID in
            guard let requestID else { pendingDiaryRootRequestID = nil; return }
            pendingDiaryRootRequestID = requestID
            applyPendingDiaryRootIfReady()
        }
        .onChange(of: app.maintenanceInProgress) { _, busy in
            guard !busy, refreshAfterMaintenance else { return }
            refreshAfterMaintenance = false
            Task { await refresh() }
        }
        .onChange(of: app.diaryRootDraftBlockers) { _, _ in
            applyPendingDiaryRootIfReady()
            applyQueuedDiaryRouteIfReady()
        }
        .onChange(of: app.searchRoute, initial: true) { _, route in
            guard let route, route.parameters["room"] == nil || route.parameters["room"] == "notes" else { return }
            app.searchRoute = nil
            routedSearchQuery = route.parameters["q"] ?? ""
            routedSearchRequestID = UUID()
            searchOpen = true
        }
    }

    // MARK: The home

    private var front: some View {
        let gutter: CGFloat = wide ? 28 : 16
        let column: CGFloat = !isPadWide(sizeClass) ? .infinity : wide ? 1120 : 720
        return VStack(spacing: 0) {
            header.padding(.horizontal, gutter).padding(.top, 8)
                .frame(maxWidth: column).frame(maxWidth: .infinity)
            ScrollView {
                Group {
                    if let snapshot, let lookback { home(snapshot, lookback) }
                    else if let failure {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(failure).font(DiaryType.writing)
                            Button { Task { await refresh(retrying: true) } } label: { Text("حاول مرة أخرى").frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("diary-home-retry")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    else { ProgressView("تُفتح صفحتك…").frame(maxWidth: .infinity).padding(.top, 48) }
                }
                .padding(.horizontal, gutter).padding(.top, 6).padding(.bottom, 24)
                .frame(maxWidth: column).frame(maxWidth: .infinity)
            }
            // The docked window takes its room from the scroll view's own safe area, so the last line of the page clears it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let snapshot, !keyboardUp {
                    DiaryTodayDock(labels: app.dateLabels(snapshot.today, first: app.diaryFirstCalendar, compact: true, weekday: true),
                                   state: dockState(snapshot.todayPage), open: { writeToday(snapshot.today) },
                                   voice: { writeToday(snapshot.today, launch: .voice) }, photo: { writeToday(snapshot.today, launch: .photo) })
                        .frame(maxWidth: isPadWide(sizeClass) ? 560 : .infinity)
                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
                        .frame(maxWidth: .infinity)
                        .background {
                            // Lines scrolling under the window fade into the paper instead of showing round its edges.
                            LinearGradient(colors: [theme.background.opacity(0), theme.background.opacity(0.92), theme.background],
                                           startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: keyboardUp)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: snapshot == nil)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("المذكرات").font(DiaryType.title).accessibilityAddTraits(.isHeader).accessibilityIdentifier("diary-home-title")
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { searchOpen = true } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle) }
                .buttonStyle(.madarPlain).accessibilityLabel("ابحث في مذكراتك").accessibilityIdentifier("diary-search")
            Menu {
                Button { openArchive(tab: "timeline") } label: { Label("كل الأيام السابقة", systemImage: "calendar") }.accessibilityIdentifier("diary-days")
                Button { openArchive(tab: "letters") } label: { Label("الرسائل", systemImage: "envelope") }.accessibilityIdentifier("diary-home-letters")
                Divider()
                Button { customizing = true } label: { Label("خصّص المذكرات", systemImage: "slider.horizontal.3") }.accessibilityIdentifier("diary-customize")
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(theme.ink).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
            }
            .accessibilityLabel("المزيد").accessibilityIdentifier("diary-home-more")
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func home(_ snapshot: DiaryHomeSnapshot, _ lookback: DiaryHomeLookback) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            if wide {
                // iPad: the days run across the whole width as one row; the month and the memory stand side by side under it.
                pastDays(lookback).madarEntrance(order: 1, shown: shown)
                HStack(alignment: .top, spacing: 48) {
                    thisMonth(lookback).frame(maxWidth: 500, alignment: .leading)
                    memory(snapshot).frame(maxWidth: .infinity, alignment: .leading)
                }.madarEntrance(order: 2, shown: shown)
            } else {
                // Owner, 10 Dec 2026 («البيت الحالي محسّن»): the years of this date first, then the past days, then the calendar.
                memory(snapshot).madarEntrance(order: 1, shown: shown)
                pastDays(lookback).madarEntrance(order: 2, shown: shown)
                thisMonth(lookback).madarEntrance(order: 3, shown: shown)
            }
        }
        .onAppear { shown = true }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.custom("thmanyahsans-Bold", size: 14, relativeTo: .subheadline)).foregroundStyle(theme.secondaryInk)
            .accessibilityAddTraits(.isHeader)
    }

    /// «الأيام الماضية»: yesterday at the start edge, older days further along; a day with nothing saved is still there, faint.
    private func pastDays(_ lookback: DiaryHomeLookback) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("الأيام الماضية")
            if !lookback.days.contains(where: \.written) {
                // Two quiet weeks (or a new diary): one line instead of fourteen empty tiles.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(lookback.hasOlderWriting ? "لم تكتب في الأسبوعين الماضيين." : "أيامك الماضية تظهر هنا بعد أن تكتب.")
                        .font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity, alignment: .leading)
                    if lookback.hasOlderWriting {
                        Button { openArchive(tab: "timeline") } label: {
                            Text("كل الأيام").font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-strip-all")
                    }
                }
            } else if typeSize.isAccessibilitySize {
                pastDaysList(lookback)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(lookback.days) { item in tile(item) }
                        DiaryAllDaysTile(width: tileWidth, height: tileHeight) { openArchive(tab: "timeline") }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, wide ? 28 : 16, for: .scrollContent)
                .padding(.horizontal, wide ? -28 : -16)
                .accessibilityIdentifier("diary-strip")
            }
        }
        .madarTourAnchor(.diaryBrowse)
    }
    private func tile(_ item: DiaryLookbackDay) -> some View {
        DiaryDayTile(item: item, labels: app.dateLabels(item.day, first: app.diaryFirstCalendar, compact: true, weekday: true),
                     width: tileWidth, height: tileHeight) { open(item.day) }
    }
    /// From AX1 up the strip becomes a list: the date in both calendars and the day's words.
    private func pastDaysList(_ lookback: DiaryHomeLookback) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lookback.days) { item in
                Button { open(item.day) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        MadarDateLabel(app.dateLabels(item.day, first: app.diaryFirstCalendar, weekday: true), primaryFont: DiaryType.label, secondaryFont: MadarTypography.fine())
                        Text(item.written ? (item.excerpt ?? "") : "لم تكتب")
                            .font(item.written ? DiaryType.writing : DiaryType.label)
                            .foregroundStyle(item.written ? theme.ink : theme.color("ink3Text"))
                            .multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-strip-day-" + item.day.description)
                Divider().overlay(theme.line)
            }
            Button { openArchive(tab: "timeline") } label: {
                Text("كل الأيام").font(DiaryType.label).foregroundStyle(theme.accent).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-strip-all")
        }
    }

    /// The calendar (owner, 10 Dec 2026): this month with its figures, and arrows to any month of any year.
    private func thisMonth(_ lookback: DiaryHomeLookback) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("التقويم")
            DiaryHomeMonthBrowser(app: app, lookback: lookback, open: { day in open(day) }, openArchive: { year, month in
                routedHubTab = "calendar"; routedHubYear = year; routedHubMonth = month; archiveOpen = true
            })
        }
    }

    /// «في مثل هذا اليوم» (owner, 10 Dec 2026: «كل السنين مرصوصة»): every earlier year with this date, newest first.
    /// Three show at once; «كل السنين» lays out the rest in place. None, no section.
    @ViewBuilder private func memory(_ snapshot: DiaryHomeSnapshot) -> some View {
        let pages = yearPages(snapshot)
        if !hidden("memory"), !pages.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    sectionTitle("في مثل هذا اليوم")
                    Spacer()
                    if pages.count > 3 {
                        Button { withAnimation(.snappy) { allMemoryYears.toggle() } } label: {
                            Text(allMemoryYears ? "أقل" : "كل السنين (" + service.digits.string(pages.count) + ")")
                                .font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-memory-all")
                    }
                }
                ForEach(allMemoryYears ? pages : Array(pages.prefix(3)), id: \.id) { page in
                    memoryCard(page, snapshot: snapshot, isHero: page.id == pages.first?.id)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    /// The memory's hero: its first photo, else its first video (the poster and its duration). Days with only a video or a recording still have one.
    private func heroMedia(_ page: DiaryDisplayDay) -> DiaryDisplayMedia? {
        page.media.first { $0.kind == "photo" && !$0.data.isEmpty } ?? page.media.first { $0.kind == "video" && $0.fileURL != nil }
    }
    @ViewBuilder private func heroView(_ media: DiaryDisplayMedia, page: DiaryDisplayDay) -> some View {
        if media.kind == "video" {
            DiaryVideoTile(media: media) { open(page.day) }
        } else {
            Color.clear.aspectRatio(16 / 10, contentMode: .fit).frame(maxWidth: .infinity)
                .overlay { DiaryDataThumbnail(data: media.data, maxPixel: 900) { image in image.resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
        }
    }
    /// One memory: the first one (`isHero`) opens with its hero picture; the others stay the compact row.
    private func memoryCard(_ page: DiaryDisplayDay, snapshot: DiaryHomeSnapshot, isHero: Bool = false) -> some View {
        Button { open(page.day) } label: {
            VStack(alignment: .leading, spacing: 10) {
                if isHero, let media = heroMedia(page) { heroView(media, page: page) }
                else if isHero, let cover = page.photo {
                    // Owner 19 Dec 2026: the first memory opens with its picture even when only the day's cover has bytes here,
                    // instead of the same photo twice (a corner thumbnail and a strip tile).
                    Color.clear.aspectRatio(16 / 10, contentMode: .fit).frame(maxWidth: .infinity)
                        .overlay { DiaryDataThumbnail(data: cover, maxPixel: 900) { image in image.resizable().scaledToFill() } }
                        .clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
                }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(service.yearsAgo(page.day, from: snapshot.today, hijri: snapshot.selection.match == .hijri))
                        .font(.custom("thmanyahsans-Bold", size: 13, relativeTo: .footnote)).foregroundStyle(theme.accent)
                    if let words = excerpt(page) {
                        Text(words).font(DiaryType.writing).lineSpacing(4).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    } else if case let shown = page.media.filter({ $0.kind != "missing" && $0.kind != "unavailable" }), !shown.isEmpty,
                              !(isHero && (heroMedia(page) != nil || page.photo != nil)) {
                        // The hero already shows its pictures; naming them again («صورتان في هذه الصفحة») only repeats it.
                        // A media-only memory names what the day holds (a photo, a recording, a video) instead of an empty card.
                        Text(service.attachmentSummary(shown)).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    }
                    // Owner, 13 Dec 2026: a memory shows what it has. A missing photo is named only in its own place on the day's page and in
                    // «استكمال المرفقات», never as a warning on every memory.
                    MadarDateLabel(app.dateLabels(page.day, first: app.diaryFirstCalendar), primaryFont: DiaryType.label, secondaryFont: MadarTypography.fine())
                        .foregroundStyle(theme.color("ink3Text"))
                    // «منذ ذاك اليوم» (owner, 17 Dec 2026): what changed since that day, from the metrics the owner chose in «خصّص».
                    if !hidden("sinceThatDay") { DiarySinceRows(service: service, day: page.day) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let data = page.photo, !typeSize.isAccessibilitySize, !isHero, memoryPhotos(page, isHero: isHero).count < 2 {
                    DiaryDataThumbnail(data: data, maxPixel: 240) { image in
                        image.resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 12))
                    }.id(page.photoID?.uuidString ?? page.id).frame(width: 72, height: 72).accessibilityHidden(true)
                }
            }
                // Owner, 18 Dec 2026: a memory shows its photos, not one small corner of them.
                if case let photos = memoryPhotos(page, isHero: isHero), photos.count >= 2 || (isHero && !photos.isEmpty && heroShown(page)) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(photos) { media in
                                DiaryDataThumbnail(data: media.data, maxPixel: 360) { image in image.resizable().scaledToFill() }
                                    .frame(width: 96, height: 96).clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
                            }
                        }
                    }.scrollClipDisabled().accessibilityElement().accessibilityLabel(service.attachmentSummary(photos))
                        .accessibilityIdentifier("diary-memory-photos-" + page.day.description)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(theme.line) }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.madarPressableTile)
        .accessibilityIdentifier("diary-year-" + page.day.description)
    }
    /// The memory's photos with bytes on this device, the hero's own photo left out (it already shows large), at most six.
    private func heroShown(_ page: DiaryDisplayDay) -> Bool { heroMedia(page) != nil || page.photo != nil }
    private func memoryPhotos(_ page: DiaryDisplayDay, isHero: Bool) -> [DiaryDisplayMedia] {
        let hero = isHero ? heroMedia(page)?.id ?? page.photoID : nil
        var photos = page.media.filter { $0.kind == "photo" && !$0.data.isEmpty && $0.id != hero }
        if photos.isEmpty, !isHero, let cover = page.photoID, let data = page.photo {
            photos = [DiaryDisplayMedia(id: cover, entryID: "", kind: "photo", contentType: "image/jpeg", data: data, duration: nil)]
        }
        return Array(photos.prefix(6))
    }
    /// Only the same date in earlier years, newest first; a year with neither words nor a photo is skipped.
    private func yearPages(_ snapshot: DiaryHomeSnapshot) -> [DiaryDisplayDay] {
        let exact = snapshot.selection.match == .gregorian || snapshot.selection.match == .hijri
        return !exact ? [] : snapshot.selection.days.compactMap { day in snapshot.days.first { $0.day == day } }
            .filter { $0.day < snapshot.today }
            // Owner, 18 Dec 2026: a year with photos is a memory even when they are still in the shared iCloud copy.
            .filter { $0.hasSavedContent || $0.media.contains { $0.contentType == "photo" && $0.availability == "waitingForCloud" } }
    }
    /// The owner's own words first; a room's line only when nothing was written that day.
    private func excerpt(_ page: DiaryDisplayDay) -> String? {
        let roomKinds: Set<String> = ["quran", "mal", "mihbara", "habits", "salah"]
        let lines = page.lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let line = lines.first(where: { $0.kind == "normal" || $0.kind == "late" }) ?? lines.first(where: { !roomKinds.contains($0.kind) }) else { return nil }
        return line.markdown == true ? DayOneMarkdown.plain(line.text) : line.text
    }

    /// What today's page already holds, in one line under its date: «لم تكتب بعد», or how many lines and when the last one was.
    private func dockState(_ page: DiaryDisplayDay) -> String {
        let own = page.lines.filter { ($0.kind == "normal" || $0.kind == "late") && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let last = own.max(by: { $0.at < $1.at }) else {
            let media = page.media.filter { $0.kind != "missing" && $0.kind != "unavailable" }
            return media.isEmpty ? "لم تكتب بعد" : service.attachmentSummary(media)
        }
        let time = service.time(last.at, zone: last.tzID), count = own.count
        switch count {
        case 1: return "كتبت سطرًا واحدًا، " + time
        case 2: return "كتبت سطرين، آخرهما " + time
        default: return "كتبت " + service.digits.string(count) + ((3...10).contains(count % 100) ? " أسطر" : " سطرًا") + "، آخرها " + time
        }
    }

    // MARK: Opening pages and routes

    /// A past day, the month or the memory: the day's page is pushed to read (and to note in its margin).
    private func open(_ day: GregorianDay) {
        readerEntryID = nil; readerEntryRouteID = nil
        reader = day
    }
    /// One place to write: today's page, with its field focused. The full page (camera, files, formatting) is one tap from there.
    private func writeToday(_ day: GregorianDay, prompt: String? = nil, expand: Bool = false, preset: String? = nil, launch: DiaryComposerLaunch.Kind? = nil) {
        readerPreset = preset
        readerLaunch = launch
        readerPrompt = prompt
        readerExpandComposer = expand
        focusReaderComposer = launch == nil
        reader = day
    }
    private func clearHubRoute() { routedHubTab = nil; routedHubYear = nil; routedHubMonth = nil; routedLetterID = nil; routedLetterRequestID = nil }
    /// «العودة إلى اليوم» from a past page: the root page when today is the root (test harness), otherwise today's page itself, pushed.
    private func returnRootToToday() {
        if rootToday {
            reader = nil
            rootParams.returnToTodayToken = UUID()
        } else if let today = snapshot?.today {
            readerEntryID = nil; readerEntryRouteID = nil; focusReaderComposer = true; readerPrompt = nil; readerPreset = nil; readerExpandComposer = false; readerLaunch = nil
            reader = today
        } else {
            reader = nil
        }
    }
    private func openArchive(tab: String) {
        routedHubTab = tab
        archiveOpen = true
    }
    private func applyQueuedDiaryRouteIfReady() {
        guard pendingDiaryRootRequestID == nil,
              app.diaryRootDraftBlockers.isEmpty, let route = queuedDiaryRoute else { return }
        queuedDiaryRoute = nil
        openDiaryRoute(route)
    }
    private func openDiaryRoute(_ route: Route) {
        if route.path.first == "write", route.path.count == 1 {
            let day = route.parameters["day"] ?? "today"
            // Today is written on today's page, with the composer already grown. «أمس» pushes yesterday's own page with the cursor in it
            // (owner, 4 Dec 2026); the root harness keeps the old shape: today's composer started on that day.
            if let today = try? service.currentDay() {
                // Owner, 13 Dec: a past page takes no new photos or voice, and its writing dock is today-only, so «أمس» opens the page
                // without asking for a cursor that the page cannot show.
                if day == "yesterday", !rootToday { readerPreset = nil; readerPrompt = nil; readerExpandComposer = false; focusReaderComposer = false; readerEntryID = nil; readerEntryRouteID = nil; reader = today.adding(days: -1) }
                else { writeToday(today, expand: true, preset: day == "today" ? nil : day) }
            }
        }
        else if route.path.first == "day", let key = route.path.last, let day = try? GregorianDay(key) {
            readerEntryID = nil; readerEntryRouteID = nil; reader = day
        }
        else if route.path.first == "entry", route.path.count == 2, let rawID = route.path.last, let id = UUID(uuidString: rawID) {
            do {
                guard let day = try service.entryDay(id) else { app.errorMessage = "هذا السطر لم يعد موجودًا في مذكراتك."; return }
                readerEntryID = id; readerEntryRouteID = UUID(); reader = day
            } catch { app.errorMessage = madarUserMessage(error) }
        }
        else if route.path.first == "letters" { routedHubTab = "letters"; archiveOpen = true }
        else if route.path.first == "letter", route.path.count == 2, let rawID = route.path.last, let id = UUID(uuidString: rawID) {
            routedHubTab = "letters"; routedLetterID = id; routedLetterRequestID = UUID(); archiveOpen = true
        }
        else if route.path.first == "project", route.path.count == 2, let rawID = route.path.last, let id = UUID(uuidString: rawID) {
            _ = id // Projects left the app (owner, 5 Nov 2026); an old link opens the diary itself.
        }
        else if route.path.first == "today" { readerEntryID = nil; readerEntryRouteID = nil; reader = try? service.currentDay() }
    }
    private func applyPendingDiaryRootIfReady() {
        guard let requestID = pendingDiaryRootRequestID,
              app.diaryRootRequestID == requestID,
              app.diaryRootDraftBlockers.isEmpty else { return }
        pendingDiaryRootRequestID = nil
        app.diaryRootRequestID = nil
        queuedDiaryRoute = nil
        searchOpen = false
        archiveOpen = false
        customizing = false
        reader = nil
        readerEntryID = nil
        readerEntryRouteID = nil
        clearHubRoute()
        rootParams.returnToTodayToken = UUID()
    }
    private func hidden(_ block: String) -> Bool { app.values["notes.layout"]?.object?["hidden"]?.array?.contains(.string(block)) == true }

    // MARK: Reading

    private func refresh(retrying: Bool = false) async {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        let inject = environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil
            && environment["MADAR_UI_DIARY_HOME_READ_FAILURE_AFTER_FIRST"] == "1"
        if inject, injectedReadFailure, !retrying { return }
#endif
        guard !Task.isCancelled else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        do {
#if DEBUG
            if inject {
                if injectedReadFailure {
                    guard retrying else { return }
                } else if snapshot != nil {
                    injectedReadFailure = true
                    throw CocoaError(.fileReadUnknown)
                }
            }
#endif
            var value = try await service.homeOffMain()
            let displayed = value.selection.days
            let changed = try await service.prepareClosedDays(Set(displayed))
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            if changed {
                value = try await service.homeOffMain()
                guard generation == refreshGeneration, !Task.isCancelled else { return }
            }
            let look = try await service.homeLookbackOffMain(today: value.today)
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            snapshot = value; lookback = look; failure = nil
        } catch BackupOperationError.busy where app.maintenanceInProgress {
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            refreshAfterMaintenance = true
        } catch {
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            snapshot = nil; lookback = nil
            failure = madarUserMessage(error)
        }
    }
}


/// The «since that day» lines under a memory: each chosen metric as «في صدرك: ٣ ← ٥ أوجه». Nothing shows when no metric has a reading.
private struct DiarySinceRows: View {
    let service: AppDiaryService
    let day: GregorianDay
    @Environment(\.roomTheme) private var theme
    @State private var rows: [(String, String)] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Text(row.0 + ": " + row.1).font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).multilineTextAlignment(.leading)
            }
        }.task(id: day) { rows = ((try? service.comparisons(since: day)) ?? []).filter { !$0.1.hasPrefix("لم يكن") && !$0.1.hasPrefix("لا تسجيل") } }
    }
}
