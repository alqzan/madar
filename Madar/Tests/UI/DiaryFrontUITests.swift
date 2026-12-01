import XCTest

/// Owner, 29 Nov 2026: the diary opens on its front: one large write button, a quick line, the same day in earlier years only,
/// today's question and the month (both calendars). No memory-matching menu on the front.
@MainActor final class DiaryFrontUITests: XCTestCase {
    private func launch(_ fixture: String, now: String = "2026-10-15T15:00:00+03:00", unreadablePhoto: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture,
                                 "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": now]
        if unreadablePhoto { app.launchEnvironment["MADAR_UI_DIARY_UNREADABLE_PHOTO"] = "1" }
        app.launch(); return app
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = app.screenshot(), shot = XCTAttachment(screenshot: image)
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
        if let directory = ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? image.pngRepresentation.write(to: url.appendingPathComponent(name + ".png"))
        }
    }

    func testFrontShowsWriteQuickLineAnniversaryAndMonth() throws {
        continueAfterFailure = false
        let app = launch("home")
        let write = app.buttons["diary-write"]
        XCTAssertTrue(write.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.textFields["diary-quick-line"].exists, app.debugDescription)
        // The same date a year earlier; a week or a month ago is not offered here.
        XCTAssertTrue(app.buttons["diary-year-2025-10-15"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["diary-match-menu"].exists, "No matching menu on the front")
        XCTAssertFalse(app.buttons["diary-day-more"].exists, "The front is not today's page")
        capture(app, "OWNER-diary-front-L")
        let month = app.descendants(matching: .any)["diary-front-month"]
        for _ in 0..<4 where !month.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(month.exists, app.debugDescription)
        capture(app, "OWNER-diary-front-month-L")
        let day = app.buttons["diary-front-day-2026-10-03"]
        XCTAssertTrue(day.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["diary-front-day-2026-10-20"].exists && !app.buttons["diary-front-day-2026-10-20"].isEnabled, "A future day cannot be opened")
        day.tapCentre()
        XCTAssertTrue(app.buttons["diary-day-more"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testAnniversaryCardOpensThatDay() throws {
        continueAfterFailure = false
        let app = launch("home")
        let card = app.buttons["diary-year-2025-10-15"]
        XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(card.label.contains("قبل سنة"), card.label)
        card.tap()
        XCTAssertTrue(app.staticTexts["١٥ أكتوبر ٢٠٢٥"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testQuickLineLandsOnTodayWithoutOpeningThePage() throws {
        continueAfterFailure = false
        let app = launch("empty")
        let field = app.textFields["diary-quick-line"]
        XCTAssertTrue(field.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertEqual(app.buttons["diary-write"].label.contains("اكتب مذكرة اليوم"), true, app.buttons["diary-write"].label)
        field.tap(); field.typeText("سطر سريع من الواجهة\n")
        let write = app.buttons["diary-write"]
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "سطر سريع من الواجهة"), object: write)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 10), .completed, write.label)
        XCTAssertTrue(write.label.contains("أكمل مذكرة اليوم"), write.label)
        XCTAssertFalse(app.buttons["diary-day-more"].exists, "The line was added without leaving the front")
        app.buttons["diary-today"].tap()
        XCTAssertTrue(app.staticTexts["سطر سريع من الواجهة"].waitForExistence(timeout: 10), app.debugDescription)
    }
    func testTodaysPhotosPageThroughOneGallery() throws {
        continueAfterFailure = false
        let app = launch("photos")
        let pager = openTodayGallery(in: app)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "diary-photo-page").count, 3, "Three photos; the missing one is not a page")
        XCTAssertEqual(pager.value as? String, "١ من ٣")
        pager.swipeRight()
        // In Arabic (RTL) the next photo is to the left, so the finger moves left to right; the page settles after the swipe.
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "٢ من ٣"), object: pager)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 5), .completed, String(describing: pager.value))

        let photo = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        photo.tap()
        let comment = app.staticTexts["diary-photo-comment-text"]
        XCTAssertTrue(comment.waitForExistence(timeout: 10))
        XCTAssertEqual(comment.label, "قارب قرب الشاطئ.")
        app.buttons["diary-photo-viewer-close"].tap()
        XCTAssertTrue(pager.waitForExistence(timeout: 5))

        photo.press(forDuration: 1)
        let delete = app.buttons["diary-line-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        delete.tap()
        let firstCaption = app.staticTexts["بداية المشي على الكورنيش."].firstMatch
        let secondCaption = app.staticTexts["قارب قرب الشاطئ."].firstMatch
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: secondCaption)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 8), .completed)
        XCTAssertTrue(firstCaption.exists, "The second photo's menu must leave the first photo's entry in place")
    }

    func testUnreadablePhotoStopsLoadingAndKeepsViewerDismissible() {
        continueAfterFailure = false
        let app = launch("photos", unreadablePhoto: true)
        openTodayGallery(in: app).tapCentre()
        XCTAssertTrue(app.staticTexts["diary-photo-unavailable"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "DiaryPhoto-unavailable-L")
        app.buttons["diary-photo-viewer-close"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["diary-photo-pager"].waitForExistence(timeout: 5))
    }

    private func openTodayGallery(in app: XCUIApplication) -> XCUIElement {
        let month = app.descendants(matching: .any)["diary-front-month"]
        for _ in 0..<4 where !month.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        let today = app.buttons["diary-front-day-2026-10-15"]
        XCTAssertTrue(today.waitForExistence(timeout: 10), app.debugDescription)
        today.tapCentre()
        let pager = app.descendants(matching: .any)["diary-photo-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10), app.debugDescription)
        return pager
    }
}
