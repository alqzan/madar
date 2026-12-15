import XCTest

@MainActor final class WidgetMakerUITests: XCTestCase {
    private func reach(_ app: XCUIApplication, _ item: XCUIElement) {
        for _ in 0..<10 {
            if item.isHittable && item.frame.maxY < app.frame.maxY - 140 { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(item.isHittable, app.debugDescription)
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func open(_ app: XCUIApplication) {
        let customize = app.buttons["tab-customize"]; XCTAssertTrue(customize.waitForExistence(timeout: 20)); customize.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10))
        if app.buttons["settings-clear-search"].exists { app.buttons["settings-clear-search"].tap() }
        search.tap(); search.typeText("اصنع ودجة\n")
        let maker = app.buttons["widget-maker-open"]; XCTAssertTrue(maker.waitForExistence(timeout: 10)); maker.tap()
        XCTAssertTrue(app.staticTexts["widget-maker-title"].waitForExistence(timeout: 10))
    }
    func testWidgetMakerRouteUpdatesTemplateWhileTheSheetIsOpen() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home", "MADAR_UI_MONEY_FIXTURE": "showcase"]
        app.launch()
        app.open(URL(string: "madar://bahw/widget-maker?template=quran")!)
        let quran = app.buttons["widget-item-quranCoverage"]
        XCTAssertTrue(quran.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(quran.isSelected)
        XCTAssertFalse(app.staticTexts["اختر المحتوى الذي تحب أن تراه"].exists, "A routed Quran template must replace the empty preview prompt.")
        capture(app, "AU-95-widget-route-quran-L")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(quran.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(quran.isSelected, "Returning to the foreground must preserve the routed Quran template.")
        XCTAssertFalse(app.staticTexts["اختر المحتوى الذي تحب أن تراه"].exists, app.debugDescription)
        app.open(URL(string: "madar://bahw/widget-maker?template=mal")!)
        let money = app.buttons["widget-item-moneyNow"]
        XCTAssertTrue(money.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(money.isSelected, app.debugDescription)
        XCTAssertFalse(quran.isSelected, "A second maker link replaces the initial room template.")
        capture(app, "AU-95-widget-route-money-L")
        app.terminate()
    }
    func testTemplateRouteStartsANewWidgetInsteadOfOverwritingTheSavedOne() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home", "MADAR_UI_MONEY_FIXTURE": "showcase"]
        app.launch(); open(app)
        let prayer = app.buttons["widget-item-prayerNext"]; reach(app, prayer); prayer.tap()
        for _ in 0..<8 { if app.staticTexts["widget-maker-title"].isHittable { break }; app.swipeDown(velocity: .slow) }
        let field = app.textFields["widget-maker-name"]; field.tap(); field.typeText("ودجتي الأولى\n")
        app.buttons["widget-maker-save"].tap()
        XCTAssertTrue(app.staticTexts["widget-maker-status"].waitForExistence(timeout: 15))
        app.open(URL(string: "madar://bahw/widget-maker?template=mal")!)
        let money = app.buttons["widget-item-moneyNow"]
        XCTAssertTrue(money.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(money.isSelected)
        for _ in 0..<8 { if app.staticTexts["widget-maker-title"].isHittable { break }; app.swipeDown(velocity: .slow) }
        XCTAssertNotEqual(app.textFields["widget-maker-name"].value as? String, "ودجتي الأولى", "The routed template must not carry the saved widget's identity.")
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-saved-"))
        reach(app, saved.firstMatch)
        XCTAssertEqual(saved.count, 1, "Opening a template does not change the saved widget before «احفظها».")
        app.terminate()
    }
    func testTemplateRouteWaitsForInFlightSaveThenStartsANewDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
            "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_QURAN_FIXTURE": "home", "MADAR_UI_WIDGET_WRITE_HOLD_MS": "2200",
            "MADAR_UI_WIDGET_MAKER_ROUTE_HARNESS": "1"]
        app.launch(); app.open(URL(string: "madar://bahw/widget-maker?template=quran")!)
        let quran = app.buttons["widget-item-quranCoverage"]
        XCTAssertTrue(quran.waitForExistence(timeout: 20), app.debugDescription); XCTAssertTrue(quran.isSelected)
        let name = app.textFields["widget-maker-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), app.debugDescription); name.tap(); name.typeText("قالب القرآن")
        let save = app.buttons["widget-maker-save"]
        if !save.isHittable { app.swipeUp(velocity: .slow) }
        save.tap()
        let writing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [writing], timeout: 5), .completed, app.debugDescription)

        app.buttons["ui-test-widget-maker-template-money"].tap()
        XCTAssertTrue(quran.isSelected, "The route waits until the captured Quran draft finishes saving.")
        let money = app.buttons["widget-item-moneyNow"]
        let moneySelected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: money)
        XCTAssertEqual(XCTWaiter.wait(for: [moneySelected], timeout: 12), .completed, app.debugDescription)
        XCTAssertFalse(quran.isSelected, app.debugDescription)
        XCTAssertNotEqual(name.value as? String, "قالب القرآن", "The route starts a fresh draft after the Quran draft is saved.")
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-saved-")).firstMatch
        reach(app, saved)
        XCTAssertTrue(saved.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(saved.label.contains("قالب القرآن"), saved.label)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-saved-")).count, 1)
        app.terminate()
    }
    func testWidgetMakerKeepsFamilyContentAndHabitAmountTogether() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_HABIT_FIXTURE": "showcase"]
        app.launch(); open(app)

        let medium = app.segmentedControls.buttons["متوسطة"]
        reach(app, medium); medium.tap()
        let habitsToday = app.buttons["widget-item-habitsToday"]
        for _ in 0..<8 where !habitsToday.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(habitsToday.isOnScreen(in: app), app.debugDescription); habitsToday.tapCentre()
        let habitMenu = app.buttons["widget-pick-habit"]
        for _ in 0..<8 where !habitMenu.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(habitMenu.isOnScreen(in: app), app.debugDescription); habitMenu.tapCentre()
        let water = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-habit-")).firstMatch
        XCTAssertTrue(water.waitForExistence(timeout: 5), app.debugDescription); water.tap()

        let amount = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "المقدار:")).firstMatch
        reach(app, amount); amount.tap()
        let amountField = app.alerts.textFields["الكمية"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 5), app.debugDescription)
        let current = amountField.value as? String ?? ""
        amountField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "3")
        app.alerts.buttons["احفظ المقدار"].tap()
        XCTAssertTrue(amount.label.contains("٣ أكواب"), amount.label)

        let small = app.segmentedControls.buttons["صغيرة"]
        for _ in 0..<8 where !small.isOnScreen(in: app) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(small.isOnScreen(in: app), app.debugDescription); small.tapCentre()
        let prayer = app.buttons["widget-item-prayerNext"]
        for _ in 0..<8 where !prayer.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(prayer.isOnScreen(in: app), app.debugDescription); prayer.tapCentre()
        XCTAssertTrue(prayer.isSelected, app.debugDescription)
        for _ in 0..<8 where !medium.isOnScreen(in: app) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(medium.isOnScreen(in: app), app.debugDescription); medium.tapCentre()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "المقدار:")).firstMatch.exists,
                      "The chosen action amount stays with the medium-family selection.")
        XCTAssertFalse(prayer.isSelected, "The small-family selection is isolated from medium.")
        capture(app, "OR-17-widget-family-specific-L")
        small.tap()
        XCTAssertTrue(prayer.isSelected, "Returning to small restores its own selected content.")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "المقدار:")).firstMatch.exists,
                       "The medium-family habit amount does not spill into the small-family editor.")
        app.terminate()
    }
    func testWidgetMakerOffersAnExplicitMemoryOnlyAfterTheDiaryOptIn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_DIARY_FIXTURE": "entryRoute"]
        app.launch()
        let customizeDiary = app.diaryDoor("diary-customize")
        XCTAssertTrue(customizeDiary.waitForExistence(timeout: 20), app.debugDescription); customizeDiary.tap()
        let search = app.textFields["diary-customize-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("الودجات")
        let optIn = app.switches["setting-notes.widgetContent"]
        XCTAssertTrue(optIn.waitForExistence(timeout: 10), app.debugDescription)
        if optIn.value as? String == "0" { optIn.tap() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: optIn)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 8), .completed, app.debugDescription)
        app.buttons["diary-customize-back"].tap()

        open(app)
        let diaryLine = app.buttons["widget-item-diaryLine"]
        for _ in 0..<8 where !diaryLine.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(diaryLine.isOnScreen(in: app), app.debugDescription); diaryLine.tapCentre()
        XCTAssertTrue(diaryLine.isSelected, app.debugDescription)
        let picker = app.buttons["widget-pick-memory"]
        for _ in 0..<8 where !picker.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(picker.isOnScreen(in: app), app.debugDescription); picker.tapCentre()
        let memory = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-memory-")).firstMatch
        XCTAssertTrue(memory.waitForExistence(timeout: 10), app.debugDescription)
        let chosenLabel = memory.label
        memory.tap()
        let selectedMemory = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "ذكرى ")).firstMatch
        reach(app, selectedMemory); XCTAssertTrue(selectedMemory.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(selectedMemory.label.contains("،"), selectedMemory.label)
        XCTAssertTrue(chosenLabel.contains("،"), chosenLabel)
        capture(app, "OR-17-widget-selected-memory-L")
        app.terminate()
    }
    func testNamedWidgetContentStyleRelaunchDeleteAndUndo() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_HABIT_FIXTURE": "showcase",
                                 "MADAR_UI_MONEY_FIXTURE": "showcase", "MADAR_UI_QURAN_FIXTURE": "home", "MADAR_UI_MIHBARA_FIXTURE": "home",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light", "MADAR_UI_DIARY_COMMAND_HOLD_MS": "2500"]
        app.launch(); open(app)
        XCTAssertFalse(app.buttons["widget-maker-save"].isEnabled)
        capture(app, "OR-03-X3-empty-L")
        for id in ["prayerNext", "habitsToday", "moneyNow"] { let item = app.buttons["widget-item-" + id]; reach(app, item); item.tap() }
        for _ in 0..<8 { if app.staticTexts["widget-maker-title"].isHittable { break }; app.swipeDown(velocity: .slow) }
        capture(app, "OR-03-X3-manuscript-L")
        let ink = app.segmentedControls.buttons["حبر"]; reach(app, ink); ink.tap()
        let green = app.buttons["widget-color-green"]; reach(app, green); green.tap()
        let field = app.textFields["widget-maker-name"]; field.tap(); field.typeText("ميزان يومي\n")
        let save = app.buttons["widget-maker-save"]; XCTAssertTrue(save.isEnabled); save.tap()
        XCTAssertTrue(app.staticTexts["widget-maker-status"].waitForExistence(timeout: 15))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-saved-")).firstMatch
        reach(app, saved); XCTAssertTrue(saved.waitForExistence(timeout: 10)); capture(app, "OR-03-X3-saved-L")
        app.terminate(); app.launch(); open(app)
        reach(app, saved); XCTAssertTrue(saved.waitForExistence(timeout: 15)); saved.tap()
        XCTAssertEqual(app.textFields["widget-maker-name"].value as? String, "ميزان يومي")
        reach(app, green); XCTAssertTrue(green.isSelected)
        XCTAssertTrue(ink.isSelected)
        XCTAssertTrue(app.staticTexts["widget-maker-title"].isHittable)
        capture(app, "OR-03-X3-style-reopened-L")
        for _ in 0..<8 { if app.staticTexts["widget-maker-title"].isHittable { break }; app.swipeDown(velocity: .slow) }
        XCTAssertTrue(app.staticTexts["widget-maker-title"].isHittable)
        capture(app, "OR-03-X3-preview-L")
        let delete = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-delete-")).firstMatch
        reach(app, delete); delete.tap()
        let confirm = app.buttons["احذفها"]; XCTAssertTrue(confirm.waitForExistence(timeout: 5)); confirm.tap()
        let nameInput = app.textFields["widget-maker-name"]
        let editorLocked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: nameInput)
        XCTAssertEqual(XCTWaiter.wait(for: [editorLocked], timeout: 2), .completed, app.debugDescription)
        let editorReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: nameInput)
        XCTAssertEqual(XCTWaiter.wait(for: [editorReady], timeout: 8), .completed, app.debugDescription)
        XCTAssertTrue(saved.waitForNonExistence(timeout: 10))
        let undo = app.buttons["widget-maker-undo"]; reach(app, undo); undo.tap()
        reach(app, saved); XCTAssertTrue(saved.waitForExistence(timeout: 10))
        capture(app, "OR-03-X3-restored-L")
    }
    func testSavedLobbyPresetKeepsItsSizeAndOpensHabits() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_HABIT_FIXTURE": "showcase",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); open(app)
        let surface = app.segmentedControls.buttons["البهو"]; reach(app, surface); surface.tap()
        let small = app.segmentedControls.buttons["صغيرة"]; reach(app, small); small.tap()
        let preview = app.descendants(matching: .any).matching(identifier: "widget-maker-preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.frame.width, preview.frame.height, accuracy: 1)
        capture(app, "OR-03-X3-square-preview-L")
        let habits = app.buttons["widget-item-habitsToday"]; reach(app, habits); habits.tap()
        let name = app.textFields["widget-maker-name"]; name.tap(); name.typeText("عادات البهو\n")
        app.buttons["widget-maker-save"].tap()
        XCTAssertTrue(app.staticTexts["widget-maker-status"].waitForExistence(timeout: 15))
        app.buttons["widget-maker-close"].tap()
        app.buttons["tab-foundation"].tap()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "maker-lobby-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription); reach(app, card)
        XCTAssertLessThan(card.frame.width, app.frame.width * 0.6)
        XCTAssertEqual(card.frame.width / card.frame.height, 1, accuracy: 0.1)
        capture(app, "OR-03-X3-lobby-small-L")
        app.terminate(); app.launch(); app.buttons["tab-foundation"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 15)); reach(app, card)
        XCTAssertLessThan(card.frame.width, app.frame.width * 0.6)
        let link = card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "عادات اليوم")).firstMatch
        XCTAssertTrue(link.exists); link.tap()
        XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout: 15), app.debugDescription)
    }

    func testGlassPresetPersistsAndOpensItsLobbyContent() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L",
                                 "MADAR_UI_HABIT_FIXTURE": "showcase", "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); open(app)
        let lobby = app.segmentedControls.buttons["البهو"]; reach(app, lobby); lobby.tap()
        for id in ["prayerNext", "habitsToday"] {
            let item = app.buttons["widget-item-" + id]
            for _ in 0..<8 where !item.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(item.isOnScreen(in: app), app.debugDescription)
            item.tapCentre()
            XCTAssertTrue(item.isSelected, "(id) should remain in the selected content for this size.\n\(app.debugDescription)")
        }
        let glass = app.segmentedControls.buttons["زجاج"]; reach(app, glass); glass.tap()
        XCTAssertTrue(glass.isSelected)
        let name = app.textFields["widget-maker-name"]; name.tap(); name.typeText("زجاج يومي\n")
        capture(app, "OR-03-X3-glass-preview-L")
        app.buttons["widget-maker-save"].tap()
        XCTAssertTrue(app.staticTexts["widget-maker-status"].waitForExistence(timeout: 15))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "widget-saved-")).firstMatch
        reach(app, saved); capture(app, "OR-03-X3-glass-saved-L")
        app.terminate(); app.launch(); open(app)
        reach(app, saved); saved.tap()
        XCTAssertTrue(glass.isSelected)
        XCTAssertEqual(name.value as? String, "زجاج يومي")
        capture(app, "OR-03-X3-glass-reopened-L")
        app.buttons["widget-maker-close"].tap(); app.buttons["tab-foundation"].tap()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "maker-lobby-")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15)); reach(app, card)
        capture(app, "OR-03-X3-glass-lobby-L")
        let habits = card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "عادات اليوم")).firstMatch
        XCTAssertTrue(habits.exists); habits.tap()
        XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout: 15))
    }

}
