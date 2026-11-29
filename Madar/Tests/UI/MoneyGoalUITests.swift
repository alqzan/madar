import XCTest
@MainActor final class MoneyGoalUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func open(_ fixture: String = "goal", writeHoldMS: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": fixture, "MADAR_UI_SIZE":"L", "MADAR_UI_THEME":"light", "MADAR_UI_NOW":"2026-10-17T12:00:00+03:00"]
        if let writeHoldMS { app.launchEnvironment["MADAR_UI_MONEY_WRITE_HOLD_MS"] = String(writeHoldMS) }
        // The money tab, as people open it: a sheet presented over the room opened from the settings search closed the room in the test runner.
        app.launch(); let tab = app.buttons["tab-money"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let door = app.buttons["money-goal-open"]; XCTAssertTrue(door.waitForExistence(timeout: 10)); for _ in 0..<8 where !door.isHittable { app.swipeUp(velocity: .slow) }; door.tap()
        XCTAssertTrue(app.buttons["money-goal-plan-0"].waitForExistence(timeout: 10)); return app
    }
    func testGoalConfirmationStaysOpenWhileSaving() throws {
        continueAfterFailure = false
        let app = open(writeHoldMS: 5000)
        let create = app.buttons["money-goal-create"]
        for _ in 0..<8 where !create.isOnScreen(in: app) || create.frame.maxY > app.frame.maxY - 120 { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(create.isOnScreen(in: app), app.debugDescription)
        XCTAssertTrue(create.isEnabled, app.debugDescription)
        create.tapCentre()
        let confirm = app.buttons["money-goal-confirm"], back = app.buttons["money-goal-back"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription); XCTAssertTrue(back.exists); XCTAssertTrue(back.isEnabled)
        shot(app, "M5-V23-confirm-idle-L")
        confirm.tap()
        XCTAssertFalse(confirm.isEnabled); XCTAssertFalse(back.isEnabled)
        shot(app, "M5-V23-confirm-pending-L")
        app.swipeDown()
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(confirm.isEnabled); XCTAssertFalse(back.isEnabled)
        XCTAssertTrue(app.buttons["money-goal-open"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8), app.debugDescription)
    }
    func testEditablePlansPreviewCreationAndUndo() {
        continueAfterFailure = false
        let app = open(); shot(app,"M5-V23-medium-L")
        app.buttons["money-goal-plan-1"].tap(); XCTAssertTrue(app.staticTexts["money-goal-completion"].exists || app.otherElements["money-goal-completion"].exists)
        let adjust = app.buttons["money-goal-adjust"]; for _ in 0..<4 where !adjust.isHittable { app.swipeUp(velocity: .slow) }; shot(app,"M5-V23-medium-s1-L"); adjust.tap()
        let daily = app.textFields["money-goal-daily"]; XCTAssertTrue(daily.waitForExistence(timeout: 5)); shot(app, "M5-V23-editor-L"); daily.tap(); daily.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14) + "75")
        let done = app.buttons["money-goal-editor-done"]; if !done.isHittable { app.swipeUp() }; done.tap()
        let create = app.buttons["money-goal-create"]; for _ in 0..<6 where !create.isOnScreen(in: app) || create.frame.maxY > app.frame.maxY - 120 { app.swipeUp(velocity: .slow) }; XCTAssertTrue(create.isOnScreen(in: app), app.debugDescription); create.tapCentre()
        let confirm = app.buttons["money-goal-confirm"]; XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription); shot(app,"M5-V23-preview-L"); confirm.tap()
        // FB-32 (owner, 5 Nov 2026): a save is simply done, with no «تراجع»; the goal is corrected where it was made.
        XCTAssertTrue(app.buttons["money-goal-open"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["undo-button"].exists, "A goal save offers no undo")
    }
    func testSmallAndLargeYearSuggestionsAndExistingPayments() {
        continueAfterFailure = false
        let app = open()
        func change(_ amount: String) {
            let edit = app.buttons["money-goal-edit"]; for _ in 0..<5 where !edit.isHittable { app.swipeDown(velocity: .slow) }; edit.tap()
            let field = app.textFields["money-goal-amount"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,count:14) + amount)
            let done = app.buttons["money-goal-editor-done"]; for _ in 0..<3 where !done.isHittable { app.swipeUp(velocity: .slow) }; done.tap()
        }
        change("2000"); app.buttons["money-goal-plan-0"].tap(); shot(app,"M5-V23-small-L")
        change("80000"); let year = app.buttons["money-goal-year"]; for _ in 0..<4 where !year.isHittable { app.swipeUp(velocity: .slow) }; year.tap(); shot(app,"M5-V23-large-s1-L")
        let paid = app.buttons["money-goal-paid"]; paid.tap(); XCTAssertTrue(app.buttons["money-goal-paid-done"].waitForExistence(timeout:5)); shot(app,"M5-V23-paid-L"); app.buttons["money-goal-paid-done"].tap()
        for _ in 0..<5 where !app.buttons["money-goal-edit"].isHittable { app.swipeDown(velocity:.slow) }; shot(app,"M5-V23-large-L")
    }
}
