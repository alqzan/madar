import XCTest

/// M4-V04 · bahw/05-W4-Takhsis: customise shows the live lobby model, sizes and hides blocks through `bahw.layout`, and reset restores it.
@MainActor final class BahwCustomizeUITests: XCTestCase {
    func testBlocksSizeHideAndReset() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_NOW": "2026-10-09T16:20:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        XCTAssertTrue(app.buttons["tab-customize"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["tab-customize"].tap()
        // Owner, 3 Nov: the lobby's widgets and sizes live behind «أقسامك والبهو» on the settings home.
        func openSections() {
            let sections = app.buttons["settings-link-أقسامك والبهو"]; XCTAssertTrue(sections.waitForExistence(timeout: 10), app.debugDescription); sections.tap()
            XCTAssertTrue(element("bahw-custom-blocks").waitForExistence(timeout: 10), app.debugDescription)
        }
        openSections()
        for block in ["habits", "quran", "mal", "year", "upcoming", "notes", "mihbara"] {
            XCTAssertTrue(element("bahw-custom-block-" + block).exists, block)
        }
        capture(app, "M4-V04-customize-L")
        app.swipeUp(); capture(app, "M4-V04-customize-s1-L"); app.swipeUp(); capture(app, "M4-V04-customize-s2-L")
        app.swipeDown(); app.swipeDown()
        // Keep taps clear of the tab bar.
        func reveal(_ e: XCUIElement) { var n = 0; while n < 6 && (!e.isHittable || e.frame.maxY > app.frame.maxY - 150) { app.swipeUp(velocity: .slow); n += 1 } }
        func revealUp(_ e: XCUIElement) { var n = 0; while n < 6 && (!e.isHittable || e.frame.minY < 80) { app.swipeDown(velocity: .slow); n += 1 } }

        let wide = app.buttons["bahw-custom-size-quran-wide"]; XCTAssertTrue(wide.waitForExistence(timeout: 5)); reveal(wide); wide.tap()
        XCTAssertTrue(wide.isSelected)
        let visible = app.switches["bahw-custom-visible-year"]; reveal(visible); visible.tap()
        XCTAssertEqual(visible.value as? String, "0")
        app.buttons["tab-foundation"].tap()
        XCTAssertTrue(element("bahw-block-quran").waitForExistence(timeout: 8))
        XCTAssertFalse(element("bahw-block-year").exists)

        app.buttons["tab-customize"].tap()
        // The room keeps its pushed page; go back to the settings home for the general reset.
        let resetDoor = app.buttons["settings-door-أعِد الإعدادات المتفق عليها"]
        if !resetDoor.waitForExistence(timeout: 3) { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(resetDoor.waitForExistence(timeout: 8), app.debugDescription); reveal(resetDoor); resetDoor.tap()
        let confirm = app.buttons["أعِد الافتراضي"]; XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription); confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5)); revealUp(app.buttons["settings-link-أقسامك والبهو"]); openSections()
        XCTAssertTrue(app.buttons["bahw-custom-size-quran-small"].waitForExistence(timeout: 5)); reveal(app.buttons["bahw-custom-size-quran-small"])
        XCTAssertTrue(app.buttons["bahw-custom-size-quran-small"].isSelected)
        XCTAssertEqual(app.switches["bahw-custom-visible-year"].value as? String, "1")
    }

    func testHabitReminderDefaultUndoAndNewHabit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        func openReminderSettings() {
            let customize = app.buttons["tab-customize"]
            XCTAssertTrue(customize.waitForExistence(timeout: 15), app.debugDescription); customize.tap()
            let search = app.textFields["settings-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription); search.tap(); search.typeText("bahw.reminder\n")
        }
        func waitSelected(_ element: XCUIElement) {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed, app.debugDescription)
        }
        openReminderSettings()
        let dot = app.buttons["option-bahw.reminder-dot"], push = app.buttons["option-bahw.reminder-push"]
        XCTAssertTrue(dot.waitForExistence(timeout: 10), app.debugDescription); XCTAssertTrue(push.isSelected, "a new habit's reminder starts as a gentle notification (owner, 4 Nov 2026)")
        // An ordinary settings change shows no «تراجع» toast (owner, 24–30 Oct); it is corrected where it was made.
        dot.tap(); waitSelected(dot)
        XCTAssertFalse(app.buttons["undo-button"].exists)
        push.tap(); waitSelected(push)
        dot.tap(); waitSelected(dot)
        push.tap(); waitSelected(push)
        capture(app, "OR-03-habit-reminder-settings-L")
        app.terminate(); app.launch(); finishOnboarding(app); openReminderSettings(); waitSelected(push)

        app.buttons["tab-foundation"].tap()
        let openHabits = app.buttons["bahw-habits-open"]
        XCTAssertTrue(openHabits.waitForExistence(timeout: 10)); openHabits.tap()
        let first = app.buttons["habit-first"]
        XCTAssertTrue(first.waitForExistence(timeout: 10)); first.tap()
        let name = app.textFields["habit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.tap(); name.typeText("عادة جديدة")
        let reminder = app.descendants(matching: .any)["habit-reminder"]
        for _ in 0..<6 where !reminder.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(reminder.isHittable, app.debugDescription)
        XCTAssertTrue(reminder.label.contains("إشعار لطيف"), app.debugDescription)
        XCTAssertTrue(app.staticTexts["يصلك الإشعار في بداية وقت العادة."].exists, app.debugDescription)
        capture(app, "OR-03-new-habit-reminder-L")

        // Linked habits are read from their owning room; the scheduler does not send this custom-habit alert for them.
        let source = app.buttons["habit-source"]
        for _ in 0..<6 where !source.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(source.isHittable, app.debugDescription); source.tap()
        app.buttons["ورد الحفظ من القرآن"].tap()
        for _ in 0..<6 where !reminder.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(reminder.isHittable, app.debugDescription)
        XCTAssertTrue(reminder.label.contains("نقطة في البهو"), app.debugDescription)
        reminder.tap()
        // Query the open menu only: the settings room kept behind the sheet shows the same option labels.
        let menu = app.collectionViews.firstMatch; XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(menu.buttons["إشعار لطيف"].exists, app.debugDescription)
        menu.buttons["نقطة في البهو"].tap()
        for _ in 0..<6 where !source.isHittable { app.swipeDown(velocity: .slow) }
        source.tap(); app.buttons["أسجّلها هنا"].tap()
        for _ in 0..<6 where !reminder.isHittable { app.swipeUp(velocity: .slow) }
        reminder.tap(); let pushItem = app.collectionViews.buttons["إشعار لطيف"]; XCTAssertTrue(pushItem.waitForExistence(timeout: 5), app.debugDescription); pushItem.tap()
        app.buttons["habit-save"].tap()
        // A saved habit opens in the room's story first (owner, 16 Nov 2026); its details hold «عدّل».
        let details = app.buttons["habit-story-details"].firstMatch
        if !details.exists {
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "عادة جديدة،")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription); row.tap()
        }
        XCTAssertTrue(details.waitForExistence(timeout: 5), app.debugDescription); details.tap()
        let edit = app.buttons["habit-edit"]
        for _ in 0..<6 where !edit.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(edit.isHittable, app.debugDescription); edit.tap()
        for _ in 0..<6 where !reminder.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(reminder.isHittable, app.debugDescription)
        XCTAssertTrue(reminder.label.contains("إشعار لطيف"), app.debugDescription)
    }
    func testRoomContentVisibilityPersistsAndResetRestoresRooms() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L",
                                 "MADAR_UI_HABIT_FIXTURE": "showcase", "MADAR_UI_QURAN_FIXTURE": "home",
                                 "MADAR_UI_MONEY_FIXTURE": "showcase", "MADAR_UI_MIHBARA_FIXTURE": "home",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        func openLayout(_ room: String) {
            let customize = app.buttons["tab-customize"]
            XCTAssertTrue(customize.waitForExistence(timeout: 15)); customize.tap()
            if app.buttons["room-layout-back"].exists { app.buttons["room-layout-back"].tap() }
            let search = app.textFields["settings-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            if app.buttons["settings-clear-search"].exists { app.buttons["settings-clear-search"].tap() }
            search.tap(); search.typeText("ما يعرضه كل باب\n")
            let link = app.buttons["room-layout-" + room]
            XCTAssertTrue(link.waitForExistence(timeout: 10), app.debugDescription); link.tap()
            XCTAssertTrue(app.buttons["room-layout-reset"].waitForExistence(timeout: 10))
        }
        func setVisible(_ room: String, _ id: String, _ visible: Bool) {
            let toggle = app.switches["room-block-" + room + "-" + id]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
            if (toggle.value as? String == "1") != visible { toggle.tap() }
            let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", visible ? "1" : "0"), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        }
        openLayout("quran")
        XCTAssertFalse(app.switches["room-block-quran-sadr"].exists)
        setVisible("quran", "log14", false); setVisible("quran", "tools", false)
        capture(app, "OR-03-quran-content-L")
        app.buttons["tab-quran"].tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["quran-log14"].exists)
        XCTAssertFalse(app.buttons["quran-tool-qiyam"].exists)
        capture(app, "OR-03-quran-hidden-L")
        app.terminate(); app.launch(); finishOnboarding(app)
        app.buttons["tab-quran"].tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["quran-log14"].exists)
        openLayout("quran"); app.buttons["room-layout-reset"].tap()
        let restored = app.switches["room-block-quran-log14"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: restored)], timeout: 10), .completed)
        app.buttons["tab-quran"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["quran-log14"].waitForExistence(timeout: 10))

        openLayout("mal"); setVisible("mal", "limits", false)
        XCTAssertFalse(app.switches["room-block-mal-now"].exists)
        capture(app, "OR-03-money-content-L")
        app.buttons["tab-money"].tap()
        XCTAssertTrue(app.buttons["money-obligations-open"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["money-categories-open"].exists)
        app.terminate(); app.launch(); finishOnboarding(app); app.buttons["tab-money"].tap()
        XCTAssertTrue(app.buttons["money-obligations-open"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["money-categories-open"].exists)
        openLayout("mal"); app.buttons["room-layout-reset"].tap()
        let limits = app.switches["room-block-mal-limits"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: limits)], timeout: 10), .completed)
        app.buttons["tab-money"].tap()
        XCTAssertTrue(app.buttons["money-categories-open"].waitForExistence(timeout: 10))
        // FB-34: the Mihbara keeps only its shelves, and the editor offers no notebook or desk to hide.
        openLayout("mihbara")
        XCTAssertTrue(app.switches["room-block-mihbara-shelf"].waitForExistence(timeout: 10) || app.staticTexts["رفوف الكتب"].exists, app.debugDescription)
        XCTAssertFalse(app.switches["room-block-mihbara-notebook"].exists)
        XCTAssertFalse(app.switches["room-block-mihbara-desk"].exists)
        capture(app, "OR-03-mihbara-content-L")
    }

    func testSmartPresenceLevelsUndoPersistAndOpenSuggestedRooms() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L",
                                 "MADAR_UI_HABIT_FIXTURE": "empty", "MADAR_UI_QURAN_FIXTURE": "home",
                                 "MADAR_UI_NOW": "2026-10-15T20:00:00+03:00", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        func openSetting() {
            app.buttons["tab-customize"].tap()
            let search = app.textFields["settings-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            if app.buttons["settings-clear-search"].exists { app.buttons["settings-clear-search"].tap() }
            search.tap(); search.typeText("bahw.smartPresence\n")
        }
        func selected(_ id: String) {
            let option = app.buttons["option-bahw.smartPresence-" + id]
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: option)], timeout: 10), .completed)
        }
        func reveal(_ item: XCUIElement) {
            for _ in 0..<8 { if item.isHittable && item.frame.maxY < app.frame.maxY - 170 { return }; app.swipeUp(velocity: .slow) }
            XCTAssertTrue(item.isHittable, app.debugDescription)
        }
        // FB-39 (owner, 6 Nov): «متوسط» is the default; «هادئ» hides the suggestions.
        openSetting(); selected("medium")
        app.buttons["option-bahw.smartPresence-calm"].tap(); selected("calm")
        app.buttons["tab-foundation"].tap()
        XCTAssertFalse(app.buttons["bahw-suggestion-quran"].exists)
        XCTAssertFalse(app.buttons["bahw-suggestion-notes"].exists)
        openSetting(); app.buttons["option-bahw.smartPresence-medium"].tap(); selected("medium")
        app.buttons["tab-foundation"].tap()
        let quran = app.buttons["bahw-suggestion-quran"]
        XCTAssertTrue(quran.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["bahw-suggestion-notes"].exists)
        reveal(quran); capture(app, "OR-03-smart-medium-L"); quran.tap()
        XCTAssertTrue(app.staticTexts["quran-coverage-title"].waitForExistence(timeout: 15))
        // Batch 3: the lobby step opens the ready session itself; it covers the tab bar until closed.
        let closeSession = app.buttons["quran-session-close"]
        if closeSession.waitForExistence(timeout: 5) {
            closeSession.tap()
            let keep = app.buttons["quran-session-keep"]
            XCTAssertTrue(keep.waitForExistence(timeout: 8), app.debugDescription); keep.tap()
            XCTAssertTrue(closeSession.waitForNonExistence(timeout: 10), app.debugDescription)
        }
        // FB-32: a setting change shows no undo line; the reset at the foot of the page brings the default back.
        openSetting(); app.buttons["option-bahw.smartPresence-present"].tap(); selected("present")
        capture(app, "OR-03-smart-settings-L")
        app.terminate(); app.launch(); finishOnboarding(app)
        app.buttons["tab-foundation"].tap()
        let diary = app.buttons["bahw-suggestion-notes"]
        XCTAssertTrue(diary.waitForExistence(timeout: 15), app.debugDescription)
        reveal(diary); capture(app, "OR-03-smart-present-L"); diary.tap()
        XCTAssertTrue(app.textViews["diary-editor-text"].waitForExistence(timeout: 15), app.debugDescription)
    }

    /// B2-18: the central search also finds a setting that lives on a room's own page and opens that page.
    func testSearchFindsRoomSettingsAndOpensTheirPage() {
        openSalarySetting(fixture: "showcase")
    }

    func testMoneySettingsSearchOpensDuringActiveTrip() {
        openSalarySetting(fixture: "travel")
    }

    private func openSalarySetting(fixture: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_MONEY_FIXTURE": fixture,
                                 "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-17T12:00:00+03:00"]
        app.launch(); finishOnboarding(app)
        app.buttons["tab-customize"].tap()
        let search = app.textFields["settings-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
        search.tap(); search.typeText("يوم الراتب\n")
        let hit = app.buttons["room-setting-mal.salaryDay"]
        XCTAssertTrue(hit.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(hit.label.contains("المال"), hit.label)
        hit.tap()
        XCTAssertTrue(app.descendants(matching: .any)["money-settings"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["money-settings-salary-day"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["money-settings-page-2"].isSelected)
        app.buttons["money-settings-close"].tap()
        XCTAssertTrue(hit.waitForExistence(timeout: 5), app.debugDescription)
    }

    /// Batch 3: «وضع الأساسيات» folds the «متقدم» group away on the settings home; searching still finds what it hides.
    func testEssentialsModeFoldsTheAdvancedGroupAway() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        app.buttons["tab-customize"].tap()
        let search = app.textFields["settings-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
        let advanced = app.descendants(matching: .any)["settings-advanced"].firstMatch
        for _ in 0..<14 where !advanced.exists { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(advanced.exists, "«متقدم» is on the settings home by default")
        for _ in 0..<14 { app.swipeDown(velocity: .fast) }
        search.tap(); search.typeText("الأساسيات")
        let toggle = app.switches["setting-core.essentials"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        for _ in 0..<14 { app.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.descendants(matching: .any)["settings-advanced"].firstMatch.exists, "Essentials mode hides the «متقدم» group")
    }

    func testRejectedActionsStayReachableAfterReadFailureAndReload() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L",
            "MADAR_UI_THEME": "light", "MADAR_UI_REJECTED_READ_FAIL_ONCE": "1"
        ]
        app.launch(); finishOnboarding(app)
        let settings = app.buttons["bahw-customize"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription)
        settings.tap()
        let entry = app.buttons["settings-rejected-actions"]
        for _ in 0..<10 where !entry.isHittable { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(entry.isHittable, app.debugDescription)
        entry.tap()

        let reload = app.buttons["rejected-actions-reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["rejected-actions-read-failure"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "rejected-actions-read-retry"
        attachment.lifetime = .keepAlways
        add(attachment)
        reload.tap()
        XCTAssertTrue(reload.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(entry.exists, "A readable empty queue clears the settings row.")
    }

    /// Batch 3: «صحة مدار» opens from the settings home and gives a verdict plus the backup row (a fresh store has no backup yet).
    func testMadarHealthPageShowsAVerdictAndTheBackupRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch(); finishOnboarding(app)
        app.buttons["tab-customize"].tap()
        let link = app.buttons["settings-link-صحة مدار"]
        for _ in 0..<14 where !link.exists || !link.isHittable { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(link.isHittable, app.debugDescription)
        link.tap()
        XCTAssertTrue(app.descendants(matching: .any)["health-verdict"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        let backup = app.descendants(matching: .any)["health-backup"].firstMatch
        XCTAssertTrue(backup.exists, app.debugDescription)
        // 29 Nov 2026: no password to set up, so the first automatic backup may already have run when the page opens.
        XCTAssertTrue(backup.label.contains("لا توجد نسخة بعد") || backup.label.contains("نُسخت بياناتك"), backup.label)
    }

    func testMadarHealthSeparatesAnUnreadableBackupFromNoBackupAndRetries() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_SIZE": "L", "MADAR_UI_HEALTH_FAIL_FIRST": "1"]
        app.launch(); finishOnboarding(app)
        let settings = app.buttons["bahw-customize"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription)
        settings.tap()
        let link = app.buttons["settings-link-صحة مدار"]
        for _ in 0..<9 where !link.isHittable { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(link.isHittable, app.debugDescription)
        link.tap()

        let retry = app.buttons["health-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        let verdict = app.descendants(matching: .any)["health-verdict"].firstMatch
        XCTAssertFalse(verdict.exists)
        let backup = app.descendants(matching: .any)["health-backup"].firstMatch
        XCTAssertTrue(backup.label.contains("تعذّرت قراءة حالة النسخ"), backup.label)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "health-backup-read-retry"
        attachment.lifetime = .keepAlways
        add(attachment)
        retry.tap()
        XCTAssertTrue(verdict.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(retry.exists)
        // 29 Nov 2026: no password to set up, so the first automatic backup may already have run when the page opens.
        XCTAssertTrue(backup.label.contains("لا توجد نسخة بعد") || backup.label.contains("نُسخت بياناتك"), backup.label)
    }

    func testHabitWidgetScopeLabelsUndoAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_HABIT_FIXTURE": "showcase", "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light"]
        app.launch()
        func openScope() {
            let tab = app.buttons["tab-customize"]; XCTAssertTrue(tab.waitForExistence(timeout: 15)); tab.tap()
            let search = app.textFields["settings-search"]; XCTAssertTrue(search.waitForExistence(timeout: 10))
            if app.buttons["settings-clear-search"].exists { app.buttons["settings-clear-search"].tap() }
            search.tap(); search.typeText("bahw.widgetScope\n")
        }
        func selected(_ id: String) { XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons[id])], timeout: 10), .completed) }
        openScope()
        let now = app.buttons["option-bahw.widgetScope-todayOnly"], full = app.buttons["option-bahw.widgetScope-todayAndAfter"]
        XCTAssertTrue(full.waitForExistence(timeout: 10)); XCTAssertEqual(full.label, "اليوم كله"); XCTAssertEqual(now.label, "الآن فقط")
        selected("option-bahw.widgetScope-todayAndAfter")
        // Owner, 24–30 Oct: an ordinary settings change shows no «تراجع» toast (only removals do); it is corrected where it was made.
        now.tap(); selected("option-bahw.widgetScope-todayOnly")
        XCTAssertFalse(app.buttons["undo-button"].exists)
        full.tap(); selected("option-bahw.widgetScope-todayAndAfter")
        now.tap(); selected("option-bahw.widgetScope-todayOnly"); capture(app, "OR-03-habit-widget-scope-L")
        app.terminate(); app.launch(); openScope(); selected("option-bahw.widgetScope-todayOnly")
    }

    private func finishOnboarding(_ app: XCUIApplication) {
        if app.buttons["first-run-skip"].waitForExistence(timeout: 2) { app.buttons["first-run-skip"].tap() }
        let start = app.buttons["first-run-continue"]
        if start.waitForExistence(timeout: 2) { start.tap(); if start.exists && start.isHittable { start.tap() } }
        // This store reaches the location step: without a city the first-run cover stays over the lobby and every tap below is lost.
        let city = app.buttons["first-run-city"]
        guard city.waitForExistence(timeout: 2) else { return }
        city.tap()
        let field = app.textFields["city-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription); field.tap(); field.typeText("الرياض")
        let hit = app.buttons["city-hit-الرياض"]
        XCTAssertTrue(hit.waitForExistence(timeout: 5), app.debugDescription); hit.tap()
        if field.waitForExistence(timeout: 2) { app.navigationBars.buttons.firstMatch.tap() }
        // B2-12: the city is the last step; choosing it ends the first run.
        XCTAssertTrue(city.waitForNonExistence(timeout: 10), app.debugDescription)
    }
    private func capture(_ app: XCUIApplication, _ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
}
