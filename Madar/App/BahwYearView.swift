import SwiftUI
import SwiftData
import MadarCore
import MadarData
import MadarDesign

/// «ما يهمّك» item: a season or year landmark (read model, never a row) or a user day (UpcomingDay rule, B03).
struct BahwMatter: Identifiable, Equatable {
    enum Kind: Equatable { case season, year, mine }
    let id: String
    let title: String
    let kind: Kind
    let day: GregorianDay
    let daysLeft: Int
    let closed: Double
    let hijri: Bool
    let tone: String
    let draft: BahwDayDraft?
    /// Whole days since a passed one-time day that keeps counting (`countUpAfter`).
    var elapsedDays: Int? = nil
    var count: Int { elapsedDays ?? daysLeft }
}
/// The day strip: from the `core.dayStart` boundary to the next one, with the prayers as segment marks.
struct BahwDayModel: Equatable {
    let share: Double
    let marks: [Double]
    let next: String
}

private struct BahwMonthSelection: Identifiable, Equatable, Sendable {
    let id: String
    let index: Int
    let hijri: Bool
    let year: Int
    let name: String
    let start: GregorianDay
    let end: GregorianDay
}

private enum BahwMonthSource: String, CaseIterable, Identifiable, Sendable {
    case diary, books, trips, quran, habits, personalDays
    var id: String { rawValue }
    var title: String {
        switch self {
        case .diary: "ذكرياتك"
        case .books: "كتب أنهيتها"
        case .trips: "رحلاتك"
        case .quran: "الحفظ"
        case .habits: "العادات"
        case .personalDays: "أيامك المهمة"
        }
    }
}

private struct BahwMonthItem: Identifiable, Sendable {
    let id: String
    let source: BahwMonthSource
    let day: GregorianDay
    let title: String
    let detail: String?
    let route: String?
    let personalDayID: UUID?
}

private struct BahwMonthRecords: Sendable {
    let books: [BahwMonthItem]
    let quran: [BahwMonthItem]
    let habits: [BahwMonthItem]
}

extension AppBahwService {
    static let hijriMonths = ["محرم", "صفر", "ربيع الأول", "ربيع الآخر", "جمادى الأولى", "جمادى الآخرة", "رجب", "شعبان", "رمضان", "شوال", "ذو القعدة", "ذو الحجة"]
    static let hijriShort = ["محرم", "صفر", "ربيع ١", "ربيع ٢", "جمادى ١", "جمادى ٢", "رجب", "شعبان", "رمضان", "شوال", "القعدة", "الحجة"]
    static let gregorianMonths = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]
    static let gregorianShort = ["ينا", "فبر", "مار", "أبر", "ماي", "يون", "يول", "أغس", "سبم", "أكت", "نوف", "ديس"]

    var weekStart: MadarWeekStart { MadarWeekStart(rawValue: session.string("core.weekStart")) ?? .saturday }

    /// Seasons, the Hijri new year, the Gregorian year end and the user's days, nearest first.
    func matters(savedDays: [BahwDayDraft]) -> [BahwMatter] {
        let days = calendarDays, day = today
        var items: [BahwMatter] = []
        for draft in savedDays {
            let rule = draft.rule(year: draft.storedYear)
            if let counter = rule.counter(today: day, days) {
                items.append(.init(id: draft.id.uuidString, title: draft.title, kind: .mine, day: counter.occurrence, daysLeft: counter.daysLeft, closed: counter.closed, hijri: draft.hijri, tone: "sepia", draft: draft, elapsedDays: counter.elapsedDays))
            }
        }
        let seasons: [(String, Int, Int, String)] = [("رمضان", 9, 1, "amber"), ("عيد الفطر", 10, 1, "amber"), ("يوم عرفة", 12, 9, "green"), ("عيد الأضحى", 12, 10, "green"), ("رأس السنة", 1, 1, "amber")]
        for (title, month, date, tone) in seasons {
            let rule = MadarUpcomingRule(calendar: .hijri, month: month, day: date, repeats: .yearly)
            guard let ring = rule.ring(today: day, days), !items.contains(where: { $0.title == title && $0.day == ring.next }) else { continue }
            let name = month == 1 ? title + " " + digits.string(days.hijri(ring.next).year) + "هـ" : title
            items.append(.init(id: "season-\(month)-\(date)", title: name, kind: .season, day: ring.next, daysLeft: ring.daysLeft, closed: ring.closed, hijri: true, tone: tone, draft: nil))
        }
        let end = MadarUpcomingRule(calendar: .gregorian, month: 12, day: 31, repeats: .yearly)
        if let ring = end.ring(today: day, days) {
            items.append(.init(id: "year-end", title: "نهاية " + digits.string(ring.next.year) + "م", kind: .year, day: ring.next, daysLeft: ring.daysLeft, closed: ring.closed, hijri: false, tone: "gregorianInk", draft: nil))
        }
        return items.sorted { Self.nearestFirst(($0.elapsedDays, $0.daysLeft, $0.title), ($1.elapsedDays, $1.daysLeft, $1.title)) }
    }
    func dayModel() -> BahwDayModel? {
        let location = prayerLocation(), place = location.place, boundary = DayBoundary(rawValue: session.string("core.dayStart")) ?? .fajr
        guard let todays = PrayerTimesEngine.calculate(day: today, place: place, options: location.options), let tomorrow = PrayerTimesEngine.calculate(day: today.adding(days: 1), place: place, options: location.options) else { return nil }
        let start: Date, end: Date
        switch boundary {
        case .fajr: start = todays.fajr; end = tomorrow.fajr
        case .maghrib: start = todays.maghrib; end = tomorrow.maghrib
        case .midnight: start = today.date(in: place.timeZone); end = today.adding(days: 1).date(in: place.timeZone)
        }
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return nil }
        let names: [(String, Date)] = [("الفجر", todays.fajr), ("الظهر", todays.dhuhr), ("العصر", todays.asr), ("المغرب", todays.maghrib), ("العشاء", todays.isha), ("الفجر", tomorrow.fajr), ("الظهر", tomorrow.dhuhr)]
        let marks = names.map { $0.1.timeIntervalSince(start) / length }.filter { $0 > 0.001 && $0 < 0.999 }
        let ahead = names.filter { $0.1 > now }.prefix(2).map { $0.0 + " " + PrayerCopy.after(seconds: $0.1.timeIntervalSince(now), digits: digits) }
        return .init(share: min(1, max(0, now.timeIntervalSince(start) / length)), marks: marks, next: ahead.joined(separator: "، و"))
    }
    func approx(_ days: Int) -> String? {
        guard days >= 14 else { return nil }
        if days < 60 {
            let w = Int((Double(days) / 7).rounded())
            return "نحو " + (w == 2 ? "أسبوعين" : digits.string(w) + " أسابيع")
        }
        let m = Int((Double(days) / 30.4).rounded())
        return "نحو " + (m == 2 ? "شهرين" : m <= 10 ? digits.string(m) + " أشهر" : digits.string(m) + " شهرًا")
    }
    func weekday(_ day: GregorianDay) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.timeZone = .gmt; f.dateFormat = "EEEE"
        return f.string(from: day.date(in: .gmt).addingTimeInterval(12 * 3600))
    }
}

/// M4-V03 · `bahw/04-W3-Sana.jpg`: how much of the year has passed, and the days that matter. Only the strip view
/// ships in v1 (`bahw.yearView` alternatives are v2), so no view switcher is shown.
struct BahwYearView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @State private var hijriHero: Bool?
    @State private var filter = 0
    @State private var editing: BahwDayDraft?
    @State private var savedDays: [BahwDayDraft]?
    @State private var selectedMonth: BahwMonthSelection?
    @State private var pendingMonthRoute: URL?
    @SceneStorage("bahw.year.monthSelection") private var rememberedMonthID = ""
    @State private var daysReadFailed = false
    #if DEBUG
    @State private var injectedReadFailure = false
    #endif
    private var lobby: RoomTheme { RoomTheme(room: "bahw", dark: colorScheme == .dark) }
    private var service: AppBahwService { .init(session: session) }
    private var digits: MadarNumberFormatter { service.digits }
    private var which: String { session.string("bahw.yearWhich") }
    private var hijri: Bool { which == "hijri" ? true : which == "gregorian" ? false : hijriHero ?? (session.string("core.firstCalendar") != "gregorian") }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(spacing: 0) {
                topBar.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 10)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            hero
                            strips
                            matters
                        }.padding(.horizontal, 18).padding(.bottom, 28).frame(maxWidth: 620).frame(maxWidth: .infinity)
                    }
                    .madarTourScroll(proxy, to: .yearUpcoming)
                    .onChange(of: daysReadFailed) {
                        if daysReadFailed, session.yearDayID != nil {
                            proxy.scrollTo("bahw-days-retry", anchor: .center)
                        }
                    }
                }
            }
        }
        .background(lobby.background.ignoresSafeArea()).foregroundStyle(lobby.ink)
        .environment(\.roomTheme, lobby)
        .toolbarVisibility(.hidden, for: .navigationBar).toolbarVisibility(.hidden, for: .tabBar).hidesRoomAccessory(session, id: "bahw-year")
        .sheet(item: $editing, onDismiss: openRoutedDayIfReady) { draft in
            BahwDaySheet(session: session, draft: draft) {
                if !draft.existing && filter == 1 { filter = 2 }
            }.presentationDetents([.large])
        }
        .sheet(item: $selectedMonth, onDismiss: monthDetailDidDismiss) { month in
            BahwMonthDetailView(session: session, month: month, savedDays: savedDays ?? [],
                                onClose: { rememberedMonthID = "" },
                                onDaysChanged: loadSavedDays,
                                onOpenRoute: { url in pendingMonthRoute = url; selectedMonth = nil })
                .presentationDetents([.large])
        }
        .task(id: session.prayerRevision) { loadSavedDays(); restoreRememberedMonthIfNeeded() }
        .onChange(of: session.yearDayID) { openRoutedDayIfReady() }
        .onChange(of: session.selectedTab) { _, tab in
            if tab == "foundation" { restoreRememberedMonthIfNeeded() }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Label("البهو", systemImage: "chevron.backward").labelStyle(.titleAndIcon).font(MadarTypography.section()).lineLimit(1).fixedSize().padding(.horizontal, 16).frame(minHeight: 48)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-year-back")
            Spacer()
            if which == "both" {
                HStack(spacing: 2) {
                    segment("هجرية", on: hijri) { hijriHero = true }.accessibilityIdentifier("bahw-year-hijri-toggle")
                    segment("ميلادية", on: !hijri) { hijriHero = false }.accessibilityIdentifier("bahw-year-gregorian-toggle")
                }.padding(4).background(lobby.line, in: .capsule).madarTourAnchor(.yearCalendars)
            }
            Spacer()
            Color.clear.frame(width: 96, height: 1)
        }
    }
    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.snappy) { action() } }) {
            Text(title).font(MadarTypography.section()).lineLimit(1).fixedSize().padding(.horizontal, 18).frame(minHeight: 40)
                .background(on ? lobby.surface : .clear, in: .capsule).foregroundStyle(on ? lobby.ink : lobby.secondaryInk)
        }.buttonStyle(.madarPlain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: hero
    private var hero: some View {
        let model = service.year(), period = hijri ? model.hijri : model.gregorian, other = hijri ? model.gregorian : model.hijri
        let yearName = hijri ? digits.string(model.hijriYear) + "هـ" : digits.string(model.gregorianYear) + "م"
        let otherName = hijri ? digits.string(model.gregorianYear) + "م" : digits.string(model.hijriYear) + "هـ"
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("مضى من " + yearName).font(MadarTypography.body()).foregroundStyle(lobby.secondaryInk)
                if which != "both" {
                    Text("ويقابله " + otherName).font(MadarTypography.fine()).foregroundStyle(lobby.secondaryInk)
                }
                Text(percent(period)).font(.custom("thmanyahserifdisplay-Bold", size: 84, relativeTo: .largeTitle)).foregroundStyle(lobby.color(hijri ? "sepia" : "gregorianInk"))
                    .lineLimit(1).minimumScaleFactor(0.5).accessibilityIdentifier("bahw-year-percent")
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 6) {
                Text("بقي " + service.daysPhrase(period.remaining)).font(MadarTypography.title())
                if let ramadan = model.ramadanIn { Text("رمضان بعد " + service.daysPhrase(ramadan, afterPreposition: true)).font(MadarTypography.body()).foregroundStyle(lobby.secondaryInk) }
                if which == "both" { Text("وفي " + otherName + " مضى " + percent(other)).font(MadarTypography.body()).foregroundStyle(lobby.secondaryInk) }
            }.padding(.top, 26)
        }.accessibilityElement(children: .combine).accessibilityIdentifier("bahw-year-hero")
    }

    // MARK: strips
    private var strips: some View {
        let model = service.year(), period = hijri ? model.hijri : model.gregorian
        let yearName = hijri ? digits.string(model.hijriYear) + "هـ" : digits.string(model.gregorianYear) + "م"
        let otherYearName = hijri ? digits.string(model.gregorianYear) + "م" : digits.string(model.hijriYear) + "هـ"
        let days = service.calendarDays, today = service.today
        let month = hijri ? MadarYear.hijriMonth(today, days) : MadarYear.gregorianMonth(today)
        let monthIndex = hijri ? model.hijriMonthIndex : model.gregorianMonthIndex
        let names = hijri ? AppBahwService.hijriMonths : AppBahwService.gregorianMonths
        let week = MadarYear.week(today, start: service.weekStart)
        let boundary = session.string("core.dayStart")
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    MadarDateLabel(.init(primary: "السنة " + yearName, secondary: otherYearName),
                                   primaryFont: MadarTypography.section(), secondaryFont: MadarTypography.fine())
                    Spacer()
                    // The hero right above already says how much has passed and how many days are left; the strip draws it.
                }
                yearStrip(period: period, month: monthIndex, landmarks: model.landmarks)
            }.accessibilityElement(children: .combine).accessibilityIdentifier("bahw-year-strip")
            row("الشهر", detail: names[monthIndex], share: Double(month.elapsed) / Double(max(1, month.length)), segments: 1, tone: "sepia",
                caption: "بقي " + service.daysPhrase(month.remaining), id: "month")
            row("الأسبوع", detail: nil, share: Double(week.elapsed) / 7, segments: 7, tone: "green",
                caption: "بقي " + service.daysPhrase(week.remaining), id: "week")
            if let day = service.dayModel() {
                row("اليوم", detail: boundary == "midnight" ? "من منتصف الليل" : boundary == "maghrib" ? "من المغرب" : "من الفجر", share: day.share, marks: day.marks, tone: "clay", caption: day.next, id: "day")
            }
        }
        .padding(18).background(lobby.surface, in: .rect(cornerRadius: 26)).overlay { RoundedRectangle(cornerRadius: 26).stroke(lobby.line) }
    }
    /// Twelve month cells (passed months filled) under the season marks of this year.
    private func yearStrip(period: MadarPeriod, month: Int, landmarks: [MadarLandmark]) -> some View {
        let fill = lobby.color(hijri ? "amber" : "lapis")
        let marks = landmarks.filter { [.ramadan, .eidAlFitr, .arafah].contains($0.name) && $0.daysLeft < period.remaining }
            .map { (mark: $0, at: Double(MadarCalendarDays.distance(from: period.start, to: $0.day)) / Double(max(1, period.length))) }
        let shorts = hijri ? AppBahwService.hijriShort : AppBahwService.gregorianShort
        return VStack(spacing: 6) {
            GeometryReader { geometry in
                ForEach(Array(marks.enumerated()), id: \.offset) { index, item in
                    let x = geometry.size.width * item.at, tone = item.mark.name == .arafah ? "green" : "amber"
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(markTitle(item.mark.name) + " " + digits.string(item.mark.daysLeft)).font(MadarTypography.caption().bold())
                            .foregroundStyle(item.mark.name == .arafah ? lobby.ink : lobby.color("amberText")).fixedSize()
                        Capsule().fill(lobby.color(tone)).frame(width: 2, height: CGFloat(52 - (index % 2) * 18))
                    }
                    .alignmentGuide(.leading) { d in d[.trailing] }
                    .position(x: x, y: geometry.size.height - CGFloat(52 - (index % 2) * 18) / 2 - (index % 2 == 0 ? 10 : 0))
                }
            }.frame(height: 70).environment(\.layoutDirection, .rightToLeft)
            HStack(spacing: 4) {
                ForEach(0..<12, id: \.self) { index in
                    Button { selectMonth(index) } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 5).fill(index <= month ? fill : lobby.line.opacity(0.8)).frame(height: 32)
                            Text(shorts[index]).font(.custom(index == month ? "thmanyahsans-Bold" : "thmanyahsans-Regular", size: 11, relativeTo: .caption2))
                                .foregroundStyle(index == month ? lobby.ink : lobby.secondaryInk).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
                        }.frame(maxWidth: .infinity).contentShape(.rect)
                    }
                    .buttonStyle(.madarPlain)
                    .accessibilityIdentifier("bahw-year-month-\(index + 1)")
                    .accessibilityLabel(monthAccessibilityLabel(index))
                    .accessibilityHint("افتح ما حدث في هذا الشهر")
                }
            }.padding(.top, -30)
        }
    }

    private func monthSelection(_ index: Int) -> BahwMonthSelection? {
        guard (0..<12).contains(index) else { return nil }
        let days = service.calendarDays
        let start: GregorianDay
        let length: Int
        let year: Int
        let name: String
        if hijri {
            let yearStart = MadarYear.hijriYear(service.today, days).start
            var monthStart = yearStart
            for _ in 0..<index { monthStart = monthStart.adding(days: days.hijriMonthLength(containing: monthStart)) }
            start = monthStart
            length = days.hijriMonthLength(containing: monthStart)
            year = days.hijri(monthStart).year
            name = AppBahwService.hijriMonths[days.hijri(monthStart).month - 1]
        } else {
            year = service.today.year
            start = (try? GregorianDay(year: year, month: index + 1, day: 1)) ?? service.today
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = service.calendarDays.zone
            let first = calendar.date(from: DateComponents(year: year, month: index + 1, day: 1))
            length = first.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
            name = AppBahwService.gregorianMonths[index]
        }
        let calendar = hijri ? "hijri" : "gregorian"
        return .init(id: "\(calendar):\(year):\(index + 1)", index: index, hijri: hijri, year: year,
                     name: name, start: start, end: start.adding(days: length - 1))
    }

    private func monthAccessibilityLabel(_ index: Int) -> String {
        guard let month = monthSelection(index) else { return "الشهر" }
        let year = digits.string(month.year) + (month.hijri ? " هـ" : " م")
        return month.name + " " + year
    }

    private func selectMonth(_ index: Int) {
        guard let month = monthSelection(index) else { return }
        rememberedMonthID = month.id
        selectedMonth = month
    }

    private func restoreRememberedMonthIfNeeded() {
        guard selectedMonth == nil, savedDays != nil, !rememberedMonthID.isEmpty,
              let index = (0..<12).first(where: { monthSelection($0)?.id == rememberedMonthID }) else { return }
        selectedMonth = monthSelection(index)
    }

    private func openPendingMonthRoute() {
        guard let route = pendingMonthRoute else { return }
        pendingMonthRoute = nil
        session.open(route)
    }

    private func monthDetailDidDismiss() {
        if pendingMonthRoute != nil { openPendingMonthRoute() }
        else { rememberedMonthID = "" }
    }
    private func row(_ title: String, detail: String?, share: Double, segments: Int = 1, marks: [Double] = [], tone: String, caption: String, id: String) -> some View {
        let cuts = segments > 1 ? (1..<segments).map { Double($0) / Double(segments) } : marks
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(MadarTypography.section())
                if let detail { Text(detail).font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk) }
                Spacer()
                Text(digits.string(Int(share * 100)) + "٪\u{061C}").font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .title3)).foregroundStyle(lobby.ink)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(lobby.line)
                    Capsule().fill(lobby.color(tone)).frame(width: max(12, geometry.size.width * share))
                    ForEach(Array(cuts.enumerated()), id: \.offset) { _, cut in
                        Rectangle().fill(lobby.surface).frame(width: 2.5).offset(x: geometry.size.width * cut - 1.25)
                    }
                }
            }.frame(height: 12).environment(\.layoutDirection, .rightToLeft)
            Text(caption).font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk)
        }.accessibilityElement(children: .combine).accessibilityIdentifier("bahw-strip-" + id)
    }

    // MARK: what matters
    private var matters: some View {
        let all = service.matters(savedDays: savedDays ?? [])
        let shown = all.filter { filter == 0 || (filter == 1 ? $0.kind != .mine : $0.kind == .mine) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("ما يهمّك").font(MadarTypography.title()).accessibilityAddTraits(.isHeader)
                if !shown.isEmpty { Text(service.daysPhrase(shown.count) + "، الأقرب أولًا").font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk) }
                Spacer()
                Button { editing = .init(service: service) } label: {
                    Label("يوم يهمّك", systemImage: "plus").font(MadarTypography.section()).lineLimit(1).fixedSize().padding(.horizontal, 16).frame(minHeight: 46).glassEffect(.regular.interactive(), in: .capsule)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-add-day").madarTourAnchor(.yearUpcoming)
            }.padding(.top, 10)
            Picker("التصفية", selection: $filter) { Text("الكل").tag(0); Text("المواسم").tag(1); Text("أيامي").tag(2) }
                .pickerStyle(.segmented).accessibilityIdentifier("bahw-matters-filter")
            if daysReadFailed {
                VStack(alignment: .leading, spacing: 6) {
                    Text("تعذّر قراءة أيامك.").font(MadarTypography.body()).foregroundStyle(lobby.secondaryInk)
                    Button(action: loadSavedDays) {
                        Text("أعد القراءة").font(MadarTypography.section()).frame(minHeight: 44).contentShape(.rect)
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-days-retry")
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(lobby.surface, in: .rect(cornerRadius: 18))
                    .id("bahw-days-retry")
            }
            VStack(spacing: 0) {
                if shown.isEmpty, filter == 1 || (savedDays != nil && !daysReadFailed) {
                    Text(filter == 2 ? "لم تضف يومًا بعد. أضف يومًا يهمّك ليظهر هنا." : filter == 1 ? "لا مواسم في الأيام القادمة؛ تظهر هنا حين يقترب موسم." : "لا شيء قادم بعد. أضف يومًا يهمّك ليظهر هنا.").font(MadarTypography.body()).foregroundStyle(lobby.secondaryInk).padding(22).frame(maxWidth: .infinity)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(lobby.line).frame(height: 1) }
                    matterRow(item)
                }
            }.background(lobby.surface, in: .rect(cornerRadius: 26)).overlay { RoundedRectangle(cornerRadius: 26).stroke(lobby.line) }
        }
    }

    private func loadSavedDays() {
        do {
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            if !injectedReadFailure, environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
               environment["MADAR_UI_YEAR_DAYS_READ_FAILURE_ONCE"] == "1" {
                injectedReadFailure = true
                throw CocoaError(.fileReadUnknown)
            }
            #endif
            let context = ModelContext(session.container)
            let rows = try context.fetch(FetchDescriptor<UpcomingDay>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil
            }))
            let service = service
            savedDays = rows.map { BahwDayDraft(service: service, row: $0) }
            daysReadFailed = false
            openRoutedDayIfReady()
        } catch {
            daysReadFailed = true
        }
    }

    private func openRoutedDayIfReady() {
        // A link never swaps out an open day sheet that may hold typed edits; it waits and runs once that sheet closes.
        guard editing == nil, let id = session.yearDayID, let savedDays, !daysReadFailed else { return }
        session.yearDayID = nil
        guard let draft = savedDays.first(where: { $0.id == id }) else {
            session.errorMessage = "هذا اليوم لم يعد موجودًا في الأيام القادمة."
            return
        }
        editing = draft
    }
    @ViewBuilder private func matterRow(_ item: BahwMatter) -> some View {
        let content = HStack(alignment: .center, spacing: 14) {
            VStack(spacing: 0) {
                if let word = service.countWord(daysLeft: item.daysLeft, elapsed: item.elapsedDays) {
                    Text(word).font(.custom("thmanyahserifdisplay-Bold", size: 22, relativeTo: .title2)).foregroundStyle(lobby.color(item.tone)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                } else {
                    Text(digits.string(item.count)).font(.custom("thmanyahserifdisplay-Bold", size: 38, relativeTo: .largeTitle)).foregroundStyle(lobby.color(item.tone)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(item.elapsedDays.map(service.sinceCount) ?? service.dayCount(item.daysLeft)).font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk)
                }
            }.frame(width: 70)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "seal.fill").font(.system(size: 10)).foregroundStyle(lobby.color(item.tone)).accessibilityHidden(true)
                    Text(item.title).font(MadarTypography.section()).fixedSize(horizontal: false, vertical: true)
                }
                MadarDateLabel(session.dateLabels(item.day)).foregroundStyle(lobby.secondaryInk)
                if let approximation = service.approx(item.count) { Text((item.elapsedDays == nil ? "" : "مضى ") + approximation).font(MadarTypography.fine()).foregroundStyle(lobby.secondaryInk) }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(lobby.line).frame(height: 5)
                        Capsule().fill(lobby.color(item.tone)).frame(width: geometry.size.width * item.closed, height: 5)
                        Circle().fill(lobby.surface).frame(width: 13, height: 13).overlay { Circle().stroke(lobby.color(item.tone), lineWidth: 2.5) }
                            .offset(x: geometry.size.width * item.closed - 6.5)
                    }.frame(maxHeight: .infinity)
                }.frame(height: 14).environment(\.layoutDirection, .rightToLeft).accessibilityHidden(true)
            }
            Text(service.weekday(item.day)).font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk).frame(width: 56, alignment: .trailing)
        }.padding(.horizontal, 16).padding(.vertical, 14).contentShape(.rect)
        if let draft = item.draft {
            Button { editing = draft } label: { content }.buttonStyle(.madarPlain)
                .accessibilityElement(children: .combine).accessibilityHint("لتعديل اليوم أو حذفه").accessibilityIdentifier("bahw-matter-" + item.title)
                .disabled(daysReadFailed)
        } else {
            content.accessibilityElement(children: .combine).accessibilityIdentifier("bahw-matter-" + item.title)
        }
    }

    /// The Arabic letter mark keeps «٪» on the left of the digits, as in the design.
    private func percent(_ period: MadarPeriod) -> String { digits.string(period.basisPoints / 100) + "٪\u{061C}" }
    private func markTitle(_ name: MadarLandmark.Name) -> String {
        switch name { case .ramadan: "رمضان"; case .eidAlFitr: "عيد الفطر"; case .arafah: "عرفة"; case .hijriNewYear: "رأس السنة"; case .gregorianYearEnd: "نهاية السنة" }
    }
}

private struct BahwMonthDaySelection: Identifiable {
    let day: GregorianDay
    var id: String { day.description }
}

/// A month is read only when opened. It asks each visible room for just this month's small read models; it never
/// materializes the year's media or exposes a room the owner hid from the lobby.
private struct BahwMonthDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: AppSession
    let month: BahwMonthSelection
    let savedDays: [BahwDayDraft]
    let onClose: () -> Void
    let onDaysChanged: () -> Void
    let onOpenRoute: (URL) -> Void
    @State private var items: [BahwMonthItem] = []
    @State private var isLoading = true
    @State private var failure: String?
    @State private var readingDay: BahwMonthDaySelection?
    @State private var editingDay: BahwDayDraft?

    private var theme: RoomTheme { RoomTheme(room: "bahw", dark: colorScheme == .dark) }
    private var digits: MadarNumberFormatter { AppBahwService(session: session).digits }
    private var title: String { month.name + " " + digits.string(month.year) + (month.hijri ? " هـ" : " م") }
    private var dualMonthDates: String {
        let first = month.hijri ? FirstCalendar.hijri : FirstCalendar.gregorian
        let start = session.dateLabels(month.start, first: first).secondary
        let end = session.dateLabels(month.end, first: first).secondary
        return start + " – " + end
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        onClose()
                        dismiss()
                    } label: {
                        Label("السنة", systemImage: "chevron.backward").font(MadarTypography.section())
                            .padding(.horizontal, 14).frame(minHeight: 46).glassEffect(.regular.interactive(), in: .capsule)
                    }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-month-back")
                    Spacer()
                }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 8)

                MadarDateLabel(.init(primary: title, secondary: dualMonthDates),
                               primaryFont: MadarTypography.title(), secondaryFont: MadarTypography.fine())
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 12)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bahw-month-detail-title")

                if isLoading {
                    ProgressView("نقرأ هذا الشهر…").frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("bahw-month-loading")
                } else if let failure {
                    VStack(spacing: 10) {
                        Text(failure).font(MadarTypography.body()).foregroundStyle(theme.secondaryInk)
                        Button("أعد القراءة") { Task { await load() } }.font(MadarTypography.section()).accessibilityIdentifier("bahw-month-retry")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if items.isEmpty {
                    VStack(spacing: 8) {
                        Text("لا أحداث مسجّلة في هذا الشهر.").font(MadarTypography.section())
                        Text("ستظهر هنا الذكريات والقراءة والعادات والأيام المهمة من الأقسام الظاهرة في البهو.")
                            .font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.center)
                    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityElement(children: .combine).accessibilityIdentifier("bahw-month-empty")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(BahwMonthSource.allCases) { source in
                                let rows = items.filter { $0.source == source }.sorted { $0.day > $1.day }
                                if !rows.isEmpty { sourceSection(source, rows: rows) }
                            }
                        }.padding(.horizontal, 18).padding(.bottom, 24)
                    }
                }
            }
            .foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea())
            .toolbarVisibility(.hidden, for: .navigationBar).toolbarVisibility(.hidden, for: .tabBar)
        }
        .sheet(item: $readingDay) { selection in
            DiaryDayView(app: session, day: selection.day, showsNavigationTools: false)
                .environment(\.roomTheme, RoomTheme(room: "notes", dark: colorScheme == .dark))
                .madarSheetErrorAlert(session)
        }
        .sheet(item: $editingDay) { draft in
            BahwDaySheet(session: session, draft: draft, didSave: {
                onDaysChanged()
                Task { await load() }
            }).presentationDetents([.large])
        }
        .task(id: month.id) { await load() }
    }

    private func sourceSection(_ source: BahwMonthSource, rows: [BahwMonthItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(source.title).font(MadarTypography.section()).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16).padding(.vertical, 12)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Rectangle().fill(theme.line).frame(height: 1).padding(.leading, 16) }
                Button { open(item) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(MadarTypography.body()).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                            if let detail = item.detail {
                                Text(detail).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            MadarDateLabel(session.dateLabels(item.day)).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        }
                        Image(systemName: "chevron.backward").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.secondaryInk).padding(.top, 4)
                    }.padding(.horizontal, 16).padding(.vertical, 13).contentShape(.rect)
                }.buttonStyle(.madarPlain).accessibilityIdentifier("bahw-month-item-" + item.id)
            }
        }.background(theme.surface, in: .rect(cornerRadius: 22)).overlay { RoundedRectangle(cornerRadius: 22).stroke(theme.line) }
    }

    private func open(_ item: BahwMonthItem) {
        if let id = item.personalDayID {
            editingDay = savedDays.first(where: { $0.id == id })
            return
        }
        if item.source == .diary {
            readingDay = .init(day: item.day)
            return
        }
        guard let route = item.route, let url = URL(string: route) else { return }
        onOpenRoute(url)
    }

    @MainActor private func load() async {
        isLoading = true; failure = nil
        guard session.protectedDataAuthorized else {
            isLoading = false; items = []; failure = "تعذّر فتح بيانات الشهر الآن. حاول مرة أخرى بعد إتاحة البيانات."; return
        }
        guard !session.maintenanceInProgress else {
            isLoading = false; failure = "انتظر انتهاء العملية الحالية ثم أعد القراءة."; return
        }
        let container = session.container, generation = session.storeGeneration
        let showDiary = session.roomEnabled(.notes)
        let showBooks = session.roomEnabled(.mihbara)
        let showTripsAndEvents = session.roomEnabled(.upcoming)
        let showQuran = session.roomEnabled(.quran)
        let showHabits = session.roomEnabled(.habits)
        var loaded: [BahwMonthItem] = []
        do {
            if showDiary {
                let days = try await AppDiaryService(app: session).archiveDaysOffMain(in: month.start...month.end)
                loaded += days.map { day in
                    let excerpt = day.writings == 0 && !session.bool("notes.showPhoto") ? "ذكرى محفوظة" : day.excerpt
                    return .init(id: "diary-\(day.day)", source: .diary, day: day.day,
                                 title: excerpt,
                                 detail: day.writings == 0 ? "وسائط محفوظة" : day.writings == 1 ? "ذكرى محفوظة" : digits.string(day.writings) + " سطور محفوظة",
                                 route: nil, personalDayID: nil)
                }
            }
            let records = try await Self.readMonthRecords(
                container: container, start: month.start, end: month.end, zoneID: session.activePlace.timeZone.identifier,
                numbers: digits, books: showBooks, quran: showQuran, habits: showHabits
            )
            loaded += records.books + records.quran + records.habits
            if showTripsAndEvents {
                let travel = AppDiaryService(app: session)
                for stamp in try travel.travelStamps() {
                    if month.start <= stamp.arrival, stamp.arrival <= month.end {
                        loaded.append(.init(id: "trip-arrival-\(stamp.id)", source: .trips, day: stamp.arrival,
                                            title: "وصلت إلى " + stamp.city, detail: nil,
                                            route: "madar://notes/day/\(stamp.arrival)", personalDayID: nil))
                    }
                    if let departure = stamp.departure, month.start <= departure, departure <= month.end, departure != stamp.arrival {
                        loaded.append(.init(id: "trip-return-\(stamp.id)", source: .trips, day: departure,
                                            title: "عدت من " + stamp.city, detail: nil,
                                            route: "madar://notes/day/\(departure)", personalDayID: nil))
                    }
                }
                loaded += personalDayItems()
            }
            try Task.checkCancellation()
            guard session.container === container, session.storeGeneration == generation else { throw CancellationError() }
            items = loaded.sorted { $0.day == $1.day ? $0.id < $1.id : $0.day > $1.day }
            isLoading = false
        } catch is CancellationError {
            return
        } catch BackupOperationError.busy {
            failure = "انتظر انتهاء العملية الحالية ثم أعد القراءة."; isLoading = false
        } catch {
            failure = "تعذّرت قراءة هذا الشهر. أعد المحاولة."; isLoading = false
        }
    }

    private func personalDayItems() -> [BahwMonthItem] {
        let calendarDays = AppBahwService(session: session).calendarDays
        var result: [BahwMonthItem] = []
        for draft in savedDays {
            let rule = draft.rule(year: draft.storedYear)
            var day = month.start
            while day <= month.end {
                if rule.matches(day, calendarDays) {
                    result.append(.init(id: "personal-\(draft.id)-\(day)", source: .personalDays, day: day,
                                        title: draft.title, detail: nil, route: nil, personalDayID: draft.id))
                }
                day = day.adding(days: 1)
            }
        }
        return result
    }

    @concurrent private static func readMonthRecords(
        container: ModelContainer, start: GregorianDay, end: GregorianDay, zoneID: String,
        numbers: MadarNumberFormatter, books includeBooks: Bool, quran includeQuran: Bool, habits includeHabits: Bool
    ) async throws -> BahwMonthRecords {
        let context = ModelContext(container), zone = TimeZone(identifier: zoneID) ?? .gmt
        let lower = start.description, upper = end.description
        var books: [BahwMonthItem] = [], quran: [BahwMonthItem] = [], habits: [BahwMonthItem] = []
        if includeBooks {
            var descriptor = FetchDescriptor<Book>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil && $0.shelf == "finished" && $0.finishedAt != nil
            })
            descriptor.propertiesToFetch = [\.id, \.title, \.finishedAt]
            for book in try context.fetch(descriptor) {
                try Task.checkCancellation()
                guard let finished = book.finishedAt else { continue }
                let day = GregorianDay.containing(finished, in: zone)
                guard start <= day, day <= end else { continue }
                books.append(.init(id: "book-\(book.id)", source: .books, day: day, title: book.title,
                                   detail: "أنهيته", route: "madar://mihbara/book/\(book.id.uuidString)", personalDayID: nil))
            }
        }
        if includeQuran {
            var descriptor = FetchDescriptor<HifzSession>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= lower && $0.dayKey <= upper && $0.kind == "hifz"
            })
            descriptor.propertiesToFetch = [\.id, \.dayKey, \.pages, \.kind]
            for session in try context.fetch(descriptor) {
                try Task.checkCancellation()
                guard let day = try? GregorianDay(session.dayKey) else { continue }
                let pageCount = Set(session.pages).count
                let detail = pageCount == 0 ? "جلسة حفظ مسجّلة" : numbers.string(pageCount) + " صفحات في جلسة الحفظ"
                quran.append(.init(id: "quran-\(session.id)", source: .quran, day: day, title: "تقدّم الحفظ",
                                   detail: detail, route: "madar://quran/history/\(session.id.uuidString)", personalDayID: nil))
            }
        }
        if includeHabits {
            var eventsDescriptor = FetchDescriptor<HabitEvent>(predicate: #Predicate {
                $0.deletedAt == nil && $0.mergedInto == nil && $0.dayKey >= lower && $0.dayKey <= upper && $0.delta > 0 && $0.habitID != nil
            })
            eventsDescriptor.propertiesToFetch = [\.habitID, \.dayKey, \.delta]
            let events = try context.fetch(eventsDescriptor)
            let activeIDs = Set(events.compactMap(\.habitID))
            if !activeIDs.isEmpty {
                var habitsDescriptor = FetchDescriptor<Habit>(predicate: #Predicate {
                    $0.deletedAt == nil && $0.mergedInto == nil
                })
                habitsDescriptor.propertiesToFetch = [\.id, \.name]
                let names = Dictionary(uniqueKeysWithValues: try context.fetch(habitsDescriptor).filter { activeIDs.contains($0.id) }.map { ($0.id, $0.name) })
                for id in activeIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                    let rows = events.filter { $0.habitID == id }
                    guard let name = names[id], let day = rows.compactMap({ try? GregorianDay($0.dayKey) }).max() else { continue }
                    let activeDays = Set(rows.map(\.dayKey)).count
                    let dayText = activeDays == 1 ? "يوم واحد" : activeDays == 2 ? "يومان" : numbers.string(activeDays) + " أيام نشطة"
                    habits.append(.init(id: "habit-\(id)", source: .habits, day: day, title: name,
                                        detail: "سُجّل إنجازها في " + dayText,
                                        route: "madar://bahw/habits/\(id.uuidString)", personalDayID: nil))
                }
            }
        }
        return .init(books: books, quran: quran, habits: habits)
    }
}

/// The add/edit form for a user day. Values are kept as the rule (calendar, month, day, repeat); occurrences are derived.
struct BahwDayDraft: Identifiable, Equatable {
    let id: UUID
    var existing: Bool
    var title = ""
    var hijri = true
    var month = 1
    var day = 1
    var repeats = "yearly"
    var year: Int
    private(set) var storedYear: Int?
    var countFrom: String?
    var countUpAfter = false
    @MainActor init(service: AppBahwService) {
        id = UUID(); existing = false
        let today = service.today
        hijri = service.session.string("core.firstCalendar") != "gregorian"
        let h = service.calendarDays.hijri(today)
        month = hijri ? h.month : today.month; day = hijri ? h.day : today.day; year = hijri ? h.year : today.year
    }
    @MainActor init(service: AppBahwService, row: UpcomingDay) {
        id = row.id
        existing = true
        title = row.title
        hijri = row.calendar == "hijri"
        month = row.month
        day = row.day
        repeats = row.repeats
        countFrom = row.countFromDayKey
        countUpAfter = row.countUpAfter
        storedYear = row.year
        year = row.year ?? (hijri ? service.calendarDays.hijri(service.today).year : service.today.year)
    }

    func rule(year: Int?) -> MadarUpcomingRule {
        .init(calendar: hijri ? .hijri : .gregorian, year: year, month: month, day: day,
              repeats: MadarUpcomingRule.Repeats(rawValue: repeats) ?? .yearly,
              countFrom: countFrom.flatMap { try? GregorianDay($0) }, countUpAfter: repeats == "none" && countUpAfter)
    }
}

struct BahwDaySheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var session: AppSession
    @State private var draft: BahwDayDraft
    @State private var needsOneTimeDate: Bool
    /// What the sheet opened with: the swipe-down is held back once the draft differs, so typed edits are never lost by a stray swipe.
    private let original: BahwDayDraft
    private let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var saving = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    private var lobby: RoomTheme { RoomTheme(room: "bahw", dark: colorScheme == .dark) }
    private var digits: MadarNumberFormatter { .init(style: session.string("core.numerals") == "western" ? .western : .hindi) }
    init(session: AppSession, draft: BahwDayDraft, didSave: @escaping () -> Void) {
        _session = Bindable(session)
        _draft = State(initialValue: draft)
        _needsOneTimeDate = State(initialValue: draft.repeats != "none")
        original = draft
        self.didSave = didSave
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    field("الاسم") {
                        TextField("مثل: ذكرى زواجنا", text: $draft.title).font(MadarTypography.body()).padding(14)
                            .background(lobby.surface, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).stroke(lobby.line) }.accessibilityIdentifier("bahw-day-title")
                    }
                    field("التقويم") {
                        Picker("التقويم", selection: $draft.hijri) { Text("هجري").tag(true); Text("ميلادي").tag(false) }.pickerStyle(.segmented)
                            .onChange(of: draft.hijri) { _, hijri in
                                // The year follows the calendar (a Hijri 1448 is not a Gregorian year); a few days' drift is fine for a default.
                                let converted = hijri ? Double(draft.year - 622) * 1.030684 : Double(draft.year) * 0.970229 + 621.57
                                draft.year = hijri ? min(max(Int(converted.rounded()), 1400), 1500) : min(max(Int(converted.rounded()), 1980), 2080)
                                draft.day = min(draft.day, hijri ? 30 : 31)
                            }
                    }
                    field("يتكرر") {
                        Picker("يتكرر", selection: Binding(get: { draft.repeats }, set: selectRepetition)) {
                            Text("كل سنة").tag("yearly")
                            Text("كل شهر").tag("monthly")
                            Text("مرة واحدة").tag("none")
                        }.pickerStyle(.segmented)
                            .accessibilityIdentifier("bahw-day-repeats")
                    }
                    HStack(spacing: 12) {
                        field("اليوم") {
                            Picker("اليوم", selection: $draft.day) { ForEach(1...(draft.hijri ? 30 : 31), id: \.self) { Text(digits.string($0)).tag($0) } }.pickerStyle(.menu).accessibilityIdentifier("bahw-day-day")
                        }
                        if draft.repeats != "monthly" {
                            field("الشهر") {
                                Picker("الشهر", selection: $draft.month) {
                                    ForEach(1...12, id: \.self) { Text((draft.hijri ? AppBahwService.hijriMonths : AppBahwService.gregorianMonths)[$0 - 1]).tag($0) }
                                }.pickerStyle(.menu).accessibilityIdentifier("bahw-day-month")
                            }
                        }
                        if draft.repeats == "none" {
                            field("السنة") {
                                Stepper(digits.string(draft.year) + (draft.hijri ? "هـ" : "م"), value: $draft.year, in: (draft.hijri ? 1400...1500 : 1980...2080)).font(MadarTypography.body()).accessibilityIdentifier("bahw-day-year")
                            }
                        }
                    }
                    if draft.repeats == "none" {
                        // Owner, 25 Oct: a one-time day may keep counting the days since it.
                        Toggle(isOn: $draft.countUpAfter) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("واصل العدّ بعد الموعد").font(MadarTypography.body())
                                Text(draft.countUpAfter ? "يبقى بعد يومه ويعدّ الأيام التي مضت" : "يختفي بعد يومه").font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk)
                            }
                        }.padding(14).background(lobby.surface, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).stroke(lobby.line) }
                            .accessibilityIdentifier("bahw-day-count-up")
                    }
                    if let next = previewOccurrence { MadarDateLabel(session.dateLabels(next)).accessibilityIdentifier("bahw-day-date-preview") }
                    Text("إذا كان الشهر أقصر، يأتي الموعد في آخر يوم منه.").font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk)
                    if let failure { Text(failure).font(MadarTypography.caption()).foregroundStyle(lobby.ink) }
                    Button { save() } label: {
                        Text("احفظ").font(MadarTypography.section()).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(lobby.onAccent).background(lobby.accentFill, in: .capsule)
                    }.buttonStyle(.madarPlain).disabled(saving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("bahw-day-save")
                    if draft.existing {
                        Button(role: .destructive) { confirmingDelete = true } label: { Text("احذف اليوم").font(MadarTypography.section()).frame(maxWidth: .infinity, minHeight: 46) }
                            .buttonStyle(.madarPlain).accessibilityIdentifier("bahw-day-delete")
                            // Audit 28 Oct: a one-tap delete now asks first, like the other deletes in Madar.
                            .madarSwipeConfirm(isPresented: $confirmingDelete, title: "تحذف «" + draft.title + "»؟", message: "يختفي من صفحة السنة.", action: "احذف اليوم") { remove() }
                    }
                }.padding(18).disabled(saving)
            }
            .background(lobby.background).foregroundStyle(lobby.ink)
            .navigationTitle(draft.existing ? "عدّل اليوم" : "يوم يهمّك").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") {
                        if draft == original { dismiss() } else { confirmingDiscard = true }
                    }.madarWaitsForSave().accessibilityIdentifier("bahw-day-cancel")
                }
            }
            .alert("تتجاهل تعديلك؟", isPresented: $confirmingDiscard) {
                Button("تجاهل التعديل", role: .destructive) { dismiss() }
                Button("أكمل التعديل", role: .cancel) {}
            }
        }.tint(lobby.accent)
            .madarSheetLock(saving: saving, draft: draft != original)
    }
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).font(MadarTypography.caption()).foregroundStyle(lobby.secondaryInk); content() }
    }
    private var previewOccurrence: GregorianDay? {
        let service = AppBahwService(session: session)
        return draft.rule(year: draft.year).counter(today: service.today, service.calendarDays)?.occurrence
    }
    private func selectRepetition(_ repeats: String) {
        guard draft.repeats != repeats else { return }
        if repeats == "none", needsOneTimeDate, let upcoming = previewOccurrence {
            // Keep the next occurrence shown for the repeating rule, including after its month has passed this year.
            if draft.hijri {
                let date = AppBahwService(session: session).calendarDays.hijri(upcoming)
                draft.year = date.year
                draft.month = date.month
            } else {
                draft.year = upcoming.year
                draft.month = upcoming.month
            }
            needsOneTimeDate = false
        }
        draft.repeats = repeats
    }
    private func save() {
        let today = AppBahwService(session: session).today
        var payload: [String: MadarCore.JSONValue] = ["id": .string(draft.id.uuidString), "title": .string(draft.title), "calendar": .string(draft.hijri ? "hijri" : "greg"),
                                            "month": .number(Double(draft.month)), "day": .number(Double(draft.day)), "repeats": .string(draft.repeats), "countFromDayKey": .string(draft.countFrom.flatMap { $0.isEmpty ? nil : $0 } ?? today.description)]
        if draft.repeats == "none" { payload["year"] = .number(Double(draft.year)); payload["countUpAfter"] = .bool(draft.countUpAfter) }
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await session.executeDiaryCommand("bahw.saveUpcomingDay", payload: payload)
                didSave()
                dismiss()
            }
            catch { failure = "لم يُحفظ اليوم. " + madarUserDetail(error) }
        }
    }
    private func remove() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await session.executeDiaryCommand("bahw.deleteUpcomingDay", payload: ["id": .string(draft.id.uuidString)]); dismiss() }
            catch { failure = "لم يُحذف اليوم. " + madarUserDetail(error) }
        }
    }
}
