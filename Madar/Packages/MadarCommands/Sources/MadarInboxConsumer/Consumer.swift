import Foundation
import SwiftData
import MadarCore
import MadarData
import MadarInbox
import MadarCommands

/// Isolated app-consumer proof. This is the only process that opens its synthetic store.
@main struct Consumer {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, let generationID = UUID(uuidString: args[2]),
              let habitID = UUID(uuidString: args[3]) else { throw InboxError.malformedRecord }
        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Store"))
        let inbox = PendingInbox(directory: root.appending(path: "PendingInbox"))
        let adapter = DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }, generationProvider: { generationID })
        let now = ISO8601DateFormatter().date(from: "2026-10-09T14:00:00+03:00")!
        var rule = HabitRule(effectiveFrom: try GregorianDay("2026-10-09"))
        rule.measure = .count
        rule.target = 3
        let ruleJSON = try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(rule))
        let bus = CommandBus(adapter: adapter)
        let setup = try await bus.execute(.init(name: "habit.save", payload: .object([
            "id": .string(habitID.uuidString), "name": .string("ماء"), "rule": ruleJSON
        ]), issuedAt: now), now: now, generationID: generationID)
        guard setup.status == .applied else { throw InboxError.malformedRecord }
        var refreshes = 0
        let drainer = InboxDrainer(inbox: inbox, bus: bus, generation: { .init(generationID: generationID, acceptsUnstampedDeliveries: false) }, hasReceipt: { try adapter.hasReceipt(commandID: $0) }, refresh: {
            // A synthetic refresh checkpoint; production AppSession performs snapshots/history.
            refreshes += 1
            try Data("refreshed".utf8).write(to: root.appending(path: "RefreshCheckpoint"), options: .atomic)
        })
        try await drainer.drain(now: now)
        let context = ModelContext(container)
        // Habit creation records separate zero-delta calendar provenance.
        let rows = try context.fetchCount(FetchDescriptor<HabitEvent>(predicate: #Predicate {
            $0.habitID == habitID && $0.delta > 0 && $0.deletedAt == nil && $0.mergedInto == nil
        }))
        let receipts = try context.fetch(FetchDescriptor<MadarData.CommandReceipt>()).filter { $0.name == "habit.complete" }
        let statuses = receipts.map(\.status).sorted()
        let result: [String: Any] = ["rows": rows, "receipts": receipts.count, "statuses": statuses, "refreshes": refreshes, "unacknowledged": try inbox.unacknowledgedCommandIDs().count]
        print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }
}
