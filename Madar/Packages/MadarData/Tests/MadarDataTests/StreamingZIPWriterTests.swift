import Foundation
import Testing
@testable import MadarData

struct StreamingZIPWriterTests {
    @Test func aStreamedArchiveReadsBackLikeTheInMemoryOne() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stream-" + UUID().uuidString + ".zip"); defer { try? FileManager.default.removeItem(at: url) }
        let big = Data((0..<300_000).map { UInt8($0 % 251) })
        let writer = try StreamingZIPWriter(url: url, protection: .none)
        #expect(try writer.add("days/2026-10-15.md", Data("# يوم".utf8)))
        #expect(try writer.add("media/photo.jpeg", big))
        #expect(try !writer.add("media/photo.jpeg", big), "the same path is written once")
        try writer.finish()
        let bytes = try Data(contentsOf: url)
        let reference = try DiaryExportArchive.encode(["days/2026-10-15.md": Data("# يوم".utf8), "media/photo.jpeg": big])
        #expect(bytes.count == reference.count, "streamed \(bytes.count) vs reference \(reference.count)")
        let files = try DiaryExportArchive.files(bytes)
        #expect(files.count == 2); #expect(files["media/photo.jpeg"] == big); #expect(files["days/2026-10-15.md"] == Data("# يوم".utf8))
    }
    @Test func anUnsafePathIsRefused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stream-" + UUID().uuidString + ".zip"); defer { try? FileManager.default.removeItem(at: url) }
        let writer = try StreamingZIPWriter(url: url, protection: .none)
        #expect(throws: DataError.self) { try writer.add("../escape", Data()) }
    }
}
