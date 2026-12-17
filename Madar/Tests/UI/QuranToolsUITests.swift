import XCTest

@MainActor final class QuranToolsUITests: XCTestCase {
    func testToolsOpenWithSummaryPlansAndNextVerseQuiz() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home", "MADAR_UI_START_TAB": "quran"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["quran-coverage-title"].waitForExistence(timeout: 25), app.debugDescription)
        for _ in 0..<6 { if app.buttons["quran-tool-memorization-tools"].isHittable { break }; app.swipeUp() }
        app.buttons["quran-tool-memorization-tools"].tap()
        XCTAssertTrue(app.staticTexts["quran-tools-streak"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["الخطط"].tap()
        XCTAssertTrue(app.otherElements["quran-ready-plan-khatma-30"].waitForExistence(timeout: 5) || app.staticTexts["ختمة في ٣٠ يومًا"].exists, app.debugDescription)
        app.buttons["التالية"].tap()
        XCTAssertTrue(app.staticTexts["quran-next-prompt"].waitForExistence(timeout: 5), app.debugDescription)
        app.terminate()
    }
}
