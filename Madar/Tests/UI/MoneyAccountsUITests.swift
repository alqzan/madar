import XCTest

@MainActor final class MoneyAccountsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) { Thread.sleep(forTimeInterval: 0.6); let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func open(_ fixture: String, unknownBalance: Bool = false, wrappedNames: Bool = false, failReadOnce: Bool = false, rootRouteHarness: Bool = false, saveHoldMS: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-17T12:00:00+03:00"]
        if unknownBalance { app.launchEnvironment["MADAR_UI_UNKNOWN_BALANCE"] = "1" }
        if wrappedNames { app.launchEnvironment["MADAR_UI_WRAPPED_ACCOUNTS"] = "1" }
        if failReadOnce { app.launchEnvironment["MADAR_UI_MONEY_ACCOUNTS_READ_FAILURE_ONCE"] = "1" }
        if rootRouteHarness { app.launchEnvironment["MADAR_UI_MONEY_ROOT_ROUTE_HARNESS"] = "1" }
        if let saveHoldMS { app.launchEnvironment["MADAR_UI_MONEY_WRITE_HOLD_MS"] = String(saveHoldMS) }
        app.launch(); let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("المال"); app.buttons["money-open"].tap()
        let door = app.buttons["money-accounts-open"]; XCTAssertTrue(door.waitForExistence(timeout: 10)); for _ in 0..<8 where !door.isHittable { app.swipeUp(velocity: .slow) }; door.tap()
        if failReadOnce { XCTAssertTrue(app.staticTexts["money-accounts-read-error"].waitForExistence(timeout: 10)) }
        else { XCTAssertTrue(app.staticTexts["money-accounts-net"].waitForExistence(timeout: 10)) }
        return app
    }
    func testAccountCloseConfirmsDiscardAndCanKeepEditing() {
        continueAfterFailure = false
        let app = open("accounts")
        app.buttons["money-accounts-add"].tap()
        let name = app.textFields["money-account-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), app.debugDescription)
        name.tap(); name.typeText("مسودة اختبار")
        app.buttons["money-account-keyboard-done"].firstMatch.tap()
        let close = app.buttons["money-account-editor-close"]
        close.tap()
        let keep = app.buttons["money-account-keep-editing"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "OWNER-account-discard-confirmation-L")
        keep.tap()
        XCTAssertEqual(name.value as? String, "مسودة اختبار")
        close.tap()
        app.buttons["money-account-discard"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), app.debugDescription)
        app.buttons["money-accounts-add"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertNotEqual(name.value as? String, "مسودة اختبار")
        close.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "An untouched editor closes directly.")
        app.terminate()
    }

    func testAccountsReadFailureOffersRetry() {
        continueAfterFailure = false
        let app = open("accounts", failReadOnce: true)
        app.buttons["money-accounts-retry"].tap()
        XCTAssertTrue(app.staticTexts["money-accounts-net"].waitForExistence(timeout: 10), app.debugDescription)
    }
    /// FB-39 (owner, 6 Nov): 100.00 from the current account to the 300.00 wallet is a withdrawal; the wallet then holds 400.00.
    func testCashWithdrawalBetweenOwnAccounts() {
        continueAfterFailure = false
        let app = open("expense")
        let open = app.buttons["money-accounts-transfer"]
        for _ in 0..<6 where !open.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(open.waitForExistence(timeout: 5), app.debugDescription); open.tap()
        let from = app.buttons["money-transfer-from-الحساب الجاري"], to = app.buttons["money-transfer-to-محفظة النقد"]
        XCTAssertTrue(from.waitForExistence(timeout: 5), app.debugDescription); from.tap(); to.tap()
        let amount = app.textFields["money-transfer-amount"]; amount.tap(); amount.typeText("100")
        let preview = app.descendants(matching: .any)["money-transfer-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5)); XCTAssertTrue(preview.label.contains("سحب نقدي"), preview.label)
        shot(app, "FB39-money-withdrawal-L")
        app.buttons["money-transfer-save"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["money-transfer-to-محفظة النقد"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["money-transfer-to-محفظة النقد"].label.contains("٤٠٠"), app.buttons["money-transfer-to-محفظة النقد"].label)
    }
    func testTreeSourcesProtectedCheckpointAndAddNotMineWithUndo() {
        continueAfterFailure = false
        let app = open("accounts"), net = app.staticTexts["money-accounts-net"]
        let before = net.label; XCTAssertFalse(before.contains("•••")); shot(app, "M5-V19-accounts-L")
        app.buttons["money-account-الحساب الجاري"].tap()
        let name = app.textFields["money-account-name"]; XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["money-account-owned"].isEnabled)
        XCTAssertFalse(app.textFields["money-account-opening"].isEnabled)
        XCTAssertFalse(app.buttons["money-account-remove"].exists, "Movements refer to it: it cannot be removed")
        shot(app, "M5-V19-checkpoint-L")
        app.buttons["money-account-editor-close"].tap()
        app.buttons["money-account-source-الحساب الجاري"].tap()
        XCTAssertTrue(app.staticTexts["رصيد بداية أدخلته"].waitForExistence(timeout: 5)); shot(app, "M5-V19-source-L")
        app.swipeDown(velocity: .fast)
        app.buttons["money-accounts-add"].tap()
        let field = app.textFields["money-account-name"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("حساب الأسرة")
        let bank = app.textFields["money-account-bank"]; bank.tap(); bank.typeText("مصرف الاختبار")
        app.buttons["money-account-keyboard-done"].tap()
        app.switches["money-account-owned"].tap()
        let opening = app.textFields["money-account-opening"]; opening.tap(); opening.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "1000")
        app.buttons["money-account-keyboard-done"].tap()
        let save = app.buttons["money-account-save"]; for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }; shot(app, "M5-V19-add-L"); save.tap()
        XCTAssertTrue(app.buttons["money-account-حساب الأسرة"].waitForExistence(timeout: 10)); XCTAssertEqual(net.label, before)
        // Owner, 5 Nov 2026: only a removal offers the undo line; saving an account stays quiet.
        XCTAssertFalse(app.buttons["undo-button"].exists)
    }
    func testKnownEditableOpeningBalanceCannotBeClearedAndSaved() {
        continueAfterFailure = false
        let app = open("accounts")
        app.buttons["money-accounts-add"].tap()
        let field = app.textFields["money-account-name"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("حساب فارغ")
        let bank = app.textFields["money-account-bank"]; bank.tap(); bank.typeText("مصرف الاختبار")
        app.buttons["money-account-keyboard-done"].tap()
        let save = app.buttons["money-account-save"]; for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }; save.tap()
        let row = app.buttons["money-account-حساب فارغ"]; XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let opening = app.textFields["money-account-opening"]
        XCTAssertTrue(opening.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(opening.isEnabled, "A regular account's opening balance is editable")
        opening.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        opening.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        app.buttons["money-account-keyboard-done"].tap()
        for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(save.isEnabled, "A known but editable opening balance cannot be saved empty")
        XCTAssertTrue(app.staticTexts["money-account-waiting"].waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M5-V19-empty-opening-L")
    }
    /// Item 34: an account added by mistake is removed from its sheet after a confirmation, and the toast brings it back.
    func testUnusedAccountRemovesWithConfirmationAndUndo() {
        continueAfterFailure = false
        let app = open("accounts")
        app.buttons["money-accounts-add"].tap()
        let field = app.textFields["money-account-name"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("حساب زائد")
        let bank = app.textFields["money-account-bank"]; bank.tap(); bank.typeText("مصرف الاختبار")
        app.buttons["money-account-keyboard-done"].tap()
        let save = app.buttons["money-account-save"]; for _ in 0..<5 where !save.isHittable { app.swipeUp(velocity: .slow) }; save.tap()
        let row = app.buttons["money-account-حساب زائد"]; XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let remove = app.buttons["money-account-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<5 where !remove.isHittable { app.swipeUp(velocity: .slow) }
        shot(app, "M5-V19-remove-L"); remove.tap()
        let confirm = app.buttons.matching(identifier: "money-account-remove-confirm"); XCTAssertTrue(confirm.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M5-V19-remove-confirm-L"); confirm.firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["حُذف الحساب"].waitForExistence(timeout: 5), app.debugDescription)
        let undo = app.buttons["تراجع"]; XCTAssertTrue(undo.waitForExistence(timeout: 5)); undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
    }
    func testWrappedAccountNamesAndScrolledRoots() {
        continueAfterFailure = false
        let app = open("accounts", wrappedNames: true)
        shot(app, "M5-V19-wrapped-accounts-L")
        let last = app.buttons["money-account-حساب آخر"]
        for _ in 0..<8 where !last.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(last.isOnScreen(in: app), app.debugDescription)
        shot(app, "M5-V19-wrapped-accounts-s1-L")
        last.tapCentre()
        XCTAssertTrue(app.textFields["money-account-name"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["money-account-name"].value as? String, "حساب آخر")
    }
    func testHiddenAndEmpty() {
        continueAfterFailure = false
        let hidden = open("hidden"); XCTAssertTrue(hidden.staticTexts["money-accounts-net"].label.contains("•••")); shot(hidden, "M5-V19-hidden-L")
        hidden.buttons["money-accounts-reveal"].tap(); XCTAssertFalse(hidden.staticTexts["money-accounts-net"].label.contains("•••")); hidden.terminate()
        let empty = open("empty"); XCTAssertTrue(empty.staticTexts["money-accounts-empty"].exists); XCTAssertTrue(empty.buttons["money-accounts-empty-add"].exists); shot(empty, "M5-V19-empty-L")
    }
    func testHiddenOpeningBalanceRequiresExplicitRevealInAccountSheet() {
        continueAfterFailure = false
        let app = open("hidden")
        let account = app.buttons["money-account-الحساب الجاري"]
        for _ in 0..<8 where !account.isOnScreen(in: app) || account.frame.maxY > app.frame.maxY - 120 { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(account.isOnScreen(in: app), app.debugDescription)
        account.tapCentre()
        XCTAssertTrue(app.staticTexts["رصيد البداية محفوظ ومخفي حتى تُظهر الأرقام."].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.textFields["money-account-opening"].exists, app.debugDescription)
        shot(app, "M5-V19-account-editor-redacted-L")
        app.buttons["money-account-reveal-opening"].tap()
        let balance = app.textFields["money-account-opening"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(balance.value as? String, "128500.00")
        XCTAssertFalse(balance.isEnabled, "A revealed fixed checkpoint stays protected from editing.")
        shot(app, "M5-V19-account-editor-revealed-L")
    }
    func testUnknownBalanceOffersExplicitBankCheckpoint() {
        continueAfterFailure = false
        let app = open("accounts", unknownBalance: true)
        XCTAssertTrue(app.staticTexts["لم يُعرف رصيدها بعد"].firstMatch.waitForExistence(timeout: 10))
        shot(app, "M5-18-unknown-account-L")
        let reconcile = app.buttons["money-accounts-unknown-reconcile"]
        for _ in 0..<8 where !reconcile.isHittable { app.swipeUp(velocity: .slow) }
        reconcile.tap()
        let unknown = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "money-reconcile-unknown-")).firstMatch
        XCTAssertTrue(unknown.waitForExistence(timeout: 10)); unknown.tap()
        let field = app.textFields["money-account-opening"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); XCTAssertTrue(field.isEnabled)
        XCTAssertFalse(app.buttons["money-account-save"].isEnabled, "An unknown balance must not silently become zero")
        field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "900")
        app.buttons["money-account-keyboard-done"].tap()
        let save = app.buttons["money-account-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        save.tap()
        XCTAssertTrue(app.staticTexts["money-reconcile-expected"].waitForExistence(timeout: 10))
        XCTAssertFalse(unknown.exists)
        shot(app, "M5-18-established-balance-L")
    }

    func testMoneyRootWaitsForNewAccountDraftThenReturnsAfterSave() {
        continueAfterFailure = false
        let app = open("empty", rootRouteHarness: true)
        app.buttons["money-accounts-add"].tap()
        let name = app.textFields["money-account-name"]; XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap(); name.typeText("حساب الرابط")
        let bank = app.textFields["money-account-bank"]; bank.tap(); bank.typeText("مصرف الاختبار")
        app.buttons["money-account-keyboard-done"].tap()
        let balance = app.textFields["money-account-opening"]
        for _ in 0..<5 where !balance.isHittable { app.swipeUp(velocity: .slow) }
        balance.tap(); balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (balance.value as? String)?.count ?? 0) + "1000")
        app.buttons["money-account-keyboard-done"].tap()
        let route = app.buttons["money-root-test-route"]
        for _ in 0..<8 where !route.isHittable { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(route.isHittable, app.debugDescription); route.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(name.value as? String, "حساب الرابط")
        let save = app.buttons["money-account-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isEnabled, app.debugDescription); save.tap()
        XCTAssertTrue(app.staticTexts["money-title"].waitForExistence(timeout: 15), app.debugDescription)
    }

    func testMoneyRootWaitsForUnchangedAccountSaveInFlight() {
        continueAfterFailure = false
        let app = open("accounts", rootRouteHarness: true, saveHoldMS: 3500)
        app.buttons["money-account-الحساب الجاري"].tap()
        let name = app.textFields["money-account-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(name.value as? String, "الحساب الجاري")
        let save = app.buttons["money-account-save"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(save.isEnabled, app.debugDescription)
        save.tap()
        XCTAssertFalse(name.isEnabled, "Account fields cannot change after the save payload has been captured.")
        XCTAssertFalse(app.textFields["money-account-bank"].isEnabled, app.debugDescription)
        XCTAssertFalse(app.textFields["money-account-senders"].isEnabled, app.debugDescription)
        let route = app.buttons["money-root-test-route"]
        for _ in 0..<8 where !route.isHittable { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(route.isHittable, app.debugDescription)
        route.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 3), "A route must wait even when an unchanged account is saving.")
        XCTAssertTrue(app.staticTexts["money-title"].waitForExistence(timeout: 15), app.debugDescription)
    }

    // Owner, 22 Nov 2026: exchange rates and manual income from the accounts screen.
    private func openWithForeignAccount() -> XCUIApplication {
        let app = XCUIApplication(); app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": "accounts", "MADAR_UI_MONEY_FOREIGN_ACCOUNT": "1", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-17T12:00:00+03:00"]
        app.launch(); let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 20)); tab.tap()
        let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("المال"); app.buttons["money-open"].tap()
        let door = app.buttons["money-accounts-open"]; XCTAssertTrue(door.waitForExistence(timeout: 10)); for _ in 0..<8 where !door.isHittable { app.swipeUp(velocity: .slow) }; door.tap()
        XCTAssertTrue(app.staticTexts["money-accounts-net"].waitForExistence(timeout: 10))
        return app
    }
    func testRatesSheetNormalisesArabicDigitsAndShowsAConcreteExample() {
        continueAfterFailure = false
        let app = openWithForeignAccount()
        let door = app.buttons["money-rates-door"]
        for _ in 0..<8 where !door.exists || !door.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(door.waitForExistence(timeout: 5), app.debugDescription); door.tap()
        let field = app.textFields["money-rate-field-USD"]; XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.tap(); field.typeText("٣٫٧٥")
        let example = app.staticTexts["money-rate-example-USD"]; XCTAssertTrue(example.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(example.label.contains("١٠٠") && example.label.contains("٣٧٥"), example.label)
        app.buttons["money-rate-save-USD"].tap()
        let current = app.staticTexts["money-rate-current-USD"]; XCTAssertTrue(current.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(current.label.contains("٣٫٧٥"), current.label)

        let currencyPicker = app.buttons["money-rate-add-currency"]
        for _ in 0..<4 where !currencyPicker.isHittable { app.swipeDown(velocity: .slow) }
        currencyPicker.tap()
        let dirham = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "(AED)")).firstMatch
        XCTAssertTrue(dirham.waitForExistence(timeout: 5), app.debugDescription)
        dirham.tap()
        let newField = app.textFields["money-rate-field-AED"]
        XCTAssertTrue(newField.waitForExistence(timeout: 5), app.debugDescription)
        newField.tap(); newField.typeText("١٫٠٢")
        app.buttons["money-rate-save-AED"].tap()
        let newRate = app.staticTexts["money-rate-current-AED"]
        XCTAssertTrue(newRate.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(newRate.label.contains("١٫٠٢"), newRate.label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "owner-money-rates-L"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    func testManualIncomeIsLoggedIntoATrackedAccount() {
        continueAfterFailure = false
        let app = openWithForeignAccount()
        let door = app.buttons["money-income-door"]
        for _ in 0..<8 where !door.exists || !door.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(door.waitForExistence(timeout: 5), app.debugDescription); door.tap()
        let amount = app.textFields["money-income-amount"]; XCTAssertTrue(amount.waitForExistence(timeout: 8), app.debugDescription)
        let save = app.buttons["money-income-save"]; XCTAssertFalse(save.isEnabled)
        amount.tap(); amount.typeText("250")
        XCTAssertTrue(save.isEnabled); save.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10), "The sheet closes once the income is recorded.")
    }
}
