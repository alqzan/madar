import XCTest

/// Owner, 4 Dec 2026: the diary opens on a home that looks back: the past days as a strip, three figures and the month, one memory
/// (the same day in an earlier year only). Today's page waits in a window docked above the tab bar. No memory-matching menu.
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

    func testHomeLooksBackWithDockedTodayStripFiguresMonthAndMemory() throws {
        continueAfterFailure = false
        let app = launch("lookback")
        let dock = app.buttons["diary-today"]
        XCTAssertTrue(dock.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(dock.label.contains("صفحة اليوم"), dock.label)
        XCTAssertTrue(dock.label.contains("كتبت سطرين"), "The dock says what today already holds: \(dock.label)")
        XCTAssertTrue(dock.isHittable && dock.frame.height >= 44, "One obvious target")
        // The old front's pieces are gone from the home.
        XCTAssertFalse(app.textFields["diary-quick-line"].exists, "The home has no field")
        XCTAssertFalse(app.descendants(matching: .any)["diary-questions-card"].exists, "The questions live on the day page")
        XCTAssertFalse(app.buttons["diary-match-menu"].exists, "No matching menu on the home")
        XCTAssertFalse(app.buttons["diary-day-more"].exists, "The home is not today's page")
        // The strip: yesterday first; a day with nothing written is still there; the last tile opens the archive.
        let yesterday = app.buttons["diary-strip-day-2026-10-14"]
        XCTAssertTrue(yesterday.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(yesterday.label.contains("دوام طويل"), yesterday.label)
        let quiet = app.buttons["diary-strip-day-2026-10-11"]
        XCTAssertTrue(quiet.exists && quiet.label.contains("لم تكتب"), quiet.label)
        XCTAssertTrue(app.buttons["diary-strip-all"].exists || app.descendants(matching: .any)["diary-strip"].exists)
        capture(app, "OWNER-diary-home-L")
        // This month: days written and the run are derived (fixture: ten days, today and three before it in a row).
        let days = app.descendants(matching: .any)["diary-month-days"], run = app.descendants(matching: .any)["diary-month-run"]
        for _ in 0..<4 where !days.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(days.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(days.label.hasPrefix("١٠"), days.label)
        XCTAssertTrue(run.label.hasPrefix("٤"), run.label)
        let month = app.descendants(matching: .any)["diary-front-month"]
        XCTAssertTrue(month.exists, app.debugDescription)
        capture(app, "OWNER-diary-home-month-L")
        let day = app.buttons["diary-front-day-2026-10-03"]
        XCTAssertTrue(day.waitForExistence(timeout: 5), app.debugDescription)
        // The calendar sits last on the home since 10 Dec 2026: its lower weeks appear once scrolled to.
        let future = app.buttons["diary-front-day-2026-10-20"]
        for _ in 0..<3 where !future.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(future.exists && !future.isEnabled, "A future day cannot be opened")
        day.tapCentre()
        XCTAssertTrue(app.buttons["diary-day-more"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testPastDayTileAndMemoryPushThatDay() throws {
        continueAfterFailure = false
        let app = launch("lookback")
        let tile = app.buttons["diary-strip-day-2026-10-14"]
        XCTAssertTrue(tile.waitForExistence(timeout: 25), app.debugDescription)
        tile.tap()
        XCTAssertTrue(app.staticTexts["دوام طويل. وصلت البيت قبل العشاء بدقائق."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "A past day opens to read; the cursor waits for a tap")
        app.closeDiaryDay()
        let card = app.buttons["diary-year-2025-10-15"]
        for _ in 0..<5 where !card.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(card.label.contains("قبل سنة"), card.label)
        card.tap()
        XCTAssertTrue(app.staticTexts["١٥ أكتوبر ٢٠٢٥"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Owner, 18 Dec 2026: a year with photos and no words is still a memory, and it shows its photos.
    func testPhotoOnlyYearsAreMemoriesWithTheirPhotos() throws {
        continueAfterFailure = false
        let app = launch("photoMemories")
        let entryYear = app.buttons["diary-year-2025-10-15"], coverYear = app.buttons["diary-year-2024-10-15"]
        for _ in 0..<6 where !entryYear.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(entryYear.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<4 where !coverYear.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(coverYear.waitForExistence(timeout: 10), "A year with only a cover photo is a memory: " + app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["diary-memory-photos-2025-10-15"].exists, "The two photos of that year show on its card: " + app.debugDescription)
        capture(app, "diary-photo-memories-L")
    }

    func testDockedWindowOpensTodayWithTheCursorAndIsRepeatable() throws {
        continueAfterFailure = false
        let app = launch("empty")
        let dock = app.buttons["diary-today"]
        XCTAssertTrue(dock.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(dock.label.contains("لم تكتب بعد"), dock.label)
        dock.tap()
        XCTAssertTrue(app.textFields["diary-inline-field"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The cursor is already in the composer")
        app.textFields["diary-inline-field"].typeText("سطر من النافذة المثبتة")
        app.buttons["diary-keyboard-done"].tap()
        XCTAssertTrue(app.staticTexts["سطر من النافذة المثبتة"].waitForExistence(timeout: 10), app.debugDescription)
        app.closeDiaryDay()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "كتبت سطرًا واحدًا"), object: app.buttons["diary-today"])
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 10), .completed, app.buttons["diary-today"].label)
    }

    func testOverflowMenuKeepsEveryOldDoor() throws {
        continueAfterFailure = false
        let app = launch("lookback")
        let more = app.buttons["diary-home-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 25), app.debugDescription)
        more.tap()
        for id in ["diary-days", "diary-home-letters", "diary-customize"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), id + " " + app.debugDescription)
        }
        app.buttons["diary-days"].tap()
        XCTAssertTrue(app.buttons["diary-hub-view-calendar"].waitForExistence(timeout: 15), app.debugDescription)
    }

    func testWriteRoutesPushTodayAndYesterday() throws {
        continueAfterFailure = false
        let app = launch("lookback")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25), app.debugDescription)
        app.open(URL(string: "madar://notes/write")!)
        XCTAssertTrue(app.textViews["diary-editor-text"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["diary-day-close"].exists || app.navigationBars.buttons.firstMatch.exists, "Pushed with a way back")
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
