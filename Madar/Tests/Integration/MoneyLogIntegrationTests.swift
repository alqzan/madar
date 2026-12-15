import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarMoney
import MadarCommands
@testable import Madar

@MainActor final class MoneyLogIntegrationTests: XCTestCase {
    func testPendingMoneyLogRouteSurvivesAReplacementReadUntilApplied() {
        var tracker = MoneyLogRouteRequestTracker()
        let first = UUID()
        tracker.stage(first)
        XCTAssertTrue(tracker.hasPendingRequest)

        // A prayerRevision refresh starts another read while the same route is still pending.
        tracker.stage(first)
        XCTAssertEqual(tracker.pendingRequestID, first)
        XCTAssertTrue(tracker.hasPendingRequest)

        tracker.markApplied(first)
        XCTAssertFalse(tracker.hasPendingRequest)
        XCTAssertEqual(tracker.appliedRequestID, first)

        let next = UUID()
        tracker.stage(next)
        XCTAssertTrue(tracker.hasPendingRequest)
        XCTAssertEqual(tracker.pendingRequestID, next)
    }

    func testPastedBankParserKeepsAllBlocksAndReportsOversizedOnes() {
        let valid = "شراء مدى\n*3333\n18.00 SAR\nلدى: Coffee\n2026-10-16 12:00"
        let tooLong = String(repeating: "x", count: 2001)
        let paste = (Array(repeating: valid, count: 501) + [tooLong]).joined(separator: "\n\n")

        let parsed = AppMoneyService.pastedMessages(paste)

        XCTAssertEqual(parsed.messages.count, 501)
        XCTAssertTrue(parsed.messages.allSatisfy { $0 == valid })
        XCTAssertEqual(parsed.oversizedCount, 1)
    }

    func testPinnedMerchantCategoryIsSuggestedBeforeManualLearningThreshold() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyPinnedSuggestion-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), context = ModelContext(container)
        _ = try SettingsStore(context: context).stage(["core.currency": .string("SAR")])
        let category = MadarData.Category(); category.name = "مقاهٍ"; context.insert(category)
        let rule = MerchantRule(); rule.pattern = BankDedupe.normalize("Coffee Shop")
        rule.categoryID = category.id; rule.ignore = true; context.insert(rule)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let reading = try AppMoneyService(app: app).loadExpense(at: Date())
        XCTAssertNil(reading.merchantLearning(for: "Coffee Shop 42").suggestedCategoryID,
                     "No manual category choices have reached the learning threshold.")
        XCTAssertEqual(reading.suggestedCategory(for: "Coffee Shop 42"), category.id,
                       "An explicit category pin should be available in a later manual expense, including when budget exclusion remains enabled.")
    }

    func testBankCategorySuggestionRequiresAConcreteMerchantName() {
        XCTAssertNil(MoneyMerchantRuleName.resolved(nil))
        XCTAssertNil(MoneyMerchantRuleName.resolved("…"), "A display title must not become a merchant rule key.")
        XCTAssertEqual(MoneyMerchantRuleName.resolved("  Coffee Shop  "), "Coffee Shop")
    }

    func testLogUsesOriginalRefundDayActualDripsAndNeutralPayments() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyLog-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), c = ModelContext(container)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00+03:00")! }
        let now = at("2026-10-16")
        _ = try SettingsStore(context: c).stage(["core.dayStart": .string("midnight"), "core.firstCalendar": .string("gregorian")])
        let account = Account(); account.balanceMinor = 100_000; account.balanceAt = now; c.insert(account)
        let debit = Card(); debit.kind = "debit"; debit.accountID = account.id; c.insert(debit)
        let credit = Card(); credit.accountID = account.id; c.insert(credit)
        let envelope = Envelope(); envelope.name = "هدف"; c.insert(envelope)
        let cycle = Cycle(); cycle.start = at("2026-10-01").addingTimeInterval(-43200); cycle.expectedEnd = at("2026-10-31"); c.insert(cycle)
        let policy = CyclePolicy(); policy.cycleID = cycle.id; policy.effectiveFromDayKey = "2026-10-01"; policy.allowanceMinor = 40_000; policy.dailyRateMinor = 40_000; c.insert(policy)
        let zero = CyclePolicy(); zero.cycleID = cycle.id; zero.effectiveFromDayKey = "2026-10-16"; zero.allowanceMinor = 0; zero.dailyRateMinor = 0; c.insert(zero)
        func tx(_ kind: String, _ amount: Int, _ day: String, card: UUID? = nil) -> MoneyTransaction {
            let row = MoneyTransaction(); row.kind = kind; row.amountMinor = amount; row.homeAmountMinor = amount; row.dayKey = day; row.eventAt = at(day); row.cardID = card; row.cycleID = cycle.id
            if kind == "refund" { row.toAccountID = account.id } else { row.fromAccountID = account.id }; c.insert(row); return row
        }
        let original = tx("expense", 100, "2026-10-15", card: debit.id)
        let refund = tx("refund", 40, "2026-10-16", card: debit.id); refund.relatedTransactionID = original.id
        let ignored = tx("expense", 500, "2026-10-15", card: debit.id); ignored.ignoredFromBudget = true
        _ = tx("cardPayment", 1_000, "2026-10-16", card: credit.id)
        let pending = tx("expense", 200, "2026-10-16", card: debit.id); pending.reviewState = "needsLook"
        for (row, target, amount, kind) in [(original, "daily", -60, "spend"), (original, "envelope", -40, "spend"), (refund, "daily", 24, "refund"), (refund, "envelope", 16, "refund")] {
            let a = Allocation(); a.transactionID = row.id; a.cycleID = cycle.id; a.target = target; if target == "envelope" { a.targetID = envelope.id }; a.amountMinor = amount; a.kind = kind; a.idempotencyKey = UUID().uuidString; c.insert(a)
        }
        let plan = UUID()
        for (target, amount, suffix) in [("daily", -1_300, "from"), ("envelope", 1_300, "to")] {
            let a = Allocation(); a.target = target; if target == "envelope" { a.targetID = envelope.id }; a.amountMinor = amount; a.kind = "fund"; a.cycleID = cycle.id; a.idempotencyKey = "daily:\(cycle.id):\(plan):2026-10-15:\(suffix)"; c.insert(a)
        }
        try c.save()
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)
        let reading = try service.loadLog(at: now)
        let background = try await service.loadLogOffMain(at: now)
        XCTAssertEqual(background.today, reading.today)
        XCTAssertEqual(background.monthStart, reading.monthStart)
        XCTAssertEqual(background.monthStarts, reading.monthStarts)
        XCTAssertEqual(background.neutralTransfersMinor, reading.neutralTransfersMinor)
        XCTAssertEqual(background.filters.map { $0.id + "|" + $0.title }, reading.filters.map { $0.id + "|" + $0.title })
        func daySignature(_ day: MoneyLogDay) -> String {
            [day.day.description, String(describing: day.dailyMinor), String(day.spentMinor), String(day.otherMinor),
             String(describing: day.cashOutMinor), String(day.pending), String(describing: day.within)].joined(separator: "|")
        }
        XCTAssertEqual(background.days.map(daySignature), reading.days.map(daySignature))
        XCTAssertEqual(background.arcadeDays.map(daySignature), reading.arcadeDays.map(daySignature))
        func movementSignature(_ row: MoneyLogMovement) -> String {
            [row.id.uuidString, row.day.description, String(row.at.timeIntervalSince1970), row.title, row.category, row.payment, row.kind,
             row.cardID?.uuidString ?? "", String(row.cash), String(row.bnpl), String(row.amountMinor), String(row.confirmed), row.budgetLabel,
             row.detail.id, row.detail.title, String(row.detail.amountMinor), row.detail.explanation, row.detail.message ?? "", row.detail.date?.description ?? "",
             row.searchIndex, row.searchIndexWithAmount].joined(separator: "|")
        }
        XCTAssertEqual(background.movements.map(movementSignature), reading.movements.map(movementSignature))
        let yesterday = try XCTUnwrap(reading.days.first { $0.day.description == "2026-10-15" }), today = try XCTUnwrap(reading.days.first { $0.day.description == "2026-10-16" })
        XCTAssertEqual(yesterday.spentMinor, 36, "60 − 24: refund returns to original day")
        XCTAssertEqual(yesterday.otherMinor, 524, "40 − 16 + 500 ignored")
        XCTAssertEqual(yesterday.cashOutMinor, 600, "100 + 500 actual account outflows")
        XCTAssertEqual(yesterday.dailyMinor, 38_700, "40000 − actual saved drip 1300, even without a live plan")
        XCTAssertEqual(yesterday.within, .met)
        XCTAssertEqual(today.spentMinor, 0, "Payment and pending draft do not spend the daily")
        XCTAssertEqual(today.cashOutMinor, 1_000)
        XCTAssertEqual(reading.neutralTransfersMinor, 1_000, "The card payment is shown once as budget-neutral")
        XCTAssertEqual(today.dailyMinor, 0, "L05: zero is known, not missing")
        XCTAssertEqual(today.within, .pending)
        XCTAssertNil(reading.days.first { $0.day.description == "2026-10-17" }?.dailyMinor)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<MoneyTransaction>()).count, 5)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Allocation>()).count, 6)
        XCTAssertEqual(original.dayKey, "2026-10-15")
    }

    func testMoneyBudgetLookupPerformanceAtTwentyThousandMovements() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyBudget20K-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), context = ModelContext(container)
        let now = Date(), zone = TimeZone(identifier: "Asia/Riyadh")!
        let today = GregorianDay.containing(now, in: zone)
        _ = try SettingsStore(context: context).stage(["core.currency": .string("SAR"), "core.dayStart": .string("midnight")])
        let account = Account(); account.name = "حساب اصطناعي"; account.currency = "SAR"; account.ownership = "mine"
        account.tracked = true; account.balanceMinor = 1_000_000; account.balanceAt = now.addingTimeInterval(-40 * 86_400)
        context.insert(account)
        let cycle = Cycle(); cycle.start = now.addingTimeInterval(-30 * 86_400); cycle.expectedEnd = now.addingTimeInterval(30 * 86_400)
        cycle.incomeMinor = 100_000; context.insert(cycle)
        let policy = CyclePolicy(); policy.cycleID = cycle.id; policy.effectiveFromDayKey = today.adding(days: -30).description
        policy.allowanceMinor = 30_000; policy.dailyRateMinor = 1_000; context.insert(policy)

        var movements: [MoneyTransaction] = []; movements.reserveCapacity(20_000)
        var allocations: [Allocation] = []; allocations.reserveCapacity(20_000)
        for index in 0..<20_000 {
            let current = index < 200
            let row = MoneyTransaction(); row.kind = "expense"; row.reviewState = "ok"; row.currency = "SAR"; row.homeCurrency = "SAR"
            row.amountMinor = 100; row.homeAmountMinor = 100; row.fromAccountID = account.id
            row.eventAt = current ? now.addingTimeInterval(Double(-index)) : now.addingTimeInterval(Double(-40 * 86_400 - index))
            row.dayKey = (current ? today : today.adding(days: -40)).description
            row.cycleID = current ? cycle.id : nil
            context.insert(row); movements.append(row)
            let allocation = Allocation(); allocation.transactionID = row.id; allocation.kind = "spend"; allocation.target = "daily"
            allocation.amountMinor = -100; allocation.idempotencyKey = "budget20k:\(index)"
            if current { allocation.cycleID = cycle.id }
            context.insert(allocation); allocations.append(allocation)
        }
        for index in 0..<20_000 {
            let message = BankMessage()
            message.sender = "بنك اصطناعي"
            message.text = "رسالة مشتريات اصطناعية \(index)"
            message.receivedAt = now.addingTimeInterval(-Double(index) * 3_600)
            message.status = "needsLook"
            context.insert(message)
        }
        let deletedMessage = BankMessage(); deletedMessage.status = "needsLook"; deletedMessage.deletedAt = now; context.insert(deletedMessage)
        let mergedMessage = BankMessage(); mergedMessage.status = "needsLook"; mergedMessage.mergedInto = UUID(); context.insert(mergedMessage)
        let londonTrip = Trip(); londonTrip.city = "لندن"; londonTrip.lat = 51.5074; londonTrip.lon = -0.1278
        londonTrip.tzID = "Europe/London"; londonTrip.mode = "manual"
        londonTrip.start = now.addingTimeInterval(-60 * 3_600); londonTrip.end = now.addingTimeInterval(-48 * 3_600); context.insert(londonTrip)
        let tokyoTrip = Trip(); tokyoTrip.city = "طوكيو"; tokyoTrip.lat = 35.6762; tokyoTrip.lon = 139.6503
        tokyoTrip.tzID = "Asia/Tokyo"; tokyoTrip.mode = "manual"
        tokyoTrip.start = now.addingTimeInterval(-48 * 3_600); tokyoTrip.end = now.addingTimeInterval(-36 * 3_600); context.insert(tokyoTrip)
        try context.save()

        let relevant = movements.filter { $0.cycleID == cycle.id }
        let indexedStart = ProcessInfo.processInfo.systemUptime
        var refundsByPurchase: [UUID: Int] = [:]
        for row in movements where row.kind == "refund" {
            if let purchase = row.relatedTransactionID { refundsByPurchase[purchase, default: 0] += row.homeAmountMinor }
        }
        var spendByMovement: [UUID: [Allocation]] = [:]
        for allocation in allocations where allocation.kind == "spend" {
            if let id = allocation.transactionID { spendByMovement[id, default: []].append(allocation) }
        }
        let indexedChecksum = relevant.reduce(0) { $0 + (refundsByPurchase[$1.id] ?? 0) + (spendByMovement[$1.id]?.count ?? 0) }
        let indexedMilliseconds = (ProcessInfo.processInfo.systemUptime - indexedStart) * 1_000

        let repeatedStart = ProcessInfo.processInfo.systemUptime
        let repeatedChecksum = relevant.reduce(0) { total, row in
            let refunds = movements.filter { $0.kind == "refund" && $0.relatedTransactionID == row.id }.reduce(0) { $0 + $1.homeAmountMinor }
            let parts = allocations.filter { $0.kind == "spend" && $0.transactionID == row.id }.count
            return total + refunds + parts
        }
        let repeatedMilliseconds = (ProcessInfo.processInfo.systemUptime - repeatedStart) * 1_000

        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let readingStart = ProcessInfo.processInfo.systemUptime
        let reading = try AppMoneyService(app: app).loadBudgetExclusions()
        let screenMilliseconds = (ProcessInfo.processInfo.systemUptime - readingStart) * 1_000
        let service = AppMoneyService(app: app)

        let messageRows = try context.fetch(FetchDescriptor<BankMessage>())
        let transactionRows = try context.fetch(FetchDescriptor<MoneyTransaction>())
        let recordLivenessStarted = ProcessInfo.processInfo.systemUptime
        let recordLivenessCount = messageRows.filter { (try? $0.record().isLive) == true }.count
            + transactionRows.filter { (try? $0.record().isLive) == true }.count
        let recordLivenessMilliseconds = (ProcessInfo.processInfo.systemUptime - recordLivenessStarted) * 1_000
        let propertyLivenessStarted = ProcessInfo.processInfo.systemUptime
        let propertyLivenessCount = messageRows.filter(\.isLiveRow).count + transactionRows.filter(\.isLiveRow).count
        let propertyLivenessMilliseconds = (ProcessInfo.processInfo.systemUptime - propertyLivenessStarted) * 1_000
        XCTAssertEqual(propertyLivenessCount, recordLivenessCount, "Stored tombstone/merge checks must match DataRecord.isLive")
        let draftedMessageIDs = Set(transactionRows.compactMap(\.messageID))

        var directPending: [String: Int] = [:]
        let directDayStarted = ProcessInfo.processInfo.systemUptime
        for message in messageRows where ["needsLook", "possibleDuplicate", "separate"].contains(message.status)
            && !draftedMessageIDs.contains(message.id) && message.isLiveRow {
            let day = try DiaryLineRenderer.today(context: context, now: message.receivedAt)
            directPending[day.description, default: 0] += 1
        }
        let directDayMilliseconds = (ProcessInfo.processInfo.systemUptime - directDayStarted) * 1_000

        var expectedDayResolver = try DiaryDayResolver(context: context)
        var expectedPending: [String: Int] = [:]
        let batchedDayStarted = ProcessInfo.processInfo.systemUptime
        for message in messageRows where ["needsLook", "possibleDuplicate", "separate"].contains(message.status)
            && !draftedMessageIDs.contains(message.id) && message.isLiveRow {
            let day = try expectedDayResolver.today(at: message.receivedAt)
            expectedPending[day.description, default: 0] += 1
        }
        let batchedDayMilliseconds = (ProcessInfo.processInfo.systemUptime - batchedDayStarted) * 1_000
        XCTAssertEqual(expectedPending, directPending, "Batched prayer-day buckets must match the prior per-message resolution, including travel")

        let ledgerStarted = ProcessInfo.processInfo.systemUptime
        let ledger = try service.moneyLedger(at: now)
        let ledgerMilliseconds = (ProcessInfo.processInfo.systemUptime - ledgerStarted) * 1_000
        XCTAssertEqual(ledger.pending, expectedPending, "The complete log ledger retains every direct-path prayer-day bucket")
        let logStarted = ProcessInfo.processInfo.systemUptime
        let log = try await service.loadLogOffMain(at: now)
        let logMilliseconds = (ProcessInfo.processInfo.systemUptime - logStarted) * 1_000
        let inboxStarted = ProcessInfo.processInfo.systemUptime
        let inbox = try service.loadMessages(at: now)
        let inboxMilliseconds = (ProcessInfo.processInfo.systemUptime - inboxStarted) * 1_000
        XCTAssertEqual(indexedChecksum, 200)
        XCTAssertEqual(repeatedChecksum, indexedChecksum, "The old repeated-search and indexed paths must agree")
        XCTAssertEqual(reading.rows.count, 200)
        XCTAssertEqual(reading.dailyMinor, 20_000)
        XCTAssertEqual(log.movements.count, 20_000)
        let visibleDays = Set(log.days.map { $0.day.description })
        let expectedVisiblePending = expectedPending.filter { visibleDays.contains($0.key) }
        let actualVisiblePending = Dictionary(uniqueKeysWithValues: log.days.compactMap { $0.pending > 0 ? ($0.day.description, $0.pending) : nil })
        XCTAssertEqual(actualVisiblePending, expectedVisiblePending, "Visible days retain their pending-message totals")
        XCTAssertEqual(inbox.looks.count, 20_000)
        XCTAssertEqual(inbox.pending, 20_000)
        let metrics = "Synthetic money: 20,000 movements / 20,000 allocations / 20,000 inbox messages across 833 days and two trips. Budget projection: \(String(format: "%.2f", screenMilliseconds)) ms. Money-log ledger on main actor: \(String(format: "%.2f", ledgerMilliseconds)) ms; projection off-main: \(String(format: "%.2f", logMilliseconds)) ms. Day resolution, direct per-message: \(String(format: "%.2f", directDayMilliseconds)) ms; batched: \(String(format: "%.2f", batchedDayMilliseconds)) ms. Liveness, DataRecord encoding: \(String(format: "%.2f", recordLivenessMilliseconds)) ms; stored properties: \(String(format: "%.2f", propertyLivenessMilliseconds)) ms. Inbox projection on the main actor: \(String(format: "%.2f", inboxMilliseconds)) ms. Repeated lookups: \(String(format: "%.2f", repeatedMilliseconds)) ms; indexed lookups: \(String(format: "%.2f", indexedMilliseconds)) ms."
        print(metrics)
    }
}
