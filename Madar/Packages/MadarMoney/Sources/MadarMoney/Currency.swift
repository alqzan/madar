import Foundation

/// F04: pinned ISO 4217 minor-unit facts from SIX List One (publication 2026-09-17).
public struct CurrencyExponents: Sendable {
    public var exponents: [String: Int]
    public init(_ exponents: [String: Int]) { self.exponents = exponents }
    /// Bundled facts only; no network request or exchange rate is implied by this table.
    public static let specified: CurrencyExponents = {
        guard let url = Bundle.module.url(forResource: "currency-minor-units", withExtension: "json"),
              let data = try? Data(contentsOf: url), let table = try? JSONDecoder().decode([String: Int].self, from: data) else {
            preconditionFailure("Missing pinned ISO currency table")
        }
        return .init(table)
    }()
    /// ISO currency codes are case-insensitive; normalize caller input before looking up minor units.
    public func exponent(_ code: String) -> Int? { exponents[FX.normalizedCode(code)] }
}

public enum FXError: Error, Equatable { case unknownCurrency(String), invalidRate(String), amountOverflow }

public enum FX {
    public static func normalizedCode(_ code: String) -> String { code.uppercased() }

    /// ISO currency codes are case-insensitive for identity comparisons.
    public static func sameCurrency(_ left: String, _ right: String) -> Bool {
        normalizedCode(left) == normalizedCode(right)
    }

    /// A rate is a canonical decimal string (ASCII digits, "." separator), > 0, ≤ 12 fraction digits (§11 FX rate).
    public static func parseRate(_ text: String) throws -> Decimal {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }),
              parts.count == 1 || parts[1].count <= 12,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { throw FXError.invalidRate(text) }
        return value
    }

    /// homeAmountMinor = round_half_away_from_zero(amountMinor × rate × 10^(homeExp − exp)); computed once at write and stored.
    public static func homeAmount(amountMinor: Int, currency: String, rate: String, home: String = "SAR", exponents: CurrencyExponents = .specified) throws -> Int {
        guard let exp = exponents.exponent(currency) else { throw FXError.unknownCurrency(currency) }
        guard let homeExp = exponents.exponent(home) else { throw FXError.unknownCurrency(home) }
        if sameCurrency(currency, home) { return amountMinor }
        var value = Decimal(amountMinor) * (try parseRate(rate))
        let shift = homeExp - exp
        if shift >= 0 { for _ in 0..<shift { value *= 10 } } else { for _ in 0..<(-shift) { value /= 10 } }
        var rounded = Decimal(), source = value
        // .plain rounds a tie away from zero.
        NSDecimalRound(&rounded, &source, 0, .plain)
        guard !rounded.isNaN, rounded <= Decimal(Int.max), rounded >= Decimal(Int.min) else { throw FXError.amountOverflow }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    /// The bank's exact home amount wins; the saved ratio is for linked partial refunds and provenance.
    public static func impliedRate(amountMinor: Int, currency: String, homeMinor: Int, home: String, exponents: CurrencyExponents = .specified) throws -> String {
        guard amountMinor > 0, homeMinor > 0, let foreignExp = exponents.exponent(currency), let homeExp = exponents.exponent(home) else { throw FXError.invalidRate("") }
        var value = Decimal(homeMinor) / Decimal(amountMinor)
        let shift = foreignExp - homeExp
        if shift >= 0 { for _ in 0..<shift { value *= 10 } } else { for _ in 0..<(-shift) { value /= 10 } }
        var rounded = Decimal(); NSDecimalRound(&rounded, &value, 12, .plain)
        let raw = NSDecimalNumber(decimal: rounded).stringValue
        _ = try parseRate(raw); return raw
    }
    /// A refund linked to its original uses the original rateAtTime, unless its own message states the home amount;
    /// a full refund returns the original home amount exactly.
    /// Partial refunds that together complete the original return its home amount exactly: the completing one gets
    /// home − Σ earlier refunds' home amounts, so no halala drifts.
    public static func refundHomeAmount(refundMinor: Int, original: (amountMinor: Int, homeAmountMinor: Int, currency: String, rate: String?),
                                        priorRefundsMinor: Int = 0, priorRefundsHomeMinor: Int = 0,
                                        statedHomeMinor: Int? = nil, home: String = "SAR", exponents: CurrencyExponents = .specified) throws -> Int {
        if let statedHomeMinor { return statedHomeMinor }
        if refundMinor + priorRefundsMinor == original.amountMinor { return original.homeAmountMinor - priorRefundsHomeMinor }
        guard let rate = original.rate else { return refundMinor }
        return try homeAmount(amountMinor: refundMinor, currency: original.currency, rate: rate, home: home, exponents: exponents)
    }
}
