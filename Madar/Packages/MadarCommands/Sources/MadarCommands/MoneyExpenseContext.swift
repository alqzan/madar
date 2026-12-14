import Foundation
import SwiftData
import MadarData
import MadarMoney

/// Review 02 ٩: «سجّل مصروفًا» reads its trip, currency, price, trip envelope and nearby movements at the purchase time the
/// owner chose, which is the instant `money.logExpense` stamps (`stampDay` → `MoneyRepository.trip(at:)`). One definition for
/// the sheet's preview and the stored movement.
public struct MoneyExpenseContext: Sendable {
    public var entry: ExpenseEntry.Context
    /// Purchases and fees within two days of the purchase time, for «تبدو مسجّلة» (`ExpenseEntry.isPossibleDuplicate` decides).
    public var nearby: [Nearby]
    public struct Nearby: Equatable, Sendable {
        public var id: UUID, amountMinor: Int, currency: String, at: Date, merchant: String?, fromMessage: Bool
        public var cardID: UUID?, fromAccountID: UUID?
    }

    @MainActor public static func at(_ event: Date, context: ModelContext, home: String) throws -> MoneyExpenseContext {
        let trip = try MoneyRepository(context: context).trip(at: event)
        let from = event.addingTimeInterval(-2 * 86_400), to = event.addingTimeInterval(2 * 86_400)
        let rows = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.eventAt > from && $0.eventAt < to }))
        let nearby = rows.filter { ["expense", "fee"].contains($0.kind) }.sorted { $0.eventAt < $1.eventAt }.map {
            Nearby(id: $0.id, amountMinor: $0.amountMinor, currency: $0.currency, at: $0.eventAt, merchant: $0.merchant ?? $0.counterparty,
                   fromMessage: $0.messageID != nil, cardID: $0.cardID, fromAccountID: $0.fromAccountID)
        }
        return .init(entry: .init(homeCurrency: home, tripCurrency: trip?.currency, tripRate: trip?.fxRateToHome, tripEnvelopeID: trip?.journeyKey), nearby: nearby)
    }
}
