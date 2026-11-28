import SwiftUI
import Combine
import MadarCore
import MadarDesign

struct QuranWeekView: View {
    let service: AppQuranService
    let close: () -> Void
    var selection: Binding<QuranLogTab>? = nil
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    @State private var week: QuranUIWeek?
    @State private var selected: QuranUIWeekDay?
    /// The week's rings draw themselves one day after another when the page opens (owner, 23 Nov: crafted motion everywhere).
    @State private var ringsDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var error: String?
    @State private var loadRequestID = UUID()
    @State private var reloadTask: Task<Void, Never>?
#if DEBUG
    @State private var loadCount = 0
#endif
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Button(action: close) { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }.buttonStyle(.madarPlain).accessibilityLabel("رجوع").accessibilityIdentifier("quran-week-close")
                    Text("السجلّ").font(quranSerif(28)); Spacer()
                }.padding(.vertical, 4)
                if let selection { QuranLogTabs(selection: selection) }
                if let week {
                    if service.app.string("quran.weekLogView") != "summary" { rings(week) }
                    summary(week)
                } else if let error { Text(error).accessibilityIdentifier("quran-week-error"); Button("حاول مرة أخرى", action: reload).frame(minHeight: 44).accessibilityIdentifier("quran-week-retry") }
                else { ProgressView().frame(maxWidth: .infinity).padding(50) }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
        }.foregroundStyle(theme.ink).background(theme.background.ignoresSafeArea()).tint(theme.color("review"))
            .task {
                await load()
                #if DEBUG
                let environment = ProcessInfo.processInfo.environment
                if environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
                   environment["MADAR_UI_QURAN_WEEK_READ_FAILURE_AFTER_FIRST"] == "1" {
                    await Task.yield()
                    await load()
                }
                #endif
            }
            // Left open past midnight, the log follows the day it is now.
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in reload() }
            .refreshesAtMadarDay(service.app) { reload() }
            .onDisappear {
                reloadTask?.cancel()
                reloadTask = nil
                loadRequestID = UUID()
            }
            .sensoryFeedback(.selection, trigger: selected?.id) { _, new in new != nil }
            .sheet(item: $selected) { day in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(day.date).font(quranSerif(22))
                        Text(day.rest ? "يوم راحة، مراجعة فقط" : day.active ? "يوم عمل" : "لا جلسات مسجّلة").font(font(15, bold: true))
                        // AU-23: a quiet day says so once, not as two zeros.
                        if day.hifz > 0 || day.review > 0 {
                            Text(day.hifz > 0 ? "حفظت " + service.faceCount(day.hifz, accusative: true) : "لم تحفظ جديدًا").font(font(16))
                            Text(day.review > 0 ? "راجعت " + service.faceCount(day.review, accusative: true) : "لم تراجع").font(font(16)).accessibilityIdentifier("quran-week-day-review")
                        }
                        if day.partialAyahs > 0 { Text(QuranDayCloseCopy.ayahs(day.partialAyahs, digits: service.numerals) + " من وجه لم يكتمل بعد").font(font(14)) }
                        Text("الخارجية لحفظ وجه، والداخلية لمراجعة ثمانية أوجه؛ يوم الراحة لا يدخل في أيام الحفظ.").font(font(13)).foregroundStyle(theme.secondaryInk)
                        Button { selected = nil } label: { Text("تمّ").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                    }.padding(24)
                }.foregroundStyle(theme.ink).background(theme.surface).presentationDetents([.height(400), .large]).presentationDragIndicator(.visible).environment(\.layoutDirection, .rightToLeft)
            }
    }
    private func rings(_ value: QuranUIWeek) -> some View {
        card {
            VStack(alignment: .leading, spacing: 14) {
                Text("حلقات آخر سبعة أيام").font(font(17, bold: true))
                Text(quranWeekClosedLine(closed: value.closedDays, eligible: value.eligibleDays, digits: service.numerals))
                    .font(font(14)).accessibilityIdentifier("quran-week-closed")
                if type.isAccessibilitySize {
                    ForEach(value.days) { day in Button { selected = day } label: { Text(day.label + "، حفظ " + faces(day.hifz) + "، مراجعة " + faces(day.review)).font(font(15)).frame(minHeight: 44) }.buttonStyle(.madarPlain) }
                } else {
                    HStack(spacing: 3) {
                        ForEach(Array(value.days.enumerated()), id: \.element.id) { index, day in
                            let drawn = ringsDrawn || reduceMotion
                            Button { selected = day } label: {
                                VStack(spacing: 9) {
                                    ZStack {
                                        Circle().stroke(theme.color("track"), lineWidth: 4)
                                        Circle().trim(from: 0, to: drawn ? min(1, Double(day.hifz)) : 0).stroke(theme.color("gold"), style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)).scaleEffect(x: -1, y: 1)
                                        Circle().stroke(theme.color("track"), lineWidth: 3).padding(7)
                                        Circle().trim(from: 0, to: drawn ? min(1, Double(day.review) / 8) : 0).stroke(theme.color("review"), style: .init(lineWidth: 3, lineCap: .round)).padding(7).rotationEffect(.degrees(-90)).scaleEffect(x: -1, y: 1)
                                        if day.closed { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.color("reviewText")).opacity(drawn ? 1 : 0).scaleEffect(drawn ? 1 : 0.4) }
                                    }.frame(width: 38, height: 38)
                                    .animation(reduceMotion ? nil : .smooth(duration: 0.7).delay(0.1 + Double(index) * 0.07), value: ringsDrawn)
                                    Text(day.label).font(font(11, bold: day.today)).foregroundStyle(theme.secondaryInk)
                                }.frame(maxWidth: .infinity, minHeight: 62)
                            }.buttonStyle(.madarPlain).accessibilityLabel(day.label + "، حفظ " + faces(day.hifz) + "، مراجعة " + faces(day.review))
                                .accessibilityIdentifier("quran-week-day-" + day.id).onAppear { ringsDrawn = true }
                        }
                    }
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(theme.color("gold")).frame(width: 9, height: 9); Text("الحفظ من وجه")
                    RoundedRectangle(cornerRadius: 3).fill(theme.color("review")).frame(width: 9, height: 9); Text("المراجعة من ثمانية أوجه")
                }.font(font(11)).foregroundStyle(theme.secondaryInk)
            }
        }
    }
    private func summary(_ value: QuranUIWeek) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("ملخّص الأسبوع").font(font(17, bold: true)); Spacer(); Text("مقارنة بالأسبوع الذي قبله").font(font(11)).foregroundStyle(theme.secondaryInk) }
                statistic("الحفظ", amount: faces(value.hifz), change: value.hifzChange, bars: value.days.map { Double($0.hifz) }, color: theme.color("gold"), id: "quran-week-hifz")
                Divider().overlay(theme.line)
                statistic("المراجعة", amount: faces(value.review), change: value.reviewChange, bars: value.days.map { Double($0.review) }, color: theme.color("review"), id: "quran-week-review")
                Divider().overlay(theme.line)
                statistic("أيام العمل", amount: service.numerals.string(value.activeDays) + " من " + service.numerals.string(value.eligibleDays), change: value.activeChange, bars: value.days.map { $0.eligible && $0.active ? 1 : 0 }, color: theme.secondaryInk, id: "quran-week-work")
            }
        }
    }
    private func statistic(_ title: String, amount: String, change: String, bars: [Double], color: Color, id: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(font(12)).foregroundStyle(theme.secondaryInk)
                Text(amount).font(quranSerif(25)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
                Text(change).font(font(11, bold: true)).foregroundStyle(theme.color("reviewText")).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !type.isAccessibilitySize {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { _, value in
                        RoundedRectangle(cornerRadius: 3).fill(value > 0 ? color : theme.color("track")).frame(maxWidth: .infinity).frame(height: max(3, CGFloat(value / max(1, bars.max() ?? 1)) * 44))
                    }
                }.frame(width: 116, height: 44, alignment: .bottom).accessibilityHidden(true)
            }
        }
    }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View { content().padding(16).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface, in: .rect(cornerRadius: 24)).shadow(color: theme.ink.opacity(0.04), radius: 14, y: 8) }
    private func faces(_ value: Int) -> String { QuranDayCloseCopy.faces(value, digits: service.numerals) }
    private func font(_ size: CGFloat, bold: Bool = false) -> Font { .custom(bold ? "thmanyahsans-Bold" : "thmanyahsans-Regular", size: size, relativeTo: .body) }
    @MainActor private func reload() {
        reloadTask?.cancel()
        let requestID = UUID()
        loadRequestID = requestID
        reloadTask = Task { await load(requestID: requestID) }
    }
    @MainActor private func load(requestID: UUID? = nil) async {
        let requestID = requestID ?? UUID()
        loadRequestID = requestID
        guard !Task.isCancelled else { return }
        error = nil
        do {
            #if DEBUG
            loadCount += 1
            let environment = ProcessInfo.processInfo.environment
            if loadCount == 2,
               environment["MADAR_UI_STORE_ID"].flatMap(UUID.init(uuidString:)) != nil,
               environment["MADAR_UI_QURAN_WEEK_READ_FAILURE_AFTER_FIRST"] == "1" {
                throw CocoaError(.fileReadUnknown)
            }
            #endif
            let result = try await service.weeklyLogOffMain()
            try Task.checkCancellation()
            guard loadRequestID == requestID else { return }
            week = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadRequestID == requestID else { return }
            week = nil
            self.error = quranUserMessage(error)
        }
    }
}

/// The week's ring line in words: no bare «١ من ١ يوم», and one or two days of hifz are named, not counted.
func quranWeekClosedLine(closed: Int, eligible: Int, digits: MadarNumberFormatter) -> String {
    switch eligible {
    case 0: return "لا يوم حفظ في آخر سبعة أيام"
    case 1: return closed >= 1 ? "أغلقت الحلقتين في يوم الحفظ الوحيد" : "لم تُغلق الحلقتين في يوم الحفظ الوحيد"
    case 2: return closed >= 2 ? "أغلقت الحلقتين في يومَي الحفظ كليهما" : closed == 1 ? "أغلقت الحلقتين في أحد يومَي الحفظ" : "لم تُغلق الحلقتين في أيٍّ من يومَي الحفظ"
    default:
        if closed == 0 { return "لم تُغلق الحلقتين في أي يوم من " + digits.string(eligible) + " أيام الحفظ" }
        if closed >= eligible { return "أغلقت الحلقتين في أيام الحفظ كلها" }
        return "أغلقت الحلقتين في " + digits.string(closed) + " من " + digits.string(eligible) + " أيام الحفظ"
    }
}
