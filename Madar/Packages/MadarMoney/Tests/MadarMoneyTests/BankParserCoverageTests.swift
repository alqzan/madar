import Foundation
import Testing
@testable import MadarMoney

/// Dec 2026 coverage table for the message lifecycle (recovery plan «ابدأ هنا» 2–3). One synthetic template per row, Arabic, English
/// and mixed; each row states the kind, amount, currency and what must NOT be recorded. Expected values are written from the plan.
struct BankParserCoverageTests {
    struct Row { var name: String; var text: String; var kind: BankMessageKind; var minor: Int?; var currency: String?; var last4: String? = nil }
    private func parse(_ text: String) -> ParsedBankMessage {
        BankMessageParser.parse(text, timeZone: TimeZone(identifier: "Asia/Qatar")!, homeCurrency: "SAR")
    }

    private let rows: [Row] = [
        .init(name: "local purchase, Arabic", text: "شراء مدى\nبطاقة *3317\nمبلغ: 18.50 SAR\nلدى: مقهى الميناء\nالرصيد: 900.00 SAR", kind: .purchase, minor: 1850, currency: "SAR", last4: "3317"),
        .init(name: "local purchase, English", text: "Purchase\nCard *3317\nAmount: SAR 18.50\nAt: PORT CAFE\nBalance: SAR 900.00", kind: .purchase, minor: 1850, currency: "SAR", last4: "3317"),
        .init(name: "international purchase", text: "شراء عبر الإنترنت\nبطاقة *3317\nمبلغ: 25.00 USD\nلدى: ONLINE SHOP\nالرصيد: 900.00 SAR", kind: .purchase, minor: 2500, currency: "USD", last4: "3317"),
        .init(name: "Qatari purchase with equivalent", text: "شراء 25 QAR بما يعادل 25.75 SAR\nبطاقة *3317\nلدى: مقهى الميناء", kind: .purchase, minor: 2500, currency: "QAR", last4: "3317"),
        .init(name: "ATM withdrawal", text: "سحب نقدي\nبطاقة *3317\nمبلغ: 500.00 SAR\nمن: ATM CENTRAL\nالرصيد: 400.00 SAR", kind: .withdrawal, minor: 50_000, currency: "SAR", last4: "3317"),
        .init(name: "incoming transfer", text: "حوالة واردة\nمبلغ: 1,200.00 SAR\nمن: اسم تجريبي\nالى حساب: *4455", kind: .transferIn, minor: 120_000, currency: "SAR"),
        .init(name: "outgoing transfer", text: "حوالة صادرة\nمبلغ: 300.00 SAR\nالى: اسم تجريبي\nمن حساب: *4455", kind: .transferOut, minor: 30_000, currency: "SAR"),
        .init(name: "salary", text: "تم ايداع الراتب\nمبلغ: 9,000.00 SAR\nمن: شركة وهمية\nالى حساب: *4455", kind: .salary, minor: 900_000, currency: "SAR"),
        .init(name: "full refund", text: "استرجاع مبلغ\nبطاقة *3317\nمبلغ: 18.50 SAR\nمن: مقهى الميناء", kind: .refund, minor: 1850, currency: "SAR", last4: "3317"),
        .init(name: "reversal", text: "عكس عملية\nبطاقة *3317\nمبلغ: 18.50 SAR\nلدى: مقهى الميناء", kind: .reversal, minor: 1850, currency: "SAR", last4: "3317"),
        .init(name: "cashback", text: "استرداد نقدي\nبطاقة *3317\nمبلغ: 2.30 SAR", kind: .cashback, minor: 230, currency: "SAR", last4: "3317"),
        .init(name: "bill payment", text: "سداد فاتورة\nالمفوتر: شركة الكهرباء\nمبلغ: 210.00 SAR\nمن حساب: *4455", kind: .billPayment, minor: 21_000, currency: "SAR"),
        .init(name: "fee", text: "رسوم\nبطاقة *3317\nمبلغ: 5.00 SAR", kind: .fee, minor: 500, currency: "SAR", last4: "3317"),
        .init(name: "declined has no amount recorded as expense", text: "تم رفض العملية\nبطاقة *3317\nمبلغ: 18.50 SAR\nالسبب: رصيد غير كاف", kind: .declined, minor: 1850, currency: "SAR", last4: "3317"),
        .init(name: "statement", text: "كشف حساب البطاقة *8844\nالمبلغ المستحق: 500.00 SAR\nالحد الأدنى: 25.00 SAR\nتاريخ الاستحقاق: 2026-12-25", kind: .statement, minor: nil, currency: "SAR", last4: "8844"),
    ]

    @Test func everyLifecycleTemplateReadsItsKindAmountAndCurrency() {
        for row in rows {
            let parsed = parse(row.text)
            #expect(parsed.kind == row.kind, "\(row.name): kind \(parsed.kind)")
            #expect(parsed.amountMinor == row.minor, "\(row.name): amount \(String(describing: parsed.amountMinor))")
            #expect(parsed.currency == row.currency, "\(row.name): currency \(String(describing: parsed.currency))")
            if let tail = row.last4 { #expect(parsed.last4 == tail, "\(row.name): tail \(String(describing: parsed.last4))") }
        }
    }

    @Test func messagesThatMoveNoMoneyNeverBecomeAMovement() {
        let counterExamples = [
            "رمز التحقق 123456 لا تشاركه مع أحد",
            "Your verification code is 482913. Do not share it.",
            "عرض خاص! خصم 20% على مشترياتك حتى نهاية الشهر https://example.com/offer",
            "رصيدك الحالي 900.00 SAR",
            "امسح رمز QR للدفع",
        ]
        for text in counterExamples {
            let parsed = parse(text)
            #expect(BankIntake.decision(parsed.kind) != .record || parsed.amountMinor == nil, "«\(text)» became \(parsed.kind) \(String(describing: parsed.amountMinor))")
            #expect(parsed.amountMinor == nil, "«\(text)» read an amount: \(String(describing: parsed.amountMinor))")
        }
    }

    @Test func theSameEventFromBankAndWalletIsNearDuplicateButTwoRealPurchasesStayTwo() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let bank = BankDedupe.Movement(accountKey: "card:3317", amountMinor: 1850, merchant: "Port Cafe", at: at, fingerprint: "bank-text")
        let wallet = BankDedupe.Movement(accountKey: "card:3317", amountMinor: 1850, merchant: "Port Cafe", at: at.addingTimeInterval(60), fingerprint: "wallet-text")
        #expect(BankDedupe.nearDuplicate(wallet, among: [bank]))
        let later = BankDedupe.Movement(accountKey: "card:3317", amountMinor: 1850, merchant: "Port Cafe", at: at.addingTimeInterval(7200), fingerprint: "later-text")
        #expect(!BankDedupe.nearDuplicate(later, among: [bank]), "two real purchases hours apart stay two")
        let different = BankDedupe.Movement(accountKey: "card:3317", amountMinor: 1900, merchant: "Port Cafe", at: at.addingTimeInterval(60), fingerprint: "other-text")
        #expect(!BankDedupe.nearDuplicate(different, among: [bank]), "another amount is another purchase")
    }
}
