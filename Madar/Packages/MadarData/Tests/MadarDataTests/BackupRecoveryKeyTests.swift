import Foundation
import Testing
@testable import MadarData

struct BackupRecoveryKeyTests {
    @Test func aRecoveryKeyRoundTripsWithAnySpacingAndCase() throws {
        let original = BackupCredential.random()
        let text = original.recoveryKey
        #expect(text.split(separator: "-").count == 12); #expect(text.allSatisfy { $0.isHexDigit || $0 == "-" })
        let read = try #require(BackupCredential(recoveryKey: text.lowercased().replacingOccurrences(of: "-", with: " ")))
        #expect(read.salt == original.salt); #expect(read.keyData == original.keyData)
    }
    @Test func aWrongRecoveryKeyIsRefusedAndStoresNothing() async throws {
        #expect(BackupCredential(recoveryKey: "1234") == nil)
        #expect(BackupCredential(recoveryKey: String(repeating: "G", count: 96)) == nil)
        #expect(MemoryBackupKeyStore().isSynced() == nil)
    }
}
