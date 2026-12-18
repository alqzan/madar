import Foundation
import Testing
@testable import MadarData

/// Owner, 18 Dec 2026: Money hung and the app was killed. The merge that runs on the main thread at every launch and return
/// compared each row with every group built so far, so a store with thousands of bank messages spent ~20 s there
/// (simulator sample: `RowMerger.reconciled` → `Sequence.filter`). The pass must grow with the store, not its square.
@Suite @MainActor struct RowMergerScaleTests {
    private static func message(_ index: Int, fingerprint: String, updated: Date) throws -> DataRecord {
        var row = DataRecord(model: "BankMessage", fields: [
            "id": .string(UUID().uuidString), "mergedInto": .null, "fingerprint": .string(fingerprint), "occurrence": .number(1),
            "text": .string("رسالة \(index)")
        ])
        try row.set(updated, for: "updatedAt")
        return row
    }

    @Test func thousandsOfBankMessagesReconcileQuicklyAndStillMergeTheirDuplicate() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var rows = try (0..<20_000).map { try Self.message($0, fingerprint: "fp-\($0)", updated: base) }
        // One message stored twice (same natural key): the newer copy wins, the other points at it.
        let older = try Self.message(-1, fingerprint: "fp-7", updated: base.addingTimeInterval(-60))
        rows.append(older)
        let clock = ContinuousClock(), start = clock.now
        let result = try RowMerger.reconciled(rows, now: base)
        let elapsed = clock.now - start
        // Before the fix this input took about 30 s in a debug build on the Mac; after it, about a second.
        #expect(elapsed < .seconds(6), "reconcile took \(elapsed)")
        let winner = result[7], loser = result[result.count - 1]
        #expect(winner.fields["mergedInto"] == .null)
        #expect(loser.fields["mergedInto"] == .string(winner.id.uuidString))
        #expect(result.dropLast().filter { $0.fields["mergedInto"] != .null }.isEmpty)
    }
}
