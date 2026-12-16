import XCTest

/// Request B item 19: «فاجئني بيوم» in the archive's menu opens one saved day for rereading.
@MainActor final class DiarySurpriseUITests: XCTestCase {
    func testSurpriseOpensASavedDayAndClosingReturnsToTheArchive() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "periods", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25)); app.diaryDoor("diary-days").tap()
        let more = app.buttons["diary-hub-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription); more.tap()
        let surprise = app.buttons["diary-surprise"]
        XCTAssertTrue(surprise.waitForExistence(timeout: 5), app.debugDescription); surprise.tap()
        let close = app.buttons["diary-day-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "A saved day opens: " + app.debugDescription)
        close.tap()
        XCTAssertTrue(app.buttons["diary-hub-more"].waitForExistence(timeout: 10), "Closing the day returns to the archive")
    }

    func testPhotoDaysAreOnlyLookedForAfterATapAndTheSheetExplainsPermission() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": "periods", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryDoor("diary-days").waitForExistence(timeout: 25)); app.diaryDoor("diary-days").tap()
        let more = app.buttons["diary-hub-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription); more.tap()
        let entry = app.buttons["diary-photo-days"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), app.debugDescription); entry.tap()
        let allow = app.buttons["diary-photo-days-allow"], denied = app.staticTexts["diary-photo-days-denied"], empty = app.staticTexts["diary-photo-days-empty"]
        let appeared = allow.waitForExistence(timeout: 10) || denied.exists || empty.exists
        XCTAssertTrue(appeared, "The sheet asks for permission, explains a refusal, or says nothing is waiting: " + app.debugDescription)
        app.buttons["diary-photo-days-close"].tap()
        XCTAssertTrue(app.buttons["diary-hub-more"].waitForExistence(timeout: 10))
    }
}
