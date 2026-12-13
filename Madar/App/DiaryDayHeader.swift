import SwiftUI
import MadarCore
import MadarDesign

/// The day page's heading (owner, 4 Dec 2026): the date is the title, the weekday and the diary's first calendar large and clear, the other
/// calendar quietly under it. Friday, Ramadan and the way back to today are one quiet line each, and nothing is drawn outside the heading's
/// own frame (the old arch reached up under the clock). It owns no state: the page hands it the day and a binding for the day shown.
struct DiaryDayHeader: View {
    @Bindable var app: AppSession
    let theme: RoomTheme
    let shownDay: GregorianDay
    let today: GregorianDay
    let appearance: DiaryDayAppearance?
    let friday: Bool
    @Binding var selected: GregorianDay?
    var onReturnToToday: (() -> Void)? = nil
    /// Ramadan's one line: the day of the month and the time left to iftar.
    var ramadan: String? = nil
    /// Friday's week box: a quiet word on the kicker line.
    var weekAvailable = false
    var onWeek: (() -> Void)? = nil
    @State private var stepping = false
    private var service: AppDiaryService { AppDiaryService(app: app) }
    private var first: FirstCalendar { app.diaryFirstCalendar }
    private var fridayStyle: DiaryFridayStyle { DiaryFridayStyle(app) }
    private var night: Bool { appearance?.night == true }

    /// The date in the diary's first calendar (`notes.calendarFirst`); with the weekday beside it this is the page's title.
    private var titleDate: String {
        (first == .hijri && night ? "ليلة " : "")
            + service.dateTitle(first == .hijri ? appearance?.hijriDisplayDay ?? shownDay : shownDay, calendar: first)
    }
    /// The other calendar, smaller, under the title (both dates always).
    private var secondaryDate: String {
        (first == .gregorian && night ? "ليلة " : "")
            + service.dateTitle(first == .gregorian ? appearance?.hijriDisplayDay ?? shownDay : shownDay,
                                calendar: first == .hijri ? .gregorian : .hijri)
    }
    private var kicker: String? {
        switch (shownDay == today, friday) {
        case (true, true): "اليوم، جمعة مباركة"
        case (true, false): "اليوم"
        case (false, true): "جمعة مباركة"
        case (false, false): nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if kicker != nil || weekAvailable {
                HStack(spacing: 6) {
                    if friday { fridayMark }
                    if let kicker {
                        Text(kicker).font(DiaryType.label).foregroundStyle(theme.accent)
                            .accessibilityIdentifier("diary-day-kicker")
                    }
                    Spacer(minLength: 8)
                    if weekAvailable, let onWeek {
                        // The week's box is one quiet word on Friday, no ribbon hanging over the page.
                        Button(action: onWeek) {
                            HStack(spacing: 3) {
                                Text("صندوق الأسبوع")
                                Image(systemName: "chevron.backward").font(.system(size: 11, weight: .semibold))
                            }
                            .font(DiaryType.label).foregroundStyle(theme.color("ghad")).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.madarPlain).accessibilityIdentifier("diary-week-open")
                    }
                }
            }
            HStack(spacing: 0) {
                title
                Spacer(minLength: 4)
                dayStepper
            }
            Text(secondaryDate).font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
                .accessibilityIdentifier("diary-day-secondary-date")
            if let ramadan { ramadanLine(ramadan) }
            if shownDay != today { returnToToday }
        }
        .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Two chevrons beside the date: the neighbouring written day before and after (a pushed page has no other way to move). In RTL
    /// «اليوم السابق» is on the right; the next day stops at today.
    private var dayStepper: some View {
        HStack(spacing: 0) {
            stepButton(forward: false)
            stepButton(forward: true)
        }
    }
    private func stepButton(forward: Bool) -> some View {
        Button { step(forward: forward) } label: {
            Image(systemName: forward ? "chevron.forward" : "chevron.backward")
                .font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).foregroundStyle(theme.accent)
        .disabled(stepping || (forward && shownDay >= today))
        .opacity(forward && shownDay >= today ? 0.3 : 1)
        // The arrows skip empty days, so they name the next written page, not the next calendar day.
        .accessibilityLabel(forward ? "المذكرة التالية" : "المذكرة السابقة")
        .accessibilityIdentifier(forward ? "diary-day-next" : "diary-day-previous")
    }
    /// The nearest written day (a line or a photo) before or after the one shown; after the last one it lands on today.
    private func step(forward: Bool) {
        stepping = true
        let from = shownDay, now = today
        Task {
            defer { stepping = false }
            guard let facts = try? await service.memoryFactsOffMain() else { return }
            let written = facts.filter { $0.hasWriting || $0.hasPhoto }.map(\.day)
            let target: GregorianDay? = forward
                ? (written.filter { $0 > from && $0 <= now }.min() ?? (from < now ? now : nil))
                : written.filter { $0 < from }.max()
            if let target { selected = target }
        }
    }

    /// The weekday and the date read as one title; only the date carries `diary-day-title`, as before.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(service.weekday(shownDay))
                Text(titleDate).accessibilityIdentifier("diary-day-title")
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(service.weekday(shownDay))
                Text(titleDate).accessibilityIdentifier("diary-day-title")
            }
        }
        .font(.custom("thmanyahserifdisplay-Bold", size: 28, relativeTo: .largeTitle)).foregroundStyle(theme.ink)
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    /// OR-16: Friday keeps the look chosen in the diary settings, drawn as one small mark beside the word, never a frame around the date.
    @ViewBuilder private var fridayMark: some View {
        switch fridayStyle {
        case .mihrab:
            DiaryMihrabShape().stroke(theme.accent, lineWidth: 1).frame(width: 12, height: 16)
                .accessibilityHidden(true).accessibilityIdentifier("diary-friday-mihrab")
        case .medallion:
            ZStack {
                Circle().stroke(theme.accent.opacity(0.6), lineWidth: 0.8)
                DiaryStarShape().fill(theme.accent).frame(width: 9, height: 9)
            }.frame(width: 18, height: 18).accessibilityHidden(true).accessibilityIdentifier("diary-friday-medallion")
        case .ribbon:
            DiaryRibbonShape().fill(theme.accent).frame(width: 8, height: 17).accessibilityHidden(true)
        }
    }

    /// The Ramadan look chosen in the settings becomes the small mark at the start of the line.
    private func ramadanLine(_ text: String) -> some View {
        let accent = MadarToken.colors[theme.dark ? "rooms.notes.ramadan.accentDark" : "rooms.notes.ramadan.accent"] ?? theme.accent
        return HStack(spacing: 6) {
            switch DiaryRamadanStyle(app) {
            case .night: DiaryCrescentShape().fill(accent).frame(width: 13, height: 13)
            case .lantern: DiaryLanternView(gold: accent).frame(width: 12, height: 18)
            case .paper:
                ZStack { Circle().stroke(accent.opacity(0.6), lineWidth: 0.8); DiaryCrescentShape().fill(accent).frame(width: 8, height: 8) }
                    .frame(width: 15, height: 15)
            }
            Text(text).font(DiaryType.label).foregroundStyle(theme.accent)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine).accessibilityIdentifier("diary-ramadan")
    }

    private var returnToToday: some View {
        Button {
            if let onReturnToToday { onReturnToToday() } else { selected = today }
        } label: {
            HStack(spacing: 4) {
                Text("العودة إلى اليوم")
                Image(systemName: "chevron.backward").font(.system(size: 11, weight: .semibold))
            }
            .font(DiaryType.label).foregroundStyle(theme.accent)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).accessibilityIdentifier("diary-day-today")
    }
}
