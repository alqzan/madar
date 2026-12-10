import SwiftUI
import MadarCore
import MadarDesign

// Owner, 4 Dec 2026: the diary home looks back: the past days, a little of this month, one memory. Today's page waits in a window
// docked above the tab bar. The pieces of that home live here; `DiaryHomeView` places them.

/// The docked «صفحة اليوم» window: today's date in both calendars and one line on what the page already holds.
/// One tap pushes today's page with the cursor in its field.
struct DiaryTodayDock: View {
    let labels: MadarDateLabels
    let state: String
    let open: () -> Void
    /// Two quiet glyphs beside the window: today's page opens and the recording starts, or the photo picker opens, without the keyboard.
    var voice: (() -> Void)? = nil
    var photo: (() -> Void)? = nil
    @Environment(\.roomTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            mainButton
            if let voice { glyph("mic", label: "سجّل صوتًا في صفحة اليوم", id: "diary-dock-voice", action: voice) }
            if let photo { glyph("photo", label: "أضف صورة إلى صفحة اليوم", id: "diary-dock-photo", action: photo) }
        }
        .padding(.trailing, 6)
        .background(theme.surface, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).stroke(theme.line) }
        .shadow(color: theme.ink.opacity(0.07), radius: 14, y: 4)
        .madarTourAnchor(.diaryWrite)
    }
    private func glyph(_ name: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 17, weight: .medium)).foregroundStyle(theme.color("ink3Text"))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.madarPlain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private var mainButton: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "pencil")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.onAccent)
                    .frame(width: 42, height: 42)
                    .background(theme.color("accent"), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text("صفحة اليوم").font(MadarTypography.section()).foregroundStyle(theme.ink)
                    Text(labels.combined).font(DiaryType.label).foregroundStyle(theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.8)
                    Text(state).font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.madarPressableTile)
        .accessibilityLabel("صفحة اليوم، " + labels.combined + "، " + state)
        .accessibilityHint("تفتح صفحة اليوم للكتابة")
        .accessibilityIdentifier("diary-today")
    }
}

/// One past day on the home: its date in both calendars, then the owner's words, the day's first photo, or a faint «لم تكتب».
struct DiaryDayTile: View {
    let item: DiaryLookbackDay
    /// Compact, with the weekday: «الخميس ٣ ديسمبر» and «١٢ جمادى الآخرة».
    let labels: MadarDateLabels
    let width: CGFloat
    let height: CGFloat
    let open: () -> Void
    @Environment(\.roomTheme) private var theme

    var body: some View {
        // The primary line is «weekday day month»: the weekday names are one word each, a month may be two («جمادى الأولى»).
        let parts = labels.primary.split(separator: " ", maxSplits: 2).map(String.init)
        let weekday = parts.first ?? "", number = parts.count > 1 ? parts[1] : "", month = parts.count > 2 ? parts[2] : ""
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(number).font(.custom("thmanyahserifdisplay-Bold", size: 26, relativeTo: .title)).foregroundStyle(theme.ink)
                    Text(month).font(DiaryType.label).foregroundStyle(theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.75)
                }
                Text(weekday).font(DiaryType.label).foregroundStyle(theme.secondaryInk).lineLimit(1)
                Text(labels.secondary).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")).lineLimit(1).minimumScaleFactor(0.8)
                content.padding(.top, 8)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(item.written ? theme.surface : theme.background, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.madarPressableTile)
        .accessibilityLabel(labels.combined + "، " + (item.written ? (item.thumbnail != nil ? "صورة من هذا اليوم" : item.excerpt ?? "") : "لم تكتب"))
        .accessibilityIdentifier("diary-strip-day-" + item.day.description)
    }

    @ViewBuilder private var content: some View {
        if let thumbnail = item.thumbnail {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay { DiaryDataThumbnail(data: thumbnail, maxPixel: 360) { $0.resizable().scaledToFill() } }
                .clipShape(.rect(cornerRadius: 11))
        } else if item.written, let excerpt = item.excerpt {
            Text(excerpt).font(.custom("thmanyahseriftext-Regular", size: 14, relativeTo: .subheadline))
                .foregroundStyle(theme.ink).lineSpacing(2).lineLimit(3).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("لم تكتب").font(DiaryType.label).foregroundStyle(theme.color("ink3Text"))
        }
    }
}

/// The strip's last tile: every day, in the archive (timeline, calendar, photos).
struct DiaryAllDaysTile: View {
    let width: CGFloat
    let height: CGFloat
    let open: () -> Void
    @Environment(\.roomTheme) private var theme

    var body: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                Image(systemName: "calendar").font(.system(size: 22)).foregroundStyle(theme.accent)
                Text("كل الأيام").font(MadarTypography.section()).foregroundStyle(theme.accent)
            }
            .frame(width: width, height: height)
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.madarPressableTile)
        .accessibilityIdentifier("diary-strip-all")
    }
}

/// «هذا الشهر»: days written, the run up to today and the words, side by side with a hairline between them.
struct DiaryMonthFiguresRow: View {
    let figures: DiaryMonthFigures
    let digits: MadarNumberFormatter
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Figure: Identifiable { let id: String; let value: String; let label: String }
    private var items: [Figure] {
        let days = figures.daysWritten, run = figures.run, words = figures.words
        // The noun agrees with the number above it: «يومان»، «٥ أيام»، «١٢ يومًا».
        let daysLabel = days == 1 ? "يوم كتبت فيه" : days == 2 ? "يومان كتبت فيهما" : (3...10).contains(days % 100) ? "أيام كتبت فيها" : "يومًا كتبت فيه"
        let runLabel = figures.runCapped ? "يومًا متتاليًا على الأقل"
            : run == 1 ? "يوم واحد" : run == 2 ? "يومان متتاليان" : run == 0 || (3...10).contains(run % 100) ? "أيام متتالية" : "يومًا متتاليًا"
        let wordsLabel = words == 2 ? "كلمتان" : (3...10).contains(words % 100) ? "كلمات" : "كلمة"
        return [Figure(id: "diary-month-days", value: digits.string(days), label: daysLabel),
                Figure(id: "diary-month-run", value: digits.string(run), label: runLabel),
                Figure(id: "diary-month-words", value: digits.string(words), label: wordsLabel)]
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        displayFigure(item.value, "thmanyahserifdisplay-Bold", size: 24, relativeTo: .title2).foregroundStyle(theme.ink)
                        Text(item.label).font(DiaryType.label).foregroundStyle(theme.secondaryInk)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(item.value + " " + item.label).accessibilityIdentifier(item.id)
                }
            }
        } else {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(theme.line).frame(width: 1, height: 38) }
                    VStack(spacing: 3) {
                        displayFigure(item.value, "thmanyahserifdisplay-Bold", size: 24, relativeTo: .title2).foregroundStyle(theme.ink)
                            .contentTransition(.numericText())
                        Text(item.label).font(DiaryType.label).foregroundStyle(theme.secondaryInk).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore).accessibilityLabel(item.value + " " + item.label).accessibilityIdentifier(item.id)
                }
            }
        }
    }
}

/// The month on the home: both calendars in every cell, a dot under a written day, today filled; a tap opens that day.
/// It reads nothing itself: the home's look back already holds the month's written days.
struct DiaryMonthCalendar: View {
    let app: AppSession
    let today: GregorianDay
    let days: [GregorianDay]
    let written: Set<GregorianDay>
    let open: (GregorianDay) -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var service: AppDiaryService { .init(app: app) }

    var body: some View {
        let grid = service.diaryCalendar
        Group {
            if typeSize.isAccessibilitySize {
                // AX sizes: the written days as a list instead of a seven-column grid.
                let writtenDays = days.filter { $0 <= today && written.contains($0) }.reversed()
                VStack(alignment: .leading, spacing: 0) {
                    if writtenDays.isEmpty {
                        Text("لا كتابة في هذا الشهر بعد.").font(DiaryType.label).foregroundStyle(theme.secondaryInk)
                    } else {
                        ForEach(Array(writtenDays), id: \.description) { day in
                            Button { open(day) } label: {
                                MadarDateLabel(app.dateLabels(day, first: grid.first, weekday: true)).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                            }.buttonStyle(.madarPlain).accessibilityIdentifier("diary-front-day-" + day.description)
                        }
                    }
                }
            } else {
                VStack(spacing: 4) {
                    HStack(spacing: 2) {
                        ForEach(Array(Self.weekdayInitials(start: grid.weekStart).enumerated()), id: \.offset) { _, initial in
                            Text(initial).font(MadarTypography.fine()).foregroundStyle(theme.color("ink3Text")).frame(maxWidth: .infinity)
                        }
                    }.accessibilityHidden(true)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                        ForEach(0..<grid.leading(days), id: \.self) { _ in Color.clear.frame(height: 44) }
                        ForEach(days, id: \.description) { day in
                            Button { open(day) } label: { cell(day, grid: grid) }
                                .buttonStyle(.madarPlain).disabled(day > today)
                                .accessibilityLabel(service.bothDates(day, calendar: grid.first))
                                .accessibilityValue(day == today ? "اليوم" : written.contains(day) ? "فيه كتابة" : "")
                                .accessibilityIdentifier("diary-front-day-" + day.description)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("diary-front-month")
    }

    /// Calendar weekday 1 is Sunday; the row starts on `core.weekStart`.
    static func weekdayInitials(start: Int) -> [String] {
        let initials = ["ح", "ن", "ث", "ر", "خ", "ج", "س"]
        return (0..<7).map { initials[(start - 1 + $0 + 7) % 7] }
    }

    private func cell(_ day: GregorianDay, grid: DiaryCalendarGrid) -> some View {
        let isToday = day == today, isWritten = written.contains(day), future = day > today
        let primary = service.digits.string(grid.parts(day).day ?? day.day)
        let secondary = service.digits.string(grid.first == .gregorian
            ? HijriCalendar.date(for: day.date(in: grid.zone).addingTimeInterval(43200), timeZone: grid.zone,
                                 source: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: grid.offset).day
            : day.day)
        return VStack(spacing: 1) {
            Text(primary).font(.custom("thmanyahsans-Regular", size: 15, relativeTo: .subheadline))
                .foregroundStyle(isToday ? theme.onAccent : future ? theme.color("ink3Text") : theme.ink)
            Text(secondary).font(MadarTypography.fine())
                .foregroundStyle(isToday ? theme.onAccent : theme.color("ink3Text"))
            Circle().fill(isWritten ? (isToday ? theme.onAccent : theme.color("accent")) : Color.clear).frame(width: 4, height: 4)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background { if isToday { RoundedRectangle(cornerRadius: 12).fill(theme.color("accent")) } }
        .contentShape(.rect(cornerRadius: 12))
    }
}

/// The front's write button (29 Nov 2026). Since 4 Dec 2026 the docked «صفحة اليوم» window opens today's page instead; this view is
/// no longer placed on the home.
struct DiaryWriteHero: View {
    let page: DiaryDisplayDay
    let service: AppDiaryService
    let write: () -> Void
    @Environment(\.roomTheme) private var theme

    private var written: [DiaryDisplayLine] {
        let auto: Set<String> = ["salah", "quran", "mihbara", "mal", "habits"]
        return page.lines.filter { !auto.contains($0.kind) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        let last = written.last
        Button(action: write) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.line").font(.system(size: 19, weight: .semibold))
                    Text(last == nil ? "اكتب مذكرة اليوم" : "أكمل مذكرة اليوم").font(MadarTypography.section())
                    Spacer(minLength: 0)
                }
                if let last {
                    // What is already there, so the button never hides the day's words.
                    Text(service.time(last.at, zone: last.tzID) + "  " + (last.markdown == true ? DayOneMarkdown.plain(last.text) : last.text))
                        .font(DiaryType.label).lineLimit(1).opacity(0.78)
                }
            }
            .foregroundStyle(theme.background)
            .padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(theme.ink, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.madarPlain)
        .accessibilityIdentifier("diary-write").madarTourAnchor(.diaryWrite)
    }
}

/// «سطر سريع» (29 Nov 2026): one line added to today's page without opening it. Since 4 Dec 2026 the home has no field; the docked
/// window opens today's composer with the cursor ready, which is the same one line. The view stays for another place to use it.
struct DiaryQuickLine: View {
    let app: AppSession
    @State private var text = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var sent = 0
    @FocusState private var focused: Bool
    @Environment(\.roomTheme) private var theme

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("سطر سريع… خاطرة، امتنان، أو ملاحظة", text: $text)
                    .font(DiaryType.writing).focused($focused).submitLabel(.done)
                    .onSubmit { Task { await send() } }
                    .padding(.horizontal, 14).frame(minHeight: 48)
                    .background(theme.surface, in: .rect(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).stroke(focused ? theme.accent : theme.line) }
                    .accessibilityIdentifier("diary-quick-line")
                Button { Task { await send() } } label: {
                    Text("أضِف").font(MadarTypography.caption().bold())
                        .foregroundStyle(trimmed.isEmpty ? theme.secondaryInk : theme.background)
                        .padding(.horizontal, 16).frame(minHeight: 48)
                        .background(trimmed.isEmpty ? AnyShapeStyle(theme.surface) : AnyShapeStyle(theme.accent), in: .rect(cornerRadius: 14))
                        .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.madarPlain).disabled(trimmed.isEmpty || saving)
                .accessibilityIdentifier("diary-quick-line-add")
            }
            if let failure { Text(failure).font(DiaryType.label).foregroundStyle(theme.secondaryInk) }
        }
        .sensoryFeedback(.success, trigger: sent)
    }

    private func send() async {
        let value = trimmed
        guard !value.isEmpty, !saving else { return }
        saving = true; failure = nil
        defer { saving = false }
        do {
            try await AppDiaryService(app: app).addQuickLine(value)
            text = ""; focused = false; sent += 1
        } catch { failure = madarUserMessage(error) }
    }
}

extension AppDiaryService {
    /// «سطر سريع»: the same path as the composer (a draft, then its commit), so the line is undoable and lands on today's page.
    func addQuickLine(_ text: String) async throws {
        let id = UUID()
        try await saveDraft(id: id, text: text, day: "today", margin: nil, writingDay: try currentDay())
        try await app.executeDiaryCommand("diary.commitDraft", payload: ["id": .string(id.uuidString)], id: id)
    }

    /// «قبل سنة», «قبل سنتين», «قبل ٣ سنوات», «قبل ١١ سنة».
    /// A Hijri match counts Hijri years (the same Hijri date drifts eleven days a year against the Gregorian one).
    func yearsAgo(_ day: GregorianDay, from today: GregorianDay, hijri: Bool) -> String {
        let years = max(1, hijri ? Int((Double(MadarCalendarDays.distance(from: day, to: today)) / 354.367).rounded()) : today.year - day.year)
        switch years {
        case 1: return "قبل سنة"
        case 2: return "قبل سنتين"
        case 3...10: return "قبل " + digits.string(years) + " سنوات"
        default: return "قبل " + digits.string(years) + " سنة"
        }
    }
}
