import Foundation
import Testing
import CryptoKit
@testable import MadarData

/// Focused review, 29 Nov 2026: with one synced key and a nonce counter that can go back (a phone restored from its own device
/// backup), each file is sealed under its own key, HKDF(key, a random per-file salt), so no nonce repeats under the same key.
struct BackupFileKeyTests {
    @Test func theSameKeyAndNoncePrefixStillSealTwoFilesUnderDifferentKeys() throws {
        let credential = BackupCredential.random()
        let archive = try BackupCodec.archive(records: [], now: Date(timeIntervalSince1970: 1_800_000_000))
        let prefix = Data([0, 0, 0, 1])
        let first = try BackupCodec.seal(archive: archive, credential: credential, noncePrefix: prefix)
        let second = try BackupCodec.seal(archive: archive, credential: credential, noncePrefix: prefix)
        // Same plaintext, key and nonce prefix: a shared nonce under one key would give the same ciphertext.
        #expect(first.suffix(archive.count + 16) != second.suffix(archive.count + 16))
        let a = try BackupCodec.openArchive(first, credential: credential), b = try BackupCodec.openArchive(second, credential: credential)
        #expect(a.header.fileSalt?.count == 32 && b.header.fileSalt?.count == 32 && a.header.fileSalt != b.header.fileSalt)
        #expect(a.files == b.files && a.files["manifest.json"] != nil)
    }

    @Test func aWrongKeyWithTheSameSaltNameCannotOpenTheFile() throws {
        let credential = BackupCredential.random()
        let file = try BackupCodec.seal(archive: BackupCodec.archive(records: []), credential: credential, noncePrefix: Data([9, 9, 9, 9]))
        let impostor = BackupCredential(salt: credential.salt, keyData: BackupCodec.random(count: 32), nextNonceCounter: 0)
        #expect(throws: (any Error).self) { try BackupCodec.openArchive(file, credential: impostor) }
    }
}
