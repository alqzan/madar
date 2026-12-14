import Foundation
import Testing
@testable import MadarMoney

struct MerchantCategoryLearningTests {
    private let cafe = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    private let child = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!

    private func sample(_ id: Int, merchant: String = "مقهى النخيل", category: UUID?, source: String? = "manual",
                        kind: String = "expense", state: String = "ok", deleted: Bool = false,
                        merged: Bool = false) -> MerchantCategoryLearning.Sample {
        .init(transactionID: UUID(uuidString: String(format: "20000000-0000-0000-0000-%012d", id))!,
              merchant: merchant, categoryID: category, categorySource: source, kind: kind,
              reviewState: state, isDeleted: deleted, isMerged: merged)
    }

    @Test func oneCategoryIsSuggestedOnlyAfterTheConfiguredConfirmedChoices() {
        let rows = [sample(1, category: cafe), sample(2, merchant: "  مقهى النخيل ", category: cafe)]
        let below = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: rows.prefix(1).map { $0 }, threshold: 2,
                                                       liveCategoryIDs: [cafe, child])
        #expect(below.suggestedCategoryID == nil)

        let reached = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: rows, threshold: 2,
                                                         liveCategoryIDs: [cafe, child])
        #expect(reached.suggestedCategoryID == cafe)
        #expect(reached.counts == [.init(categoryID: cafe, count: 2)])
    }

    @Test func differentPurchaseCategoriesRemainValidAndTwoMatureChoicesStayUnresolved() {
        let rows = [sample(1, category: cafe), sample(2, category: cafe),
                    sample(3, category: child), sample(4, category: child)]
        let result = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: rows, threshold: 2,
                                                        liveCategoryIDs: [cafe, child])
        #expect(result.suggestedCategoryID == nil)
        #expect(result.hasMultipleQualifiedCategories)
        #expect(result.counts.map(\.count) == [2, 2])
    }

    @Test func learnedRuleImportedPendingRefundDeletedAndMergedRowsNeverTeach() {
        let rows = [
            sample(1, category: cafe, source: "learned"),
            sample(2, category: cafe, source: "rule"),
            sample(3, category: cafe, state: "needsLook"),
            sample(4, category: cafe, kind: "refund"),
            sample(5, category: cafe, deleted: true),
            sample(6, category: cafe, merged: true),
            sample(7, category: nil),
            sample(8, merchant: "متجر آخر", category: cafe),
            sample(9, category: cafe, source: nil)
        ]
        let result = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: rows, threshold: 1,
                                                        liveCategoryIDs: [cafe, child])
        #expect(result.counts.isEmpty)
        #expect(result.suggestedCategoryID == nil)
    }

    @Test func removedCategoryAndLegacyMigrationChoiceNeverBecomeSuggestions() {
        let removedCategory = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
        let rows = [sample(1, category: cafe), sample(2, category: cafe),
                    sample(3, category: removedCategory), sample(4, category: removedCategory, source: "rule")]
        let index = MerchantCategoryLearning.makeIndex(samples: rows, liveCategoryIDs: [cafe, child])
        let result = index.result(for: "مقهى النخيل", threshold: 2)
        #expect(result.counts == [.init(categoryID: cafe, count: 2)])
        #expect(result.suggestedCategoryID == cafe)
    }

    @Test func precomputedIndexAnswersTypedMerchantWithoutRecentChipMembership() {
        let row = sample(20, merchant: "متجر خارج الشرائح", category: child)
        let index = MerchantCategoryLearning.makeIndex(samples: [row], liveCategoryIDs: [cafe, child])
        #expect(index.result(for: "  متجر خارج الشرائح  ", threshold: 1).suggestedCategoryID == child)
    }

    @Test func thresholdZeroTurnsLearningOffAndDuplicateRecordCannotReachThreshold() {
        let duplicate = sample(10, category: cafe)
        let disabled = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: [duplicate], threshold: 0,
                                                          liveCategoryIDs: [cafe, child])
        #expect(disabled.suggestedCategoryID == nil)

        let repeated = MerchantCategoryLearning.evaluate(merchant: "مقهى النخيل", samples: [duplicate, duplicate], threshold: 2,
                                                          liveCategoryIDs: [cafe, child])
        #expect(repeated.counts == [.init(categoryID: cafe, count: 1)])
        #expect(repeated.suggestedCategoryID == nil)
    }

    // MARK: Review 02 ٨ — the fourth clear purchase is recorded automatically after three consecutive identical manual choices.

    private let restaurants = UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
    private let grocery = UUID(uuidString: "10000000-0000-0000-0000-000000000005")!
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func bought(_ id: Int, _ category: UUID?, source: String? = "manual", minute: Int? = nil,
                        merchant: String = "مقهى النخيل", state: String = "ok") -> MerchantCategoryLearning.Sample {
        .init(transactionID: UUID(uuidString: String(format: "30000000-0000-0000-0000-%012d", id))!,
              merchant: merchant, categoryID: category, categorySource: source, kind: "expense", reviewState: state,
              eventAt: base.addingTimeInterval(Double((minute ?? id) * 60)))
    }
    private func auto(_ samples: [MerchantCategoryLearning.Sample], at minute: Int, merchant: String = "مقهى النخيل") -> UUID? {
        MerchantCategoryLearning.makeStreakIndex(samples: samples, liveCategoryIDs: [cafe, child, restaurants, grocery])
            .autoCategory(for: merchant, before: base.addingTimeInterval(Double(minute * 60)))
    }

    @Test func threeConsecutiveIdenticalManualChoicesMakeTheFourthAutomaticWhateverTheAmountOrCard() {
        #expect(MerchantCategoryLearning.autoRecordStreak == 3)
        #expect(auto([bought(1, cafe), bought(2, cafe)], at: 3) == nil, "Two choices are not enough.")
        #expect(auto([bought(1, cafe), bought(2, cafe), bought(3, cafe)], at: 4) == cafe)
        // The plan's example: restaurants, restaurants, grocery, restaurants — not three consecutive, so nothing is automatic.
        let broken = [bought(1, restaurants), bought(2, restaurants), bought(3, grocery), bought(4, restaurants)]
        #expect(auto(broken, at: 5) == nil)
    }

    @Test func aCorrectionStopsAutoRecordingAndCountsAsTheFirstOfANewStreak() {
        // Three cafés, the fourth recorded automatically, corrected to restaurants (a manual choice now).
        var rows = [bought(1, cafe), bought(2, cafe), bought(3, cafe), bought(4, restaurants)]
        #expect(auto(rows, at: 5) == nil, "The fifth asks for the category.")
        rows.append(bought(5, restaurants))
        #expect(auto(rows, at: 6) == nil, "The sixth asks for the category.")
        rows.append(bought(6, restaurants))
        #expect(auto(rows, at: 7) == restaurants, "Correction + fifth + sixth = three: the seventh is automatic.")
    }

    @Test func automaticLearnedAndRuleRowsNeitherTeachNorBreakTheStreak() {
        let rows = [bought(1, cafe), bought(2, cafe), bought(3, cafe),
                    bought(4, cafe, source: "auto"), bought(5, child, source: "learned"), bought(6, child, source: "rule"),
                    bought(7, child, state: "needsLook")]
        #expect(auto(rows, at: 8) == cafe, "The system's own records never count as a new choice.")
        let onlySystem = [bought(1, cafe, source: "auto"), bought(2, cafe, source: "auto"), bought(3, cafe, source: "learned")]
        #expect(auto(onlySystem, at: 4) == nil)
    }

    @Test func orderIsThePurchaseTimeNotTheFetchOrderAndLaterChoicesDoNotTeachAnEarlierPurchase() {
        let rows = [bought(3, cafe, minute: 3), bought(1, cafe, minute: 1), bought(4, grocery, minute: 4), bought(2, cafe, minute: 2)]
        #expect(auto(rows, at: 5) == nil, "The last three by time are café, café, grocery.")
        #expect(auto(rows.reversed(), at: 5) == nil)
        #expect(auto(rows, at: 4) == cafe, "A purchase before the grocery choice reads only the three cafés before it.")
        #expect(auto(rows, at: 3) == nil, "Only two choices precede minute 3.")
    }

    @Test func aRedeliveredRecordOtherMerchantsAndRemovedCategoriesNeverMakeAStreak() {
        let one = bought(1, cafe)
        #expect(auto([one, one, one], at: 5) == nil, "The same record three times is one choice.")
        let mixed = [bought(1, cafe), bought(2, cafe, merchant: "مقهى النخلة"), bought(3, cafe)]
        #expect(auto(mixed, at: 4) == nil, "A similar name is another merchant; nothing is merged by guessing.")
        let removed = UUID(uuidString: "10000000-0000-0000-0000-000000000009")!
        #expect(auto([bought(1, removed), bought(2, removed), bought(3, removed)], at: 4) == nil)
        #expect(auto([bought(1, cafe), bought(2, cafe), bought(3, cafe)], at: 4, merchant: "  مقهى النخيل ") == cafe)
    }
}
