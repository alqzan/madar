import Foundation
import Testing
@testable import MadarMoney

/// 13 Dec 2026 recovery plan «أ» and «د»: reproduced failures turned into permanent tests. Every amount, name and tail is synthetic.
/// Expected values come from the written plan, never from the parser's own output.
struct MoneyParserAccuracyTests {
    private func parse(_ text: String, home: String = "SAR") -> ParsedBankMessage {
        BankMessageParser.parse(text, timeZone: TimeZone(identifier: "Asia/Qatar")!, homeCurrency: home)
    }

    // MARK: A card or account tail is never the amount

    @Test func cardTailOnItsOwnLineIsNotTheAmount() {
        let parsed = parse("شراء مدى\nبطاقة *3317\nQAR 18.50")
        #expect(parsed.amountMinor == 1850)
        #expect(parsed.currency == "QAR")
        #expect(parsed.last4 == "3317")
    }

    @Test func thirtyShapesOfOneAmountAllReadTheSame() {
        let amounts = ["QAR 18.50", "ريال قطري ١٨٫٥٠", "18.50 QAR", "١٨٫٥٠ ريال قطري", "مبلغ: QAR 18.50", "مبلغ: 18.50 QAR",
                       "ر.ق 18.50", "18.50 ر.ق", "QR 18.50", "18.50 QR"]
        let layouts: [(String) -> String] = [
            { "شراء مدى\n\($0)" },
            { "شراء مدى\nبطاقة *3317\n\($0)" },
            { "شراء مدى بطاقة *3317 \($0) " },
        ]
        var checked = 0
        for (layoutIndex, layout) in layouts.enumerated() {
            for amount in amounts {
                let text = layout(amount)
                let parsed = parse(text)
                #expect(parsed.amountMinor == 1850, "layout \(layoutIndex): «\(text)» read \(String(describing: parsed.amountMinor))")
                #expect(parsed.currency == "QAR", "layout \(layoutIndex): «\(text)» read \(String(describing: parsed.currency))")
                if layoutIndex > 0 { #expect(parsed.last4 == "3317", "layout \(layoutIndex): «\(text)» tail \(String(describing: parsed.last4))") }
                checked += 1
            }
        }
        #expect(checked == 30)
    }

    @Test func accountAndEndingTailsNeverBecomeMoney() {
        for text in ["شراء مدى بحساب 4455 مبلغ 20.00 SAR", "Purchase card ending 3317 SAR 20.00", "شراء ببطاقة:3317 SAR 20.00",
                     "شراء\nالحساب: *4455\n20.00 SAR"] {
            let parsed = parse(text)
            #expect(parsed.amountMinor == 2000, "«\(text)»")
            #expect(parsed.currency == "SAR", "«\(text)»")
        }
    }

    // MARK: QR is a currency only in a financial reading

    @Test func qrAloneIsNotACurrency() {
        // «QR» that pays or scans carries no amount: nothing to record.
        for text in ["امسح رمز QR للدفع", "رمز QR 123456 صالح لمدة دقيقة", "Scan the QR code to pay"] {
            let parsed = parse(text)
            #expect(parsed.amountMinor == nil, "«\(text)»")
        }
    }

    @Test func qrWithAnAmountInAPurchaseReadsAsQatariRiyal() {
        let parsed = parse("Purchase QR 18.00\nCard *3317")
        #expect(parsed.amountMinor == 1800)
        #expect(parsed.currency == "QAR")
    }

    @Test func saudiQrPaymentAndLiveAmountsAreNotMisread() {
        // «QR» before a number that a riyal name follows is a Saudi QR payment, not Qatari riyals.
        let qr = parse("شراء عبر QR 50 ريال")
        #expect(qr.currency == "SAR" && qr.amountMinor == 5000)
        // A Qatari message may print whole amounts.
        let qatar = parse("QNB\nشراء QR 50\nبطاقة *3317")
        #expect(qatar.currency == "QAR" && qatar.amountMinor == 5000)
    }

    @Test func roundAmountsAfterACardWordAreAmountsAndListMarksAreNotTails() {
        for (text, minor) in [("سداد بطاقة 2000 ريال", 200_000), ("شحن بطاقة 1000 ريال", 100_000), ("شراء بالبطاقة 1500 ريال", 150_000),
                              ("Purchase Card 1000 SAR", 100_000), ("شراء\n• 150 ريال", 15_000), ("شراء\n* 500 ريال", 50_000),
                              ("من حساب 1234 SAR 50.00 شراء", 5_000)] {
            #expect(parse(text).amountMinor == minor, "«\(text)» read \(String(describing: parse(text).amountMinor))")
        }
    }

    @Test func statementAmountBeforeItsLabelStillReads() {
        let parsed = parse("كشف حساب البطاقة *8844\nSAR 5,000.00 هو المبلغ المستحق")
        #expect(parsed.kind == .statement && parsed.statementDueMinor == 500_000)
        // A missing minimum never borrows the due figure.
        let noMinimum = parse("كشف حساب البطاقة *8844\nالمبلغ المستحق 500 SAR، الحد الأدنى غير متاح")
        #expect(noMinimum.statementDueMinor == 50_000 && noMinimum.minimumDueMinor == nil)
    }

    @Test func separatorMistakesAreNotGuessed() {
        // A decimal comma is not guessed: «18,50 QAR» must not become 50.00 QAR.
        let parsed = parse("شراء مدى\n18,50 QAR")
        #expect(parsed.amountMinor != 5000)
        #expect(parsed.amountMinor == nil)
    }

    // MARK: The printed home equivalent

    @Test func equivalentAfterTheAmountOnOneLineIsTheStatedHomeAmount() {
        let parsed = parse("شراء 25 QAR بما يعادل 25.75 SAR", home: "SAR")
        #expect(parsed.amountMinor == 2500)
        #expect(parsed.currency == "QAR")
        #expect(parsed.statedHomeMinor == 2575)
        #expect(parsed.statedHomeIsFinal == false)
    }

    @Test func equivalentOnItsOwnLineStillWorks() {
        let parsed = parse("شراء 25 QAR\nبما يعادل 25.75 SAR", home: "SAR")
        #expect(parsed.statedHomeMinor == 2575)
        #expect(parsed.statedHomeIsFinal == false)
    }

    @Test func onlyAnExplicitTotalDebitedLabelIsASettledHomeAmount() {
        let parsed = parse("شراء 20 USD\nإجمالي المبلغ المخصوم 74 SAR\nرسوم 2 SAR", home: "SAR")
        #expect(parsed.amountMinor == 2_000)
        #expect(parsed.currency == "USD")
        #expect(parsed.statedHomeMinor == 7_400)
        #expect(parsed.statedHomeIsFinal)

        let equivalent = parse("شراء 20 USD (74 SAR)\nرسوم 2 SAR", home: "SAR")
        #expect(equivalent.statedHomeMinor == 7_400)
        #expect(equivalent.statedHomeIsFinal == false)
    }

    @Test func pendingTotalDoesNotBorrowTheBalanceOrFeeAsItsAmount() {
        let balance = parse("شراء 20 USD\nTotal charged: pending, Balance: 900 SAR", home: "SAR")
        #expect(balance.amountMinor == 2_000 && balance.currency == "USD")
        #expect(balance.statedHomeMinor == nil && !balance.statedHomeIsFinal)

        let fee = parse("شراء 20 USD\nTotal charged: pending, Fees: 2 SAR", home: "SAR")
        #expect(fee.amountMinor == 2_000 && fee.currency == "USD")
        #expect(fee.statedHomeMinor == nil && !fee.statedHomeIsFinal)

        let limit = parse("شراء 20 USD\nTotal charged: pending, Available limit: 900 SAR", home: "SAR")
        #expect(limit.amountMinor == 2_000 && limit.currency == "USD")
        #expect(limit.statedHomeMinor == nil && !limit.statedHomeIsFinal)
        #expect(limit.availableLimitMinor == 90_000)

        let unknownField = parse("شراء 20 USD\nTotal charged: pending, Rewards: 900 SAR", home: "SAR")
        #expect(unknownField.amountMinor == 2_000 && unknownField.currency == "USD")
        #expect(unknownField.statedHomeMinor == nil && !unknownField.statedHomeIsFinal)

        let repeated = parse("شراء 20 USD\nTotal charged: pending, Available limit: 900 SAR, Total charged: 77 SAR", home: "SAR")
        #expect(repeated.amountMinor == 2_000 && repeated.currency == "USD")
        #expect(repeated.statedHomeMinor == 7_700 && repeated.statedHomeIsFinal)
    }

    @Test func conflictingExplicitFinalTotalsAreNeverResolvedByTakingTheFirst() {
        let conflict = parse("شراء 20 USD\nTotal charged: 74 SAR\nTotal amount debited: 77 SAR", home: "SAR")
        #expect(conflict.amountMinor == 2_000 && conflict.currency == "USD")
        #expect(conflict.statedHomeTotalConflict)
        #expect(conflict.conflictingStatedHomeTotals == [7_400, 7_700])
        #expect(conflict.statedHomeMinor == nil && !conflict.statedHomeIsFinal)

        let repeated = parse("شراء 20 USD\nTotal charged: 77 SAR\nTotal amount debited: 77 SAR", home: "SAR")
        #expect(!repeated.statedHomeTotalConflict)
        #expect(repeated.statedHomeMinor == 7_700 && repeated.statedHomeIsFinal)

        let totalBeforePurchaseAmount = parse("شراء مدى\nTotal charged: 74 SAR\n20 USD\nTotal amount debited: 77 SAR", home: "SAR")
        #expect(totalBeforePurchaseAmount.statedHomeTotalConflict)
        #expect(totalBeforePurchaseAmount.conflictingStatedHomeTotals == [7_400, 7_700])
        #expect(totalBeforePurchaseAmount.statedHomeMinor == nil)

        let localConflict = parse("شراء مدى\n100 SAR\nTotal charged: 102 SAR\nTotal amount debited: 103 SAR", home: "SAR")
        #expect(localConflict.currency == "SAR" && localConflict.amountMinor == 10_000)
        #expect(localConflict.statedHomeTotalConflict)
        #expect(localConflict.statedHomeMinor == nil)

        let localFinal = parse("شراء مدى\n100 SAR\nTotal amount debited: 102 SAR", home: "SAR")
        #expect(!localFinal.statedHomeTotalConflict)
        #expect(localFinal.statedHomeMinor == 10_200 && localFinal.statedHomeIsFinal)
    }

    // MARK: A statement's minimum is not its debt

    @Test func minimumDueOnTheSameLineEndsAtItsOwnName() {
        let parsed = parse("كشف حساب البطاقة *8844\nالمبلغ المستحق 500 SAR، الحد الأدنى 25 SAR")
        #expect(parsed.kind == .statement)
        #expect(parsed.statementDueMinor == 50_000)
        #expect(parsed.minimumDueMinor == 2_500)
        #expect(parsed.currency == "SAR")
    }

    @Test func minimumFirstAndArabicDigitsReadTheSame() {
        let parsed = parse("كشف حساب البطاقة *8844\nالحد الأدنى ٢٥ SAR، المبلغ المستحق ٥٠٠٫٥٠ SAR")
        #expect(parsed.statementDueMinor == 50_050)
        #expect(parsed.minimumDueMinor == 2_500)
    }

    // MARK: Currencies with other minor units and other spellings

    @Test func zeroTwoAndThreeDecimalCurrenciesKeepTheirOwnUnits() {
        #expect(parse("شراء 1,250 JPY").amountMinor == 1250)
        #expect(parse("شراء USD 12.34").amountMinor == 1234)
        #expect(parse("شراء KWD 1.250").amountMinor == 1250)
        #expect(parse("شراء 1.5 KWD").amountMinor == 1500)
        #expect(parse("شراء OMR 2.005").amountMinor == 2005)
        #expect(parse("شراء BHD 0.100").amountMinor == 100)
    }

    @Test func abbreviationsSymbolsAndNamesMapToTheirCurrency() {
        let cases: [(String, String)] = [
            ("شراء ٥٠٫٠٠ ر.ق", "QAR"), ("شراء 50.00 د.إ", "AED"), ("شراء 50.000 د.ب", "BHD"), ("شراء 50.000 د.ك", "KWD"),
            ("شراء 50.000 ر.ع", "OMR"), ("شراء 50.00 ج.م", "EGP"), ("شراء 50.00 يورو", "EUR"), ("شراء 50.00 €", "EUR"),
            ("شراء £50.00", "GBP"), ("شراء 50.00 جنيه إسترليني", "GBP"), ("شراء 50 ين ياباني", "JPY"), ("شراء 50.00 ₺", "TRY"),
            ("شراء 50.00 دولار كندي", "CAD"), ("شراء 50.00 فرنك سويسري", "CHF"), ("شراء 50.00 روبية هندية", "INR"),
        ]
        for (text, code) in cases {
            let parsed = parse(text)
            #expect(parsed.currency == code, "«\(text)» read \(String(describing: parsed.currency))")
            #expect(parsed.amountMinor != nil, "«\(text)»")
        }
    }

    @Test func everyCurrencyInTheTableIsRecognisedBeforeAndAfterTheNumber() throws {
        let table = CurrencyExponents.specified
        for (code, exponent) in table.exponents.sorted(by: { $0.key < $1.key }) {
            let cents = exponent == 0 ? "" : "." + String(repeating: "5", count: exponent)
            let expected = Int("12" + (exponent == 0 ? "" : String(repeating: "5", count: exponent))) ?? 0
            for text in ["شراء \(code) 12\(cents)", "شراء 12\(cents) \(code)"] {
                let parsed = parse(text)
                #expect(parsed.currency == code, "«\(text)» read \(String(describing: parsed.currency))")
                #expect(parsed.amountMinor == expected, "«\(text)» read \(String(describing: parsed.amountMinor))")
            }
        }
    }

    @Test func unknownCurrencyIsNeverTurnedIntoTheHomeCurrency() {
        let parsed = parse("شراء 50.00 XYZ")
        #expect(parsed.amountMinor == nil)
        #expect(parsed.currency != "SAR")
    }
}
