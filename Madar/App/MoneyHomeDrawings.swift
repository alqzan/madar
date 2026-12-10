import SwiftUI
import MadarCore
import MadarDesign
import MadarMoney
import MadarCommands

/// «Load Bars» (owner, 23 Nov): the day bars rise from the baseline once each time the room opens; still under Reduce Motion.
struct MoneyGrowingScrollChart: View {
    let cycle: MoneyCycleReading
    let app: AppSession
    let visible: Bool
    var obligations: [MoneyHomeObligation] = []
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        MoneyScrollChart(cycle: cycle, app: app, visible: visible, obligations: obligations, growth: grown || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.2).delay(0.15)) { grown = true } }
    }
}

struct MoneyScrollChart: View, @preconcurrency Animatable {
    let cycle: MoneyCycleReading
    let app: AppSession
    let visible: Bool
    var obligations: [MoneyHomeObligation] = []
    var growth: Double = 1
    var animatableData: Double { get { growth } set { growth = newValue } }
    @Environment(\.roomTheme) private var theme
    /// «رسوم تلمسها»: the curve point under a sideways drag (index into `cycle.curve`), cleared on lift.
    @State var scrubIndex: Int?
    private var service: AppMoneyService { .init(app: app) }
    var body: some View {
        GeometryReader { proxy in
            let rod: CGFloat = 19, paperWidth = proxy.size.width - rod * 2
            let plotInset = rod + 8, plotSpan = max(1, paperWidth - 16)
            let lastIndex = max(1, cycle.curve.count - 1)
            ZStack {
                Rectangle().fill(theme.surface).padding(.horizontal, rod / 2).padding(.vertical, 8)
                    .shadow(color: theme.color("rod2").opacity(0.18), radius: 4, y: 1)
                if visible {
                    Canvas { context, size in
                        // As on the canonical scroll: daily bars, due diamonds on their rule, then both dates.
                        let chart = CGRect(x: rod + 8, y: 24, width: paperWidth - 16, height: size.height - 102)
                        let last = max(1, cycle.curve.count - 1)
                        let maxAmount = max(1, cycle.curve.map { max($0.accruedMinor, $0.spentMinor) }.max() ?? 1)
                        // Daily bars compare days, not a day's spend with a whole cycle's cumulative allowance.
                        // Leave separate bands for the bars, obligation diamonds and paired dates.
                        let dailyPeak = max(1, cycle.spent.filter { $0.key >= 1 && $0.key <= cycle.elapsedDays }.values.max() ?? 0)
                        func x(_ day: Int) -> CGFloat { chart.maxX - CGFloat(day - 1) / CGFloat(last) * chart.width }
                        func y(_ amount: Int) -> CGFloat { chart.maxY - CGFloat(amount) / CGFloat(maxAmount) * chart.height }
                        let todayX = x(min(cycle.elapsedDays, cycle.curve.count))
                        context.fill(Path(CGRect(x: todayX - 5, y: 10, width: 10, height: size.height - 20)), with: .color(theme.color("reserve").opacity(0.10)))
                        context.draw(Text("اليوم").font(.custom("thmanyahseriftext-Regular", size: 11)).foregroundStyle(theme.secondaryInk), at: CGPoint(x: todayX, y: 18))
                        let dueY = chart.maxY + 26, barBaseline = chart.maxY + 18
                        var baseline = Path(); baseline.move(to: .init(x: chart.minX, y: dueY)); baseline.addLine(to: .init(x: chart.maxX, y: dueY))
                        context.stroke(baseline, with: .color(theme.line), style: .init(lineWidth: 1, dash: [2, 4]))
                        for obligation in obligations {
                            let index = MadarCalendarDays.distance(from: cycle.startDay, to: obligation.due) + 1
                            if index >= 1 && index <= cycle.curve.count {
                                let rect = CGRect(x: x(index) - 5, y: dueY - 6, width: 10, height: 12)
                                context.fill(DiamondMark().path(in: rect), with: .color(theme.surface))
                                context.stroke(DiamondMark().path(in: rect), with: .color(theme.color("reserveText")), lineWidth: 0.8)
                            }
                        }
                        var guide = Path(), actual = Path()
                        for point in cycle.curve {
                            let end = CGPoint(x: x(point.day), y: y(point.accruedMinor))
                            if point.day == 1 { guide.move(to: end) } else { guide.addLine(to: end) }
                            if point.day <= cycle.elapsedDays {
                                let p = CGPoint(x: x(point.day), y: y(point.spentMinor))
                                if point.day == 1 { actual.move(to: p) } else { actual.addLine(to: p) }
                                let width = max(2, min(6, chart.width / CGFloat(last) * 0.6))
                                let spent = max(0, cycle.spent[point.day] ?? 0)
                                if spent > 0 {
                                    let height = CGFloat(spent) / CGFloat(dailyPeak) * 18 * CGFloat(growth)
                                    context.fill(Path(CGRect(x: x(point.day) - width / 2, y: barBaseline - height, width: width, height: height)), with: .color(theme.secondaryInk))
                                }
                            }
                        }
                        context.stroke(guide, with: .color(theme.color("reserveText")), style: .init(lineWidth: 1.1, dash: [3, 4]))
                        context.stroke(actual, with: .color(theme.ink), style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        if let point = cycle.curve.last(where: { $0.day <= cycle.elapsedDays }) {
                            let center = CGPoint(x: x(point.day), y: y(point.spentMinor))
                            context.fill(Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)), with: .color(theme.color("reserve")))
                            context.fill(Path(ellipseIn: CGRect(x: center.x - 1.7, y: center.y - 1.7, width: 3.4, height: 3.4)), with: .color(theme.ink))
                        }
                    }.accessibilityHidden(true)
                    VStack {
                        HStack(alignment: .top) {
                            Color.clear.frame(width: 1, height: 1)
                            Spacer()
                            Text(figure: service.amount(cycle.curve.last?.accruedMinor ?? 0)).font(.custom("thmanyahsans-Regular", size: 11)).foregroundStyle(theme.secondaryInk)
                        }.padding(.horizontal, rod + 8).padding(.top, 13)
                        Spacer()
                        HStack(alignment: .bottom) {
                            MadarDateLabel(app.dateLabels(cycle.startDay, compact: true), primaryFont: .custom("thmanyahsans-Regular", size: 11), secondaryFont: .custom("thmanyahsans-Regular", size: 11))
                            Spacer()
                            MadarDateLabel(app.dateLabels(cycle.expectedEndDay, compact: true), primaryFont: .custom("thmanyahsans-Regular", size: 11), secondaryFont: .custom("thmanyahsans-Regular", size: 11))
                        }.font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk).padding(.horizontal, rod + 8).padding(.bottom, 12)
                    }
                } else {
                    Text("منحنى دورتك").font(MadarTypography.cardTitle()).foregroundStyle(theme.secondaryInk)
                }
                HStack {
                    rodView.frame(width: rod)
                    Spacer(minLength: 0)
                    rodView.frame(width: rod)
                }
                if visible, let index = scrubIndex, cycle.curve.indices.contains(index) {
                    // Day 1 sits on the right (RTL), so the anchor runs from the right edge of the plot.
                    let anchorX = plotInset + plotSpan - CGFloat(index) / CGFloat(lastIndex) * plotSpan
                    // A hairline marks the day under the finger, so the bubble's date has a place on the scroll.
                    Rectangle().fill(theme.accent.opacity(0.55)).frame(width: 1, height: max(0, proxy.size.height - 36))
                        .position(x: anchorX, y: proxy.size.height / 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Physical coordinates, like the bubble: `position` would mirror in the right-to-left page.
                        .environment(\.layoutDirection, .leftToRight)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    MadarScrubBubble(anchorX: anchorX,
                                     containerWidth: proxy.size.width, top: 4,
                                     identifier: "money-scroll-chart-scrub-readout") {
                        scrubReadout(index)
                    }
                }
            }
            .chartScrub(count: visible ? cycle.curve.count : 0, selection: $scrubIndex, keepsSelection: false) { location, _, _ in
                let fromDayOne = plotInset + plotSpan - location.x
                let step = (fromDayOne / plotSpan * CGFloat(lastIndex)).rounded()
                return min(max(Int(step), 0), cycle.curve.count - 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityIdentifier("money-scroll-chart")
    }

    /// The readout under the finger: that day in both calendars, what was spent that day (or «يوم قادم»), and the allowance accrued by then.
    private func scrubReadout(_ index: Int) -> some View {
        let point = cycle.curve[index]
        let day = cycle.startDay.adding(days: point.day - 1)
        return VStack(alignment: .trailing, spacing: 2) {
            MadarDateLabel(app.dateLabels(day, compact: true, weekday: true), primaryFont: .custom("thmanyahsans-Bold", size: 11), secondaryFont: .custom("thmanyahsans-Regular", size: 11))
            // A day still ahead has nothing spent to report (30 Nov 2026: «صرفت ٠» on a coming day read as a fact).
            if point.day <= cycle.elapsedDays {
                Text("صرفت " + service.amount(max(0, cycle.spent[point.day] ?? 0))).font(.custom("thmanyahsans-Regular", size: 11)).foregroundStyle(theme.ink)
            } else {
                Text("يوم قادم").font(.custom("thmanyahsans-Regular", size: 11)).foregroundStyle(theme.ink)
            }
            Text("المستحق حتى هنا " + service.amount(point.accruedMinor)).font(.custom("thmanyahsans-Regular", size: 11)).foregroundStyle(theme.secondaryInk)
        }
    }
    private var accessibilitySummary: String {
        guard visible else { return "منحنى الدورة مخفي" }
        let start = app.dateLabels(cycle.startDay, compact: true).combined
        let end = app.dateLabels(cycle.expectedEndDay, compact: true).combined
        return "منحنى الدورة من \(start) إلى \(end)؛ الخط المنقّط استحقاق اليومية، والمتصل ما صُرف."
    }
    private var rodView: some View {
        Capsule().fill(LinearGradient(colors: [theme.color("rod2"), theme.color("rod"), theme.color("rod2")], startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .leading) { Capsule().fill(theme.color("reserve").opacity(0.14)).frame(width: 2).padding(.vertical, 10) }
    }
}

/// Owner 8 Nov: the 540-cell grid read as noise. Twelve rods, one per month of a year, filled for the months the
/// reserve covers (the last one partly), in the room's own turned-rod shape. Right to left, like the year.
struct MoneyReserveSquares: View {
    let days: Int
    @Environment(\.roomTheme) private var theme
    var body: some View {
        let months = Double(max(0, days)) / 30
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<12, id: \.self) { index in
                let fill = min(1, max(0, months - Double(index)))
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        Capsule().stroke(theme.color("reserveText").opacity(fill > 0 ? 0.9 : 0.35), lineWidth: 0.8)
                        if fill > 0 {
                            Capsule().fill(LinearGradient(colors: [theme.color("rod2"), theme.color("reserve"), theme.color("rod2")], startPoint: .leading, endPoint: .trailing))
                                .frame(height: max(proxy.size.width, proxy.size.height * fill))
                        }
                    }
                }.frame(height: index % 3 == 2 ? 40 : 34)
            }
        }.environment(\.layoutDirection, .rightToLeft).accessibilityHidden(true)
    }
}
struct MoneyWaterfall: View {
    let values: [Int]
    @Environment(\.roomTheme) private var theme
    var body: some View {
        Canvas { context, size in
            var baseline = Path(); baseline.move(to: .init(x: 0, y: size.height * 0.8)); baseline.addLine(to: .init(x: size.width, y: size.height * 0.8))
            context.stroke(baseline, with: .color(theme.color("reserveText")), lineWidth: 0.8)
            let maxValue = max(1, values.map { abs($0) }.max() ?? 1), count = max(1, values.count)
            let step = size.width / CGFloat(count + 1), width = min(15, step * 0.7)
            for (index, value) in values.enumerated() {
                let height = max(2, CGFloat(abs(value)) / CGFloat(maxValue) * size.height * 0.65)
                let x = size.width - CGFloat(index + 1) * step
                context.fill(Path(CGRect(x: x, y: value >= 0 ? size.height * 0.8 - height : size.height * 0.8, width: width, height: value >= 0 ? height : min(height, size.height * 0.18))), with: .color(theme.color(value >= 0 ? "surplus" : "debt")))
            }
        }.accessibilityHidden(true)
    }
}

struct MoneyEnvelopeLine: View {
    let envelope: MoneyHomeEnvelope
    let app: AppSession
    let visible: Bool
    var open: (() -> Void)?
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    private var color: Color { theme.color(envelope.balanceMinor < 0 ? "debt" : "envelopes") }
    var body: some View {
        if let open {
            Button(action: open) { line.frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.madarPlain)
                .accessibilityIdentifier("money-home-envelope-" + envelope.name)
        } else { line }
    }
    private var line: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(envelope.name).font(MadarTypography.body()).lineLimit(2)
                if envelope.balanceMinor < 0 { Text("دين").font(MadarTypography.fine()).foregroundStyle(theme.color("debt")) }
            }.frame(width: 96, alignment: .leading)
            if !dynamicType.isAccessibilitySize && visible {
                GeometryReader { proxy in
                    let target = max(1, envelope.targetMinor ?? max(1, abs(envelope.balanceMinor)))
                    let progress = min(1, Double(abs(envelope.balanceMinor)) / Double(target))
                    // Arabic leading is the rail's right-hand zero. Fill and its
                    // sliding bead advance left together, as in Z-R12-Home2.
                    ZStack(alignment: .leading) {
                        Rectangle().stroke(theme.color("envelopes"), style: .init(lineWidth: 0.8, dash: [3, 2])).frame(height: 9)
                        if envelope.balanceMinor < 0 {
                            MoneyHatch().frame(width: proxy.size.width * progress, height: 9)
                        } else {
                            Rectangle().fill(color).frame(width: proxy.size.width * progress, height: 5)
                        }
                        // Placed by layout, not `.offset`: an offset is mirrored in Arabic and pushed the bead past the rail onto the name.
                        HStack(spacing: 0) {
                            Color.clear.frame(width: max(0, proxy.size.width * progress - 3))
                            Capsule().fill(LinearGradient(colors: [theme.color("rod2"), theme.color("rod"), theme.color("rod2")], startPoint: .leading, endPoint: .trailing)).frame(width: 6, height: 18)
                        }
                        Rectangle().fill(theme.color("reserveText")).frame(width: 1, height: 17)
                    }.frame(height: proxy.size.height)
                }.frame(height: 23).accessibilityHidden(true)
            }
            Text(figure: visible ? AppMoneyService(app: app).amount(envelope.balanceMinor) : "•••").font(MadarTypography.section())
                .foregroundStyle(envelope.balanceMinor < 0 ? theme.color("debt") : theme.ink).frame(minWidth: 46, alignment: .trailing)
        }.accessibilityElement(children: .combine)
        .accessibilityLabel(envelope.name + (envelope.balanceMinor < 0 ? "، دين، " : "، ") + (visible ? AppMoneyService(app: app).amount(envelope.balanceMinor) : "المبلغ مخفي"))
    }
}
