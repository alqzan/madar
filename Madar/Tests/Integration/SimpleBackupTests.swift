import XCTest
import CryptoKit
import Security
import SwiftData
import MadarCore
import MadarData
@testable import Madar

/// Owner, 29 Nov 2026: backups with no password, one key on every iPhone of the owner's account (iCloud Keychain),
/// and «استعد نسخة» on another phone. Synthetic stores and a test-only Keychain service; nothing of the owner's is touched.
@MainActor final class SimpleBackupTests: XCTestCase {
    private var service = ""
    override func setUp() { service = "com.alqzan.madar2.backup.test." + UUID().uuidString }
    override func tearDown() {
        for sync in [kCFBooleanTrue!, kCFBooleanFalse!] {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrSynchronizable as String: sync] as CFDictionary)
        }
    }
    /// What a new iPhone has: the synced keys, but none of this phone's own items (which key it writes with, its nonce counter).
    private func forgetThisPhone() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrSynchronizable as String: kCFBooleanFalse!] as CFDictionary)
    }

    func testANewPhoneGetsTheSameKeyButNeverTheSameNonceCounter() throws {
        let first = SyncedBackupKeyStore(service: service)
        XCTAssertNil(try first.load())
        let key = BackupCredential.random()
        XCTAssertEqual(key.salt.count, 16); XCTAssertEqual(key.keyData.count, 32)
        try first.save(key)
        let mine = try XCTUnwrap(first.load())
        XCTAssertEqual(mine.salt, key.salt); XCTAssertEqual(mine.keyData, key.keyData)
        XCTAssertEqual(mine.nextNonceCounter, key.nextNonceCounter, "This phone keeps its own counter")
        forgetThisPhone()
        let other = try XCTUnwrap(SyncedBackupKeyStore(service: service).load())
        XCTAssertEqual(other.salt, key.salt, "The new phone opens the same backups with no password")
        XCTAssertEqual(other.keyData, key.keyData)
        // Each phone starts its own counter at a random point: the two never reserve the same nonce prefix
        // (a phone makes a few hundred backups a decade; the starts are drawn from four billion).
        XCTAssertGreaterThan(abs(Int64(other.nextNonceCounter) - Int64(mine.nextNonceCounter)), 1_000)
    }

    func testAPhoneThatMadeItsOwnKeyKeepsTheOldOneToo() throws {
        let store = SyncedBackupKeyStore(service: service)
        let old = BackupCredential.random(); try store.save(old)
        forgetThisPhone()
        // A new phone that made a key before iCloud delivered the old one adds a second key; the first is never overwritten.
        let fresh = BackupCredential.random(); try store.save(fresh)
        XCTAssertEqual(try store.load()?.salt, fresh.salt, "This phone writes with its own key")
        XCTAssertEqual(Set(try store.candidates().map(\.salt)), [old.salt, fresh.salt], "Both keys still open their backups")
        try store.remove()
        XCTAssertEqual(try store.candidates().count, 2, "Forgetting this phone's choice never deletes a key")
    }

    /// Focused review: turning iCloud Keychain off («احذف من الآيفون») or signing out deletes the synced copy; this phone keeps its own.
    func testTurningICloudKeychainOffKeepsThisPhonesKey() throws {
        let store = SyncedBackupKeyStore(service: service)
        let key = BackupCredential.random(); try store.save(key)
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrSynchronizable as String: kCFBooleanTrue!] as CFDictionary)
        let kept = try XCTUnwrap(store.load())
        XCTAssertEqual(kept.salt, key.salt); XCTAssertEqual(kept.keyData, key.keyData)
    }

    func testBackupNowNeedsNoPasswordAndRestoresOnAnotherPhone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SimpleBackup-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstStore = try ManagedDataStore(root: root.appendingPathComponent("PhoneA"))
        let firstApp = try AppSession(container: firstStore.container, managedStore: firstStore, groupDirectory: root.appendingPathComponent("GroupA"))
        ExportPrivacyTestHarness.install(on: firstApp)
        let first = AppBackupService(session: firstApp, store: firstStore, backupDirectory: root.appendingPathComponent("BackupsA"), keyStore: SyncedBackupKeyStore(service: service))
        let context = ModelContext(firstStore.container)
        let entry = Entry(); entry.dayKey = "2026-11-20"; entry.text = "سطر من الآيفون القديم"; context.insert(entry); try context.save()
        let entryID = entry.id
        try await first.backupNow(progress: { _ in })
        let files = try await first.restorableBackups()
        XCTAssertEqual(files.count, 1); XCTAssertFalse(try XCTUnwrap(files.first).inICloud)

        forgetThisPhone()
        let secondStore = try ManagedDataStore(root: root.appendingPathComponent("PhoneB"))
        let secondApp = try AppSession(container: secondStore.container, managedStore: secondStore, groupDirectory: root.appendingPathComponent("GroupB"))
        ExportPrivacyTestHarness.install(on: secondApp)
        let second = AppBackupService(session: secondApp, store: secondStore, backupDirectory: root.appendingPathComponent("BackupsB"), keyStore: SyncedBackupKeyStore(service: service))
        let local = Entry(); local.dayKey = "2026-11-28"; local.text = "سطر كُتب في الجديد"; ModelContext(secondStore.container).insert(local)
        try local.modelContext?.save()
        let localID = local.id
        let result = try await second.restore(file: try XCTUnwrap(files.first), progress: { _ in })
        XCTAssertGreaterThan(result.restoredCount, 0)
        let check = ModelContext(secondApp.container)
        let entries = try check.fetch(FetchDescriptor<Entry>())
        XCTAssertEqual(entries.first { $0.id == entryID }?.text, "سطر من الآيفون القديم", "The old phone's line arrives with no password")
        XCTAssertNil(entries.first { $0.id == localID }?.deletedAt, "Restoring adds; nothing written on the new phone is deleted")
    }
    /// A photo whose file did not come back after a restore («missing») is carried as a row without bytes; it must never stop
    /// the backup (the photo beside it is carried whole).
    func testAMissingPhotoNeverStopsTheBackup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SimpleBackupMedia-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try ManagedDataStore(root: root.appendingPathComponent("Phone"))
        let app = try AppSession(container: store.container, managedStore: store, groupDirectory: root.appendingPathComponent("Group"))
        ExportPrivacyTestHarness.install(on: app)
        let backup = AppBackupService(session: app, store: store, backupDirectory: root.appendingPathComponent("Backups"), keyStore: SyncedBackupKeyStore(service: service))
        let context = ModelContext(store.container)
        let missing = Media(); missing.kind = "photo"; missing.contentType = "image/jpeg"; missing.state = "missing"; context.insert(missing)
        let unhashed = Media(); unhashed.kind = "photo"; unhashed.contentType = "image/jpeg"; unhashed.data = Data([1, 2, 3]); unhashed.sizeBytes = 3
        unhashed.sha256 = SHA256.hash(data: Data([1, 2, 3])).map { String(format: "%02x", $0) }.joined(); context.insert(unhashed)
        let entry = Entry(); entry.dayKey = "2026-11-20"; entry.text = "صورة"; entry.attachmentMediaIDs = [missing.id, unhashed.id]; context.insert(entry)
        try context.save()
        try await backup.backupNow(progress: { _ in })
        let files = try await backup.restorableBackups()
        XCTAssertEqual(files.count, 1)
    }
}
