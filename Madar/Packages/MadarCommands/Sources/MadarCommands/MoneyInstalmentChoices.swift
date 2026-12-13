import Foundation
import SwiftData
import MadarData
import MadarMoney

/// One unpaid instalment the owner can pick for an inbox instalment payment (Tamara/Tabby) that the engine could not link on its own.
public struct MoneyInstalmentOption: Identifiable, Equatable, Sendable {
    public var id: UUID { itemID }
    public let obligationID: UUID
    public let itemID: UUID
    public let obligationName: String
    public let provider: String?
    /// The obligation's provider is the one the bank message names (positive evidence from the parser).
    public let providerMatch: Bool
    public let seq: Int
    public let remainingMinor: Int
    public let currency: String
    public let due: Date
}

/// Dec 2026: the choices behind «اربط القسط». Nothing here links anything: it only lists what could take the payment, and
/// `money.confirmTransaction` with `obligationID` + `installmentID` is the one write (it still checks the amount against what is left).
public enum MoneyInstalmentChoices {
    /// Unpaid items of the owner's live instalment obligations that can take this payment in full, the message's provider first,
    /// then by due date. An obligation in a currency the payment cannot be read in (neither its own nor the home currency) is left out.
    @MainActor public static func options(forTransaction id: UUID, in context: ModelContext) throws -> [MoneyInstalmentOption] {
        guard let row = try context.fetch(FetchDescriptor<MoneyTransaction>()).first(where: { $0.id == id && $0.isLiveRow }) else { return [] }
        let provider = try row.messageID.flatMap { messageID in
            try context.fetch(FetchDescriptor<BankMessage>()).first { $0.id == messageID }
        }.flatMap { message in message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) } }?.provider?.lowercased()
        let obligations = try context.fetch(FetchDescriptor<Obligation>()).filter { $0.isLiveRow && $0.kind == "installment" }
        let items = try context.fetch(FetchDescriptor<InstallmentItem>()).filter { $0.isLiveRow }
        var result: [MoneyInstalmentOption] = []
        for obligation in obligations {
            let payment = obligation.currency == row.currency ? row.amountMinor : obligation.currency == row.homeCurrency ? row.homeAmountMinor : 0
            guard payment > 0 else { continue }
            let match = provider.map { !$0.isEmpty && ($0 == (obligation.provider ?? "").lowercased()) } ?? false
            for item in items where item.obligationID == obligation.id && item.amountMinor - item.paidMinor >= payment {
                result.append(.init(obligationID: obligation.id, itemID: item.id, obligationName: obligation.name, provider: obligation.provider,
                                    providerMatch: match, seq: item.seq, remainingMinor: item.amountMinor - item.paidMinor,
                                    currency: obligation.currency, due: item.dueDate))
            }
        }
        return result.sorted {
            if $0.providerMatch != $1.providerMatch { return $0.providerMatch }
            if $0.due != $1.due { return $0.due < $1.due }
            return $0.seq < $1.seq
        }
    }
}
