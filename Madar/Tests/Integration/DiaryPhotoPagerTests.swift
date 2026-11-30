import XCTest
import SwiftData
import MadarCore
import MadarData
import UIKit
@testable import Madar

@MainActor final class DiaryPhotoPagerTests: XCTestCase {
    func testDayPhotosHoldEveryPhotoInOrderAndLeaveOutTheMissingOne() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "DiaryPhotoPager-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try MadarContainerFactory.makeLocal(at: root.appending(path: "Data"))
        let app = try AppSession(container: container, groupDirectory: root)
        let now = Date(), today = GregorianDay.containing(now, in: app.activePlace.timeZone)
        let service = AppDiaryService(app: app, clock: { now })
        app.authorizeProtectedData()
        try await app.applySettingsAndWait(["core.dayStart": .string("midnight")])

        let context = ModelContext(container)
        let first = Media(), second = Media(), missing = Media(), third = Media()
        let pictures = (1...3).map { Self.jpeg(shade: $0) }
        for (media, data) in zip([first, second, third], pictures) { media.kind = "photo"; media.contentType = "image/jpeg"; media.data = data; media.sizeBytes = data.count; context.insert(media) }
        missing.kind = "photo"; missing.contentType = "image/jpeg"; missing.state = "missing"; context.insert(missing)
        let entry = Entry()
        entry.dayKey = today.description; entry.text = "صور من اليوم"; entry.eventAt = now; entry.dayPolicy = "midnight@1"; entry.source = "native"
        entry.attachmentMediaIDs = [first.id, missing.id, second.id, third.id]
        context.insert(entry)
        try context.save()

        let day = try service.day(today)
        XCTAssertEqual(day.photos.map(\.id), [first.id, second.id, third.id], "Every present photo, in the order the day has them")
        XCTAssertEqual(day.photos.map(\.data), pictures)
        XCTAssertEqual(day.missingPhotos, 1, "The missing photo is counted, never shown as a picture")
    }

    private static func jpeg(shade: Int) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).jpegData(withCompressionQuality: 0.8) { canvas in
            UIColor(white: CGFloat(shade) / 4, alpha: 1).setFill(); canvas.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        }
    }
}
