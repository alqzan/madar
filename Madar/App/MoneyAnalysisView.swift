import SwiftUI
import MadarCore
import MadarDesign
import MadarMoney

/// «التحليل» (`mal/22-Z-R18-ana-1`, `23-Z-R18-ana-1x`): the cycle or the week as a written report — the days as columns
/// against «يومك», where the spending went against each limit, the pace, the days kept within «يومك», and the merchants.
/// Reads the same ledger as «السجل» and V10's category definition; writes nothing.
struct MoneyAnalysisView: View {
    let app: AppSession
    @Binding var revealed: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var period: MoneyAnalysisPeriod?
    @State private var merchantName: String?
    @State private var offset = 0
    @State private var reading: MoneyAnalysisReading?
    @State private var empty = false
    @State private var failure: String?
    @State private var isRefreshing = false
    @State private var loadTask: Task<Void, Never>?
    @State private var activeLoadID = UUID()
    @State private var selected: GregorianDay?
    @State private var grown = false
    @State private var aiComposerOpen = false
    @State private var aiAvailability: MadarAIAvailability = .checking
    private var theme: RoomTheme { .init(room: "mal", dark: colorScheme == .dark) }
    private var service: AppMoneyService { .init(app: app) }
    private var visible: Bool { revealed || !app.bool("core.hideMoneyUntilTouch") }
    private var canReadMoney: Bool { app.protectedDataAuthorized }
    private func amount(_ n: Int) -> String { visible ? service.amount(n) : "•••" }
    /// Averages and «نحو» projections read in whole currency units; the halalas would claim a precision they lack.
    private func approx(_ n: Int) -> String {
        var scale = 1; for _ in 0..<(CurrencyExponents.specified.exponent(app.string("core.currency")) ?? 2) { scale *= 10 }
        return amount(AnalysisEngine.roundedDivision(n, by: scale) * scale)
    }
    private var current: MoneyAnalysisPeriod { period ?? (app.string("mal.analysisDefault") == "week" ? .week : .cycle) }
    private var gregorianFirst: Bool { app.string("core.firstCalendar") == "gregorian" }
    /// The binding colours of «التصنيفات والحدود», in category order, so a category looks the same on both screens.
    private func tint(_ index: Int?) -> Color {
        guard let index else { return theme.color("rod") }
        return [theme.color("reserveText"), theme.color("surplus"), theme.color("accent"), theme.color("bills"), theme.secondaryInk][index % 5]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if isRefreshing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("نحدّث التحليل…").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                            .accessibilityIdentifier("money-analysis-refreshing")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8).background(theme.surface, in: Capsule())
                    .transition(reduceMotion ? .identity : .opacity)
                } else if let failure, reading != nil {
                    Text(failure).font(MadarTypography.fine()).foregroundStyle(theme.color("dueText"))
                        .accessibilityIdentifier("money-analysis-refresh-failed")
                }
                if !empty { periodPicker }
                if let reading {
                    summary(reading)
                    if !visible { Button { revealed = true } label: { Text("أظهر الأرقام").font(MadarTypography.caption()).frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("money-analysis-reveal") }
                    categories(reading)
                    if visible, canReadMoney,
                       (aiAvailability == .ready || aiAvailability == .needsDownload) {
                        Button {
                            aiComposerOpen = true
                        } label: {
                            Label(
                                aiAvailability == .ready ? "اسأل عن مالك" : "جهّز المساعد على جهازك",
                                systemImage: "sparkles"
                            )
                                .font(MadarTypography.caption()).foregroundStyle(theme.color("reserveText"))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(theme.surface, in: Capsule())
                                .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .buttonStyle(.madarPlain)
                        .accessibilityIdentifier("money-analysis-ai")
                    }
                    chart(reading)
                    DoubleRule().stroke(theme.color("reserveText"), lineWidth: 0.8).frame(height: 3).padding(.vertical, 4)
                    cards(reading)
                    merchants(reading)
                } else if empty { emptyPage }
                else if let failure {
                    Text(failure).font(MadarTypography.body()).accessibilityIdentifier("money-analysis-refresh-failed")
                    Button("أعِد المحاولة", action: load).frame(minHeight: 44)
                }
                else { ProgressView().frame(maxWidth: .infinity, minHeight: 240) }
            }.padding(.horizontal, 16).padding(.bottom, 30).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(theme.background.ignoresSafeArea()).foregroundStyle(theme.ink).environment(\.roomTheme, theme).toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(isPresented: Binding(get: { merchantName != nil }, set: { if !$0 { merchantName = nil } })) {
                if let merchantName { MoneyMerchantView(app: app, name: merchantName, visible: visible).environment(\.roomTheme, theme) }
            }
            .sheet(isPresented: $aiComposerOpen, onDismiss: {
                if scenePhase == .active {
                    Task { aiAvailability = await MadarAIAvailabilityChecker.check() }
                }
            }) {
                let initialScope: MadarAIAnalysisScope = current == .week ? .week : current == .cycle && (reading?.offset ?? 0) == 0 ? .cycle : .custom
                let range = initialScope == .custom ? reading.map { MadarAIDateRange(first: $0.first, last: min($0.last, $0.today)) } : nil
                MadarAIAnalysisSheet(app: app, kind: .money, initialScope: initialScope,
                                     initialDay: reading?.first, initialRange: range)
                    .environment(\.roomTheme, theme)
            }
            .task {
                load()
                aiAvailability = await MadarAIAvailabilityChecker.check()
            }
            .onChange(of: app.moneyRevision) {
                load()
                aiAvailability = .checking
                Task { aiAvailability = await MadarAIAvailabilityChecker.check() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { aiComposerOpen = false }
                else {
                    aiAvailability = .checking
                    Task { aiAvailability = await MadarAIAvailabilityChecker.check() }
                }
            }
            .onChange(of: visible) { _, isVisible in if !isVisible { aiComposerOpen = false } }
            .onChange(of: canReadMoney) { _, canRead in
                if !canRead { aiComposerOpen = false }
                else { Task { aiAvailability = await MadarAIAvailabilityChecker.check() } }
            }
            .onDisappear { loadTask?.cancel() }
            .accessibilityIdentifier("money-analysis")
    }

    // MARK: Header, period

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.title3).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: .circle) }
                .buttonStyle(.madarPlain).accessibilityLabel("إغلاق").accessibilityIdentifier("money-analysis-close")
            Text("التحليل").font(.custom("thmanyahserifdisplay-Bold", size: 28, relativeTo: .title)).accessibilityAddTraits(.isHeader)
            Spacer()
        }.padding(.top, 8)
    }
    private var periodPicker: some View {
        HStack(spacing: 4) {
            ForEach([MoneyAnalysisPeriod.week, .cycle, .month, .year]) { p in
                Button { guard p != current else { return }; period = p; offset = 0; selected = nil; load() } label: {
                    Text(p == .week ? "الأسبوع" : p == .cycle ? "الدورة" : p == .month ? "الشهر" : "السنة").font(MadarTypography.section()).frame(maxWidth: .infinity, minHeight: 44)
                        .background(p == current ? theme.ink : Color.clear, in: Capsule()).foregroundStyle(p == current ? theme.background : theme.ink)
                }.buttonStyle(.madarPlain).accessibilityAddTraits(p == current ? .isSelected : []).accessibilityIdentifier("money-analysis-period-" + p.rawValue)
            }
        }.padding(4).background(theme.color("glass"), in: Capsule())
    }

    // MARK: The headline

    private func rangeLabels(_ r: MoneyAnalysisReading) -> MadarDateLabels {
        let a = app.dateLabels(r.first, compact: true), b = app.dateLabels(r.last, compact: true)
        return .init(primary: a.primary + " ← " + b.primary, secondary: a.secondary + " ← " + b.secondary)
    }
    private func summary(_ r: MoneyAnalysisReading) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                let range = rangeLabels(r)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title + "، " + range.primary).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                    Text(range.secondary).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("money-analysis-range")
                Spacer(minLength: 4)
                Button { offset -= 1; selected = nil; load() } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle) }
                    .buttonStyle(.madarPlain).disabled(!r.canGoBack).opacity(r.canGoBack ? 1 : 0.3).accessibilityLabel(r.period == .week ? "الأسبوع السابق" : r.period == .month ? "الشهر السابق" : r.period == .year ? "السنة السابقة" : "الدورة السابقة").accessibilityIdentifier("money-analysis-previous")
                Button { offset = min(0, offset + 1); selected = nil; load() } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle) }
                    .buttonStyle(.madarPlain).disabled(r.offset >= 0).opacity(r.offset < 0 ? 1 : 0.3).accessibilityLabel(r.period == .week ? "الأسبوع التالي" : r.period == .month ? "الشهر التالي" : r.period == .year ? "السنة التالية" : "الدورة التالية").accessibilityIdentifier("money-analysis-next")
            }
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(figure: amount(r.spentMinor)).font(.custom("thmanyahserifdisplay-Black", size: 62, relativeTo: .largeTitle)).lineLimit(1).minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(figure: "من " + amount(r.allowanceMinor)).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
                        if r.running { Text("حتى اليوم").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk) }
                    }.fixedSize()
                }.accessibilityElement(children: .combine).accessibilityLabel("صرفت من يومك " + amount(r.spentMinor) + " من " + amount(r.allowanceMinor) + (r.running ? " حتى اليوم" : "")).accessibilityIdentifier("money-analysis-spent")
                Spacer(minLength: 6)
                if let c = r.comparison { comparisonBox(c) }
            }
        }
    }
    private func comparisonBox(_ c: MoneyAnalysisComparison) -> some View {
        let percent = c.percent ?? 0
        let tone = !visible || c.percent == nil ? theme.line : percent < 0 ? theme.color("surplusText") : percent > 0 ? theme.color("dueText") : theme.ink
        let value = percent == 0 ? "كما هو" : (percent < 0 ? "−" : "+") + service.digits.string(abs(percent)) + "٪"
        return VStack(spacing: 2) {
            // Review 02 ١١: without a period of the same length there is no figure, only the quiet reason.
            if c.percent != nil {
                Text(visible ? value : "•••").font(.custom("thmanyahserifdisplay-Bold", size: 26, relativeTo: .title2)).foregroundStyle(visible ? tone : theme.secondaryInk).environment(\.layoutDirection, .leftToRight)
            }
            Text(c.label).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: 150)
            .overlay { RoundedRectangle(cornerRadius: 4).stroke(tone.opacity(0.85), lineWidth: 1.2) }
            .accessibilityElement(children: .combine).accessibilityIdentifier("money-analysis-compare")
    }

    // MARK: Days against «يومك»

    private func chosen(_ r: MoneyAnalysisReading) -> MoneyLogDay? {
        r.days.first { $0.day == selected } ?? r.days.last { $0.day <= r.today } ?? r.days.first
    }
    /// The chart's column index for the selected day, so a scrub and a tap write the same `selected`.
    private func dayIndex(_ r: MoneyAnalysisReading) -> Binding<Int?> {
        Binding(
            get: { r.days.firstIndex { $0.day == selected } },
            set: { index in if let index, r.days.indices.contains(index) { selected = r.days[index].day } }
        )
    }
    @ViewBuilder private func chart(_ r: MoneyAnalysisReading) -> some View {
        if dynamicType.isAccessibilitySize {
            VStack(spacing: 8) {
                ForEach(r.days.filter { $0.day <= r.today }) { d in
                    HStack { MadarDateLabel(app.dateLabels(d.day, weekday: true)); Spacer(); Text(figure: amount(d.spentMinor) + " من " + (d.dailyMinor.map(amount) ?? "غير معروف")) }.font(MadarTypography.body())
                }
            }.accessibilityIdentifier("money-analysis-days")
        } else if r.period == .year {
            yearBars(r)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                bars(r).frame(height: r.period == .week ? 178 : 196)
                if let d = chosen(r) { dayLine(d, r) }
            }
        }
    }
    /// FB-39: a year reads as its twelve months, each against what «يومك» allowed in it.
    private func yearBars(_ r: MoneyAnalysisReading) -> some View {
        let months = Dictionary(grouping: r.days.filter { $0.day <= r.today }, by: \.day.month)
        let rows = (1...12).map { m in (month: m, spent: months[m]?.reduce(0) { $0 + $1.spentMinor } ?? 0, allowed: months[m]?.reduce(0) { $0 + ($1.dailyMinor ?? 0) } ?? 0, has: months[m] != nil) }
        let peak = max(1, rows.map { max($0.spent, $0.allowed) }.max() ?? 1)
        let formatter: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "ar"); f.timeZone = .gmt; f.dateFormat = "MMMM"; return f }()
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(rows, id: \.month) { row in
                let name = (try? GregorianDay(year: r.first.year, month: row.month, day: 1)).map { formatter.string(from: $0.date(in: .gmt).addingTimeInterval(43200)) } ?? ""
                HStack(spacing: 10) {
                    Text(name).font(MadarTypography.caption()).frame(width: 64, alignment: .leading)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            if row.allowed > 0 { Capsule().stroke(theme.line, lineWidth: 1).frame(width: proxy.size.width * CGFloat(Double(row.allowed) / Double(peak))) }
                            Capsule().fill(row.allowed > 0 && row.spent > row.allowed ? theme.color("due") : theme.color("surplus"))
                                .frame(width: visible && row.has ? max(row.spent > 0 ? 3 : 0, proxy.size.width * CGFloat(Double(max(0, row.spent)) / Double(peak))) : 0)
                        }
                    }.frame(height: 12)
                    Text(figure: row.has && visible ? amount(row.spent) : row.has ? "•••" : "—").font(MadarTypography.fine()).frame(width: 78, alignment: .trailing)
                }.frame(minHeight: 24).accessibilityElement(children: .combine).accessibilityIdentifier("money-analysis-month-" + String(row.month))
            }
            Text("الإطار ما أتاحه «يومك» في الشهر؛ الأحمر شهر تجاوزه.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("money-analysis-year")
    }
    private func bars(_ r: MoneyAnalysisReading) -> some View {
        let line = r.dailyLineMinor
        let peak = max(r.days.map(\.spentMinor).max() ?? 0, line ?? 0, 1)
        let scale = Double(peak) * 1.12
        let week = r.period == .week
        return GeometryReader { proxy in
            let labelBand: CGFloat = 22, axis: CGFloat = week ? 22 : 34
            let plot = proxy.size.height - labelBand - axis - 4
            let gap: CGFloat = week ? 10 : 3, count = CGFloat(max(1, r.days.count))
            // Every column the same width; labels may overflow their column without widening it.
            let column = max(2, (proxy.size.width - gap * (count - 1)) / count)
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(Array(r.days.enumerated()), id: \.element.id) { index, d in
                        bar(d, index: index, r: r, scale: scale, plot: plot, labelBand: labelBand, axis: axis, line: line).frame(width: column)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let line, visible {
                    let y = labelBand + plot - plot * CGFloat(Double(line) / scale)
                    DashLine().stroke(theme.color("reserveText"), style: .init(lineWidth: 1, dash: [4, 3])).frame(height: 1).offset(y: y).allowsHitTesting(false)
                    Text(figure: amount(line) + " يوميًا").font(MadarTypography.fine()).foregroundStyle(theme.color("reserveText"))
                        .padding(.horizontal, 3).background(theme.background.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .trailing).offset(y: y - 18).allowsHitTesting(false).accessibilityIdentifier("money-analysis-line")
                }
                Rectangle().fill(theme.ink).frame(height: 1.5).offset(y: labelBand + plot).allowsHitTesting(false)
            }
        }.onAppear { if reduceMotion { grown = true } else { withAnimation(.easeOut(duration: 0.55)) { grown = true } } }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: r.first)
            // «رسوم تلمسها»: dragging sideways moves the selection across the days; the detail card below follows.
            .chartScrub(count: r.days.count, selection: dayIndex(r), gap: week ? 10 : 3, keepsSelection: true)
            .accessibilityElement(children: .contain).accessibilityIdentifier("money-analysis-chart")
    }
    private func bar(_ d: MoneyLogDay, index: Int, r: MoneyAnalysisReading, scale: Double, plot: CGFloat, labelBand: CGFloat, axis: CGFloat, line: Int?) -> some View {
        let week = r.period == .week
        let future = d.day > r.today
        let over = !future && d.within == .missed
        let isSelected = chosen(r)?.day == d.day
        let height = visible && !future ? max(d.spentMinor > 0 ? 3 : 0, plot * CGFloat(Double(max(0, d.spentMinor)) / scale)) : 0
        let fill = over ? theme.color("due") : d.within == .pending ? theme.secondaryInk.opacity(0.45) : theme.color("surplus")
        let showLabel = visible && !future && (week || over || isSelected)
        let pair = DualDate(instant: d.day.date(in: app.activePlace.timeZone).addingTimeInterval(43200), timeZone: app.activePlace.timeZone,
                            source: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: Int(app.number("core.hijriOffset")))
        let primaryDay = gregorianFirst ? pair.gregorian.day : pair.hijri.day, secondaryDay = gregorianFirst ? pair.hijri.day : pair.gregorian.day
        return Button { selected = d.day } label: {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(figure: showLabel ? amount(d.spentMinor) : " ").font(week ? MadarTypography.section() : .custom("thmanyahsans-Bold", size: 11, relativeTo: .caption2))
                    .foregroundStyle(over ? theme.color("dueText") : theme.ink).lineLimit(1).fixedSize().frame(height: 18).padding(.bottom, 3)
                ZStack(alignment: .bottom) {
                    if future, let line, visible {
                        UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3).stroke(theme.line, style: .init(lineWidth: 1, dash: [3, 3]))
                            .frame(height: plot * CGFloat(Double(line) / scale))
                    }
                    UnevenRoundedRectangle(topLeadingRadius: week ? 4 : 2, topTrailingRadius: week ? 4 : 2).fill(fill)
                        .frame(height: grown ? height : 0)
                        .overlay { if isSelected && !future { UnevenRoundedRectangle(topLeadingRadius: week ? 4 : 2, topTrailingRadius: week ? 4 : 2).stroke(theme.color("reserve"), lineWidth: week ? 2.5 : 1.5) } }
                }.frame(height: min(plot, max(height, future && visible ? plot * CGFloat(Double(line ?? 0) / scale) : 0, 1)), alignment: .bottom)
                VStack(spacing: 0) {
                    if week { Text(weekday(d.day)).font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.85) }
                    else if index % 5 == 0 || d.day == r.last {
                        Text(service.digits.string(primaryDay)).font(MadarTypography.fine()).fixedSize()
                        Text(service.digits.string(secondaryDay)).font(.custom("thmanyahsans-Regular", size: 11, relativeTo: .caption2)).foregroundStyle(theme.secondaryInk).fixedSize()
                    }
                }.frame(height: axis, alignment: .top).padding(.top, 4)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.madarPlain)
            .accessibilityLabel(app.dateLabels(d.day, weekday: true).combined + "، " + (future ? "يوم قادم" : "صرفت " + amount(d.spentMinor) + " من " + (d.dailyMinor.map(amount) ?? "يومية غير معروفة")) + (d.pending > 0 ? "، يحتاج قرارًا" : ""))
            .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityIdentifier("money-analysis-day-" + d.id)
    }
    private func dayLine(_ d: MoneyLogDay, _ r: MoneyAnalysisReading) -> some View {
        let labels = app.dateLabels(d.day, compact: true, weekday: true)
        let judgement: (String, Color) = {
            guard d.day <= r.today else { return ("لم يأتِ بعد", theme.secondaryInk) }
            guard let daily = d.dailyMinor else { return ("لا يومية معروفة لهذا اليوم", theme.secondaryInk) }
            if d.pending > 0 { return ("معلّق حتى تقرّر في رسائله", theme.secondaryInk) }
            guard visible else { return ("من " + amount(daily), theme.secondaryInk) }
            let gap = d.spentMinor - daily
            return gap > 0 ? ("فوق يومك بـ" + amount(gap), theme.color("dueText")) : gap == 0 ? ("على يومك تمامًا", theme.color("surplusText")) : ("دون يومك بـ" + amount(-gap), theme.color("surplusText"))
        }()
        return HStack(alignment: .center, spacing: 10) {
            Rectangle().fill(theme.color("reserve")).frame(width: 3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(labels.primary).font(MadarTypography.section())
                Text(labels.secondary).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                if d.day <= r.today { Text(figure: amount(d.spentMinor)).font(.custom("thmanyahserifdisplay-Bold", size: 22, relativeTo: .title3)) }
                Text(judgement.0).font(MadarTypography.fine()).foregroundStyle(judgement.1)
            }
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 2)
            .accessibilityElement(children: .combine).accessibilityIdentifier("money-analysis-selected")
    }
    private func weekday(_ day: GregorianDay) -> String {
        MoneyWeekdayFormatter.string(day, timeZone: app.activePlace.timeZone, format: "EEEE").replacingOccurrences(of: "ال", with: "", options: .anchored)
    }

    // MARK: Where the spending went

    private func categories(_ r: MoneyAnalysisReading) -> some View {
        let rows = r.categories, positive = rows.filter { $0.spentMinor > 0 }
        let total = max(1, positive.reduce(0) { $0 + $1.spentMinor })
        let scale = max(1, rows.map { max($0.spentMinor, $0.capMinor ?? 0) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                Text("أين راح صرفك؟").font(.custom("Amiri-Bold", size: 27, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                Spacer()
                if rows.contains(where: { $0.capMinor != nil }) {
                    HStack(spacing: 4) { Rectangle().fill(theme.ink).frame(width: 2, height: 12); Text(r.period == .cycle ? "الخط حدّك" : "الخط حصة الفترة من حدّك") }
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
            }
            if rows.isEmpty {
                Text(r.running ? "لا مصروف مسجّل في هذه الفترة بعد." : "لا مصروف مسجّل في هذه الفترة.").font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).accessibilityIdentifier("money-analysis-categories-empty")
            } else {
                if visible {
                    GeometryReader { proxy in
                        HStack(spacing: 2) {
                            ForEach(positive) { c in Rectangle().fill(tint(c.tint)).frame(width: max(2, (proxy.size.width - CGFloat(positive.count - 1) * 2) * CGFloat(c.spentMinor) / CGFloat(total))) }
                        }
                    }.frame(height: 20).accessibilityHidden(true)
                }
                ForEach(rows) { c in categoryRow(c, scale: scale) }
                if r.categoriesTotalMinor != r.spentMinor {
                    Text(figure: "المجموع " + amount(r.categoriesTotalMinor) + "، ويشمل ما صُرف من المظاريف لا من يومك وحده.").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("money-analysis-categories")
    }
    private func categoryRow(_ c: MoneyAnalysisCategory, scale: Int) -> some View {
        let gap = c.capMinor.map { c.spentMinor - $0 }
        return HStack(spacing: 10) {
            Text(c.name).font(.custom("thmanyahsans-Bold", size: 17, relativeTo: .body)).lineLimit(1).minimumScaleFactor(0.75).frame(width: 92, alignment: .leading)
            GeometryReader { proxy in
                let w = proxy.size.width
                // Drawn left-to-right with trailing alignment, so the bar grows from the right edge as Arabic reads.
                ZStack(alignment: .trailing) {
                    Rectangle().fill(theme.color("glass")).frame(height: 18)
                    Rectangle().fill(tint(c.tint)).frame(width: visible ? max(2, w * CGFloat(max(0, c.spentMinor)) / CGFloat(scale)) : 0, height: 18)
                    if let cap = c.capMinor, visible {
                        Rectangle().fill(theme.ink).frame(width: 2, height: 26).offset(x: -max(0, min(w - 2, w * CGFloat(cap) / CGFloat(scale) - 1)))
                    }
                }.frame(width: w, height: 26).environment(\.layoutDirection, .leftToRight)
            }.frame(height: 26)
            Text(figure: amount(c.spentMinor)).font(.custom("thmanyahserifdisplay-Bold", size: 18, relativeTo: .body)).lineLimit(1).minimumScaleFactor(0.7).frame(width: 66, alignment: .trailing)
            Group {
                if let gap, visible { Text((gap > 0 ? "+" : gap < 0 ? "−" : "") + approx(abs(gap))).foregroundStyle(gap > 0 ? theme.color("dueText") : theme.color("surplusText")).environment(\.layoutDirection, .leftToRight) }
                else if gap == nil { Text("بلا حد").foregroundStyle(theme.secondaryInk) }
                else { Text("•••") }
            }.font(.custom("thmanyahsans-Bold", size: 13, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.85).frame(width: 50, alignment: .trailing)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(c.name + "، " + amount(c.spentMinor) + (c.capMinor.map { "، الحد " + amount($0) } ?? "، بلا حد") + (gap.map { visible ? ($0 > 0 ? "، فوقه بـ" + service.amount($0) : "، دونه بـ" + service.amount(-$0)) : "" } ?? ""))
            .accessibilityIdentifier("money-analysis-category-" + c.name)
    }

    // MARK: Pace and days within «يومك»

    private func cards(_ r: MoneyAnalysisReading) -> some View {
        Group {
            if dynamicType.isAccessibilitySize { VStack(spacing: 12) { paceCard(r); withinCard(r) } }
            else { HStack(alignment: .top, spacing: 12) { paceCard(r).frame(maxWidth: .infinity); withinCard(r).frame(maxWidth: .infinity) }.fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func card<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(MadarTypography.section())
            content()
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(theme.color("surface2"))
            .overlay { RoundedRectangle(cornerRadius: 3).stroke(theme.line, lineWidth: 1.2) }
            .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
    private func paceCard(_ r: MoneyAnalysisReading) -> some View {
        card("وتيرتك", id: "money-analysis-pace") {
            if let pace = r.pace {
                if !dynamicType.isAccessibilitySize {
                    PaceGauge(ratio: visible && pace.averageDailyMinor > 0 ? Double(pace.averageSpentMinor) / Double(pace.averageDailyMinor) : 1, under: theme.color("surplus"), over: theme.color("due"),
                              needle: theme.ink, track: theme.color("glass"), animate: !reduceMotion)
                        .frame(height: 82).frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(approx(pace.averageSpentMinor)).font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .title3))
                        Text("متوسط صرفك").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(approx(pace.averageDailyMinor)).font(.custom("thmanyahserifdisplay-Bold", size: 20, relativeTo: .title3)).foregroundStyle(theme.color("reserveText"))
                        Text("يومك").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                    }
                }
                if let left = pace.projectedLeftMinor {
                    Text(left >= 0 ? "على هذه الوتيرة يبقى من يومياتك نحو " + approx(left) + " عند الراتب" : "على هذه الوتيرة تتجاوز يومياتك بنحو " + approx(-left) + " عند الراتب")
                        .font(MadarTypography.fine()).foregroundStyle(left >= 0 ? theme.color("surplusText") : theme.color("dueText")).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("money-analysis-projection")
                }
            } else {
                Text("تظهر الوتيرة بعد " + service.dayCount(AnalysisEngine.minimumPaceDays) + " معروفة النتيجة.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func withinCard(_ r: MoneyAnalysisReading) -> some View {
        card("ضمن يومك", id: "money-analysis-within") {
            if r.judgedDays > 0 {
                HStack {
                    Spacer()
                    ZStack {
                        Circle().stroke(theme.color("glass"), lineWidth: 9)
                        Circle().trim(from: 0, to: visible ? CGFloat(r.metDays) / CGFloat(r.judgedDays) : 0).stroke(theme.color("reserve"), style: .init(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                            .overlay { Circle().trim(from: 0, to: visible ? CGFloat(r.metDays) / CGFloat(r.judgedDays) : 0).stroke(theme.color("reserveText"), lineWidth: 0.6).rotationEffect(.degrees(-90)) }
                        VStack(spacing: 0) {
                            Text(visible ? service.digits.string(r.metDays) : "•••").font(.custom("thmanyahserifdisplay-Black", size: 32, relativeTo: .title))
                            Text("من " + (visible ? service.dayCount(r.judgedDays) : "•••")).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                        }
                    }.frame(width: 104, height: 104)
                    Spacer()
                }
                Text(r.pendingDays > 0 ? "معلّق حتى تقرّر: " + service.dayCount(r.pendingDays) : r.running ? "من الأيام المنقضية" : "من أيام الدورة")
                    .font(MadarTypography.fine()).foregroundStyle(r.pendingDays > 0 ? theme.secondaryInk : theme.color("surplusText")).frame(maxWidth: .infinity)
            } else {
                Text("لم يكتمل الحكم على أي يوم في هذه الدورة بعد.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Merchants

    private func merchants(_ r: MoneyAnalysisReading) -> some View {
        let top = r.merchants, peak = max(1, top.first?.amountMinor ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("أكثر من صرفت عندهم").font(MadarTypography.section()).foregroundStyle(theme.secondaryInk).accessibilityAddTraits(.isHeader)
            if top.isEmpty {
                Text("لا متجر في هذه الفترة بعد.").font(MadarTypography.caption()).foregroundStyle(theme.secondaryInk)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { index, m in
                        Button { merchantName = m.name } label: { VStack(spacing: 4) {
                            Text(figure: amount(m.amountMinor)).font(.custom("thmanyahserifdisplay-Bold", size: 18, relativeTo: .body)).lineLimit(1).minimumScaleFactor(0.62)
                            UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16)
                                .fill(index == 0 ? theme.color("reserve") : theme.color("glass").mix(with: theme.color("reserve"), by: 0.18))
                                .overlay { if index == 0 { UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16).stroke(theme.color("reserveText"), lineWidth: 1) } }
                                .frame(height: visible ? 22 + 32 * CGFloat(m.amountMinor) / CGFloat(peak) : 36)
                            Text(m.name).font(.custom("thmanyahsans-Bold", size: 13, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.85)
                            Text(visible ? service.times(m.count) : "•••").font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle()) }.buttonStyle(.madarPlain).accessibilityElement(children: .combine).accessibilityIdentifier("money-analysis-merchant-" + m.name)
                    }
                    ForEach(top.count..<5, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }.padding(.top, 6)
    }

    private var emptyPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "chart.bar.xaxis").font(.title2).foregroundStyle(theme.color("reserveText"))
            Text("يبدأ التحليل مع دورتك الأولى").font(MadarTypography.cardTitle())
            Text("مصروفك اليومي وأبرز التجار.")
                .font(MadarTypography.body()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface).accessibilityIdentifier("money-analysis-empty")
    }

    @MainActor private func load() {
        aiComposerOpen = false
        loadTask?.cancel()
        let requestID = UUID(), requestedPeriod = current, requestedOffset = offset
        activeLoadID = requestID
        failure = nil
        if reduceMotion { isRefreshing = true }
        else { withAnimation(.easeInOut(duration: 0.18)) { isRefreshing = true } }
        loadTask = Task {
            do {
                let next = try await service.loadAnalysisOffMain(period: requestedPeriod, offset: requestedOffset)
                guard !Task.isCancelled, activeLoadID == requestID else { return }
                if reduceMotion { reading = next }
                else { withAnimation(.easeInOut(duration: 0.18)) { reading = next } }
                empty = next == nil
                failure = nil
                if let next { offset = next.offset }
            } catch is CancellationError {
                return
            } catch {
                guard activeLoadID == requestID else { return }
                let displayedRequestMatches = reading.map { $0.period == requestedPeriod && $0.offset == requestedOffset } ?? false
                if !displayedRequestMatches { reading = nil }
                failure = "لم تكتمل قراءة التحليل. حاول مرة أخرى."
                if reading == nil { empty = false }
            }
            guard activeLoadID == requestID else { return }
            if reduceMotion { isRefreshing = false }
            else { withAnimation(.easeInOut(duration: 0.18)) { isRefreshing = false } }
            loadTask = nil
        }
    }
}

/// «وتيرتك»: a half dial from «لا شيء» to twice «يومك»; the needle stands upright when the average equals «يومك».
private struct PaceGauge: View {
    var ratio: Double
    var under: Color
    var over: Color
    var needle: Color
    var track: Color
    var animate: Bool
    @State private var shown = false
    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width / 2, proxy.size.height) - 8
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height - 4)
            let clamped = min(2, max(0, shown ? ratio : 1))
            ZStack {
                Arc(from: 180, to: 360, center: center, radius: radius).stroke(track, style: .init(lineWidth: 14))
                // Read right to left like the page: «دون يومك» on the right, «فوقه» on the left.
                Arc(from: 270, to: 360, center: center, radius: radius).stroke(under, style: .init(lineWidth: 14))
                Arc(from: 180, to: 270, center: center, radius: radius).stroke(over.opacity(0.55), style: .init(lineWidth: 14))
                Path { p in
                    let angle = Angle.degrees(360 - 90 * clamped).radians
                    p.move(to: center); p.addLine(to: CGPoint(x: center.x + cos(angle) * (radius - 4), y: center.y + sin(angle) * (radius - 4)))
                }.stroke(needle, style: .init(lineWidth: 2.5, lineCap: .round))
                Circle().fill(needle).frame(width: 11, height: 11).position(center)
            }.environment(\.layoutDirection, .leftToRight)
        }.onAppear { if animate { withAnimation(.spring(duration: 0.8, bounce: 0.25)) { shown = true } } else { shown = true } }
    }
    private struct Arc: Shape {
        var from: Double, to: Double, center: CGPoint, radius: CGFloat
        func path(in rect: CGRect) -> Path { Path { p in p.addArc(center: center, radius: radius, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false) } }
    }
}
