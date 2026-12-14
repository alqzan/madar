import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
import MadarMoney
@testable import MadarCommands

/// Review 02 ٨ (output/madar-review-02/review.md): after three consecutive identical manual choices for a merchant, its next clear
/// purchase message is recorded automatically («تلقائي»). Synthetic store and messages only.
@MainActor struct MoneyAutoRecordTests {
    @MainActor private final class Store {
        let root = FileManager.default.temporaryDirectory.appending(path: "MoneyAuto-\(UUID())")
        let container: ModelContainer, bus: CommandBus
        let now = ISO8601DateFormatter().date(from: "2026-10-16T15:00:00+03:00")!
        let bank = UUID(), debit = UUID(), cafe = UUID(), restaurants = UUID()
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
            let c = ModelContext(container)
            for (id, name) in [(cafe, "مقاهٍ"), (restaurants, "مطاعم")] { let row = MadarData.Category(); row.id = id; row.name = name; c.insert(row) }
            // A running cycle: 200.00 a day, so the big-expense threshold (3 days by default) is known: 600.00.
            let cycle = Cycle(); cycle.start = ISO8601DateFormatter().date(from: "2026-10-01T00:00:00+03:00")!
            cycle.expectedEnd = ISO8601DateFormatter().date(from: "2026-10-31T00:00:00+03:00")!; cycle.dailyAllowanceMinor = 20_000; c.insert(cycle)
            try c.save()
        }
        /// One purchase message at 10:<minute>; returns its movement. Each default amount is distinct (the same amount minutes apart
        /// is a possible duplicate, which is never recorded automatically).
        @discardableResult
        func buy(_ minute: Int, amount: String? = nil, currency: String = "SAR", card: String = "3333", merchant: String = "مقهى الميناء") async throws -> MoneyTransaction {
            let amount = amount ?? String(format: "%d.%02d", 30 + minute, minute)
            let text = "شراء \(amount) \(currency)\nبطاقة *\(card)\nلدى: \(merchant)\n2026-10-16 10:\(String(format: "%02d", minute))"
            #expect(try await run("money.ingestBankMessage", ["text": .string(text), "sender": .string("Bank")], source: .shortcut).status == .applied)
            return try #require(try ModelContext(container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.deletedAt == nil && $0.eventAt.timeIntervalSince(at(minute)) == 0 })
        }
        func at(_ minute: Int) -> Date { ISO8601DateFormatter().date(from: "2026-10-16T10:\(String(format: "%02d", minute)):00+03:00")! }
        /// The owner's manual choice in the inbox, then «اعتمد».
        func choose(_ row: MoneyTransaction, _ category: UUID) async throws {
            #expect(try await run("money.categorize", ["id": .string(row.id.uuidString), "categoryID": .string(category.uuidString)]).status == .applied)
            #expect(try await run("money.confirmTransaction", ["id": .string(row.id.uuidString)]).status == .applied)
        }
        func row(_ id: UUID) throws -> MoneyTransaction { try #require(try ModelContext(container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.id == id }) }
        func messageStatus(_ row: MoneyTransaction) throws -> String? { try ModelContext(container).fetch(FetchDescriptor<BankMessage>()).first { $0.id == row.messageID }?.status }
        func allocations(_ id: UUID) throws -> Int { try ModelContext(container).fetch(FetchDescriptor<Allocation>()).filter { $0.transactionID == id && $0.deletedAt == nil }.count }
        func setting(_ key: String, _ value: MadarData.JSONValue) throws {
            let c = ModelContext(container); _ = try SettingsStore(context: c).stage([key: value]); try c.save()
        }
    }

    /// The plan's accepted example: three cafés, the fourth automatic; correct it to restaurants; the fifth and sixth ask; restaurants in
    /// both makes the seventh automatic. Earlier rows are never rewritten.
    @Test func theFourthIsAutomaticACorrectionRestartsTheCountAndTheSeventhIsAutomaticAgain() async throws {
        let s = try Store(); try await s.setup()
        #expect(try SettingsStore(context: ModelContext(s.container)).value(for: "mal.merchantAutoRecord") == .bool(true))
        var manual: [UUID] = []
        for minute in 1...3 { let r = try await s.buy(minute, amount: "\(20 + minute).00"); try await s.choose(r, s.cafe); manual.append(r.id) }

        let fourth = try await s.buy(4, amount: "57.50")
        #expect(fourth.reviewState == "ok" && fourth.categoryID == s.cafe && fourth.categorySource == "auto", "Recorded, whatever the amount")
        #expect(try s.messageStatus(fourth) == "ok", "Nothing waits in the inbox for it")
        #expect(try s.allocations(fourth.id) > 0, "It is spent like any confirmed purchase")

        // Correction from the log: this movement only.
        let correction = UUID()
        #expect(try await s.run("money.editTransaction", ["id": .string(fourth.id.uuidString), "categoryID": .string(s.restaurants.uuidString)], id: correction).status == .applied)
        #expect(try s.row(fourth.id).categoryID == s.restaurants && s.row(fourth.id).categorySource == "manual")
        for id in manual { #expect(try s.row(id).categoryID == s.cafe && s.row(id).categorySource == "manual", "The past stays as it is") }

        let fifth = try await s.buy(5)
        #expect(fifth.reviewState == "needsLook" && fifth.categorySource != "auto", "The fifth asks")
        try await s.choose(fifth, s.restaurants)
        let sixth = try await s.buy(6)
        #expect(sixth.reviewState == "needsLook" && sixth.categorySource != "auto", "The sixth asks")
        try await s.choose(sixth, s.restaurants)
        let seventh = try await s.buy(7)
        #expect(seventh.reviewState == "ok" && seventh.categoryID == s.restaurants && seventh.categorySource == "auto")
    }

    @Test func undoingTheCorrectionRestoresTheAutomaticRecord() async throws {
        let s = try Store(); try await s.setup()
        for minute in 1...3 { try await s.choose(try await s.buy(minute), s.cafe) }
        let fourth = try await s.buy(4)
        #expect(fourth.categorySource == "auto")
        let correction = UUID()
        #expect(try await s.run("money.editTransaction", ["id": .string(fourth.id.uuidString), "categoryID": .string(s.restaurants.uuidString)], id: correction).status == .applied)
        #expect(try await s.run("system.undo", ["undoToken": .string(correction.uuidString)]).status == .applied)
        #expect(try s.row(fourth.id).categoryID == s.cafe && s.row(fourth.id).categorySource == "auto")
        #expect(try s.allocations(fourth.id) > 0)
    }

    @Test func theSettingOrSuggestionsOffKeepTheNextPurchaseForReview() async throws {
        for (key, value) in [("mal.merchantAutoRecord", MadarData.JSONValue.bool(false)), ("mal.merchantLearnAfter", .number(0))] {
            let s = try Store(); try await s.setup(); try s.setting(key, value)
            for minute in 1...3 { try await s.choose(try await s.buy(minute), s.cafe) }
            let fourth = try await s.buy(4)
            #expect(fourth.reviewState == "needsLook" && fourth.categorySource != "auto", "\(key) off: nothing is recorded for the owner")
            if key == "mal.merchantAutoRecord" { #expect(fourth.categoryID == s.cafe && fourth.categorySource == "learned", "The suggestion stays") }
        }
    }

    /// Only a clear message: never a big expense, a foreign amount, an unknown card, another merchant, or with an unknown threshold.
    @Test func onlyAClearHomePurchaseBelowTheBigThresholdIsRecordedAndAFailedConfirmationLeavesTheDraft() async throws {
        let s = try Store(); try await s.setup()
        for minute in 1...3 { try await s.choose(try await s.buy(minute), s.cafe) }
        let big = try await s.buy(10, amount: "600.00")
        #expect(big.reviewState == "needsLook" && big.categorySource != "auto", "A big expense keeps its own flow")
        let foreign = try await s.buy(11, currency: "USD")
        #expect(foreign.reviewState == "needsLook" && foreign.categorySource != "auto")
        let unknownCard = try await s.buy(12, card: "9999")
        #expect(unknownCard.reviewState == "needsLook" && unknownCard.categorySource != "auto", "A refused confirmation leaves the draft")
        #expect(try s.allocations(unknownCard.id) == 0 && s.messageStatus(unknownCard) == "needsLook")
        let other = try await s.buy(13, merchant: "مقهى المينا")
        #expect(other.reviewState == "needsLook", "A similar name is another merchant")
        let clear = try await s.buy(14, amount: "599.99")
        #expect(clear.reviewState == "ok" && clear.categorySource == "auto")

        // No running cycle: the big-expense threshold is unknown, so nothing is recorded automatically.
        let c = ModelContext(s.container)
        for cycle in try c.fetch(FetchDescriptor<Cycle>()) { cycle.deletedAt = s.now }
        try c.save()
        let unknownThreshold = try await s.buy(15)
        #expect(unknownThreshold.reviewState == "needsLook")
    }

    /// A purchase already logged by hand (cash here, so the card's own duplicate check cannot see it) keeps the message for review.
    @Test func aHandLoggedPurchaseOfTheSameAmountKeepsTheMessageForReview() async throws {
        let s = try Store(); try await s.setup()
        let cash = UUID()
        #expect(try await s.run("money.saveAccount", ["id": .string(cash.uuidString), "name": .string("cash"), "bank": .string("Bank"),
            "kind": .string("cash"), "ownership": .string("mine"), "currency": .string("SAR"), "balanceMinor": .string("10000"),
            "balanceAt": .string("2026-10-14T00:00:00Z"), "last4": .string("2222")]).status == .applied)
        for minute in 1...3 { try await s.choose(try await s.buy(minute), s.cafe) }
        let logged = try await s.run("money.logExpense", ["amountMinor": .string("4105"), "currency": .string("SAR"), "fromAccountID": .string(cash.uuidString),
            "merchant": .string("مقهى الميناء"), "eventAt": .string("2026-10-16T10:04:00+03:00")])
        #expect(logged.status == .applied, "Unexpected expense result: \(logged.reason ?? "no reason")")
        let message = try await s.buy(5, amount: "41.05")
        #expect(message.reviewState != "ok" && message.categorySource != "auto", "Possibly the same purchase: never recorded automatically")
        let next = try await s.buy(20)
        #expect(next.reviewState == "ok" && next.categorySource == "auto", "Another amount is still recorded")
    }

    /// A pasted batch of older messages is never recorded for the owner; it stays for review.
    @Test func aPastedBatchStaysForReview() async throws {
        let s = try Store(); try await s.setup()
        for minute in 1...3 { try await s.choose(try await s.buy(minute), s.cafe) }
        let text = "شراء 30.00 SAR\nبطاقة *3333\nلدى: مقهى الميناء\n2026-10-16 10:20"
        #expect(try await s.run("money.pasteBankMessages", ["messages": .array([.object(["text": .string(text), "sender": .string("Bank")])])]).status == .applied)
        let pasted = try #require(try ModelContext(s.container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.amountMinor == 3_000 })
        #expect(pasted.reviewState == "needsLook" && pasted.categorySource != "auto")
    }
}
