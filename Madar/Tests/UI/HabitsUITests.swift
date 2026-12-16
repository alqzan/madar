import XCTest
import UIKit

@MainActor final class HabitsUITests:XCTestCase {
    private func app(_ fixture:String, appearance:String = "light", now:String = "2026-10-15T20:00:00+03:00", firstCalendar: String? = nil, habitWriteHoldMS: Int? = nil, rootRouteHarness: Bool = false, readFailureOnce: Bool = false)->XCUIApplication {
        let app=XCUIApplication();var environment=["MADAR_UI_STORE_ID":UUID().uuidString,"MADAR_UI_HABIT_FIXTURE":fixture,"MADAR_UI_NOW":now,"MADAR_UI_SIZE":"L","MADAR_UI_THEME":appearance]
        if let firstCalendar { environment["MADAR_UI_FIRST_CALENDAR"] = firstCalendar }
        if let habitWriteHoldMS { environment["MADAR_UI_HABIT_WRITE_HOLD_MS"] = String(habitWriteHoldMS) }
        if rootRouteHarness { environment["MADAR_UI_BAHW_ROOT_ROUTE_HARNESS"] = "1" }
        if readFailureOnce { environment["MADAR_UI_HABIT_READ_FAILURE_ONCE"] = "1" }
        app.launchEnvironment=environment;app.launch();return app
    }
    /// Scroll until the row is on screen, from either side: under iOS 27's toolbar layer `isHittable` never turns
    /// true, so a loop on it overshot the row by a whole page (checklist row 29).
    private func reachRow(_ app: XCUIApplication, _ row: XCUIElement) {
        for _ in 0..<10 {
            if row.isOnScreen(in: app) && row.frame.maxY < app.frame.maxY - 120 { return }
            if row.exists && row.frame.minY < 50 { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
    }
    /// Owner, 10 Dec 2026: a row's name logs the habit; its streak and beads open the story.
    private func storyButton(_ app:XCUIApplication,_ row:XCUIElement)->XCUIElement{app.buttons["habit-story-open-"+row.identifier.replacingOccurrences(of:"habit-row-",with:"")]}
    /// Owner, 17 Nov 2026: habits is a tab of its own, no longer a lobby sub-room.
    /// A row now chooses the habit and opens its story; «التفاصيل» on the story opens the sheet.
    private func openDetail(_ app:XCUIApplication,_ row:XCUIElement){let d=app.buttons["habit-story-details"].firstMatch;if !d.exists{storyButton(app,row).tapCentre()};XCTAssertTrue(d.waitForExistence(timeout:5),app.debugDescription);d.tap()}
    private func open(_ app:XCUIApplication){let tab=app.buttons["tab-habits"].firstMatch;XCTAssertTrue(tab.waitForExistence(timeout:20));tab.tap();XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout:10))}
    private func shot(_ app:XCUIApplication,_ name:String){guard ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] != nil else {return};let s=app.screenshot(),a=XCTAttachment(screenshot:s);a.name=name;a.lifetime = .keepAlways;add(a); if let dir=ProcessInfo.processInfo.environment["MADAR_SHOT_DIR"] { try? s.pngRepresentation.write(to:URL(fileURLWithPath:dir).appendingPathComponent(name+".png")) }}
    func testFailedFirstReadShowsRetryAndKeepsExistingHabits() {
        continueAfterFailure = false
        let app = app("partialDuration", readFailureOnce: true)
        open(app)

        let retry = app.buttons["habits-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["habit-first"].exists)
        shot(app, "Habits-read-retry-L")
        retry.tap()

        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "قراءة هادئة،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(retry.exists)
    }

    func testAutomaticThemeUsesResolvedAppearanceInLobbyAndHabitSheets() throws {
        continueAfterFailure = false
        // Fixture leaves core.theme at its schema default, auto. Only the root's resolved scheme is forced.
        for appearance in ["dark", "light"] {
            let app = app("showcase", appearance: appearance)
            XCTAssertTrue(app.descendants(matching: .any)["bahw-greeting"].waitForExistence(timeout: 15))
            shot(app, "M4-auto-\(appearance)-lobby-L"); try assertPaper(app, dark: appearance == "dark")
            open(app)
            shot(app, "M4-auto-\(appearance)-habits-L"); try assertPaper(app, dark: appearance == "dark")
            let water = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "الماء،")).firstMatch
            XCTAssertTrue(water.waitForExistence(timeout: 5)); for _ in 0..<6 where !water.isOnScreen(in: app) || water.frame.maxY > app.frame.maxY - 150 { app.swipeUp(velocity: .slow) }; openDetail(app,water)
            XCTAssertTrue(app.staticTexts["habit-progress"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-detail-L"); try assertPaper(app, dark: appearance == "dark")
            let past = app.buttons["habit-past-day"]
            for _ in 0..<6 where !past.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(past.isOnScreen(in: app), app.debugDescription); past.tapCentre()
            XCTAssertTrue(app.buttons["habit-past-save"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-past-L"); try assertPaper(app, dark: appearance == "dark")
            app.buttons["إلغاء"].tap(); app.buttons["تمّ"].tap()
            let add = app.buttons["habit-add"]; XCTAssertTrue(add.waitForExistence(timeout: 5)); add.tap()
            XCTAssertTrue(app.textFields["habit-name"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-editor-L"); try assertPaper(app, dark: appearance == "dark")
            app.terminate()
        }
    }
    func testAutomaticThemeUsesResolvedAppearanceInYearAndWidgetPreviews() throws {
        continueAfterFailure = false
        for appearance in ["dark", "light"] {
            let app = app("showcase", appearance: appearance)
            let year = app.descendants(matching: .any)["bahw-block-year"]
            XCTAssertTrue(year.waitForExistence(timeout: 15))
            for _ in 0..<6 where !year.isHittable { app.swipeUp(velocity: .slow) }
            year.tap()
            XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10))
            shot(app, "M4-auto-\(appearance)-year-L"); try assertPaper(app, dark: appearance == "dark")
            let add = app.buttons["bahw-add-day"]
            for _ in 0..<8 where !add.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(add.isHittable); add.tap()
            XCTAssertTrue(app.textFields["bahw-day-title"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-day-L"); try assertPaper(app, dark: appearance == "dark")
            app.buttons["إلغاء"].tap(); app.buttons["bahw-year-back"].tap()
            app.buttons["tab-customize"].tap()
            let search = app.textFields["settings-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("ودجات")
            let gallery = app.buttons["room-widgets-gallery"]
            XCTAssertTrue(gallery.waitForExistence(timeout: 5)); gallery.tap()
            XCTAssertTrue(app.staticTexts["room-widgets-title"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-widgets-L"); try assertPaper(app, dark: appearance == "dark")
            app.buttons["room-widgets-lock"].tap()
            XCTAssertTrue(app.staticTexts["lock-widgets-title"].waitForExistence(timeout: 5))
            shot(app, "M4-auto-\(appearance)-lock-widgets-L"); try assertPaper(app, dark: appearance == "dark")
            app.terminate()
        }
    }
    private func assertPaper(_ app:XCUIApplication, dark:Bool, file:StaticString = #filePath, line:UInt = #line) throws {
        let image = try XCTUnwrap(app.screenshot().image.cgImage, file:file, line:line)
        let scale = CGFloat(image.width) / app.frame.width
        let pixel = try XCTUnwrap(image.cropping(to:CGRect(x:5*scale,y:150*scale,width:1,height:1)), file:file, line:line)
        var rgba = [UInt8](repeating:0,count:4)
        rgba.withUnsafeMutableBytes { bytes in
            let context = CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1))
        }
        let brightness = (Int(rgba[0])+Int(rgba[1])+Int(rgba[2]))/3
        XCTAssertTrue(dark ? brightness < 100 : brightness > 160,"Resolved appearance paper brightness: \(brightness)",file:file,line:line)
    }
    func testPausedLongerHabitsAreNotClaimedAsCompleted() throws {
        continueAfterFailure = false
        for fixture in ["pausedLater", "pausedLaterMixed"] {
            let app = app(fixture); open(app)
            let weekly = app.staticTexts["habit-orbit-progress-weekly"]
            XCTAssertTrue(weekly.waitForExistence(timeout: 5))
            XCTAssertEqual(weekly.label, "الأسبوع، لا أهداف في هذه الفترة")
            XCTAssertFalse(weekly.label.contains("٪"), "A paused-only period has no completion denominator.")
            // Every habit is on the page now: the frozen one rests in the longer list, labelled as frozen.
            let paused = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "صلة الأرحام،")).firstMatch
            XCTAssertTrue(paused.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(paused.label.contains("مجمّدة"), paused.label)
            shot(app, "M4-later-\(fixture)-all-L")
            app.terminate()
        }
    }
    func testSameDayTripFreezesHomeOnlyHabit() throws {
        continueAfterFailure = false
        let app = app("sameDayTrip"); open(app)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "عادة البيت،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        shot(app, "M4-same-day-trip-home-only-L")
        XCTAssertTrue(row.label.contains("مجمّدة"), row.label)
    }
    func testRapidCountHabitTapsDoNotDoubleLogWhileSaving() throws {
        continueAfterFailure = false
        let app = app("partialDuration", habitWriteHoldMS: 1200); open(app)
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-quick-")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 5), app.debugDescription)
        quick.tap()
        XCTAssertFalse(quick.isEnabled, "A count/duration completion stays locked until its write finishes.")
        if quick.isHittable { quick.tap() }

        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: quick)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); openDetail(app,row)
        let progress = app.staticTexts["habit-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.contains("١٥ من ٣٠"), progress.label)
        app.buttons["تمّ"].tap()

        XCTAssertTrue(quick.isEnabled); quick.tap()
        XCTAssertFalse(quick.isEnabled, "A new intentional tap is accepted after the previous save.")
        let enabledAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: quick)
        XCTAssertEqual(XCTWaiter.wait(for: [enabledAgain], timeout: 10), .completed)
        openDetail(app,row)
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.contains("٣٠ من ٣٠"), progress.label)
    }
    func testLongPressQuickLogAddsAnEnteredDurationAndLeavesTheDefaultTapUnchanged() throws {
        continueAfterFailure = false
        let app = app("partialDuration"); open(app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "قراءة هادئة،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription); reachRow(app, row)
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-quick-")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 5), app.debugDescription)
        quick.press(forDuration: 1)
        let custom = app.buttons["habit-custom-quantity-menu"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5), app.debugDescription)
        custom.tap()

        let alert = app.alerts["سجّل مقدارًا مختلفًا"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        let amount = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "الكمية")).firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5), app.debugDescription)
        let quantityPromptShot = XCTAttachment(screenshot: app.screenshot())
        quantityPromptShot.name = "RequestB14-custom-quantity-L"
        quantityPromptShot.lifetime = .keepAlways
        add(quantityPromptShot)
        amount.tap(); amount.typeText("5")
        alert.buttons.matching(identifier: "habit-custom-quantity-save").firstMatch.tap()

        let customSaved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "٥ من ٣٠"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [customSaved], timeout: 10), .completed, row.label)
        quick.tap()
        let defaultTapUnchanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "٢٠ من ٣٠"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [defaultTapUnchanged], timeout: 10), .completed, row.label)
    }
    func testLongPressQuickLogCanSaveTheEnteredAmountAsTheTapAmount() throws {
        continueAfterFailure = false
        let app = app("partialDuration"); open(app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "قراءة هادئة،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription); reachRow(app, row)
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-quick-")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 5), app.debugDescription)
        quick.press(forDuration: 1)
        app.buttons["habit-custom-quantity-menu"].tap()
        let alert = app.alerts["سجّل مقدارًا مختلفًا"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        let amount = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "الكمية")).firstMatch
        amount.tap(); amount.typeText("5")
        alert.buttons.matching(identifier: "habit-custom-quantity-save-default").firstMatch.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "٥ من ٣٠"), object: row)], timeout: 10), .completed, row.label)
        quick.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "١٠ من ٣٠"), object: row)], timeout: 10), .completed, row.label)
    }
    func testDurationHabitTimerStartsPausesResumesAndCanBeDiscarded() throws {
        continueAfterFailure = false
        let app = app("partialDuration"); open(app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "قراءة هادئة،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription); reachRow(app, row)
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-quick-")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 5), app.debugDescription)
        quick.press(forDuration: 1)
        let labelBefore = row.label
        let start = app.buttons["habit-timer-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), app.debugDescription)
        start.tap()
        XCTAssertTrue(app.staticTexts["habit-timer-elapsed"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(quick.exists, "the + gives way to the timer while one runs")
        let toggle = app.buttons["habit-timer-toggle"]
        XCTAssertEqual(toggle.label, "أوقف المؤقت")
        toggle.tap()
        XCTAssertEqual(app.buttons["habit-timer-toggle"].label, "تابع المؤقت")
        app.buttons["habit-timer-toggle"].tap()
        XCTAssertEqual(app.buttons["habit-timer-toggle"].label, "أوقف المؤقت")
        app.buttons["habit-timer-toggle"].press(forDuration: 1)
        let discard = app.buttons["habit-timer-discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), app.debugDescription)
        discard.tap()
        let confirm = app.buttons["ألغِه بلا تسجيل"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-quick-")).firstMatch.waitForExistence(timeout: 5), "discarding returns the +")
        XCTAssertEqual(row.label, labelBefore, "nothing was logged")
    }
    func testRapidLobbyHabitTapsDoNotDoubleLogWhileSaving() throws {
        continueAfterFailure = false
        let app = app("lobbySix", habitWriteHoldMS: 1200)
        let ring = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bahw-habit-ring-")).firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(ring.label.contains("الماء"), ring.label)
        for _ in 0..<6 where !ring.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(ring.isHittable)

        ring.tap()
        XCTAssertFalse(app.staticTexts["habits-title"].exists, "A quick-log tap should keep the lobby visible; only the header opens the room.")
        XCTAssertFalse(ring.isEnabled, "The lobby disables this habit's other entry points until its write finishes.")
        if ring.isHittable { ring.tap() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: ring)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
        let first = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "١ من ٨"), object: ring)
        XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 5), .completed, ring.label)

        ring.tap()
        XCTAssertFalse(ring.isEnabled)
        let enabledAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: ring)
        XCTAssertEqual(XCTWaiter.wait(for: [enabledAgain], timeout: 10), .completed)
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "٢ من ٨"), object: ring)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 5), .completed, ring.label)
    }
    func testPartialDurationIsNotACompleteDayAndPastSaveNamesItsAmount() throws {
        continueAfterFailure = false
        let app = app("partialDuration"); open(app)
        shot(app, "Final-habits-partial-L")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "قراءة هادئة،")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.press(forDuration: 1)
        app.buttons["فعلتها في يوم سابق"].tap()
        let save = app.buttons["habit-past-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5)); XCTAssertTrue(save.label.contains("١٥"), save.label)
        XCTAssertTrue(save.label.contains("دقيقة"), save.label); shot(app, "Final-habits-past-amount-L")
        save.tap(); XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        shot(app, "Final-habits-past-saved-L")
    }

    func testRenamingDurationHabitKeepsItsSavedTarget() {
        continueAfterFailure = false
        let app = app("partialDuration")
        open(app)
        func habitRow(named name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", name + "،")).firstMatch
        }

        let original = habitRow(named: "قراءة هادئة")
        XCTAssertTrue(original.waitForExistence(timeout: 5), app.debugDescription)
        openDetail(app, original)
        let edit = app.buttons["habit-edit"]
        for _ in 0..<6 where !edit.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(edit.isHittable, app.debugDescription)
        edit.tap()

        let name = app.textFields["habit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "وقت القراءة")
        app.buttons["habit-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))

        let renamed = habitRow(named: "وقت القراءة")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), app.debugDescription)
        openDetail(app, renamed)
        let progress = app.staticTexts["habit-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.contains("٣٠ دقيقة"), progress.label)
    }

    func testRenamingHabitKeepsReminderWithoutAFixedTime() {
        continueAfterFailure = false
        let app = app("empty")
        open(app)
        app.buttons["habit-first"].tap()
        let name = app.textFields["habit-name"]
        let save = app.buttons["habit-save"]
        let advanced = app.buttons["habit-advanced"]
        let reminder = app.buttons["habit-reminder"]
        let window = app.switches["habit-time-window"]

        func reveal(_ element: XCUIElement) {
            for _ in 0..<6 where !element.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.isHittable, app.debugDescription)
        }
        func editHabit(named name: String) {
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", name + "،")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
            openDetail(app, row)
            let edit = app.buttons["habit-edit"]
            reveal(edit)
            edit.tap()
        }
        func assertLearnedReminder() {
            reveal(window)
            XCTAssertEqual(window.value as? String, "0")
            let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "بلا وقت محدد يتعلّم مدار وقتك")).firstMatch
            XCTAssertTrue(hint.exists, app.debugDescription)
        }

        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        name.typeText("أذكار هادئة\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        reveal(advanced)
        advanced.tap()
        if !reminder.waitForExistence(timeout: 3), advanced.isHittable { advanced.tap() }
        XCTAssertTrue(reminder.waitForExistence(timeout: 5), app.debugDescription)
        reveal(reminder)
        reminder.tap()
        app.buttons["إشعار لطيف"].tap()
        // Choosing push offers a fixed time. Turn it off to use the habit's learned reminder.
        for _ in 0..<6 where !window.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(window.isHittable, app.debugDescription)
        XCTAssertEqual(window.value as? String, "1")
        window.tap()
        save.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))

        editHabit(named: "أذكار هادئة")
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "أذكار المساء")
        save.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))

        editHabit(named: "أذكار المساء")
        assertLearnedReminder()
    }

    /// FB-35 (owner, 5 Nov): Madar's own habits wait in the habits room; one tap opens the editor on that source, and a
    /// habit already kept is not offered again.
    func testRoomHabitsAreOfferedAndLeaveOnceAdded() throws {
        continueAfterFailure=false;let app=app("empty");open(app)
        let shelf=app.descendants(matching:.any)["habits-room-habits"]
        for _ in 0..<3 where !(shelf.exists && shelf.isHittable) { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(shelf.waitForExistence(timeout:8),app.debugDescription)
        let diary=app.buttons["habits-room-diaryLine"]
        XCTAssertTrue(diary.exists && app.buttons["habits-room-wird"].exists && app.buttons["habits-room-review"].exists && app.buttons["habits-room-reading"].exists && app.buttons["habits-room-preset.jamaah"].exists,app.debugDescription)
        shot(app,"FB35-room-habits-L")
        diary.tap()
        let name=app.textFields["habit-name"];XCTAssertTrue(name.waitForExistence(timeout:5))
        XCTAssertEqual(name.value as? String,"سطر اليوم")
        shot(app,"FB35-room-habit-editor-L")
        let source = app.buttons["habit-source"]
        XCTAssertTrue(source.isHittable, app.debugDescription)
        source.tap(); app.buttons["القراءة من المحبرة"].tap()
        let target = app.descendants(matching: .any)["habit-target"]
        let minutes = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "دقيقة"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [minutes], timeout: 5), .completed, target.label)
        source.tap(); app.buttons["سطر اليوم من المذكرات"].tap()
        let line = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "سطر"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [line], timeout: 5), .completed, target.label)
        app.buttons["habit-save"].tap();XCTAssertTrue(name.waitForNonExistence(timeout:10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-row-")).firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["habits-room-diaryLine"].exists,"A habit already kept is not offered again.")
        XCTAssertTrue(app.buttons["habits-room-review"].exists,app.debugDescription)
    }
    /// FB-39 (owner, 6 Nov): «كل ٣ أيام» with a free first day; the habit is saved and shows in the room.
    func testEveryFewDaysHabitWithFreeFirstDay() throws {
        continueAfterFailure=false;let app=app("empty");open(app)
        app.buttons["habit-first"].tap()
        let name=app.textFields["habit-name"];XCTAssertTrue(name.waitForExistence(timeout:5));name.tap();name.typeText("زيارة الوالدين")
        let frequency=app.buttons["habit-frequency"];XCTAssertTrue(frequency.waitForExistence(timeout:5));frequency.tap()
        let interval=app.buttons["كل عدد من الأيام"];XCTAssertTrue(interval.waitForExistence(timeout:5));interval.tap()
        let stepper=app.steppers["habit-interval"];XCTAssertTrue(stepper.waitForExistence(timeout:5))
        XCTAssertEqual(stepper.label,"كل ٣ أيام")
        app.buttons["habit-interval-Increment"].tap()
        XCTAssertTrue(stepper.label == "كل ٤ أيام" || NSPredicate(format:"label == %@","كل ٤ أيام").evaluate(with:stepper),stepper.label)
        XCTAssertTrue(app.datePickers["habit-first-day"].exists)
        shot(app,"FB39-habit-interval-editor-L")
        app.buttons["habit-save"].tap();XCTAssertTrue(name.waitForNonExistence(timeout:10))
        let row=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10),app.debugDescription);shot(app,"FB39-habit-interval-room-L")
    }
    func testQuitHabitIsCreatedAndOnlyAnExplicitSlipLogsIt() throws {
        continueAfterFailure=false;let app=app("empty");open(app)
        app.buttons["habit-first"].tap()
        let name=app.textFields["habit-name"];XCTAssertTrue(name.waitForExistence(timeout:5));name.tap();name.typeText("التدخين")
        let measure=app.buttons["habit-measure"];XCTAssertTrue(measure.waitForExistence(timeout:5));measure.tap()
        let quit=app.buttons["عادة تركتها"];XCTAssertTrue(quit.waitForExistence(timeout:5));quit.tap()
        XCTAssertTrue(app.staticTexts["habit-abstain-hint"].waitForExistence(timeout:5))
        app.buttons["habit-save"].tap();XCTAssertTrue(name.waitForNonExistence(timeout:10))
        let row=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10),app.debugDescription)
        // No ring or plus logs a quit habit: the row has no quick-log control.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-quick-")).firstMatch.exists)
        openDetail(app,row)
        let slip=app.buttons["habit-slip"];XCTAssertTrue(slip.waitForExistence(timeout:10),app.debugDescription)
        XCTAssertTrue(app.staticTexts["habit-quit-days"].exists)
        slip.tap()
        let confirm=app.buttons["habit-slip-confirm"].firstMatch;XCTAssertTrue(confirm.waitForExistence(timeout:5));confirm.tap()
        // The sheet closes and the row says the count started again today.
        XCTAssertTrue(slip.waitForNonExistence(timeout:10))
        let again=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label CONTAINS %@","habit-row-","بدأت من جديد")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout:10),app.debugDescription)
    }
    func testEmptyAddCompleteFreezeRestoreAndRelaunch() throws {
        continueAfterFailure=false;let app=app("empty");open(app)
        XCTAssertTrue(app.buttons["habit-first"].exists);shot(app,"M4-V02-empty-L");app.buttons["habit-first"].tap()
        let name=app.textFields["habit-name"];XCTAssertTrue(name.waitForExistence(timeout:5));name.tap();name.typeText("أذكار هادئة");shot(app,"M4-V02-editor-L");app.buttons["habit-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout:10))
        func row()->XCUIElement{app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-row-")).firstMatch}
        XCTAssertTrue(row().waitForExistence(timeout:10))
        // One tap from the room, as from the lobby: the row's own button completes a once-a-day habit and then leaves.
        let quick=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","habit-quick-")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout:5),app.debugDescription);shot(app,"GD-habits-quick-L");quick.tap();XCTAssertTrue(quick.waitForNonExistence(timeout:5))
        openDetail(app,row());XCTAssertTrue(app.staticTexts["habit-progress"].waitForExistence(timeout:5));XCTAssertTrue(app.staticTexts["habit-progress"].label.contains("تمّت"));app.buttons["habit-freeze"].tap();app.buttons["جمّد حتى أفكّه"].tap();XCTAssertTrue(app.buttons["habit-freeze"].waitForNonExistence(timeout:5))
        openDetail(app,row());XCTAssertTrue(app.buttons["habit-resume"].waitForExistence(timeout:5));shot(app,"M4-V02-frozen-L");app.buttons["habit-resume"].tap();XCTAssertTrue(app.buttons["habit-resume"].waitForNonExistence(timeout:5))
        openDetail(app,row());app.buttons["habit-delete"].tap();app.buttons["habit-delete-confirm"].firstMatch.tap();XCTAssertTrue(app.buttons["habit-first"].waitForExistence(timeout:5));app.buttons["habit-archived"].tap();app.buttons["استعدها"].tap();XCTAssertTrue(row().waitForExistence(timeout:5))
        app.terminate()
        app.launch()
        open(app)
        let restoredRow = row()
        XCTAssertTrue(restoredRow.waitForExistence(timeout: 10))
        shot(app,"M4-V02-accessory-after-L")
        let accessory=app.tabBars["fixed-tab-bar"] // FB-31: the native glass bar is a UITabBar.
        XCTAssertTrue(accessory.waitForExistence(timeout:10))
        XCTAssertLessThanOrEqual(restoredRow.frame.maxY,accessory.frame.minY,"The first habit row should finish above the glass tab bar.")
        // XCTest can report no hit point for a visible SwiftUI button. Verify the tap opens the story.
        storyButton(app,restoredRow).tap()
        let details = app.buttons["habit-story-details"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5), app.debugDescription)
        details.tap()
        let progress = app.staticTexts["habit-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.contains("تمّت"))
        app.buttons["تمّ"].tap();openDetail(app,row());app.buttons["habit-delete"].tap();app.buttons["habit-delete-confirm"].firstMatch.tap()
        XCTAssertTrue(app.buttons["habit-archived"].waitForExistence(timeout:5));app.buttons["habit-archived"].tap()
        let finalDelete=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@","حذف نهائي")).firstMatch
        XCTAssertTrue(finalDelete.waitForExistence(timeout:5));finalDelete.tap()
        let confirmDelete=app.buttons["احذف"];XCTAssertTrue(confirmDelete.waitForExistence(timeout:5));confirmDelete.tap()
        XCTAssertTrue(app.buttons["habit-archived"].waitForNonExistence(timeout:5))
        let undo=app.buttons["تراجع"];XCTAssertTrue(undo.waitForExistence(timeout:5));undo.tap()
        // The archived list sits low in the room; a covered button would take the tap to the glass bar above it.
        func clear(_ e:XCUIElement){for _ in 0..<6 where !(e.isHittable && e.frame.maxY < accessory.frame.minY) {app.swipeUp(velocity:.slow)}}
        let archived=app.buttons["habit-archived"];XCTAssertTrue(archived.waitForExistence(timeout:5))
        if !app.buttons["استعدها"].exists {clear(archived);archived.tap()}
        let restore=app.buttons["استعدها"];XCTAssertTrue(restore.waitForExistence(timeout:5));clear(restore);restore.tap()
        XCTAssertTrue(row().waitForExistence(timeout:5))
    }
    func testDailyAndLongerListsStoryAndOrbit() throws {
        continueAfterFailure=false;let app=app("showcase");open(app);shot(app,"M4-V02-Adat-L")
        // Canvas «Habits»: «يومية» then «أسبوعية وشهرية وسنوية», every habit in one of them, the orbit and the notes below.
        XCTAssertTrue(app.staticTexts["يومية"].waitForExistence(timeout:5),app.debugDescription)
        XCTAssertTrue(app.staticTexts["أسبوعية وشهرية وسنوية"].exists)
        for frequency in ["daily","weekly","monthly","yearly"] { XCTAssertTrue(app.descendants(matching:.any)["habits-period-"+frequency].exists,frequency) }
        for habit in ["الماء،","الاتصال بالأخوال","صدقة الشهر","العمرة"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@","habit-row-",habit)).firstMatch.waitForExistence(timeout:5),habit)
        }
        XCTAssertTrue(app.descendants(matching: .any)["habits-orbit"].exists)
        // The fixture has no events today, two completed weekly goals, and completed monthly/yearly goals.
        for (frequency, expected) in [("daily", "اليوم ٠٪"), ("weekly", "الأسبوع ١٠٠٪"), ("monthly", "الشهر ١٠٠٪"), ("yearly", "السنة ١٠٠٪")] {
            XCTAssertEqual(app.staticTexts["habit-orbit-progress-" + frequency].label, expected)
        }
        XCTAssertFalse(app.descendants(matching:.any)["habit-story"].exists)
        // A bead chooses its habit and opens the story; «التفاصيل» opens the sheet, as the row used to.
        let yearlyBead = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-orbit-", "العمرة")).firstMatch
        XCTAssertTrue(yearlyBead.exists)
        for _ in 0..<10 where !yearlyBead.isHittable { app.swipeUp(velocity:.slow) }
        yearlyBead.tap()
        XCTAssertTrue(app.descendants(matching:.any)["habit-story"].waitForExistence(timeout:5),app.debugDescription)
        app.buttons["habit-story-details"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["habit-progress"].waitForExistence(timeout: 5)); app.buttons["تمّ"].tap()
        shot(app,"M4-V02-Adat-story-L")
        XCTAssertFalse(app.segmentedControls["عرض العادات"].exists) // RA8: alternate designs are v2; this is a filter.
    }
    func testChoosingAHabitOpensItsStoryAndClearReturnsToEveryHabit() throws {
        continueAfterFailure = false
        let app = app("showcase"); open(app)
        let water=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@","habit-row-","الماء،")).firstMatch
        XCTAssertTrue(water.waitForExistence(timeout:5)); shot(app, "OR-02-habits-today-L")
        storyButton(app,water).tap()
        let story=app.descendants(matching:.any)["habit-story"]
        XCTAssertTrue(story.waitForExistence(timeout:5),app.debugDescription)
        XCTAssertTrue(app.staticTexts["قصة العادة"].exists)
        XCTAssertTrue(app.staticTexts["أطول سلسلة"].exists && app.staticTexts["بدأتها"].exists && app.staticTexts["منذ بدأت"].exists)
        shot(app, "OR-02-habits-story-L")
        app.buttons["habit-story-clear"].firstMatch.tap()
        XCTAssertTrue(story.waitForNonExistence(timeout:5))
        // Tapping the chosen row again also clears it.
        storyButton(app,water).tap(); XCTAssertTrue(story.waitForExistence(timeout:5))
        storyButton(app,water).tap(); XCTAssertTrue(story.waitForNonExistence(timeout:5))
    }
    func testOrbitPercentageUpdatesAfterCompletionAndRelaunch() throws {
        continueAfterFailure = false
        let app = app("showcase"); open(app)
        let daily = app.staticTexts["habit-orbit-progress-daily"]
        XCTAssertEqual(daily.label, "اليوم ٠٪")
        let morning = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-orbit-", "أذكار الصباح")).firstMatch
        for _ in 0..<10 where !morning.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(morning.isHittable); morning.tap()
        let details = app.buttons["habit-story-details"].firstMatch; XCTAssertTrue(details.waitForExistence(timeout: 5)); details.tap()
        XCTAssertTrue(app.buttons["habit-complete"].waitForExistence(timeout: 5)); app.buttons["habit-complete"].tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "اليوم ٣٣٪"), object: daily)], timeout: 10) == .completed)
        shot(app, "OR-02-orbit-one-of-three-L")
        app.terminate(); app.launch(); open(app)
        XCTAssertEqual(daily.label, "اليوم ٣٣٪")
    }
    func testScheduledMonthlyAndYearlyHabitsAppearOnTheirDates() {
        continueAfterFailure = false
        let app = app("scheduledToday"); open(app)
        let monthly = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "صدقة شهرية محددة")).firstMatch
        let yearly = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "موعد سنوي محدد")).firstMatch
        shot(app, "M4-V02-scheduled-due-after-L")
        XCTAssertTrue(monthly.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(yearly.waitForExistence(timeout: 5), app.debugDescription)
        // The longer list holds every longer habit, due or waiting (the flexible monthly goal included).
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "هدف شهري مرن")).firstMatch.exists, app.debugDescription)
    }
    func testPastDaySaveDisabledWhenSelectedPeriodHasZeroTarget() throws {
        continueAfterFailure = false
        let app = app("pastZeroTarget"); open(app)
        let daily = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "مشي يومي")).firstMatch
        XCTAssertTrue(daily.waitForExistence(timeout: 5), app.debugDescription); openDetail(app, daily)
        XCTAssertTrue(app.staticTexts["habit-progress"].waitForExistence(timeout: 5), app.debugDescription)
        let past = app.buttons["habit-past-day"]
        for _ in 0..<8 where !past.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(past.isHittable, app.debugDescription); past.tap()
        let save = app.buttons["habit-past-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(save.isEnabled, app.debugDescription)
        XCTAssertTrue(app.staticTexts["habit-past-unavailable"].exists, app.debugDescription)
    }
    func testFixedMonthlyAndYearlyHabitsWaitInTheirListBeforeTheirDates() {
        continueAfterFailure = false
        let app = app("scheduledEarly", now: "2026-12-25T20:00:00+03:00"); open(app)
        shot(app, "M4-V02-scheduled-early-L")
        // Before its date a fixed habit is in the longer list, saying it waits, and never in the daily list's count.
        for name in ["صدقة شهرية محددة", "موعد سنوي محدد"] {
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", name)).firstMatch
            XCTAssertTrue(row.exists, app.debugDescription); XCTAssertTrue(row.label.contains("تنتظر"), row.label)
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "هدف شهري مرن")).firstMatch.exists, app.debugDescription)
    }
    func testAtRiskFixedHabitsAreListedBeforeTheirDates() {
        continueAfterFailure = false
        let app = app("scheduledRisk", now: "2026-12-25T20:00:00+03:00"); open(app)
        // The today-list row only: the orbit's beads carry the same names.
        let monthly = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "صدقة شهرية محددة")).firstMatch
        let yearly = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "habit-row-", "موعد سنوي محدد")).firstMatch
        shot(app, "M4-V02-scheduled-risk-early-L")
        XCTAssertTrue(monthly.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(yearly.waitForExistence(timeout: 5), app.debugDescription)
    }
    /// Item 26 «ب مع ج»: each rhythm draws itself in «كل عاداتي»; a yearly habit opens on «منذ آخر مرة» with both dates and
    /// its diary line, and «فعلتها في يوم سابق» logs a past day linked to that day's line.
    func testSinceLastTimeAndPastDay() throws {
        continueAfterFailure=false;let app=app("since");open(app)
        let gift=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@","إهداء من تحب")).firstMatch
        reachRow(app, gift); XCTAssertTrue(gift.isOnScreen(in: app), app.debugDescription)
        openDetail(app,gift)
        let since=app.staticTexts["habit-since"];XCTAssertTrue(since.waitForExistence(timeout:5));XCTAssertEqual(since.label,"منذ ٧ أشهر")
        XCTAssertTrue(app.staticTexts["أهديت أمي عطرها الذي تحبه، وفرحت به كثيرًا."].waitForExistence(timeout: 5))
        shot(app,"I26-since-L");app.swipeUp(velocity:.slow);shot(app,"I26-since-s1-L")
        let past=app.buttons["habit-past-day"];for _ in 0..<3 where !past.isHittable { app.swipeUp(velocity:.slow) }
        past.tap()
        XCTAssertTrue(app.buttons["habit-past-save"].waitForExistence(timeout:5));shot(app,"I26-past-day-L")
        // Three days ago holds one diary line; pick that day, link the line, save.
        let day=app.datePickers["habit-past-date"].buttons.matching(NSPredicate(format:"label CONTAINS %@","12")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout:5),app.debugDescription);day.tap()
        let line=app.buttons["habit-past-line"];XCTAssertTrue(line.waitForExistence(timeout:5));line.tap();XCTAssertTrue(line.isSelected)
        shot(app,"I26-past-day-line-L");app.buttons["habit-past-save"].tap()
        XCTAssertTrue(app.buttons["habit-past-save"].waitForNonExistence(timeout:10))
        let again=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@","habit-row-","إهداء من تحب")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout:10));for _ in 0..<4 where !again.isOnScreen(in: app) { app.swipeUp(velocity:.slow) };openDetail(app,again)
        XCTAssertTrue(since.waitForExistence(timeout:10));XCTAssertEqual(since.label,"منذ ٣ أيام")
        XCTAssertTrue(app.staticTexts["مشيت مع أخي بعد العصر."].waitForExistence(timeout: 5));shot(app,"I26-since-after-L")
        // A forgotten day is a long-press away from the room's row.
        app.buttons["تمّ"].tap()
        let water=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@","الماء،")).firstMatch
        for _ in 0..<6 where !water.isHittable { app.swipeDown(velocity:.slow) }
        water.press(forDuration:1.0)
        let menu=app.buttons["فعلتها في يوم سابق"];XCTAssertTrue(menu.waitForExistence(timeout:5),app.debugDescription);menu.tap()
        XCTAssertTrue(app.buttons["habit-past-save"].waitForExistence(timeout:5));app.buttons["إلغاء"].tap()
        XCTAssertTrue(app.buttons["habit-past-save"].waitForNonExistence(timeout:5))
    }
    func testPastDayCancelStaysDisabledWhileHabitWriteIsPending() throws {
        continueAfterFailure = false
        let app = app("since", habitWriteHoldMS: 3000); open(app)
        let water = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "الماء،")).firstMatch
        for _ in 0..<6 where !water.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(water.isOnScreen(in: app), app.debugDescription); water.pressCentre(forDuration: 1.0)
        let menu = app.buttons["فعلتها في يوم سابق"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription); menu.tap()

        let save = app.buttons["habit-past-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), app.debugDescription)
        let cancel = app.buttons["إلغاء"]
        XCTAssertTrue(cancel.isEnabled, app.debugDescription)
        shot(app, "M4-V02-past-day-idle-L")
        save.tap()
        XCTAssertTrue(app.staticTexts["فعلتها في يوم سابق"].exists)
        XCTAssertTrue(save.exists)
        XCTAssertTrue(save.isHittable)
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(cancel.exists)
        XCTAssertFalse(cancel.isEnabled)
        shot(app, "M4-V02-past-day-saving-L")
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testSinceTimelineYearLabelsShowBothCalendarsInPreferenceOrder() throws {
        continueAfterFailure = false
        for (calendar, firstMarker) in [("hijri", "هـ"), ("gregorian", "م")] {
            let app = app("since", firstCalendar: calendar); open(app)
            let gift = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "إهداء من تحب")).firstMatch
            reachRow(app, gift)
            XCTAssertTrue(gift.isOnScreen(in: app), app.debugDescription); openDetail(app,gift)
            let hijri = app.staticTexts["١٤٤٦ هـ – ١٤٤٧ هـ"]
            let gregorian = app.staticTexts["٢٠٢٥ م"]
            XCTAssertTrue(hijri.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(gregorian.exists, app.debugDescription)
            if firstMarker == "هـ" { XCTAssertLessThan(hijri.frame.minY, gregorian.frame.minY) }
            else { XCTAssertLessThan(gregorian.frame.minY, hijri.frame.minY) }
            shot(app, "I26-since-years-\(calendar)-L")
            app.terminate()
        }
    }

    func testSecondHabitDeepLinkUpdatesOpenHabitsRoom() throws {
        continueAfterFailure = false
        let app = app("showcase")
        open(app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "habit-row-"))
        let first = rows.element(boundBy: 0), second = rows.element(boundBy: 1)
        XCTAssertTrue(first.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(second.waitForExistence(timeout: 5), app.debugDescription)
        let prefix = "habit-row-"
        let firstID = String(first.identifier.dropFirst(prefix.count))
        let secondID = String(second.identifier.dropFirst(prefix.count))
        let firstName = first.label.components(separatedBy: "،").first ?? first.label
        let secondName = second.label.components(separatedBy: "،").first ?? second.label
        XCTAssertNotEqual(firstName, secondName)

        app.open(URL(string: "madar://bahw/habits/\(firstID)")!)
        XCTAssertTrue(app.staticTexts[firstName].waitForExistence(timeout: 10), app.debugDescription)
        app.open(URL(string: "madar://bahw/habits/\(secondID)")!)
        XCTAssertTrue(app.staticTexts[secondName].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testBahwRoutesReplaceOrCloseAnOpenSubroom() throws {
        continueAfterFailure = false
        let app = app("showcase", rootRouteHarness: true)
        XCTAssertTrue(app.descendants(matching: .any)["bahw-greeting"].waitForExistence(timeout: 15), app.debugDescription)
        open(app)
        app.buttons["habit-add"].tap()
        let name = app.textFields["habit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap(); name.typeText("عادة قيد الحفظ")
        app.buttons["ui-test-open-bahw-root"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(name.value as? String, "عادة قيد الحفظ", "A lobby-root link must not remove the unsaved habit editor.")
        app.buttons["إلغاء"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["bahw-greeting"].waitForExistence(timeout: 10), app.debugDescription)
        // Habits is a tab now: it stays in the tab bar after a lobby-root route.

        app.open(URL(string: "madar://bahw/year")!)
        XCTAssertTrue(app.descendants(matching: .any)["bahw-year-hero"].waitForExistence(timeout: 10), app.debugDescription)
        app.open(URL(string: "madar://bahw/habits")!)
        XCTAssertTrue(app.staticTexts["habits-title"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["bahw-year-hero"].exists)
        app.terminate()
    }

    func testBahwRootRoutePreservesPastDayDraftFromHabitDetail() throws {
        continueAfterFailure = false
        let app = app("since", rootRouteHarness: true)
        open(app)
        let gift = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "إهداء من تحب")).firstMatch
        for _ in 0..<8 where !gift.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(gift.isOnScreen(in: app), app.debugDescription)
        openDetail(app,gift)

        let past = app.buttons["habit-past-day"]
        for _ in 0..<6 where !past.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(past.isHittable, app.debugDescription)
        past.tap()
        XCTAssertTrue(app.buttons["habit-past-save"].waitForExistence(timeout: 5), app.debugDescription)
        let day = app.datePickers["habit-past-date"].buttons.matching(NSPredicate(format: "label CONTAINS %@", "12")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5), app.debugDescription)
        day.tap()
        let line = app.buttons["habit-past-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 5), app.debugDescription)
        line.tap()
        XCTAssertTrue(line.isSelected)

        let sheetTop = max(8, app.buttons["ui-test-open-bahw-root"].frame.minY - 20)
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: sheetTop))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.buttons["habit-past-save"].waitForExistence(timeout: 5), "A swipe must not discard a changed past-day selection.")
        XCTAssertTrue(line.isSelected)

        app.buttons["ui-test-open-bahw-root"].tap()
        XCTAssertTrue(line.waitForExistence(timeout: 5), "The past-day sheet should remain open until the draft is handled.")
        XCTAssertTrue(line.isSelected, "A root route must not discard the selected diary line.")
        XCTAssertTrue(app.staticTexts["مشيت مع أخي بعد العصر."].exists, "The selected historical day must remain active.")
        app.buttons["إلغاء"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["bahw-greeting"].waitForExistence(timeout: 10), app.debugDescription)
        // Habits is a tab now: it stays in the tab bar after a lobby-root route.
    }

    func testHabitEditorSwipeKeepsUnsavedDraftOpen() throws {
        continueAfterFailure = false
        let app = app("empty"); open(app); app.buttons["habit-first"].tap()
        let name = app.textFields["habit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        name.tap(); name.typeText("عادة قيد الحفظ")
        let sheetTop = max(8, name.frame.minY - 35)
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: sheetTop))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(name.value as? String, "عادة قيد الحفظ", "A swipe must not discard an edited habit.")
        app.buttons["habit-cancel"].tap()
        app.terminate()
    }

    func testOverdueYearlyHabitShowsTheGentleNudge() throws {
        continueAfterFailure = false
        let app = app("sinceOverdue"); open(app)
        let gift = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "إهداء من تحب")).firstMatch
        for _ in 0..<8 where !gift.isOnScreen(in: app) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(gift.isOnScreen(in: app)); openDetail(app,gift)
        let since = app.staticTexts["habit-since"]
        XCTAssertTrue(since.waitForExistence(timeout: 10)); XCTAssertEqual(since.label, "منذ سنة")
        XCTAssertTrue(app.staticTexts["مرّت سنة ولم تفعلها؛ لعلّ هذا وقتها"].exists)
        XCTAssertTrue(app.staticTexts["أهديت أمي عطرها الذي تحبه، وفرحت به كثيرًا."].exists)
        shot(app, "I26-year-overdue-L")
    }
}
