import Testing
@testable import MadarCommands

/// Review 02 ١٠–١١: the details of a foreign movement show the rate that made its home figure, and the bank's printed rate
/// apart under its own name. A rate implied from a total the bank stated is never shown as a rate (it may hide fees).
struct MoneyRateExplanationTests {
    typealias Charges = MoneyRepository.TransactionCharges

    @Test func theRateThatMadeTheHomeFigureComesFirstAndTheBankRateOnlyWhenItDiffers() {
        // Trip rate made the home figure; the bank printed nothing.
        #expect(Charges.rateLines(rateAtTime: "3.75", rateSource: "trip", printedRate: nil) == [.init(kind: .trip, rate: "3.75")])
        // An entered rate, and a bank rate that differs: both, the used one first.
        #expect(Charges.rateLines(rateAtTime: "4.10", rateSource: "manual", printedRate: "4.2150")
            == [.init(kind: .entered, rate: "4.10"), .init(kind: .bank, rate: "4.2150")])
        // The same rate written with another precision is one rate, not two.
        #expect(Charges.rateLines(rateAtTime: "3.75", rateSource: "trip", printedRate: "3.7500") == [.init(kind: .trip, rate: "3.75")])
        // The bank stated the home amount: the rate implied from that total is not shown; the bank's own printed rate is.
        #expect(Charges.rateLines(rateAtTime: "3.8461538", rateSource: "message", printedRate: nil) == [])
        #expect(Charges.rateLines(rateAtTime: "3.8461538", rateSource: "message", printedRate: "3.75") == [.init(kind: .bank, rate: "3.75")])
        // An older movement with a rate but no recorded source keeps the plain label.
        #expect(Charges.rateLines(rateAtTime: "3.75", rateSource: nil, printedRate: nil) == [.init(kind: .used, rate: "3.75")])
        // No rate anywhere: nothing to show (the home figure is unknown, never zero).
        #expect(Charges.rateLines(rateAtTime: nil, rateSource: nil, printedRate: nil) == [])
        #expect(Charges.rateLines(rateAtTime: nil, rateSource: nil, printedRate: " ") == [])
    }
}
