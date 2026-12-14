import XCTest
@MainActor final class DiaryRevisionUITests:XCTestCase {
    // RD1 [DEFAULT]: a line from a closed day a year ago is edited; the page marks it «عُدّل» and the original is readable.
    func testEditFrozenLineKeepsTheOriginal() throws {
        continueAfterFailure=false
        let app=XCUIApplication();app.launchEnvironment=["MADAR_UI_STORE_ID":UUID().uuidString,"MADAR_UI_DIARY_FIXTURE":"today","MADAR_UI_SIZE":"L","MADAR_UI_THEME":"light","MADAR_UI_NOW":"2026-10-15T15:00:00+03:00"];app.launch()
        // The memories strip on the diary home holds the year-ago card (14 Nov).
        XCTAssertTrue(app.buttons["diary-year-2025-10-15"].waitForExistence(timeout:25),app.debugDescription);app.buttons["diary-year-2025-10-15"].tap()
        let line=app.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@","عشاء عند أهلي")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout:10));line.press(forDuration:1.0)
        XCTAssertTrue(app.buttons["عدّل السطر"].waitForExistence(timeout:5));app.buttons["عدّل السطر"].tap()
        let field=app.textViews["diary-line-edit-text"];XCTAssertTrue(field.waitForExistence(timeout:10))
        field.typeText(" وبقينا حتى العشاء.")
        app.buttons["diary-line-edit-save"].tap()
        let mark=app.buttons["diary-line-edited"];XCTAssertTrue(mark.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","وبقينا حتى العشاء")).firstMatch.exists)
        capture(app,"F01-edited-L")
        mark.tap();let original=app.staticTexts["diary-line-original"];XCTAssertTrue(original.waitForExistence(timeout:10))
        XCTAssertFalse(original.label.contains("وبقينا"));capture(app,"F01-original-L")
    }
    // A typed change asks before it is thrown away; «أكمل التعديل» keeps it.
    func testCancelAsksBeforeDiscardingAnEdit() throws {
        continueAfterFailure=false
        let app=XCUIApplication();app.launchEnvironment=["MADAR_UI_STORE_ID":UUID().uuidString,"MADAR_UI_DIARY_FIXTURE":"today","MADAR_UI_SIZE":"L","MADAR_UI_THEME":"light","MADAR_UI_NOW":"2026-10-15T15:00:00+03:00"];app.launch()
        // The memories strip on the diary home holds the year-ago card (14 Nov).
        XCTAssertTrue(app.buttons["diary-year-2025-10-15"].waitForExistence(timeout:25),app.debugDescription);app.buttons["diary-year-2025-10-15"].tap()
        let line=app.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@","عشاء عند أهلي")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout:10));line.press(forDuration:1.0)
        XCTAssertTrue(app.buttons["عدّل السطر"].waitForExistence(timeout:5));app.buttons["عدّل السطر"].tap()
        let field=app.textViews["diary-line-edit-text"];XCTAssertTrue(field.waitForExistence(timeout:10))
        field.typeText(" تعديل")
        app.buttons["diary-line-edit-cancel"].tap()
        let keep=app.buttons["أكمل التعديل"];XCTAssertTrue(keep.waitForExistence(timeout:5));capture(app,"F01-discard-ask-L");keep.tap()
        XCTAssertTrue(field.exists);XCTAssertTrue((field.value as? String ?? "").contains("تعديل"))
        app.buttons["diary-line-edit-cancel"].tap();let discard=app.buttons["تجاهل التعديل"];XCTAssertTrue(discard.waitForExistence(timeout:5));discard.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:10));XCTAssertFalse(app.buttons["diary-line-edited"].exists)
    }
    // Review plan 02 §١: three lines far apart on today's page are corrected where they stand, with no sheet and no save button;
    // each is saved when the next one is touched, the last when the page closes, and the words are all there on reopening.
    func testThreeLinesAreCorrectedInPlaceWithoutSheetsOrSaving() throws {
        continueAfterFailure = false
        let app = launchDiary("today")
        app.diaryOpener.tap()
        let done = app.buttons["diary-keyboard-done"]; if done.waitForExistence(timeout: 5) { done.tap() }
        let field = app.descendants(matching: .any)["diary-line-correct"]
        let edits = [("الهواء أول مرة فيه برودة خفيفة.", " صباحًا"), ("كتبت فكرة أريد أن أتذكرها.", " مهمة"), ("وصلت إلى آخر ما كتبت اليوم.", " الآن")]
        for (old, added) in edits {
            let line = app.staticTexts[old].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 15), app.debugDescription)
            for _ in 0..<5 where !line.isHittable { app.swipeUp() }
            line.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertEqual(field.value as? String, old, "The field opens on the line's own words, in its place")
            field.typeText(added)
            XCTAssertFalse(app.textViews["diary-line-edit-text"].exists, "No edit sheet")
            XCTAssertFalse(app.buttons["diary-editor-save"].exists, "No save button")
        }
        capture(app, "R02-correct-in-place-L")
        app.closeDiaryDay()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 10), app.debugDescription)
        app.diaryOpener.tap()
        if done.waitForExistence(timeout: 5) { done.tap() }
        for (old, added) in edits {
            let saved = app.staticTexts[old + added].firstMatch
            for _ in 0..<5 where !saved.exists { app.swipeUp() }
            XCTAssertTrue(saved.waitForExistence(timeout: 10), "\(old + added)\n" + app.debugDescription)
        }
    }
    // Review plan 02 §١: a memory's old day reads, and a tap on its line corrects it in place; the original stays readable («عُدّل»).
    func testMemoryDayLineIsCorrectedInPlace() throws {
        continueAfterFailure = false
        let app = launchDiary("today")
        XCTAssertTrue(app.buttons["diary-year-2025-10-15"].waitForExistence(timeout: 25), app.debugDescription); app.buttons["diary-year-2025-10-15"].tap()
        let line = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "عشاء عند أهلي")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10)); line.tap()
        let field = app.descendants(matching: .any)["diary-line-correct"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.typeText(" وبقينا حتى العشاء.")
        XCTAssertFalse(app.textViews["diary-line-edit-text"].exists, "No edit sheet")
        // Leaving the page is the boundary: the words are saved, the line shows them and its original stays one tap away.
        app.closeDiaryDay()
        XCTAssertTrue(app.buttons["diary-year-2025-10-15"].waitForExistence(timeout: 10), app.debugDescription); app.buttons["diary-year-2025-10-15"].tap()
        let mark = app.buttons["diary-line-edited"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "وبقينا حتى العشاء")).firstMatch.exists)
    }
    // Review plan 02 §٢: a change in the field at the foot of today's page is never lost: the background saves it, the ✕ asks
    // before throwing typed words away, and touching another line's «اكتب بعده» saves it.
    func testAnOpenChangeIsSavedAtEveryBoundaryAndAsksBeforeItIsDropped() throws {
        continueAfterFailure = false
        let app = launchDiary("today")
        app.diaryOpener.tap()
        let done = app.buttons["diary-keyboard-done"]; if done.waitForExistence(timeout: 5) { done.tap() }
        let original = "ما زال في اليوم متّسع."
        let field = app.textFields["diary-inline-field"]
        func openChange(_ text: String) {
            let line = app.staticTexts[text].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 15), app.debugDescription)
            for _ in 0..<5 where !line.isHittable { app.swipeUp() }
            line.press(forDuration: 1.1)
            XCTAssertTrue(app.buttons["عدّل السطر"].waitForExistence(timeout: 5), app.debugDescription); app.buttons["عدّل السطر"].tap()
            XCTAssertTrue(app.buttons["diary-inline-chip-clear"].waitForExistence(timeout: 8), app.debugDescription)
        }
        openChange(original)
        field.typeText(" حقًا")
        XCUIDevice.shared.press(.home); app.activate()
        XCTAssertTrue(app.staticTexts[original + " حقًا"].firstMatch.waitForExistence(timeout: 10), "The background saved the change\n" + app.debugDescription)
        openChange(original + " حقًا")
        field.typeText(" جدًا")
        app.buttons["diary-inline-chip-clear"].tap()
        let keep = app.buttons["أكمل التعديل"]; XCTAssertTrue(keep.waitForExistence(timeout: 5), app.debugDescription); keep.tap()
        XCTAssertEqual(field.value as? String, original + " حقًا جدًا")
        let other = app.staticTexts["قرأت قليلًا قبل الغداء."].firstMatch
        for _ in 0..<5 where !other.isHittable { app.swipeUp() }
        other.press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["diary-line-write-after"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["diary-line-write-after"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[original + " حقًا جدًا"].firstMatch.waitForExistence(timeout: 10), "Leaving for «اكتب بعده» saved the change\n" + app.debugDescription)
    }
    private func launchDiary(_ fixture: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MADAR_UI_STORE_ID": UUID().uuidString, "MADAR_UI_DIARY_FIXTURE": fixture, "MADAR_UI_SIZE": "L", "MADAR_UI_THEME": "light", "MADAR_UI_NOW": "2026-10-15T15:00:00+03:00"]
        app.launch()
        XCTAssertTrue(app.diaryOpener.waitForExistence(timeout: 25), app.debugDescription)
        return app
    }
    private func capture(_ app:XCUIApplication,_ name:String){let a=XCTAttachment(screenshot:app.screenshot());a.name=name;a.lifetime = .keepAlways;add(a)}
}
