import Foundation

/// A transaction's explicit manual category choice is the only evidence used to learn a merchant preference.
/// The result is a suggestion; the caller keeps every purchase editable.
public enum MerchantCategoryLearning {
    public struct Sample: Equatable, Sendable {
        public let transactionID: UUID
        public let merchant: String?
        public let categoryID: UUID?
        public let categorySource: String?
        public let kind: String
        public let reviewState: String
        public let isDeleted: Bool
        public let isMerged: Bool
        /// The purchase time; only the automatic-recording streak reads it (review 02 ٨). Without it a sample never joins a streak.
        public let eventAt: Date?

        public init(transactionID: UUID, merchant: String?, categoryID: UUID?, categorySource: String?,
                    kind: String, reviewState: String, isDeleted: Bool = false, isMerged: Bool = false, eventAt: Date? = nil) {
            self.transactionID = transactionID
            self.merchant = merchant
            self.categoryID = categoryID
            self.categorySource = categorySource
            self.kind = kind
            self.reviewState = reviewState
            self.isDeleted = isDeleted
            self.isMerged = isMerged
            self.eventAt = eventAt
        }
        /// An explicit, confirmed manual choice of a live category for a purchase: the only evidence that teaches.
        fileprivate func teaches(_ liveCategoryIDs: Set<UUID>) -> Bool {
            !isDeleted && !isMerged && kind == "expense" && reviewState == "ok" && categorySource == "manual"
                && categoryID.map(liveCategoryIDs.contains) == true
        }
    }

    public struct CategoryCount: Equatable, Sendable {
        public let categoryID: UUID
        public let count: Int
    }

    public struct Result: Equatable, Sendable {
        public let counts: [CategoryCount]
        /// Set only when exactly one live category has reached the requested threshold.
        public let suggestedCategoryID: UUID?
        public var hasMultipleQualifiedCategories: Bool { counts.filter { $0.count >= threshold }.count > 1 }
        fileprivate let threshold: Int
    }

    /// A precomputed, normalized lookup keeps suggestions available for typed merchants too, without rescanning every
    /// historical transaction on each keystroke or limiting learning to the visible recent-merchant chips.
    public struct Index: Sendable {
        private let countsByMerchant: [String: [CategoryCount]]

        fileprivate init(countsByMerchant: [String: [CategoryCount]]) {
            self.countsByMerchant = countsByMerchant
        }

        public func result(for merchant: String, threshold: Int) -> Result {
            let key = MerchantKey.key(merchant)
            guard threshold > 0, !key.isEmpty, let counts = countsByMerchant[key] else {
                return .init(counts: [], suggestedCategoryID: nil, threshold: threshold)
            }
            let qualified = counts.filter { $0.count >= threshold }
            return .init(counts: counts, suggestedCategoryID: qualified.count == 1 ? qualified[0].categoryID : nil,
                         threshold: threshold)
        }

        public static let empty = Index(countsByMerchant: [:])
    }

    public static func makeIndex(samples: [Sample], liveCategoryIDs: Set<UUID>) -> Index {
        var seenByMerchant: [String: Set<UUID>] = [:]
        var countsByMerchant: [String: [UUID: Int]] = [:]

        for sample in samples {
            guard sample.teaches(liveCategoryIDs), let categoryID = sample.categoryID, let merchant = sample.merchant else { continue }
            let key = MerchantKey.key(merchant)
            guard !key.isEmpty, seenByMerchant[key, default: []].insert(sample.transactionID).inserted else { continue }
            countsByMerchant[key, default: [:]][categoryID, default: 0] += 1
        }

        let normalizedCounts = countsByMerchant.mapValues { counts in
            counts.map { CategoryCount(categoryID: $0.key, count: $0.value) }
                .sorted { left, right in
                    if left.count != right.count { return left.count > right.count }
                    return left.categoryID.uuidString < right.categoryID.uuidString
                }
        }
        return Index(countsByMerchant: normalizedCounts)
    }

    public static func evaluate(merchant: String, samples: [Sample], threshold: Int,
                                liveCategoryIDs: Set<UUID>) -> Result {
        makeIndex(samples: samples, liveCategoryIDs: liveCategoryIDs).result(for: merchant, threshold: threshold)
    }

    // MARK: Automatic recording (review 02 ٨)

    /// Fixed, independent of `mal.merchantLearnAfter` (which only governs suggestions).
    public static let autoRecordStreak = 3

    /// The owner's manual choices per merchant, in purchase-time order (ties by transaction id), so the answer never depends on fetch order.
    /// The system's own records (automatic, learned, rule), drafts and removed categories neither teach nor break a streak.
    public struct StreakIndex: Sendable {
        private let choicesByMerchant: [String: [(at: Date, category: UUID)]]
        fileprivate init(choicesByMerchant: [String: [(at: Date, category: UUID)]]) { self.choicesByMerchant = choicesByMerchant }

        /// The category of the last `autoRecordStreak` manual choices made for purchases before `before`, when they are all the same.
        /// A correction is a manual choice, so it breaks the old streak and is the first of a new one.
        public func autoCategory(for merchant: String, before: Date) -> UUID? {
            let key = MerchantKey.key(merchant)
            guard !key.isEmpty, let choices = choicesByMerchant[key] else { return nil }
            let earlier = choices.prefix { $0.at < before }.suffix(MerchantCategoryLearning.autoRecordStreak)
            guard earlier.count == MerchantCategoryLearning.autoRecordStreak, let first = earlier.first?.category,
                  earlier.allSatisfy({ $0.category == first }) else { return nil }
            return first
        }

        public static let empty = StreakIndex(choicesByMerchant: [:])
    }

    public static func makeStreakIndex(samples: [Sample], liveCategoryIDs: Set<UUID>) -> StreakIndex {
        var seen: Set<UUID> = []
        var rows: [String: [(at: Date, id: UUID, category: UUID)]] = [:]
        for sample in samples {
            guard sample.teaches(liveCategoryIDs), let category = sample.categoryID, let at = sample.eventAt,
                  let merchant = sample.merchant, seen.insert(sample.transactionID).inserted else { continue }
            let key = MerchantKey.key(merchant)
            guard !key.isEmpty else { continue }
            rows[key, default: []].append((at, sample.transactionID, category))
        }
        return StreakIndex(choicesByMerchant: rows.mapValues { list in
            list.sorted { $0.at != $1.at ? $0.at < $1.at : $0.id.uuidString < $1.id.uuidString }.map { ($0.at, $0.category) }
        })
    }
}
