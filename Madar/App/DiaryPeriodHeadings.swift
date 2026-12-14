import SwiftUI
import SwiftData
import MadarCore
import MadarPrayer
import MadarDesign

/// A heading's text, ready to draw (period name and that prayer's time in the place in effect that day).
struct DiaryPeriodLabel: Equatable {
    let title: String
    let time: String?
}

extension AppDiaryService {
    /// Quiet prayer-period headings for a page's flow, keyed by the id of the first line under each. Nothing is stored:
    /// times come from the prayer engine for that day and the place in effect then (a trip's place on travel days).
    func periodLabels(for page: DiaryDisplayDay) -> [String: DiaryPeriodLabel] {
        let flow = page.lines
        guard !flow.isEmpty, let repository = try? PrayerRepository(context: ModelContext(app.container)) else { return [:] }
        let noon = page.day.date(in: app.activePlace.timeZone).addingTimeInterval(12 * 3600)
        let place = repository.place(at: noon)
        guard let times = PrayerTimesEngine.calculate(day: page.day, place: place, options: repository.calculationOptions(at: noon)) else { return [:] }
        let boundary = DayBoundary(rawValue: app.string("core.dayStart")) ?? .fajr
        let headings = DiaryPrayerPeriods.headings(for: flow.map(\.at), times: times, preFajrExists: boundary != .fajr)
        var result: [String: DiaryPeriodLabel] = [:]
        for heading in headings {
            result[flow[heading.index].id] = .init(title: heading.period.title, time: heading.time.map { time($0, zone: place.timeZoneID) })
        }
        return result
    }
}

/// Times stay exact in the store and in VoiceOver. In the reading flow, nearby diary lines share only one visible clock label.
enum DiaryTimelineTimes {
    static let groupingWindow: TimeInterval = 15 * 60
    private static let roomKinds: Set<String> = ["salah", "quran", "mihbara", "mal", "habits"]

    static func visibleLabelIDs(
        lines: [DiaryDisplayLine],
        displayableLineIDs: Set<String>,
        periodLabelIDs: Set<String>,
        focusedLineID: String?
    ) -> Set<String> {
        var visible = Set<String>()
        var groupStart: Date?

        for line in lines {
            let canShowTime = displayableLineIDs.contains(line.id)
            if roomKinds.contains(line.kind) {
                if canShowTime { visible.insert(line.id) }
                groupStart = nil
                continue
            }

            if periodLabelIDs.contains(line.id) {
                if canShowTime {
                    visible.insert(line.id)
                    groupStart = line.at
                } else {
                    groupStart = nil
                }
                continue
            }

            guard canShowTime else { continue }
            if let groupStart,
                      line.at >= groupStart,
                      line.at.timeIntervalSince(groupStart) < groupingWindow {
                if focusedLineID == line.id { visible.insert(line.id) }
            } else {
                visible.insert(line.id)
                groupStart = line.at
            }

            if focusedLineID == line.id { visible.insert(line.id) }
        }

        return visible
    }
}

extension AppDiaryService {
    /// True once Isha has begun on `day` in the place in effect (the quiet link to the night review appears then).
    func ishaPassed(on day: GregorianDay) -> Bool {
        guard let repository = try? PrayerRepository(context: ModelContext(app.container)) else { return false }
        let noon = day.date(in: app.activePlace.timeZone).addingTimeInterval(12 * 3600)
        guard let times = PrayerTimesEngine.calculate(day: day, place: repository.place(at: noon), options: repository.calculationOptions(at: noon)) else { return false }
        return clock() >= times.isha
    }
}

/// Owner, 10 Dec 2026: the adhan time sat in the lines' time column and read as an entry's time («١١:٤٦ ص بعد الظهر» over a line written
/// at ١:٣٥ م). The heading now leaves the time column empty and names the adhan beside the period: «بعد الظهر» then «الأذان ١١:٤٦ ص».
struct DiaryPeriodHeadingRow: View {
    let label: DiaryPeriodLabel
    @Environment(\.roomTheme) private var theme
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Color.clear.frame(width: DiaryDayMetrics.timeColumn, height: 1)
            Text(label.title).font(.custom("thmanyahsans-Bold", size: 13, relativeTo: .footnote)).foregroundStyle(theme.secondaryInk)
            if let time = label.time {
                Text("الأذان " + time).font(DiaryType.label).foregroundStyle(theme.color("ink3Text")).lineLimit(1)
            }
            Rectangle().fill(theme.line).frame(height: 1).frame(maxWidth: .infinity)
        }
        .padding(.leading, 6).padding(.trailing, 18).padding(.top, 16).padding(.bottom, 4)
        .accessibilityElement(children: .ignore).accessibilityLabel(label.title + (label.time.map { "، الأذان " + $0 } ?? ""))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("diary-period-heading")
    }
}
