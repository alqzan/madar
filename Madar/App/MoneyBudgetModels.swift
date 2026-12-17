import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarCommands
import MadarMoney

struct MoneyBudgetRow: Identifiable {
    var id: UUID
    var merchant: String
    var category: String
    var payment: String
    var day: GregorianDay
    var at: Date
    var amountMinor: Int
    var netMinor: Int
    var dailyMinor: Int
    /// Review 02 ١١: what the stamp takes out of the category, named as a limit only when one is in force.
    var categoryEffect: LimitEngine.ExclusionCategoryEffect?
    var excluded: Bool
    /// M5-X00: the stamp's optional reason, while stamped.
    var reason: String? = nil
}
struct MoneyBudgetReading {
    var rows: [MoneyBudgetRow]
    var excludedMinor: Int
    var dailyMinor: Int
}
extension AppMoneyService {
    func loadBudgetExclusions() throws -> MoneyBudgetReading {
        guard !app.maintenanceInProgress else { throw BackupOperationError.busy }
        guard app.protectedDataAuthorized else { throw DataError.authenticationFailed }
        let context = ModelContext(app.container), repo = MoneyRepository(context: context), now = app.prayerNow()
        let liveMovements = try repo.confirmedTransactions()
        let allocations = try context.fetch(FetchDescriptor<Allocation>()).filter { $0.mergedInto == nil }
        let cycle = try repo.cycle(at: now, transactions: liveMovements, allocations: allocations.filter { $0.deletedAt == nil })
        let movements = liveMovements.filter { $0.eventAt <= now }
        let categories = try context.fetch(FetchDescriptor<MadarData.Category>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let cards = try context.fetch(FetchDescriptor<Card>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let accounts = try context.fetch(FetchDescriptor<Account>()).filter { $0.deletedAt == nil && $0.mergedInto == nil }
        let effects = try repo.effectContext()
        // Review 02 ١١: references are indexed once, not searched in the full lists for every movement.
        let refundedByPurchase = movements.reduce(into: [UUID: Int]()) { totals, row in
            if row.kind == "refund", let purchase = row.relatedTransactionID { totals[purchase, default: 0] += row.homeAmountMinor }
        }
        var spendParts: [UUID: [Allocation]] = [:]
        for allocation in allocations where allocation.kind == "spend" {
            if let id = allocation.transactionID { spendParts[id, default: []].append(allocation) }
        }
        let categoryNames = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let cardNames = Dictionary(cards.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let accountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let limits = try CategoryLimit.latestByCategory(in: context)
        let rows: [MoneyBudgetRow] = try movements.filter { $0.cycleID == cycle?.id && $0.homeCurrency == app.string("core.currency") && $0.obligationID == nil && ["expense", "fee", "withdrawal", "transfer"].contains($0.kind) }.compactMap { row -> MoneyBudgetRow? in
            let excluded = row.ignoredFromBudget
            guard try repo.effect(of: row, includingExcluded: true, in: effects).budgetChargeMinor > 0 else { return nil }
            let refunded = refundedByPurchase[row.id] ?? 0
            let net = max(0, row.homeAmountMinor - refunded)
            let parts = (spendParts[row.id] ?? []).filter { $0.deletedAt == nil || excluded }.sorted { $0.idempotencyKey < $1.idempotencyKey }
            // Hidden problem: `distribute` traps on a negative or all-zero weight; a damaged split falls back to the net amount.
            let weights = parts.map { max(0, -$0.amountMinor) }
            let shares = parts.isEmpty || weights.reduce(0, +) == 0 ? [] : AllocationEngine.distribute(row.homeAmountMinor - net, weights: weights)
            let daily = parts.isEmpty || shares.isEmpty ? net : max(0, zip(parts, shares).filter { $0.0.target == "daily" }.reduce(0) { $0 - $1.0.amountMinor - $1.1 })
            let merchant: String = row.merchant ?? row.counterparty ?? "حركة بلا اسم"
            let categoryName: String? = row.categoryID.flatMap { categoryNames[$0] }
            let category: String = categoryName ?? "بلا تصنيف"
            let cardName: String? = row.cardID.flatMap { cardNames[$0] }
            let accountName: String? = row.fromAccountID.flatMap { accountNames[$0] }
            let payment: String = cardName ?? accountName ?? ""
            return MoneyBudgetRow(id: row.id, merchant: merchant, category: category,
                payment: payment,
                day: try GregorianDay(row.dayKey), at: row.eventAt, amountMinor: row.homeAmountMinor, netMinor: net, dailyMinor: daily,
                categoryEffect: LimitEngine.exclusionCategoryEffect(hasCategory: categoryName != nil, mode: row.categoryID.flatMap { limits[$0] }?.effectiveMode,
                                                                    amountMinor: row.homeAmountMinor, refundedMinor: refunded), excluded: excluded, reason: excluded ? row.budgetIgnoreReason : nil)
        }.sorted { $0.at == $1.at ? $0.id.uuidString < $1.id.uuidString : $0.at > $1.at }
        return .init(rows: rows, excludedMinor: rows.filter(\.excluded).reduce(0) { $0 + $1.netMinor }, dailyMinor: rows.filter { !$0.excluded }.reduce(0) { $0 + $1.dailyMinor })
    }
}
