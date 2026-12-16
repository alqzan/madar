import SwiftUI
import ImageIO
import MadarCore
import MadarDesign

struct DiaryHubView: View {
    @Bindable var app: AppSession
    var initialTab: String? = nil
    var initialLetterID: UUID? = nil
    var initialLetterRequestID: UUID? = nil
    /// The home's month calendar opens the archive at the month it shows (owner, 10 Dec 2026).
    var initialYear: Int? = nil
    var initialMonth: Int? = nil
    var onReturnToToday: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var archive: DiaryArchiveSnapshot?
    @State private var contentPosition = ScrollPosition(edge: .top)
    @State private var year: Int?
    @State private var month: Int?
    @State private var tab = "calendar"
    /// The archive's way of looking (owner, 10 Dec 2026: «الثلاثة معًا»), remembered between visits. A view state, never data.
    @AppStorage("diary.archive.view") private var savedView = "calendar"
    @State private var railYear: Int?
    @State private var reader: GregorianDay?
    @State private var readerPhotoID: String?
    @State private var wallPhoto: WallPhotoStart?
    @State private var returnToRoomAfterReaderDismiss = false
    @State private var travelDays: Set<GregorianDay> = []
    @State private var searchOpen = false
    @State private var exportOpen = false
    @State private var bookOpen = false
    @State private var photoDaysOpen = false
    /// The day chosen in the photo-days sheet opens once that sheet is gone, so two sheets never swap in one frame.
    @State private var pendingPhotoDay: GregorianDay?
    @State private var failure: String?
    @State private var loadAttempt = 0
    @State private var injectedArchiveReadFailure = false
    @State private var initialRouteApplied = false
    /// The routed tab can reach the hub a moment after it opens (the cover first renders with none); a tab the person already chose is never taken back by it.
    @State private var tabChosenByPerson = false
    @State private var handledLetterRoute: UUID?
    /// Per-day counts and the written-day set, built once when the archive loads: twelve month tiles used to rebuild them on every redraw.
    @State private var dayCounts: [GregorianDay: Int] = [:]
    @State private var writtenDays: Set<GregorianDay> = []
    /// Each day's first photo, for the month sheet's thumbnails and the year grid's photo marks.
    @State private var photoByDay: [GregorianDay: UUID] = [:]
    @State private var aiComposerOpen = false
    @State private var aiAvailability: MadarAIAvailability = .checking
    private var service: AppDiaryService { .init(app: app) }
    private var grid: DiaryCalendarGrid { service.diaryCalendar }
    private var canReadDiary: Bool { app.protectedDataAuthorized }
    private var selectedYear: Int {
        year ?? archive.map { grid.parts($0.today).year ?? $0.today.year } ?? grid.parts(
            GregorianDay.containing(.now, in: app.activePlace.timeZone)
        ).year ?? Calendar.current.component(.year, from: .now)
    }
    /// The three ways of looking at the archive (owner, 10 Dec 2026). Letters keep their own route from the home's menu.
    private static let views = [("calendar", "السنين"), ("timeline", "الخط"), ("photos", "الصور")]
    private let tabs = [
        ("timeline", "الأيام"), ("calendar", "التقويم"), ("letters", "الرسائل"), ("photos", "الصور"),
        ("index", "السنوات"),
    ]
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(tab == "letters" ? "الرسائل" : "الأرشيف").font(DiaryType.title).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { tabChosenByPerson = true; withAnimation(.snappy) { tab = "letters" } } label: {
                            Label("الرسائل", systemImage: "envelope").font(DiaryType.label)
                                .foregroundStyle(tab == "letters" ? theme.secondaryInk : theme.accent)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.madarPlain).accessibilityAddTraits(tab == "letters" ? .isSelected : [])
                            .accessibilityIdentifier("diary-hub-letters")
                    }
                    archiveSegments
                }.padding(.horizontal, 18).padding(.bottom, 10)
                Divider().overlay(theme.line)
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !canReadDiary {
                            Text("تُتاح المذكرات عند فتح الجهاز.").font(DiaryType.writing)
                        } else if let archive {
                            switch tab {
                            case "calendar", "index": calendar(archive)
                            case "photos": photoWall(archive, proxy: proxy)
                            case "letters":
                                DiaryLettersPanel(
                                    app: app, initialLetterID: initialLetterID,
                                    initialLetterRequestID: initialLetterRequestID, handledRouteID: $handledLetterRoute)
                            case "timeline": lineView(archive)
                            default: EmptyView()
                            }
                        } else if let failure {
                            VStack(spacing: 12) {
                                Text(failure).font(DiaryType.heading).multilineTextAlignment(.center)
                                    .accessibilityIdentifier("diary-hub-error")
                                Button { loadAttempt += 1 } label: { Text("أعد المحاولة")
                                    .frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("diary-hub-retry")
                            }.frame(maxWidth: .infinity).padding(.vertical, 28)
                        } else {
                            ProgressView("تُفتح أيامك…")
                        }
                    }.padding(18).frame(maxWidth: 720).frame(maxWidth: .infinity)
                }
                .scrollPosition($contentPosition)
                .overlay(alignment: .trailing) {
                    if tab == "timeline", let archive, !typeSize.isAccessibilitySize { yearRail(archive, proxy: proxy) }
                }
                }
                .onChange(of: month) { contentPosition.scrollTo(edge: .top) }
                .onChange(of: selectedYear) { contentPosition.scrollTo(edge: .top) }
                .onChange(of: tab) { _, new in
                    contentPosition.scrollTo(edge: .top)
                    if ["calendar", "timeline", "photos"].contains(new) { savedView = new }
                }
                // UI tests share one app's defaults across fresh stores: they always start on «السنين».
                .onAppear { if initialTab == nil, !tabChosenByPerson, ProcessInfo.processInfo.environment["MADAR_UI_STORE_ID"] == nil { tab = savedView } }
            }.background(theme.background).foregroundStyle(theme.ink)
                .sheet(isPresented: $photoDaysOpen, onDismiss: { if let day = pendingPhotoDay { pendingPhotoDay = nil; readerPhotoID = nil; reader = day } }) {
                    if let archive {
                        DiaryPhotoDaysSheet(app: app, written: Set(archive.days.filter(\.hasSavedContent).map(\.day)), today: archive.today) { day in pendingPhotoDay = day }
                            .environment(\.roomTheme, theme)
                    }
                }
                .fullScreenCover(isPresented: $bookOpen) { DiaryYearbookView(app: app).environment(\.roomTheme, theme) }
                .fullScreenCover(isPresented: $exportOpen) { DiaryExportView(app: app).environment(\.roomTheme, theme) }
                .fullScreenCover(isPresented: $searchOpen) { DiarySearchView(app: app, onReturnToToday: { onReturnToToday?(); dismiss() }).environment(\.roomTheme, theme) }
                .sheet(isPresented: $aiComposerOpen) {
                    MadarAIAnalysisSheet(app: app, kind: .diary, initialScope: .all)
                        .environment(\.roomTheme, theme)
                }
                .toolbar {
                    if canReadDiary, aiAvailability == .ready || aiAvailability == .needsDownload {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { aiComposerOpen = true } label: { Image(systemName: "sparkles") }
                                .accessibilityLabel("اسأل مذكراتك")
                                .accessibilityIdentifier("diary-hub-ai")
                        }
                    }
                    if archive?.days.isEmpty == false {
                        // Shown once here, not under every tab (nothing to bind into a yearbook or export until a day is written).
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button { photoDaysOpen = true } label: { Label("استكشف أيامًا من صورك", systemImage: "photo.on.rectangle") }.accessibilityIdentifier("diary-photo-days")
                                Button { surpriseMe() } label: { Label("فاجئني بيوم", systemImage: "shuffle") }.accessibilityIdentifier("diary-surprise")
                                Button { bookOpen = true } label: { Label("كتاب السنة", systemImage: "book.closed") }.accessibilityIdentifier("diary-yearbook")
                                Button { exportOpen = true } label: { Label("تصدير المذكرات", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("diary-export")
                            } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("المزيد").accessibilityIdentifier("diary-hub-more")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            searchOpen = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }.accessibilityLabel("ابحث في مذكراتك")
                    };
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Label("المذكرات", systemImage: "chevron.backward")
                        }.accessibilityIdentifier("diary-hub-close")
                    }
                }
                .toolbarBackground(theme.background, for: .navigationBar).tint(theme.accent)
                .task(id: "\(app.prayerRevision)-\(canReadDiary)") {
                    guard canReadDiary else { aiAvailability = .checking; aiComposerOpen = false; return }
                    aiAvailability = await MadarAIAvailabilityChecker.check()
                }
                .onChange(of: canReadDiary) { _, canRead in
                    guard !canRead else { return }
                    aiComposerOpen = false
                    aiAvailability = .checking
                    archive = nil
                    dayCounts = [:]
                    writtenDays = []
                    photoByDay = [:]
                    travelDays = []
                    reader = nil
                    bookOpen = false
                    photoDaysOpen = false
                    exportOpen = false
                }
                .sheet(isPresented: Binding(get: { reader != nil }, set: { if !$0 { reader = nil; readerPhotoID = nil } }), onDismiss: {
                    guard returnToRoomAfterReaderDismiss else { return }
                    returnToRoomAfterReaderDismiss = false
                    onReturnToToday?()
                    dismiss()
                }) {
                    if let reader {
                        DiaryDayView(app: app, day: reader, initialPhotoID: readerPhotoID, onReturnToToday: {
                            returnToRoomAfterReaderDismiss = true
                            self.reader = nil
                        }, showsNavigationTools: false).environment(\.roomTheme, theme).madarSheetErrorAlert(app)
                    }
                }
                .onChange(of: initialTab) { _, target in
                    if let target, tabs.contains(where: { $0.0 == target }) {
                        if initialRouteApplied || !tabChosenByPerson { tab = target }
                        initialRouteApplied = true
                    }
                }
                .task(id: "\(app.prayerRevision)-\(loadAttempt)-\(canReadDiary)") {
                    guard canReadDiary else { return }
                    failure = nil
                    do {
                        #if DEBUG
                            let environment = ProcessInfo.processInfo.environment
                            if !injectedArchiveReadFailure,
                                environment["MADAR_UI_DIARY_HUB_READ_FAILURE_ONCE"] == "1",
                                environment["MADAR_UI_DIARY_FIXTURE"] == "letters",
                                environment["MADAR_UI_STORE_ID"] != nil
                            {
                                injectedArchiveReadFailure = true
                                throw CocoaError(.fileReadUnknown)
                            }
                        #endif
                        let loaded = try await service.archiveOffMain()
                        try Task.checkCancellation()
                        guard canReadDiary else { return }
                        dayCounts = Dictionary(loaded.days.map { ($0.day, max($0.writings, $0.hasSavedContent ? 1 : 0)) }, uniquingKeysWith: { first, _ in first })
                        writtenDays = Set(loaded.days.filter(\.hasSavedContent).map(\.day))
                        photoByDay = Dictionary(loaded.days.compactMap { d in d.photoIDs.first.map { (d.day, $0) } }, uniquingKeysWith: { first, _ in first })
                        archive = loaded
                        travelDays = (try? service.travelDays()) ?? []
                        failure = nil
                        if !initialRouteApplied, let initialYear {
                            tab = "calendar"; year = initialYear; month = initialMonth
                            initialRouteApplied = true
                        } else if !initialRouteApplied, let initialTab, tabs.contains(where: { $0.0 == initialTab }) {
                            if !tabChosenByPerson { tab = initialTab == "index" ? "calendar" : initialTab }
                            initialRouteApplied = true
                        }
                    } catch is CancellationError {
                    } catch {
                        guard !Task.isCancelled, canReadDiary else { return }
                        // A passing read fault keeps the archive already on screen.
                        guard archive == nil else { return }
                        travelDays = []
                        failure = "تعذّر فتح سجل المذكرات."
                    }
                }
        }
    }
    private func calendar(_ archive: DiaryArchiveSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            yearChips(archive)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.digits.string(selectedYear)).font(DiaryType.title).accessibilityIdentifier("diary-hub-year")
                    Text(alternateYearTitle).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
                Spacer()
                if month != nil {
                    Button { withAnimation(.snappy) { month = nil } } label: {
                        Label("كل شهور " + service.digits.string(selectedYear), systemImage: "square.grid.3x3")
                            .font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-calendar-scale-year")
                } else {
                    Text(savedDaysLabel(writtenDays.filter { grid.parts($0).year == selectedYear }.count))
                        .font(DiaryType.label).foregroundStyle(theme.accent)
                }
            }
            if let month {
                monthPage(archive, month: month)
            } else if typeSize.isAccessibilitySize {
                ForEach(1...12, id: \.self) { month in
                    Button { self.month = month } label: { Text(grid.monthName(year: selectedYear, month: month)).font(
                        DiaryType.heading
                    ).frame(minHeight: 44).contentShape(Rectangle()) }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 16) {
                    ForEach(1...12, id: \.self) { month in miniMonth(archive, month: month) }
                }
            }
            if month == nil { Text("الأغمق كتابة أكثر، والملوّن يوم فيه صورة. المس شهرًا لترى أيامه.").font(DiaryType.label).foregroundStyle(
                theme.color("ink3Text")) }
            if travelDays.contains(where: { grid.parts($0).year == selectedYear }) {
                HStack(spacing: 8) {
                    DiaryAirmailFrame(lineWidth: 1.4, dash: 3).frame(width: 16, height: 16);
                    Text("الإطار البريدي: أيام السفر").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("diary-calendar-travel-legend")
            }
            HStack(spacing: 8) {
                Text("التقويم").font(DiaryType.label)
                ForEach([FirstCalendar.gregorian, .hijri], id: \.rawValue) { value in
                    Button {
                        app.set(.string(value.rawValue), key: "notes.calendarFirst") {
                            year = nil; month = nil
                        }
                    } label: { Text(value == .gregorian ? "الميلادي" : "الهجري").font(DiaryType.label).frame(minHeight: 44).padding(.horizontal, 8).contentShape(Rectangle()) }.overlay {
                        Capsule().stroke(grid.first == value ? theme.accent : theme.line)
                    }.contentShape(Capsule()).accessibilityIdentifier("diary-calendar-" + value.rawValue)
                }
            }
        }
    }
    private var alternateYearTitle: String {
        alternateYearTitle(for: selectedYear)
    }
    private func alternateMonthTitle(_ month: Int) -> String {
        service.alternateMonthTitle(year: selectedYear, month: month)
    }
    private func miniMonth(_ archive: DiaryArchiveSnapshot, month: Int) -> some View {
        let days = grid.days(year: selectedYear, month: month), counts = dayCounts
        let current = grid.parts(archive.today)
        return Button {
            withAnimation(.snappy) { self.month = month }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(grid.monthName(year: selectedYear, month: month)).font(
                    .custom("thmanyahseriftext-Bold", size: 13, relativeTo: .caption))
                Text(alternateMonthTitle(month)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    .lineLimit(1).minimumScaleFactor(0.7)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(0..<grid.leading(days), id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                    ForEach(days, id: \.description) { day in
                        RoundedRectangle(cornerRadius: 1).fill(
                            photoByDay[day] != nil ? AnyShapeStyle(theme.accent) : AnyShapeStyle(theme.ink.opacity(
                                day > archive.today
                                    ? 0.015
                                    : (counts[day] ?? 0) == 0 ? 0.06 : min(0.85, 0.25 + Double(counts[day] ?? 0) * 0.15)
                            ))
                        )
                        .aspectRatio(1, contentMode: .fit).overlay {
                            if day == archive.today {
                                RoundedRectangle(cornerRadius: 1).stroke(theme.accent)
                            } else if travelDays.contains(day) {
                                DiaryAirmailFrame(lineWidth: 1, dash: 2)
                            }
                        }
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
            }.padding(4).frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(
                        current.year == selectedYear && current.month == month ? theme.ink : .clear)
                }
        }.buttonStyle(.madarPlain).accessibilityLabel(
            grid.monthName(year: selectedYear, month: month) + " " + service.digits.string(selectedYear) + "، "
                + alternateMonthTitle(month)
        ).accessibilityIdentifier("diary-month-" + String(month))
    }
    private func monthPage(_ archive: DiaryArchiveSnapshot, month: Int) -> some View {
        let days = grid.days(year: selectedYear, month: month), written = writtenDays
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button {
                    if month > 1 { self.month = month - 1 } else { year = selectedYear - 1; self.month = 12 }
                } label: {
                    Image(systemName: "chevron.forward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                };
                VStack(alignment: .leading, spacing: 3) {
                    Text(grid.monthName(year: selectedYear, month: month)).font(DiaryType.heading);
                    Text(alternateMonthTitle(month)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }; Spacer();
                Button {
                    if month < 12 { self.month = month + 1 } else { year = selectedYear + 1; self.month = 1 }
                } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }
            }.buttonStyle(.madarPlain)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
                ForEach(0..<grid.leading(days), id: \.self) { _ in Color.clear.frame(height: 44) }
                ForEach(days, id: \.description) { day in
                    Button {
                        reader = day
                    } label: {
                        monthCell(day, today: archive.today, written: written.contains(day))
                            .overlay {
                                if travelDays.contains(day) { DiaryAirmailFrame(lineWidth: 1.6, dash: 4).padding(2) }
                            }
                    }.buttonStyle(.madarPlain).disabled(day > archive.today).accessibilityLabel(
                        service.bothDates(day, calendar: grid.first) + (travelDays.contains(day) ? "، يوم سفر" : "")
                    ).accessibilityValue(
                        photoByDay[day] != nil ? "فيه صورة" : (written.contains(day) ? "فيه ذكرى محفوظة" : "")
                    ).accessibilityIdentifier("diary-calendar-day-" + day.description)
                }
            }
            timeline(
                archive.days.filter {
                    let parts = grid.parts($0.day); return parts.year == selectedYear && parts.month == month
                }, empty: "لا كتابة في هذا الشهر.")
        }
    }
    /// One day of the month sheet: its first photo fills the cell under the day number, a written day without a photo keeps the ink tint.
    private func monthCell(_ day: GregorianDay, today: GregorianDay, written: Bool) -> some View {
        let photo = typeSize.isAccessibilitySize ? nil : photoByDay[day]
        let primary = service.digits.string(grid.parts(day).day ?? day.day)
        let secondary = service.digits.string(
            grid.first == .gregorian
                ? HijriCalendar.date(
                    for: day.date(in: grid.zone).addingTimeInterval(43200), timeZone: grid.zone,
                    source: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: grid.offset
                ).day : day.day)
        return VStack(spacing: 3) {
            Text(primary).font(MadarTypography.body())
            Text(secondary).font(MadarTypography.fine()).foregroundStyle(photo == nil ? theme.secondaryInk : .white.opacity(0.9))
            Circle().fill(written && photo == nil ? theme.accent : .clear).frame(width: 4, height: 4)
        }
        .foregroundStyle(photo == nil ? theme.ink : .white)
        .frame(maxWidth: .infinity, minHeight: photo == nil ? 44 : 58)
        .background {
            if let photo {
                ZStack {
                    DiaryArchiveThumbnail(service: service, id: photo, maxPixel: 160, placeholderHeight: 58) { image in
                        image.resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 58).clipped()
                    }
                    LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                }.clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
            } else if day == today {
                theme.surface.clipShape(.rect(cornerRadius: 10))
            } else if written {
                theme.ink.opacity(0.07).clipShape(.rect(cornerRadius: 10))
            }
        }
    }
    private func timeline(
        _ days: [DiaryDaySummary], empty: String = "لم تكتب بعد. صفحة اليوم تنتظرك في المذكرات."
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if days.isEmpty { Text(empty).font(DiaryType.writing).padding(.vertical, 24) }
            ForEach(days) { day in
                Button {
                    reader = day.day
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(service.weekday(day.day) + "، " + service.bothDates(day.day, calendar: grid.first)).font(
                                DiaryType.label
                            ).foregroundStyle(theme.color("ink3Text"));
                            Text(day.excerpt).font(DiaryType.writing).lineLimit(3).multilineTextAlignment(.leading)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if let id = day.photoIDs.first, !typeSize.isAccessibilitySize {
                            DiaryArchiveThumbnail(service: service, id: id) { photo in
                                photo.resizable().scaledToFill().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
                            }.frame(width: 52, height: 52)
                        }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-hub-day-" + day.id)
                Divider().overlay(theme.line)
            }
        }.background(theme.surface, in: .rect(cornerRadius: 18))
    }
    // MARK: The three views (owner, 10 Dec 2026)

    private var archiveSegments: some View {
        HStack(spacing: 0) {
            ForEach(Self.views, id: \.0) { id, title in
                let selected = tab == id || (id == "calendar" && tab == "index")
                Button {
                    tabChosenByPerson = true
                    withAnimation(.snappy) { tab = id }
                } label: {
                    Text(title).font(MadarTypography.caption()).frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(selected ? theme.onAccent : theme.secondaryInk)
                        .background { if selected { Capsule().fill(theme.accent) } }
                        .contentShape(Capsule())
                }.buttonStyle(.madarPlain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("diary-hub-view-" + id)
            }
        }
        .padding(3).background(theme.surface, in: Capsule()).overlay { Capsule().stroke(theme.line) }
        .sensoryFeedback(.selection, trigger: tab)
    }

    /// Every year with a saved day (and the current one), newest first, in the diary calendar.
    private func archiveYears(_ archive: DiaryArchiveSnapshot) -> [Int] {
        let current = grid.parts(archive.today).year ?? archive.today.year
        return Array(Set(writtenDays.compactMap { grid.parts($0).year }).union([current])).sorted(by: >)
    }

    private func yearChips(_ archive: DiaryArchiveSnapshot) -> some View {
        let years = archiveYears(archive)
        return ScrollViewReader { chips in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(years, id: \.self) { value in
                        let selected = value == selectedYear
                        Button {
                            withAnimation(.snappy) { year = value; month = nil }
                        } label: {
                            Text(service.digits.string(value)).font(MadarTypography.caption())
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .foregroundStyle(selected ? theme.onAccent : theme.secondaryInk)
                                .background { Capsule().fill(selected ? theme.accent : .clear) }
                                .overlay { Capsule().stroke(selected ? theme.accent : theme.line) }
                                .contentShape(Capsule())
                        }.buttonStyle(.madarPlain).id(value)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("diary-hub-index-year-" + String(value))
                    }
                }.padding(.vertical, 2)
            }.scrollIndicators(.hidden)
                .onAppear { chips.scrollTo(selectedYear, anchor: .center) }
                .onChange(of: selectedYear) { _, value in withAnimation { chips.scrollTo(value, anchor: .center) } }
        }
    }

    /// «الخط»: every past day, newest first, under its year; the year stays at the top while its days pass.
    private func lineView(_ archive: DiaryArchiveSnapshot) -> some View {
        let days = archive.days.filter { $0.day < archive.today }.sorted { $0.day > $1.day }
        var groups: [(year: Int, days: [DiaryDaySummary])] = []
        for day in days {
            let value = grid.parts(day.day).year ?? day.day.year
            if groups.last?.year == value { groups[groups.count - 1].days.append(day) } else { groups.append((value, [day])) }
        }
        return LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            if days.isEmpty { Text("لا أيام سابقة بعد؛ ما تكتبه اليوم يظهر هنا من الغد.").font(DiaryType.writing).padding(.vertical, 24) }
            ForEach(groups, id: \.year) { group in
                Section {
                    ForEach(group.days) { day in
                        dayRow(day)
                        Divider().overlay(theme.line)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(service.digits.string(group.year)).font(DiaryType.heading).foregroundStyle(theme.accent)
                        Text(alternateYearTitle(for: group.year)).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                        Spacer()
                        Text(savedDaysLabel(group.days.filter(\.hasSavedContent).count)).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    }
                    .padding(.vertical, 8).padding(.trailing, typeSize.isAccessibilitySize ? 0 : 40)
                    .background(theme.background)
                    .id("line-year-" + String(group.year))
                    .accessibilityAddTraits(.isHeader)
                }
            }
        }.padding(.trailing, typeSize.isAccessibilitySize ? 0 : 30)
    }

    private func dayRow(_ day: DiaryDaySummary) -> some View {
        Button {
            reader = day.day
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(service.weekday(day.day) + "، " + service.bothDates(day.day, calendar: grid.first)).font(DiaryType.label)
                        .foregroundStyle(theme.color("ink3Text"))
                    Text(day.excerpt).font(DiaryType.writing).lineLimit(3).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let id = day.photoIDs.first, !typeSize.isAccessibilitySize {
                    DiaryArchiveThumbnail(service: service, id: id, maxPixel: 200, placeholderHeight: 60) { photo in
                        photo.resizable().scaledToFill().frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
                    }.frame(width: 60, height: 60)
                }
            }.padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-hub-day-" + day.id)
    }

    /// The edge slider of «الخط»: drag (or tap) a year to fly to it, like the Photos app.
    @ViewBuilder private func yearRail(_ archive: DiaryArchiveSnapshot, proxy: ScrollViewProxy) -> some View {
        let years = Array(Set(archive.days.filter { $0.day < archive.today }.compactMap { grid.parts($0.day).year })).sorted(by: >)
        if years.count >= 2 {
            DiaryYearRail(years: years, digits: service.digits, selected: $railYear) { value in
                proxy.scrollTo("line-year-" + String(value), anchor: .top)
            }
        }
    }

    /// «الصور»: every photo as a square, grouped by month, newest first; a tap opens its day.
    /// «فاجئني»: a saved day to reread, not one shown among the last ten. Nothing is added or changed; the day opens like any other.
    private func surpriseMe() {
        guard let archive else { return }
        let key = "diary.surprise.recent"
        let recent = (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap { try? GregorianDay($0) }
        let saved = archive.days.filter(\.hasSavedContent).map(\.day)
        guard let day = DiarySurprise.pick(days: saved, recent: recent, today: archive.today, roll: Double.random(in: 0..<1)) else { return }
        UserDefaults.standard.set(DiarySurprise.remembering(day, in: recent).map(\.description), forKey: key)
        readerPhotoID = nil; reader = day
    }
    @ViewBuilder private func wallViewer(_ start: WallPhotoStart) -> some View {
        DiaryPhotoViewer(app: app, day: start.day, load: {
            guard let page = try? await service.dayOffMain(start.day) else { return [] }
            return DiaryViewerItem.items(from: page)
        }, openDay: { wallPhoto = nil; readerPhotoID = start.id; reader = start.day }, selection: start.id)
        .environment(\.roomTheme, theme)
    }
    private func photoWall(_ archive: DiaryArchiveSnapshot, proxy: ScrollViewProxy) -> some View {
        photoWallBody(archive, proxy: proxy).fullScreenCover(item: $wallPhoto) { wallViewer($0) }
    }
    private func photoWallBody(_ archive: DiaryArchiveSnapshot, proxy: ScrollViewProxy) -> some View {
        let days = archive.days.filter { !$0.photoIDs.isEmpty && $0.day <= archive.today }.sorted { $0.day > $1.day }
        var groups: [(key: String, year: Int, month: Int, items: [(day: GregorianDay, id: UUID)])] = []
        for day in days {
            let parts = grid.parts(day.day), y = parts.year ?? day.day.year, m = parts.month ?? day.day.month
            let items = day.photoIDs.map { (day: day.day, id: $0) }
            if groups.last?.year == y && groups.last?.month == m { groups[groups.count - 1].items += items }
            else { groups.append((key: "\(y)-\(m)", year: y, month: m, items: items)) }
        }
        let years = groups.map(\.year).reduce(into: [Int]()) { if $0.last != $1 { $0.append($1) } }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: isPadWide(sizeClass) ? 6 : 4)
        return VStack(alignment: .leading, spacing: 10) {
            if days.isEmpty {
                Text("لا صور بعد. أضف صورة إلى صفحة يومك لتظهر هنا.").font(DiaryType.writing).padding(.vertical, 24)
            } else if years.count >= 2 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(years, id: \.self) { value in
                            Button { withAnimation(.snappy) { proxy.scrollTo("photo-year-" + String(value), anchor: .top) } } label: {
                                Text(service.digits.string(value)).font(MadarTypography.caption()).padding(.horizontal, 14).frame(minHeight: 38)
                                    .foregroundStyle(theme.secondaryInk).overlay { Capsule().stroke(theme.line) }.contentShape(Capsule())
                            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-photos-year-" + String(value))
                        }
                    }.padding(.vertical, 2)
                }.scrollIndicators(.hidden)
            }
            LazyVStack(alignment: .leading, spacing: 6, pinnedViews: [.sectionHeaders]) {
                ForEach(Array(groups.enumerated()), id: \.element.key) { index, group in
                    Section {
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(group.items, id: \.id) { item in
                                Button { wallPhoto = .init(id: item.id.uuidString, day: item.day) } label: {
                                    Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                        DiaryArchiveThumbnail(service: service, id: item.id, maxPixel: 240, placeholderHeight: 0, fallback: AnyView(theme.surface)) { photo in
                                            photo.resizable().scaledToFill()
                                        }
                                    }
                                    .clipShape(.rect(cornerRadius: 4))
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(service.digits.string(grid.parts(item.day).day ?? item.day.day)).font(.custom("thmanyahsans-Bold", size: 11, relativeTo: .caption2))
                                            .foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 2).padding(4)
                                    }
                                }.buttonStyle(.madarPlain)
                                    .accessibilityLabel("افتح يوم الصورة " + service.bothDates(item.day, calendar: grid.first))
                                    .accessibilityIdentifier("diary-photo-" + item.id.uuidString)
                            }
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(grid.monthName(year: group.year, month: group.month) + " " + service.digits.string(group.year)).font(DiaryType.heading)
                            Text(service.alternateMonthTitle(year: group.year, month: group.month, includeYear: true)).font(DiaryType.label)
                                .foregroundStyle(theme.color("ink3Text")).lineLimit(1)
                            Spacer()
                        }
                        .padding(.vertical, 6).background(theme.background)
                        .id(index == 0 || groups[index - 1].year != group.year ? "photo-year-" + String(group.year) : group.key)
                    }
                }
            }
        }
    }

    private func savedDaysLabel(_ count: Int) -> String {
        if count == 1 { return "يوم واحد محفوظ" }
        if count == 2 { return "يومان محفوظان" }
        let remainder = count % 100
        if (3...10).contains(remainder) { return service.digits.string(count) + " أيام محفوظة" }
        if count >= 100 && remainder <= 2 { return service.digits.string(count) + " يوم محفوظ" }
        return service.digits.string(count) + " يومًا محفوظًا"
    }
    private func alternateYearTitle(for year: Int) -> String {
        guard let first = grid.days(year: year, month: 1).first, let last = grid.days(year: year, month: 12).last else {
            return ""
        }
        let start = service.dateLabels(first, first: grid.first).secondary.split(separator: " ").suffix(2).joined(
            separator: " ")
        let end = service.dateLabels(last, first: grid.first).secondary.split(separator: " ").suffix(2).joined(
            separator: " ")
        return start == end ? start : start + " – " + end
    }
}


/// A photo of the archive grid: the file is read when its cell appears and shrunk off the main thread, so scrolling never decodes a full-size photo in `body`.
private struct DiaryArchiveThumbnail<Content: View>: View {
    let service: AppDiaryService
    let id: UUID
    var maxPixel: Int = 600
    var placeholderHeight: CGFloat = 150
    var fallback: AnyView? = nil
    @ViewBuilder let content: (Image) -> Content
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image { content(Image(uiImage: image)) } else if failed, let fallback { fallback } else { Color.clear.frame(height: placeholderHeight) }
        }.task(id: id) {
            // A new photo id clears the old cover at once (no stale image under a new key); a failed read is retried for the new id.
            image = nil; failed = false
            guard let data = try? service.archivePhoto(id) else { failed = true; return }
            let maxPixel = maxPixel
            let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
                guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return UIImage(data: data) }
                return UIImage(cgImage: cg)
            }.value
            // A cancelled task (the cell scrolled away or the id changed) must not write a stale image.
            guard !Task.isCancelled else { return }
            if let decoded { image = decoded } else { failed = true }
        }
    }
}


/// The rail of years on the edge of «الخط» (owner, 10 Dec 2026). Dragging picks the year under the finger; the shown year floats beside it.
private struct DiaryYearRail: View {
    let years: [Int]
    let digits: MadarNumberFormatter
    @Binding var selected: Int?
    let jump: (Int) -> Void
    @Environment(\.roomTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            rail(height: geometry.size.height)
        }
        .frame(width: 34).padding(.vertical, 20).padding(.trailing, 6)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement().accessibilityLabel("السنين")
        .accessibilityValue(selected.map { digits.string($0) } ?? "")
        .accessibilityAdjustableAction { direction in
            let current = selected.flatMap { years.firstIndex(of: $0) } ?? 0
            let next = direction == .increment ? max(0, current - 1) : min(years.count - 1, current + 1)
            pick(years[next])
        }
        .accessibilityIdentifier("diary-hub-year-rail")
    }

    private func rail(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Capsule().fill(theme.line).frame(width: 2).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                ForEach(years, id: \.self) { value in label(value) }
            }
        }
        .frame(width: 34).contentShape(Rectangle())
        .gesture(drag(height: height))
        .overlay(alignment: .topLeading) { bubble(height: height) }
    }

    private func label(_ value: Int) -> some View {
        let on = value == selected
        return Text(digits.string(value % 100))
            .font(.custom("thmanyahsans-Regular", size: 11, relativeTo: .caption2))
            .foregroundStyle(on ? theme.onAccent : theme.color("ink3Text"))
            .frame(width: 30, height: 22)
            .background { if on { Capsule().fill(theme.accent) } }
            .frame(maxHeight: .infinity)
    }

    private func drag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let ratio = Double(value.location.y) / Double(max(1, height))
                let index = min(years.count - 1, max(0, Int(ratio * Double(years.count))))
                if selected != years[index] { pick(years[index]) }
            }
            .onEnded { _ in withAnimation(.easeOut(duration: 0.6).delay(0.6)) { selected = nil } }
    }

    private func pick(_ value: Int) {
        selected = value
        jump(value)
    }

    @ViewBuilder private func bubble(height: CGFloat) -> some View {
        if let selected, let index = years.firstIndex(of: selected) {
            let y = (Double(index) + 0.5) / Double(years.count) * Double(height) - 20
            Text(digits.string(selected)).font(DiaryType.heading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(theme.surface, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(theme.line) }
                .fixedSize().offset(x: -78, y: y)
                .transition(.opacity).allowsHitTesting(false)
        }
    }
}

struct WallPhotoStart: Identifiable { let id: String; let day: GregorianDay }
