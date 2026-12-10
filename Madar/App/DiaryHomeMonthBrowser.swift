import SwiftUI
import MadarCore
import MadarDesign

/// The home's calendar (owner, 10 Dec 2026: «البيت الحالي محسّن»): it opens on this month with the look back's figures, and its arrows
/// walk to any month of any year. Another month is read when it is shown (one archive read for that month); its name opens the
/// archive at that month.
struct DiaryHomeMonthBrowser: View {
    @Bindable var app: AppSession
    let lookback: DiaryHomeLookback
    let open: (GregorianDay) -> Void
    let openArchive: (_ year: Int, _ month: Int) -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Months away from the current one (0 = this month, -1 = last month). A view state, never stored.
    @State private var offset = 0
    @State private var other: (key: String, days: [GregorianDay], written: Set<GregorianDay>)?
    @State private var failed = false
    private var service: AppDiaryService { .init(app: app) }

    private var shown: (year: Int, month: Int) {
        let grid = service.diaryCalendar, parts = grid.parts(lookback.today)
        var year = parts.year ?? lookback.today.year, month = (parts.month ?? lookback.today.month) + offset
        while month < 1 { month += 12; year -= 1 }
        while month > 12 { month -= 12; year += 1 }
        return (year, month)
    }
    private var key: String { "\(shown.year)-\(shown.month)" }

    var body: some View {
        let grid = service.diaryCalendar, target = shown
        let days = offset == 0 ? lookback.monthDays : (other?.key == key ? other?.days ?? [] : grid.days(year: target.year, month: target.month))
        let written = offset == 0 ? lookback.written : (other?.key == key ? other?.written ?? [] : [])
        VStack(alignment: .leading, spacing: 14) {
            header(grid: grid, year: target.year, month: target.month)
            if offset == 0 {
                if lookback.figures.daysWritten == 0 {
                    Text("لم تكتب في هذا الشهر بعد.").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                } else {
                    DiaryMonthFiguresRow(figures: lookback.figures, digits: service.digits)
                }
            } else if other?.key == key {
                let count = days.filter { written.contains($0) }.count
                Text(count == 0 ? "لا كتابة في هذا الشهر." : "كتبت في " + dayCount(count) + " من هذا الشهر")
                    .font(DiaryType.label).foregroundStyle(count == 0 ? theme.color("ink3Text") : theme.accent)
                    .accessibilityIdentifier("diary-home-month-count")
            } else if failed {
                Text("تعذّر قراءة هذا الشهر.").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
            } else {
                Text(" ").font(DiaryType.label)
            }
            DiaryMonthCalendar(app: app, today: lookback.today, days: days, written: written) { day in open(day) }
                .id(key)
                .transition(reduceMotion ? .opacity : .push(from: offset < 0 ? .leading : .trailing))
        }
        .animation(reduceMotion ? nil : .snappy, value: key)
        .sensoryFeedback(.selection, trigger: offset)
        .task(id: key) { await load(year: target.year, month: target.month) }
        // Back in this month after the look back reloads: nothing to read.
        .onChange(of: lookback.today) { offset = 0 }
    }

    private func header(grid: DiaryCalendarGrid, year: Int, month: Int) -> some View {
        HStack(spacing: 8) {
            Button { offset -= 1 } label: {
                Image(systemName: "chevron.forward").frame(width: 40, height: 40).contentShape(Circle())
                    .overlay { Circle().stroke(theme.line) }
            }.buttonStyle(.madarPlain).accessibilityLabel("الشهر السابق").accessibilityIdentifier("diary-home-month-previous")
            Button { openArchive(year, month) } label: {
                VStack(spacing: 1) {
                    Text(grid.monthName(year: year, month: month) + " " + service.digits.string(year))
                        .font(DiaryType.heading).foregroundStyle(theme.ink)
                    Text(service.alternateMonthTitle(year: year, month: month, includeYear: true))
                        .font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.madarPlain)
                .accessibilityLabel(grid.monthName(year: year, month: month) + " " + service.digits.string(year) + "، "
                    + service.alternateMonthTitle(year: year, month: month, includeYear: true))
                .accessibilityHint("يفتح الأرشيف عند هذا الشهر")
                .accessibilityIdentifier("diary-current-month")
            Button { offset += 1 } label: {
                Image(systemName: "chevron.backward").frame(width: 40, height: 40).contentShape(Circle())
                    .overlay { Circle().stroke(theme.line) }
            }.buttonStyle(.madarPlain).disabled(offset >= 0).opacity(offset >= 0 ? 0.3 : 1)
                .accessibilityLabel("الشهر التالي").accessibilityIdentifier("diary-home-month-next")
        }
        .foregroundStyle(theme.secondaryInk)
        .overlay(alignment: .bottom) {
            if offset != 0 {
                Button { offset = 0 } label: {
                    Text("العودة إلى هذا الشهر").font(DiaryType.label).foregroundStyle(theme.accent).frame(minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(.madarPlain).offset(y: 30).accessibilityIdentifier("diary-home-month-today")
            }
        }
        .padding(.bottom, offset != 0 ? 26 : 0)
    }

    private func load(year: Int, month: Int) async {
        guard offset != 0 else { return }
        failed = false
        let days = service.diaryCalendar.days(year: year, month: month)
        guard let first = days.first, let last = days.last else { return }
        do {
            let summaries = try await service.archiveDaysOffMain(in: first...last)
            other = ("\(year)-\(month)", days, Set(summaries.filter(\.hasSavedContent).map(\.day)))
        } catch is CancellationError {
        } catch { failed = true }
    }

    private func dayCount(_ n: Int) -> String {
        switch n {
        case 1: "يوم واحد"
        case 2: "يومين"
        case 3...10: service.digits.string(n) + " أيام"
        default: service.digits.string(n) + " يومًا"
        }
    }
}
