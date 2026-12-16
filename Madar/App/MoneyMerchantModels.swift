import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarMoney
import MadarCommands

/// «كل عملياتك عند …» (Request B item 19): one merchant over all time. Uses the one definition of what a movement charged
/// (its live spend and refund allocations, as the categories shelf and the analysis do) and `MerchantKey` for the merchant, so this page
/// and a row of «أكثر من صرفت عندهم» never disagree. Read only.
struct MoneyMerchantReading: Equatable, Sendable {
    var name: String
    var netMinor: Int
    var purchaseCount: Int
    var averageMinor: Int?
    var firstDay: GregorianDay?
    var lastDay: GregorianDay?
    /// The category pinned for this merchant's manual expenses, when there is one.
    var pinnedCategoryName: String?
}

@ModelActor private actor MoneyMerchantReadActor {
    func read(name: String) throws -> MoneyMerchantReading {
        let context = modelContext
        let key = MerchantKey.key(name).isEmpty ? name : MerchantKey.key(name)
        let rows = try MoneyRepository(context: context).confirmedTransactions()
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var charges: [UUID: Int] = [:]
        for allocation in try context.fetch(FetchDescriptor<Allocation>()) {
            guard let id = allocation.transactionID, byID[id] != nil, allocation.deletedAt == nil, allocation.mergedInto == nil, allocation.kind == "spend" || allocation.kind == "refund" else { continue }
            charges[id, default: 0] -= allocation.amountMinor
        }
        var operations: [AnalysisEngine.MerchantOperation] = []
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            let charge = charges[row.id] ?? 0
            guard charge != 0 else { continue }
            let isLinkedRefund = row.kind == "refund" && row.relatedTransactionID != nil
            let purchase = isLinkedRefund ? row.relatedTransactionID.flatMap { byID[$0] } : nil
            operations.append(.init(merchant: row.merchant ?? row.counterparty, purchaseMerchant: purchase.flatMap { $0.merchant ?? $0.counterparty },
                                    chargeMinor: charge, at: row.eventAt, dayKey: row.dayKey, isLinkedRefund: isLinkedRefund))
        }
        let summary = AnalysisEngine.merchantSummary(key: key, operations)
        let rule = try context.fetch(FetchDescriptor<MerchantRule>()).filter { $0.deletedAt == nil && $0.mergedInto == nil && !$0.ignore && MerchantKey.key($0.pattern) == key }
            .sorted { $0.updatedAt > $1.updatedAt }.first
        var pinned: String?
        if let categoryID = rule?.categoryID {
            pinned = try context.fetch(FetchDescriptor<MadarData.Category>()).first { $0.id == categoryID && $0.deletedAt == nil && $0.mergedInto == nil }?.name
        }
        func day(_ key: String?) -> GregorianDay? { key.flatMap { try? GregorianDay($0) } }
        return .init(name: name, netMinor: summary.netMinor, purchaseCount: summary.purchaseCount, averageMinor: summary.averageMinor,
                     firstDay: day(summary.firstDayKey), lastDay: day(summary.lastDayKey), pinnedCategoryName: pinned)
    }
}

extension AppMoneyService {
    /// Off the main actor, so a long history never holds the screen.
    func loadMerchant(name: String) async -> MoneyMerchantReading? {
        guard (try? requireReadableStore()) != nil else { return nil }
        let container = app.container
        let task = Task.detached(priority: .userInitiated) { try await MoneyMerchantReadActor(modelContainer: container).read(name: name) }
        return await withTaskCancellationHandler { try? await task.value } onCancel: { task.cancel() }
    }
}
