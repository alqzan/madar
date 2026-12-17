import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
import MadarMoney
@testable import MadarCommands

/// Hidden problem 8: a local purchase with a printed total deducts that total from the account and from the budget alike.
@MainActor struct BankLocalFeeTests {
    @Test func aLocalPurchaseWithAFeeDeductsTheTotalEverywhere() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LocalFee-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root)
        let bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        let now = ISO8601DateFormatter().date(from: "2026-10-16T15:00:00+03:00")!
        let text = "شراء 100.00 SAR\nبطاقة *3333\nلدى: متجر\nرسوم: 2.00 SAR\nإجمالي المبلغ المخصوم: 102.00 SAR\n2026-10-16 14:30"
        let out = try await bus.execute(.init(commandID: UUID(), name: "money.ingestBankMessage", payload: .object(["text": .string(text), "sender": .string("Bank")]), source: .shortcut, issuedAt: now), now: now)
        #expect(out.status == .applied)
        let row = try #require(try ModelContext(container).fetch(FetchDescriptor<MoneyTransaction>()).first { $0.deletedAt == nil })
        #expect(row.homeAmountMinor == 10200); #expect(row.amountMinor == 10200)
    }
}
