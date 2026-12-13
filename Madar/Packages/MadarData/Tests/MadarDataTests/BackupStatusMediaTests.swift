import Foundation
import Testing
@testable import MadarData

/// Dec 2026: the backup status says whether the copy is whole. Older status files (no media fields) must still decode.
struct BackupStatusMediaTests {
    @Test func anOlderStatusFileWithoutMediaFieldsStillDecodes() throws {
        let old = #"{"lastSuccessAt":0,"lastResult":"success","localOnly":true}"#
        let status = try JSONDecoder().decode(BackupStatus.self, from: Data(old.utf8))
        #expect(status.mediaLost == nil && status.mediaCloudOnly == nil)
        #expect(status.lastResult == "success")
    }

    @Test func mediaCountsRoundTrip() throws {
        let status = BackupStatus(lastSuccessAt: Date(timeIntervalSince1970: 0), lastResult: "success", localOnly: false, mediaLost: 2, mediaCloudOnly: 5)
        let back = try JSONDecoder().decode(BackupStatus.self, from: try JSONEncoder().encode(status))
        #expect(back.mediaLost == 2 && back.mediaCloudOnly == 5)
    }
}
