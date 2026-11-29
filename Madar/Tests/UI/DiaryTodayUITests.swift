import XCTest

@MainActor final class DiaryTodayUITests: XCTestCase {
    private func launch(_ fixture: String) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]; app.launch(); return app
    }
    func testFirstOpenShowsTodayDirectlyAndKeyboardOpensWithoutWelcome() throws {
        continueAfterFailure = false
        let app = launch("welcome")
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertFalse(app.buttons["diary-welcome-next"].exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25)); XCTAssertFalse(app.buttons["diary-welcome-next"].exists)
        app.openDiaryEditorFromHome(); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
    }
    func testRestoredDiaryOpensWithoutWelcomeAndNamesItsMissingPhoto() throws {
        continueAfterFailure = false
        let app = launch("restored")
        XCTAssertTrue(app.buttons["diary-write"].waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["diary-welcome-next"].exists)
        let excerpt = app.staticTexts.matching(NSPredicate(format: "label == %@", "ذكرى مستوردة بقيت بتاريخها")).firstMatch
        XCTAssertTrue(excerpt.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "صورة هذا اليوم لم تُنقل")).firstMatch.exists)
        let write = app.diaryOpener
        XCTAssertTrue(write.isHittable, "The writing bar is reachable above the bottom of the screen")
        XCTAssertLessThanOrEqual(write.frame.maxY, app.frame.maxY, "Writing stays on screen")
        capture(app, "M3-restored-diary-L")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(excerpt.exists, "The year card keeps its excerpt; the write control sits in today's card, above it")
        capture(app, "M3-restored-diary-s1-L")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["diary-days"].waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["diary-welcome-next"].exists)
        app.buttons["diary-days"].tap()
        // The hub opens on the days timeline (owner, 14 Nov); the month grid lives under «السنوات».
        let index = app.buttons["diary-hub-index"]; XCTAssertTrue(index.waitForExistence(timeout: 10), app.debugDescription); index.tap()
        let restoredYear = app.buttons["diary-hub-index-year-2025"]
        XCTAssertTrue(restoredYear.waitForExistence(timeout: 10), app.debugDescription); restoredYear.tap()
        let month = app.buttons["diary-month-10"]
        XCTAssertTrue(month.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(month.label.contains("أكتوبر"))
        XCTAssertTrue(month.label.contains("ربيع"), "Month accessibility includes the other calendar")
        capture(app, "M3-restored-hub-L")
    }
    func testTodayPaperSourcesYesterdayYearAndLateWriting() throws {
        continueAfterFailure = false
        let app = launch("today")
        XCTAssertTrue(app.buttons["diary-today"].waitForExistence(timeout: 25)); app.buttons["diary-today"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "قهوة على الشرفة")).firstMatch.waitForExistence(timeout: 10), app.debugDescription); capture(app, "M3-V05-today-L")
        app.swipeUp(); capture(app, "M3-V05-today-scrolled-L")
        app.closeDiaryDay()
        let year = app.buttons["diary-year-2025-10-15"]
        XCTAssertTrue(year.waitForExistence(timeout: 10), app.debugDescription); year.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "عشاء عند أهلي")).firstMatch.waitForExistence(timeout: 10))
        app.closeDiaryDay()
        let yesterday = app.buttons["diary-front-day-2026-10-14"]
        XCTAssertTrue(yesterday.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<4 where !yesterday.isHittable { app.swipeUp(velocity: .slow) }
        yesterday.tap()
        XCTAssertTrue(app.staticTexts["دوام طويل. وصلت البيت قبل العشاء بدقائق."].waitForExistence(timeout: 10))
        app.closeDiaryDay(); app.openDiaryEditorFromHome()
        let editor = app.textViews["diary-editor-text"]; XCTAssertTrue(editor.waitForExistence(timeout: 10))
        app.buttons["diary-editor-yesterday"].tap(); editor.tap(); editor.typeText("سطر متأخر محفوظ في أمس"); app.buttons["diary-editor-save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10), app.debugDescription)
        app.closeDiaryDay()
        XCTAssertTrue(yesterday.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<4 where !yesterday.isHittable { app.swipeUp(velocity: .slow) }
        yesterday.tap()
        let late = app.staticTexts["سطر متأخر محفوظ في أمس"]; for _ in 0..<4 where !late.isHittable { app.swipeUp() }
        XCTAssertTrue(late.exists); XCTAssertTrue(app.staticTexts["كُتبت لاحقًا"].exists)
    }
    private func capture(_ app: XCUIApplication, _ name: String) { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot) }
}
