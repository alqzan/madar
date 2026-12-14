import Testing
@testable import MadarMoney

/// Review 02 ١١ «أقدر أفسّر كل رقم». Expected values are worked by hand from the plan's own examples, not read from the code.
struct NumberExplanationTests {
    @Test func aCompleteShortMonthIsComparedWithTheFirstDaysOfALongerOneOnly() {
        // Plan: January 100 over its first 28 days and 900 over its last three; February (28 days, complete) 100.
        let january = Array(repeating: 0, count: 27) + [10_000] + [300_00, 300_00, 300_00]
        let february = AnalysisEngine.likeForLike(currentMinor: 10_000, elapsedDays: 28, running: false, previousDaysMinor: january)
        #expect(february == .init(window: .firstDays(28), percent: 0), "100 against January's first 28 days (100): no change, never −90٪")
        // A complete month against a previous one of the same length is the whole period.
        let full = AnalysisEngine.likeForLike(currentMinor: 15_000, elapsedDays: 30, running: false, previousDaysMinor: Array(repeating: 500, count: 30))
        #expect(full == .init(window: .wholePeriod, percent: 0))
        // A running period compares the same elapsed days.
        let running = AnalysisEngine.likeForLike(currentMinor: 8_000, elapsedDays: 4, running: true, previousDaysMinor: [2_500, 2_500, 2_500, 2_500, 9_999])
        #expect(running == .init(window: .sameElapsedDays, percent: -20), "(8,000 − 10,000) ÷ 10,000")
        // March (31 days) against February (28): there is no period of the same length, and it says so.
        let march = AnalysisEngine.likeForLike(currentMinor: 10_000, elapsedDays: 31, running: false, previousDaysMinor: Array(repeating: 100, count: 28))
        #expect(march == .init(window: .unavailable, percent: nil))
        // Nothing spent in the earlier days: a like-for-like window, but no percent against zero.
        let empty = AnalysisEngine.likeForLike(currentMinor: 5_000, elapsedDays: 7, running: true, previousDaysMinor: Array(repeating: 0, count: 7))
        #expect(empty == .init(window: .sameElapsedDays, percent: nil))
    }

    @Test func aRefundCountsUnderItsPurchaseMerchantSoTheNetIsOnePurchase() {
        // Plan: 100 at «متجر الساحل», 40 back through a payment intermediary, then the other 60 in another month.
        let partly = AnalysisEngine.merchantTotals([
            .init(merchant: "متجر الساحل", purchaseMerchant: nil, chargeMinor: 10_000),
            .init(merchant: "بوابة دفع", purchaseMerchant: "متجر الساحل", chargeMinor: -4_000, isLinkedRefund: true)
        ])
        #expect(partly == [.init(name: "متجر الساحل", amountMinor: 6_000, count: 1)], "One purchase, net 60; the intermediary is not a merchant of its own")
        let fully = AnalysisEngine.merchantTotals([
            .init(merchant: "متجر الساحل", purchaseMerchant: nil, chargeMinor: 10_000),
            .init(merchant: "بوابة دفع", purchaseMerchant: "متجر الساحل", chargeMinor: -4_000, isLinkedRefund: true),
            .init(merchant: "بوابة دفع", purchaseMerchant: "متجر الساحل", chargeMinor: -6_000, isLinkedRefund: true)
        ])
        #expect(fully.isEmpty, "Net zero after the full refund: not a top merchant")
        let missingOriginal = AnalysisEngine.merchantTotals([
            .init(merchant: "بوابة دفع", purchaseMerchant: nil, chargeMinor: 5_000),
            .init(merchant: "بوابة دفع", purchaseMerchant: nil, chargeMinor: -4_000, isLinkedRefund: true)
        ])
        #expect(missingOriginal == [.init(name: "بوابة دفع", amountMinor: 5_000, count: 1)],
                "A linked refund with an unknown purchase merchant must not reduce an unrelated purchase at the intermediary.")
        // An unlinked refund stays with its own name and, being negative, is not listed; order is amount then name.
        let mixed = AnalysisEngine.merchantTotals([
            .init(merchant: "ب", purchaseMerchant: nil, chargeMinor: 2_000), .init(merchant: "أ", purchaseMerchant: nil, chargeMinor: 2_000),
            .init(merchant: "ج", purchaseMerchant: nil, chargeMinor: 5_000), .init(merchant: "د", purchaseMerchant: nil, chargeMinor: -1_000),
            .init(merchant: nil, purchaseMerchant: nil, chargeMinor: 9_000)
        ])
        #expect(mixed == [.init(name: "ج", amountMinor: 5_000, count: 1), .init(name: "أ", amountMinor: 2_000, count: 1), .init(name: "ب", amountMinor: 2_000, count: 1)])
    }

    @Test func theStampReceiptNamesALimitOnlyWhenOneIsInForce() {
        // A cancelled limit (none) and no limit at all: the movement leaves the category's spending, not a limit.
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: CategoryLimitMode.none, amountMinor: 10_000, refundedMinor: 0) == .categorySpend(10_000))
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: nil, amountMinor: 10_000, refundedMinor: 0) == .categorySpend(10_000))
        // Fixed and percent limits are in force; a fixed 0 is a real limit (L05).
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: .fixed(limitMinor: 30_000), amountMinor: 10_000, refundedMinor: 0) == .limit(10_000))
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: .percent(basisPoints: 1_000, base: .income), amountMinor: 10_000, refundedMinor: 0) == .limit(10_000))
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: .fixed(limitMinor: 0), amountMinor: 10_000, refundedMinor: 0) == .limit(10_000))
        // Partly refunded: 100 − 40 leaves 60.
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: .fixed(limitMinor: 30_000), amountMinor: 10_000, refundedMinor: 4_000) == .limit(6_000))
        // No category, or fully refunded: no category line at all.
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: false, mode: .fixed(limitMinor: 30_000), amountMinor: 10_000, refundedMinor: 0) == nil)
        #expect(LimitEngine.exclusionCategoryEffect(hasCategory: true, mode: .fixed(limitMinor: 30_000), amountMinor: 10_000, refundedMinor: 10_000) == nil)
    }
}
