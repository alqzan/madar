import SwiftUI
import ImageIO
import MadarCore
import MadarDesign

struct DiaryHubView: View {
    @Bindable var app: AppSession
    var initialTab: String? = nil
    var initialLetterID: UUID? = nil
    var initialLetterRequestID: UUID? = nil
    var onReturnToToday: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var archive: DiaryArchiveSnapshot?
    @State private var contentPosition = ScrollPosition(edge: .top)
    @State private var year: Int?
    @State private var month: Int?
    @State private var tab = "timeline"
    @State private var reader: GregorianDay?
    @State private var returnToRoomAfterReaderDismiss = false
    @State private var travelDays: Set<GregorianDay> = []
    @State private var searchOpen = false
    @State private var exportOpen = false
    @State private var bookOpen = false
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
    private static let mainTabs = [("timeline", "الأيام"), ("index", "السنوات"), ("letters", "الرسائل")]
    private static let dayViews: Set<String> = ["timeline", "calendar", "photos"]
    private static let dayViewOptions = [("timeline", "الأيام"), ("calendar", "التقويم"), ("photos", "الصور")]
    private let tabs = [
        ("timeline", "الأيام"), ("calendar", "التقويم"), ("letters", "الرسائل"), ("photos", "الصور"),
        ("index", "السنوات"),
    ]
    private var dayViewTitle: String { Self.dayViewOptions.first { $0.0 == tab }?.1 ?? "الأيام" }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ذكرياتك").font(DiaryType.title);
                }.padding(.horizontal, 18).padding(.bottom, 12)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(Self.mainTabs, id: \.0) { id, title in
                            let selected = id == "timeline" ? Self.dayViews.contains(tab) : tab == id
                            Button {
                                tabChosenByPerson = true
                                tab = id
                            } label: {
                                Text(title).font(MadarTypography.caption()).frame(minHeight: 44).foregroundStyle(
                                    selected ? theme.ink : theme.color("ink3Text")
                                ).overlay(alignment: .bottom) {
                                    if selected { Rectangle().fill(theme.accent).frame(height: 2) }
                                }
                            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-hub-" + id)
                        }
                    }
                }.scrollIndicators(.hidden).padding(.horizontal, 18)
                if Self.dayViews.contains(tab) {
                    HStack {
                        Menu {
                            ForEach(Self.dayViewOptions, id: \.0) { id, title in
                                Button { tabChosenByPerson = true; tab = id } label: {
                                    if tab == id { Label(title, systemImage: "checkmark") } else { Text(title) }
                                }.accessibilityIdentifier("diary-hub-view-" + id)
                            }
                        } label: {
                            Label("طريقة العرض: " + dayViewTitle, systemImage: "square.grid.2x2")
                                .font(DiaryType.label).foregroundStyle(theme.ink)
                                .padding(.horizontal, 12).frame(minHeight: 40)
                                .background(theme.surface, in: Capsule()).overlay { Capsule().stroke(theme.line) }
                        }.accessibilityIdentifier("diary-hub-view-menu")
                        Spacer()
                    }.padding(.horizontal, 18).padding(.vertical, 4)
                }
                Divider().overlay(theme.line)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !canReadDiary {
                            Text("تُتاح المذكرات عند فتح الجهاز.").font(DiaryType.writing)
                        } else if let archive {
                            switch tab {
                            case "calendar": calendar(archive)
                            case "photos": photos(archive)
                            case "index": index(archive)
                            case "letters":
                                DiaryLettersPanel(
                                    app: app, initialLetterID: initialLetterID,
                                    initialLetterRequestID: initialLetterRequestID, handledRouteID: $handledLetterRoute)
                            case "timeline": timeline(archive.days.filter { $0.day < archive.today }, empty: "لا أيام سابقة بعد؛ ما تكتبه اليوم يظهر هنا من الغد.")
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
                .onChange(of: month) { contentPosition.scrollTo(edge: .top) }
                .onChange(of: selectedYear) { contentPosition.scrollTo(edge: .top) }
                .onChange(of: tab) { contentPosition.scrollTo(edge: .top) }
            }.background(theme.background).foregroundStyle(theme.ink)
                .fullScreenCover(isPresented: $bookOpen) { DiaryYearbookView(app: app).environment(\.roomTheme, theme) }
                .fullScreenCover(isPresented: $exportOpen) { DiaryExportView(app: app).environment(\.roomTheme, theme) }
                .fullScreenCover(isPresented: $searchOpen) { DiarySearchView(app: app).environment(\.roomTheme, theme) }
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
                    exportOpen = false
                }
                .sheet(isPresented: Binding(get: { reader != nil }, set: { if !$0 { reader = nil } }), onDismiss: {
                    guard returnToRoomAfterReaderDismiss else { return }
                    returnToRoomAfterReaderDismiss = false
                    onReturnToToday?()
                    dismiss()
                }) {
                    if let reader {
                        DiaryDayView(app: app, day: reader, onReturnToToday: {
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
                        if !initialRouteApplied, let initialTab, tabs.contains(where: { $0.0 == initialTab }) {
                            if !tabChosenByPerson { tab = initialTab }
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
            HStack {
                Button {
                    year = selectedYear - 1
                } label: {
                    Image(systemName: "chevron.forward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("السنة السابقة").accessibilityIdentifier("diary-year-previous")
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.digits.string(selectedYear)).font(DiaryType.title).accessibilityIdentifier(
                        "diary-hub-year");
                    Text(alternateYearTitle).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
                Button {
                    year = selectedYear + 1
                } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("السنة التالية")
                Spacer()
                HStack(spacing: 0) {
                    scaleButton(
                        title: "السنة", accessibilityLabel: "السنة على الجدار", selected: month == nil,
                        identifier: "diary-calendar-scale-year"
                    ) {
                        month = nil
                    }
                    scaleButton(
                        title: "الشهر", accessibilityLabel: "ورقة الشهر", selected: month != nil,
                        identifier: "diary-calendar-scale"
                    ) {
                        if month == nil {
                            let todayParts = grid.parts(archive.today)
                            if selectedYear == (todayParts.year ?? archive.today.year) {
                                month = todayParts.month
                            } else if let latestSavedDay = archive.days.first(where: {
                                grid.parts($0.day).year == selectedYear && $0.hasSavedContent
                            }) {
                                month = grid.parts(latestSavedDay.day).month
                            } else {
                                month = 1
                            }
                        }
                    }
                }
                .padding(2)
                .glassEffect(.regular.interactive(), in: .capsule)
                if year != nil {
                    Button {
                        tab = "index"
                        year = nil
                        month = nil
                    } label: {
                        Text("كل السنوات").font(DiaryType.label).foregroundStyle(theme.accent)
                            .frame(minHeight: 40).contentShape(Rectangle())
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-calendar-all-years")
                }
            }.buttonStyle(.madarPlain)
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
            Text("الأغمق كتابة أكثر، والملوّن يوم فيه صورة. افتح أي شهر لترى ورقته.").font(DiaryType.label).foregroundStyle(
                theme.color("ink3Text"))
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
    private func scaleButton(
        title: String, accessibilityLabel: String, selected: Bool, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(DiaryType.label)
                .foregroundStyle(selected ? theme.onAccent : theme.secondaryInk)
                .padding(.horizontal, 10)
                .frame(minWidth: 54, minHeight: 40)
                .background { if selected { Capsule().fill(theme.accent) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.madarPlain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(selected ? "محدد" : "غير محدد")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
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
            self.month = month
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
    private func photos(_ archive: DiaryArchiveSnapshot) -> some View {
        let days = archive.days.filter { !$0.photoIDs.isEmpty }
        return VStack(alignment: .leading, spacing: 14) {
            if days.isEmpty {
                Text("لا صور بعد. أضف صورة إلى صفحة يومك لتظهر هنا.").font(DiaryType.writing).padding(.vertical, 24)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                ForEach(days) { day in
                    ForEach(day.photoIDs, id: \.self) { id in
                        DiaryArchiveThumbnail(service: service, id: id, fallback: AnyView(
                            Button {
                                reader = day.day
                            } label: {
                                VStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 6).fill(theme.surface).frame(height: 135)
                                        .overlay { Image(systemName: "photo").font(.title2).foregroundStyle(theme.secondaryInk) }
                                    MadarDateLabel(service.dateLabels(day.day, first: grid.first))
                                }.padding(7).background(theme.surface).rotationEffect(.degrees(-1))
                            }.buttonStyle(.madarPlain).accessibilityLabel(
                                "افتح يوم الصورة " + service.bothDates(day.day, calendar: grid.first))
                        )) { photo in
                            Button {
                                reader = day.day
                            } label: {
                                VStack(spacing: 8) {
                                    photo.resizable().scaledToFill().frame(height: 135).clipped();
                                    MadarDateLabel(service.dateLabels(day.day, first: grid.first))
                                }.padding(7).background(theme.surface).rotationEffect(.degrees(-1))
                            }.buttonStyle(.madarPlain).accessibilityLabel(
                                "افتح يوم الصورة " + service.bothDates(day.day, calendar: grid.first))
                        }
                    }
                }
            }
        }
    }
    private func index(_ archive: DiaryArchiveSnapshot) -> some View {
        let savedDays = archive.days.filter { $0.day <= archive.today && $0.hasSavedContent }
        let daysByYear = Dictionary(grouping: savedDays) { grid.parts($0.day).year ?? $0.day.year }
        let years = daysByYear.keys.sorted(by: >)
        let columns = isPadWide(sizeClass) && !typeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
            : [GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: 12) {
            Text("ذكرياتك عبر السنين").font(DiaryType.heading)
            Text("اختر سنة لتصل إلى أيامها وشهورها.").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
            if years.isEmpty {
                Text("ستظهر السنوات هنا بعد تدوين أول يوم.").font(DiaryType.writing).padding(.vertical, 20)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(years, id: \.self) { year in
                        let days = (daysByYear[year] ?? []).sorted { $0.day > $1.day }
                        yearCard(year, days: days)
                    }
                }
            }
        }
    }
    private func yearCard(_ year: Int, days: [DiaryDaySummary]) -> some View {
        let labels = indexYearLabels(year)
        let latest = days.first
        let photoID = days.first(where: { !$0.photoIDs.isEmpty })?.photoIDs.first
        return Button {
            self.year = year
            month = nil
            tab = "calendar"
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                MadarDateLabel(labels, primaryFont: DiaryType.title, secondaryFont: DiaryType.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(savedDaysLabel(days.count)).font(DiaryType.label).foregroundStyle(theme.accent)
                HStack(alignment: .top, spacing: 10) {
                    Text(latest?.excerpt ?? "").font(DiaryType.writing).lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let photoID, !typeSize.isAccessibilitySize {
                        DiaryArchiveThumbnail(service: service, id: photoID, maxPixel: 128, placeholderHeight: 56) { image in
                            image.resizable().scaledToFill().frame(width: 56, height: 56).clipShape(.rect(cornerRadius: 10))
                                .accessibilityHidden(true)
                        }.frame(width: 56, height: 56).accessibilityHidden(true)
                    }
                }
                HStack {
                    Text("افتح السنة").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                    Spacer()
                    Image(systemName: "chevron.backward").font(.caption).foregroundStyle(theme.accent)
                }.padding(.top, 2)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).stroke(theme.line) }
            .contentShape(.rect(cornerRadius: 20))
        }.buttonStyle(.madarPlain)
            .accessibilityLabel(labels.combined + "، " + savedDaysLabel(days.count) + (latest.map { "، " + $0.excerpt } ?? ""))
            .accessibilityIdentifier("diary-hub-index-year-" + String(year))
    }
    private func savedDaysLabel(_ count: Int) -> String {
        if count == 1 { return "يوم واحد محفوظ" }
        if count == 2 { return "يومان محفوظان" }
        let remainder = count % 100
        if (3...10).contains(remainder) { return service.digits.string(count) + " أيام محفوظة" }
        if count >= 100 && remainder <= 2 { return service.digits.string(count) + " يوم محفوظ" }
        return service.digits.string(count) + " يومًا محفوظًا"
    }
    private func indexYearLabels(_ year: Int) -> MadarDateLabels {
        let primary = service.digits.string(year) + (grid.first == .gregorian ? " م" : " هـ")
        return .init(primary: primary, secondary: alternateYearTitle(for: year))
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
            guard image == nil else { return }
            guard let data = try? service.archivePhoto(id) else { failed = true; return }
            let maxPixel = maxPixel
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
                guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return UIImage(data: data) }
                return UIImage(cgImage: cg)
            }.value
        }
    }
}
