import XCTest
import SwiftData
import MadarCore
import MadarData
import MadarMoney
@testable import Madar

/// Expected values are worked by hand from the store below (M5-V14 DECISIONS), never read back from the loader.
@MainActor final class MoneyAnalysisIntegrationTests: XCTestCase {
    func testComparisonWindowsRequireDistinctPeriodsAndMatchShorterMonthByFirstDays() throws {
        let january = try GregorianDay("2026-01-01")...GregorianDay("2026-01-31")
        let february = try GregorianDay("2026-02-01")...GregorianDay("2026-02-28")
        let march = try GregorianDay("2026-03-01")...GregorianDay("2026-03-31")

        let februaryComparison = try XCTUnwrap(MoneyAnalysisComparisonWindow.previousWindow(
            currentFirst: february.lowerBound, currentLast: february.upperBound,
            previousFirst: january.lowerBound, previousLast: january.upperBound
        ))
        XCTAssertEqual(februaryComparison.first, try GregorianDay("2026-01-01"))
        XCTAssertEqual(februaryComparison.last, try GregorianDay("2026-01-28"), "A 28-day February compares with January 1–28.")
        XCTAssertNil(MoneyAnalysisComparisonWindow.previousWindow(
            currentFirst: march.lowerBound, currentLast: march.upperBound,
            previousFirst: february.lowerBound, previousLast: february.upperBound
        ), "A 31-day March cannot be compared to all 28 days of February.")
        XCTAssertNil(MoneyAnalysisComparisonWindow.previousWindow(
            currentFirst: february.lowerBound, currentLast: february.upperBound,
            previousFirst: try GregorianDay("2026-01-20"), previousLast: try GregorianDay("2026-03-05")
        ), "An overlapping interval cannot be called a previous period.")
    }

    func testAIMoneyComparisonDistinguishesMissingDaysFromCoveredZeroSpend() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyAIComparisonCoverage-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), context = ModelContext(container)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00+03:00")! }
        _ = try SettingsStore(context: context).stage(["core.dayStart": .string("midnight"), "core.firstCalendar": .string("gregorian")])
        let account = Account(); account.balanceMinor = 100_000; account.balanceAt = at("2026-09-30"); context.insert(account)

        let currentCycle = Cycle(); currentCycle.start = at("2026-09-01").addingTimeInterval(-43_200)
        currentCycle.expectedEnd = at("2026-10-01").addingTimeInterval(-43_200); currentCycle.incomeMinor = 100_000
        context.insert(currentCycle)
        let currentPolicy = CyclePolicy(); currentPolicy.cycleID = currentCycle.id; currentPolicy.effectiveFromDayKey = "2026-09-01"
        currentPolicy.allowanceMinor = 30_000; currentPolicy.dailyRateMinor = 1_000; context.insert(currentPolicy)

        let purchase = MoneyTransaction(); purchase.kind = "expense"; purchase.reviewState = "ok"; purchase.amountMinor = 500
        purchase.homeAmountMinor = 500; purchase.dayKey = "2026-09-15"; purchase.eventAt = at("2026-09-15")
        purchase.cycleID = currentCycle.id; purchase.fromAccountID = account.id; context.insert(purchase)
        let allocation = Allocation(); allocation.transactionID = purchase.id; allocation.cycleID = currentCycle.id
        allocation.kind = "spend"; allocation.target = "daily"; allocation.amountMinor = -500
        allocation.idempotencyKey = UUID().uuidString; context.insert(allocation)
        try context.save()

        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)
        let september = try GregorianDay("2026-09-01"), septemberEnd = try GregorianDay("2026-09-30")
        let august = try GregorianDay("2026-08-01"), augustEnd = try GregorianDay("2026-08-31")
        let missing = try XCTUnwrap(service.aiSnapshot(from: september, through: septemberEnd, title: "سبتمبر", comparing: (august, augustEnd)))
        XCTAssertEqual(missing.totalMinor, 500)
        XCTAssertNil(missing.previousTotalMinor, "A month with no stored daily allowance history is unavailable, not zero spend.")

        let previousCycle = Cycle(); previousCycle.start = at("2026-08-01").addingTimeInterval(-43_200)
        previousCycle.end = at("2026-09-01").addingTimeInterval(-43_200); previousCycle.expectedEnd = previousCycle.end
        previousCycle.closedAt = previousCycle.end; previousCycle.incomeMinor = 0; context.insert(previousCycle)
        let previousPolicy = CyclePolicy(); previousPolicy.cycleID = previousCycle.id; previousPolicy.effectiveFromDayKey = "2026-08-01"
        previousPolicy.allowanceMinor = 0; previousPolicy.dailyRateMinor = 0; context.insert(previousPolicy)
        try context.save()

        let coveredZero = try XCTUnwrap(service.aiSnapshot(from: september, through: septemberEnd, title: "سبتمبر", comparing: (august, augustEnd)))
        XCTAssertEqual(coveredZero.previousTotalMinor, 0, "A fully covered previous period with no spending is a known zero.")

        currentPolicy.deletedAt = at("2026-10-01")
        try context.save()
        let currentGap = try XCTUnwrap(service.aiSnapshot(from: september, through: septemberEnd, title: "سبتمبر", comparing: (august, augustEnd)))
        XCTAssertNil(currentGap.previousTotalMinor, "A complete previous month cannot make an incomplete current month comparable.")
        let report = try XCTUnwrap(try service.loadAnalysis(period: .month, at: at("2026-09-30")))
        XCTAssertEqual(report.comparison?.label, "لا مقارنة؛ بيانات الأيام الحالية غير مكتملة")
    }

    func testSafeCategoryMathKeepsExtremeMinorUnitsRepresentable() {
        XCTAssertEqual(MoneySafeArithmetic.ratio(Int.max, multiplier: 16, over: 30), 4_919_131_752_989_213_763)
        XCTAssertEqual(MoneySafeArithmetic.sum([Int.max, 1]), Int.max)
        XCTAssertEqual(MoneySafeArithmetic.percent(Int.max, of: 1), Int.max)
        XCTAssertEqual(MoneySafeArithmetic.percent(Int.max, of: Int.max, rounded: false), 100)
    }

    func testHomeAndShelvesAgreeOnCycleSpendingAndRecognizeCategoryProvenance() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyCategories-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let context = ModelContext(container)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-16T12:00:00+03:00"))
        let category = MadarData.Category()
        category.name = "مطاعم"
        context.insert(category)
        let limit = CategoryLimit()
        limit.categoryID = category.id
        limit.mode = "fixed"
        limit.limitMinor = 2_000
        limit.updatedAt = now
        context.insert(limit)
        let olderLimit = CategoryLimit()
        olderLimit.categoryID = category.id
        olderLimit.limitMinor = 500
        olderLimit.updatedAt = now.addingTimeInterval(-60)
        context.insert(olderLimit)
        let rule = MerchantRule()
        rule.pattern = BankDedupe.normalize("مقهى")
        rule.categoryID = category.id
        context.insert(rule)

        let inputs: [(String?, String, Int)] = [("learned", "مطعم", 100), ("manual", "مقهى", 200), (nil, "مقهى", 300)]
        let records = inputs.map { source, merchant, amount in
            let movement = MoneyTransaction()
            movement.eventAt = now
            movement.dayKey = "2026-10-16"
            movement.categoryID = category.id
            movement.categorySource = source
            movement.merchant = merchant
            movement.amountMinor = amount
            movement.homeAmountMinor = amount
            context.insert(movement)
            let allocation = Allocation()
            allocation.transactionID = movement.id
            allocation.kind = "spend"
            allocation.amountMinor = -amount
            allocation.idempotencyKey = UUID().uuidString
            context.insert(allocation)
            return (movement, allocation)
        }
        try context.save()
        let app = try AppSession(container: container, groupDirectory: root)
        app.authorizeProtectedData()
        let service = AppMoneyService(app: app)
        XCTAssertEqual(try service.load(at: now).limits.first?.spentMinor, 0)
        XCTAssertEqual(try service.loadCategories(at: now).shelves.first?.spentMinor, 0)

        let cycle = Cycle()
        cycle.start = now.addingTimeInterval(-86_400)
        cycle.expectedEnd = now.addingTimeInterval(29 * 86_400)
        context.insert(cycle)
        let policy = CyclePolicy()
        policy.cycleID = cycle.id
        policy.effectiveFromDayKey = "2026-10-15"
        policy.allowanceMinor = 30_000
        policy.dailyRateMinor = 1_000
        context.insert(policy)
        for (movement, allocation) in records {
            movement.cycleID = cycle.id
            allocation.cycleID = cycle.id
        }
        try context.save()
        let shelf = try service.loadCategories(at: now)
        let currentLimits = try service.load(at: now).limits
        XCTAssertEqual(currentLimits.map(\.spentMinor), [600])
        XCTAssertEqual(currentLimits.map(\.limitMinor), [2_000])
        XCTAssertEqual(shelf.shelves.first?.spentMinor, 600)
        XCTAssertEqual(shelf.autoCategorized, 2, "Learned and legacy matching rows are automatic. A manual match stays manual.")

        limit.mode = "none"
        try context.save()
        XCTAssertTrue(try service.load(at: now).limits.isEmpty)
        XCTAssertNil(try service.loadCategories(at: now).shelves.first?.limitMinor)
        let analysis = try XCTUnwrap(try service.loadAnalysis(period: .cycle, at: now))
        let analyzedCategory = try XCTUnwrap(analysis.categories.first { $0.name == category.name })
        XCTAssertNil(analyzedCategory.capMinor)
    }

    func testAnalysisReadsTheLogLedgerAndTheShelfDefinition() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyAnalysis-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), c = ModelContext(container)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00+03:00")! }
        _ = try SettingsStore(context: c).stage(["core.dayStart": .string("midnight"), "core.firstCalendar": .string("gregorian")])
        let account = Account(); account.balanceMinor = 1_000_000; account.balanceAt = at("2026-10-16"); c.insert(account)
        let untrackedAccount = Account(); untrackedAccount.ownership = "other"; untrackedAccount.tracked = false; c.insert(untrackedAccount)
        let envelope = Envelope(); envelope.name = "هدف"; c.insert(envelope)
        // September: 30 days of 100; October: 30 days of 100 from the 1st.
        let september = Cycle(); september.start = at("2026-09-01").addingTimeInterval(-43200); september.end = at("2026-10-01").addingTimeInterval(-43200); september.expectedEnd = september.end; september.closedAt = september.end; c.insert(september)
        let october = Cycle(); october.start = at("2026-10-01").addingTimeInterval(-43200); october.expectedEnd = at("2026-10-31").addingTimeInterval(-43200); october.incomeMinor = 300_000; c.insert(october)
        for (cycle, key) in [(september, "2026-09-01"), (october, "2026-10-01")] {
            let p = CyclePolicy(); p.cycleID = cycle.id; p.effectiveFromDayKey = key; p.allowanceMinor = 10_000; p.dailyRateMinor = 10_000; c.insert(p)
        }
        let food = MadarData.Category(); food.name = "مطاعم"; c.insert(food)
        let limit = CategoryLimit(); limit.categoryID = food.id; limit.mode = "fixed"; limit.limitMinor = 30_000; c.insert(limit)
        func spend(_ day: String, _ cycle: Cycle, daily: Int, envelope part: Int = 0, fromAccountID: UUID? = nil) {
            let row = MoneyTransaction(); row.merchant = "مقهى"; row.categoryID = food.id; row.kind = "expense"; row.amountMinor = daily + part; row.homeAmountMinor = daily + part
            row.dayKey = day; row.eventAt = at(day); row.cycleID = cycle.id; row.fromAccountID = fromAccountID ?? account.id; c.insert(row)
            for (target, amount) in [("daily", daily), ("envelope", part)] where amount > 0 {
                let a = Allocation(); a.transactionID = row.id; a.cycleID = cycle.id; a.target = target; if target == "envelope" { a.targetID = envelope.id }
                a.amountMinor = -amount; a.kind = "spend"; a.idempotencyKey = UUID().uuidString; c.insert(a)
            }
        }
        spend("2026-09-01", september, daily: 20_000); spend("2026-09-10", september, daily: 5_000)
        spend("2026-10-01", october, daily: 12_000); spend("2026-10-10", october, daily: 5_000, envelope: 2_000); spend("2026-10-16", october, daily: 3_000)
        // The analysis definition includes every confirmed transaction, even if the log excludes its untracked account.
        spend("2026-10-16", october, daily: 0, envelope: 4_000, fromAccountID: untrackedAccount.id)
        try c.save()
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)

        let cycle = try XCTUnwrap(try service.loadAnalysis(period: .cycle, at: at("2026-10-16")))
        XCTAssertEqual(cycle.first.description, "2026-10-01"); XCTAssertEqual(cycle.last.description, "2026-10-30", "30 expected days from the 1st")
        XCTAssertEqual(cycle.spentMinor, 20_000, "12,000 + 5,000 + 3,000 from «يومك»; the envelope part is not the daily")
        XCTAssertEqual(cycle.allowanceMinor, 160_000, "16 elapsed days × 10,000")
        XCTAssertEqual(cycle.comparison?.percent, -20, "Like for like: Sep 1–16 spent 25,000; (20,000 − 25,000) ÷ 25,000")
        XCTAssertTrue(cycle.comparison?.label.hasPrefix("عن الأيام نفسها") == true)
        let row = try XCTUnwrap(cycle.categories.first { $0.name == "مطاعم" })
        XCTAssertEqual(row.spentMinor, 26_000, "V10 shelf definition: every spend allocation, including an untracked account and envelope funding")
        XCTAssertEqual(row.capMinor, 30_000)
        let shelf = try XCTUnwrap(try service.loadCategories().shelves.first { $0.name == "مطاعم" })
        XCTAssertEqual(row.spentMinor, shelf.spentMinor, "One number, one definition across التحليل and التصنيفات")
        XCTAssertEqual(row.capMinor, shelf.limitMinor)
        XCTAssertEqual(cycle.merchants.first, .init(name: "مقهى", amountMinor: 26_000, count: 4))
        XCTAssertEqual(cycle.metDays, 15); XCTAssertEqual(cycle.judgedDays, 16, "Only Oct 1 (12,000 > 10,000) is over")
        XCTAssertEqual(cycle.pace, .init(averageSpentMinor: 1_250, averageDailyMinor: 10_000, projectedLeftMinor: 262_500), "140,000 left × 30 ÷ 16")
        XCTAssertTrue(cycle.canGoBack)

        let offMainResult = try await service.loadAnalysisOffMain(period: .cycle, at: at("2026-10-16"))
        let offMainCycle = try XCTUnwrap(offMainResult)
        XCTAssertEqual(offMainCycle.first, cycle.first)
        XCTAssertEqual(offMainCycle.last, cycle.last)
        XCTAssertEqual(offMainCycle.spentMinor, cycle.spentMinor)
        XCTAssertEqual(offMainCycle.allowanceMinor, cycle.allowanceMinor)
        XCTAssertEqual(offMainCycle.comparison, cycle.comparison)
        XCTAssertEqual(offMainCycle.categories, cycle.categories)
        XCTAssertEqual(offMainCycle.merchants, cycle.merchants)
        XCTAssertEqual(offMainCycle.pace, cycle.pace)

        let week = try XCTUnwrap(try service.loadAnalysis(period: .week, at: at("2026-10-16")))
        XCTAssertEqual(week.first.description, "2026-10-10", "Saturday-first by default"); XCTAssertEqual(week.last.description, "2026-10-16")
        XCTAssertEqual(week.spentMinor, 8_000); XCTAssertEqual(week.allowanceMinor, 70_000)
        XCTAssertNil(week.comparison?.percent, "Oct 3–9 spent nothing: no percent against zero")
        XCTAssertEqual(week.comparison?.label, "لا نسبة؛ لا مصروف موجب في الفترة السابقة")
        let weekly = try XCTUnwrap(week.categories.first)
        XCTAssertEqual(weekly.spentMinor, 14_000, "Includes the 4,000 envelope spend from the untracked account")
        XCTAssertEqual(weekly.capMinor, 7_000, "30,000 × 16 ÷ 30 − 30,000 × 9 ÷ 30")
        XCTAssertNil(week.pace?.projectedLeftMinor)

        let earlier = try XCTUnwrap(try service.loadAnalysis(period: .cycle, offset: -1, at: at("2026-10-16")))
        XCTAssertEqual(earlier.first.description, "2026-09-01"); XCTAssertEqual(earlier.last.description, "2026-09-30")
        XCTAssertEqual(earlier.spentMinor, 25_000); XCTAssertEqual(earlier.allowanceMinor, 300_000)
        XCTAssertFalse(earlier.running); XCTAssertNil(earlier.comparison?.percent)
        XCTAssertEqual(earlier.comparison?.label, "لا مقارنة؛ لا توجد دورة سابقة")
        XCTAssertFalse(earlier.canGoBack); XCTAssertNil(earlier.pace?.projectedLeftMinor)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Allocation>()).count, 7, "Reading writes nothing")

        let octoberAnalysis = try XCTUnwrap(try service.loadAnalysis(period: .month, at: at("2026-10-16")))
        XCTAssertEqual(octoberAnalysis.comparison?.label, "عن الأيام نفسها من سبتمبر ٢٠٢٦")
        XCTAssertNil(try service.loadAnalysis(period: .cycle, offset: -2, at: at("2026-10-16")), "There is no cycle before the first stored cycle; it must not compare with itself.")

        limit.limitMinor = Int.max
        let secondCategory = MadarData.Category(); secondCategory.name = "بقالة"; secondCategory.order = 1; c.insert(secondCategory)
        let secondLimit = CategoryLimit(); secondLimit.categoryID = secondCategory.id; secondLimit.mode = "fixed"; secondLimit.limitMinor = 1; c.insert(secondLimit)
        try c.save()
        let extreme = try service.loadCategories()
        XCTAssertEqual(extreme.totalLimitsMinor, Int.max, "The aggregate clamps at Int.max instead of overflowing")
        let extremeShelf = try XCTUnwrap(extreme.shelves.first { $0.id == food.id })
        XCTAssertEqual(extremeShelf.limitMinor, Int.max)
        XCTAssertGreaterThanOrEqual(extremeShelf.expectedTodayMinor ?? -1, 0)
    }

    /// Review 02 ١١: 100 at a shop, 40 back through a payment intermediary, then the other 60 in another month. The purchase
    /// stays one operation under its own merchant, nets to 60 and then to zero, and the intermediary never becomes a merchant.
    func testARefundNetsUnderItsPurchaseMerchant() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyAnalysisRefund-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), c = ModelContext(container)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00+03:00")! }
        _ = try SettingsStore(context: c).stage(["core.dayStart": .string("midnight"), "core.firstCalendar": .string("gregorian")])
        let account = Account(); account.balanceMinor = 1_000_000; account.balanceAt = at("2026-09-01"); c.insert(account)
        let cycle = Cycle(); cycle.start = at("2026-09-01").addingTimeInterval(-43200); cycle.expectedEnd = at("2026-11-01").addingTimeInterval(-43200); cycle.incomeMinor = 600_000; c.insert(cycle)
        let policy = CyclePolicy(); policy.cycleID = cycle.id; policy.effectiveFromDayKey = "2026-09-01"; policy.allowanceMinor = 10_000; policy.dailyRateMinor = 10_000; c.insert(policy)
        let food = MadarData.Category(); food.name = "مطاعم"; c.insert(food)
        func movement(_ kind: String, _ merchant: String, _ amount: Int, _ day: String, related: UUID? = nil) -> MoneyTransaction {
            let row = MoneyTransaction(); row.kind = kind; row.merchant = merchant; row.amountMinor = amount; row.homeAmountMinor = amount
            row.categoryID = food.id
            row.dayKey = day; row.eventAt = at(day); row.cycleID = cycle.id; row.relatedTransactionID = related
            row.fromAccountID = kind == "refund" ? nil : account.id; row.toAccountID = kind == "refund" ? account.id : nil; c.insert(row)
            let a = Allocation(); a.transactionID = row.id; a.cycleID = cycle.id; a.target = "daily"; a.amountMinor = kind == "refund" ? amount : -amount
            a.kind = kind == "refund" ? "refund" : "spend"; a.idempotencyKey = UUID().uuidString; c.insert(a)
            return row
        }
        let purchase = movement("expense", "متجر الساحل", 10_000, "2026-09-20")
        _ = movement("refund", "بوابة دفع", 4_000, "2026-09-25", related: purchase.id)
        try c.save()
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)

        let partly = try XCTUnwrap(try service.loadAnalysis(period: .month, offset: -1, at: at("2026-10-16")))
        XCTAssertEqual(partly.title.hasPrefix("سبتمبر"), true, partly.title)
        XCTAssertEqual(partly.merchants, [.init(name: "متجر الساحل", amountMinor: 6_000, count: 1)], "One purchase, net 60; no «بوابة دفع» line")
        XCTAssertEqual(partly.categories.first { $0.name == food.name }?.spentMinor, 6_000)
        let snapshot = try XCTUnwrap(service.aiSnapshot(from: try GregorianDay("2026-09-01"), through: try GregorianDay("2026-09-30"), title: "سبتمبر"))
        XCTAssertEqual(snapshot.totalMinor, 6_000)
        XCTAssertEqual(snapshot.merchants.first { $0.name == "متجر الساحل" }?.amountMinor, 6_000)
        XCTAssertEqual(snapshot.categories.first { $0.name == food.name }?.amountMinor, 6_000)
        let shortComparison = try XCTUnwrap(service.aiSnapshot(
            from: try GregorianDay("2026-09-01"), through: try GregorianDay("2026-09-30"), title: "سبتمبر",
            comparing: (try GregorianDay("2026-08-01"), try GregorianDay("2026-08-28"))
        ))
        XCTAssertNil(shortComparison.previousTotalMinor, "A 28-day interval cannot be compared with a 30-day month.")

        _ = movement("refund", "بوابة دفع", 6_000, "2026-10-10", related: purchase.id)
        try c.save()
        let fully = try XCTUnwrap(try service.loadAnalysis(period: .month, offset: -1, at: at("2026-10-16")))
        XCTAssertEqual(fully.merchants, [], "Net zero after the full refund, and the intermediary is still not a merchant")
        let october = try XCTUnwrap(try service.loadAnalysis(period: .month, at: at("2026-10-16")))
        XCTAssertEqual(october.merchants, [], "The October refund belongs to the September purchase day")
    }

    func testLinkedRefundWithoutPurchaseMerchantCannotReduceAnUnrelatedMerchant() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyAnalysisMissingMerchant-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), c = ModelContext(container)
        func at(_ day: String) -> Date { ISO8601DateFormatter().date(from: day + "T12:00:00+03:00")! }
        _ = try SettingsStore(context: c).stage(["core.dayStart": .string("midnight"), "core.firstCalendar": .string("gregorian")])
        let account = Account(); account.balanceMinor = 1_000_000; account.balanceAt = at("2026-09-01"); c.insert(account)
        let cycle = Cycle(); cycle.start = at("2026-09-01").addingTimeInterval(-43_200); cycle.expectedEnd = at("2026-10-31").addingTimeInterval(-43_200); c.insert(cycle)
        let policy = CyclePolicy(); policy.cycleID = cycle.id; policy.effectiveFromDayKey = "2026-09-01"; policy.allowanceMinor = 10_000; policy.dailyRateMinor = 10_000; c.insert(policy)
        let category = MadarData.Category(); category.name = "مشتريات"; c.insert(category)
        func movement(_ kind: String, merchant: String?, amount: Int, day: String, related: UUID? = nil) -> MoneyTransaction {
            let row = MoneyTransaction(); row.kind = kind; row.reviewState = "ok"; row.merchant = merchant; row.amountMinor = amount; row.homeAmountMinor = amount
            row.categoryID = category.id; row.dayKey = day; row.eventAt = at(day); row.cycleID = cycle.id; row.relatedTransactionID = related
            row.fromAccountID = kind == "refund" ? nil : account.id; row.toAccountID = kind == "refund" ? account.id : nil; c.insert(row)
            let allocation = Allocation(); allocation.transactionID = row.id; allocation.cycleID = cycle.id; allocation.target = "daily"
            allocation.amountMinor = kind == "refund" ? amount : -amount; allocation.kind = kind == "refund" ? "refund" : "spend"
            allocation.idempotencyKey = UUID().uuidString; c.insert(allocation)
            return row
        }
        let unnamedPurchase = movement("expense", merchant: nil, amount: 10_000, day: "2026-09-10")
        _ = movement("refund", merchant: "بوابة دفع", amount: 4_000, day: "2026-09-12", related: unnamedPurchase.id)
        _ = movement("expense", merchant: "بوابة دفع", amount: 5_000, day: "2026-09-14")
        try c.save()

        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)
        let analysis = try XCTUnwrap(try service.loadAnalysis(period: .month, offset: -1, at: at("2026-10-16")))
        XCTAssertEqual(analysis.merchants, [.init(name: "بوابة دفع", amountMinor: 5_000, count: 1)],
                       "A linked refund with no original merchant must not subtract from a real purchase at the intermediary.")
        XCTAssertEqual(analysis.categories.first { $0.name == category.name }?.spentMinor, 11_000)

        let summary = try XCTUnwrap(service.aiSnapshot(from: try GregorianDay("2026-09-01"), through: try GregorianDay("2026-09-30"), title: "سبتمبر"))
        XCTAssertEqual(summary.totalMinor, 11_000)
        XCTAssertEqual(summary.merchants.first { $0.name == "بوابة دفع" }?.amountMinor, 5_000)
        XCTAssertEqual(summary.categories.first { $0.name == category.name }?.amountMinor, 11_000)
    }

    /// Review 02 ١٠–١١: the stamp receipt names a limit only when one is in force (net of refunds), and a reconcile hint never reads
    /// a draft's unknown home figure as an amount.
    func testStampReceiptNamesTheLimitTruthfullyAndReconcileKeepsUnknownAmountsUnknown() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyExplain-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), c = ModelContext(container)
        let now = Date(), day = 86_400.0
        let account = Account(); account.name = "الجاري"; account.balanceMinor = 1_000_000; account.balanceAt = now.addingTimeInterval(-20 * day); c.insert(account)
        let cycle = Cycle(); cycle.start = now.addingTimeInterval(-10 * day); cycle.expectedEnd = now.addingTimeInterval(20 * day); cycle.incomeMinor = 600_000; c.insert(cycle)
        let zone = TimeZone.current
        func key(_ date: Date) -> String { GregorianDay.containing(date, in: zone).description }
        let policy = CyclePolicy(); policy.cycleID = cycle.id; policy.effectiveFromDayKey = key(cycle.start); policy.allowanceMinor = 10_000; policy.dailyRateMinor = 10_000; c.insert(policy)
        func category(_ name: String, limit mode: String?) -> MadarData.Category {
            let row = MadarData.Category(); row.name = name; c.insert(row)
            if let mode { let limit = CategoryLimit(); limit.categoryID = row.id; limit.mode = mode; limit.limitMinor = 30_000; limit.percentBp = 1_000; c.insert(limit) }
            return row
        }
        let fixed = category("مطاعم", limit: "fixed"), percent = category("بقالة", limit: "percent"), cancelled = category("ملابس", limit: "none"), free = category("هدايا", limit: nil)
        func spend(_ merchant: String, _ amount: Int, _ category: MadarData.Category?, hoursAgo: Double) -> MoneyTransaction {
            let row = MoneyTransaction(); row.kind = "expense"; row.merchant = merchant; row.amountMinor = amount; row.homeAmountMinor = amount; row.categoryID = category?.id
            row.eventAt = now.addingTimeInterval(-hoursAgo * 3_600); row.dayKey = key(row.eventAt); row.cycleID = cycle.id; row.fromAccountID = account.id; c.insert(row)
            let a = Allocation(); a.transactionID = row.id; a.cycleID = cycle.id; a.target = "daily"; a.amountMinor = -amount; a.kind = "spend"; a.idempotencyKey = UUID().uuidString; c.insert(a)
            return row
        }
        let partly = spend("مطعم", 10_000, fixed, hoursAgo: 30)
        _ = spend("سوق", 8_000, percent, hoursAgo: 29); _ = spend("متجر", 7_000, cancelled, hoursAgo: 28); _ = spend("ورد", 5_000, free, hoursAgo: 27)
        _ = spend("بلا فئة", 4_000, nil, hoursAgo: 26)
        let refund = MoneyTransaction(); refund.kind = "refund"; refund.merchant = "مطعم"; refund.amountMinor = 4_000; refund.homeAmountMinor = 4_000; refund.relatedTransactionID = partly.id
        refund.eventAt = now.addingTimeInterval(-20 * 3_600); refund.dayKey = key(refund.eventAt); refund.cycleID = cycle.id; refund.toAccountID = account.id; c.insert(refund)
        // Two drafts on the account: one in the home currency, one foreign with no rate (its home figure is unknown, stored as 0).
        let homeDraft = MoneyTransaction(); homeDraft.reviewState = "needsLook"; homeDraft.merchant = "صيدلية"; homeDraft.amountMinor = 2_500; homeDraft.homeAmountMinor = 2_500
        let foreignDraft = MoneyTransaction(); foreignDraft.reviewState = "needsLook"; foreignDraft.merchant = "متجر خارجي"; foreignDraft.currency = "USD"; foreignDraft.amountMinor = 1_000; foreignDraft.homeAmountMinor = 0
        for draft in [homeDraft, foreignDraft] { draft.eventAt = now.addingTimeInterval(-3_600); draft.dayKey = key(draft.eventAt); draft.fromAccountID = account.id; c.insert(draft) }
        try c.save()
        let app = try AppSession(container: container, groupDirectory: root); app.authorizeProtectedData()
        let service = AppMoneyService(app: app)

        let receipt = try service.loadBudgetExclusions()
        func effect(_ merchant: String) -> LimitEngine.ExclusionCategoryEffect?? { receipt.rows.first { $0.merchant == merchant }.map(\.categoryEffect) }
        XCTAssertEqual(effect("مطعم"), .some(.limit(6_000)), "A fixed limit, net of the 40 refunded")
        XCTAssertEqual(effect("سوق"), .some(.limit(8_000)), "A percent limit is in force")
        XCTAssertEqual(effect("متجر"), .some(.categorySpend(7_000)), "A cancelled limit is no limit")
        XCTAssertEqual(effect("ورد"), .some(.categorySpend(5_000)), "Never had a limit")
        XCTAssertEqual(effect("بلا فئة"), .some(nil), "No category, no category line")

        let reconcile = try service.loadReconcile(at: now)
        let line = try XCTUnwrap(reconcile.rows.first { $0.id == account.id })
        XCTAssertEqual(line.pending.first { $0.id == homeDraft.id }?.amountMinor, 2_500)
        let foreign = try XCTUnwrap(line.pending.first { $0.id == foreignDraft.id })
        XCTAssertNil(foreign.amountMinor, "Unknown, never zero")
    }
}
