import Foundation
import SwiftData
import UserNotifications
import MadarCore
import MadarCommands
import MadarData
import MadarPrayer

/// F02: built-room reminders beside Quran's, all sharing one arbiter, budget and sanctity guard (§8 item 8).
/// M3-V12 adds the diary kinds («في مثل هذا اليوم», a letter whose day came, a day's line) with fixed copy
/// that never carries diary text, so they stand outside the lock cleanup of `madar.notes.` requests (owner, 15 Oct).
@MainActor enum RoomNotificationContent {
    static let roomPrefixes = ["quran.", "digest.", "qada.", "habits.", "notes.", "nudge.", "mal.alert80.", "mal.cardDue.", "mal.cardCash.", "mal.billDue.", "mal.reconcile.", "mal.zakat."]
    static func isRoomRequest(_ id: String) -> Bool { roomPrefixes.contains { id.hasPrefix($0) } }

    private static let bahwSuggestionReminderPrefix = "nudge.suggestion."

    static func bahwSuggestionReminderID(for snoozeKey: String, token: UUID = UUID()) -> String {
        let encoded = Data(snoozeKey.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return bahwSuggestionReminderPrefix + encoded + "." + token.uuidString.lowercased()
    }

    static func bahwSuggestionSnoozeKey(from requestID: String) -> String? {
        guard requestID.hasPrefix(bahwSuggestionReminderPrefix) else { return nil }
        let parts = requestID.dropFirst(bahwSuggestionReminderPrefix.count).split(separator: ".")
        guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil else { return nil }
        let value = String(parts[0]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = value + String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static func isBahwSuggestionReminder(_ requestID: String) -> Bool {
        bahwSuggestionSnoozeKey(from: requestID) != nil
    }

    /// The next push habit window that needs a reminder (custom and not paused).
    static func candidates(session: AppSession, prayerDays: [PrayerDay], now: Date) async throws -> [NotificationCandidate] {
        var result: [NotificationCandidate] = []
        let service = AppBahwService(session: session, evaluationDate: now), today = service.today
        let context = ModelContext(session.container)
        let place = try PrayerRepository(context: context).place(at: now)
        let civil = GregorianDay.containing(now, in: place.timeZone)
        let boundary = DayBoundary(rawValue: session.string("core.dayStart")) ?? .fajr
        let nextDay = today.adding(days: 1)
        let prayerByDay = Dictionary(prayerDays.filter { $0.place == place }.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let container = session.container
        let readings = try await Task.detached(priority: .utility) { try HabitRepository(context: ModelContext(container)).readings(at: now) }.value
        for reading in readings {
            guard reading.reminder == "push", reading.source == nil, !reading.archived, !reading.paused,
                  let current = reading.summary.current else { continue }
            // Owner, 17 Nov 2026 (idea 9): a push habit with no window is asked at the median time of its last 14 logged times.
            let learned = current.rule.windowStart == nil ? RoomReminders.learnedHabitMinute(eventTimes: reading.eventTimes, timeZone: place.timeZone) : nil
            guard current.rule.windowStart != nil || learned != nil else { continue }
            func isDue(_ day: GregorianDay) -> Bool {
                if day == today { return current.target > 0 && !current.met && current.dueDays.contains(day) }
                return HabitEngine.schedulesDay(current.rule, day)
                    || (current.target > 0 && !current.met && current.dueDays.contains(day))
            }
            // Like the habit itself, a reminder belongs to the Madar day in which its window starts.
            let window = (-1...2).compactMap { offset -> (start: Date, day: GregorianDay, eveningBefore: Bool)? in
                let anchorDay = civil.adding(days: offset)
                let start: Date?
                if let learned {
                    start = RoomReminders.habitLearnedStart(minute: learned, on: anchorDay, timeZone: place.timeZone)
                } else {
                    start = HabitEngine.window(rule: current.rule, civilDay: anchorDay, place: place, prayer: prayerByDay[anchorDay])?.start
                }
                guard let start, start > now else { return nil }
                let startCivil = GregorianDay.containing(start, in: place.timeZone)
                let startPrayers = prayerByDay[startCivil].map { [$0] } ?? []
                guard let day = try? MadarDay.resolve(instant: start, place: place, boundary: boundary, prayerDays: startPrayers).date,
                      day >= today, day <= nextDay else { return nil }
                if isDue(day) { return (start, day, false) }
                // A Fajr-anchored fast can open the preceding civil evening. It asks about tomorrow and cannot log a completion.
                guard current.rule.windowAnchor == .fajr, anchorDay == nextDay, startCivil < anchorDay, isDue(anchorDay) else { return nil }
                return (start, day, true)
            }.min { $0.start < $1.start }
            guard let window, var candidate = RoomReminders.habit(id: reading.id, windowStart: window.start, dayKey: window.day.description, prayerDays: prayerDays, now: now) else { continue }
            if window.eveningBefore {
                candidate = .init(id: "habits.\(window.day).eve.\(reading.id.uuidString)", room: .habits, dueAt: candidate.dueAt, dayKey: candidate.dayKey)
            }
            result.append(candidate)
        }
        // Owner, 17 Nov 2026: a daily habit missed yesterday is one miss from breaking. If it is still not done today,
        // one last alert comes an hour and a half after Isha («سلسلة … بتروح الليلة»); then the streak resets and the longest stays.
        for reading in readings {
            guard reading.summary.atRisk, reading.reminder != "none", !reading.archived, !reading.paused,
                  let current = reading.summary.current, current.rule.frequency == .daily, current.target > 0, !current.met,
                  current.dueDays.contains(today), let isha = prayerByDay[today]?.isha,
                  let end = DiaryFreeze.dayEnd(day: today, boundary: boundary, timeZone: place.timeZone,
                                               nextDay: prayerByDay[nextDay]) else { continue }
            let latest = end.addingTimeInterval(-1)
            let due = SanctityGuard(prayerDays: prayerDays).clamp(min(isha.addingTimeInterval(90 * 60), latest))
            guard due > now, due >= isha, due < end else { continue }
            result.append(.init(id: "habits.\(today).final.\(reading.id.uuidString)", room: .habits, dueAt: due, dayKey: today.description))
        }
        // Idea 4: habit reminders within 15 minutes of each other arrive as one notification.
        result = RoomReminders.groupHabitReminders(result)
        // Each family may read a whole room on the main thread: yield between them so a tap is never held behind all of them.
        result += try await diaryCandidates(session: session, prayerDays: prayerDays, now: now); await Task.yield()
        result += limitCandidates(session: session, prayerDays: prayerDays, now: now); await Task.yield()
        result += cardCandidates(session: session, prayerDays: prayerDays, now: now); await Task.yield()
        result += billCandidates(session: session, prayerDays: prayerDays, now: now); await Task.yield()
        result += reconciliationCandidates(session: session, prayerDays: prayerDays, now: now); await Task.yield()
        result += await bahwSuggestionReminderCandidates(session: session, now: now)
        return result + zakatCandidates(session: session, now: now)
    }

    /// Reconstitutes only actually submitted reminders. During protected-data or store maintenance,
    /// keep their already-published metadata and let the central planner preserve the requests.
    static func bahwSuggestionReminderCandidates(session: AppSession, now: Date) async -> [NotificationCandidate] {
        guard let rows = try? ModelContext(session.container).fetch(FetchDescriptor<NotificationLedger>()) else { return [] }
        let activeKeys: Set<String>?
        if session.protectedDataAuthorized && !session.maintenanceInProgress {
            activeKeys = Set(await AppBahwService(session: session, evaluationDate: now).suggestions(ignoringSanctityMoment: true).map(\.snoozeKey))
        } else {
            activeKeys = nil
        }

        var selectedByKey: [String: NotificationCandidate] = [:]
        for row in rows where row.deletedAt == nil && row.mergedInto == nil && row.state == "submitted"
            && row.room == "core" && row.kind == "suggestion" && row.requestClass == "nudge" && row.scheduledFor > now {
            guard let key = bahwSuggestionSnoozeKey(from: row.requestID),
                  (try? GregorianDay(row.dayKey)) != nil,
                  activeKeys?.contains(key) ?? true else { continue }
            let candidate = NotificationCandidate(id: row.requestID, room: .bahw, kind: .reminder,
                                                   dueAt: row.scheduledFor, dayKey: row.dayKey)
            if let current = selectedByKey[key], current.dueAt <= candidate.dueAt { continue }
            selectedByKey[key] = candidate
        }
        return selectedByKey.values.sorted { $0.dueAt == $1.dueAt ? $0.id < $1.id : $0.dueAt < $1.dueAt }
    }

    static func pendingBahwSuggestionSnoozes(session: AppSession, now: Date) async -> [String: Date] {
        let candidates = await bahwSuggestionReminderCandidates(session: session, now: now)
        return Dictionary(candidates.compactMap { candidate in
            bahwSuggestionSnoozeKey(from: candidate.id).map { ($0, candidate.dueAt) }
        }, uniquingKeysWith: { first, second in max(first, second) })
    }

    static func bahwSuggestionReminderIsRelevant(_ requestID: String, session: AppSession, now: Date) async -> Bool {
        guard let key = bahwSuggestionSnoozeKey(from: requestID),
              session.protectedDataAuthorized, !session.maintenanceInProgress else { return false }
        return await AppBahwService(session: session, evaluationDate: now)
            .suggestions(ignoringSanctityMoment: true).contains { $0.snoozeKey == key }
    }

    /// Builds two upcoming amount-free requests from the saved hawl preference. Each has its own
    /// future prayer days so the same sanctity guard can inspect the actual scheduled window.
    /// While the app is locked, only already-published request metadata may be used; ZakatProfile
    /// stays behind the app's biometric boundary.
    static func zakatCandidates(session: AppSession, now: Date) -> [NotificationCandidate] {
        let lead = session.string("mal.zakatReminder")
        guard let leadDays = zakatLeadDays(lead) else { return [] }
        guard session.protectedDataAuthorized else {
            return zakatCandidatesFromLedger(session: session, lead: lead, now: now)
        }
        guard let key = zakatHawlKey(session: session),
              let hawl = MoneyHawl.read(key, at: now, app: session),
              let repository = try? PrayerRepository(context: ModelContext(session.container)) else { return [] }
        let place = repository.place(at: now), options = repository.calculationOptions(at: now)
        return [hawl.anniversary, hawl.followingAnniversary].compactMap { anniversary in
            let reminderDay = anniversary.adding(days: -leadDays)
            let relevantDays = (-1...2).compactMap { offset in
                PrayerTimesEngine.calculate(day: reminderDay.adding(days: offset), place: place, options: options)
            }
            return RoomReminders.zakat(anniversary: anniversary, lead: lead, timeZone: place.timeZone,
                                       prayerDays: relevantDays, now: now)
        }
    }

    /// Reuses only future, live requests that were previously published while authorized.
    /// This lets the arbiter preserve them under the lock without fetching protected money rows.
    private static func zakatCandidatesFromLedger(session: AppSession, lead: String, now: Date) -> [NotificationCandidate] {
        guard zakatLeadDays(lead) != nil,
              let rows = try? ModelContext(session.container).fetch(FetchDescriptor<NotificationLedger>()) else { return [] }
        let candidates = rows.compactMap { row -> NotificationCandidate? in
            guard row.deletedAt == nil, row.mergedInto == nil, row.state == "submitted",
                  row.room == "mal", row.kind == "zakat", row.requestClass == "room",
                  row.scheduledFor > now, (try? GregorianDay(row.dayKey)) != nil else { return nil }
            let parts = row.requestID.split(separator: ".").map(String.init)
            guard parts.count == 4, parts[0] == "mal", parts[1] == "zakat", parts[2] == lead,
                  (try? GregorianDay(parts[3])) != nil else { return nil }
            return .init(id: row.requestID, room: .mal, kind: .annualReminder,
                         dueAt: row.scheduledFor, dayKey: row.dayKey)
        }
        return Dictionary(grouping: candidates, by: \.id).compactMap { _, values in
            values.max { $0.dueAt < $1.dueAt }
        }.sorted { $0.dueAt == $1.dueAt ? $0.id < $1.id : $0.dueAt < $1.dueAt }
    }

    private static func zakatLeadDays(_ lead: String) -> Int? {
        switch lead { case "1day": 1; case "1week": 7; case "1month": 30; default: nil }
    }

    /// Uses only the saved hawl-date field so scheduling continues under the app lock.
    /// It does not calculate balances, and notification copy stays generic.
    private static func zakatHawlKey(session: AppSession) -> String? {
        let profiles = (try? ModelContext(session.container).fetch(FetchDescriptor<ZakatProfile>())) ?? []
        return profiles.filter { $0.deletedAt == nil && $0.mergedInto == nil }
            .sorted { $0.id.uuidString < $1.id.uuidString }.first?.hawlStartHijri
    }

    /// The planner needs the future prayer windows too; current-day calculations remain the source
    /// for prayer asks, reconciliation and Live Activities.
    static func planningPrayerDays(session: AppSession, candidates: [NotificationCandidate], current: [PrayerDay], now: Date) -> [PrayerDay] {
        let annual = candidates.filter { $0.kind == .annualReminder && $0.id.hasPrefix("mal.zakat.") }
        guard !annual.isEmpty, let repository = try? PrayerRepository(context: ModelContext(session.container)) else { return current }
        let place = repository.place(at: now), options = repository.calculationOptions(at: now)
        var byDay = Dictionary(uniqueKeysWithValues: current.map { ($0.day, $0) })
        for candidate in annual {
            let civil = GregorianDay.containing(candidate.dueAt, in: place.timeZone)
            for offset in -1...2 {
                if let day = PrayerTimesEngine.calculate(day: civil.adding(days: offset), place: place, options: options) { byDay[day.day] = day }
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    static func cardCandidates(session: AppSession, prayerDays: [PrayerDay], now: Date) -> [NotificationCandidate] {
        guard session.string("mal.cardDue") != "off", let reading = MoneyReadingCache.read(session, now, \.cards, { try AppMoneyService(app: session).loadCards(at: now) }) else { return [] }
        let lead = session.string("mal.cardDue") == "1day" ? 1 : 3
        return reading.dues.filter { $0.cardID != nil }.flatMap { due -> [NotificationCandidate] in
            [lead, due.cashAfterMinor < 0 ? 0 : nil].compactMap { before -> NotificationCandidate? in
                guard let before, let card = due.cardID,
                      let candidate = RoomReminders.cardDue(cardID: card, dueDay: due.day, amountMinor: due.amountMinor, daysBefore: before, timeZone: session.activePlace.timeZone, prayerDays: prayerDays, now: now),
                      let key = try? DiaryLineRenderer.today(context: ModelContext(session.container), now: candidate.dueAt).description else { return nil }
                return .init(id: candidate.id, room: .mal, dueAt: candidate.dueAt, dayKey: key)
            }
        }
    }

    /// Bills and subscriptions: a reminder at the lead set in «تذكير سداد البطاقة» and another on the due day, amount-free.
    static func billCandidates(session: AppSession, prayerDays: [PrayerDay], now: Date) -> [NotificationCandidate] {
        guard session.string("mal.cardDue") != "off", let reading = MoneyReadingCache.read(session, now, \.obligations, { try AppMoneyService(app: session).loadObligations() }) else { return [] }
        let lead = session.string("mal.cardDue") == "1day" ? 1 : 3
        return (reading.bills + reading.subscriptions).filter { $0.obligationID != nil }.flatMap { due -> [NotificationCandidate] in
            [lead, 0].compactMap { before -> NotificationCandidate? in
                guard let id = due.obligationID,
                      let candidate = RoomReminders.billDue(billID: id, dueDay: due.due, daysBefore: before, timeZone: session.activePlace.timeZone, prayerDays: prayerDays, now: now),
                      let key = try? DiaryLineRenderer.today(context: ModelContext(session.container), now: candidate.dueAt).description else { return nil }
                return .init(id: candidate.id, room: .mal, dueAt: candidate.dueAt, dayKey: key)
            }
        }
    }

    /// M5-V10 «تنبيه ٨٠٪»: one request per category at 80% of its limit this cycle (`mal.alert80`, default on).
    /// The money reading needs the store unlocked; while it is not, no alert is planned rather than a guessed one.
    static func limitCandidates(session: AppSession, prayerDays: [PrayerDay], now: Date) -> [NotificationCandidate] {
        guard session.bool("mal.alert80"), let reading = MoneyReadingCache.read(session, now, \.categories, { try AppMoneyService(app: session).loadCategories() }), let cycle = reading.cycleID else { return [] }
        let dayKey = (try? DiaryLineRenderer.today(context: ModelContext(session.container), now: now))?.description ?? GregorianDay.containing(now, in: session.activePlace.timeZone).description
        let planned = (try? ModelContext(session.container).fetch(FetchDescriptor<NotificationLedger>()))?.filter { $0.deletedAt == nil && $0.state == "submitted" && $0.requestID.hasPrefix("mal.alert80.") } ?? []
        return reading.shelves.compactMap { shelf in
            let id = "mal.alert80.\(cycle.uuidString).\(shelf.id.uuidString)"
            return RoomReminders.limit80(categoryID: shelf.id, cycleID: cycle, spentMinor: shelf.spentMinor, limitMinor: shelf.limitMinor, dayKey: dayKey, prayerDays: prayerDays, now: now,
                                         scheduledAt: planned.filter { $0.requestID == id }.map(\.scheduledFor).max())
        }
    }

    /// One generic reminder for the oldest account/card/installment due for review; never exposes balances or provider names.
    static func reconciliationCandidates(session: AppSession, prayerDays: [PrayerDay], now: Date) -> [NotificationCandidate] {
        let interval = Int(session.number("mal.reconcileEveryDays"))
        guard (1...365).contains(interval), let reading = MoneyReadingCache.read(session, now, \.reconcile, { try AppMoneyService(app: session).loadReconcile(at: now) }) else { return [] }
        let context = ModelContext(session.container)
        let planned = (try? context.fetch(FetchDescriptor<NotificationLedger>()))?.filter {
            $0.deletedAt == nil && $0.state == "submitted" && $0.requestID.hasPrefix("mal.reconcile.")
        } ?? []
        return reading.rows.compactMap { row in
            guard let since = row.since else { return nil }
            let id = "mal.reconcile.\(row.id.uuidString).\(since).\(interval)"
            return RoomReminders.reconciliation(lineID: row.id, since: since, everyDays: interval,
                timeZone: session.activePlace.timeZone, prayerDays: prayerDays, now: now,
                scheduledAt: planned.first { $0.requestID == id }?.scheduledFor)
        }.sorted { $0.dueAt == $1.dueAt ? $0.id < $1.id : $0.dueAt < $1.dueAt }.prefix(1).map { $0 }
    }

    /// Reads day keys, booleans and letter triggers only; no diary text is read for scheduling.
    static func diaryCandidates(session: AppSession, prayerDays: [PrayerDay], now: Date) async throws -> [NotificationCandidate] {
        guard session.number("notes.dailyCap") > 0 else { return [] }
        let diary = AppDiaryService(app: session, clock: { now })
        let today: GregorianDay
        do { today = try diary.diaryDay() }
        catch let error as CoreError {
            // A polar day has no prayer boundary to anchor the shared day. Keep the
            // room's reminders quiet rather than failing the whole notification refresh.
            if error == .missingPrayerTimes { return [] }
            throw error
        }
        let context = ModelContext(session.container)
        let letters = try context.fetch(FetchDescriptor<Letter>(predicate: #Predicate { $0.deletedAt == nil && $0.mergedInto == nil && $0.openedAt == nil }))
        var result: [NotificationCandidate] = []
        for day in prayerDays where day.day >= today {
            let dayKey = day.day.description
            // The day's line: one reminder after Isha while nothing is written for that day; it is dropped at delivery if a line arrives first.
            if session.bool("notes.eveningLine"),
               try context.fetchCount(FetchDescriptor<Entry>(predicate: #Predicate { $0.dayKey == dayKey && $0.deletedAt == nil && $0.mergedInto == nil })) == 0,
               let candidate = RoomReminders.diary(.line, day: day, time: .afterIsha, prayerDays: prayerDays, now: now) { result.append(candidate) }
            let letterDue = letters.contains { letter in
                letter.state == DiaryLetterState.eligible.rawValue ? day.day == today
                    : letter.state == DiaryLetterState.sealed.rawValue && letter.triggerKind == DiaryLetterTrigger.date.rawValue && letter.triggerValue == day.day.description
            }
            if letterDue, let candidate = RoomReminders.diary(.letter, day: day, time: .afterFajr, prayerDays: prayerDays, now: now) { result.append(candidate) }
        }
        // «في مثل هذا اليوم» only when today truly has a memory on its date, not an echo or a random page.
        let time = RoomReminders.PrayerReminderTime(rawValue: session.string("notes.onThisDay")) ?? .afterIsha
        if time != .off, session.protectedDataAuthorized, !session.maintenanceInProgress,
           let day = prayerDays.first(where: { $0.day == today }),
           [.gregorian, .hijri].contains(diary.memorySelection(facts: try await diary.memoryFactsOffMain(), today: today).match),
           let candidate = RoomReminders.diary(.onThisDay, day: day, time: time, prayerDays: prayerDays, now: now) { result.append(candidate) }
        return result
    }

    static func content(for candidate: NotificationCandidate, plan: NotificationPlan, session: AppSession, habitNames: [String: String]) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent(), id = candidate.id, digits = MadarNumberFormatter(style: session.string("core.numerals") == "western" ? .western : .hindi)
        content.sound = .default
        content.threadIdentifier = id.split(separator: ".").first.map(String.init).map { $0 + "." + candidate.dayKey } ?? candidate.dayKey
        if id.hasPrefix("quran.") {
            let late = id.hasSuffix(".late")
            content.title = late ? QuranReminderCopy.lateTitle : QuranReminderCopy.title
            let gentle = late ? NudgeWording.body(.quranReview, dayKey: candidate.dayKey) : NudgeWording.body(.quranWird, dayKey: candidate.dayKey)
            // Notifications audit (23 Nov): name what is waiting («ورد اليوم: البقرة ١٤٢–١٥٧»), with the gentle line beneath.
            let detail: String?
            if let planned = session.plannedQuranReminderDetails[id] {
                detail = planned.line
            } else {
                detail = AppQuranService(session: session, clock: { Date() }).reminderDetail(at: candidate.dueAt, late: late)
            }
            content.body = detail.map { late ? $0 : $0 + "\n" + gentle } ?? gentle
            content.userInfo = ["dayKey": candidate.dayKey, "room": "quran"]
            if !late { content.categoryIdentifier = PrayerNotificationCoordinator.wirdCategoryID }
        } else if id.hasPrefix("digest.") {
            content.title = "ملخّص تذكيراتك"
            let members = plan.digestMembers[id] ?? [], kinds = RoomReminders.digestKinds(memberIDs: members)
            content.body = "لديك " + reminderCount(members.count, digits) + (kinds.isEmpty ? "" : ": " + kinds.joined(separator: "، "))
            content.userInfo = ["dayKey": candidate.dayKey, "room": "bahw"]
        } else if isBahwSuggestionReminder(id) {
            // The lock-screen copy never reveals the selected room, habit, book, or diary state.
            content.title = "البهو"
            content.body = "حان وقت العودة إلى الخطوة التي اخترتها"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "bahw"]
        } else if id.hasPrefix("habits."), let members = RoomReminders.groupedHabitIDs(id) {
            let names = members.compactMap { habitNames[$0.uuidString] }
            content.title = "عاداتك تنتظرك"
            let listed = names.count > 3 ? names.prefix(2).joined(separator: "، ") + " و" + arabicCount(names.count - 2, ["واحدة أخرى", "اثنتان أخريان", "عادات أخرى", "عادة أخرى"], digits) : names.joined(separator: "، ")
            content.body = names.isEmpty ? "حان وقت " + arabicCount(members.count, ["عادة", "عادتين", "عادات", "عادة"], digits) : "حان وقت: " + listed
            content.userInfo = ["dayKey": candidate.dayKey, "room": "habits"]
        } else if id.hasPrefix("habits.") {
            let habitID = String(id.split(separator: ".").last ?? "")
            content.title = habitNames[habitID] ?? "عادتك"
            // Never promise to keep a streak that does not exist: a first step starts one.
            let reading = (try? HabitRepository(context: ModelContext(session.container)).readings(at: Date()))?.first { $0.id.uuidString == habitID }
            let streak = reading?.summary.streak ?? 0
            content.body = NudgeWording.body(streak > 0 ? .habitKeepStreak : .habitFirstStep, dayKey: candidate.dayKey)
            if id.contains(".eve.") {
                content.body = "موعدها بكرة. نويت؟"
            }
            if id.contains(".final.") {
                let frequency = reading?.summary.current?.rule.frequency ?? .daily
                content.title = "سلسلة " + (habitNames[habitID] ?? "عادتك") + " " + habitPeriodCount(streak, frequency, digits) + " بتروح الليلة"
                content.body = "فاتتك أمس. سوّها الحين وتبقى."
            }
            content.userInfo = ["dayKey": candidate.dayKey, "room": "habits", "habit": habitID]
            // The amount the buttons name is fixed when the reminder is planned, so a plan edited before the tap cannot change what a tap logs.
            if let target = reading?.summary.current?.rule.target, target > 1 { content.userInfo["amount"] = target }
            if reading?.source == nil, !id.contains(".eve.") {
                let rule = reading?.summary.current?.rule
                let amount = rule.map { ($0.measure == .count || $0.measure == .duration) && $0.target > 1 } ?? false
                content.categoryIdentifier = amount ? PrayerNotificationCoordinator.habitAmountCategoryID(reading!.id) : PrayerNotificationCoordinator.habitCategoryID
            }
        } else if id.hasPrefix("notes.") {
            // §8 item 10 matrix copy. Never diary text.
            content.title = "المذكرات"
            content.body = id.hasSuffix(".line") ? NudgeWording.body(.diaryLine, dayKey: candidate.dayKey)
                : id.hasSuffix(".letter") ? "وصلتك رسالة من ماضيك" : "عندك ذكرى من هذا اليوم"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "notes"]
        } else if id.hasPrefix("mal.card") {
            // Always amount-free, including core.hideMoneyOutside's default.
            content.title = "سداد البطاقة"
            content.body = id.hasPrefix("mal.cardCash.") ? "راجع سداد بطاقتك اليوم؛ النقد الحالي لا يغطي الالتزامات المعروفة" : "موعد سداد بطاقتك " + (session.string("mal.cardDue") == "1day" ? "غدًا" : "بعد ثلاثة أيام") + "؛ راجع الكشف والنقد المتاح"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "mal"]
        } else if id.hasPrefix("mal.billDue.") {
            content.title = "موعد فاتورة"
            // Notifications audit (23 Nov): say when in words instead of «قريبًا»; like the card, no name or amount on the lock screen.
            let when = id.hasSuffix(".0") ? "اليوم" : id.hasSuffix(".1") ? "غدًا" : id.hasSuffix(".3") ? "بعد ثلاثة أيام" : "قريبًا"
            content.body = "عندك فاتورة أو اشتراك يستحق " + when
            content.userInfo = ["dayKey": candidate.dayKey, "room": "mal"]
        } else if id.hasPrefix("mal.alert80.") {
            // RU2: notifications stay amount-free even when amounts are visible inside the app.
            // Owner, 26 Oct: name the category and the 80% line, never an amount.
            let categoryID = String(id.split(separator: ".").last ?? "")
            let category = (try? AppMoneyService(app: session).loadCategories())?.shelves.first { $0.id.uuidString == categoryID }?.name
            content.title = "حدود الصرف"
            content.body = category.map { "بلغت " + digits.string(80) + "٪ من حد «\($0)» لهذه الدورة" } ?? "بلغ أحد تصنيفاتك " + digits.string(80) + "٪ من حدّه لهذه الدورة"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "mal"]
        } else if id.hasPrefix("mal.reconcile.") {
            content.title = "مطابقة الرصيد"
            content.body = "راجع أرصدة حساباتك والتزاماتك؛ دقيقة واحدة تكفي"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "mal"]
        } else if id.hasPrefix("mal.zakat.") {
            content.title = "الزكاة"
            content.body = "يحين موعد الحساب السنوي الذي اخترته " + zakatWhen(id)
            content.userInfo = ["dayKey": candidate.dayKey, "room": "mal"]
        } else {
            content.title = "مدار"
            content.body = "افتح مدار ليحدّث تذكيراتك"
            content.userInfo = ["dayKey": candidate.dayKey, "room": "bahw"]
        }
        return content
    }

    /// «mal.zakat.<lead>.<day>»: how far off the anniversary is, in words (never a digit beside an amount-free reminder).
    private static func zakatWhen(_ id: String) -> String {
        switch id.split(separator: ".").dropFirst(2).first.map(String.init) { case "1day": "غدًا"; case "1week": "بعد أسبوع"; case "1month": "بعد نحو شهر"; default: "قريبًا" }
    }

    static func ledgerKind(_ id: String) -> String {
        if id.hasPrefix("quran.") { return id.hasSuffix(".late") ? "late" : "wird" }
        if id.hasPrefix("digest.") { return "digest" }
        if id.hasPrefix("qada.") { return "qada" }
        if id.hasPrefix("habits.") { return "habit" }
        if isBahwSuggestionReminder(id) { return "suggestion" }
        if id.hasPrefix("mal.alert80.") { return "alert80" }
        if id.hasPrefix("mal.card") { return id.hasPrefix("mal.cardCash.") ? "cardCash" : "cardDue" }
        if id.hasPrefix("mal.billDue.") { return "billDue" }
        if id.hasPrefix("mal.zakat.") { return "zakat" }
        if id.hasPrefix("mal.reconcile.") { return "reconciliation" }
        if id.hasPrefix("notes.") { return id.hasSuffix(".line") ? "line" : id.hasSuffix(".letter") ? "letter" : "onThisDay" }
        return "nudge"
    }

    static func ledgerClassification(for requestID: String, kind: String?) -> (room: String, requestClass: String) {
        switch requestID.split(separator: ".", maxSplits: 1).first {
        case "quran": ("quran", "room")
        case "mal": ("mal", "room")
        case "habits": ("habits", "room")
        case "notes": ("notes", "room")
        case "digest": ("core", "digest")
        case "nudge": ("core", "nudge")
        default: ("salah", kind == "activityStart" ? "room" : "prayer")
        }
    }

    static func tracksReminderBudget(_ row: NotificationLedger) -> Bool {
        guard row.deletedAt == nil, row.mergedInto == nil,
              row.state == "submitted" || row.state == "observed" else { return false }
        if ["room", "digest", "nudge"].contains(row.requestClass) { return true }
        // Older versions classified habit, diary and nudge reminders as prayer asks.
        return ledgerClassification(for: row.requestID, kind: row.kind).requestClass != "prayer"
    }

    /// Whether a room reminder still matters when it arrives in the foreground; a stale one stays silent.
    static func stillRelevant(_ id: String, session: AppSession, now: Date) throws -> Bool {
        if isBahwSuggestionReminder(id) { return false }
        // Decides whether a reminder about to show is still true: always from live rows, never from the planning cache.
        let cache = session.moneyReadingCache
        cache.liveReads += 1
        defer { cache.liveReads -= 1 }
        if id.hasPrefix("quran.") || id.hasPrefix("digest.") {
            let value = try AppQuranService(session: session, clock: { now }).snapshot()
            guard id.hasPrefix("quran.") else { return true }
            return id.hasSuffix(".late") ? (session.bool("quran.lateReminder") && value.pages.contains { $0.isDue && !$0.isFar })
                : (session.string("quran.wirdReminder") != "off" && AppQuranService.needsWird(value))
        }
        if id.hasPrefix("qada.") {
            return false
        }
        if id.hasPrefix("habits."), let members = RoomReminders.groupedHabitIDs(id) {
            let readings = try HabitRepository(context: ModelContext(session.container)).readings(at: now)
            return readings.contains { reading in members.contains(reading.id) && reading.reminder == "push" && !reading.paused && reading.summary.current?.met == false }
        }
        if id.hasPrefix("habits."), let habitID = UUID(uuidString: String(id.split(separator: ".").last ?? "")) {
            let reading = try HabitRepository(context: ModelContext(session.container)).readings(at: now).first { $0.id == habitID }
            if id.contains(".final.") { return reading.map { $0.reminder != "none" && $0.summary.atRisk && !$0.paused && $0.summary.current?.met == false } ?? false }
            return reading.map { $0.reminder == "push" && !$0.paused && $0.summary.current?.met == false } ?? false
        }
        if id.hasPrefix("notes.") {
            guard session.number("notes.dailyCap") > 0 else { return false }
            let dayKey = id.split(separator: ".").dropFirst().first.map(String.init) ?? ""
            // Owner, 10 Dec 2026: the diary intention is removed; a request left over from before never reaches the user.
            if id.hasSuffix(".niyya") { return false }
            if id.hasSuffix(".line") {
                guard session.bool("notes.eveningLine") else { return false }
                return try ModelContext(session.container).fetchCount(FetchDescriptor<Entry>(predicate: #Predicate { $0.dayKey == dayKey && $0.deletedAt == nil && $0.mergedInto == nil })) == 0
            }
            return id.hasSuffix(".letter") || session.string("notes.onThisDay") != "off"
        }
        if id.hasPrefix("mal.card") {
            guard session.string("mal.cardDue") != "off", let cardID = id.split(separator: ".").dropFirst(2).first.flatMap({ UUID(uuidString: String($0)) }),
                  let reading = try? AppMoneyService(app: session).loadCards(at: now),
                  let due = reading.dues.first(where: { $0.cardID == cardID && $0.day.description == id.split(separator: ".").last.map(String.init) }) else { return false }
            return due.amountMinor > 0 && (!id.hasPrefix("mal.cardCash.") || due.cashAfterMinor < 0)
        }
        if id.hasPrefix("mal.billDue.") {
            let parts = id.split(separator: ".")
            guard session.string("mal.cardDue") != "off", parts.count == 5, let billID = UUID(uuidString: String(parts[2])),
                  let reading = try? AppMoneyService(app: session).loadObligations() else { return false }
            return (reading.bills + reading.subscriptions).contains { $0.obligationID == billID && $0.due.description == String(parts[3]) }
        }
        if id.hasPrefix("mal.reconcile.") {
            let repository = try PrayerRepository(context: ModelContext(session.container))
            let place = repository.place(at: now), firstDay = repository.prayerDay(at: now), options = repository.calculationOptions(at: now)
            let days = (0..<4).compactMap { PrayerTimesEngine.calculate(day: firstDay.adding(days: $0), place: place, options: options) }
            let candidates = reconciliationCandidates(session: session, prayerDays: days, now: now)
            return candidates.contains { $0.id == id }
        }
        if id.hasPrefix("mal.zakat.") {
            let parts = id.split(separator: ".").map(String.init)
            guard parts.count == 4, let leadDays = zakatLeadDays(parts[2]),
                  session.string("mal.zakatReminder") == parts[2],
                  let anniversary = try? GregorianDay(parts[3]) else { return false }
            guard session.protectedDataAuthorized else {
                let today = GregorianDay.containing(now, in: session.activePlace.timeZone)
                let rows = try ModelContext(session.container).fetch(FetchDescriptor<NotificationLedger>())
                return rows.contains { row in
                    row.deletedAt == nil && row.mergedInto == nil && row.state == "submitted"
                        && row.room == "mal" && row.kind == "zakat" && row.requestClass == "room"
                        && row.requestID == id && row.dayKey == today.description
                }
            }
            guard let key = zakatHawlKey(session: session),
                  let hawl = MoneyHawl.read(key, at: now, app: session),
                  [hawl.anniversary, hawl.followingAnniversary].contains(anniversary) else { return false }
            let reminderDay = anniversary.adding(days: -leadDays)
            return GregorianDay.containing(now, in: session.activePlace.timeZone) == reminderDay
        }
        if id.hasPrefix("mal.alert80.") {
            // Reuse the same cycle/category threshold as planning. A raised limit, refund,
            // removal or closed cycle can make an already queued alert obsolete.
            return limitCandidates(session: session, prayerDays: [], now: now).contains { $0.id == id }
        }
        return false // «افتح مدار» while Madar is open says nothing.
    }

    /// Where a tap lands: the room the reminder speaks for.
    static func open(_ id: String, userInfo: [AnyHashable: Any], session: AppSession) {
        if isBahwSuggestionReminder(id) {
            session.selectedTab = "foundation"
        } else if id.hasPrefix("quran.") {
            let sessionKind = id.hasSuffix(".late") ? "review" : "wird"
            session.open(URL(string: "madar://quran/session/\(sessionKind)")!)
        }
        else if id.hasPrefix("qada.") { session.selectedTab = "foundation" }
        else if id.hasPrefix("mal.cardDue.") || id.hasPrefix("mal.cardCash.") {
            let components = id.split(separator: ".")
            if components.count == 4, let cardID = UUID(uuidString: String(components[2])) {
                let tab = id.hasPrefix("mal.cardCash.") ? "cash" : "calendar"
                session.open(URL(string: "madar://mal/card/\(cardID.uuidString)?tab=\(tab)")!)
            } else { session.selectedTab = "money" }
        }
        else if id.hasPrefix("mal.billDue.") { session.selectedTab = "money" }
        else if id.hasPrefix("mal.alert80.") { session.open(URL(string: "madar://mal/categories")!) }
        else if id.hasPrefix("mal.reconcile.") { session.open(URL(string: "madar://mal/reconcile")!) }
        else if id.hasPrefix("mal.zakat.") { session.open(URL(string: "madar://mal/zakat")!) }
        else if id.hasPrefix("notes.") {
            if id.hasSuffix(".letter") {
                session.open(URL(string: "madar://notes/letters")!)
            } else if let rawDay = userInfo["dayKey"] as? String, (try? GregorianDay(rawDay)) != nil {
                session.open(URL(string: "madar://notes/day/\(rawDay)")!)
            } else {
                session.open(URL(string: "madar://notes/today")!)
            }
        }
        else if id.hasPrefix("habits.") {
            session.habitRouteID = (userInfo["habit"] as? String).flatMap(UUID.init(uuidString:))
            session.selectedTab = "foundation"; session.habitsOpen = true
        } else { session.selectedTab = "foundation" }
    }

    /// RU3: the Arabic plural comes from the catalog, the digits from core.numerals.
    static func reminderCount(_ count: Int, _ digits: MadarNumberFormatter) -> String {
        let formatted = digits.string(count)
        // Interpolation wraps the digits in bidi isolates; a notification body is plain Arabic text, so drop them.
        return String(localized: "notif.reminders", defaultValue: "\(count) \(formatted)", table: "Prayer", locale: Locale(identifier: "ar"))
            .replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
    }
}

/// The Quran reminders' fixed copy, shared by the notification and its preview in «التذكير والودجات» so the preview never promises other words.
enum QuranReminderCopy {
    static let title = "وردك ينتظرك", body = "دقائق مع القرآن تكفي، تابع من حيث توقفت"
    static let lateTitle = "مراجعة اليوم", lateBody = "أوجه تنتظر مراجعتك قبل أن تبعد عنك"
}

/// Money readings for reminder planning, kept while the money tables, the money settings, the day and the store are unchanged.
/// A money revision covers money writes, settings reloads and store replacement. Ledger and foreground relevance checks stay live.
@MainActor final class MoneyReadingCache {
    struct Key: Equatable { let container: ObjectIdentifier; let day: String; let unlocked: Bool; let settings: [String: MadarData.JSONValue]; let revision: Int }
    struct Slots {
        var cards: MoneyCardsReading??; var obligations: MoneyObligationsReading??
        var categories: MoneyCategoriesReading??; var reconcile: MoneyReconcileReading??
    }
    private var key: Key?
    private var slots = Slots()
    var liveReads = 0

    func invalidate() {
        key = nil
        slots = Slots()
    }

    static func read<T>(_ session: AppSession, _ now: Date, _ slot: WritableKeyPath<Slots, T??>, _ load: () throws -> T) -> T? {
        let cache = session.moneyReadingCache
        if cache.liveReads > 0 { return try? load() }
        let current = currentKey(session, now)
        if cache.key != current { cache.key = current; cache.slots = Slots() }
        if let cached = cache.slots[keyPath: slot] { return cached }
        // A failed read (busy store, locked data) is not kept: the next refresh tries again.
        guard let value = try? load() else { return nil }
        cache.slots[keyPath: slot] = .some(value)
        return value
    }
    private static func currentKey(_ session: AppSession, _ now: Date) -> Key {
        let settings = session.values.filter { $0.key.hasPrefix("mal.") || $0.key.hasPrefix("core.") }
        return Key(container: ObjectIdentifier(session.container),
                   day: GregorianDay.containing(now, in: session.activePlace.timeZone).description,
                   unlocked: session.protectedDataAuthorized, settings: settings, revision: session.moneyRevision)
    }
}
