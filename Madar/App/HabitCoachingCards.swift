import SwiftUI
import MadarCore
import MadarData
import MadarDesign
import MadarCommands

/// Request B item 14: two offers on a habit's page, each applied only by a tap and each undoable like any habit save.
/// «وقت أنسب للتذكير» follows when the user really logs the habit; «ارجع بخفّة» offers a lighter week after a lapse that
/// returns to the original goal by itself. Neither rewrites the past or adds a streak the user did not earn.
struct HabitCoachingCards: View {
    @Bindable var session: AppSession
    let reading: HabitReading
    let refresh: () -> Void
    @Environment(\.roomTheme) private var theme
    @State private var busy = false
    @State private var dismissedVersion = 0

    private var digits: MadarNumberFormatter { .init(style: session.string("core.numerals") == "western" ? .western : .hindi) }
    private var today: GregorianDay { AppBahwService(session: session).today }
    private var rule: HabitRule? { reading.summary.current?.rule }
    private var zone: TimeZone { session.activePlace.timeZone }
    private var breakAfter: Int { let n = Int(session.number("bahw.streakBreakAfter")); return min(3, max(1, n == 0 ? 2 : n)) }
    private var lightWeekMarker: String { "habits.lightWeekActive." + reading.id.uuidString }

    // MARK: A — a reminder time that follows the user
    private var timeHint: (start: Int, end: Int)? {
        guard reading.source == nil, !reading.paused, !reading.archived, reading.reminder != "none", reading.upcomingRules.isEmpty,
              let rule, let hint = HabitCoaching.suggestedWindow(rule: rule, completionTimes: reading.liveTimes, timeZone: zone),
              !dismissedNear(hint.start) else { return nil }
        return hint
    }
    /// A dismissed hint stays dismissed while the new suggestion is within an hour of the one that was dismissed.
    private func dismissedNear(_ start: Int) -> Bool {
        let stored = UserDefaults.standard.integer(forKey: "habits.timeHint." + reading.id.uuidString)
        guard stored > 0 else { return false }
        let d = abs(stored - 1 - start) % 1_440
        return min(d, 1_440 - d) <= 60
    }
    // MARK: B — a lighter week
    private var lighter: (rule: HabitRule, steps: [HabitRule], lightTarget: Int, lastLightDay: GregorianDay)? {
        guard reading.source == nil, !reading.paused, !reading.archived, !reading.quitting, let rule,
              let offer = HabitCoaching.lighterWeek(current: rule, summary: reading.summary, upcoming: reading.upcomingRules, today: today, breakAfter: breakAfter),
              UserDefaults.standard.string(forKey: "habits.lightWeek." + reading.id.uuidString) != today.description else { return nil }
        return offer
    }
    /// The lighter week in progress: the next saved version is the same rule with a higher goal, within seven days.
    private var activeLighterWeek: (back: HabitRule, lastDay: GregorianDay)? {
        guard reading.source == nil, !reading.paused, !reading.archived, let rule, let back = reading.upcomingRules.first, reading.upcomingRules.count == 1,
              UserDefaults.standard.string(forKey: lightWeekMarker) == back.effectiveFrom.description,
              back.frequency == rule.frequency, back.measure == rule.measure, back.unit == rule.unit, back.target > rule.target,
              back.effectiveFrom <= today.adding(days: 7) else { return nil }
        return (back, back.effectiveFrom.adding(days: -1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let week = activeLighterWeek { activeWeekCard(week) }
            else if let offer = lighter { lighterCard(offer) }
            if let hint = timeHint { timeCard(hint) }
        }.id(dismissedVersion)
    }

    private func clock(_ minute: Int) -> String {
        let h = minute / 60, m = minute % 60
        return digits.string(h % 12 == 0 ? 12 : h % 12) + ":" + (m < 10 ? digits.string(0) : "") + digits.string(m) + (h < 12 ? " ص" : " م")
    }
    private func dateLine(_ day: GregorianDay) -> String {
        let labels = session.dateLabels(day)
        return labels.primary + " (" + labels.secondary + ")"
    }
    private func card<C: View>(_ title: String, _ text: String, id: String, @ViewBuilder buttons: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(HabitType.section())
            Text(figure: text).font(HabitType.caption()).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) { buttons() }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface, in: .rect(cornerRadius: 20)).accessibilityIdentifier(id)
    }

    private func timeCard(_ hint: (start: Int, end: Int)) -> some View {
        let current = rule?.windowStart.map(clock) ?? ""
        return card("وقت أنسب للتذكير", "تسجّلها غالبًا قرب " + clock((hint.start + 15) % 1_440) + "، ووقتها الآن " + current + ".", id: "habit-time-hint") {
            Button { applyTime(hint) } label: { Text("انقله إلى " + clock(hint.start)).frame(minHeight: 44) }
                .buttonStyle(.borderedProminent).disabled(busy).accessibilityIdentifier("habit-time-hint-apply")
            Button("ليس الآن") { UserDefaults.standard.set(hint.start + 1, forKey: "habits.timeHint." + reading.id.uuidString); dismissedVersion += 1 }
                .frame(minHeight: 44).accessibilityIdentifier("habit-time-hint-dismiss")
        }
    }
    private func lighterCard(_ offer: (rule: HabitRule, steps: [HabitRule], lightTarget: Int, lastLightDay: GregorianDay)) -> some View {
        let unit = offer.rule.measure == .duration ? "دقيقة" : habitUnitName(offer.rule.unit ?? "")
        let text = "حتى " + dateLine(offer.lastLightDay) + " هدفك " + digits.string(offer.lightTarget) + " " + unit + " بدل " + digits.string(rule?.target ?? 0) + "، ثم يعود هدفك وحده. ما مضى يبقى كما هو."
        return card("ارجع بخفّة", text, id: "habit-lighter-week") {
            Button { UserDefaults.standard.set(offer.steps.first?.effectiveFrom.description, forKey: lightWeekMarker); saveLighter(offer.rule, steps: offer.steps) } label: { Text("ابدأ أسبوعًا أخف").frame(minHeight: 44) }
                .buttonStyle(.borderedProminent).disabled(busy).accessibilityIdentifier("habit-lighter-week-start")
            Button("ليس الآن") { UserDefaults.standard.set(today.description, forKey: "habits.lightWeek." + reading.id.uuidString); dismissedVersion += 1 }
                .frame(minHeight: 44).accessibilityIdentifier("habit-lighter-week-dismiss")
        }
    }
    private func activeWeekCard(_ week: (back: HabitRule, lastDay: GregorianDay)) -> some View {
        card("أسبوع أخف", "هدفك الأخف يمتد حتى " + dateLine(week.lastDay) + "، ثم يعود إلى " + digits.string(week.back.target) + (week.back.measure == .duration ? " دقيقة" : " " + habitUnitName(week.back.unit ?? "")) + " وحده.", id: "habit-lighter-week-active") {
            Button { var original = week.back; original.effectiveFrom = today; UserDefaults.standard.removeObject(forKey: lightWeekMarker); saveLighter(original, steps: []) } label: { Text("أنهِه الآن").frame(minHeight: 44) }
                .disabled(busy).accessibilityIdentifier("habit-lighter-week-end")
        }
    }

    private func applyTime(_ hint: (start: Int, end: Int)) {
        guard var next = rule else { return }
        next.effectiveFrom = today; next.windowStart = hint.start; next.windowEnd = hint.end
        save(next, steps: [])
    }
    private func saveLighter(_ next: HabitRule, steps: [HabitRule]) { save(next, steps: steps) }

    private func save(_ next: HabitRule, steps: [HabitRule]) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let encode = { (r: HabitRule) in try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(r)) }
                var payload: [String: MadarCore.JSONValue] = ["id": .string(reading.id.uuidString), "name": .string(reading.name), "rule": try encode(next),
                                                               "homeOnly": .bool(reading.homeOnly), "reminder": .string(reading.reminder)]
                if !steps.isEmpty { payload["steps"] = .array(try steps.map(encode)) }
                try await session.executeDiaryCommand("habit.save", payload: payload)
                refresh()
            } catch { session.errorMessage = madarUserMessage(error) }
        }
    }
}
