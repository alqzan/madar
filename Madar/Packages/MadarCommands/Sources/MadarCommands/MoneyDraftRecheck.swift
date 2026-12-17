import Foundation
import SwiftData
import MadarData
import MadarMoney
import MadarPrayer

/// Dec 2026: drafts stored before the card-tail and `QR` fixes may carry a wrong amount or currency. Nothing is rewritten automatically
/// (the parser version stays 4 on purpose); the inbox and every confirming command ask this check, and a draft whose stored figures
/// disagree with what today's parser reads from its own message text waits for «راجع المبلغ», never for a one-tap approval.
/// Review 02 ٦: three outcomes, never two. A draft whose message cannot be read back is «تعذّر الفحص», not «متطابق».
public enum MoneyDraftRecheck {
    public struct Disagreement: Equatable, Sendable {
        public let draftID: UUID
        public let storedMinor: Int, storedCurrency: String
        public var homeCurrency = "SAR"
        /// What the parser reads now; nil when it now finds no amount at all (or no longer reads a movement).
        public let readMinor: Int?, readCurrency: String?
        /// The same figure in the other direction (a purchase that now reads as money in, or the reverse).
        public var directionChanged = false
        /// An old intake stored an equivalent as the final home charge, or the explicitly printed final total changed.
        public var homeAmountNeedsReview = false
        public var printedHomeIsOnlyEquivalent = false
        /// The message itself has conflicting, explicit final home-currency totals; neither may be chosen automatically.
        public var finalHomeTotalConflict = false
        public var conflictingFinalHomeTotals: [Int] = []
        /// Only a reading with an amount, a currency and the stored direction can replace the stored figures.
        public var adoptable: Bool { readMinor != nil && readCurrency != nil && !directionChanged && !finalHomeTotalConflict }
    }
    public enum Outcome: Equatable, Sendable {
        case matched
        case differs(Disagreement)
        /// The bank message behind the draft could not be read back (missing, or the check itself failed).
        case unchecked
        public var disagreement: Disagreement? { if case .differs(let value) = self { value } else { nil } }
    }

    /// +1 money in, −1 money out, nil when the kind has no direction of its own (card payment, statement, unknown…).
    static func direction(_ raw: String?) -> Int? {
        switch raw.flatMap(BankMessageKind.init(rawValue:)) {
        case .transferIn, .salary, .income, .refund, .reversal, .cashback: 1
        case .purchase, .withdrawal, .transferOut, .billPayment, .fee, .bnplInstalment: -1
        default: nil
        }
    }
    static let movementKinds: Set<BankMessageKind> = Set(BankMessageKind.allCases).subtracting([.declined, .unknown, .statement, .otp, .marketing])

    /// The fresh reading, made exactly as the intake made it (tracked wallets and the account's own currency included).
    @MainActor static func freshReading(of message: BankMessage, context: ModelContext, home: String, lookups: BankLookups) throws -> ParsedBankMessage {
        let zone = try TimeZone(identifier: "Asia/Riyadh") ?? PrayerRepository(context: context).place(at: message.receivedAt).timeZone
        let wallets = try context.fetch(FetchDescriptor<Account>()).filter {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.ownership == "mine" && $0.tracked && ["wallet", "savings"].contains($0.kind)
        }.flatMap { [$0.name, $0.bank] }
        let arrivalKnown = message.receivedAtSource != "batch"
        return BankMessageParser.parse(message.text, timeZone: zone, homeCurrency: home, receivedAt: message.receivedAt, sender: message.sender,
            trackedWallets: wallets, arrivalKnown: arrivalKnown,
            accountCurrency: { lookups.balanceAccount(MoneyParsedFields($0), sender: message.sender)?.currency })
    }

    /// One draft against its own message. A manual movement (no message) is always `.matched`: it has no second source.
    @MainActor static func check(_ row: MoneyTransaction, context: ModelContext, home: String, lookups: BankLookups) -> Outcome {
        guard row.source == "bank", let messageID = row.messageID else { return .matched }
        guard let message = try? context.fetch(FetchDescriptor<BankMessage>(predicate: #Predicate { $0.id == messageID })).first(where: { $0.deletedAt == nil }),
              let fresh = try? freshReading(of: message, context: context, home: home, lookups: lookups) else { return .unchecked }
        let stored = direction(message.kind), now = direction(fresh.kind.rawValue)
        let turned = stored != nil && now != nil && stored != now
        let movement = movementKinds.contains(fresh.kind)
        let storedAndCurrentHomeMatch = FX.sameCurrency(row.homeCurrency, home)
        let explicitFinalChanged = storedAndCurrentHomeMatch && fresh.statedHomeIsFinal
            && (fresh.statedHomeMinor != row.homeAmountMinor || row.rateSource != "message")
        let messageFinalWasRemovedOrChanged = storedAndCurrentHomeMatch && row.rateSource == "message"
            && !(fresh.statedHomeIsFinal && fresh.statedHomeMinor == row.homeAmountMinor)
        let finalHomeTotalConflict = fresh.statedHomeTotalConflict
        let homeAmountNeedsReview = explicitFinalChanged || messageFinalWasRemovedOrChanged || finalHomeTotalConflict
        // A local purchase stores the printed total (price plus fee) as its amount; an older draft kept the price alone. Either reads true.
        let amountMatches = fresh.amountMinor == row.amountMinor
            || (fresh.statedHomeIsFinal && FX.sameCurrency(row.currency, row.homeCurrency) && fresh.statedHomeMinor == row.amountMinor)
        guard !amountMatches || fresh.currency != row.currency || turned || !movement || homeAmountNeedsReview else { return .matched }
        return .differs(.init(draftID: row.id, storedMinor: row.amountMinor, storedCurrency: row.currency,
            homeCurrency: row.homeCurrency,
            readMinor: movement ? fresh.amountMinor : nil, readCurrency: movement ? fresh.currency : nil, directionChanged: turned,
            homeAmountNeedsReview: homeAmountNeedsReview,
            printedHomeIsOnlyEquivalent: !finalHomeTotalConflict && homeAmountNeedsReview && !fresh.statedHomeIsFinal,
            finalHomeTotalConflict: finalHomeTotalConflict,
            conflictingFinalHomeTotals: fresh.conflictingStatedHomeTotals))
    }

    /// Every open bank draft that is not `.matched`. A draft whose check fails is listed as `.unchecked`, never left out.
    /// Throws only when the drafts themselves cannot be listed; the caller then treats every bank draft as «تعذّر الفحص».
    @MainActor public static func review(in context: ModelContext, home: String = "SAR") throws -> [UUID: Outcome] {
        let rows = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.deletedAt == nil && $0.mergedInto == nil && $0.source == "bank" && $0.reviewState != "ok" }))
        guard let lookups = try? BankLookups(context) else {
            return Dictionary(rows.filter { $0.messageID != nil }.map { ($0.id, Outcome.unchecked) }, uniquingKeysWith: { first, _ in first })
        }
        var result: [UUID: Outcome] = [:]
        for row in rows {
            let outcome = check(row, context: context, home: home, lookups: lookups)
            if outcome != .matched { result[row.id] = outcome }
        }
        return result
    }

    /// The drafts whose stored figures disagree with a fresh read (read-only).
    @MainActor public static func disagreements(in context: ModelContext, timeZone: TimeZone = .current, home: String = "SAR") throws -> [UUID: Disagreement] {
        try review(in: context, home: home).compactMapValues(\.disagreement)
    }
}
