import Foundation
/// «التحليل» (§7.5 «التقرير المخطوط»، M5-V14): comparisons derived from readings that already exist. Nothing here is stored.
public enum AnalysisEngine {
    /// Signed whole-percent change from `previousMinor` to `currentMinor`, rounded half away from zero.
    /// nil when there is nothing honest to compare against (no spending in the earlier period): never «٠٪».
    public static func percentChange(currentMinor: Int, previousMinor: Int) -> Int? {
        guard previousMinor > 0 else { return nil }
        return roundedDivision((currentMinor - previousMinor) * 100, by: previousMinor)
    }

    /// Review 02 ١١: which days of the earlier period a comparison used, so its label says exactly that.
    public enum ComparisonWindow: Equatable, Sendable {
        /// A running period against the same number of first days of the earlier one («عن الأيام نفسها من …»).
        case sameElapsedDays
        /// Two complete periods of the same length («عن يناير»).
        case wholePeriod
        /// A complete period against the first N days of a longer earlier one («مقارنة بأول ٢٨ يومًا من يناير»).
        case firstDays(Int)
        /// The earlier period is shorter than the days to compare: no like-for-like comparison exists.
        case unavailable
    }
    public struct LikeForLike: Equatable, Sendable {
        public var window: ComparisonWindow
        /// nil when unavailable or when nothing was spent in the earlier days (never «٠٪» against zero).
        public var percent: Int?
        public init(window: ComparisonWindow, percent: Int?) { self.window = window; self.percent = percent }
    }
    /// Like for like: the earlier period's first `elapsedDays` days (`previousDaysMinor`, one figure per day in order) against
    /// this period's `elapsedDays` days. An earlier period with fewer days than that has no honest comparison.
    public static func likeForLike(currentMinor: Int, elapsedDays: Int, running: Bool, previousDaysMinor: [Int]) -> LikeForLike {
        guard elapsedDays > 0, previousDaysMinor.count >= elapsedDays else { return .init(window: .unavailable, percent: nil) }
        let window: ComparisonWindow = running ? .sameElapsedDays : previousDaysMinor.count == elapsedDays ? .wholePeriod : .firstDays(elapsedDays)
        return .init(window: window, percent: percentChange(currentMinor: currentMinor, previousMinor: previousDaysMinor.prefix(elapsedDays).reduce(0, +)))
    }

    /// One charge toward «أكثر التجار»: a refund linked to its purchase names the purchase's merchant in `purchaseMerchant`.
    public struct MerchantCharge: Equatable, Sendable {
        public var merchant: String?
        public var purchaseMerchant: String?
        public var isLinkedRefund: Bool
        public var chargeMinor: Int
        public init(merchant: String?, purchaseMerchant: String?, chargeMinor: Int, isLinkedRefund: Bool = false) {
            self.merchant = merchant; self.purchaseMerchant = purchaseMerchant; self.chargeMinor = chargeMinor; self.isLinkedRefund = isLinkedRefund
        }
    }
    public struct MerchantTotal: Equatable, Sendable {
        public var name: String
        public var amountMinor: Int
        /// Purchases (positive charges); a refund never adds an operation.
        public var count: Int
        public init(name: String, amountMinor: Int, count: Int) { self.name = name; self.amountMinor = amountMinor; self.count = count }
    }
    /// Review 02 ١١: a refund nets against its purchase's merchant (a payment intermediary's name stays in the refund's own details).
    /// Only merchants with a positive net are listed, largest first, then by name.
    public static func merchantTotals(_ charges: [MerchantCharge]) -> [MerchantTotal] {
        var totals: [String: (amount: Int, count: Int)] = [:]
        for charge in charges where charge.chargeMinor != 0 {
            let candidate = charge.isLinkedRefund ? charge.purchaseMerchant : charge.merchant
            guard let name = candidate else { continue }
            totals[name, default: (0, 0)].amount += charge.chargeMinor
            if charge.chargeMinor > 0 { totals[name, default: (0, 0)].count += 1 }
        }
        return totals.filter { $0.value.amount > 0 }.map { MerchantTotal(name: $0.key, amountMinor: $0.value.amount, count: $0.value.count) }
            .sorted { $0.amountMinor == $1.amountMinor ? $0.name < $1.name : $0.amountMinor > $1.amountMinor }
    }

    /// One charge of one merchant over all time, for the merchant page.
    public struct MerchantOperation: Equatable, Sendable {
        public var merchant: String?
        public var purchaseMerchant: String?
        public var isLinkedRefund: Bool
        public var chargeMinor: Int
        public var at: Date
        /// The movement's own day key, so the first and last purchase never depend on a clock instant shared with another row.
        public var dayKey: String
        public init(merchant: String?, purchaseMerchant: String? = nil, chargeMinor: Int, at: Date, dayKey: String = "", isLinkedRefund: Bool = false) {
            self.merchant = merchant; self.purchaseMerchant = purchaseMerchant; self.chargeMinor = chargeMinor; self.at = at; self.dayKey = dayKey; self.isLinkedRefund = isLinkedRefund
        }
    }
    public struct MerchantSummary: Equatable, Sendable {
        public var netMinor: Int
        /// Purchases (positive charges); a refund never adds an operation.
        public var purchaseCount: Int
        /// Net divided by the purchases, only while both are positive.
        public var averageMinor: Int?
        public var firstAt: Date?
        public var lastAt: Date?
        public var firstDayKey: String?
        public var lastDayKey: String?
    }
    /// «كل عملياتك عند …»: the merchant's net (a linked refund nets under its purchase's merchant), purchase count, average and the
    /// first and last purchase. Zero charges (outside the budget, cash counted at withdrawal, no home figure) are not operations here.
    public static func merchantSummary(key: String, _ operations: [MerchantOperation]) -> MerchantSummary {
        var net = 0, count = 0, first: Date?, last: Date?, firstKey: String?, lastKey: String?
        for op in operations where op.chargeMinor != 0 {
            guard let name = op.isLinkedRefund ? op.purchaseMerchant : op.merchant else { continue }
            let own = MerchantKey.key(name).isEmpty ? name : MerchantKey.key(name)
            guard own == key else { continue }
            net += op.chargeMinor
            if op.chargeMinor > 0 {
                count += 1
                if first == nil || op.at < first! { first = op.at; firstKey = op.dayKey }
                if last == nil || op.at > last! { last = op.at; lastKey = op.dayKey }
            }
        }
        return .init(netMinor: net, purchaseCount: count, averageMinor: net > 0 && count > 0 ? roundedDivision(net, by: count) : nil, firstAt: first, lastAt: last, firstDayKey: firstKey, lastDayKey: lastKey)
    }

    /// The part of a per-cycle category limit that falls on cycle days `fromDay...throughDay` (1-based, inclusive).
    /// The limit is spread evenly over the expected cycle length, by the same rule as «المفروض حتى اليوم»
    /// (limit × elapsed ÷ length, truncated): the shares of all days add up to the limit exactly. Days past the
    /// expected length carry no share.
    public static func limitShare(limitMinor: Int, cycleLengthDays: Int, fromDay: Int, throughDay: Int) -> Int {
        let length = max(1, cycleLengthDays)
        let first = min(max(1, fromDay), length + 1), last = min(max(0, throughDay), length)
        guard last >= first else { return 0 }
        return limitMinor * last / length - limitMinor * (first - 1) / length
    }

    public struct Pace: Equatable, Sendable {
        /// Average daily spending over the days with a known result.
        public var averageSpentMinor: Int
        /// Average «يومك» over the same days.
        public var averageDailyMinor: Int
        /// What would be left of the period's dailies at its end if the average held; nil when the period is over.
        public var projectedLeftMinor: Int?
        public init(averageSpentMinor: Int, averageDailyMinor: Int, projectedLeftMinor: Int?) {
            self.averageSpentMinor = averageSpentMinor; self.averageDailyMinor = averageDailyMinor; self.projectedLeftMinor = projectedLeftMinor
        }
    }

    /// «وتيرتك»: needs at least `minimumDays` known days, so two days never pretend to be a trend.
    /// projectedLeft = (allowance − spent) × (known + remaining) ÷ known, rounded half away from zero.
    public static let minimumPaceDays = 3
    public static func pace(spentMinor: Int, allowanceMinor: Int, knownDays: Int, remainingDays: Int) -> Pace? {
        guard knownDays >= minimumPaceDays else { return nil }
        let left = allowanceMinor - spentMinor
        return Pace(averageSpentMinor: roundedDivision(spentMinor, by: knownDays), averageDailyMinor: roundedDivision(allowanceMinor, by: knownDays),
                    projectedLeftMinor: remainingDays > 0 ? roundedDivision(left * (knownDays + remainingDays), by: knownDays) : nil)
    }

    /// Integer division rounded half away from zero (Swift `/` truncates toward zero).
    public static func roundedDivision(_ value: Int, by divisor: Int) -> Int {
        precondition(divisor > 0)
        let quotient = value / divisor, remainder = value % divisor
        guard abs(remainder) * 2 >= divisor else { return quotient }
        return quotient + (value < 0 ? -1 : 1)
    }
}
