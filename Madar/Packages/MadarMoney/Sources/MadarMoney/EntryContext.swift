import Foundation

/// Review 02 ١٠: a foreign draft without any rate stores `homeAmountMinor = 0`, which means «not known yet», never «zero».
/// Every reader asks this one definition instead of reading the stored figure directly.
public enum HomeAmount {
    /// The home-currency figure when it is known; nil for a foreign amount that has no rate (and so no home figure) yet.
    public static func known(amountMinor: Int, currency: String, homeCurrency: String, homeAmountMinor: Int, rate: String?) -> Int? {
        if currency == homeCurrency { return homeAmountMinor > 0 ? homeAmountMinor : amountMinor }
        guard rate != nil, homeAmountMinor > 0 else { return nil }
        return homeAmountMinor
    }
}

extension ExpenseEntry {
    /// What «سجّل مصروفًا» knows at the purchase time it shows (review 02 ٩: the purchase date, not the moment the sheet opened).
    public struct Context: Equatable, Sendable {
        public var homeCurrency: String
        public var tripCurrency: String?
        public var tripRate: String?
        /// The journey envelope a trip purchase is charged to, nil outside a trip.
        public var tripEnvelopeID: UUID?
        public init(homeCurrency: String, tripCurrency: String? = nil, tripRate: String? = nil, tripEnvelopeID: UUID? = nil) {
            self.homeCurrency = homeCurrency; self.tripCurrency = tripCurrency; self.tripRate = tripRate; self.tripEnvelopeID = tripEnvelopeID
        }
        /// The currencies an amount can be written in at this time.
        public var currencies: [String] { [tripCurrency, homeCurrency].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    }
    /// The sheet's choices carried from one purchase time to another.
    public struct Choices: Equatable, Sendable {
        /// The currency the typed amount was written in; nil when nothing is typed.
        public var amountCurrency: String?
        /// The amount is in the trip's currency (the sheet's picker).
        public var foreign: Bool
        public var share: Share
        public var envelopeID: UUID?
        /// False when the typed amount was written in a currency this time no longer offers: it is cleared, never re-read as another currency.
        public var amountKept = true
        public init(amountCurrency: String?, foreign: Bool, share: Share, envelopeID: UUID?) {
            self.amountCurrency = amountCurrency; self.foreign = foreign; self.share = share; self.envelopeID = envelopeID
        }
    }
    /// One step from the old time's context to the new one: compatible choices stay, the trip envelope follows the trip, and an amount
    /// written in a currency that is no longer offered is dropped (50 riyals never become 50 of another currency, and the reverse).
    public static func carry(_ choices: Choices, from old: Context, to new: Context) -> Choices {
        var next = choices
        if let written = choices.amountCurrency {
            if written == new.tripCurrency && written != new.homeCurrency { next.foreign = true }
            else if written == new.homeCurrency { next.foreign = false }
            else { next.amountKept = false; next.amountCurrency = nil; next.foreign = new.tripCurrency != nil }
        } else if new.tripCurrency == nil { next.foreign = false }
        else if old.tripCurrency == nil { next.foreign = true }
        if let trip = new.tripEnvelopeID {
            next.envelopeID = trip; next.share = .envelope
        } else if let oldTrip = old.tripEnvelopeID, choices.envelopeID == oldTrip {
            next.envelopeID = nil; next.share = .daily
        }
        return next
    }
}
