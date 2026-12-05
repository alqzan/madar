import XCTest

/// 4 Dec: the room opens on a home that looks back; today's page waits in a docked window and is pushed with the cursor in its field; the composer grows in place.
@MainActor final class DiaryHomeTodayUITests: XCTestCase {
    private func launch(_ fixture: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch(); return app
    }
    private func capture(_ app: XCUIApplication, _ name: String) { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot) }

    func testDockQuotesWhenTheLatestLineWasAndOpensToday() throws {
        continueAfterFailure = false
        let app = launch("entryRoute")
        let dock = app.buttons["diary-today"]
        XCTAssertTrue(dock.waitForExistence(timeout: 25), app.debugDescription)
        // 4 Dec: one docked window; it says how much is already written today and when the last line was.
        XCTAssertTrue(dock.label.contains("كتبت سطرين"), dock.label)
        XCTAssertEqual(app.buttons.matching(identifier: "diary-today").count, 1, "One write control on screen")
        capture(app, "B-home-dock-L")
        dock.tap()
        XCTAssertTrue(app.staticTexts["diary-day-title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["السطر الثاني في اليوم نفسه"].waitForExistence(timeout: 10))
    }
    func testDockOpensTodayWithTheComposerFocused() throws {
        continueAfterFailure = false
        let app = launch("entryRoute")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25)); app.buttons["diary-today"].tap()
        XCTAssertTrue(app.textFields["diary-inline-field"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The cursor is already in the composer")
    }
    func testEmptyTodayInvitesTheFirstLine() throws {
        continueAfterFailure = false
        let app = launch("empty")
        let dock = app.buttons["diary-today"]
        XCTAssertTrue(dock.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(dock.label.contains("لم تكتب بعد"), dock.label)
    }
    func testMemoryLineOpensThatDay() throws {
        continueAfterFailure = false
        let app = launch("home")
        let year = app.buttons["diary-year-2025-10-15"]
        for _ in 0..<5 where !year.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(year.waitForExistence(timeout: 25), app.debugDescription)
        year.tap()
        XCTAssertTrue(app.staticTexts["diary-day-title"].waitForExistence(timeout: 10))
    }

    // MARK: Composer that grows

    func testExpandTypeDoneWritesTheLine() throws {
        continueAfterFailure = false
        let app = launch("entryRoute")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25)); app.buttons["diary-today"].tap()
        let field = app.textFields["diary-inline-field"]; XCTAssertTrue(field.waitForExistence(timeout: 15))
        app.buttons["diary-day-write"].tap()
        let editor = app.textViews["diary-editor-text"]; XCTAssertTrue(editor.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(field.exists, "Grown, the quiet field gives way to the writing surface")
        editor.tap(); editor.typeText("نص يبقى بعد الطيّ")
        capture(app, "B-composer-expanded-L")
        app.buttons["diary-editor-save"].tap()   // 14 Nov: «تمّ» folds the surface and the words become the line
        XCTAssertTrue(app.staticTexts["نص يبقى بعد الطيّ"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.textViews["diary-editor-text"].exists)
    }
    func testExpandSendCommitsLikeTheQuietField() throws {
        continueAfterFailure = false
        let app = launch("entryRoute")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25)); app.buttons["diary-today"].tap()
        XCTAssertTrue(app.textFields["diary-inline-field"].waitForExistence(timeout: 15))
        app.buttons["diary-day-write"].tap()
        let editor = app.textViews["diary-editor-text"]; XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap(); editor.typeText("سطر من الورقة الكبيرة")
        app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(app.staticTexts["سطر من الورقة الكبيرة"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.textFields["diary-inline-field"].waitForExistence(timeout: 10), "The composer is folded again after sending")
        XCTAssertEqual((app.textFields["diary-inline-field"].value as? String) ?? "", "اكتب ما تيسّر…", "The field is empty after the commit")
    }
    func testNotesWriteRouteOpensTodayWithTheComposerGrown() throws {
        continueAfterFailure = false
        let app = launch("entryRoute")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25))
        app.open(URL(string: "madar://notes/write")!)
        XCTAssertTrue(app.textViews["diary-editor-text"].waitForExistence(timeout: 15), app.debugDescription)
    }
}
