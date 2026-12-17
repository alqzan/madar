import Foundation
import Security
import CryptoKit

/// Derived key and salt only. The passphrase is never persisted.
public struct BackupCredential: Codable, Sendable, Equatable {
    public let salt: Data; public let keyData: Data; public var nextNonceCounter: UInt64
    public static func derive(passphrase: String) throws -> BackupCredential {
        guard passphrase.count >= 10 else { throw DataError.invalidValue("backup passphrase requires at least 10 characters") }
        let salt = BackupCodec.random(count:16); let key = try BackupCodec.derive(passphrase:passphrase,salt:salt,iterations:600000)
        let data = key.withUnsafeBytes { Data($0) }
        return .init(salt:salt,keyData:data,nextNonceCounter:UInt64(UInt32.random(in:0...(UInt32.max-1_000_000))))
    }
    /// Owner, 29 Nov 2026 («بلا كلمة مرور»): a random key, never derived from anything typed. The header still records a
    /// 16-byte salt, which here only names the key so a backup finds it again (`BackupCodec.openArchive` matches on it).
    public static func random() -> BackupCredential {
        .init(salt: BackupCodec.random(count: 16), keyData: BackupCodec.random(count: 32), nextNonceCounter: randomCounterStart())
    }
    static func randomCounterStart() -> UInt64 { UInt64(UInt32.random(in: 0...(UInt32.max - 1_000_000))) }
    mutating func reserveNoncePrefix() throws -> Data {
        guard salt.count == 16, keyData.count == 32, nextNonceCounter <= UInt64(UInt32.max) else { throw BackupOperationError.nonceExhausted }
        let prefix = BackupCodec.integer(nextNonceCounter,bytes:4); nextNonceCounter += 1; return prefix
    }
}
/// Hidden problem 7: the encryption key lives only in the Keychain. A recovery key is the same key written as text, so the owner can keep it
/// outside the phone (a note, a password manager) and open the backups on a phone whose iCloud Keychain never delivered the key.
public extension BackupCredential {
    var recoveryKey: String {
        let hex = (salt + keyData).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 8).map { i in
            let start = hex.index(hex.startIndex, offsetBy: i); return String(hex[start..<hex.index(start, offsetBy: 8)])
        }.joined(separator: "-")
    }
    /// Reads a recovery key typed or pasted with any spacing or case; nil when it is not exactly one key.
    init?(recoveryKey text: String) {
        let hex = text.filter(\.isHexDigit)
        guard hex.count == 96, hex.allSatisfy({ $0.isASCII }) else { return nil }
        var bytes: [UInt8] = []; var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2); guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte); index = next
        }
        self.init(salt: Data(bytes[0..<16]), keyData: Data(bytes[16..<48]), nextNonceCounter: BackupCredential.randomCounterStart())
    }
}
public protocol BackupKeyStore: Sendable {
    func exists() throws -> Bool; func load() throws -> BackupCredential?; func save(_ credential: BackupCredential) throws; func remove() throws
    /// Every key that may open a backup (another iPhone's key synced here too). The default is the current key only.
    func candidates() throws -> [BackupCredential]
}
public extension BackupKeyStore { func candidates() throws -> [BackupCredential] { try load().map { [$0] } ?? [] } }
public extension BackupKeyStore {
    /// Whether the current key also sits in iCloud Keychain (so a new phone gets it). nil: this store cannot tell.
    func isSynced() -> Bool? { nil }
}
/// Explicit local test dependency. Does not access the system Keychain.
public final class MemoryBackupKeyStore: BackupKeyStore, @unchecked Sendable {
    private let lock = NSLock(); private var credential: BackupCredential?
    public init() {}
    public func exists() throws -> Bool { lock.lock(); defer { lock.unlock() }; return credential != nil }
    public func load() throws -> BackupCredential? { lock.lock(); defer { lock.unlock() }; return credential }
    public func save(_ credential: BackupCredential) throws { lock.lock(); defer { lock.unlock() }; self.credential = credential }
    public func remove() throws { lock.lock(); defer { lock.unlock() }; credential = nil }
}
public final class KeychainBackupKeyStore: BackupKeyStore, Sendable {
    private let service: String; private let account: String
    public init(service: String = "app.madar.backup",account: String = "derived-backup-key-v1") { self.service = service; self.account = account }
    private var query: [String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false] }
    /// Presence only: never asks Keychain to return credential bytes.
    public func exists() throws -> Bool {
        var attributes = query
        attributes[kSecReturnAttributes as String] = true
        attributes[kSecReturnData as String] = false
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(attributes as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw DataError.invalidValue("backup key unavailable (\(status))") }
        return true
    }
    public func load() throws -> BackupCredential? {
        var attributes = query; attributes[kSecReturnData as String] = true; attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(attributes as CFDictionary,&result)
        if status == errSecItemNotFound { return nil }; guard status == errSecSuccess, let data = result as? Data else { throw DataError.invalidValue("backup key unavailable (\(status))") }
        let credential = try JSONDecoder().decode(BackupCredential.self,from:data)
        guard credential.keyData.count == 32, credential.salt.count == 16 else { throw DataError.invalidBackup }; return credential
    }
    public func save(_ credential: BackupCredential) throws {
        let data = try JSONEncoder().encode(credential)
        let update: [String:Any] = [kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary,update as CFDictionary)
        if result == errSecItemNotFound {
            var insert = query; for (key,value) in update { insert[key] = value }
            let status = SecItemAdd(insert as CFDictionary,nil); guard status == errSecSuccess else { throw DataError.invalidValue("backup key write unavailable (\(status))") }
        } else if result != errSecSuccess { throw DataError.invalidValue("backup key write unavailable (\(result))") }
    }
    public func remove() throws { let status = SecItemDelete(query as CFDictionary); guard status == errSecSuccess || status == errSecItemNotFound else { throw DataError.invalidValue("backup key deletion unavailable (\(status))") } }
}

/// Owner, 29 Nov 2026: one key on all of the owner's iPhones, so a backup restores on a new phone with no password.
/// The key (salt + 32 bytes) is a synchronizable Keychain item, one item per key: a phone that makes its own key before iCloud
/// has delivered the old one adds a second item and never overwrites the first, and both keep opening their backups.
/// The nonce counter is never synced. It lives in a this-device-only item per key, starting at a random point on each phone, so two
/// phones sharing a key never reserve the same nonce prefix from a last-writer-wins copy of the counter. Which key this phone writes
/// with is a this-device-only pointer too.
public final class SyncedBackupKeyStore: BackupKeyStore, Sendable {
    private let service: String
    public init(service: String) { self.service = service }

    private struct StoredKey: Codable { let salt: Data; let keyData: Data }
    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    // MARK: Keychain primitives
    private func base(_ account: String?, synchronizable: Any) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrSynchronizable as String: synchronizable]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }
    private func readLocal(_ account: String) throws -> Data? {
        var query = base(account, synchronizable: false); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw DataError.invalidValue("backup key unavailable (\(status))") }
        return data
    }
    private func writeLocal(_ account: String, _ data: Data) throws {
        let query = base(account, synchronizable: false)
        let update: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if result == errSecItemNotFound {
            var insert = query; for (key, value) in update { insert[key] = value }
            let status = SecItemAdd(insert as CFDictionary, nil); guard status == errSecSuccess else { throw DataError.invalidValue("backup key write unavailable (\(status))") }
        } else if result != errSecSuccess { throw DataError.invalidValue("backup key write unavailable (\(result))") }
    }
    /// All keys, synced or (where iCloud Keychain is unavailable) kept on this device, newest first.
    private func keys() throws -> [BackupCredential] {
        var query = base(nil, synchronizable: kSecAttrSynchronizableAny)
        query[kSecReturnData as String] = true; query[kSecReturnAttributes as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?; let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw DataError.invalidValue("backup key unavailable (\(status))") }
        return rows.compactMap { row -> (BackupCredential, Date)? in
            guard let account = row[kSecAttrAccount as String] as? String, account.hasPrefix("key-") || account.hasPrefix("localkey-"), let data = row[kSecValueData as String] as? Data,
                  let key = try? JSONDecoder().decode(StoredKey.self, from: data), key.salt.count == 16, key.keyData.count == 32 else { return nil }
            return (BackupCredential(salt: key.salt, keyData: key.keyData, nextNonceCounter: 0), row[kSecAttrCreationDate as String] as? Date ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.map(\.0).reduce(into: [BackupCredential]()) { unique, key in
            if !unique.contains(where: { $0.salt == key.salt }) { unique.append(key) }
        }
    }
    private func addKey(_ credential: BackupCredential) throws {
        let data = try JSONEncoder().encode(StoredKey(salt: credential.salt, keyData: credential.keyData))
        let account = "key-" + Self.hex(credential.salt)
        var insert = base(account, synchronizable: true)
        insert[kSecValueData as String] = data; insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        var status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            // No iCloud Keychain here (a test build): the key stays on this device and still works.
            insert = base(account, synchronizable: false)
            insert[kSecValueData as String] = data; insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw DataError.invalidValue("backup key write unavailable (\(status))") }
        // Focused review, 29 Nov 2026: iOS deletes synced items when iCloud Keychain is turned off («احذف من الآيفون») or the owner signs out.
        // A this-device-only copy keeps this phone's backups readable either way.
        var local = base("localkey-" + Self.hex(credential.salt), synchronizable: false)
        local[kSecValueData as String] = data; local[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let localStatus = SecItemAdd(local as CFDictionary, nil)
        guard localStatus == errSecSuccess || localStatus == errSecDuplicateItem else { throw DataError.invalidValue("backup key write unavailable (\(localStatus))") }
    }

    // MARK: BackupKeyStore
    public func exists() throws -> Bool { try load() != nil }
    public func load() throws -> BackupCredential? {
        let all = try keys()
        let chosen: BackupCredential?
        if let pointer = try readLocal("current"), let match = all.first(where: { $0.salt == pointer }) { chosen = match }
        else { chosen = all.first }
        guard var credential = chosen else { return nil }
        if let raw = try readLocal("counter-" + Self.hex(credential.salt)), raw.count == 8 {
            credential.nextNonceCounter = raw.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        } else { credential.nextNonceCounter = BackupCredential.randomCounterStart() }
        return credential
    }
    public func save(_ credential: BackupCredential) throws {
        guard credential.salt.count == 16, credential.keyData.count == 32 else { throw DataError.invalidBackup }
        // Both copies (synced and this phone's), every time: adding an existing one is a no-op, and a copy iOS removed comes back.
        try addKey(credential)
        var counter = credential.nextNonceCounter
        try writeLocal("counter-" + Self.hex(credential.salt), Data(bytes: &counter, count: 8))
        try writeLocal("current", credential.salt)
    }
    /// Forgets which key this phone writes with. The keys themselves stay: they open backups made on every phone.
    public func remove() throws {
        for account in ["current"] { let status = SecItemDelete(base(account, synchronizable: false) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw DataError.invalidValue("backup key deletion unavailable (\(status))") } }
    }
    public func candidates() throws -> [BackupCredential] { try keys() }
    /// True when the current key has a synchronizable Keychain copy; false when it exists only on this device (iCloud Keychain off).
    public func isSynced() -> Bool? {
        guard let current = try? load() else { return nil }
        var query = base("key-" + Self.hex(current.salt), synchronizable: true)
        query[kSecReturnAttributes as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound { return false }
        return nil
    }
}
