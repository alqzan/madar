import Foundation
import Testing
@testable import MadarMoney

/// Review 02 (output/madar-review-02/review.md) ٧, ٩ and ١٠. Expected values are the plan's own examples.
struct ReviewSafetyTests {
    // MARK: ٧ «المحدد» never becomes «الكل»

    private let ready = (0..<101).map { _ in UUID() }

    @Test func pickingRow101Of101SendsThatRow() {
        // The plan's probe: selecting row 101 sent 0 because the selection met a 100-row prefix.
        let plan = BatchApproval.plan(ready: ready, mode: .picked([ready[100]]), limit: 100)
        #expect(plan.send == [ready[100]])
        #expect(plan.leftOver == 0)
    }

    @Test func pickingRows1And101SendsBoth() {
        let plan = BatchApproval.plan(ready: ready, mode: .picked([ready[0], ready[100]]), limit: 100)
        #expect(plan.send == [ready[0], ready[100]])
    }

    @Test func pickingRows1And2SendsTwo() {
        #expect(BatchApproval.plan(ready: ready, mode: .picked([ready[0], ready[1]]), limit: 100).send.count == 2)
    }

    @Test func approvingAllOf101SendsAHundredAndSaysOneIsLeft() {
        // «١٠٠ من ١٠١، تبقى حركة».
        let plan = BatchApproval.plan(ready: ready, mode: .all, limit: 100)
        #expect(plan.send == Array(ready.prefix(100)))
        #expect(plan.covered == 101 && plan.leftOver == 1)
    }

    @Test func aPickedRowThatDisappearsNeverWidensTheBatchToEveryRow() {
        // The last ticked row was approved elsewhere / a new message arrived and the list was read again.
        let picked = BatchApproval.Mode.picked([ready[5]])
        let rest = ready.filter { $0 != ready[5] } + [UUID()]
        let after = BatchApproval.refreshed(picked, ready: rest)
        #expect(after == .picked([]))
        #expect(BatchApproval.plan(ready: rest, mode: after, limit: 100).send.isEmpty)
    }

    @Test func aFailedCommandKeepsTheTicksThatAreStillReady() {
        let picked = BatchApproval.Mode.picked([ready[0], ready[100]])
        #expect(BatchApproval.refreshed(picked, ready: ready) == picked)
    }

    @Test func unTickingTheLastRowIsTheOwnersWayBackToEveryReadyRow() {
        let one = BatchApproval.toggled(.all, ready[3])
        #expect(one == .picked([ready[3]]))
        #expect(BatchApproval.toggled(one, ready[3]) == .all)
    }

    // MARK: ١٠ unknown is never zero

    @Test func aForeignDraftWithNoRateHasNoHomeFigure() {
        #expect(HomeAmount.known(amountMinor: 5_000, currency: "USD", homeCurrency: "SAR", homeAmountMinor: 0, rate: nil) == nil)
    }

    @Test func aForeignMovementWithARateHasItsHomeFigure() {
        #expect(HomeAmount.known(amountMinor: 1_234, currency: "USD", homeCurrency: "SAR", homeAmountMinor: 4_628, rate: "3.75") == 4_628)
    }

    @Test func aHomeCurrencyDraftIsKnownEvenBeforeItsHomeFigureIsStamped() {
        // A manual draft from a shortcut keeps homeAmountMinor 0 until confirmed; its riyal amount is the amount itself.
        #expect(HomeAmount.known(amountMinor: 5_000, currency: "SAR", homeCurrency: "SAR", homeAmountMinor: 0, rate: nil) == 5_000)
    }

    // MARK: ٩ the purchase time decides the context

    private let trip = UUID()
    private var inTrip: ExpenseEntry.Context { .init(homeCurrency: "SAR", tripCurrency: "USD", tripRate: "3.75", tripEnvelopeID: trip) }
    private let home = ExpenseEntry.Context(homeCurrency: "SAR")

    @Test func fiftyRiyalsStayRiyalsWhenTheTimeMovesIntoATrip() {
        let typed = ExpenseEntry.Choices(amountCurrency: "SAR", foreign: false, share: .daily, envelopeID: nil)
        let next = ExpenseEntry.carry(typed, from: home, to: inTrip)
        #expect(next.amountKept && next.amountCurrency == "SAR" && next.foreign == false)
        #expect(next.share == .envelope && next.envelopeID == trip, "a trip purchase is charged to the trip envelope")
    }

    @Test func fiftyDollarsAreNeverReadAsFiftyRiyalsWhenTheTimeLeavesTheTrip() {
        // Inside the trip, a purchase dated four days before it started.
        let typed = ExpenseEntry.Choices(amountCurrency: "USD", foreign: true, share: .envelope, envelopeID: trip)
        let next = ExpenseEntry.carry(typed, from: inTrip, to: home)
        #expect(!next.amountKept && next.amountCurrency == nil)
        #expect(next.share == .daily && next.envelopeID == nil, "the trip envelope leaves with the trip")
    }

    @Test func nothingTypedFollowsTheTripCurrencyBothWays() {
        let empty = ExpenseEntry.Choices(amountCurrency: nil, foreign: true, share: .daily, envelopeID: nil)
        #expect(ExpenseEntry.carry(empty, from: inTrip, to: home).foreign == false)
        #expect(ExpenseEntry.carry(.init(amountCurrency: nil, foreign: false, share: .daily, envelopeID: nil), from: home, to: inTrip).foreign == true)
    }

    @Test func anOwnEnvelopeChoiceSurvivesLeavingATrip() {
        let own = UUID()
        let typed = ExpenseEntry.Choices(amountCurrency: "SAR", foreign: false, share: .half, envelopeID: own)
        let next = ExpenseEntry.carry(typed, from: inTrip, to: home)
        #expect(next.share == .half && next.envelopeID == own)
    }

    @Test func theDuplicateWindowIsTenMinutesAroundThePurchaseTime() {
        // 600 seconds is a possible duplicate, 601 is not.
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func recorded(_ gap: TimeInterval) -> [ExpenseEntry.Recorded] { [.init(amountMinor: 5_000, currency: "SAR", merchant: "مقهى", at: at.addingTimeInterval(-gap))] }
        #expect(ExpenseEntry.isPossibleDuplicate(amountMinor: 5_000, currency: "SAR", merchant: "مقهى", at: at, recorded: recorded(600)))
        #expect(!ExpenseEntry.isPossibleDuplicate(amountMinor: 5_000, currency: "SAR", merchant: "مقهى", at: at, recorded: recorded(601)))
    }
}
