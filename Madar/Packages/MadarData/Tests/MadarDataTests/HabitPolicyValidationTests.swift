import Foundation
import SwiftData
import Testing
@testable import MadarData

/// 5 Dec 2026, found by the focused audit of the V20 migration: the validator checked an array field's whole value against its word list, so any habit
/// with `weekdays`/`restWeekdays` (even an empty array) was rejected, and `measure = "abstain"` («عادة تركتها») was not listed. Both made the
/// V19→V20 migration refuse a store that has such a habit. Expected values are written by hand here.
@Suite(.serialized) @MainActor struct HabitPolicyValidationTests {
    private func policy(weekdays: [String]?, rest: [String]? = nil, measure: String = "count") -> HabitPolicy {
        let row = HabitPolicy(); row.frequency = "weekly"; row.measure = measure; row.weekdays = weekdays; row.restWeekdays = rest; return row
    }

    @Test func weekdayArraysAreCheckedElementByElement() throws {
        try RecordValidator.validate([policy(weekdays: nil).record()])
        try RecordValidator.validate([policy(weekdays: []).record()])
        try RecordValidator.validate([policy(weekdays: ["sat", "mon", "fri"], rest: ["sun"]).record()])
        #expect(throws: DataError.invalidValue("weekdays")) { try RecordValidator.validate([policy(weekdays: ["mon", "funday"]).record()]) }
        #expect(throws: DataError.invalidValue("restWeekdays")) { try RecordValidator.validate([policy(weekdays: ["mon"], rest: ["xyz"]).record()]) }
        // The report names the offending word, not "?".
        do { try RecordValidator.validateReportingAll([policy(weekdays: ["mon", "funday"]).record()]); Issue.record("expected a rejection") }
        catch DataError.invalidValue(let message) { #expect(message.contains("HabitPolicy.weekdays=funday ×1")) }
    }

    @Test func everyHabitMeasureTheEditorCanSaveValidates() throws {
        for measure in ["once", "count", "duration", "health", "abstain"] { try RecordValidator.validate([policy(weekdays: nil, measure: measure).record()]) }
        #expect(throws: DataError.invalidValue("measure")) { try RecordValidator.validate([policy(weekdays: nil, measure: "bogus").record()]) }
    }

    @Test func aV19StoreWithWeeklyAndQuitHabitsOpensAndKeepsThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MadarHabitPolicyV20-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldID = UUID(), generation = root.appendingPathComponent("Generations/\(oldID.uuidString)")
        try FileManager.default.createDirectory(at: generation, withIntermediateDirectories: true)
        let stamp = Date(timeIntervalSince1970: 1_797_000_000), weekly = UUID(), quit = UUID()
        do {
            let old = try ModelContainer(for: MadarSchemaV19.schema, configurations: [
                ModelConfiguration("synced", schema: Schema(MadarSchemaV19.syncedTypes), url: generation.appendingPathComponent("Madar.store"), cloudKitDatabase: .none),
                ModelConfiguration("deviceOnly", schema: Schema(MadarSchemaV19.deviceTypes), url: root.appendingPathComponent("Device.store"), cloudKitDatabase: .none)])
            old.mainContext.autosaveEnabled = false
            for (id, row) in [(weekly, policy(weekdays: ["sat", "wed"], rest: ["fri"])), (quit, policy(weekdays: [], rest: [], measure: "abstain"))] {
                row.id = id; row.createdAt = stamp; row.updatedAt = stamp; row.writerID = "synthetic-v19"; old.mainContext.insert(row)
            }
            try old.mainContext.save()
        }
        try DurableFiles.encode(19, to: generation.appendingPathComponent("SchemaVersion.json"))
        try DurableFiles.encode(1, to: root.appendingPathComponent("DeviceSchemaVersion.json"))
        try DurableFiles.encode(GenerationReady(version: 1, generationID: oldID, recordsHash: RecordFingerprint.hash([]), createdAt: stamp), to: generation.appendingPathComponent("GenerationReady.json"))
        try DurableFiles.encode(ManagedPointer(version: 1, generationID: oldID, previousGenerationID: nil, accountHash: nil, cloudKitContainerIdentifier: nil), to: root.appendingPathComponent("ActiveGeneration.json"))

        let upgraded = try ManagedDataStore(root: root)
        let rows = try upgraded.container.mainContext.fetch(FetchDescriptor<HabitPolicy>())
        #expect(rows.first { $0.id == weekly }?.weekdays == ["sat", "wed"]); #expect(rows.first { $0.id == weekly }?.restWeekdays == ["fri"])
        #expect(rows.first { $0.id == quit }?.measure == "abstain")
    }
}
