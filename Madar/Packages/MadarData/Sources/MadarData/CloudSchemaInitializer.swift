#if DEBUG
import CoreData
import Foundation
import SwiftData

/// Owner, 22 Nov 2026 (iCloud sync live): creates every synced record type in the CloudKit **Development** environment so the
/// schema can then be deployed to Production for TestFlight builds. It works on a throwaway store in a temporary folder and
/// never opens, reads or uploads a real Madar store; Core Data writes one sample record per type and deletes it again.
/// Debug builds only: a release build never contains it.
public enum MadarCloudSchemaInitializer {
    public static func initializeDevelopmentSchema(containerIdentifier: String) throws -> [String] {
        guard containerIdentifier.hasPrefix("iCloud.") else { throw DataError.invalidValue("container") }
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: MadarSchema.syncedTypes) else { throw DataError.invalidValue("model") }
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarCloudSchema-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let description = NSPersistentStoreDescription(url: root.appending(path: "Schema.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
        description.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "MadarCloudSchema", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        try container.initializeCloudKitSchema(options: [])
        for store in container.persistentStoreCoordinator.persistentStores { try container.persistentStoreCoordinator.remove(store) }
        return model.entities.compactMap(\.name).sorted()
    }
}

/// Two-store sync trial (owner, 10 Dec 2026: «تأكد أن المزامنة شغالة»): two throwaway stores mirror the same CloudKit **Development**
/// container the way two devices would. A uniquely named sample record is written in store A, must arrive in store B through CloudKit,
/// and its deletion must arrive too. No real Madar store is opened; the report lists the real CloudKit export/import events.
public enum MadarCloudSyncTrial {
    private final class Lines: @unchecked Sendable {
        private let lock = NSLock(); private var items: [String] = []
        func add(_ line: String) { lock.lock(); items.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }
    public static func run(containerIdentifier: String, timeout: TimeInterval = 150) async throws -> [String] {
        guard containerIdentifier.hasPrefix("iCloud.") else { throw DataError.invalidValue("container") }
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: MadarSchema.syncedTypes) else { throw DataError.invalidValue("model") }
        let root = FileManager.default.temporaryDirectory.appending(path: "MadarCloudTrial-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func make(_ name: String) throws -> NSPersistentCloudKitContainer {
            let description = NSPersistentStoreDescription(url: root.appending(path: "\(name).store"))
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
            description.shouldAddStoreAsynchronously = false
            let container = NSPersistentCloudKitContainer(name: "Trial\(name)", managedObjectModel: model)
            container.persistentStoreDescriptions = [description]
            var failure: Error?
            container.loadPersistentStores { _, error in failure = error }
            if let failure { throw failure }
            return container
        }
        let a = try make("A")
        var pulls = 0
        let log = Lines()
        let observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: nil) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil else { return }
            let which = (event.storeIdentifier == a.persistentStoreCoordinator.persistentStores.first?.identifier) ? "A" : "device"
            let line = "\(which) \(event.type) \(event.succeeded ? "ok" : "FAILED \(event.error.map { "\($0)" } ?? "?")")"
            log.add(line)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        guard let entity = model.entities.first(where: { $0.attributesByName["name"]?.attributeType == .stringAttributeType }) ?? model.entities.first(where: { $0.attributesByName["title"]?.attributeType == .stringAttributeType }),
              let entityName = entity.name else { throw DataError.invalidValue("entity") }
        let key = entity.attributesByName["name"] != nil ? "name" : "title"
        let marker = "MADAR-TRIAL-\(UUID().uuidString)"
        func count(_ c: NSPersistentCloudKitContainer) throws -> Int {
            let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
            request.predicate = NSPredicate(format: "%K == %@", key, marker)
            let ctx = c.newBackgroundContext()
            return try ctx.performAndWait { try ctx.count(for: request) }
        }
        let context = a.newBackgroundContext()
        try context.performAndWait {
            let object = NSEntityDescription.insertNewObject(forEntityName: entityName, into: context)
            object.setValue(marker, forKey: key)
            try context.save()
        }
        func wait(_ what: String, until condition: () async throws -> Bool) async throws -> Double {
            let start = Date()
            while Date().timeIntervalSince(start) < timeout {
                if try await condition() { return Date().timeIntervalSince(start) }
                try await Task.sleep(for: .seconds(2))
            }
            throw DataError.invalidValue("timeout waiting for \(what); events: \(log.all.joined(separator: " | "))")
        }
        // A second device that signs in later does a full pull; each probe is a brand-new empty store reading what CloudKit holds.
        func freshDeviceSees() async throws -> Int {
            pulls += 1
            let fresh = try make("D\(pulls)")
            defer { for store in fresh.persistentStoreCoordinator.persistentStores { try? fresh.persistentStoreCoordinator.remove(store) } }
            try await Task.sleep(for: .seconds(15))
            return try count(fresh)
        }
        let arrival = try await wait("record to reach a fresh device") { try await freshDeviceSees() == 1 }
        try context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
            request.predicate = NSPredicate(format: "%K == %@", key, marker)
            for object in try context.fetch(request) { context.delete(object) }
            try context.save()
        }
        let removal = try await wait("deletion to reach a fresh device") { try await freshDeviceSees() == 0 }
        for c in [a] { for store in c.persistentStoreCoordinator.persistentStores { try c.persistentStoreCoordinator.remove(store) } }
        return ["entity=\(entityName)", "arrival_seconds=\(Int(arrival))", "deletion_seconds=\(Int(removal))"] + log.all
    }
}
#endif
