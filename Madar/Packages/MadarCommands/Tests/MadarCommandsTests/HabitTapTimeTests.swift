import Foundation
import Testing
import SwiftData
import MadarCore
import MadarData
@testable import MadarCommands

/// Hidden problem 15: a habit log carries the moment of the tap; a late-drained tap never teaches the reminder time.
@MainActor struct HabitTapTimeTests {
    @Test func aQueuedTapKeepsItsOwnTimeAndLeavesTheLearnedSample() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HabitTap-\(UUID())"); defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root), bus = CommandBus(adapter: DurableCommandAdapter(container: container, lockDirectory: root, transactionClock: { $0 }))
        let now = ISO8601DateFormatter().date(from: "2026-10-15T20:00:00+03:00")!, tapped = now.addingTimeInterval(-2 * 3600)
        let habit = UUID(); var rule = HabitRule(effectiveFrom: try GregorianDay("2026-10-15")); rule.measure = .count; rule.target = 2
        let save: [String: MadarCore.JSONValue] = ["id": .string(habit.uuidString), "name": .string("ماء"), "rule": try JSONDecoder().decode(MadarCore.JSONValue.self, from: JSONEncoder().encode(rule))]
        #expect(try await bus.execute(.init(commandID: UUID(), name: "habit.save", payload: .object(save), issuedAt: now), now: now).status == .applied)
        let done = try await bus.execute(.init(commandID: UUID(), name: "habit.complete", payload: .object(["habitID": .string(habit.uuidString), "delta": .number(1)]), issuedAt: tapped), now: now)
        #expect(done.status == .applied)
        let event = try #require(try ModelContext(container).fetch(FetchDescriptor<HabitEvent>()).first { $0.delta > 0 })
        #expect(event.eventAt == tapped); #expect(event.createdAt == now)
        #expect(try HabitRepository(context: ModelContext(container)).readings(at: now).first?.liveTimes.isEmpty == true)
    }
}
