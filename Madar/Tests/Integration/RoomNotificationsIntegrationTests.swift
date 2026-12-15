import XCTest
import SwiftData
import UserNotifications
import MadarData
import MadarCore
@testable import Madar

/// M4-F02: built rooms share the arbiter; app protection hides content (§8 item 10); a tap opens the room it speaks for.
@MainActor final class RoomNotificationsIntegrationTests: XCTestCase {
    func testHabitNotificationAmountRequiresAWholeValidInput() {
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount(" ٢٫٥ "), 3)
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount("12"), 12)
        XCTAssertNil(PrayerNotificationCoordinator.typedAmount("-٣"))
        XCTAssertNil(PrayerNotificationCoordinator.typedAmount("٣ص٥"))
        XCTAssertNil(PrayerNotificationCoordinator.typedAmount("٣ ٥"))
        // A thousands separator groups (a habit of ١٬٠٠٠ steps is 1000), while «٢،٥» and «2,5» stay a fraction (3).
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount("١٬٠٠٠"), 1_000)
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount("12,500"), 12_500)
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount("٢،٥"), 3)
        XCTAssertEqual(PrayerNotificationCoordinator.typedAmount("2,5"), 3)
        // «⑩» has a whole-number value of ten; it used to become Character("10") and trap.
        XCTAssertNil(PrayerNotificationCoordinator.typedAmount("⑩"))
    }

    func testCardRemindersAreAmountFreeAndStopAfterPaymentOrOff() throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight"), "mal.cardDue": .string("3days")])
        app.authorizeProtectedData()
        let c = ModelContext(app.container), account = Account(); account.balanceMinor = 10_000; account.balanceAt = now; c.insert(account)
        let card = Card(); card.name = "بطاقة سرية"; card.accountID = account.id; c.insert(card)
        let statement = Statement(); statement.cardID = card.id; statement.closeDate = now.addingTimeInterval(-86400); statement.statementMinor = 50_000; statement.dueDate = day.day.adding(days: 3).date(in: day.place.timeZone); c.insert(statement); try c.save(); try app.reload()
        let candidates = RoomNotificationContent.cardCandidates(session: app, prayerDays: [day], now: now)
        XCTAssertEqual(candidates.count, 1)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertTrue(candidate.id.hasPrefix("mal.cardDue.")); XCTAssertTrue(RoomNotificationContent.isRoomRequest(candidate.id))
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: now, timeZone: day.place.timeZone, policy: .init(staleNudgeEnabled: false))
        let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
        XCTAssertNil(content.body.rangeOfCharacter(from: .decimalDigits))
        XCTAssertFalse(content.body.contains(card.name))
        XCTAssertTrue(content.body.contains("بعد ثلاثة أيام"), "the card reminder says when, in words")
        RoomNotificationContent.open(candidate.id, userInfo: content.userInfo, session: app)
        XCTAssertEqual(app.selectedTab, "money"); XCTAssertFalse(app.moneyOpen)
        XCTAssertEqual(app.moneyRoute?.path, ["card", card.id.uuidString])
        XCTAssertEqual(app.moneyRoute?.parameters["tab"], "calendar")
        statement.dueDate = day.day.date(in: day.place.timeZone); statement.updatedAt = .now; try c.save(); try app.reload(domains: .money) // a real write reports its room, which moves the money revision
        let cash = try XCTUnwrap(RoomNotificationContent.cardCandidates(session: app, prayerDays: [day], now: now).first)
        XCTAssertTrue(cash.id.hasPrefix("mal.cardCash."))
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(cash.id, session: app, now: now))
        RoomNotificationContent.open(cash.id, userInfo: ["dayKey": cash.dayKey], session: app)
        XCTAssertEqual(app.moneyRoute?.path, ["card", card.id.uuidString])
        XCTAssertEqual(app.moneyRoute?.parameters["tab"], "cash")
        let payment = MoneyTransaction(); payment.kind = "cardPayment"; payment.cardID = card.id; payment.fromAccountID = account.id; payment.eventAt = now; payment.dayKey = day.day.description; payment.amountMinor = 50_000; payment.homeAmountMinor = 50_000; c.insert(payment); try c.save(); try app.reload(domains: .money)
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(cash.id, session: app, now: now))
        XCTAssertTrue(RoomNotificationContent.cardCandidates(session: app, prayerDays: [day], now: now).isEmpty)
        _ = try SettingsStore(context: c).stage(["mal.cardDue": .string("off")]); try c.save(); try app.reload()
        XCTAssertTrue(RoomNotificationContent.cardCandidates(session: app, prayerDays: [day], now: now).isEmpty)
    }

    func testPrayerAndDiaryNotificationBodiesOpenTheirSpecificDestinations() throws {
        let (app, _, _, prayerDay) = try fixture(["core.dayStart": .string("midnight")])
        let day = prayerDay.day.description

        RoomNotificationContent.open("quran.\(day).late", userInfo: ["dayKey": day], session: app)
        XCTAssertEqual(app.quranRoute?.path, ["session", "review"])

        RoomNotificationContent.open("qada.\(day)", userInfo: ["dayKey": day], session: app)
        // An already-delivered legacy debt reminder lands on the lobby (owner, 17 Nov 2026).
        XCTAssertEqual(app.selectedTab, "foundation")

        RoomNotificationContent.open("notes.\(day).line", userInfo: ["dayKey": day, "room": "notes"], session: app)
        XCTAssertEqual(app.diaryRoute?.path, ["day", day])
        XCTAssertEqual(app.selectedTab, "notes")

        app.diaryRoute = nil
        RoomNotificationContent.open("notes.\(day).onThisDay", userInfo: ["dayKey": day, "room": "notes"], session: app)
        XCTAssertEqual(app.diaryRoute?.path, ["day", day])

        app.diaryRoute = nil
        RoomNotificationContent.open("notes.\(day).letter", userInfo: ["dayKey": day, "room": "notes"], session: app)
        XCTAssertEqual(app.diaryRoute?.path, ["letters"])
    }

    func testBahwSuggestionReminderUsesSubmittedLedgerGenericCopyAndCurrentRelevance() async throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight"), "bahw.smartPresence": .string("present")])
        app.authorizeProtectedData()
        let suggestions = await AppBahwService(session: app, evaluationDate: now).suggestions(ignoringSanctityMoment: true)
        let suggestion = try XCTUnwrap(suggestions.first(where: { $0.id == "notes" }))
        let dueAt = now.addingTimeInterval(60 * 60)
        let id = RoomNotificationContent.bahwSuggestionReminderID(for: suggestion.snoozeKey, token: UUID(uuidString: "12345678-1234-1234-1234-123456789abc")!)
        XCTAssertEqual(RoomNotificationContent.bahwSuggestionSnoozeKey(from: id), suggestion.snoozeKey)

        let context = ModelContext(app.container), ledger = NotificationLedger()
        ledger.requestID = id; ledger.dayKey = day.day.description; ledger.room = "core"
        ledger.kind = "suggestion"; ledger.requestClass = "nudge"; ledger.scheduledFor = dueAt; ledger.state = "submitted"
        context.insert(ledger); try context.save()

        let candidates = await RoomNotificationContent.bahwSuggestionReminderCandidates(session: app, now: now)
        let candidate = try XCTUnwrap(candidates.first { $0.id == id })
        XCTAssertEqual(candidate.room, .bahw)
        XCTAssertEqual(candidate.kind, .reminder)
        XCTAssertEqual(candidate.dueAt, dueAt)
        XCTAssertTrue(RoomNotificationContent.tracksReminderBudget(ledger))
        let pendingSnoozes = await RoomNotificationContent.pendingBahwSuggestionSnoozes(session: app, now: now)
        XCTAssertEqual(pendingSnoozes[suggestion.snoozeKey], dueAt)

        let plan = NotificationArbiter.plan(candidates: [candidate], prayerDays: [day], now: now,
                                            timeZone: day.place.timeZone, policy: .init(staleNudgeEnabled: false))
        let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
        XCTAssertEqual(content.title, "البهو")
        XCTAssertEqual(content.body, "حان وقت العودة إلى الخطوة التي اخترتها")
        XCTAssertEqual(content.userInfo["room"] as? String, "bahw")
        XCTAssertFalse((content.title + content.body + content.userInfo.values.map { "\($0)" }.joined()).contains(suggestion.title))
        let initiallyRelevant = await RoomNotificationContent.bahwSuggestionReminderIsRelevant(id, session: app, now: dueAt)
        XCTAssertTrue(initiallyRelevant)
        RoomNotificationContent.open(id, userInfo: content.userInfo, session: app)
        XCTAssertEqual(app.selectedTab, "foundation")

        // A diary line makes the selected step stale; it must disappear from refresh and foreground delivery.
        let entry = Entry(); entry.dayKey = day.day.description; entry.ink = "normal"; entry.text = "ذكرى خاصة"; entry.eventAt = now
        context.insert(entry); try context.save(); try app.reload()
        let stillRelevant = await RoomNotificationContent.bahwSuggestionReminderIsRelevant(id, session: app, now: dueAt)
        XCTAssertFalse(stillRelevant)
        let refreshed = await RoomNotificationContent.bahwSuggestionReminderCandidates(session: app, now: now)
        XCTAssertFalse(refreshed.contains { $0.id == id })
    }

    func testBahwSuggestionReminderPassesSanctityAndDailyBudgetPlanning() throws {
        let (_, _, _, day) = try fixture(["core.dayStart": .string("midnight")])
        let now = day.maghrib.addingTimeInterval(-10 * 60)
        let candidate = NotificationCandidate(id: "nudge.suggestion.dGVzdA.12345678-1234-1234-1234-123456789abc",
                                              room: .bahw, kind: .reminder, dueAt: day.maghrib.addingTimeInterval(5 * 60),
                                              dayKey: day.day.description)
        let policy = NotificationPolicy(dailyBudget: 1, staleNudgeEnabled: false, dayBoundary: .midnight)
        let guarded = NotificationArbiter.plan(candidates: [candidate], prayerDays: [day], now: now,
                                               timeZone: day.place.timeZone, policy: policy)
        XCTAssertEqual(guarded.scheduled.first?.dueAt, day.maghrib.addingTimeInterval(20 * 60))

        let full = NotificationArbiter.plan(candidates: [candidate], prayerDays: [day], now: now,
                                            timeZone: day.place.timeZone, policy: policy,
                                            submittedBudgetByDay: [day.day.description: 1])
        XCTAssertTrue(full.droppedIDs.contains(candidate.id))
    }

    func testMoneyNotificationsOpenTheDestinationNamedByTheReminder() throws {
        let (app, _, _, day) = try fixture(["core.dayStart": .string("midnight")])
        RoomNotificationContent.open("mal.alert80.\(UUID().uuidString)", userInfo: ["dayKey": day.day.description], session: app)
        XCTAssertEqual(app.moneyRoute?.path, ["categories"])
        app.moneyRoute = nil
        RoomNotificationContent.open("mal.reconcile.\(day.day.description)", userInfo: ["dayKey": day.day.description], session: app)
        XCTAssertEqual(app.moneyRoute?.path, ["reconcile"])
        app.moneyRoute = nil
        RoomNotificationContent.open("mal.zakat.\(day.day.description)", userInfo: ["dayKey": day.day.description], session: app)
        XCTAssertEqual(app.moneyRoute?.path, ["zakat"])
    }

    func testLimitAlertStaysAmountFreeWhenMoneyIsVisibleInsideTheApp() throws {
        let (app, _, _, day) = try fixture(["core.dayStart": .string("midnight"),
                                            "core.hideMoneyUntilTouch": .bool(false)])
        app.authorizeProtectedData()
        let context = ModelContext(app.container), now = Date(), zone = ActivePlace.riyadh.timeZone
        let cycle = Cycle(); cycle.start = now.addingTimeInterval(-20 * 86_400); cycle.expectedEnd = now.addingTimeInterval(10 * 86_400); context.insert(cycle)
        let category = MadarData.Category(); category.name = "مطاعم"; context.insert(category)
        let limit = CategoryLimit(); limit.categoryID = category.id; limit.mode = "fixed"; limit.limitMinor = 100_000; context.insert(limit)
        let account = Account(); context.insert(account)
        let transaction = MoneyTransaction(); transaction.kind = "expense"; transaction.categoryID = category.id
        transaction.cycleID = cycle.id; transaction.fromAccountID = account.id; transaction.eventAt = now
        transaction.dayKey = GregorianDay.containing(now, in: zone).description; transaction.tzID = zone.identifier
        transaction.dayPolicy = "midnight@1"; transaction.method = "cash"; transaction.source = "manual"
        transaction.reviewState = "ok"; transaction.amountMinor = 90_000; transaction.homeAmountMinor = 90_000; context.insert(transaction)
        let allocation = Allocation(); allocation.transactionID = transaction.id; allocation.cycleID = cycle.id
        allocation.target = "daily"; allocation.amountMinor = -90_000; allocation.kind = "spend"
        allocation.idempotencyKey = UUID().uuidString; context.insert(allocation)
        try context.save(); try app.reload()

        let shelf = try XCTUnwrap(AppMoneyService(app: app).loadCategories().shelves.first { $0.id == category.id })
        XCTAssertEqual(shelf.spentMinor, 90_000); XCTAssertEqual(shelf.percentUsed, 90)
        let candidate = try XCTUnwrap(RoomNotificationContent.limitCandidates(session: app, prayerDays: [], now: now).first)
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: now,
                                            timeZone: zone, policy: .init(staleNudgeEnabled: false))

        for hideMoney in [false, true] {
            _ = try SettingsStore(context: context).stage(["core.hideMoneyUntilTouch": .bool(hideMoney)])
            try context.save(); try app.reload()
            let body = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:]).body
            // OR-25 (owner, 26 Oct): name the category and the 80% line; the only digits are that line, never an amount.
            XCTAssertEqual(body, "بلغت ٨٠٪ من حد «مطاعم» لهذه الدورة")
            XCTAssertNil(body.replacingOccurrences(of: "٨٠٪", with: "").rangeOfCharacter(from: .decimalDigits))
            XCTAssertFalse(body.contains("باقي"))
        }
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now))
        XCTAssertFalse(try RoomNotificationContent.stillRelevant("mal.alert80.\(UUID().uuidString).\(category.id.uuidString)", session: app, now: now), "An earlier cycle must not alert in this cycle")

        limit.limitMinor = 200_000; limit.updatedAt = .now; try context.save(); try app.reload()
        XCTAssertTrue(RoomNotificationContent.limitCandidates(session: app, prayerDays: [], now: now).isEmpty)
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "Raising the limit makes the queued 90/100 alert obsolete")

        limit.limitMinor = 100_000; allocation.amountMinor = -79_999; try context.save(); try app.reload()
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "Below 80% is not relevant")
        allocation.amountMinor = -80_000; try context.save(); try app.reload()
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "Exactly 80% remains relevant")

        transaction.deletedAt = now; try context.save(); try app.reload()
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "A removed expense cannot keep a stale alert alive")
        transaction.deletedAt = nil; limit.mode = "none"; try context.save(); try app.reload()
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "Turning off the limit removes the alert")
        limit.mode = "fixed"
        _ = try SettingsStore(context: context).stage(["mal.alert80": .bool(false)])
        try context.save(); try app.reload()
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now))
    }

    func testReconciliationReminderUsesSharedBudgetAndAmountFreeCopy() throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight"), "mal.reconcileEveryDays": .number(90)])
        app.authorizeProtectedData()
        let context = ModelContext(app.container), account = Account()
        account.name = "synthetic private account"; account.currency = "SAR"; account.balanceMinor = 1_234_567
        account.balanceAt = now.addingTimeInterval(-100 * 86_400); context.insert(account); try context.save(); try app.reload()

        let candidates = RoomNotificationContent.reconciliationCandidates(session: app, prayerDays: [day], now: now)
        XCTAssertEqual(candidates.count, 1)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertTrue(candidate.id.hasPrefix("mal.reconcile.")); XCTAssertTrue(RoomNotificationContent.isRoomRequest(candidate.id))
        XCTAssertEqual(RoomNotificationContent.ledgerKind(candidate.id), "reconciliation")
        let plan = NotificationArbiter.plan(candidates: candidates, prayerDays: [day], now: now, timeZone: day.place.timeZone,
                                            policy: .init(dailyBudget: 1, staleNudgeEnabled: false))
        XCTAssertEqual(plan.scheduled.map(\.id), [candidate.id], "It uses the existing per-device reminder budget and prayer guard")
        let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
        let shown = content.title + content.body
        XCTAssertEqual(content.body, "راجع أرصدة حساباتك والتزاماتك؛ دقيقة واحدة تكفي")
        XCTAssertNil(shown.rangeOfCharacter(from: .decimalDigits))
        XCTAssertFalse(shown.contains("synthetic private account"))
        XCTAssertEqual(content.userInfo["room"] as? String, "mal")
        XCTAssertEqual(content.userInfo["dayKey"] as? String, candidate.dayKey)
        RoomNotificationContent.open(candidate.id, userInfo: content.userInfo, session: app)
        XCTAssertEqual(app.selectedTab, "money")
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now))

        let last = Reconciliation(); last.accountID = account.id; last.at = now; last.expectedMinor = account.balanceMinor
        last.observedMinor = account.balanceMinor; last.deltaMinor = 0; context.insert(last); try context.save(); try app.reload()
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(candidate.id, session: app, now: now), "A saved reconciliation makes the old request stale")
    }

    func testMoneyReminderPlanningCacheBelongsToItsSessionAndLiveCheckBypassesIt() throws {
        let (first, root, now, day) = try fixture(["core.dayStart": .string("midnight"), "mal.reconcileEveryDays": .number(90)])
        first.authorizeProtectedData()
        let context = ModelContext(first.container)
        let account = Account()
        account.name = "حساب اختبار"
        account.balanceMinor = 1_234
        account.balanceAt = now.addingTimeInterval(-100 * 86_400)
        context.insert(account)
        try context.save()

        // Sharing the container makes the complete planning fingerprint identical for both sessions.
        let second = try AppSession(container: first.container, groupDirectory: root.appending(path: "Second"))
        second.authorizeProtectedData()
        let reminder = try XCTUnwrap(RoomNotificationContent.reconciliationCandidates(session: first, prayerDays: [day], now: now).first)
        var emptyReading = try AppMoneyService(app: second).loadReconcile(at: now)
        emptyReading.rows = []
        let secondPlan = MoneyReadingCache.read(second, now, \.reconcile) { emptyReading }
        XCTAssertEqual(secondPlan?.rows.count, 0)
        XCTAssertTrue(RoomNotificationContent.reconciliationCandidates(session: second, prayerDays: [day], now: now).isEmpty)
        XCTAssertEqual(RoomNotificationContent.reconciliationCandidates(session: first, prayerDays: [day], now: now).map(\.id), [reminder.id])

        XCTAssertTrue(try RoomNotificationContent.stillRelevant(reminder.id, session: second, now: now))
        XCTAssertTrue(RoomNotificationContent.reconciliationCandidates(session: second, prayerDays: [day], now: now).isEmpty,
                      "A foreground check reads live rows without replacing the planning snapshot.")
        second.bindContainer(first.container)
        XCTAssertEqual(RoomNotificationContent.reconciliationCandidates(session: second, prayerDays: [day], now: now).map(\.id), [reminder.id],
                       "A rebind discards the previous planning snapshot.")
    }

    func testZakatReminderSchedulesAmountFreeWhileProtectedDataIsClosedAndStopsWhenOff() throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight"), "mal.zakatReminder": .string("1week")])
        app.authorizeProtectedData()
        let context = ModelContext(app.container), profile = ZakatProfile()
        profile.hawlStartHijri = "h:1448-05-01"
        context.insert(profile); try context.save(); try app.reload()
        let candidates = RoomNotificationContent.zakatCandidates(session: app, now: now)
        XCTAssertEqual(candidates.count, 2, "Both upcoming anniversaries are prepared while authorized")
        let hawl = try XCTUnwrap(MoneyHawl.read("h:1448-05-01", at: now, app: app))
        XCTAssertEqual(Set(candidates.map(\.id)), Set([hawl.anniversary, hawl.followingAnniversary].map { "mal.zakat.1week.\($0)" }))
        for candidate in candidates {
            let row = NotificationLedger()
            row.dayKey = candidate.dayKey; row.requestID = candidate.id; row.room = "mal"
            row.kind = "zakat"; row.requestClass = "room"; row.scheduledFor = candidate.dueAt; row.state = "submitted"
            context.insert(row)
        }
        try context.save(); try app.reload()
        app.redactProtectedData()
        XCTAssertFalse(app.protectedDataAuthorized, "Background scheduling must not depend on protected data being open")
        XCTAssertThrowsError(try AppMoneyService(app: app).loadZakat(at: now), "Protected Zakat data remains unavailable while closed")

        let restored = RoomNotificationContent.zakatCandidates(session: app, now: now)
        XCTAssertEqual(Set(restored.map(\.id)), Set(candidates.map(\.id)), "The locked scheduler restores already-published requests from ledger metadata")
        XCTAssertEqual(restored.map(\.dueAt), candidates.map(\.dueAt))
        XCTAssertTrue(candidates.allSatisfy { $0.kind == .annualReminder && RoomNotificationContent.isRoomRequest($0.id) })
        XCTAssertEqual(Set(candidates.map { RoomNotificationContent.ledgerKind($0.id) }), ["zakat"])

        let planningDays = RoomNotificationContent.planningPrayerDays(session: app, candidates: restored, current: [day], now: now)
        let plan = NotificationArbiter.plan(candidates: restored, prayerDays: planningDays, now: now, timeZone: day.place.timeZone,
            policy: .init(dailyBudget: 4, staleNudgeEnabled: false, dayBoundary: .midnight))
        XCTAssertEqual(Set(plan.scheduled.map(\.id)), Set(restored.map(\.id)))
        for candidate in restored {
            let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
            let shown = content.title + content.body
            XCTAssertEqual(content.title, "الزكاة")
            XCTAssertTrue(content.body.hasPrefix("يحين موعد الحساب السنوي الذي اخترته "))
            XCTAssertNil(shown.rangeOfCharacter(from: .decimalDigits), "A zakat reminder never reveals a balance or amount")
            XCTAssertFalse(content.body.contains("هول"))
            XCTAssertEqual(content.userInfo["room"] as? String, "mal")
            RoomNotificationContent.open(candidate.id, userInfo: content.userInfo, session: app)
            XCTAssertEqual(app.selectedTab, "money")
        }

        let first = try XCTUnwrap(restored.first)
        let reminderDay = GregorianDay.containing(first.dueAt, in: day.place.timeZone)
        let reminderMorning = reminderDay.date(in: day.place.timeZone).addingTimeInterval(10 * 3600)
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(first.id, session: app, now: reminderMorning))
        _ = try SettingsStore(context: context).stage(["mal.zakatReminder": .string("off")]); try context.save(); try app.reload()
        XCTAssertTrue(RoomNotificationContent.zakatCandidates(session: app, now: now).isEmpty)
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(first.id, session: app, now: reminderMorning))
    }
    private func fixture(_ settings: [String: MadarData.JSONValue]) throws -> (AppSession, URL, Date, PrayerDay) {
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarRoomNotifications-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let context = ModelContext(container), store = try SettingsStore(context: context)
        _ = try store.stage(settings); try context.save()
        let now = ISO8601DateFormatter().date(from: "2026-10-15T02:00:00+03:00")!
        let day = try XCTUnwrap(PrayerTimesEngine.calculate(day: GregorianDay("2026-10-15"), place: .riyadh))
        return (try AppSession(container: container, groupDirectory: root), root, now, day)
    }

    func testLegacyHabitAndDiaryRequestsSeedSharedBudgetAfterUpgrade() throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let dayKey = day.day.description
        let habitID = "habits.\(dayKey).\(UUID().uuidString)"
        let notesID = "notes.\(dayKey).niyya"
        let nudgeID = "nudge.\(dayKey)"
        let activeIDs = [habitID, notesID, nudgeID]
        let retiredPrayerID = "salah.\(dayKey).fajr.ask"
        let cancelledHabitID = "habits.\(dayKey).\(UUID().uuidString)"
        for requestID in activeIDs + [retiredPrayerID, cancelledHabitID] {
            let row = NotificationLedger()
            row.dayKey = dayKey
            row.requestID = requestID
            row.room = "salah"
            row.requestClass = "prayer"
            row.scheduledFor = now.addingTimeInterval(-60)
            row.state = requestID == cancelledHabitID ? "cancelled" : (requestID == notesID ? "observed" : "submitted")
            context.insert(row)
        }
        try context.save()

        try app.publishNotificationBudget(at: now)
        XCTAssertEqual(Set(try app.notificationBudget.reservations().map(\.id)), Set(activeIDs))
        let rows = try context.fetch(FetchDescriptor<NotificationLedger>())
        XCTAssertEqual(PrayerNotificationCoordinator.activityBudgetCounts(rows: rows), [dayKey: activeIDs.count])
        XCTAssertTrue(rows.allSatisfy { $0.requestClass == "prayer" }, "Existing cache metadata is reinterpreted without rewriting the ledger")

        for (requestID, room, requestClass) in [(habitID, "habits", "room"), (notesID, "notes", "room"), (nudgeID, "core", "nudge")] {
            let classification = RoomNotificationContent.ledgerClassification(for: requestID, kind: RoomNotificationContent.ledgerKind(requestID))
            XCTAssertEqual(classification.room, room)
            XCTAssertEqual(classification.requestClass, requestClass)
        }
    }

    func testLegacyQadaReminderSettingHasNoSchemaEntryOrScheduledWork() async throws {
        let schema = try SettingsSchema.bundled()
        XCTAssertThrowsError(try schema.definition(for: "salah.qadaReminder"))
        let (fresh, _, now, day) = try fixture([:])
        let context = ModelContext(fresh.container), legacy = Setting()
        legacy.id = UUID(); legacy.key = "salah.qadaReminder"; legacy.valueJSON = Data("\"afterFajr\"".utf8)
        legacy.createdAt = now; legacy.updatedAt = now; legacy.writerID = "legacy-test"
        context.insert(legacy); try context.save()
        let candidates = try await RoomNotificationContent.candidates(session: fresh, prayerDays: [day], now: now)
        XCTAssertFalse(candidates.contains { $0.id.hasPrefix("qada.") })
    }

    func testHabitReminderUsesTheActiveTripCivilDay() async throws {
        let (app, _, _, _) = try fixture(["core.dayStart": .string("midnight")])
        let now = ISO8601DateFormatter().date(from: "2026-10-15T20:00:00Z")!
        let context = ModelContext(app.container), trip = Trip()
        trip.city = "طوكيو"; trip.lat = 35.6762; trip.lon = 139.6503; trip.tzID = "Asia/Tokyo"
        trip.mode = "manual"; trip.start = now.addingTimeInterval(-3600)
        context.insert(trip)
        let habit = Habit(); habit.name = "مشي"; habit.reminder = "push"; habit.startDate = now.addingTimeInterval(-30 * 86_400); context.insert(habit)
        let policy = HabitPolicy(); policy.habitID = habit.id; policy.effectiveFrom = "2026-10-01"; policy.frequency = "daily"
        policy.measure = "once"; policy.target = 1; policy.windowStartMin = 8 * 60; policy.windowEndMin = 10 * 60
        context.insert(policy); try context.save(); try app.reload()
        let place = try ActivePlace(latitude: trip.lat, longitude: trip.lon, timeZoneID: trip.tzID)
        let days = (0..<3).compactMap { PrayerTimesEngine.calculate(day: try! GregorianDay("2026-10-16").adding(days: $0), place: place) }

        let tripCandidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now)
        let candidate = try XCTUnwrap(tripCandidates.first { $0.id == "habits.2026-10-16.\(habit.id.uuidString)" })
        XCTAssertEqual(candidate.dayKey, "2026-10-16")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = place.timeZone
        XCTAssertEqual(calendar.component(.hour, from: candidate.dueAt), 8)
        XCTAssertEqual(calendar.component(.day, from: candidate.dueAt), 16)
    }

    func testHabitNotificationActionsDrainInboxAndReplayOnce() async throws {
        let (app, _, _, _) = try fixture(["core.dayStart": .string("midnight"), "notif.thisDeviceReminders": .bool(false)])
        app.authorizeProtectedData()
        let now = app.prayerNow()
        let day = GregorianDay.containing(now, in: ActivePlace.riyadh.timeZone).adding(days: -1)
        let context = ModelContext(app.container)

        func makeRequest(name: String, measure: String, goal: Int) -> (UUID, UNNotificationRequest) {
            let habit = Habit()
            habit.name = name
            habit.kind = "custom"
            habit.startDate = day.adding(days: -7).date(in: ActivePlace.riyadh.timeZone)
            context.insert(habit)
            let policy = HabitPolicy()
            policy.habitID = habit.id
            policy.effectiveFrom = day.adding(days: -7).description
            policy.frequency = "daily"
            policy.measure = measure
            policy.target = goal
            if measure == "count" { policy.unit = "cups" }
            context.insert(policy)

            let requestID = "habits.\(day).\(habit.id.uuidString)"
            let ledger = NotificationLedger()
            ledger.dayKey = day.description
            ledger.requestID = requestID
            ledger.room = "habits"
            ledger.requestClass = "room"
            ledger.state = "submitted"
            ledger.scheduledFor = now
            context.insert(ledger)
            let content = UNMutableNotificationContent()
            content.userInfo = ["dayKey": day.description, "habit": habit.id.uuidString, "amount": goal]
            return (habit.id, UNNotificationRequest(identifier: requestID, content: content, trigger: nil))
        }

        let (walkID, walkRequest) = makeRequest(name: "مشي", measure: "once", goal: 1)
        let (waterID, waterRequest) = makeRequest(name: "ماء", measure: "count", goal: 8)
        try context.save()
        let coordinator = PrayerNotificationCoordinator()

        let finished = expectation(description: "Habit notification actions return after committing their inbox commands")
        let handler = Task { @MainActor in
            let amount = PrayerNotificationCoordinator.ActionResponse(request: waterRequest,
                actionIdentifier: PrayerNotificationCoordinator.habitAmountPrefix + "other", userText: "٢٫٥")
            await coordinator.handle(amount) // The response arrives before the app's store session attaches.
            await app.attachPrayerNotifications(coordinator)
            await coordinator.handle(amount)
            await coordinator.handle(.init(request: walkRequest, actionIdentifier: PrayerNotificationCoordinator.habitDoneActionID, userText: nil))
            finished.fulfill()
        }
        guard await XCTWaiter.fulfillment(of: [finished], timeout: 20) == .completed else {
            handler.cancel()
            XCTFail("The notification handler never returned from its inbox drain")
            return
        }

        let result = ModelContext(app.container)
        let events = try result.fetch(FetchDescriptor<HabitEvent>()).filter { $0.delta != 0 && $0.deletedAt == nil }
        XCTAssertEqual(events.filter { $0.habitID == walkID }.map(\.delta), [1])
        XCTAssertEqual(events.filter { $0.habitID == waterID }.map(\.delta), [3])
        XCTAssertEqual(Set(events.map(\.dayKey)), [day.description])
        let ledger = try result.fetch(FetchDescriptor<NotificationLedger>())
        for (request, action) in [(walkRequest, "done"), (waterRequest, "other")] {
            XCTAssertEqual(ledger.first { $0.requestID == request.identifier }?.state, "observed")
            let commandID = StableIdentity.uuid(for: "notification.\(request.identifier).habit.\(action)")
            XCTAssertTrue(try app.pendingInbox.wasCommitted(commandID: commandID))
        }
        XCTAssertNil(app.errorMessage)
    }

    /// Audit High 7: a daily habit whose window already passed today is asked for tomorrow's window, and the tap is keyed to tomorrow, never today.
    func testDailyHabitWhoseWindowPassedIsKeyedToTomorrow() async throws {
        let (app, _, _, _) = try fixture(["core.dayStart": .string("midnight")])
        let now = ISO8601DateFormatter().date(from: "2026-10-15T20:00:00Z")! // 23:00 in Riyadh, after the 08:00 window
        let context = ModelContext(app.container)
        let habit = addPushHabit(context, name: "مشي", clockStart: 8 * 60)
        try context.save(); try app.reload()
        let place = ActivePlace.riyadh
        let days = (0..<3).compactMap { PrayerTimesEngine.calculate(day: try! GregorianDay("2026-10-15").adding(days: $0), place: place) }
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now)
        let mine = candidates.filter { $0.id.hasSuffix(habit.id.uuidString) && $0.id.hasPrefix("habits.") && !$0.id.contains("risk") }
        XCTAssertTrue(mine.contains { $0.dayKey == "2026-10-16" && $0.id == "habits.2026-10-16.\(habit.id.uuidString)" }, mine.map(\.id).joined(separator: ","))
        XCTAssertFalse(mine.contains { $0.dayKey == "2026-10-15" }, "a window that has passed is never asked again for today")
    }

    func testCompletedHabitKeepsTomorrowsReminder() async throws {
        let (app, _, now, prayerDay) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let habit = addPushHabit(context, name: "مشي", clockStart: 8 * 60)
        addEvent(context, habit, day: prayerDay.day.description, at: now)
        try context.save()
        let days = (0...2).compactMap { PrayerTimesEngine.calculate(day: prayerDay.day.adding(days: $0), place: prayerDay.place) }
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now)
        XCTAssertEqual(candidates.filter { $0.id.hasSuffix(habit.id.uuidString) }.map(\.id),
                       ["habits.2026-10-16.\(habit.id.uuidString)"])
    }

    func testPreFajrHabitReminderUsesTheMadarDayOfItsWindowStart() async throws {
        let (app, _, now, prayerDay) = try fixture(["core.dayStart": .string("fajr")])
        let context = ModelContext(app.container)
        let beforeFajr = addPushHabit(context, name: "قراءة هادئة", clockStart: 3 * 60)
        let afterFajr = addPushHabit(context, name: "مشي صباحي", clockStart: 8 * 60)
        let atFajr = addPushHabit(context, name: "أذكار الصباح", anchor: (0, 120))
        try context.save()
        let days = (-1...2).compactMap { PrayerTimesEngine.calculate(day: prayerDay.day.adding(days: $0), place: prayerDay.place) }
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now)
        let earlier = try XCTUnwrap(candidates.first { $0.id.hasSuffix(beforeFajr.id.uuidString) })
        let later = try XCTUnwrap(candidates.first { $0.id.hasSuffix(afterFajr.id.uuidString) })
        let guarded = try XCTUnwrap(candidates.first { $0.id.hasSuffix(atFajr.id.uuidString) })
        XCTAssertEqual(earlier.id, "habits.2026-10-14.\(beforeFajr.id.uuidString)")
        XCTAssertEqual(later.id, "habits.2026-10-15.\(afterFajr.id.uuidString)")
        XCTAssertEqual(guarded.id, "habits.2026-10-15.\(atFajr.id.uuidString)")
        XCTAssertEqual(guarded.dueAt, prayerDay.fajr.addingTimeInterval(30 * 60))
    }

    func testNextDaysWeeklyHabitReminderKeepsItsCompletionAction() async throws {
        let (app, _, now, prayerDay) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let fridayHabit = addPushHabit(context, name: "عادة الجمعة", frequency: "weekly", weekdays: ["fri"], clockStart: 8 * 60)
        try context.save()
        let days = (0...2).compactMap { PrayerTimesEngine.calculate(day: prayerDay.day.adding(days: $0), place: prayerDay.place) }
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now)
        let candidate = try XCTUnwrap(candidates.first { $0.id.hasSuffix(fridayHabit.id.uuidString) })
        XCTAssertEqual(candidate.id, "habits.2026-10-16.\(fridayHabit.id.uuidString)")
        XCTAssertEqual(candidate.dayKey, "2026-10-16")
    }

    /// Rows for a custom push habit: daily or weekly, with an optional clock window or Fajr-anchored window.
    private func addPushHabit(_ context: ModelContext, name: String, frequency: String = "daily", weekdays: [String]? = nil, clockStart: Int? = nil, anchor: (start: Int, end: Int)? = nil) -> Habit {
        let habit = Habit(); habit.name = name; habit.reminder = "push"; habit.startDate = ISO8601DateFormatter().date(from: "2026-09-01T00:00:00Z")!; context.insert(habit)
        let policy = HabitPolicy(); policy.habitID = habit.id; policy.effectiveFrom = "2026-10-01"; policy.frequency = frequency; policy.weekdays = weekdays
        policy.measure = "once"; policy.target = 1
        if let clockStart { policy.windowStartMin = clockStart; policy.windowEndMin = clockStart + 120 }
        if let anchor { policy.windowAnchor = "fajr"; policy.windowStartMin = anchor.start; policy.windowEndMin = anchor.end }
        context.insert(policy)
        return habit
    }
    private func addEvent(_ context: ModelContext, _ habit: Habit, day: String, at instant: Date) {
        let event = HabitEvent(); event.habitID = habit.id; event.dayKey = day; event.periodKey = day; event.eventAt = instant; event.delta = 1; event.tzID = "Asia/Riyadh"; event.dayPolicy = "midnight@1"
        context.insert(event)
    }

    /// Idea 4 (owner, 17 Nov 2026): reminders 15 minutes apart or less are one notification; a later one stays alone.
    func testPushHabitRemindersWithinFifteenMinutesAreOneNotification() async throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let a = addPushHabit(context, name: "الماء", clockStart: 8 * 60), b = addPushHabit(context, name: "المشي", clockStart: 8 * 60 + 10), c = addPushHabit(context, name: "القراءة", clockStart: 11 * 60)
        try context.save(); try app.reload()
        let days = (0..<3).compactMap { PrayerTimesEngine.calculate(day: try! GregorianDay("2026-10-15").adding(days: $0), place: .riyadh) }
        XCTAssertEqual(days.first?.day, day.day)
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now).filter { $0.id.hasPrefix("habits.") }
        XCTAssertEqual(candidates.count, 2, "الماء والمشي معًا، والقراءة وحدها")
        let group = try XCTUnwrap(candidates.first { RoomReminders.groupedHabitIDs($0.id) != nil })
        XCTAssertEqual(Set(try XCTUnwrap(RoomReminders.groupedHabitIDs(group.id))), [a.id, b.id])
        XCTAssertTrue(candidates.contains { $0.id == "habits.2026-10-15.\(c.id.uuidString)" })
        var riyadh = Calendar(identifier: .gregorian); riyadh.timeZone = ActivePlace.riyadh.timeZone
        XCTAssertEqual(riyadh.component(.hour, from: group.dueAt), 8); XCTAssertEqual(riyadh.component(.minute, from: group.dueAt), 10)
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: now, timeZone: day.place.timeZone, policy: .init(staleNudgeEnabled: false))
        let content = RoomNotificationContent.content(for: group, plan: plan, session: app, habitNames: [a.id.uuidString: "الماء", b.id.uuidString: "المشي"])
        XCTAssertEqual(content.title, "عاداتك تنتظرك")
        XCTAssertTrue(content.body.contains("الماء") && content.body.contains("المشي") && !content.body.contains("القراءة"))
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(group.id, session: app, now: now))
    }

    /// Idea 9: a push habit with no window is asked at the median time of its logged times; fewer than three logs give nothing.
    func testPushHabitWithoutAWindowLearnsTheMedianLoggingTime() async throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let learned = addPushHabit(context, name: "الأذكار"), young = addPushHabit(context, name: "جديدة")
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date { ISO8601DateFormatter().date(from: String(format: "2026-10-%02dT%02d:%02d:00+03:00", d, h, m))! }
        // 19:50, 20:00, 20:10 on three days: median 20:00. The second habit has only two logs.
        addEvent(context, learned, day: "2026-10-12", at: at(12, 20, 10)); addEvent(context, learned, day: "2026-10-13", at: at(13, 19, 50)); addEvent(context, learned, day: "2026-10-14", at: at(14, 20, 0))
        addEvent(context, young, day: "2026-10-13", at: at(13, 8, 0)); addEvent(context, young, day: "2026-10-14", at: at(14, 9, 0))
        try context.save(); try app.reload()
        let days = (0..<3).compactMap { PrayerTimesEngine.calculate(day: try! GregorianDay("2026-10-15").adding(days: $0), place: .riyadh) }
        XCTAssertEqual(days.first?.day, day.day)
        let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: now).filter { $0.id.hasPrefix("habits.") }
        XCTAssertEqual(candidates.map(\.id), ["habits.2026-10-15.\(learned.id.uuidString)"])
        XCTAssertEqual(candidates.first?.dueAt, at(15, 20, 0))
    }

    /// Idea 17: the Monday/Thursday fast is asked the evening before, 8 hours ahead of Fajr, and not on other days.
    func testMondayThursdayFastIsAskedTheEveningBefore() async throws {
        let (app, _, _, _) = try fixture(["core.dayStart": .string("midnight")])
        let context = ModelContext(app.container)
        let fast = addPushHabit(context, name: "صيام الإثنين والخميس", frequency: "weekly", weekdays: ["mon", "thu"], anchor: (-480, 720))
        try context.save(); try app.reload()
        let place = ActivePlace.riyadh
        let days = (0..<4).compactMap { PrayerTimesEngine.calculate(day: try! GregorianDay("2026-10-04").adding(days: $0), place: place) }
        let sundayNoon = ISO8601DateFormatter().date(from: "2026-10-04T12:00:00+03:00")!
        let sunday = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: sundayNoon).filter { $0.id.hasPrefix("habits.") }
        let mondayFajr = try XCTUnwrap(days.first { $0.day == (try! GregorianDay("2026-10-05")) }).fajr
        // The night-before ask only asks: its id marks it, and it carries no «تمّت» button that would log Sunday.
        XCTAssertEqual(sunday.map(\.id), ["habits.2026-10-04.eve.\(fast.id.uuidString)"])
        let eve = RoomNotificationContent.content(for: try XCTUnwrap(sunday.first), plan: NotificationArbiter.plan(candidates: [], prayerDays: days, now: sundayNoon, timeZone: ActivePlace.riyadh.timeZone, policy: .init(staleNudgeEnabled: false)), session: app, habitNames: [fast.id.uuidString: "صيام"])
        XCTAssertEqual(eve.categoryIdentifier, "")
        XCTAssertEqual(eve.body, "موعدها بكرة. نويت؟")
        XCTAssertEqual(sunday.first?.dueAt, mondayFajr.addingTimeInterval(-480 * 60))
        // Tuesday noon: Wednesday is not a fast day, so nothing is asked.
        let tuesdayNoon = ISO8601DateFormatter().date(from: "2026-10-06T12:00:00+03:00")!
        let tuesday = try await RoomNotificationContent.candidates(session: app, prayerDays: days, now: tuesdayNoon).filter { $0.id.hasPrefix("habits.") }
        XCTAssertTrue(tuesday.isEmpty)
    }

    func testQuranReminderCopyNamesTheWirdAndTheLateReview() throws {
        let (app, _, now, day) = try fixture([:])
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: now,
                                            timeZone: day.place.timeZone, policy: .init(staleNudgeEnabled: false))
        for (suffix, title, body) in [("wird", QuranReminderCopy.title, NudgeWording.body(.quranWird, dayKey: "2026-10-15")),
                                      ("late", QuranReminderCopy.lateTitle, NudgeWording.body(.quranReview, dayKey: "2026-10-15"))] {
            let candidate = NotificationCandidate(id: "quran.2026-10-15.\(suffix)", room: .quran,
                                                  dueAt: day.fajr.addingTimeInterval(1800), dayKey: "2026-10-15")
            let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
            XCTAssertEqual(content.title, title)
            XCTAssertEqual(content.body, body)
        }
    }

    func testBillReminderSaysWhenInWordsWithoutNameOrAmount() throws {
        let (app, _, _, day) = try fixture([:])
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: day.fajr, timeZone: ActivePlace.riyadh.timeZone, policy: .init(staleNudgeEnabled: false))
        let bill = UUID().uuidString
        for (lead, expected) in [("0", "عندك فاتورة أو اشتراك يستحق اليوم"), ("1", "عندك فاتورة أو اشتراك يستحق غدًا"), ("3", "عندك فاتورة أو اشتراك يستحق بعد ثلاثة أيام")] {
            let candidate = NotificationCandidate(id: "mal.billDue.\(bill).2026-10-18.\(lead)", room: .mal, dueAt: day.dhuhr.addingTimeInterval(3600), dayKey: "2026-10-15")
            XCTAssertEqual(RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:]).body, expected)
        }
    }

    func testHabitDigestCopyAndTapsOpenTheRoom() throws {
        let (app, _, _, day) = try fixture([:])
        let habit = UUID()
        let reminder = NotificationCandidate(id: "habits.2026-10-15.\(habit.uuidString)", room: .habits, dueAt: day.asr.addingTimeInterval(1800), dayKey: "2026-10-15")
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: day.fajr, timeZone: ActivePlace.riyadh.timeZone, policy: .init(staleNudgeEnabled: false))
        let h = RoomNotificationContent.content(for: reminder, plan: plan, session: app, habitNames: [habit.uuidString: "المشي"])
        XCTAssertEqual(h.title, "المشي")
        let digest = RoomNotificationContent.content(for: NotificationCandidate(id: "digest.2026-10-15", room: .habits, dueAt: day.asr, dayKey: "2026-10-15"), plan: plan, session: app, habitNames: [:])
        XCTAssertEqual(digest.title, "ملخّص تذكيراتك")
        RoomNotificationContent.open(reminder.id, userInfo: h.userInfo, session: app)
        // Owner, 17 Nov 2026: habits is its own tab now.
        XCTAssertEqual(app.selectedTab, "habits"); XCTAssertEqual(app.habitRouteID, habit)
        RoomNotificationContent.open("qada.2026-10-15", userInfo: [:], session: app)
        XCTAssertEqual(app.selectedTab, "foundation", "Prayer logging is gone; an old debt reminder lands on the lobby.")
    }

    func testHabitAndZakatCopySayWhenAndNeverPromiseAMissingStreak() throws {
        let (app, _, _, day) = try fixture([:])
        let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: day.fajr, timeZone: ActivePlace.riyadh.timeZone, policy: .init(staleNudgeEnabled: false))
        let habit = NotificationCandidate(id: "habits.2026-10-15.\(UUID().uuidString)", room: .habits, dueAt: day.asr.addingTimeInterval(1800), dayKey: "2026-10-15")
        // No streak exists: the line is a first-step one for that day and never one that promises to keep a streak.
        XCTAssertEqual(RoomNotificationContent.content(for: habit, plan: plan, session: app, habitNames: [:]).body, NudgeWording.body(.habitFirstStep, dayKey: "2026-10-15"))
        XCTAssertFalse(NudgeWording.variants(.habitKeepStreak).contains(RoomNotificationContent.content(for: habit, plan: plan, session: app, habitNames: [:]).body))
        for (lead, words) in [("1day", "غدًا"), ("1week", "بعد أسبوع"), ("1month", "بعد نحو شهر")] {
            let zakat = NotificationCandidate(id: "mal.zakat.\(lead).2026-11-20", room: .mal, kind: .annualReminder, dueAt: day.asr.addingTimeInterval(1800), dayKey: "2026-10-15")
            let body = RoomNotificationContent.content(for: zakat, plan: plan, session: app, habitNames: [:]).body
            XCTAssertEqual(body, "يحين موعد الحساب السنوي الذي اخترته " + words)
            XCTAssertNil(body.rangeOfCharacter(from: .decimalDigits))
        }
    }

    func testDigestCountUsesTheCatalogPlural() {
        let digits = MadarNumberFormatter(style: .hindi)
        XCTAssertEqual([1, 2, 3, 11, 100].map { RoomNotificationContent.reminderCount($0, digits) },
                       ["تذكير واحد", "تذكيران", "٣ تذكيرات", "١١ تذكيرًا", "١٠٠ تذكير"])
    }

    /// M3-V12: the three diary kinds schedule from day keys and triggers; no title, body or userInfo ever carries diary text,
    /// (§8 item 10, RU2, owner 15 Oct).
    func testDiaryRemindersScheduleWithoutEverCarryingDiaryText() async throws {
        do {
            let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight")])
            let context = ModelContext(app.container), secret = "زعفرانيّة"
            let entry = Entry(); entry.dayKey = "2025-10-15"; entry.text = "كتبت " + secret; entry.eventAt = now.addingTimeInterval(-365 * 86400); context.insert(entry)
            let letter = Letter(); letter.text = secret; letter.triggerKind = "date"; letter.triggerValue = "2026-10-15"; context.insert(letter)
            try context.save(); try app.reload(); app.authorizeProtectedData() // the app opens the store before any read
            let candidates = try await RoomNotificationContent.candidates(session: app, prayerDays: [day], now: now).filter { $0.id.hasPrefix("notes.") }
            XCTAssertEqual(Set(candidates.map(\.id)), ["notes.2026-10-15.letter", "notes.2026-10-15.onThisDay", "notes.2026-10-15.line"])
            XCTAssertEqual(candidates.first { $0.id.hasSuffix(".onThisDay") }?.dueAt, day.isha.addingTimeInterval(1800 + 360))
            let plan = NotificationArbiter.plan(candidates: [], prayerDays: [day], now: now, timeZone: ActivePlace.riyadh.timeZone, policy: .init(staleNudgeEnabled: false))
            for candidate in candidates {
                let content = RoomNotificationContent.content(for: candidate, plan: plan, session: app, habitNames: [:])
                let shown = content.title + content.body + content.userInfo.values.map { "\($0)" }.joined()
                XCTAssertFalse(shown.contains(secret), candidate.id)
            }
            do {
                XCTAssertEqual(candidates.map { RoomNotificationContent.content(for: $0, plan: plan, session: app, habitNames: [:]).body }.sorted(),
                               ["عندك ذكرى من هذا اليوم", "وصلتك رسالة من ماضيك", NudgeWording.body(.diaryLine, dayKey: "2026-10-15")].sorted())
            }
        }
    }

    func testTheEveningLineReminderWaitsForNothingWrittenAndStopsWhenALineArrives() async throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight")])
        let before = try await RoomNotificationContent.candidates(session: app, prayerDays: [day], now: now)
        let line = try XCTUnwrap(before.first { $0.id == "notes.2026-10-15.line" }, "nothing is written for today")
        XCTAssertEqual(line.dueAt, day.isha.addingTimeInterval(1800 + 180), "three minutes after Isha's sanctity window ends, behind the Quran reminder")
        XCTAssertTrue(try RoomNotificationContent.stillRelevant(line.id, session: app, now: now))
        let context = ModelContext(app.container)
        let entry = Entry(); entry.dayKey = "2026-10-15"; entry.text = "سطر"; entry.eventAt = now; context.insert(entry)
        try context.save(); try app.reload()
        let after = try await RoomNotificationContent.candidates(session: app, prayerDays: [day], now: now)
        XCTAssertFalse(after.contains { $0.id == "notes.2026-10-15.line" }, "a line was written")
        XCTAssertFalse(try RoomNotificationContent.stillRelevant(line.id, session: app, now: now), "a pending reminder is dropped once the day has a line")
    }

    func testDiaryCapZeroAndOffSettingsScheduleNoDiaryReminder() async throws {
        let (app, _, now, day) = try fixture(["core.dayStart": .string("midnight"), "notes.dailyCap": .number(0)])
        let capped = try await RoomNotificationContent.candidates(session: app, prayerDays: [day], now: now)
        XCTAssertFalse(capped.contains { $0.id.hasPrefix("notes.") })
        let (quiet, _, _, _) = try fixture(["core.dayStart": .string("midnight"), "notes.eveningLine": .bool(false), "notes.onThisDay": .string("off")])
        let quietCandidates = try await RoomNotificationContent.candidates(session: quiet, prayerDays: [day], now: now)
        XCTAssertFalse(quietCandidates.contains { $0.id.hasPrefix("notes.") }, "no letter, no line, no memory")
    }
}
