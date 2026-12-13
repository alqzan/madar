import Foundation
import SwiftData
import MadarData
import MadarMoney

/// Dec 2026: drafts stored before the card-tail and `QR` fixes may carry a wrong amount or currency. Nothing is rewritten (the parser version
/// stays 4 on purpose); the inbox asks this read-only check, and a draft whose stored figures disagree with what today's parser reads from its own
/// message text is shown as «تحتاج نظرة» with the reading, never as ready for a one-tap approval.
public enum MoneyDraftRecheck {
    public struct Disagreement: Equatable, Sendable {
        public let draftID: UUID
        public let storedMinor: Int, storedCurrency: String
        /// What the parser reads now; nil when it now finds no amount at all.
        public let readMinor: Int?, readCurrency: String?
    }

    /// Unconfirmed bank drafts (`needsLook` / `possibleDuplicate`, with a message) whose amount or currency differ from a fresh read.
    public static func disagreements(in context: ModelContext, timeZone: TimeZone = .current, home: String = "SAR") throws -> [UUID: Disagreement] {
        let rows = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.source == "bank" && $0.reviewState != "ok" }))
        let ids = rows.compactMap(\.messageID)
        guard !ids.isEmpty else { return [:] }
        let messages = Dictionary(try context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { ids.contains($0.id) })).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [UUID: Disagreement] = [:]
        for row in rows {
            guard let message = row.messageID.flatMap({ messages[$0] }) else { continue }
            let fresh = BankMessageParser.parse(message.text, timeZone: timeZone, homeCurrency: home, receivedAt: message.receivedAt, sender: message.sender)
            // A kind the parser no longer records (balance notice, offer) or an amount it no longer finds is also a disagreement.
            if fresh.amountMinor != row.amountMinor || fresh.currency != row.currency {
                result[row.id] = .init(draftID: row.id, storedMinor: row.amountMinor, storedCurrency: row.currency, readMinor: fresh.amountMinor, readCurrency: fresh.currency)
            }
        }
        return result
    }
}
