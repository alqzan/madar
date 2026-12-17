import XCTest
@testable import MadarMoney

/// Hidden problems 9, 10 and 17-28 (bank messages). Expected values come from the owner's list, not from the code.
final class HiddenProblemsBankTests: XCTestCase {
    private let riyadh = TimeZone(identifier: "Asia/Riyadh")!
    func testBareRiyalFromAQatariBankWaitsForTheOwnersChoice() {
        let qatari = BankMessageParser.parse("شراء بطاقة *1234\n100.00 ريال\nلدى: متجر الدوحة\n2026-10-16 10:20", timeZone: riyadh, sender: "QNB")
        XCTAssertNil(qatari.currency); XCTAssertEqual(qatari.amountMinor, 10000); XCTAssertTrue(qatari.currencyAsk)
        let saudi = BankMessageParser.parse("شراء بطاقة *1234\n100.00 ريال\nلدى: متجر\n2026-10-16 10:20", timeZone: riyadh, sender: "Bank")
        XCTAssertEqual(saudi.currency, "SAR"); XCTAssertFalse(saudi.currencyAsk)
        let explicit = BankMessageParser.parse("شراء QNB بطاقة *1234\n100.00 ر.ق\n2026-10-16 10:20", timeZone: riyadh, sender: "QNB")
        XCTAssertEqual(explicit.currency, "QAR")
    }
    func testATimelessPastedTextIsPossiblyThereHoweverOldTheStoredCopyIs() {
        let old = Date(timeIntervalSince1970: 1_700_000_000), now = old.addingTimeInterval(30 * 86_400)
        let stored = BankDedupe.Stored(key: .init(fingerprint: "f", occurrence: 1), at: old)
        let placement = BankDedupe.bulk([.init(fingerprint: "f", hasOwnTime: false, at: now)], existing: [stored])
        XCTAssertEqual(placement, [.mayExist(occurrence: 2)])
    }
    func testARefundThatMentionsSadadIsARefund() {
        let parsed = BankMessageParser.parse("استرداد مبلغ سداد فاتورة\n85.00 SAR\nبطاقة *1234\n2026-10-16 10:20", timeZone: riyadh)
        XCTAssertEqual(parsed.kind, .refund)
    }
    func testATransferFeeIsRead() {
        let parsed = BankMessageParser.parse("حوالة صادرة\nالمبلغ: 500.00 SAR\nرسوم التحويل 5 ريال\n2026-10-16 10:20", timeZone: riyadh)
        XCTAssertEqual(parsed.feeMinor, 500)
    }
}

final class ForeignFeeTests: XCTestCase {
    func testAFeePrintedInDollarsIsNotReadAsRiyals() {
        let text = "شراء عبر الانترنت\nمبلغ: 50 USD\nلدى: AMAZON\nرسوم: 2 USD\nبطاقة: 1234"
        let parsed = BankMessageParser.parse(text, timeZone: TimeZone(identifier: "Asia/Riyadh")!, sender: "SNB")
        XCTAssertNil(parsed.feeMinor)
    }
    func testARiyalFeeIsStillRead() {
        let text = "شراء\nمبلغ: 50 SAR\nلدى: STORE\nرسوم: 2 SAR\nبطاقة: 1234"
        let parsed = BankMessageParser.parse(text, timeZone: TimeZone(identifier: "Asia/Riyadh")!, sender: "SNB")
        XCTAssertEqual(parsed.feeMinor, 200)
    }
}
