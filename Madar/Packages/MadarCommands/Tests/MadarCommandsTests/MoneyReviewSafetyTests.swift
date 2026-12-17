import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
import MadarMoney
@testable import MadarCommands

/// Review 02 (output/madar-review-02/review.md) ٦ and ٩, with synthetic messages and stores only.
@MainActor struct MoneyReviewSafetyTests {
    @MainActor private final class Store {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyReview-\(UUID())")
        let container: ModelContainer, bus: CommandBus
        let now = ISO8601DateFormatter().date(from: "2026-10-16T15:00:00+03:00")!
        let bank = UUID(), debit = UUID()
        init() throws {
            container = try MadarContainerFactory.makeLocal(at: root)
            bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        func run(_ name: String, _ p: [String: MadarCore.JSONValue], id: UUID = UUID(), source: CommandSource = .app) async throws -> CommandOutcome {
            try await bus.execute(.init(commandID: id, name: name, payload: .object(p), source: source, issuedAt: now), now: now)
        }
        func setup() async throws {
            #expect(try await run("money.saveAccount", ["id": .string(bank.uuidString), "name": .string("current"), "bank": .string("Bank"),
                "kind": .string("current"), "ownership": .string("mine"), "currency": .string("SAR"), "balanceMinor": .string("2000000"),
                "balanceAt": .string("2026-10-14T00:00:00Z"), "last4": .string("1111"), "senderIDs": .array([.string("Bank")])]).status == .applied)
            #expect(try await run("money.saveCard", ["id": .string(debit.uuidString), "name": .string("debit"), "bank": .string("Bank"),
                "kind": .string("debit"), "last4": .string("3333"), "accountID": .string(bank.uuidString)]).status == .applied)
        }
        func ingest(_ text: String) async throws {
            #expect(try await run("money.ingestBankMessage", ["text": .string(text), "sender": .string("Bank")], source: .shortcut).status == .applied)
        }
        func draft() throws -> MoneyTransaction {
            try #require(try ModelContext(container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.deletedAt == nil && $0.source == "bank" })
        }
        /// What an old reader stored: the figures change, the message text does not.
        func store(_ change: (MoneyTransaction, BankMessage) -> Void) throws {
            let context = ModelContext(container)
            let row = try #require(try context.fetch(FetchDescriptor<MoneyTransaction>()).first { $0.source == "bank" })
            let message = try #require(try context.fetch(FetchDescriptor<BankMessage>()).first { $0.id == row.messageID })
            change(row, message); try context.save()
        }
        func allocations(_ id: UUID) throws -> Int { try ModelContext(container).fetch(FetchDescriptor<Allocation>()).filter { $0.transactionID == id && $0.deletedAt == nil }.count }
    }
    private static let purchase = "شراء 40.00 SAR\nبطاقة *3333\nلدى: مقهى الميناء\n2026-10-16 12:00"

    // MARK: ٦ no path approves a disputed amount

    @Test func aDisputedDraftIsRefusedByEveryConfirmingPathAndRepeatedPresses() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        try s.store { row, _ in row.amountMinor = 333_300 }   // the old reader took the card tail as money
        let id = try s.draft().id
        #expect(!MoneyMutationHandler.confirmableAsRead([id], container: s.container, now: s.now).contains(id), "never «واضح»")
        for _ in 0..<2 {
            let one = try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)])
            #expect(one.status == .rejected && one.reason == "amountDisputed")
            #expect(try await s.run("money.confirmClear", ["ids": .array([.string(id.uuidString)])]).status == .rejected)
        }
        // Choosing a category is not agreeing to the figure.
        let category = MadarData.Category(); category.name = "مقاهٍ"
        let context = ModelContext(s.container); context.insert(category); try context.save()
        #expect(try await s.run("money.categorize", ["id": .string(id.uuidString), "categoryID": .string(category.id.uuidString)]).status == .applied)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).status == .rejected)
        #expect(try s.draft().reviewState == "needsLook" && s.draft().amountMinor == 333_300, "nothing rewritten or confirmed")
        #expect(try s.allocations(id) == 0, "no allocation before the dispute is settled")
    }

    @Test func adoptingTheReadingIsExplicitUndoableAndThenTheDraftConfirms() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        try s.store { row, _ in row.amountMinor = 333_300 }
        let id = try s.draft().id, adopt = UUID()
        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)], id: adopt).status == .applied)
        #expect(try s.draft().amountMinor == 4_000 && s.draft().reviewState == "needsLook", "the reading replaces the figure; approval stays separate")
        #expect(try await s.run("system.undo", ["undoToken": .string(adopt.uuidString)]).status == .applied)
        #expect(try s.draft().amountMinor == 333_300)
        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)]).status == .applied)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).status == .applied)
        #expect(try s.draft().homeAmountMinor == 4_000)
    }

    @Test func aDifferentCurrencyIsADispute() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        try s.store { row, _ in row.currency = "USD" }
        let found = try #require(try MoneyDraftRecheck.review(in: ModelContext(s.container))[try s.draft().id]?.disagreement)
        #expect(found.storedCurrency == "USD" && found.readCurrency == "SAR" && found.readMinor == 4_000)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(try s.draft().id.uuidString)]).reason == "amountDisputed")
    }

    @Test func theSameFigureInTheOtherDirectionIsADisputeThatCannotBeAdopted() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        try s.store { _, message in message.kind = BankMessageKind.income.rawValue }   // an old reading of money coming in
        let id = try s.draft().id
        let found = try #require(try MoneyDraftRecheck.review(in: ModelContext(s.container))[id]?.disagreement)
        #expect(found.directionChanged && !found.adoptable && found.readMinor == 4_000)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).reason == "amountDisputed")
        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)]).status == .rejected)
    }

    @Test func aDraftWhoseMessageCannotBeReadBackIsUncheckedNotMatched() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        try s.store { _, message in message.deletedAt = s.now }
        let id = try s.draft().id
        #expect(try MoneyDraftRecheck.review(in: ModelContext(s.container))[id] == .unchecked)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).reason == "amountUnchecked")
    }

    @Test func aPrintedEquivalentAndSeparateFeeStayOutsideTheConfirmedHomeTotal() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD بما يعادل 74 SAR\nرسوم 2 SAR\n2026-10-16 12:00")
        let row = try s.draft()
        let message = try #require(try ModelContext(s.container).fetch(FetchDescriptor<BankMessage>()).first)
        let printed = try #require(message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) })
        #expect(printed.statedHomeMinor == 7_400 && printed.statedHomeIsFinal == false)
        #expect(printed.feeMinor == 200)
        #expect(row.amountMinor == 2_000 && row.currency == "USD")
        #expect(row.homeAmountMinor == 0 && row.rateAtTime == nil, "An equivalent is not treated as the settled debit.")
        #expect(try MoneyDraftRecheck.review(in: ModelContext(s.container)).isEmpty)
        let confirmation = try await s.run("money.confirmTransaction", ["id": .string(row.id.uuidString)])
        #expect(confirmation.reason == "missingRate", "status=\(confirmation.status.rawValue), reason=\(confirmation.reason ?? "nil")")
    }

    @Test func aLegacyEquivalentStoredAsTheFinalChargeMustBeReviewedAndReset() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD بما يعادل 74 SAR\nرسوم 2 SAR\n2026-10-16 12:00")
        let id = try s.draft().id
        try s.store { row, _ in row.homeAmountMinor = 7_400; row.rateAtTime = "3.7"; row.rateSource = "message" }
        let issue = try #require(try MoneyDraftRecheck.review(in: ModelContext(s.container))[id]?.disagreement)
        #expect(issue.homeAmountNeedsReview && issue.printedHomeIsOnlyEquivalent && issue.adoptable)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).reason == "amountDisputed")
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString),
            "rateAtTime": .string("3.7")]).reason == "amountDisputed",
            "A caller-supplied rate cannot bypass the stale-equivalent review.")

        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)]).status == .applied)
        let adopted = try s.draft()
        #expect(adopted.amountMinor == 2_000 && adopted.homeAmountMinor == 0 && adopted.rateAtTime == nil && adopted.rateSource == nil)
        let confirmation = try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)])
        #expect(confirmation.reason == "missingRate", "status=\(confirmation.status.rawValue), reason=\(confirmation.reason ?? "nil")")
    }

    @Test func anExplicitTotalDebitedIsUsedAsTheFinalHomeCharge() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD\nإجمالي المبلغ المخصوم 74 SAR\nرسوم 2 SAR\n2026-10-16 12:00")
        let row = try s.draft()
        let message = try #require(try ModelContext(s.container).fetch(FetchDescriptor<BankMessage>()).first)
        let printed = try #require(message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) })
        #expect(printed.statedHomeMinor == 7_400 && printed.statedHomeIsFinal == true)
        #expect(row.homeAmountMinor == 7_400 && row.rateSource == "message")
        let confirmation = try await s.run("money.confirmTransaction", ["id": .string(row.id.uuidString)])
        #expect(confirmation.status == .applied, "status=\(confirmation.status.rawValue), reason=\(confirmation.reason ?? "nil")")
    }

    @Test func localFinalChargeIncludesFeesOnceAndConflictingLocalTotalsStayUnconfirmed() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n100.00 SAR\nTotal amount debited: 102.00 SAR\nFees: 2.00 SAR\n2026-10-16 12:00")
        let local = try s.draft()
        // Owner, 17 Dec (hidden problem 8): the account deducts the printed total, the same as the budget.
        #expect(local.amountMinor == 10_200 && local.homeAmountMinor == 10_200)
        #expect(local.rateSource == "message" && local.rateAtTime == nil)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(local.id.uuidString)]).status == .applied)
        let allocations = try ModelContext(s.container).fetch(FetchDescriptor<Allocation>()).filter { $0.transactionID == local.id && $0.deletedAt == nil }
        #expect(allocations.reduce(0) { $0 + $1.amountMinor } == -10_200)

        let conflictStore = try Store(); try await conflictStore.setup()
        try await conflictStore.ingest("شراء مدى Apple Pay\nبطاقة *3333\n100.00 SAR\nTotal charged: 102.00 SAR\nTotal amount debited: 103.00 SAR\n2026-10-16 12:00")
        let conflicting = try conflictStore.draft()
        let issue = try #require(try MoneyDraftRecheck.review(in: ModelContext(conflictStore.container))[conflicting.id]?.disagreement)
        #expect(issue.finalHomeTotalConflict && !issue.adoptable)
        #expect(try await conflictStore.run("money.confirmTransaction", ["id": .string(conflicting.id.uuidString)]).reason == "amountDisputed")
        #expect(try conflictStore.draft().reviewState == "needsLook")
    }

    @Test func conflictingExplicitFinalTotalsStayUnresolvedAndCannotBeAdoptedOrConfirmed() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء 20 USD\nTotal charged: 74 SAR\nTotal amount debited: 77 SAR\n2026-10-16 12:00")
        let row = try s.draft()
        let context = ModelContext(s.container)
        let message = try #require(context.fetch(FetchDescriptor<BankMessage>()).first)
        let parsed = try #require(message.parsedJSON.flatMap { try? JSONDecoder().decode(MoneyParsedFields.self, from: $0) })
        #expect(parsed.statedHomeTotalConflict == true)
        #expect(parsed.conflictingStatedHomeTotals == [7_400, 7_700])
        #expect(parsed.statedHomeMinor == nil && parsed.statedHomeIsFinal == false)

        let issue = try #require(try MoneyDraftRecheck.review(in: context)[row.id]?.disagreement)
        #expect(issue.finalHomeTotalConflict && !issue.adoptable)
        #expect(issue.conflictingFinalHomeTotals == [7_400, 7_700])
        #expect(try await s.run("money.adoptReading", ["id": .string(row.id.uuidString)]).status == .rejected)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(row.id.uuidString)]).reason == "amountDisputed")
        #expect(try s.draft().reviewState == "needsLook" && s.draft().homeAmountMinor == 0)
    }

    @Test func aNewExplicitHomeTotalDisputesAStoredTripConversion() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD\nإجمالي المبلغ المخصوم 77 SAR\n2026-10-16 12:00")
        let id = try s.draft().id
        try s.store { row, _ in row.homeAmountMinor = 7_500; row.rateAtTime = "3.75"; row.rateSource = "trip" }

        let issue = try #require(try MoneyDraftRecheck.review(in: ModelContext(s.container))[id]?.disagreement)
        #expect(issue.homeAmountNeedsReview && !issue.printedHomeIsOnlyEquivalent && issue.adoptable)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).reason == "amountDisputed")
        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)]).status == .applied)
        #expect(try s.draft().homeAmountMinor == 7_700 && s.draft().rateSource == "message")
    }

    @Test func aMatchingExplicitHomeTotalStillReplacesAStaleTripRateSource() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD\nإجمالي المبلغ المخصوم 75 SAR\n2026-10-16 12:00")
        let id = try s.draft().id
        try s.store { row, _ in row.homeAmountMinor = 7_500; row.rateAtTime = "3.75"; row.rateSource = "trip" }

        let issue = try #require(try MoneyDraftRecheck.review(in: ModelContext(s.container))[id]?.disagreement)
        #expect(issue.homeAmountNeedsReview && !issue.printedHomeIsOnlyEquivalent && issue.adoptable)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(id.uuidString)]).reason == "amountDisputed")
        #expect(try await s.run("money.adoptReading", ["id": .string(id.uuidString)]).status == .applied)
        #expect(try s.draft().homeAmountMinor == 7_500 && s.draft().rateSource == "message")
    }

    @Test func confirmationCannotReplaceAnExplicitFinalTotalWithAPayloadRate() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n20 USD\nإجمالي المبلغ المخصوم 74 SAR\n2026-10-16 12:00")
        let id = try s.draft().id

        let refused = try await s.run("money.confirmTransaction", ["id": .string(id.uuidString), "rateAtTime": .string("3.9")])
        #expect(refused.status == .rejected && refused.reason == "amountDisputed")
        #expect(try s.draft().homeAmountMinor == 7_400 && s.draft().rateSource == "message")
    }

    @Test func confirmationCannotReplaceALocalExplicitFinalTotalWithAPayloadRate() async throws {
        let s = try Store(); try await s.setup()
        try await s.ingest("شراء مدى Apple Pay\nبطاقة *3333\n100.00 SAR\nإجمالي المبلغ المخصوم 102.00 SAR\n2026-10-16 12:00")
        let id = try s.draft().id

        let refused = try await s.run("money.confirmTransaction", ["id": .string(id.uuidString), "rateAtTime": .string("1.0")])
        #expect(refused.status == .rejected && refused.reason == "amountDisputed")
        #expect(try s.draft().homeAmountMinor == 10_200 && s.draft().rateSource == "message")
    }

    @Test func rereadReplacesAnOldEquivalentAndCopiesItsFinalMarkerTogether() throws {
        let old = MoneyParsedFields(BankMessageParser.parse("شراء 20 USD\nبما يعادل 74 SAR", timeZone: TimeZone(identifier: "Asia/Riyadh")!, homeCurrency: "SAR"))
        let fresh = MoneyParsedFields(BankMessageParser.parse("شراء 20 USD\nإجمالي المبلغ المخصوم 77 SAR", timeZone: TimeZone(identifier: "Asia/Riyadh")!, homeCurrency: "SAR"))
        let merged = old.fillingPrintedExtras(from: fresh)
        #expect(old.statedHomeMinor == 7_400 && old.statedHomeIsFinal == false)
        #expect(merged.statedHomeMinor == 7_700 && merged.statedHomeIsFinal == true)
    }

    @Test func aMatchingDraftAndAManualDraftStillConfirm() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest(Self.purchase)
        let id = try s.draft().id
        #expect(try MoneyDraftRecheck.review(in: ModelContext(s.container)).isEmpty)
        #expect(try await s.run("money.confirmClear", ["ids": .array([.string(id.uuidString)])]).status == .applied)
        // A manual draft from outside the app has no message, so no second source to disagree with.
        let manual = UUID()
        #expect(try await s.run("money.logExpense", ["amountMinor": .string("2500"), "currency": .string("SAR"), "method": .string("card"),
            "cardID": .string(s.debit.uuidString)], id: manual, source: .shortcut).status == .applied)
        #expect(try await s.run("money.confirmTransaction", ["id": .string(manual.uuidString)]).status == .applied)
    }

    @Test func aSalaryWithADisputedFigureOpensNoCycle() async throws {
        let s = try Store(); try await s.setup(); try await s.ingest("راتب\n*1111\n15000.00 SAR\n2026-10-16 12:00")
        let salary = try #require(try ModelContext(s.container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.kind == "salary" })
        try s.store { row, _ in row.amountMinor = 111_100 }
        let outcome = try await s.run("money.confirmSalary", ["id": .string(salary.id.uuidString)])
        #expect(outcome.status == .rejected && outcome.reason == "amountDisputed")
        #expect(try ModelContext(s.container).fetch(FetchDescriptor<Cycle>()).isEmpty)
    }

    // MARK: ٩ the purchase time decides the trip, the envelope and the nearby check

    @MainActor private final class TripStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyReviewTrip-\(UUID())")
        let container: ModelContainer, bus: CommandBus
        let tripID = UUID(), bankID = UUID()
        let now = ISO8601DateFormatter().date(from: "2026-10-17T12:00:00+03:00")!
        init(tripEnded: Bool = false) throws {
            container = try MadarContainerFactory.makeLocal(at: root)
            bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
            let c = ModelContext(container); _ = try SettingsStore(context: c).stage(["core.dayStart": .string("midnight")])
            let a = Account(); a.id = bankID; a.balanceMinor = 2_000_000; a.balanceAt = now.addingTimeInterval(-20 * 86_400); a.bank = "Bank"; a.last4 = "5512"; a.senderIDs = ["Bank"]; c.insert(a)
            // The trip started three days ago; the cycle five days ago.
            let t = Trip(); t.id = tripID; t.city = "مدينة الاختبار"; t.currency = "USD"; t.fxRateToHome = "3.75"; t.fxSetAt = now.addingTimeInterval(-4 * 86_400)
            t.start = now.addingTimeInterval(-3 * 86_400); t.lat = 40.7; t.lon = -74; t.tzID = "America/New_York"
            if tripEnded { t.end = now.addingTimeInterval(-3_600) }
            c.insert(t)
            let cyc = Cycle(); cyc.start = now.addingTimeInterval(-5 * 86_400); cyc.expectedEnd = now.addingTimeInterval(25 * 86_400); cyc.dailyAllowanceMinor = 40_000; c.insert(cyc)
            let p = CyclePolicy(); p.cycleID = cyc.id; p.effectiveFromDayKey = "2026-10-12"; p.allowanceMinor = 40_000; p.dailyRateMinor = 40_000; c.insert(p)
            try c.save()
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        func expense(_ amount: Int, _ currency: String, at: Date, id: UUID, allocations: [MadarCore.JSONValue]? = nil) async throws -> CommandOutcome {
            var p: [String: MadarCore.JSONValue] = ["currency": .string(currency), "amountMinor": .string(String(amount)), "merchant": .string("مقهى"),
                "fromAccountID": .string(bankID.uuidString), "method": .string("transfer"), "eventAt": .string(ISO8601DateFormatter().string(from: at))]
            if let allocations { p["allocations"] = .array(allocations) }
            return try await bus.execute(.init(commandID: id, name: "money.logExpense", payload: .object(p), issuedAt: now), now: now)
        }
        func targets(_ id: UUID) throws -> [AllocationTarget] { try MoneyRepository(context: ModelContext(container)).allocationRows(transactionID: id).map(\.target) }
        func context(at instant: Date) throws -> MoneyExpenseContext { try MoneyExpenseContext.at(instant, context: ModelContext(container), home: "SAR") }
    }

    @Test func aHomePurchaseFourDaysBeforeTheTripIsTheDaysNotTheTrips() async throws {
        let s = try TripStore(), id = UUID(), at = s.now.addingTimeInterval(-4 * 86_400)
        #expect(try s.context(at: s.now).entry.tripEnvelopeID == s.tripID, "the sheet opens inside the trip")
        let before = try s.context(at: at).entry
        #expect(before.tripCurrency == nil && before.tripEnvelopeID == nil, "the chosen time is before the trip")
        #expect(try await s.expense(5_000, "SAR", at: at, id: id).status == .applied)
        let row = try #require(try MoneyRepository(context: ModelContext(s.container)).confirmedTransactions().first { $0.id == id })
        #expect(row.tripID == nil && row.homeAmountMinor == 5_000)
        #expect(try s.targets(id) == [.daily], "the stored allocation matches the preview at that time")
    }

    @Test func aPurchaseDatedInsideAFinishedTripIsTheTripsAtItsPrice() async throws {
        let s = try TripStore(tripEnded: true), id = UUID(), at = s.now.addingTimeInterval(-2 * 86_400)
        #expect(try s.context(at: s.now).entry.tripCurrency == nil, "back home now")
        let then = try s.context(at: at).entry
        #expect(then.tripCurrency == "USD" && then.tripRate == "3.75" && then.tripEnvelopeID == s.tripID)
        #expect(try await s.expense(1_000, "USD", at: at, id: id).status == .applied)
        let row = try #require(try MoneyRepository(context: ModelContext(s.container)).confirmedTransactions().first { $0.id == id })
        #expect(row.tripID == s.tripID && row.rateAtTime == "3.75" && row.homeAmountMinor == 3_750)
        #expect(try s.targets(id) == [.envelope(s.tripID.uuidString)])
    }

    @Test func aSplitFromAnOlderPreviewIsRefusedForATripPurchase() async throws {
        let s = try TripStore(), at = s.now.addingTimeInterval(-86_400)
        let outcome = try await s.expense(1_000, "USD", at: at, id: UUID(), allocations: [.object(["target": .string("daily"), "amountMinor": .string("3750")])])
        #expect(outcome.status == .rejected && outcome.reason == "invalidSplit")
    }

    @Test func theDuplicateCheckLooksAroundThePurchaseTimeNotAroundNow() async throws {
        let s = try TripStore(), first = s.now.addingTimeInterval(-4 * 86_400)
        #expect(try await s.expense(5_000, "SAR", at: first, id: UUID()).status == .applied)
        func duplicate(_ at: Date, nearby: [MoneyExpenseContext.Nearby]) -> Bool {
            ExpenseEntry.isPossibleDuplicate(amountMinor: 5_000, currency: "SAR", merchant: "مقهى", at: at,
                recorded: nearby.map { .init(amountMinor: $0.amountMinor, currency: $0.currency, merchant: $0.merchant, at: $0.at) })
        }
        #expect(try s.context(at: s.now).nearby.isEmpty, "around the moment the sheet opened there is nothing")
        let at600 = first.addingTimeInterval(600), at601 = first.addingTimeInterval(601)
        #expect(duplicate(at600, nearby: try s.context(at: at600).nearby))
        #expect(!duplicate(at601, nearby: try s.context(at: at601).nearby))
    }
}
