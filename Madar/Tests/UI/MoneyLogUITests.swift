import XCTest

@MainActor final class MoneyLogUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    func testArcadeMonthSelectionSearchAndSource() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": "cards", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T20:00:00+03:00"]
        app.launch(); let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("المال")
        app.buttons["money-open"].tap()
        let log = app.buttons["money-log-open"]; XCTAssertTrue(log.waitForExistence(timeout: 10)); for _ in 0..<8 where !log.isHittable { app.swipeUp(velocity: .slow) }; log.tap()
        XCTAssertTrue(app.otherElements["money-log-arcade"].waitForExistence(timeout: 10)); shot(app, "M5-V13-log-4-L")
        let movement = app.buttons["money-log-row-متجر الأجهزة"]; XCTAssertTrue(movement.waitForExistence(timeout: 5))
        for _ in 0..<4 where !movement.isHittable { app.swipeUp(velocity: .slow) }; movement.tap()
        XCTAssertTrue(app.staticTexts["خارج الميزانية"].waitForExistence(timeout: 5) || app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "خارج الميزانية")).firstMatch.exists); shot(app, "M5-V13-log-source-L"); app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        let mode = app.buttons["money-log-mode"]; XCTAssertTrue(mode.waitForExistence(timeout: 5)); mode.tap()
        XCTAssertTrue(app.otherElements["money-log-month-grid"].waitForExistence(timeout: 5)); shot(app, "M5-V13-log-4x-L")
        let previous = app.buttons["money-log-day-2026-10-15"]; XCTAssertTrue(previous.exists); previous.tap()
        XCTAssertTrue(app.otherElements["money-log-detail"].exists)
        app.swipeDown(velocity: .fast)
        app.buttons["money-log-search-open"].tap()
        let field = app.textFields["money-log-search"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("غيرموجود\n")
        XCTAssertTrue(app.staticTexts["money-log-search-empty"].waitForExistence(timeout: 5))
        app.buttons["مسح البحث"].tap(); XCTAssertTrue(app.otherElements["money-log-month-grid"].exists)
        app.buttons["money-log-filter-transfers"].tap()
        XCTAssertTrue(app.staticTexts["money-log-empty"].waitForExistence(timeout: 5))
        app.buttons["money-log-search-open"].tap()
        let filteredSearch = app.textFields["money-log-search"]
        XCTAssertTrue(filteredSearch.waitForExistence(timeout: 5)); filteredSearch.tap(); filteredSearch.typeText("متجر الأدوات\n")
        XCTAssertTrue(app.staticTexts["money-log-search-empty"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["مسح البحث"].tap()
        app.buttons["money-log-filter-all"].tap()
        let restored = app.buttons["money-log-row-مصروف"]
        for _ in 0..<6 where !restored.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        let months = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'money-log-month-'"))
        XCTAssertGreaterThanOrEqual(months.count, 2)
        for _ in 0..<5 where !months.element(boundBy: 0).isHittable { app.swipeDown(velocity: .fast) }
        let currentID = months.element(boundBy: 0).identifier
        months.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["money-log-day-2026-10-16"].waitForNonExistence(timeout: 5))
        app.buttons[currentID].tap()
        XCTAssertTrue(app.buttons["money-log-day-2026-10-16"].waitForExistence(timeout: 5))
    }

    func testSearchHidesAmountsUntilTheUserRevealsThem() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": "cardsHidden", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T20:00:00+03:00"]
        app.launch(); let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let settingsSearch = app.textFields["settings-search"]; XCTAssertTrue(settingsSearch.waitForExistence(timeout: 10)); settingsSearch.tap(); settingsSearch.typeText("المال")
        app.buttons["money-open"].tap()
        let log = app.buttons["money-log-open"]; XCTAssertTrue(log.waitForExistence(timeout: 10)); for _ in 0..<8 where !log.isHittable { app.swipeUp(velocity: .slow) }; log.tap()
        XCTAssertTrue(app.otherElements["money-log-arcade"].waitForExistence(timeout: 10))
        app.buttons["money-log-search-open"].tap()
        let field = app.textFields["money-log-search"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("2300\n")
        XCTAssertTrue(app.staticTexts["money-log-search-empty"].waitForExistence(timeout: 5))
        app.buttons["money-log-reveal"].tap()
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "money-log-search-result-")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription)
    }

    func testLogRestoresDayFilterAndViewButNotSearchWhenReopened() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": "cards", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-16T20:00:00+03:00"]
        app.launch(); let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("المال")
        app.buttons["money-open"].tap()
        let log = app.buttons["money-log-open"]; XCTAssertTrue(log.waitForExistence(timeout: 10)); for _ in 0..<8 where !log.isHittable { app.swipeUp(velocity: .slow) }; log.tap()
        XCTAssertTrue(app.otherElements["money-log-arcade"].waitForExistence(timeout: 10))
        app.buttons["money-log-mode"].tap()
        XCTAssertTrue(app.otherElements["money-log-month-grid"].waitForExistence(timeout: 5))
        let selectedDay = app.buttons["money-log-day-2026-10-15"]
        XCTAssertTrue(selectedDay.waitForExistence(timeout: 5)); selectedDay.tap()
        let transfers = app.buttons["money-log-filter-transfers"]
        XCTAssertTrue(transfers.waitForExistence(timeout: 5)); transfers.tap()
        XCTAssertTrue(transfers.isSelected)

        app.buttons["money-log-search-open"].tap()
        let field = app.textFields["money-log-search"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("غيرموجود")
        XCTAssertTrue(app.staticTexts["money-log-search-empty"].waitForExistence(timeout: 5))
        app.buttons["money-log-close"].tap()

        let reopened = app.buttons["money-log-open"]
        for _ in 0..<8 where !reopened.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(reopened.waitForExistence(timeout: 5)); reopened.tap()
        XCTAssertTrue(app.otherElements["money-log-month-grid"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["money-log-filter-transfers"].isSelected)
        XCTAssertTrue(app.buttons["money-log-day-2026-10-15"].isSelected)
        XCTAssertFalse(app.textFields["money-log-search"].exists, "Free-text searches are not remembered when the log is reopened.")
    }

    // Owner, 22 Nov 2026: correct or delete a confirmed movement from the log.
    private func openExpenseLog(fromMoneyTab: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": "expense", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-17T12:00:00+03:00"]
        if fromMoneyTab { app.launchEnvironment["MADAR_UI_MONEY_ROOT_ROUTE_HARNESS"] = "1" }
        app.launch()
        if fromMoneyTab {
            let tab = app.buttons["tab-money"]
            XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        } else {
            let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
            let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("المال"); app.buttons["money-open"].tap()
        }
        let log = app.buttons["money-log-open"]; XCTAssertTrue(log.waitForExistence(timeout: 10)); for _ in 0..<8 where !log.isHittable { app.swipeUp(velocity: .slow) }; log.tap()
        XCTAssertTrue(app.otherElements["money-log-arcade"].waitForExistence(timeout: 10))
        app.buttons["money-log-mode"].tap()
        XCTAssertTrue(app.otherElements["money-log-month-grid"].waitForExistence(timeout: 5))
        let yesterday = app.buttons["money-log-day-2026-10-16"]; XCTAssertTrue(yesterday.waitForExistence(timeout: 5)); yesterday.tap()
        return app
    }
    private func tapRow(_ app: XCUIApplication, _ name: String) {
        let row = app.buttons["money-log-row-" + name]
        for _ in 0..<6 where !row.exists || !row.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription); row.tap()
    }
    func testEditingAConfirmedMovementChangesItsLabelAndAmount() throws {
        continueAfterFailure = false
        let app = openExpenseLog(); tapRow(app, "مقهى الزاوية")
        let label = app.textFields["money-edit-label"]; XCTAssertTrue(label.waitForExistence(timeout: 8), app.debugDescription)
        shot(app, "owner-money-edit-L")
        let save = app.buttons["money-edit-save"]; XCTAssertFalse(save.isEnabled, "Nothing changed yet.")
        let amount = app.textFields["money-edit-amount"]
        XCTAssertTrue(amount.exists, "A plain purchase in an open cycle can change its amount.")
        label.tap(); label.typeText(" الجديد\n")
        let originalAmount = try XCTUnwrap(amount.value as? String)
        for _ in 0..<5 where !amount.isHittable { app.swipeUp(velocity: .slow) }
        amount.tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: originalAmount.count) + "25")
        for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isEnabled); save.tap()
        XCTAssertTrue(label.waitForNonExistence(timeout: 10))
        let edited = app.buttons["money-log-row-مقهى الزاوية الجديد"]
        XCTAssertTrue(edited.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(edited.label.contains("٢٥"), edited.debugDescription)
    }
    func testClosingMovementEditorKeepsDraftUntilDiscardIsConfirmed() {
        continueAfterFailure = false
        let app = openExpenseLog()
        tapRow(app, "مقهى الزاوية")
        let label = app.textFields["money-edit-label"]
        XCTAssertTrue(label.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(label.value as? String, "مقهى الزاوية")
        label.tap()
        label.typeText(" الجديد\n")
        XCTAssertEqual(label.value as? String, "مقهى الزاوية الجديد")

        let close = app.buttons["money-page-close"].firstMatch
        close.tap()
        let keep = app.alerts.buttons["أكمل التعديل"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription)
        keep.tap()
        XCTAssertEqual(label.value as? String, "مقهى الزاوية الجديد")
        XCTAssertTrue(app.buttons["money-edit-save"].isEnabled)

        close.tap()
        let discard = app.alerts.buttons["تجاهل التعديل"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), app.debugDescription)
        discard.tap()
        XCTAssertTrue(label.waitForNonExistence(timeout: 8))

        tapRow(app, "مقهى الزاوية")
        XCTAssertTrue(label.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(label.value as? String, "مقهى الزاوية")
        close.tap()
        XCTAssertTrue(label.waitForNonExistence(timeout: 8), app.debugDescription)
    }

    func testMoneyRootWaitsForMovementDraftThenReturnsAfterSave() {
        continueAfterFailure = false
        let app = openExpenseLog(fromMoneyTab: true)
        tapRow(app, "مقهى الزاوية")
        let label = app.textFields["money-edit-label"]
        XCTAssertTrue(label.waitForExistence(timeout: 8))
        label.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        label.typeText(" الجديد\n")

        XCTAssertEqual(label.value as? String, "مقهى الزاوية الجديد")
        app.buttons["money-root-test-route"].firstMatch.tap()
        XCTAssertTrue(label.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(label.value as? String, "مقهى الزاوية الجديد")
        let save = app.buttons["money-edit-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.tap()
        XCTAssertTrue(app.staticTexts["money-title"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(label.waitForNonExistence(timeout: 5))
    }

    func testDeletingAConfirmedMovementIsImmediate() throws {
        continueAfterFailure = false
        let app = openExpenseLog(); tapRow(app, "متجر الحي")
        let delete = app.buttons["money-edit-delete"]; XCTAssertTrue(delete.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<5 where !delete.isHittable { app.swipeUp(velocity: .slow) }
        delete.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["money-log-row-متجر الحي"].waitForNonExistence(timeout: 10), app.debugDescription)
    }
}
