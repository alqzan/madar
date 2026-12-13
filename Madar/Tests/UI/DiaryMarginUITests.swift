import XCTest

@MainActor final class DiaryMarginUITests: XCTestCase {
    func testDeletingOriginalKeepsMarginAndUndoRestoresIt() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "margin", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        // 12 Nov: the home has no margin shape; a past day opens, and its «اكتب في هامشها» writes the margin.
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25), app.debugDescription)
        app.open(URL(string: "madar://notes/day/2024-10-15")!)   // 4 Dec 2026: the home keeps one memory (the newest year); an older day opens by its link
        let originalText = "مشينا بعد المغرب، والجو صار يحتمل."
        XCTAssertTrue(app.staticTexts[originalText].waitForExistence(timeout: 8))
        app.buttons["diary-day-write"].tap()
        let editor = app.textViews["diary-editor-text"]; XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let marginText = "ما زلت أذكر ذلك المساء."
        editor.typeText(marginText)
        app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", marginText)).firstMatch.waitForExistence(timeout: 10))
        app.closeDiaryDay()
        app.buttons["diary-today"].tap()
        let targetText = "ما زال في اليوم متّسع."
        let target = app.staticTexts.matching(identifier: "diary-day-line").matching(NSPredicate(format: "label == %@", targetText)).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        let marginReference = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", marginText)).firstMatch
        XCTAssertTrue(marginReference.exists)
        capture(app, "M3-J05-delete-before-L")
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.1)
        let deleteAction = app.buttons["diary-line-delete"]
        XCTAssertTrue(deleteAction.waitForExistence(timeout: 5))
        deleteAction.tap()
        // Quick win 4: deleting a line needs no confirmation; the undo badge below is the safety net.
        XCTAssertTrue(target.waitForNonExistence(timeout: 8))
        XCTAssertTrue(marginReference.waitForExistence(timeout: 8))
        capture(app, "M3-J05-delete-margin-remains-L")

        let undo = app.descendants(matching: .any)["diary-day-undo"].buttons["undo-button"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        XCTAssertTrue(marginReference.exists)
        capture(app, "M3-J05-delete-undo-L")
    }

    /// Owner, 13 Dec 2026: a past day offers a photo and a recording too, under a line that names the day it adds to (both calendars).
    func testPastDayOffersPhotoAndRecordingUnderAnAddToDayLabel() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "margin", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25), app.debugDescription)
        app.open(URL(string: "madar://notes/day/2024-10-15")!)
        let label = app.staticTexts["diary-add-to-day-label"]
        XCTAssertTrue(label.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(label.label.hasPrefix("أضف إلى يوم "), label.label)
        XCTAssertTrue(label.label.contains("٢٠٢٤") && label.label.contains("هـ"), "Both calendars: " + label.label)
        XCTAssertTrue(app.buttons["diary-inline-photo"].exists, "A past day takes a photo")
        XCTAssertTrue(app.buttons["diary-inline-record"].exists, "A past day takes a recording")
    }

    func testMarginHasOriginalDatedReplyAndTodayReferenceAfterRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "margin", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25), app.debugDescription)
        capture(app, "M3-V03-margin-L")
        app.open(URL(string: "madar://notes/day/2024-10-15")!)   // 4 Dec 2026: the home keeps one memory (the newest year); an older day opens by its link
        XCTAssertTrue(app.staticTexts["مشينا بعد المغرب، والجو صار يحتمل."].waitForExistence(timeout: 8))
        app.buttons["diary-day-write"].tap()
        let text = app.textViews["diary-editor-text"]; XCTAssertTrue(text.waitForExistence(timeout: 10)); text.typeText("ما زلت أذكر ذلك المساء.")
        app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "ما زلت أذكر ذلك المساء.")).firstMatch.waitForExistence(timeout: 10))
        capture(app, "M3-V03-dated-reply-L")
        app.closeDiaryDay()
        app.buttons["diary-today"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "ما زلت أذكر ذلك المساء.")).firstMatch.waitForExistence(timeout: 10))
        app.closeDiaryDay()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25)); app.open(URL(string: "madar://notes/day/2024-10-15")!)   // 4 Dec 2026: the home keeps one memory (the newest year); an older day opens by its link
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "ما زلت أذكر ذلك المساء.")).firstMatch.waitForExistence(timeout: 10))
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
