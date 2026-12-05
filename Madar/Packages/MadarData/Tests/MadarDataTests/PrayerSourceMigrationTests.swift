import Foundation
import SwiftData
import Testing
@testable import MadarData

/// 5 Dec 2026, second launch failure of schema V20 on the owner's phone: `PrayerHistoryMaintenance.scrubContent` empties every removed prayer row and
/// stamps `source = "system"`, a value the data dictionary did not list for `PrayerLog.source`, so the V19→V20 migration rejected the store.
/// Expected values are written by hand here, never read back from the code.
@Suite(.serialized) @MainActor struct PrayerSourceMigrationTests {
    private func prayerRow(source: String, deleted: Bool) -> PrayerLog {
        let row = PrayerLog(); row.dayKey = "2026-10-01"; row.prayer = "fajr"; row.status = "unrecordedHistory"; row.source = source
        if deleted { row.deletedAt = Date(timeIntervalSince1970: 1_797_000_000) }
        return row
    }

    @Test func aV19StoreWithEmptiedPrayerTombstonesOpensAndKeepsThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MadarPrayerSourceV20-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldID = UUID(), generation = root.appendingPathComponent("Generations/\(oldID.uuidString)")
        try FileManager.default.createDirectory(at: generation, withIntermediateDirectories: true)
        let stamp = Date(timeIntervalSince1970: 1_797_000_000)
        let sources = ["system", "shortcut", "spotlight", "app", "notification"], ids = sources.map { _ in UUID() }
        do {
            let old = try ModelContainer(for: MadarSchemaV19.schema, configurations: [
                ModelConfiguration("synced", schema: Schema(MadarSchemaV19.syncedTypes), url: generation.appendingPathComponent("Madar.store"), cloudKitDatabase: .none),
                ModelConfiguration("deviceOnly", schema: Schema(MadarSchemaV19.deviceTypes), url: root.appendingPathComponent("Device.store"), cloudKitDatabase: .none)])
            old.mainContext.autosaveEnabled = false
            for (index, source) in sources.enumerated() {
                let row = prayerRow(source: source, deleted: index < 3); row.id = ids[index]; row.prayer = ["fajr", "dhuhr", "asr", "maghrib", "isha"][index]
                row.createdAt = stamp; row.updatedAt = stamp; row.writerID = "synthetic-v19"
                old.mainContext.insert(row)
            }
            try old.mainContext.save()
        }
        try DurableFiles.encode(19, to: generation.appendingPathComponent("SchemaVersion.json"))
        try DurableFiles.encode(1, to: root.appendingPathComponent("DeviceSchemaVersion.json"))
        try DurableFiles.encode(GenerationReady(version: 1, generationID: oldID, recordsHash: RecordFingerprint.hash([]), createdAt: stamp), to: generation.appendingPathComponent("GenerationReady.json"))
        try DurableFiles.encode(ManagedPointer(version: 1, generationID: oldID, previousGenerationID: nil, accountHash: nil, cloudKitContainerIdentifier: nil), to: root.appendingPathComponent("ActiveGeneration.json"))

        let upgraded = try ManagedDataStore(root: root)
        #expect(upgraded.binding.generationID != oldID)
        let rows = try upgraded.container.mainContext.fetch(FetchDescriptor<PrayerLog>())
        #expect(rows.count == 5)
        for (index, source) in sources.enumerated() { #expect(rows.first { $0.id == ids[index] }?.source == source) }
    }

    @Test func theMigrationNamesEveryOffendingValueNotJustTheFirst() throws {
        var rows: [DataRecord] = []
        for _ in 0..<3 { rows.append(try prayerRow(source: "bogus", deleted: false).record()) }
        let batch = ImportBatch(); batch.status = "bogus2"
        rows.append(try batch.record())
        let link = ImportLink(); link.source = "bogus3"
        rows.append(try link.record())
        do { try RecordValidator.validateReportingAll(rows); Issue.record("expected a rejection") }
        catch DataError.invalidValue(let message) {
            #expect(message.hasPrefix("5 rows: "))
            #expect(message.contains("PrayerLog.source=bogus ×3"))
            #expect(message.contains("ImportBatch.status=bogus2 ×1"))
            #expect(message.contains("ImportLink.source=bogus3 ×1"))
        }
        // The plain validator keeps throwing the first field name only, as before.
        #expect(throws: DataError.invalidValue("source")) { try RecordValidator.validate(rows) }
    }

    @Test func everyStatusTheLogHandlerCanStampValidates() throws {
        for source in ["app", "notification", "widget", "siri", "control", "shortcut", "spotlight", "system", "import", "aging"] {
            try RecordValidator.validate([prayerRow(source: source, deleted: false).record()])
        }
    }

    /// The real writer, not a hand-made row: whatever the removal pass leaves behind must pass the dictionary.
    @Test func whatThePrayerRecordsRemovalLeavesBehindValidates() throws {
        let container = try MadarContainerFactory.makeInMemory(), context = container.mainContext
        for (index, source) in ["app", "notification", "shortcut"].enumerated() {
            let row = prayerRow(source: source, deleted: false); row.status = index == 0 ? "jamaah" : "qada"; row.heart = "present"
            row.prayer = ["fajr", "dhuhr", "asr"][index]; row.tzID = "Asia/Riyadh"; row.dayPolicy = "prayerDay@1"; row.loggedAt = Date()
            context.insert(row)
        }
        let debt = QadaItem(); debt.prayer = "isha"; debt.originalDayKey = "2026-09-01"; context.insert(debt)
        try context.save()
        let removed = try PrayerHistoryMaintenance.removeAllPrayerRecords(in: context, now: Date(timeIntervalSince1970: 1_798_000_000))
        #expect(removed == 4)
        try RecordValidator.validate(RecordBridge.all(context))
        #expect(try context.fetch(FetchDescriptor<PrayerLog>()).allSatisfy { $0.source == "system" && $0.deletedAt != nil })
    }
}
