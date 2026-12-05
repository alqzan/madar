import Foundation
import SwiftData
import Testing
@testable import MadarData

/// 5 Dec 2026: after a Goodreads import the owner's phone showed «تعذّر فتح مدار» at the first launch of schema V20. The V19→V20 migration
/// validates every stored row against the data dictionary, and a Goodreads import had written two values the dictionary did not list:
/// `ImportLink.source = "goodreads"` and `ImportBatch.status = "applied"`. Expected values are written here by hand, never read back from the code.
@Suite(.serialized) @MainActor struct GoodreadsRowsMigrationTests {
    @Test func aV19StoreWithGoodreadsImportRowsOpensAndKeepsThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MadarGoodreadsV20-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let oldID = UUID(), generation = root.appendingPathComponent("Generations/\(oldID.uuidString)")
        try FileManager.default.createDirectory(at: generation, withIntermediateDirectories: true)
        let stamp = Date(timeIntervalSince1970: 1_797_000_000)
        let batchID = UUID(), bookID = UUID(), linkID = UUID()
        do {
            let old = try ModelContainer(for: MadarSchemaV19.schema, configurations: [
                ModelConfiguration("synced", schema: Schema(MadarSchemaV19.syncedTypes), url: generation.appendingPathComponent("Madar.store"), cloudKitDatabase: .none),
                ModelConfiguration("deviceOnly", schema: Schema(MadarSchemaV19.deviceTypes), url: root.appendingPathComponent("Device.store"), cloudKitDatabase: .none)])
            old.mainContext.autosaveEnabled = false
            let batch = ImportBatch(); batch.id = batchID; batch.kind = "goodreads"; batch.status = "applied"; batch.createdAt = stamp; batch.updatedAt = stamp; batch.writerID = "synthetic-v19"
            let book = Book(); book.id = bookID; book.title = "رحلة"; book.createdAt = stamp; book.updatedAt = stamp; book.writerID = "synthetic-v19"
            let link = ImportLink(); link.id = linkID; link.source = "goodreads"; link.sourceModel = "Book"; link.sourceID = "42"; link.targetModel = "Book"
            link.targetID = bookID; link.importBatchID = batchID; link.createdAt = stamp; link.updatedAt = stamp; link.writerID = "synthetic-v19"
            old.mainContext.insert(batch); old.mainContext.insert(book); old.mainContext.insert(link); try old.mainContext.save()
        }
        try DurableFiles.encode(19, to: generation.appendingPathComponent("SchemaVersion.json"))
        try DurableFiles.encode(1, to: root.appendingPathComponent("DeviceSchemaVersion.json"))
        try DurableFiles.encode(GenerationReady(version: 1, generationID: oldID, recordsHash: RecordFingerprint.hash([]), createdAt: stamp), to: generation.appendingPathComponent("GenerationReady.json"))
        try DurableFiles.encode(ManagedPointer(version: 1, generationID: oldID, previousGenerationID: nil, accountHash: nil, cloudKitContainerIdentifier: nil), to: root.appendingPathComponent("ActiveGeneration.json"))

        let upgraded = try ManagedDataStore(root: root)
        #expect(upgraded.binding.generationID != oldID)
        let context = upgraded.container.mainContext
        let link = try #require(try context.fetch(FetchDescriptor<ImportLink>()).first { $0.id == linkID })
        #expect(link.source == "goodreads"); #expect(link.sourceID == "42"); #expect(link.targetID == bookID)
        let batch = try #require(try context.fetch(FetchDescriptor<ImportBatch>()).first { $0.id == batchID })
        #expect(batch.status == "applied")
        #expect(try context.fetch(FetchDescriptor<Book>()).contains { $0.id == bookID && $0.title == "رحلة" })
    }

    @Test func theDictionaryNamesTheValuesAGoodreadsImportWrites() throws {
        let batch = ImportBatch(); batch.kind = "goodreads"; batch.status = "done"
        try RecordValidator.validate([batch.record()])
        batch.status = "applied"
        try RecordValidator.validate([batch.record()])
        let link = ImportLink(); link.source = "goodreads"
        try RecordValidator.validate([link.record()])
    }
}
