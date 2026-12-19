import Foundation
import SwiftData
import CoreText
import MadarCore
import MadarData
import MadarCommands
import MadarQuran
import MadarPrayer

@MainActor final class AppQuranService: QuranUIService {
    private static var registeredPageFontName: String?
    private static var printedGlyphs: QuranPrintedGlyphs?
    private static var printedFontNames: [Int: String] = [:]
    unowned let app: AppSession
    /// Guards the automatic missed-day choice so a failed write is never retried in a loop.
    var autoResolvedMissedDay: GregorianDay?
    let clock: @MainActor () -> Date
    init(session: AppSession, clock: @escaping @MainActor () -> Date = { prayerUITestClock(.now) }) { app = session; self.clock = clock }
    func currentTime() -> Date { clock() }
    func forecastDay(at instant: Date) -> GregorianDay? {
        try? DiaryLineRenderer.today(context: ModelContext(app.container), now: instant)
    }
    func forecastDayOffMain(at instant: Date) async throws -> GregorianDay? {
        try await app.madarDayOffMain(at: instant)
    }
    /// Reads only (every Quran write goes through `command`), so a backup copy does not hold it up (see `AppSession.storeReadsBlocked`).
    func repository() throws -> QuranRepository {
        guard !app.storeReadsBlocked else { throw BackupOperationError.busy }
        return try QuranRepository(context: ModelContext(app.container), catalog: QuranResources.catalog())
    }
    func readRepository() throws -> QuranRepository {
        guard !app.storeReadsBlocked else { throw BackupOperationError.busy }
        return try QuranRepository(context: ModelContext(app.container), catalog: QuranResources.catalog())
    }
    /// B1-2: one read per user action. `session(draftID:action:)` sets this for the length of the action, so the day check,
    /// coverage checks and the returned state share one snapshot instead of rebuilding it for every call. A command clears it.
    var scopedSnapshot: QuranDataSnapshot?
    /// Number of full snapshot builds; a test asserts that one session action costs one.
    private(set) var snapshotReads = 0
    func snapshot() throws -> QuranDataSnapshot {
        if let scopedSnapshot { return scopedSnapshot }
        snapshotReads += 1
        return try readRepository().snapshot(at: clock())
    }
    func snapshotsOffMain(at instant: Date, hifzLevels: [QuranDayLevel?], includePreHifzDaySnapshot: Bool = false,
                          priority: TaskPriority = .userInitiated) async throws -> (snapshots: [QuranDataSnapshot], catalog: QuranResourceCatalog, preHifzDay: QuranDataSnapshot?) {
        guard !app.storeReadsBlocked else { throw BackupOperationError.busy }
        let container = app.container, generation = app.storeGeneration
        let worker = Task.detached(priority: priority) {
            try Task.checkCancellation()
            let catalog = try QuranResources.catalog()
            let reader = try QuranRepository(context: ModelContext(container), catalog: catalog)
            var snapshots: [QuranDataSnapshot] = []
            snapshots.reserveCapacity(hifzLevels.count)
            for level in hifzLevels {
                try Task.checkCancellation()
                snapshots.append(try reader.snapshot(at: instant, previewHifzLevel: level))
                try Task.checkCancellation()
            }
            var preHifzDay: QuranDataSnapshot?
            if includePreHifzDaySnapshot, let snapshot = snapshots.first,
               snapshot.sessions.contains(where: { $0.kind == .hifz && $0.dayKey == snapshot.day.date }) {
                try Task.checkCancellation()
                preHifzDay = try reader.snapshot(at: instant, excludingSessionDay: snapshot.day.date)
                try Task.checkCancellation()
            }
            return (snapshots, catalog, preHifzDay)
        }
        let result = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !app.storeReadsBlocked else { throw BackupOperationError.busy }
        guard app.storeGeneration == generation, app.container === container else { throw CancellationError() }
        return result
    }
    /// D8: named Mushaf bookmarks, read off the main thread.
    func bookmarks() async throws -> [QuranBookmark] {
        guard !app.storeReadsBlocked else { throw BackupOperationError.busy }
        let container = app.container
        return try await Task.detached(priority: .userInitiated) {
            try QuranRepository(context: ModelContext(container), catalog: QuranResources.catalog()).bookmarks()
        }.value
    }
    func command(_ name: String, _ payload: [String: MadarCore.JSONValue] = [:]) async throws {
        // A draft save changes only the draft rows; the day, coverage and pages a session action reads stay valid.
        let keepsScope = name == "quran.saveDraft"
        if !keepsScope { scopedSnapshot = nil }
        _ = try await app.executeQuranCommand(name, payload: payload)
        if !keepsScope { scopedSnapshot = nil }
    }
    var numerals: MadarNumberFormatter { MadarNumberFormatter(style: app.values["core.numerals"]?.string == "western" ? .western : .hindi) }
    func count(_ value: Int, singular: String, dual: String, plural: String) -> String {
        switch value {
        case 1: return singular
        case 2: return dual
        default:
            let counted = WidgetCopy.hundredForm(value, value != 0 && !(3...10).contains(value % 100) ? ["أجزاء": "جزءًا", "أوجه": "وجهًا", "أيام": "يومًا", "آيات": "آيةً", "مواضع": "موضعًا", "مرات": "مرةً"][plural] ?? plural : plural)
            return "\(numerals.string(value)) \(counted)"
        }
    }
    /// Share of a face covered by a day's hifz when no face was completed that day (0…0.9, never a full face).
    func partialFaceShare(_ sessions: [QuranSessionFact], catalog: QuranResourceCatalog) -> Double {
        let ayahs = Set(sessions.flatMap { Array($0.ayahs.first...$0.ayahs.last) })
        guard let page = ayahs.min().flatMap({ catalog.ayah(id: $0)?.page }) else { return 0 }
        let onPage = catalog.ayahs(on: page).map(\.id)
        guard !onPage.isEmpty else { return 0 }
        return min(0.9, Double(onPage.filter(ayahs.contains).count) / Double(onPage.count))
    }
    func faceCount(_ value: Int, accusative: Bool = false) -> String {
        count(value, singular: accusative ? "وجهًا واحدًا" : "وجه واحد", dual: accusative ? "وجهين" : "وجهان", plural: "أوجه")
    }
    /// The adjective agrees with its count («وجه واحد بعيد»، «وجهان بعيدان»، «٣ أوجه بعيدة»، «١٢ وجهًا بعيدًا»); zero reads «لا أوجه بعيدة».
    func farFaceCount(_ n: Int) -> String {
        n == 0 ? "لا أوجه بعيدة" : faceCount(n) + (n == 1 ? " بعيد" : n == 2 ? " بعيدان" : n % 100 >= 11 || n % 100 == 0 ? " بعيدًا" : " بعيدة")
    }
    func dayCount(_ value: Int) -> String { count(value, singular: "يوم واحد", dual: "يومان", plural: "أيام") }
    func range(_ portion: QuranAyahRange, catalog: QuranResourceCatalog) throws -> QuranUIRange {
        let pages = try QuranPortionEngine.pages(for: portion, catalog: catalog)
        guard let first = pages.first?.page, let last = pages.last?.page else { throw QuranPlanError.invalidPages }
        return QuranUIRange(fromPage: first, toPage: last)
    }
    func serviceWeekRatio(_ completed: Int, _ eligible: Int) -> String {
        "أيام الورد المتمّة: " + numerals.string(completed) + " من " + numerals.string(eligible)
    }
    func portionTitle(_ portion: QuranAyahRange, catalog: QuranResourceCatalog) -> String {
        guard let first = catalog.ayah(id: portion.first), let last = catalog.ayah(id: portion.last) else { return "" }
        return first.surahNameArabic + " " + numerals.string(first.ayahNumber) + "–" + (first.surahID == last.surahID ? "" : last.surahNameArabic + " ") + numerals.string(last.ayahNumber)
    }
    func load() async throws -> QuranRoomState { try await loadState(deferHifzAmounts: false) }
    func loadState(deferHifzAmounts: Bool) async throws -> QuranRoomState {
        let evaluatedAt = clock()
        let (snapshots, catalog, _) = try await snapshotsOffMain(at: evaluatedAt, hifzLevels: [nil])
        try Task.checkCancellation()
        guard let snapshot = snapshots.first else { throw DataError.invalidValue("Quran snapshot") }
        let today = snapshot.day.date
        let coverage = snapshot.coverage, completed = coverage.completedPages.count
        let juz = coverage.completedJuz.count, outside = coverage.pagesOutsideCompletedJuz.count
        let coverageTitle = completed == 0 ? "أول الطريق" : (juz == 0 ? faceCount(outside) : count(juz, singular: "جزء واحد", dual: "جزآن", plural: "أجزاء") + (outside > 0 ? " و" + faceCount(outside) : ""))
        let streak = QuranProgressEngine.streak(activities: snapshot.activities, through: today, restDay: snapshot.restDay)
        let alreadyHifz = snapshot.sessions.contains { $0.kind == .hifz && $0.dayKey == today }
        var steps: [QuranUIStep] = []
        // Owner, 8 Nov 2026: one «الورد» step — yesterday's wird (the bridge) is recited first, then today's; the hifz
        // session already carries the bridge, so a separate «الجسر» row only repeated the same tap.
        if let portion = snapshot.hifz?.portion {
            let bridge = snapshot.hifz?.bridge
            let today = portionTitle(portion, catalog: catalog)
            let whole = bridge.map { try? QuranAyahRange(first: $0.first, last: portion.last) } ?? portion
            steps.append(QuranUIStep(id: "hifz", title: snapshot.hifz?.balance == .consolidation ? "تثبيت الورد" : "الورد",
                detail: today, kind: .hifz,
                completed: alreadyHifz, available: true, range: try range(whole ?? portion, catalog: catalog), ayahRange: portion,
                lead: bridge.map { b in
                    // Same sura as today's: the numbers alone («١٨–٢٧») keep it on one line.
                    let title = portionTitle(b, catalog: catalog), surah = (catalog.ayah(id: portion.first)?.surahNameArabic ?? "") + " "
                    return "يبدأ بورد أمس: " + (surah.count > 1 && title.hasPrefix(surah) && catalog.ayah(id: b.first)?.surahID == catalog.ayah(id: portion.first)?.surahID ? String(title.dropFirst(surah.count)) : title)
                }))
        }
        if !snapshot.review.allPages.isEmpty || !snapshot.partialRecent.isEmpty {
            let all = snapshot.review.allPages + snapshot.partialRecent.map(\.page)
            let detail = snapshot.review.allPages.isEmpty ? "الآيات المحفوظة من وجه جزئي" : faceCount(Set(snapshot.review.allPages).count) + " في خطوة واحدة"
            steps.append(QuranUIStep(id: "review", title: "المراجعة", detail: detail,
                kind: .review, completed: false, available: true, range: QuranUIRange(fromPage: all.min()!, toPage: all.max()!)))
        }
        let open = snapshot.mistakes.filter { $0.isOpen && $0.hits > 0 }
        // The step counts today's drills (3/5/8 allowance), not every open spot.
        let board = snapshot.drillBoard, left = Set((board.todayQueue + board.mineQueue).map(\.key)).count
        if left > 0 || board.drilledToday > 0 && board.openCount > 0 {
            steps.append(QuranUIStep(id: "drill", title: "مواضع الخطأ", detail: count(left > 0 ? left : board.drilledToday, singular: "موضع واحد", dual: "موضعان", plural: "مواضع"), kind: .drill,
                completed: left == 0, available: left > 0, range: nil))
        }
        var heat: [QuranUIHeatDay] = []
        let firstHifzDay = snapshot.sessions.filter { $0.kind == .hifz }.map(\.dayKey).min()
        for offset in (-13)...0 {
            let key = today.adding(days: offset)
            guard let firstHifzDay, key >= firstHifzDay else { continue }
            let sessions = snapshot.sessions.filter { $0.dayKey == key }
            let memorized = snapshot.completedOn.values.filter { $0 == key }.count
            let reviewed = Set(sessions.filter { [.review, .free, .qiyam].contains($0.kind) }.flatMap { $0.grades.map(\.page) }).count
            // A day that memorised only part of a face still shows, in proportion to that face (owner trial: ayah 128 alone left the day blank).
            let partial = memorized > 0 ? 0 : partialFaceShare(sessions.filter { $0.kind == .hifz }, catalog: catalog)
            heat.append(QuranUIHeatDay(id: key.description, title: numerals.string(key.day), hifzFraction: Double(memorized) + partial,
                reviewFraction: Double(reviewed) / 8, accessibilityLabel: displayDate(key) + "، حفظ " + faceCount(memorized) + "، مراجعة " + faceCount(reviewed)))
        }
        let weekStart = today.adding(days: -6)
        let memorizedThisWeek = snapshot.completedOn.values.filter { $0 >= weekStart && $0 <= today }.count
        let weekReviews = snapshot.sessions.filter { $0.dayKey >= weekStart && $0.dayKey <= today && [.review, .free, .qiyam].contains($0.kind) }
        let reviewedThisWeek = Dictionary(grouping: weekReviews, by: \.dayKey).values.reduce(0) { total, sessions in
            total + Set(sessions.flatMap { $0.grades.map(\.page) }).count
        }
        let eligibleWeekDays = (0..<7).map { weekStart.adding(days: $0) }.filter { day in
            day <= today && !snapshot.restDay.contains(day) && firstHifzDay.map { day >= $0 } == true
        }
        let activeDays = Set(snapshot.activities.filter(\.countsForStreak).map(\.dayKey))
        let completedDays = eligibleWeekDays.filter { activeDays.contains($0) }.count
        let weekHifzAyahs = Set(snapshot.sessions.filter { $0.kind == .hifz && $0.dayKey >= weekStart && $0.dayKey <= today }.flatMap { Array($0.ayahs.first...$0.ayahs.last) }).count
        let memorizedText = memorizedThisWeek > 0 || weekHifzAyahs == 0 ? faceCount(memorizedThisWeek, accusative: true) : count(weekHifzAyahs, singular: "آية واحدة", dual: "آيتين", plural: "آيات")
        let previousWeekStart = weekStart.adding(days: -7)
        var reviewGradesByPage: [Int: [(day: GregorianDay, at: Date, rating: QuranReviewRating)]] = [:]
        for session in snapshot.sessions where session.dayKey >= previousWeekStart && session.dayKey <= today
            && [.review, .free, .qiyam].contains(session.kind) {
            var latestInSession: [Int: QuranReviewRating] = [:]
            for grade in session.grades { latestInSession[grade.page] = grade.rating }
            for (page, rating) in latestInSession {
                reviewGradesByPage[page, default: []].append((session.dayKey, session.endedAt, rating))
            }
        }
        var comparablePages = 0, improvedPages = 0, worsenedPages = 0, needsReviewPages = 0
        for grades in reviewGradesByPage.values {
            let previous = grades.filter { $0.day >= previousWeekStart && $0.day < weekStart }
                .max { $0.day == $1.day ? $0.at < $1.at : $0.day < $1.day }
            let current = grades.filter { $0.day >= weekStart && $0.day <= today }
                .max { $0.day == $1.day ? $0.at < $1.at : $0.day < $1.day }
            if let current, current.rating == .needsMastery { needsReviewPages += 1 }
            if let previous, let current {
                comparablePages += 1
                if current.rating.rawValue > previous.rating.rawValue { improvedPages += 1 }
                if current.rating.rawValue < previous.rating.rawValue { worsenedPages += 1 }
            }
        }
        let hasWeeklyEvidence = memorizedThisWeek > 0 || reviewedThisWeek > 0 || weekHifzAyahs > 0
        let weeklySummary: String
        if hasWeeklyEvidence {
            var weeklyParts = ["هذا الأسبوع: حفظت " + memorizedText + "، راجعت " + faceCount(reviewedThisWeek, accusative: true)]
            if !eligibleWeekDays.isEmpty { weeklyParts.append(serviceWeekRatio(completedDays, eligibleWeekDays.count)) }
            if comparablePages > 0 {
                if improvedPages > 0 { weeklyParts.append("تحسّن تقييمك في " + faceCount(improvedPages)) }
                else if worsenedPages > 0 { weeklyParts.append("مواضع للمراجعة الهادئة: " + faceCount(worsenedPages)) }
                else { weeklyParts.append("استقر التقييم في " + faceCount(comparablePages)) }
            } else if reviewedThisWeek > 0 {
                weeklyParts.append("تظهر المقارنة عند تكرار تقييم الوجه")
            }
            if needsReviewPages > 0 { weeklyParts.append("يمكن العودة إلى " + faceCount(needsReviewPages) + " بهدوء") }
            weeklySummary = weeklyParts.joined(separator: "، ")
        } else {
            weeklySummary = "تظهر ملامح الأسبوع بعد أول جلسة مسجّلة"
        }
        let historySessions = snapshot.sessions.reversed().map { fact in
            QuranUIHistorySession(id: fact.id, title: fact.kind == .hifz ? "حفظ" : "مراجعة", dateLabel: displayDate(fact.dayKey),
                detail: faceCount(fact.pages.count), grades: fact.grades.map { QuranUIPageGrade(page: $0.page, title: "الوجه " + numerals.string($0.page),
                    grade: QuranUIGrade(rawValue: $0.rating.storedRaw) ?? .good, explanation: "تقييمك") }, warning: nil)
        }
        let plan = try snapshot.plan.map { record in
            let input = QuranUIPlanInput(startAyah: record.plan.startAyah, unit: QuranUIUnit(rawValue: record.plan.unit.rawValue) ?? .page, amount: record.plan.amount,
                rhythm: QuranUIRhythm(rawValue: record.plan.intensity.rawValue) ?? .balanced, restDay: snapshot.restDay.rawValue, missPolicy: record.missPolicy)
            return QuranUIPlan(title: "خطّتك", input: input, forecast: try forecast(input, snapshot: snapshot, at: evaluatedAt),
                nextAyah: try coverage.frontier(from: record.plan.startAyah) ?? 6236, versionLabel: "الخطة " + numerals.string(record.version))
        }
        let balance = switch snapshot.hifz?.balance { case .half: "نصف ورد"; case .consolidation: "تثبيت"; case .rest: "يوم راحة"; case .complete: "اكتمل نطاق الخطّة"; default: "ورد كامل" }
        let draft = snapshot.drafts.sorted { $0.startedAt > $1.startedAt }.first.map { QuranUIDraft(id: $0.id, title: "تابع جلستك", isPastDay: $0.storedDay.date != today) }
        var missedDay: GregorianDay?
        // A plan whose range is fully memorised has no wird left to miss (audit, 11 Nov 2026).
        if let plan = snapshot.plan, snapshot.hifz?.balance != .complete {
            // Days away: look back over the last 14 days since the plan began and settle the oldest unresolved one first; the next load takes the next.
            let firstDay = snapshot.planStartDay ?? today
            for offset in 1...14 {
                let day = today.adding(days: -offset)
                guard day >= firstDay else { break }
                if snapshot.restDay.contains(day) { continue }
                if snapshot.sessions.contains(where: { $0.dayKey == day && $0.kind == .hifz }) { continue }
                if snapshot.allotments.contains(where: { $0.origin == .missPolicy && $0.originDayKey == day }) { continue }
                missedDay = day
            }
            // «لو فاتك يوم» chosen in the plan (وزّعه/ضاعف/تجاوزه) is applied once, without asking; only «اسألني» shows the card.
            if let day = missedDay, plan.missPolicy != "ask", autoResolvedMissedDay != day {
                autoResolvedMissedDay = day
                do {
                    try await command("quran.resolveMissedDay", ["dayKey": .string(day.description), "choice": .string(plan.missPolicy)])
                    return try await load()
                } catch { missedDay = nil; autoResolvedMissedDay = nil } // the next load tries again
            }
            if plan.missPolicy != "ask" { missedDay = nil }
        }
        let surahs = Dictionary(grouping: catalog.ayahs, by: \.surahID).sorted { $0.key < $1.key }.map { id, ayahs in
            QuranUISurah(id: id, title: ayahs[0].surahNameArabic, firstAyah: ayahs[0].id, ayahCount: ayahs.count)
        }
        let strength = try catalog.juzCycleSegments().map { segment -> QuranUIStrength in
            let ayahs = Set(segment.ayahs.first...segment.ayahs.last)
            let pages = snapshot.pages.filter { catalog.ayahs(on: $0.page).contains { ayahs.contains($0.id) } }
            let mean = QuranProgressEngine.meanStrength(pages)
            return QuranUIStrength(id: segment.number, title: "الجزء " + numerals.string(segment.number), value: mean.map { Int($0.rounded()) },
                pageDetails: pages.map { "الوجه " + numerals.string($0.page) + "، " + numerals.percent($0.strength) }, canRaise: pages.contains(where: \.isFar), reviewRange: nil)
        }
        let todayKeys = Set(board.todayQueue.map(\.key))
        let errors = open.map { value in QuranUIErrorSpot(id: Self.spotID(value.key),
            title: catalog.ayah(id: value.key.ayahID).map { $0.surahNameArabic + " " + numerals.string($0.ayahNumber) } ?? "",
            detail: value.key.wordIndex == nil ? "الآية كاملة" : "موضع كلمة", isToday: todayKeys.contains(value.key), closed: !value.isOpen, canDrill: true) }
        // The four level previews each rebuild a whole snapshot; the home asks to fill them in after its first paint (`hifzAmounts(for:)`).
        var amounts: [String: String] = [:]
        if !deferHifzAmounts, let plan = snapshot.plan { amounts = try await hifzAmounts(for: plan.plan.unit) }
        return QuranRoomState(coverageTitle: coverageTitle, coverageFraction: Double(completed) / 604,
            percentageLabel: numerals.percent(coverage.percent), streakLabel: "سلسلة " + dayCount(streak.days), hifzAmounts: amounts, streakDays: streak.days, balanceTitle: balance, canForceNewHifz: [.half, .consolidation, .rest].contains(snapshot.hifz?.balance),
            balanceExplanation: "تتبع الخطة حاجة المراجعة ومقدار حفظك", hifzLevel: (QuranUILevel(rawValue: snapshot.hifzLevel.rawValue) ?? .simple),
            reviewLevel: (QuranUILevel(rawValue: snapshot.reviewLevel.rawValue) ?? .simple), steps: steps, recentDays: heat, plan: plan, surahs: surahs, draft: draft,
            missedDayKey: missedDay?.description, missedDayTitle: missedDay.map { "فاتك وِرد " + app.dateLabels($0, compact: true, weekday: true).combined },
            missedDayAmount: missedDay == nil ? nil : plan.map { var habitual = $0.input; habitual.amount *= snapshot.habitualHifzLevel.hifzFactor; return QuranPlanCopy.amount(habitual, digits: numerals) },
            summary: ["في صدرك " + coverageTitle], history: QuranUIHistory(weekSummary: [weeklySummary], yearSummary: [], allSummary: [], days: heat, coverage: [], sessions: historySessions),
            strengthTitle: "مؤشر وصفي من تقييمك ومواعيد المراجعة", strength: strength,
            recovery: QuranUIRecovery(distantLabel: farFaceCount(snapshot.pages.filter(\.isFar).count), activeTitle: snapshot.recovery == nil ? nil : "خطة استرداد", canCreate: snapshot.pages.contains(where: \.isFar), previews: [:]),
            errors: errors, toolsOrder: [], availableTools: [], blockOrder: ["sadr", "path", "log14", "tools"], hiddenBlocks: [],
            sessionUnavailableReason: nil, readerUnavailableReason: nil, numeralLocale: app.values["core.numerals"]?.string == "western" ? "en" : "ar",
            dayCloseAvailable: snapshot.sessions.contains { $0.dayKey == today }, unreadableDraftCount: snapshot.unreadableDraftCount, unreadableRowCount: snapshot.unreadableRowCount)
    }
    func perform(_ value: QuranUICommand) async throws {
        await app.waitOutBackupCopy()
        switch value {
        case .setTodayLevel(let kind, let level): try await command("quran.setTodayLevel", ["kind": .string(kind.rawValue), "level": .string(level.rawValue)])
        case .forceNewHifz: try await command("quran.forceNewHifz")
        case .savePlan(let input): try await command("quran.savePlan", ["startAyah": .number(Double(input.startAyah)), "unit": .string(input.unit.rawValue), "amount": .number(input.amount), "rhythm": .string(input.rhythm.rawValue), "restDay": .string(input.restDay), "missPolicy": .string(input.missPolicy)])
        case .resolveMissed(let key, let choice): try await command("quran.resolveMissedDay", ["dayKey": .string(key), "choice": .string(choice.rawValue)])
        case .editSessionGrade(let id, let page, let grade): try await command("quran.editSessionGrade", ["sessionID": .string(id.uuidString), "page": .number(Double(page)), "grade": .string(grade.rawValue)])
        case .deleteSession(let id): try await command("quran.deleteSession", ["sessionID": .string(id.uuidString)])
        case .createRecovery(let days): try await command("quran.createRecovery", ["days": .number(Double(days))])
        case .cancelRecovery: try await command("quran.cancelRecovery")
        case .raisePages(let juz): try await command("quran.raisePages", ["juz": .number(Double(juz))])
        }
    }
    /// What each day level asks for today, in the plan's own unit; one preview snapshot per level.
    func hifzAmounts(for unit: QuranUIUnit) async throws -> [String: String] {
        guard let hifzUnit = QuranHifzUnit(rawValue: unit.rawValue) else { return [:] }
        return try await hifzAmounts(for: hifzUnit)
    }
    func hifzAmounts(for hifzUnit: QuranHifzUnit) async throws -> [String: String] {
        let evaluatedAt = clock()
        let (previews, catalog, _) = try await snapshotsOffMain(at: evaluatedAt, hifzLevels: QuranDayLevel.allCases.map(Optional.some), priority: .utility)
        var amounts: [String: String] = [:]
        for (level, preview) in zip(QuranDayLevel.allCases, previews) {
            amounts[level.rawValue] = try memorizationAmount(preview.hifz, unit: hifzUnit, catalog: catalog)
        }
        return amounts
    }
    func previewPlan(_ input: QuranUIPlanInput) async throws -> QuranUIForecast {
        try await previewPlan(input, at: nil)
    }
    func previewPlan(_ input: QuranUIPlanInput, at instant: Date?) async throws -> QuranUIForecast {
        let evaluatedAt = instant ?? clock()
        let (snapshots, catalog, preHifzDay) = try await snapshotsOffMain(at: evaluatedAt, hifzLevels: [nil], includePreHifzDaySnapshot: true)
        try Task.checkCancellation()
        guard let snapshot = snapshots.first else { throw DataError.invalidValue("Quran snapshot") }
        return try forecast(input, snapshot: snapshot, at: evaluatedAt, preHifzDay: preHifzDay, resourceCatalog: catalog)
    }
    func forecast(_ input: QuranUIPlanInput, snapshot: QuranDataSnapshot, using level: QuranDayLevel? = nil, at instant: Date? = nil,
                  preHifzDay: QuranDataSnapshot? = nil, resourceCatalog: QuranResourceCatalog? = nil) throws -> QuranUIForecast {
        let evaluatedAt = instant ?? clock()
        guard let unit = QuranHifzUnit(rawValue: input.unit.rawValue), let rest = QuranRestDay(rawValue: input.restDay), input.amount.isFinite, input.amount > 0, (1...6236).contains(input.startAyah) else { throw QuranPlanError.invalidAmount }
        let remainingAyahs = (input.startAyah...6236).filter { !snapshot.coverage.coveredAyahs.contains($0) }.count
        let catalog: QuranResourceCatalog
        if let resourceCatalog { catalog = resourceCatalog } else { catalog = try QuranResources.catalog() }
        let remainingPages = Set(catalog.ayahs.filter { $0.id >= input.startAyah }.map(\.page)).subtracting(snapshot.coverage.completedPages).count
        let unitFaces = unit == .ayah ? (remainingAyahs == 0 ? 0 : Double(remainingPages) / Double(remainingAyahs)) : (unit == .half ? 0.5 : unit == .quarter ? 0.25 : 1)
        var startingOn = snapshot.day.date
        if snapshot.sessions.contains(where: { $0.kind == .hifz && $0.dayKey == snapshot.day.date }) {
            let before = try preHifzDay ?? repository().snapshot(at: evaluatedAt, excludingSessionDay: snapshot.day.date)
            if let start = try before.coverage.frontier(from: input.startAyah) {
                let limit = (start...6236).first { before.coverage.coveredAyahs.contains($0) }.map { $0 - 1 } ?? 6236
                let target = try QuranPortionEngine.portion(from: start, through: limit, unit: unit, amount: input.amount,
                    multiplier: (level ?? snapshot.habitualHifzLevel).hifzFactor, catalog: catalog)
                if (target.first...target.last).allSatisfy({ snapshot.coverage.coveredAyahs.contains($0) }) { startingOn = startingOn.adding(days: 1) }
            }
        }
        let dailyPages = input.amount * unitFaces * (level ?? snapshot.habitualHifzLevel).hifzFactor
        let skipDelay = QuranProgressEngine.skipDelayDays(remainingPages: Double(remainingPages), dailyPages: dailyPages, startingOn: startingOn, restDay: rest, pagesPerPlanUnit: unitFaces)
        let result = QuranProgressEngine.forecast(remainingPages: Double(remainingPages), dailyPages: input.amount * unitFaces * (level ?? snapshot.habitualHifzLevel).hifzFactor,
            startingOn: startingOn, restDay: rest, allotments: snapshot.allotments, pagesPerPlanUnit: unitFaces)
        let title: String
        let estimatedDays: Int?
        var secondaryDate: String?
        switch result {
        case .complete: title = snapshot.coverage.isKhatm ? "ختمت" : "اكتمل نطاق خطّتك"; estimatedDays = nil
        case .unavailable: title = "لم تتضح الوتيرة بعد"; estimatedDays = nil
        case .estimated(let day):
            let dates = app.dateLabels(day); title = dates.primary; secondaryDate = dates.secondary
            estimatedDays = startingOn.quranDistance(to: day) + 1
        }
        return QuranUIForecast(title: title, assumptions: "تقدير بافتراض إتمام أيام الحفظ بلا فوت أو تثبيت، حُسب في " + displayDate(snapshot.day.date),
            warning: input.amount * unitFaces > 2 ? "المقدار يتجاوز وجهين في يوم الحفظ" : nil, portions: [], estimatedDays: estimatedDays, secondaryDate: secondaryDate, skipDelayDays: skipDelay)
    }
    func page(_ number: Int) async throws -> QuranUIPage {
        let catalog = try QuranResources.catalog()
        guard let layout = catalog.layout?.page(number), let fontURL = QuranResourceCatalog.bundledFontURL() else { throw QuranPlanError.invalidPages }
        let name: String
        if let cached = Self.registeredPageFontName { name = cached }
        else {
            var error: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &error)
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor], let descriptor = descriptors.first else { throw QuranPlanError.invalidPages }
            name = CTFontCopyPostScriptName(CTFontCreateWithFontDescriptor(descriptor, 23.3, nil)) as String
            Self.registeredPageFontName = name
        }
        let printed: QuranPrintedGlyphs
        if let cached = Self.printedGlyphs { printed = cached }
        else { printed = try QuranPrintedGlyphs.bundled(); Self.printedGlyphs = printed }
        let printPage = printed.pages[number - 1]
        let printName: String
        if let cached = Self.printedFontNames[number] { printName = cached }
        else {
            let url = try QuranPrintedGlyphs.fontURL(page: number)
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], let descriptor = descriptors.first else { throw QuranPlanError.invalidPages }
            printName = CTFontCopyPostScriptName(CTFontCreateWithFontDescriptor(descriptor, 23.3, nil)) as String
            guard printName == printPage.fontName else { throw QuranPlanError.invalidPages }
            Self.printedFontNames[number] = printName
        }
        let glyphs = Dictionary(uniqueKeysWithValues: printPage.entries.map { ("\($0.ayahID):\($0.wordIndex.map(String.init) ?? "end")", $0.glyphs) })
        let lines = try layout.lines.map { line -> QuranUILine in
            var parts: [String] = []
            var words: [QuranUIWord] = []
            for word in line.words {
                guard let ayah = catalog.ayah(id: word.ayahID) else { throw QuranPlanError.invalidPages }
                let tokens = ayah.wordTokens
                guard tokens.indices.contains(word.wordIndex) else { throw QuranPlanError.invalidPages }
                parts.append(tokens[word.wordIndex].text)
                guard let printedWord = glyphs["\(ayah.id):\(word.wordIndex)"] else { throw QuranPlanError.invalidPages }
                words.append(QuranUIWord(ayahID: ayah.id, index: word.wordIndex, text: tokens[word.wordIndex].text, ayahWordCount: tokens.count, printedGlyphs: printedWord))
                if word.wordIndex == tokens.count - 1, line.ayahEnds.contains(ayah.id) {
                    let marker = (ayah.uthmaniText as NSString).substring(from: tokens[word.wordIndex].utf16Range.upperBound).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !marker.isEmpty {
                        guard let printedMark = glyphs["\(ayah.id):end"] else { throw QuranPlanError.invalidPages }
                        parts.append(marker); words.append(QuranUIWord(ayahID: ayah.id, index: nil, text: marker, printedGlyphs: printedMark, ayahNumberLabel: numerals.string(ayah.ayahNumber)))
                    }
                }
            }
            let text = line.kind == .surah ? (catalog.ayahs.first { $0.surahID == line.surahID }?.surahNameArabic ?? "") : line.kind == .basmala ? "بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ" : parts.joined(separator: " ")
            return QuranUILine(id: line.number, glyphs: text, semanticText: text, words: words, centered: line.kind != .ayah || number <= 2, surahOpening: line.kind == .surah)
        }
        return QuranUIPage(page: number, title: "الوجه " + numerals.string(number), postScriptName: name, lines: lines,
            semanticAyat: catalog.ayahs(on: number).map { QuranUIVerse(id: $0.id, title: $0.surahNameArabic + " " + numerals.string($0.ayahNumber), text: $0.uthmaniText, hidden: false, canReveal: false) },
            surahTitle: catalog.ayahs(on: number).first?.surahNameArabic ?? "", juzTitle: BookVolumes.name((catalog.ayahs(on: number).first?.juz ?? 1) - 1) ?? "الجزء " + numerals.string(catalog.ayahs(on: number).first?.juz ?? 1), numberLabel: numerals.string(number), printedPostScriptName: printName)
    }
    func qiyamPreview(rakaat: Int) async throws -> QuranUIQiyamPreview {
        let snapshot = try snapshot(), result = try QuranQiyamEngine.assignment(rakats: rakaat, pages: snapshot.pages)
        return QuranUIQiyamPreview(rakaat: rakaat, nightKey: try PrayerRepository(context: repository().context).defaultNight(at: clock()).description, title: "ورد القيام", assignments: result.pageByRakah.map { $0.map { "الوجه " + numerals.string($0) } ?? "أعد ما شئت" }, canBegin: !result.pagesToRecord.isEmpty)
    }
}

func quranUserMessage(_ error: any Error) -> String { madarUserMessage(error) }
/// Audit 28 Oct: a system error reaches the user only when it already speaks Arabic (DataError, the import
/// and backup errors); anything else, often English («The operation couldn't be completed»), becomes one fixed sentence.
func madarUserMessage(_ error: any Error) -> String { madarArabicDetail(error) ?? "تعذّر إتمام العملية. حاول مرة أخرى" }
/// After a sentence that already names what failed: the Arabic reason, or «حاول مرة أخرى».
func madarUserDetail(_ error: any Error) -> String { madarArabicDetail(error) ?? "حاول مرة أخرى." }
private func madarArabicDetail(_ error: any Error) -> String? {
    if case BackupOperationError.busy = error { return "انتظر انتهاء العملية الحالية، ثم حاول مرة أخرى" }
    if case BackupOperationError.missingMedia(let count) = error { return "تنقص \(count) من ملفات الصور أو المقاطع في مجلد النسخة. اختر المجلد الذي فيه النسخة كاملة، ثم حاول مرة أخرى" }
    if let data = error as? DataError, case .invalidValue(let message) = data, isArabicText(message) { return message }
    let text = error.localizedDescription
    return isArabicText(text) ? text : nil
}
private func isArabicText(_ text: String) -> Bool { text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
