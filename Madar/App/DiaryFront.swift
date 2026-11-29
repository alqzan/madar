import SwiftUI
import MadarCore
import MadarDesign

// Owner, 29 Nov 2026: the diary front is one clear page in the spirit of «ماي دريم»: one large write button, a quick line,
// the same day in earlier years, today's question and the month. Nothing else asks for input on the front.

/// The one large write control. Today's page opens with the cursor in its field; once something is written it says so.
struct DiaryWriteHero: View {
    let page: DiaryDisplayDay
    let service: AppDiaryService
    let write: () -> Void
    @Environment(\.roomTheme) private var theme

    private var written: [DiaryDisplayLine] {
        let auto: Set<String> = ["salah", "quran", "mihbara", "mal", "habits", "intention"]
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

/// «سطر سريع»: one line added to today's page without opening it. The line takes the time it was written, like any line.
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

/// The month on the front: both calendars in every cell, a dot on a written day, a tap opens that day.
struct DiaryMonthCalendar: View {
    let app: AppSession
    let today: GregorianDay
    let open: (GregorianDay) -> Void
    @Environment(\.roomTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shown: (year: Int, month: Int)?
    @State private var written: Set<GregorianDay> = []

    private var service: AppDiaryService { .init(app: app) }
    private var grid: DiaryCalendarGrid { service.diaryCalendar }
    private var current: (year: Int, month: Int) {
        if let shown { return shown }
        let parts = grid.parts(today)
        return (parts.year ?? today.year, parts.month ?? today.month)
    }

    var body: some View {
        let month = current
        let days = grid.days(year: month.year, month: month.month)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(grid.monthName(year: month.year, month: month.month) + " " + service.digits.string(month.year)).font(DiaryType.heading)
                    Text(service.alternateMonthTitle(year: month.year, month: month.month, includeYear: true))
                        .font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("diary-current-month")
                Spacer(minLength: 4)
                Button { step(-1) } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                    .accessibilityLabel("الشهر السابق").accessibilityIdentifier("diary-month-previous")
                Button { step(1) } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }
                    .accessibilityLabel("الشهر التالي").accessibilityIdentifier("diary-month-next")
                    .disabled(isCurrentMonth(month))
            }
            .buttonStyle(.madarPlain).foregroundStyle(theme.ink)
            if typeSize.isAccessibilitySize {
                // AX sizes: the written days as a list instead of a seven-column grid.
                let writtenDays = days.filter { written.contains($0) }
                if writtenDays.isEmpty {
                    Text("لا كتابة في هذا الشهر.").font(DiaryType.label).foregroundStyle(theme.secondaryInk)
                } else {
                    ForEach(writtenDays, id: \.description) { day in
                        Button { open(day) } label: {
                            MadarDateLabel(app.dateLabels(day, first: grid.first, weekday: true)).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                        }.buttonStyle(.madarPlain)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                    ForEach(0..<grid.leading(days), id: \.self) { _ in Color.clear.frame(height: 46) }
                    ForEach(days, id: \.description) { day in
                        Button { open(day) } label: { cell(day) }
                            .buttonStyle(.madarPlain).disabled(day > today)
                            .accessibilityLabel(service.bothDates(day, calendar: grid.first))
                            .accessibilityValue(written.contains(day) ? "فيه كتابة" : "")
                            .accessibilityIdentifier("diary-front-day-" + day.description)
                    }
                }
            }
        }
        .padding(14)
        .background(theme.surface, in: .rect(cornerRadius: 20)).overlay { RoundedRectangle(cornerRadius: 20).stroke(theme.line) }
        .task(id: "\(month.year)-\(month.month)-\(app.prayerRevision)") { await load(days) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("diary-front-month")
    }

    private func cell(_ day: GregorianDay) -> some View {
        let isWritten = written.contains(day)
        let primary = service.digits.string(grid.parts(day).day ?? day.day)
        let secondary = service.digits.string(grid.first == .gregorian
            ? HijriCalendar.date(for: day.date(in: grid.zone).addingTimeInterval(43200), timeZone: grid.zone,
                                 source: HijriSource(rawValue: app.string("core.hijriSource")) ?? .ummAlQura, sightingOffset: grid.offset).day
            : day.day)
        return VStack(spacing: 2) {
            Text(primary).font(MadarTypography.body())
            Text(secondary).font(MadarTypography.fine()).foregroundStyle(theme.secondaryInk)
            Circle().fill(isWritten ? theme.accent : .clear).frame(width: 5, height: 5)
        }
        .foregroundStyle(day > today ? theme.secondaryInk.opacity(0.5) : theme.ink)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background {
            if day == today { RoundedRectangle(cornerRadius: 10).stroke(theme.accent, lineWidth: 1.4) }
            else if isWritten { theme.ink.opacity(0.06).clipShape(.rect(cornerRadius: 10)) }
        }
        .contentShape(.rect(cornerRadius: 10))
    }

    private func isCurrentMonth(_ month: (year: Int, month: Int)) -> Bool {
        let parts = grid.parts(today)
        return month.year == parts.year && month.month == parts.month
    }

    private func step(_ delta: Int) {
        var month = current
        month.month += delta
        if month.month < 1 { month.month = 12; month.year -= 1 }
        if month.month > 12 { month.month = 1; month.year += 1 }
        shown = month
    }

    private func load(_ days: [GregorianDay]) async {
        guard let first = days.first, let last = days.last else { written = []; return }
        guard let rows = try? await service.archiveDaysOffMain(in: first...last) else { return }
        written = Set(rows.filter(\.hasSavedContent).map(\.day))
    }
}

/// «في مثل هذا اليوم» card (owner, 29 Nov 2026): only the same date in earlier years. A photo fills it; without one, warm paper.
struct DiaryAnniversaryCard: View {
    let page: DiaryDisplayDay
    let yearsAgo: String
    let labels: MadarDateLabels
    let excerpt: String?
    let index: Int
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let papers: [[Color]] = [
        [Color(red: 0.69, green: 0.38, blue: 0.23), Color(red: 0.35, green: 0.18, blue: 0.13)],
        [Color(red: 0.66, green: 0.49, blue: 0.19), Color(red: 0.36, green: 0.26, blue: 0.11)],
        [Color(red: 0.18, green: 0.48, blue: 0.39), Color(red: 0.10, green: 0.26, blue: 0.21)],
        [Color(red: 0.29, green: 0.50, blue: 0.56), Color(red: 0.14, green: 0.25, blue: 0.30)],
    ]

    var body: some View {
        let width: CGFloat = typeSize.isAccessibilitySize ? 290 : 196
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Text(yearsAgo)
                    .font(.custom("thmanyahsans-Bold", size: 12, relativeTo: .caption))
                    .foregroundStyle(Color(red: 0.23, green: 0.16, blue: 0.07))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color(red: 0.91, green: 0.78, blue: 0.48), in: .capsule)
                Spacer(minLength: 6)
                MadarDateLabel(labels, primaryFont: MadarTypography.fine(), secondaryFont: MadarTypography.fine())
                    .foregroundStyle(.white.opacity(0.8))
                if let excerpt {
                    Text(excerpt).font(.custom("thmanyahseriftext-Regular", size: 15, relativeTo: .body))
                        .foregroundStyle(.white).lineLimit(typeSize.isAccessibilitySize ? 4 : 2).multilineTextAlignment(.leading)
                }
                // A photo the import did not carry is named, never invented.
                if page.photo == nil, page.missingPhotos > 0 {
                    Label(page.missingPhotos == 1 ? "صورة هذا اليوم لم تُنقل" : page.missingPhotos == 2 ? "صورتا هذا اليوم لم تُنقلا" : "صور هذا اليوم لم تُنقل", systemImage: "photo.on.rectangle.angled")
                        .font(MadarTypography.fine()).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
            }
            .padding(12)
            .frame(width: width, height: typeSize.isAccessibilitySize ? nil : 150, alignment: .topLeading)
            .background {
                ZStack {
                    LinearGradient(colors: Self.papers[index % Self.papers.count], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let data = page.photo, !typeSize.isAccessibilitySize {
                        DiaryDataThumbnail(data: data, maxPixel: 420) { image in
                            image.resizable().scaledToFill().frame(width: width, height: 150).clipped()
                        }.id(page.photoID?.uuidString ?? page.id)
                    }
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                }
                .accessibilityHidden(true)
            }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.madarPlain)
        .accessibilityIdentifier("diary-year-" + page.day.description)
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
